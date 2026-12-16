import SwiftUI

/// Who changed what on the plan, for everyone in the family (Family → Plan activity). Undo lives on the night itself.
struct PlanActivityView: View {
    @Environment(PlanActivityStore.self) private var activity
    @Environment(HouseholdStore.self) private var household

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    var body: some View {
        let calendar = settings.dayCalendar
        let today = settings.today()
        List {
            Group {
                if let message = activity.errorMessage {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
                if activity.hasLoaded, activity.entries.isEmpty {
                    ContentUnavailableView("No changes yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("When someone changes the plan, it shows here."))
                }
                Section {
                    ForEach(activity.entries) { entry in
                        PlanChangeRow(line: PlanChangeText.line(entry, members: household.members, today: today, calendar: calendar),
                                      at: entry.changes[0].createdAt)
                    }
                } footer: {
                    if !activity.entries.isEmpty {
                        Text("The last eight weeks. To undo a change, open that night on This Week.")
                    }
                }
            }
            .foonRows()
        }
            .foonGrouped()
        .navigationTitle("Plan activity")
        .refreshable { await activity.load() }
        .task { await activity.load() }
    }
}

/// One change: what happened, and when.
struct PlanChangeRow: View {
    let line: String
    let at: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(line).font(.foonBody)
            Text(at, format: .relative(presentation: .named)).font(.foonCaption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A night's recent changes, for everyone; planners can undo the last pick if it's still safe to, and anyone the last note.
struct NightChangesSection: View {
    @Environment(PlanActivityStore.self) private var activity: PlanActivityStore?
    @Environment(HouseholdStore.self) private var household
    @Environment(WeekStore.self) private var week
    @Environment(DinnerStore.self) private var dinner
    @Environment(LibraryStore.self) private var library
    let night: WeekNight
    let canPlan: Bool
    /// After an undo saved: a dish leaving the night takes its request back to open.
    let onUndone: () async -> Void
    /// After a move was undone: the requests read again, since the server moved them with their dishes.
    var onMoveUndone: () async -> Void = {}

    private static let shown = 5

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    var body: some View {
        let changes = activity?.changes(on: night.id) ?? []
        if !changes.isEmpty {
            let today = week.todayDay
            let calendar = settings.dayCalendar
            Section {
                ForEach(changes.prefix(Self.shown)) { change in
                    PlanChangeRow(line: PlanChangeText.line(change, members: household.members, today: today, calendar: calendar),
                                  at: change.createdAt)
                }
                if canPlan, let last = PlanActivity.newestPickChange(in: changes),
                   PlanActivity.canUndo(last, on: night, nights: week.week?.nights ?? [],
                                        isLogged: dinner.log(for: night.id) != nil, away: settings.awayDates, today: today,
                                        library: library.meals) {
                    Button(PlanChangeText.undoTitle(last), systemImage: "arrow.uturn.backward") {
                        Task {
                            if await week.undoChange(last) { await onUndone() }
                            await activity?.load()
                        }
                    }
                    .tint(Palette.paprika)
                    .disabled(week.isBuilding || week.undoing.contains(night.id))
                    .accessibilityHint("Puts back what this night held before its last change")
                } else if canPlan, let last = changes.first, let other = PlanActivity.partner(of: last, in: activity?.changes ?? []),
                          PlanActivity.canUndoMove(last, among: activity?.changes ?? [], nights: week.week?.nights ?? [],
                                                   logged: Set(dinner.logs.map(\.nightID)), away: settings.awayDates,
                                                   today: today, library: library.meals) {
                    Button(PlanChangeText.undoMoveTitle(last, other, today: today, calendar: calendar),
                           systemImage: "arrow.uturn.backward") {
                        Task {
                            if await week.undoChange(last, partner: other) { await onMoveUndone() }
                            await activity?.load()
                        }
                    }
                    .tint(Palette.paprika)
                    .disabled(week.isBuilding || week.undoing.contains(night.id) || week.undoing.contains(other.nightID))
                    .accessibilityHint("Puts both nights back to what they held before the move")
                }
                // Anyone may write a note, so anyone may take back the newest one.
                if let note = PlanActivity.canUndoNote(changes, on: night, today: today) {
                    Button(PlanChangeText.undoNoteTitle(note), systemImage: "arrow.uturn.backward") {
                        Task {
                            await week.undoNote(note)
                            await activity?.load()
                        }
                    }
                    .tint(Palette.paprika)
                    .disabled(week.isBuilding || week.undoing.contains(night.id))
                    .accessibilityHint("Puts the note back to what it said before")
                }
                // Handing a job over is a planner's, so a planner takes it back.
                if canPlan, let job = PlanActivity.canUndoJob(changes, on: night, today: today) {
                    Button(PlanChangeText.undoJobTitle(job), systemImage: "arrow.uturn.backward") {
                        Task {
                            await week.undoJobPick(job)
                            await activity?.load()
                        }
                    }
                    .tint(Palette.paprika)
                    .disabled(week.isBuilding || week.undoing.contains(night.id))
                    .accessibilityHint("Puts the dinner jobs back to what they were before")
                }
            } header: {
                Text("Recent changes")
            }
        }
    }
}

#Preview("Plan activity") {
    let store = HouseholdStore.preview()
    NavigationStack { PlanActivityView() }
        .environment(store)
        .environment(PlanActivityStore(householdID: Household.sample.id, client: .preview(started: true)))
        .task { await store.load() }
}

#Preview("On a night") {
    @Previewable @State var store = HouseholdStore.preview()
    let change = PlanChange.samples[0]
    let night = WeekNight(id: change.nightID, date: change.nightDate, effort: .normal, mealID: change.after.mealID,
                          mealName: change.after.mealName, locked: true, attendance: [:])
    let activity: PlanActivityStore = {
        var client = WeekClient.preview(started: true)
        client.planChanges = { _ in [change] }
        return PlanActivityStore(householdID: Household.sample.id, client: client)
    }()
    Form {
        NightChangesSection(night: night, canPlan: true) {}
    }
    .environment(store)
    .environment(activity)
    .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
    .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
    .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
    .task {
        await store.load()
        await activity.load()
    }
}

#Preview("After a move") { afterAMovePreview() }
#Preview("After a move, dark") { afterAMovePreview().preferredColorScheme(.dark) }
#Preview("After a move, AX2") { afterAMovePreview().dynamicTypeSize(.accessibility2) }

@MainActor
private func afterAMovePreview() -> some View {
    let store = HouseholdStore.preview()
    let today = CalendarDay(Date.now, calendar: .current)
    let tacos = LibraryMeal.sampleLibrary[0]
    let ann = Member.sampleFamily[0].id
    let monday = WeekNight(id: UUID(), date: today.adding(days: 1), effort: .normal, dinnerTime: "18:00", mealID: nil,
                           mealName: nil, quickPick: nil, locked: false, attendance: [:])
    let tuesday = WeekNight(id: UUID(), date: today.adding(days: 2), effort: .normal, dinnerTime: "18:00", mealID: tacos.id,
                            mealName: tacos.name, quickPick: nil, locked: false, attendance: [:])
    let held = PlanChange.Held(mealID: tacos.id, mealName: tacos.name)
    let moved = [
        PlanChange(id: 2, nightID: tuesday.id, nightDate: tuesday.date, actorID: ann, kind: .move, after: held,
                   afterLocked: false, restorable: false, createdAt: .now.addingTimeInterval(-600)),
        PlanChange(id: 1, nightID: monday.id, nightDate: monday.date, actorID: ann, kind: .move, before: held,
                   afterLocked: false, restorable: false, createdAt: .now.addingTimeInterval(-600))
    ]
    var client = WeekClient.preview(started: true)
    client.planChanges = { _ in moved }
    let sample = Week(planID: UUID(), start: today, approvedAt: nil, nights: [monday, tuesday])
    client.week = { _, _ in sample }
    let activity = PlanActivityStore(householdID: Household.sample.id, client: client)
    let week = WeekStore(householdID: Household.sample.id, client: client)
    return Form {
        NightChangesSection(night: tuesday, canPlan: true) {}
    }
    .environment(store)
    .environment(activity)
    .environment(week)
    .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
    .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
    .task {
        await store.load()
        await week.load(settings: HouseholdSettings())
        await activity.load()
    }
}
