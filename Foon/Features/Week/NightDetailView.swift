import SwiftUI

/// One night in full: what's for dinner and its allergy flags, who's home, effort, and the lock. Planners change it;
/// everyone sees it. Tonight's dish can be cooked from here. Swap sits beside More, which holds what's used now
/// and then (#385).
struct NightDetailView: View {
    @Environment(WeekStore.self) private var week
    @Environment(HouseholdStore.self) private var household
    @Environment(LibraryStore.self) private var library
    @Environment(DinnerStore.self) private var dinnerStore
    @Environment(\.dismiss) private var dismiss
    let nightID: UUID
    let canPlan: Bool
    @Environment(IdeasStore.self) private var ideas: IdeasStore?
    @Environment(PlanActivityStore.self) private var activity: PlanActivityStore?
    @Environment(PollStore.self) private var polls: PollStore?
    @Environment(CalendarBusyStore.self) private var calendarBusy: CalendarBusyStore?
    @State private var swapping = false
    @State private var moving = false
    @State private var choosingLeftovers = false
    @State private var startingPoll = false
    @State private var rescuing = false
    @State private var pollStarted = false
    @State private var cooking: LibraryMeal?

    private var night: WeekNight? { week.week?.nights.first { $0.id == nightID } }

    var body: some View {
        NavigationStack {
            if let night {
                form(night)
                    .navigationTitle(DayCardText.dayLabel(for: night.date, today: week.todayDay))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
            } else {
                ContentUnavailableView("Night not found", systemImage: "calendar")
            }
        }
    }

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    private func isTonight(_ night: WeekNight) -> Bool { night.date == week.todayDay }

    /// Tonight, before dinner's logged: what can we make, for anyone, and a vote when there are at least two people
    /// to ask. One poll at a time: an open one is on This Week.
    private func actions(_ night: WeekNight) -> TonightSheet.Actions {
        let logged = dinnerStore.logs.contains(where: { $0.nightID == night.id })
        let offersRescue = TonightRescue.offers(night: night, logged: logged,
                                                isAway: night.readsAway(in: settings.awayDates, today: week.todayDay),
                                                today: week.todayDay)
        let offersPoll = polls != nil && isTonight(night) && !logged
            && polls?.poll(for: night.id)?.isOpen(at: .now) != true
            && PollRules.voters(on: night, members: household.visibleMembers).count >= 2
        let nights = week.week?.nights ?? []
        let isDoubled = DoubleIt.leftoversNight(of: night, in: nights) != nil
            || nights.contains { $0.id == night.leftoversFrom }
        let canDouble = week.layout.map { DoubleIt.canDouble(night, in: $0) } ?? false
        let hasSteps = TonightSheet.hasRecipe(night, meal: night.mealID.flatMap(library.meal))
        let canMove = MoveDish.canMove(night, today: week.todayDay, away: settings.awayDates,
                                       logged: Set(dinnerStore.logs.map(\.nightID)))
        return TonightSheet.actions(canPlan: canPlan, isTonight: isTonight(night), dishHasSteps: hasSteps,
                                    offersRescue: offersRescue, offersPoll: offersPoll, canDouble: canDouble,
                                    isDoubled: isDoubled, canMove: canMove)
    }

    /// The night card's allergy lines, from the card's own model, for whoever's home.
    private func warnings(_ night: WeekNight) -> [String] {
        let model = WeekStore.planCard(for: night, nights: week.week?.nights ?? [], members: household.visibleMembers,
                                       library: library.meals, allergies: library.allergies, settings: settings,
                                       today: week.todayDay, minuteNow: settings.minuteOfDay(),
                                       isAway: night.readsAway(in: settings.awayDates, today: week.todayDay),
                                       lookup: week.lookup(library.lookup))
        return TonightSheet.warnings(model.badges)
    }

