import SwiftUI

/// Food rules (docs/spec.md → Food rules): what the household skips, and when. Planners only. Foon goes by names and
/// ingredients, so this view says what that can and can't promise. Allergies show first, read-only: they're flagged
/// whatever the rules say, so they're never a rule here to turn off.
struct FoodRulesView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(LibraryStore.self) private var library
    @State private var isSaving = false

    private var rules: [FoodRule] { store.household?.planningSettings.foodRules ?? [] }
    private var quickWeekdays: Set<Int> { store.household?.planningSettings.quickWeekdays ?? [] }
    private var meatFreeNights: Int { store.household?.planningSettings.meatFreeNights ?? 0 }

    var body: some View {
        Form {
            Group {
                // The screen's intro, as plain text: in the section header it read as part of the heading.
                Section {
                    Text("Rules for suggestions, not for people.")
                        .font(.foonBody)
                        .foregroundStyle(Color.secondary)
                        .listRowBackground(Color.clear)
                }

                allergySection

                Section {
                    ForEach(FoodRule.Avoid.allCases, id: \.self) { avoid in
                        Picker(avoid.title, selection: Binding(
                            get: { rules.first { $0.avoid == avoid }?.nights },
                            set: { save(avoid, nights: $0) }
                        )) {
                            Text("No rule").tag(FoodRule.Nights?.none)
                            ForEach(FoodRule.Nights.allCases, id: \.self) { nights in
                                Text(nights.title).tag(FoodRule.Nights?.some(nights))
                            }
                        }
                    }
                } header: {
                    Text("What you skip")
                } footer: {
                    Text("Fish doesn't count as meat here. Foon won't plan a dish on those nights if its name or ingredients look like they break the rule. Swap lists what it held back, so you can pick one anyway, and anything the family asks for still lands with a note on the card.")
                }

                quickSection
                meatFreeSection

                Section {
                    Text("Foon reads dish names and ingredients, so it can miss what they don't say, and it can't promise a dish is free of anything. Kosher and halal depend on how food is made and prepared, so Foon can't check them.")
                        .font(.foonCaption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("What this can't do")
                }

                if let message = store.errorMessage {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .foonRows()
        }
            .foonGrouped()
        .disabled(isSaving)
        .navigationTitle("Food rules")
        .onAppear { store.clearError() }
        // Opened straight from a notification, This Week may never have loaded the allergies.
        .task { if library.shouldStartLoad(holding: []) { await library.load(members: store.members) } }
        .refreshable { await library.load(members: store.members) }
    }

    /// Keep weeknights quick (#410): on, it starts with Monday to Thursday, and each day is its own switch. Turning off the last
    /// day turns the rule off.
    private var quickSection: some View {
        Section {
            Toggle("Keep weeknights quick", isOn: Binding(
                get: { !quickWeekdays.isEmpty },
                set: { save(.quickWeeknights($0 ? PlanRule.defaultQuickWeekdays : [])) }
            ))
            if !quickWeekdays.isEmpty {
                ForEach(WeekMath.weekdays) { day in
                    Toggle(day.name(), isOn: Binding(
                        get: { quickWeekdays.contains(day.iso) },
                        set: { save(.quickWeeknights($0 ? quickWeekdays.union([day.iso]) : quickWeekdays.subtracting([day.iso]))) }
                    ))
                }
            }
        } header: {
            Text("Quick nights")
        } footer: {
            Text("On the nights you pick, Build my week leans toward quick dishes and won't pick one that takes an hour or more unless nothing else fits. Swap says why.")
        }
    }

    private var meatFreeSection: some View {
        Section {
            Picker("Meat-free nights", selection: Binding(
                get: { meatFreeNights },
                set: { save(.meatFreeNights($0)) }
            )) {
                Text("None").tag(0)
                ForEach(1...PlanRule.meatFreeRange.upperBound, id: \.self) { count in
                    Text("\(count) a week", comment: "Food rules: how many meat-free nights, 1 to 7").tag(count)
                }
            }
        } header: {
            Text("Meat-free nights")
        } footer: {
            Text("Build my week fills this many nights with dishes whose ingredients have no meat or fish. A dish with no ingredients listed can't be checked, so it doesn't count, and a week with too few gets fewer. Foon goes by what's listed, so it can still be wrong.")
        }
    }

    private var allergySection: some View {
        let lines = FamilySettingsText.allergyLines(library.allergies)
        let note = FamilySettingsText.allergyNote(library.allergies, lookup: library.lookup)
        return Section {
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.caution)
            }
            if let note {
                Text(note).font(.foonCaption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Allergies, always flagged")
        } footer: {
            Text("Foon flags these on every dish, whatever the rules below. Change them from each person's profile.")
        }
    }

    private func save(_ rule: PlanRule) {
        isSaving = true
        Task {
            await store.setPlanRule(rule)
            isSaving = false
        }
    }

    private func save(_ avoid: FoodRule.Avoid, nights: FoodRule.Nights?) {
        isSaving = true
        Task {
            await store.setFoodRule(avoid, nights: nights)
            isSaving = false
        }
    }
}

#Preview("None") {
    foodRulesPreview(HouseholdStore.preview())
}

#Preview("Fridays in Lent") {
    var settings = HouseholdSettings()
    settings.foodRules = [FoodRule(avoid: .meat, nights: .lentFridays)]
    var household = Household.sample
    household.settings = settings
    return foodRulesPreview(HouseholdStore.preview(household: household))
}

#Preview("Quick nights and meat-free") {
    foodRulesPreview(HouseholdStore.preview(household: planningHousehold))
}

#Preview("Dark") {
    foodRulesPreview(HouseholdStore.preview(household: planningHousehold)).preferredColorScheme(.dark)
}

#Preview("Largest text") {
    foodRulesPreview(HouseholdStore.preview(household: planningHousehold)).dynamicTypeSize(.accessibility2)
}

private var planningHousehold: Household {
    var settings = HouseholdSettings()
    settings.foodRules = [FoodRule(avoid: .meat, nights: .lentFridays)]
    settings.quickWeekdays = PlanRule.defaultQuickWeekdays
    settings.meatFreeNights = 2
    var household = Household.sample
    household.settings = settings
    return household
}

@MainActor private func foodRulesPreview(_ store: HouseholdStore) -> some View {
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    return NavigationStack { FoodRulesView() }
        .environment(store)
        .environment(library)
        .task {
            await store.load()
            await library.load(members: store.members)
        }
}
