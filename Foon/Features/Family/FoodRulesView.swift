import SwiftUI

/// Food rules (docs/spec.md → Food rules): what the household skips, and when. Planners only. Foon goes by names and
/// ingredients, so this view says what that can and can't promise. Allergies show first, read-only: they're flagged
/// whatever the rules say, so they're never a rule here to turn off.
struct FoodRulesView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(LibraryStore.self) private var library
    @State private var isSaving = false

    private var rules: [FoodRule] { store.household?.planningSettings.foodRules ?? [] }

    var body: some View {
        Form {
            Group {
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
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Rules for suggestions, not for people.")
                        Text("What you skip")
                    }
                } footer: {
                    Text("Fish doesn't count as meat here. Foon won't plan a dish on those nights if its name or ingredients look like they break the rule. Swap lists what it held back, so you can pick one anyway, and anything the family asks for still lands with a note on the card.")
                }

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

#Preview("Dark") {
    foodRulesPreview(HouseholdStore.preview()).preferredColorScheme(.dark)
}

#Preview("Largest text") {
    foodRulesPreview(HouseholdStore.preview()).dynamicTypeSize(.accessibility2)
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