    private func isBusy(_ night: WeekNight) -> Bool {
        calendarBusy?.suggestions(nights: week.week?.nights ?? [], settings: settings).contains(night.id) == true
    }

    /// Calendar awareness (#64): the same suggestion as the card, accepted through the usual effort change.
    @ViewBuilder
    private func busySuggestion(_ night: WeekNight) -> some View {
        if let calendarBusy, isBusy(night) {
            Button("Busy evening? Mark it rushed", systemImage: "calendar.badge.clock") {
                Task { await week.setEffort(.rushed, nightID: night.id) }
            }
            .tint(Palette.paprika)
            .accessibilityHint("Changes the night's effort to rushed")
            Button("Not this time", systemImage: "xmark") { calendarBusy.dismiss(night.id) }
                .tint(.secondary)
                .accessibilityHint("Hides this suggestion for this night")
        }
    }

    private func form(_ night: WeekNight) -> some View {
        let shown = actions(night)
        return Form {
            Group {
                Section {
                    NightDishCard(dish: dishCard(night), warnings: warnings(night), startCooking: shown.startCooking
                                  ? { cooking = night.mealID.flatMap(library.meal) } : nil)
                    // The dish opens its recipe for whoever's cooking (#267); one gone from the library has none.
                    if let mealID = night.mealID, library.meal(mealID) != nil {
                        NavigationLink("Meal detail") { MealDetailView(mealID: mealID, canEdit: canPlan) }
                            .accessibilityHint(String(localized: "Opens the recipe"))
                    }
                } header: {
                    Text(DayCardText.dateLabel(for: night.date))
                }

                if shown.swap || !shown.more.isEmpty {
                    actionRow(night, actions: shown)
                }

                NightNoteSection(night: night)

                Section {
                    WhoIsHomeGrid(people: household.visibleMembers.compactMap { member in
                        night.attendance[member.id].map { WhoIsHomeGrid.Person(member: member, home: $0) }
                    }, onToggle: canPlan ? { member in
                        Task { await week.toggleAttendance(nightID: night.id, memberID: member.id) }
                    } : nil)
                } header: {
                    Text("Who's home")
                } footer: {
                    if canPlan { Text("Tap someone to change it.") }
                }

                Section {
                    LabeledContent("Effort") {
                        EffortMenu(effort: night.effort, onChange: canPlan ? { effort in
                            Task { await week.setEffort(effort, nightID: night.id) }
                        } : nil)
                    }
                    if canPlan { busySuggestion(night) }
                    if let time = night.dinnerTime {
                        LabeledContent("Dinner at", value: String(time.prefix(5)))
                    }
                    if canPlan {
                        Toggle("Lock this night", isOn: Binding(
                            get: { night.locked },
                            set: { _ in Task { await week.toggleLock(nightID: night.id) } }
                        ))
                    }
                } header: {
                    Text("Dinner plan")
                } footer: {
                    if canPlan {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            if isBusy(night) {
                                Text("Your calendar has plans around dinner. Nothing changes unless you tap.")
                            }
                            Text("Build my week and shuffles leave locked nights as they are.")
                        }
                    }
                }

                NightClaimSection(night: night, canPlan: canPlan)

                doubledNote(night)

                dinnerJobs(night)

                NightChangesSection(night: night, canPlan: canPlan, onUndone: { await syncIdeas(undone: night.id) },
                                    onMoveUndone: {
                                        await ideas?.load()
                                        await syncIdeas()
                                    })

                if let message = week.errorMessage {
                    Section { Text(message).font(.foonBody).foregroundStyle(.red) }
                }
            }
            .foonRows()
        }
        .foonGrouped()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sheet(isPresented: $swapping) {
            SwapSheet(nightID: nightID)
        }
        // Requests read again first: the server moved the planned one with its dish, and a stale copy would send it back to open.
        .sheet(isPresented: $moving) {
            MoveDishSheet(nightID: nightID) {
                await ideas?.load()
                await syncIdeas()
                await activity?.load()
            }
        }
        // Up here and not with its button, which goes when someone else's poll opens: the 30-second refresh keeps running behind
        // the sheet, and it would close on whoever's still choosing. This screen leaves once the sheet has, so the vote is in view.
        .sheet(isPresented: $startingPoll, onDismiss: {
            if pollStarted { dismiss() }
        }) {
            StartPollSheet(nightID: nightID) { pollStarted = true }
        }
        // Asking the family from here starts a poll too, and this screen steps aside for it the same way.
        .sheet(isPresented: $rescuing, onDismiss: {
            if pollStarted { dismiss() }
        }) {
            RescueSheet(nightID: nightID) { pollStarted = true }
        }
        .confirmationDialog("Which night for the leftovers?", isPresented: $choosingLeftovers,
                            titleVisibility: .visible) {
            ForEach(week.layout.map { DoubleIt.choices(for: night, in: $0) } ?? []) { later in
                Button(leftoversChoice(later)) {
                    Task {
                        if await week.doubleIt(nightID: night.id, leftoversNightID: later.id) { await syncIdeas() }
                        await activity?.load()
                    }
                }
            }
        } message: {
            Text(DoubleIt.listNote(approved: week.week?.approvedAt != nil))
        }
        #if os(iOS)
        .fullScreenCover(item: $cooking) { meal in cookMode(meal, night: night) }
        #else
        .sheet(item: $cooking) { meal in cookMode(meal, night: night) }
        #endif
        // Again when the swap sheet closes, by when its write has landed. The pick shows before it does.
        .task(id: swapping) {
            if !swapping { await activity?.load() }
        }
    }

    /// Whose turn it is, when the household uses jobs.
    @ViewBuilder
    private func dinnerJobs(_ night: WeekNight) -> some View {
        let settings = household.household?.planningSettings ?? HouseholdSettings()
        let members = household.visibleMembers
        let rows = DinnerJobs.rows(
            for: night,
            in: DinnerJobs.forWeek(nights: week.week?.nights ?? [], settings: settings.dinnerJobs, members: members,
                                   claims: dinnerStore.claims, away: settings.awayDates, today: week.todayDay),
            members: members, today: week.todayDay)
        if !rows.isEmpty {
            Section {
                DinnerJobRows(rows: rows, candidates: DinnerJobs.candidates(for: night, members: members), canPlan: canPlan) { job, member in
                    Task {
                        await week.setJobPick(job, to: member, nightID: night.id)
                        await activity?.load()
                    }
                }
            } header: {
                Text("Dinner jobs")
            } footer: {
                if canPlan {
                    Text("Tap a job to pick someone else for this night only. The turns carry on after it.")
                } else {
                    Text("Can't do it tonight? Just trade. Foon doesn't keep score.")
                }
            }
        }
    }

    /// Everyone sees what's doubled and where the leftovers are. Double it and its Undo are under More.
    @ViewBuilder
    private func doubledNote(_ night: WeekNight) -> some View {
        let nights = week.week?.nights ?? []
        if let later = DoubleIt.leftoversNight(of: night, in: nights) {
            Section {
                Text(DoubleIt.doubledText(leftoversOn: later, today: week.todayDay))
            } header: {
                Text("Cook once, eat twice")
            } footer: {
                if canPlan, week.week?.approvedAt != nil {
                    Text("Update the list on This Week after undoing, to go back to the regular amounts.")
                }
            }
        } else if let source = nights.first(where: { $0.id == night.leftoversFrom }),
                  let note = DoubleIt.leftoversNote(from: source) {
            Section {
                Text(note)
            } header: {
                Text("Cook once, eat twice")
            } footer: {
                if canPlan, week.week?.approvedAt != nil {
                    Text("Update the list on This Week after undoing, to go back to the regular amounts.")
                }
            }
        }
    }

    /// Swap beside More, as two pills under the dish.
    private func actionRow(_ night: WeekNight, actions: TonightSheet.Actions) -> some View {
        HStack(spacing: Spacing.s) {
            if actions.swap {
                Button("Swap", systemImage: "arrow.triangle.2.circlepath") { swapping = true }
                    .buttonStyle(.pill(.tinted))
                    .disabled(week.isBuilding)
            }
            if !actions.more.isEmpty {
                Menu {
                    ForEach(actions.more, id: \.self) { item in moreButton(item, night: night) }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(.pill(.tinted))
            }
            Spacer(minLength: 0)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder
    private func moreButton(_ item: TonightSheet.MoreAction, night: WeekNight) -> some View {
        switch item {
        case .rescue:
            Button("What can we make?", systemImage: "lifepreserver") { rescuing = true }
                .accessibilityHint("Shows a few quick ideas from what's in the house")
        case .poll:
            Button("Vote on dinner", systemImage: "checklist") { startingPoll = true }
                .accessibilityHint("Starts a quick vote on what's for dinner")
        case .move:
            let none = !MoveDish.options(for: night, in: week.week?.nights ?? [], today: week.todayDay, away: settings.awayDates,
                                         logged: Set(dinnerStore.logs.map(\.nightID))).contains { $0.blocker == nil }
            Button(none ? "Move to another night: none is free" : "Move to another night", systemImage: "arrow.left.arrow.right") {
                moving = true
            }
            .disabled(week.isBuilding || none)
            .accessibilityHint("Puts this dinner on another night this week, trading places if there's one there")
        case .doubleIt:
            let none = week.layout.map { DoubleIt.choices(for: night, in: $0).isEmpty } ?? true
            Button(none ? "Double it: no later night is free" : "Double it", systemImage: "square.on.square") {
                choosingLeftovers = true
            }
            .disabled(week.isBuilding || none)
            .accessibilityHint("Cook twice as much, and plan a night off later this week")
        case .undoDouble:
            Button("Undo Double it", systemImage: "arrow.uturn.backward") {
                Task {
                    if await week.undoDouble(nightID: night.id) { await syncIdeas() }
                    await activity?.load()
                }
            }
            .disabled(week.isBuilding)
            .accessibilityHint("Goes back to what the leftovers night held, and the regular amounts")
        }
    }

    /// Cook mode for tonight's dish: its flags and serving notes for who's home.
    private func cookMode(_ meal: LibraryMeal, night: WeekNight) -> some View {
        CookModeView(meal: meal,
                     allergies: CookAllergies.check(meal: meal, tonight: night, library: library.meals,
                                                    allergies: library.allergies, lookup: week.lookup(library.lookup)),
                     servingNotes: ServingNotes.lines(library.servingNotes, mealID: meal.id, home: night.home,
                                                      members: household.visibleMembers),
                     notesAreTonight: true)
    }

    private func leftoversChoice(_ later: WeekNight) -> String {
        let day = DayCardText.dayLabel(for: later.date, today: week.todayDay)
        guard later.isPlanned, later.quickPick != .leftovers else { return day }
        return String(localized: "\(day): replaces \(PlanIt.currentPick(later))",
                      comment: "Double it, choosing the leftovers night: the night and what's planned there now")
    }

    /// A dish that leaves a night takes its request back to open, as after a swap.
    private func syncIdeas(undone: UUID? = nil) async {
        await ideas?.sync(with: week.week, today: week.todayDay, requestNights: week.requestNights, away: week.awayDates,
                          undoneNight: undone)
    }

    private func dishCard(_ night: WeekNight) -> NightDishCard.Dish {
        if let mealID = night.mealID, let name = night.mealName {
            return .meal(name: name,
                         sides: DayCardText.sidesLabel(library.meal(mealID).map(library.sideNames(for:)) ?? []))
        }
        if let pick = night.quickPick { return .quickPick(DayCardText.quickPickLabel(pick)) }
        return .nothing
    }
}
