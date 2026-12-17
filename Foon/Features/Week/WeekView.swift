import SwiftData
import SwiftUI

/// This Week (docs/spec.md → Day cards): tonight on top, the rest of the week below, past nights tucked away.
/// Planners shape each night on its card or in its detail; everyone else sees the same cards read-only.
struct WeekView: View {
    @Environment(WeekStore.self) private var week
    @Environment(HouseholdStore.self) private var household
    @Environment(SubscriptionStore.self) private var subscription
    @Environment(LibraryStore.self) private var library
    @Environment(DinnerStore.self) private var dinner
    @Environment(IdeasStore.self) private var ideas
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.showTab) private var showTab
    @Query(filter: #Predicate<CachedListItem> { $0.checkedAt == nil }) private var openListItems: [CachedListItem]
    @Query private var cachedItems: [CachedItem]
    @Environment(SyncService.self) private var sync: SyncService?
    @Environment(ReminderStore.self) private var reminders: ReminderStore?
    @Environment(ReminderRouter.self) private var router: ReminderRouter?
    @Environment(CalendarBusyStore.self) private var calendarBusy: CalendarBusyStore?
    @State private var isApproving = false
    @State private var openNight: UUID?
    @State private var swappingNight: UUID?
    @State private var rescuingNight: UUID?
    @State private var openRecipe: UUID?
    @State private var showingTraditions = false
    @State private var browsingIdeas = false
    @State private var showingPast = false
    /// The week a tapped "Rate this week's dinners" is about.
    @State private var roundupWeek: CalendarDay?
    @State private var recap = WeekRecapStore()
    @State private var yearRecap = YearRecapStore()

    private var canPlan: Bool {
        subscription.canEdit(asPlanner: LibraryStore.canEdit(me: household.me, isOwner: household.household?.owner == household.userID))
    }

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    var body: some View {
        @Bindable var week = week
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    UnderlineTabs(options: [.init(value: false, title: String(localized: "This week")),
                                            .init(value: true, title: String(localized: "Next week"))],
                                  selection: $week.showingNextWeek)
                    if week.isShowingLastRead { OfflineWeekLine(asOf: week.offlineAsOf) }
                    if reminders?.shouldAsk == true { ReminderAskCard() }
                    if reminders?.shouldOfferRatingsBack == true { RatingsBackCard() }
                    if !week.showingNextWeek {
                        YearRecapCardSection(store: yearRecap, today: week.todayDay)
                        WeekRecapSection(store: recap)
                        RequestNewsSection()
                        ClaimNewsSection()
                        CheckInNewsSection(swap: { swappingNight = $0 })
                        CheckInSection()
                        TonightPollSection()
                        DinnerPromptsSection()
                    }
                    if let message = week.errorMessage {
                        Text(message).font(.callout).foregroundStyle(.red)
                    }
                    if let note = week.pivotNote {
                        HStack {
                            Label(note, systemImage: "cart.badge.plus").font(.foonCaption).foregroundStyle(Palette.ink)
                            Spacer(minLength: 0)
                            Button("Dismiss", systemImage: "xmark") { week.notePivot(nil) }
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                                .buttonStyle(.borderless)
                                .tint(.secondary)
                        }
                    }
                    if openNight == nil, let message = dinner.claimMessage {
                        Text(message).font(.callout).foregroundStyle(.red)
                    }
                    content
                }
                .padding()
            }
            .background(Palette.cream)
            .navigationTitle("This Week")
            .toolbar { cart }
            .refreshable { await load() }
            .modifier(TonightPollRefresh())
            .sheet(item: Binding(get: { openNight.map(NightID.init) }, set: { openNight = $0?.id })) { night in
                NightDetailView(nightID: night.id, canPlan: canPlan)
            }
            .sheet(item: Binding(get: { openRecipe.map(MealRef.init) }, set: { openRecipe = $0?.id })) { meal in
                RecipeSheet(mealID: meal.id, canEdit: canPlan)
            }
            .sheet(item: Binding(get: { swappingNight.map(NightID.init) }, set: { swappingNight = $0?.id })) { night in
                SwapSheet(nightID: night.id)
            }
            .sheet(item: Binding(get: { rescuingNight.map(NightID.init) }, set: { rescuingNight = $0?.id })) { night in
                RescueSheet(nightID: night.id)
            }
            .sheet(item: Binding(get: { roundupWeek.map(RoundupWeek.init) }, set: { roundupWeek = $0?.week })) { roundup in
                RatingRoundupSheet(week: roundup.week)
            }
            .sheet(isPresented: $showingTraditions) {
                TraditionsView()
            }
            .sheet(isPresented: $browsingIdeas) {
                CatalogBrowserView(canAdd: true)
            }
        }
        .task(id: LoadKey(householdID: household.household?.id, next: week.showingNextWeek,
                          weekStart: settings.weekStart, today: week.todayDay, away: settings.awayDates,
                          dinnerTime: settings.dinnerTime)) {
            await load()
        }
        .task(id: CalendarKey(isOn: calendarBusy?.isOn == true,
                              range: CalendarBusy.readRange(nights: week.week?.nights ?? [], settings: settings,
                                                            now: .now))) {
            await refreshCalendar()
        }
        .onChange(of: router?.route, initial: true) { _, route in
            if let route { open(route) }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back in the foreground, possibly on a new day or a new week.
            // The household too: another planner may have changed the away dates, and it otherwise only reloads at launch.
            if phase == .active {
                Task {
                    await household.refreshQuietly()
                    await load()
                    // The calendar may have changed while Foon was away, with the same nights showing.
                    await refreshCalendar()
                }
            }
        }
        .onChange(of: week.awayRefusals) {
            Task { await household.refreshQuietly() }
        }
        .onChange(of: dinner.claimRefusals) {
            // This phone was behind: show the night and the away dates as they are, not just the message.
            Task {
                await household.refreshQuietly()
                await week.refresh()
            }
        }
        .onChange(of: household.members) { _, members in
            // Someone joined or left, maybe on another phone: their allergies come and go with them.
            Task { await library.refreshReactions(members: members) }
            if canPlan, !household.isShowingCopy { Task { await week.fillInMissing(members: members) } }
        }
    }

    /// Where a tapped notification goes. A night the week no longer has says so in its own sheet.
    private func open(_ route: ReminderRoute) {
        if route.tab != .week { return }  // That tab takes it.
        router?.clear()
        let nextWeek = WeekMath.start(of: settings.today(), weekStart: settings.weekStart, calendar: settings.dayCalendar)
            .adding(days: 7, calendar: settings.dayCalendar)
        switch route {
        case .week(let day):
            week.showingNextWeek = day >= nextWeek
        case .night(let night, let day):
            week.showingNextWeek = day >= nextWeek
            openNight = night
        case .swap(let night, let day):
            week.showingNextWeek = day >= nextWeek
            if canPlan { swappingNight = night } else { openNight = night }
        case .dinnerCard, .rate, .checkIn:
            week.showingNextWeek = false
        case .roundup(let start):
            week.showingNextWeek = false
            roundupWeek = start
        case .lists, .ideas, .family:
            break
        }
    }

    private struct RoundupWeek: Identifiable {
        let week: CalendarDay
        var id: String { week.isoString }
    }

    private struct NightID: Identifiable {
        let id: UUID
    }

    private struct MealRef: Identifiable {
        let id: UUID
    }

    /// Turning calendar awareness on in Family, another week showing, or a night's effort or who's home changing what
    /// could take a suggestion, reads the calendar again.
    private struct CalendarKey: Equatable {
        let isOn: Bool
        let range: DateInterval?
    }

    private struct LoadKey: Equatable {
        let householdID: UUID?
        let next: Bool
        let weekStart: Int
        let today: CalendarDay
        /// Changing them rewrites nights on the server, and changes what shows here.
        let away: [AwayDates]
        let dinnerTime: String
    }

    /// Waits for the household, so the first load uses its real shopping day.
    private func load() async {
        guard household.household != nil else { return }
        // Opened with no signal: swap the phone's copy for the real household as soon as there is one, also on a pull.
        if household.isShowingCopy { await household.refreshQuietly() }
        await reminders?.sendWaitingAnswers()
        week.readOffline(from: sync)
        // The library (allergy flags, sides, serving notes, and Build) loads alongside the week, not before it, for
        // everyone: members see the same flags and notes on the cards as planners.
        let loadsLibrary = library.needsFullLoad(holding: heldMeals)
        async let libraryLoad: Void = loadsLibrary ? library.load(members: household.members) : ()
        async let dinnerLoad: Void = dinner.load(settings: settings)
        async let ideasLoad: Void = ideas.load()
        async let recapLoad: Void = recap.load(client: household.client, household: household.household,
                                               members: household.members, today: week.todayDay)
        async let yearRecapLoad: Void = loadYearRecap()
        await week.load(settings: settings)
        await libraryLoad
        await dinnerLoad
        await ideasLoad
        await recapLoad
        await yearRecapLoad
        // The week it just read can hold a dish this phone hasn't read, and a card's note promises one pull is enough.
        if library.needsLoad(afterFullLoad: loadsLibrary, holding: heldMeals) {
            await library.load(members: household.members)
        } else if !loadsLibrary {
            // A full library load just read them; otherwise last night's answers count in the next build.
            await library.refreshReactions(members: household.members)
        }
        if canPlan, !household.isShowingCopy { await week.fillInMissing(members: household.members) }
    }

    /// Only in the days the year's card can show (December 26 through January 7), quiet on failure like the recap.
    private func loadYearRecap() async {
        let today = week.todayDay
        guard let id = household.household?.id, let year = YearRecap.cardYear(today: today) else { return }
        await yearRecap.load(client: household.client, householdID: id, year: year, today: today,
                             members: household.members)
    }

    /// Only planners change effort, so only their devices read the calendar.
    private func refreshCalendar() async {
        guard canPlan, let calendarBusy else { return }
        await calendarBusy.refresh(nights: week.week?.nights ?? [], settings: settings)
    }

    private var heldMeals: [UUID] { week.week?.nights.compactMap(\.mealID) ?? [] }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !settings.awayDates(inWeekOf: weekStart).isEmpty { awayNote }
        if let layout = week.layout {
            planned(layout)
        } else if week.isAwayForTheRestOfTheWeek {
            ContentUnavailableView(week.showingNextWeek ? "You're away next week" : "You're away for the rest of this week",
                                   systemImage: "airplane",
                                   description: Text("Nothing to plan or shop for. Enjoy it."))
                .frame(minHeight: 240)
        } else if !week.hasLoaded && week.isLoading {
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        } else {
            emptyState
        }
    }

    /// Everyone sees why those nights are empty; planners change the dates in Family.
    private var awayNote: some View {
        let dates = settings.awayDates(inWeekOf: weekStart).map { $0.summary(today: week.todayDay) }.joined(separator: ", ")
        return Label {
            Text("Away \(dates). Foon won't plan dinners for those nights or add them to the list.")
        } icon: {
            Image(systemName: "airplane")
        }
        .font(.foonCaption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func planned(_ layout: WeekLayout) -> some View {
        if canPlan, layout.progress == .unplanned, !layout.plannable.isEmpty {
            needsConnectionNote
            Button { Task { await build() } } label: {
                Label("Build my week", systemImage: "wand.and.stars")
            }
            .buttonStyle(.pill(.prominent, fullWidth: true))
            .disabled(week.isBuilding || household.isShowingCopy)
        } else if canPlan, layout.progress == .partlyPlanned {
            needsConnectionNote
            ViewThatFits(in: .horizontal) {
                HStack {
                    openNightsLabel(layout.emptyNights.count)
                    Spacer()
                    fillRemainingButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    openNightsLabel(layout.emptyNights.count)
                    fillRemainingButton
                }
            }
        }
        let unfillable = layout.emptyNights.filter { week.unfillableNights.contains($0.id) }.count
        if canPlan, library.hasLoaded, unfillable > 0 {
            smallLibrary(unfillable: unfillable, planned: Set(layout.ahead.compactMap(\.mealID)))
        }
        if canPlan, let nudge = layout.varietyNudge {
            Label(nudge.text(nextWeek: week.showingNextWeek), systemImage: "repeat")
                .font(.foonCaption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let tonight = layout.tonight { card(tonight) }
        nightRows(layout.upcoming)
        if canPlan, layout.offersApprove(approved: week.week?.approvedAt != nil) {
            approveSection(layout)
        }
        if !layout.past.isEmpty {
            DisclosureGroup(isExpanded: $showingPast) {
                nightRows(layout.past).padding(.top, 8)
            } label: {
                Text(earlierText(layout.past.count)).font(.foonHeadline).foregroundStyle(Palette.ink)
            }
            .tint(Palette.paprika)
        }
    }

    /// Only beside a planning button that's off on the phone's copy (#428), not on a week with nothing left to plan.
    @ViewBuilder
    private var needsConnectionNote: some View {
        if household.isShowingCopy {
            Label("Needs a connection to plan the week", systemImage: "wifi.slash")
                .font(.foonCaption)
                .foregroundStyle(.secondary)
        }
    }

    private func openNightsLabel(_ count: Int) -> some View {
        Text(openNightsText(count)).font(.foonCaption).foregroundStyle(.secondary)
    }

    private var fillRemainingButton: some View {
        Button("Fill remaining nights") { Task { await fillRemaining() } }
            .font(.foonHeadline)
            .tint(Palette.paprika)
            .frame(minHeight: Metrics.minTapHeight)
            .disabled(week.isBuilding || household.isShowingCopy)
    }

    /// Later nights sit on the page itself, divided by hairlines: only tonight gets a card.
    private func nightRows(_ nights: [WeekNight]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(nights.enumerated()), id: \.element.id) { index, night in
                if index > 0 { Divider() }
                card(night)
            }
        }
    }

    private func card(_ night: WeekNight) -> some View {
        let isAway = night.readsAway(in: settings.awayDates, today: week.todayDay)
        var model = WeekStore.planCard(for: night, nights: week.week?.nights ?? [], members: household.visibleMembers,
                                       library: library.meals, allergies: library.allergies, settings: settings,
                                       today: week.todayDay, minuteNow: settings.minuteOfDay(), sides: sideNames,
                                       notes: { meal, home in
                                           ServingNotes.lines(library.servingNotes, mealID: meal, home: home,
                                                              members: household.visibleMembers)
                                       }, isAway: isAway, lookup: week.lookup(library.lookup))
        let log = dinner.log(for: night.id)
        model.cook = isAway ? nil : NightClaims.cookLine(night: night, claims: dinner.claims, log: log,
                                                         members: household.visibleMembers, me: household.me?.id,
                                                         away: settings.awayDates, today: week.todayDay)
        model.jobs = DinnerJobs.lines(for: night, in: dinnerJobs, members: household.visibleMembers, today: week.todayDay)
        // An away night has nothing to open or change: planners shorten the dates in Family instead.
        return DayCard(model: model, today: week.todayDay, actions: canPlan && !isAway ? actions(for: night) : nil,
                       offer: claimOffer(for: night, log: log),
                       rescue: TonightRescue.offers(night: night, logged: log != nil, isAway: isAway,
                                                    today: week.todayDay) ? { rescuingNight = night.id } : nil,
                       busy: busySuggestion(for: night),
                       openRecipe: model.recipeMealID.map { id in { openRecipe = id } },
                       openNight: isAway ? nil : { openNight = night.id })
            .contentShape(Rectangle())
            .onTapGesture { if !isAway { openNight = night.id } }
            .accessibilityAction(named: Text("Open night")) { if !isAway { openNight = night.id } }
    }

    /// The calendar looks busy around this night's dinner. Accepting goes through the usual effort change.
    private func busySuggestion(for night: WeekNight) -> DayCard.BusySuggestion? {
        guard canPlan, let calendarBusy, busyNights.contains(night.id) else { return nil }
        return DayCard.BusySuggestion(markRushed: { Task { await week.setEffort(.rushed, nightID: night.id) } },
                                      dismiss: { calendarBusy.dismiss(night.id) })
    }

    private var busyNights: Set<UUID> {
        calendarBusy?.suggestions(nights: week.week?.nights ?? [], settings: settings) ?? []
    }

    /// Offering for yourself, right on the card. Pass the phone is in the night's detail.
    private func claimOffer(for night: WeekNight, log: DinnerLog?) -> DayCard.ClaimOffer? {
        guard let me = household.me,
              NightClaims.canClaim(me, night: night, claims: dinner.claims, log: log, members: household.visibleMembers,
                                   away: settings.awayDates, today: week.todayDay) else { return nil }
        return DayCard.ClaimOffer(title: ClaimText.offer(night.date, today: week.todayDay),
                                  isDisabled: dinner.saving.contains(night.id)) {
            Task { await dinner.claim(nightID: night.id, memberID: me.id) }
        }
    }

    /// The week's jobs, worked out from who's home and who offered to cook.
    private var dinnerJobs: [UUID: [DinnerJobs.Assignment]] {
        DinnerJobs.forWeek(nights: week.week?.nights ?? [], settings: settings.dinnerJobs, members: household.visibleMembers,
                           claims: dinner.claims, away: settings.awayDates, today: week.todayDay)
    }

    /// The weekly list for the nights still ahead: their meals and sides merged by item, minus what's in stock,
    /// plus low or out staples, with allergy notes for whoever's home.
    private func weeklyList(_ layout: WeekLayout) -> [WeeklyList.Line] {
        let stock = Dictionary(cachedItems.compactMap { item in item.stockState.map { (item.id, $0) } },
                               uniquingKeysWith: { first, _ in first })
        let staples = cachedItems.filter(\.keepOnHand).compactMap { item in
            item.stockState.map { WeeklyList.Staple(itemID: item.id, name: item.name, state: $0) }
        }
        let built = WeeklyList.build(nights: DoubleIt.listNights(layout, logged: Set(dinner.logs.map(\.nightID)), library: library.meals, allergies: library.allergies), library: library.meals, stock: stock, staples: staples,
                                allergies: library.allergies)
        return PivotGaps.weekly(built, open: openListItems.map(\.pivotLine), planID: week.week?.planID)
    }

    private func approveSection(_ layout: WeekLayout) -> some View {
        let lines = weeklyList(layout)
        let approved = week.week?.approvedAt != nil
        return VStack(spacing: 6) {
            Button { Task { await approve() } } label: {
                Label(approved ? approveText(lines.count, update: true) : approveText(lines.count, update: false),
                      systemImage: approved ? "arrow.triangle.2.circlepath" : "checkmark.seal")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(.prominent, tint: approved ? Palette.herb : Palette.paprika, fullWidth: true))
            // The list leans on the offline cache for stock and staples, so wait for its first sync.
            .disabled(isApproving || week.isBuilding || !library.hasLoaded || (sync != nil && sync?.lastPulled == nil))
            Text(!approved ? "Approving builds the weekly list from these nights."
                 : week.listNeedsUpdating ? "Something changed what to buy. Update the list."
                 : "Approved. Changed a night? Update the list.")
                .font(.foonCaption)
                .foregroundStyle(week.listNeedsUpdating && approved ? Palette.paprika : .secondary)
        }
    }

    /// Builds from the week as it is now: another planner may have doubled or swapped a night since this phone last looked,
    /// and these lines replace the week's own.
    private func approve() async {
        isApproving = true
        defer { isApproving = false }
        // Pull right away so the cart badge and Lists show the new list without waiting for Realtime.
        if await week.approveLatest(weeklyList) { await sync?.pullAfterApproving() }
    }

    private func approveText(_ count: Int, update: Bool) -> String {
        switch (update, count == 1) {
        case (false, true): String(localized: "Approve · 1 item")
        case (false, false): String(localized: "Approve · \(count) items")
        case (true, true): String(localized: "Update the list · 1 item")
        case (true, false): String(localized: "Update the list · \(count) items")
        }
    }

    /// Build left nights open rather than repeat a dish or break a rule, so offer a few starters to widen the choice.
    private func smallLibrary(unfillable: Int, planned: Set<UUID>) -> some View {
        let count = library.meals.filter(\.status.isInRotation).count
        let tooFew = LibraryQuery.unusedInRotation(library.meals, planned: planned) < unfillable
        return VStack(alignment: .leading, spacing: 10) {
            Group {
                if tooFew {
                    Text(count == 1 ? String(localized: "Your library has 1 meal")
                                    : String(localized: "Your library has \(count) meals"))
                } else {
                    Text(unfillable == 1 ? String(localized: "Nothing fit 1 night")
                                         : String(localized: "Nothing fit \(unfillable) nights"))
                }
            }
            .font(.foonHeadline)
            Text(tooFew ? String(localized: "Add a few family favorites so Foon can fill the week.")
                        : String(localized: "Add a few dishes to widen the choice, then fill the rest."))
                .font(.foonCaption)
                .foregroundStyle(.secondary)
            if let message = library.errorMessage {
                Text(message).font(.callout).foregroundStyle(.red)
            }
            ForEach(LibraryQuery.starterIdeas(library.catalog, library: library.meals, count: 3)) { dish in
                CatalogDishRow(dish: dish, canAdd: true)
            }
            Button("Browse ideas") { browsingIdeas = true }
                .font(.foonCaption)
                .tint(Palette.paprika)
        }
        .onAppear { library.clearError() }
        .onDisappear { library.clearError() }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.cardSurface))
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No plan yet", systemImage: "calendar.badge.plus")
        } description: {
            VStack(spacing: 8) {
                if canPlan {
                    Text("Foon drafts the week from your library and who's home each night. You can change any night.")
                    needsConnectionNote
                } else {
                    Text("Your planner hasn't planned this week yet. Tell them what you'd like.")
                }
                let waiting = RequestBoard.waitingCount(ideas.requests)
                if waiting > 0 {
                    Button(waiting == 1 ? String(localized: "1 request waiting")
                                        : String(localized: "\(waiting) requests waiting")) { showTab(.ideas) }
                        .font(.foonCaption)
                        .tint(Palette.paprika)
                }
            }
        } actions: {
            if canPlan {
                Button("Build my week") { Task { await build() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.paprika)
                    .disabled(week.isStarting || week.isBuilding || household.isShowingCopy)
                Button("Start with empty nights") { Task { await week.startWeek() } }
                    .disabled(week.isStarting || week.isBuilding)
            } else {
                Button("Add your requests") { showTab(.ideas) }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.paprika)
            }
        }
        .frame(minHeight: 320)
    }

    @ToolbarContentBuilder
    private var cart: some ToolbarContent {
        if canPlan {
            ToolbarItem(placement: .secondaryAction) {
                Button("Traditions", systemImage: "repeat") { showingTraditions = true }
            }
        }
        if canPlan, let layout = week.layout, layout.progress != .unplanned {
            ToolbarItem(placement: .secondaryAction) {
                Button("Rebuild unlocked nights", systemImage: "wand.and.stars") { Task { await build() } }
                    .disabled(week.isBuilding || household.isShowingCopy)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(DayCardText.shopLabel(openItems: openListItems.count)) { showTab(.lists) }
                .tint(Palette.paprika)
                .accessibilityLabel("Shopping lists")
                .accessibilityValue(openListItems.isEmpty ? Text("Nothing to buy") : Text("\(openListItems.count) to buy"))
        }
    }

    // MARK: - Helpers

    private func actions(for night: WeekNight) -> DayCard.Actions {
        DayCard.Actions(
            toggleAttendance: { memberID in Task { await week.toggleAttendance(nightID: night.id, memberID: memberID) } },
            setEffort: { effort in Task { await week.setEffort(effort, nightID: night.id) } },
            toggleLock: { Task { await week.toggleLock(nightID: night.id) } },
            // Quick-pick nights change through Swap (#25); shuffle re-rolls meals and fills empty nights.
            // Nor on a doubled or freezer night: changing it moves something else, and Swap says what first.
            shuffle: night.quickPick == nil && !week.isBuilding && !household.isShowingCopy
                && DoubleIt.changeWarning(for: night, in: week.week?.nights ?? []) == nil
                ? { Task { await shuffle(night.id) } } : nil,
            swap: week.isBuilding ? nil : { swappingNight = night.id },
            open: { openNight = night.id }
        )
    }

    // MARK: - Build my week

    /// The library must load before drafting from it; nil when it didn't.
    private func planningContext() async -> PlanningContext? {
        // The phone's copy of the household has none of the family's rules or away dates: never plan from it (#428).
        guard await household.settledForPlanning() else { return nil }
        if library.hasLoaded {
            // A phone left open: another parent's allergy or last night's answers should be on the cards this builds.
            await library.refreshReactions(members: household.members)
        } else {
            await library.load(members: household.members)
        }
        guard library.hasLoaded else { return nil }
        return PlanningContext(meals: library.meals, history: library.history, settings: settings,
                               members: household.visibleMembers, requests: requests,
                               wanted: RequestBoard.wanted(ideas.requests, weekStart: weekStart, today: week.todayDay,
                                                           members: household.members),
                               traditions: week.traditions, reactions: library.reactions)
    }

    /// Dated requests for a library dish this week: Build my week lands each on its night. The week's start comes from
    /// settings when there's no week yet (Build from the empty state starts it after asking for this).
    private var requests: [DatedRequest] {
        RequestBoard.dated(ideas.requests, weekStart: weekStart, today: week.todayDay)
    }

    /// The week being planned.
    private var weekStart: CalendarDay {
        let thisWeek = WeekMath.start(of: week.todayDay, weekStart: settings.weekStart)
        return week.week?.start ?? (week.showingNextWeek ? thisWeek.adding(days: 7) : thisWeek)
    }

    private func build() async {
        await week.buildWeek { await planningContext() }
        await ideas.sync(with: week.week, today: week.todayDay, requestNights: week.requestNights, away: week.awayDates)
    }

    private func fillRemaining() async {
        await week.fillRemaining { await planningContext() }
        await ideas.sync(with: week.week, today: week.todayDay, requestNights: week.requestNights, away: week.awayDates)
    }

    private func shuffle(_ nightID: UUID) async {
        await week.shuffle(nightID: nightID) { await planningContext() }
    }

    private func sideNames(_ mealID: UUID) -> [String] {
        library.meal(mealID).map(library.sideNames(for:)) ?? []
    }

    private func openNightsText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 night still open") : String(localized: "\(count) nights still open")
    }

    private func earlierText(_ count: Int) -> String {
        count == 1 ? String(localized: "Earlier this week: 1 night") : String(localized: "Earlier this week: \(count) nights")
    }
}

