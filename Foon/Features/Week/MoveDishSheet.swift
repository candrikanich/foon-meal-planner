import SwiftUI

/// Move to another night (docs/spec.md → Moving a dish, #407): this week's nights with their dinners. A night that can't
/// take the dish says why; one with a dinner trades places with it. Allergy flags for whoever's home show on each row,
/// for the dish coming and the dish going, so they're never behind a tap.
struct MoveDishSheet: View {
    @Environment(WeekStore.self) private var week
    @Environment(HouseholdStore.self) private var household
    @Environment(LibraryStore.self) private var library
    @Environment(DinnerStore.self) private var dinnerStore
    @Environment(\.dismiss) private var dismiss
    let nightID: UUID
    /// After it saved: requests follow their dish, and the activity list reads again.
    var onMoved: () async -> Void = {}

    private var night: WeekNight? { week.week?.nights.first { $0.id == nightID } }
    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    var body: some View {
        NavigationStack {
            Group {
                if let night {
                    list(night)
                } else {
                    ContentUnavailableView("Night not found", systemImage: "calendar")
                }
            }
            .navigationTitle("Move to another night")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func list(_ night: WeekNight) -> some View {
        let options = MoveDish.options(for: night, in: week.week?.nights ?? [], today: week.todayDay, away: settings.awayDates,
                                       logged: Set(dinnerStore.logs.map(\.nightID)))
        return List {
            Group {
                if let message = week.errorMessage {
                    Text(message).font(.foonBody).foregroundStyle(.red)
                }
                Section {
                    ForEach(options) { option in row(option, from: night) }
                } header: {
                    Text("Move \(Self.name(of: night)) to")
                } footer: {
                    Text("A night with a dinner trades places with it. The dish keeps its lock, sides, freezer pick and leftovers night, and the shopping list keeps its nights right. Undo is under Recent changes.")
                }
            }
            .foonRows()
        }
        .foonGrouped()
    }

    private func row(_ option: MoveDish.Option, from night: WeekNight) -> some View {
        let target = option.night
        let arriving = MoveDish.allergyCheck(of: night, on: target, library: library.meals, allergies: library.allergies,
                                             lookup: week.lookup(library.lookup))
        let leaving = option.isTrade
            ? MoveDish.allergyCheck(of: target, on: night, library: library.meals, allergies: library.allergies,
                                    lookup: week.lookup(library.lookup))
            : AllergyCheck()
        let day = DayCardText.dayLabel(for: target.date, today: week.todayDay, calendar: settings.dayCalendar)
        let reason = option.blocker.map { MoveDish.reason($0, today: week.todayDay, calendar: settings.dayCalendar) }
        return Button {
            Task {
                if await week.moveDish(from: night.id, to: target.id) {
                    await onMoved()
                    dismiss()
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(day).font(.foonHeadline).foregroundStyle(Palette.ink)
                Text(Self.name(of: target)).font(.foonBody).foregroundStyle(.secondary)
                if let reason {
                    Text(reason).font(.foonCaption).foregroundStyle(.secondary)
                } else {
                    if option.isTrade {
                        Text("Trades places with \(Self.name(of: night))")
                            .font(.foonCaption).foregroundStyle(.secondary)
                    }
                    flags(arriving, caption: String(localized: "\(Self.name(of: night)) here"))
                    flags(leaving, caption: String(localized: "\(Self.name(of: target)) on \(DayCardText.dayLabel(for: night.date, today: week.todayDay, calendar: settings.dayCalendar))"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(option.blocker != nil || week.isBuilding)
        .accessibilityLabel(SwapRow.label(day, allergies: AllergyCheck(flags: arriving.flags + leaving.flags,
                                                                       note: arriving.note ?? leaving.note),
                                          details: [Self.name(of: target)] + [reason].compactMap { $0 }))
    }

    @ViewBuilder
    private func flags(_ check: AllergyCheck, caption: String) -> some View {
        if !check.flags.isEmpty || check.note != nil {
            Text(caption).font(.foonCaption).foregroundStyle(.secondary)
            AllergyChips(check: check)
        }
    }

    /// What a night holds, in words.
    private static func name(of night: WeekNight) -> String {
        night.mealName ?? night.quickPick.map(DayCardText.quickPickLabel) ?? String(localized: "Nothing planned")
    }
}

@MainActor
private func moveDishPreview() -> some View {
    let household = HouseholdStore.preview()
    let tacos = LibraryMeal.sampleLibrary[0]
    let today = CalendarDay(Date.now, calendar: .current)
    let nights = (0..<7).map { offset -> WeekNight in
        WeekNight(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(offset)") ?? UUID(), date: today.adding(days: offset),
                  effort: offset == 5 ? .event : .normal, dinnerTime: "18:00",
                  mealID: offset == 0 ? tacos.id : nil, mealName: offset == 0 ? tacos.name : nil,
                  quickPick: offset == 3 ? .takeout : nil, locked: offset == 2,
                  attendance: Dictionary(uniqueKeysWithValues: Member.sampleFamily.map { ($0.id, true) }))
    }
    var client = WeekClient.preview(started: true)
    let sample = Week(planID: UUID(), start: today, approvedAt: nil, nights: nights)
    client.week = { _, _ in sample }
    let week = WeekStore(householdID: Household.sample.id, client: client)
    return MoveDishSheet(nightID: nights[0].id)
        .environment(household)
        .environment(week)
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .task {
            await household.load()
            await week.load(settings: HouseholdSettings())
        }
}

#Preview { moveDishPreview() }
#Preview("Dark") { moveDishPreview().preferredColorScheme(.dark) }
#Preview("AX2") { moveDishPreview().dynamicTypeSize(.accessibility2) }