#Preview("Planner, no week yet") {
    let household = HouseholdStore.preview()
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore(householdID: Household.sample.id, client: .preview()))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .modelContainer(try! SyncService.inMemoryContainer())
        .task { await household.load() }
}

#Preview("Planner, partly planned") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(library)
        .modelContainer(try! SyncService.inMemoryContainer())
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Planner, partly planned, dark") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(library)
        .modelContainer(try! SyncService.inMemoryContainer())
        .preferredColorScheme(.dark)
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Planner, partly planned, accessibility size") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(library)
        .modelContainer(try! SyncService.inMemoryContainer())
        .dynamicTypeSize(.accessibility2)
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Offline, from the last pull") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore.previewOffline())
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(library)
        .modelContainer(try! SyncService.inMemoryContainer())
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Offline, from the last pull, dark") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore.previewOffline())
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(library)
        .modelContainer(try! SyncService.inMemoryContainer())
        .preferredColorScheme(.dark)
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}

#Preview("Offline, from the last pull, accessibility size") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    WeekView()
        .environment(SubscriptionStore(householdID: Household.sample.id, client: .preview(), storeKit: .preview))
        .environment(household)
        .environment(WeekStore.previewOffline())
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
        .environment(library)
        .modelContainer(try! SyncService.inMemoryContainer())
        .dynamicTypeSize(.accessibility5)
        .task {
            await household.load()
            await library.load(members: Member.sampleFamily)
        }
}
