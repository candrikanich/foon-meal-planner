import SwiftUI
import TipKit

struct RootTabView: View {
    @Environment(HouseholdStore.self) private var household
    @State private var selection: AppTab = .week
    @State private var library: LibraryStore
    @State private var week: WeekStore
    @State private var dinner: DinnerStore
    @State private var ideas: IdeasStore
    @State private var freezer: FreezerStore
    @State private var activity: PlanActivityStore
    @State private var reminders: ReminderStore
    @State private var polls: PollStore
    @State private var calendarBusy: CalendarBusyStore
    @State private var subscription: SubscriptionStore
    private let router = ReminderRouter.shared
    private let householdID: UUID
    @Environment(\.aiJobClient) private var aiJobClient
    @Environment(\.scenePhase) private var scenePhase
    /// What the Share Sheet extension saved, the one being handled, and any put off with Not now until the next launch.
    @State private var waitingShares: [SharedItem] = []
    @State private var shared: SharedItem?
    @State private var postponedShares: Set<UUID> = []
    @State private var keyboardShown = false

    init(householdID: UUID, libraryClient: LibraryClient, weekClient: WeekClient, dinnerClient: DinnerClient,
         ideasClient: IdeasClient, freezerClient: FreezerClient, notificationClient: NotificationClient = .preview,
         pollClient: PollClient = .preview, calendarSource: CalendarSource = .system,
         subscriptionClient: SubscriptionClient = .preview(), storeKit: StoreKitClient = .preview) {
        self.householdID = householdID
        _library = State(initialValue: LibraryStore(householdID: householdID, client: libraryClient))
        _week = State(initialValue: WeekStore(householdID: householdID, client: weekClient))
        _dinner = State(initialValue: DinnerStore(householdID: householdID, client: dinnerClient, waiting: ReminderDevice()))
        _ideas = State(initialValue: IdeasStore(householdID: householdID, client: ideasClient))
        _freezer = State(initialValue: FreezerStore(householdID: householdID, client: freezerClient))
        _activity = State(initialValue: PlanActivityStore(householdID: householdID, client: weekClient))
        _reminders = State(initialValue: ReminderStore(householdID: householdID, client: notificationClient))
        _polls = State(initialValue: PollStore(client: pollClient))
        _calendarBusy = State(initialValue: CalendarBusyStore(source: calendarSource))
        _subscription = State(initialValue: SubscriptionStore(householdID: householdID, client: subscriptionClient,
                                                              storeKit: storeKit,
                                                              onEditingKnown: EditingAllowed.save))
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                    // At the bottom: a top inset sits outside each tab's NavigationStack and on iOS 26 pushes out the
                    // navigation bar, so a pushed screen loses Back and Edit while a share waits.
                    screen(for: tab)
                        .safeAreaBar(edge: .bottom, spacing: 0) {
                            // Hidden while typing, so the cards don't ride up on the keyboard.
                            if !keyboardShown {
                                VStack(spacing: 0) {
                                    LapsedBanner()
                                    sharedBanner
                                }
                            }
                        }
                }
            }
        }
        .environment(library)
        .onChange(of: household.isShowingCopy, initial: true) { _, showing in library.openedFromCopy = showing }
        .environment(week)
        .environment(dinner)
        .environment(ideas)
        .environment(freezer)
        .environment(activity)
        .environment(reminders)
        .environment(polls)
        .environment(calendarBusy)
        .environment(subscription)
        .environment(router)
        .environment(\.showTab, ShowTabAction { selection = $0 })
        .modifier(ReminderRunner(store: reminders, week: week.week, logs: dinner.logs))
        .modifier(PivotRunner(week: week, library: library, dinner: dinner))
        .modifier(TonightWidgetRunner(week: week.week))
        // This Week opens the night or the card once it's on screen, and takes the route. Lists, Ideas and Family need
        // nothing more.
        .onChange(of: router.route, initial: true) { _, route in
            guard let route else { return }
            selection = route.tab
            if route.tab != .week { router.clear() }
            // Ideas may already be the tab, so its own load won't run again to show what the push was about.
            if route == .ideas { Task { await ideas.load() } }
            // Family is often already loaded from before the hold job ran, so its held-kid card wouldn't show yet.
            if route == .family { Task { await household.reloadAgreements() } }
        }
        .sheet(item: $shared) { item in
            SharedItemSheet(item: item) { outcome in finishShared(item, outcome) }
                .environment(household)
                .environment(library)
                .environment(ideas)
                .environment(subscription)
        }
        .task {
            refreshShared()
            await subscription.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            refreshShared()
            Task { await subscription.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .foonTransactionUpdated)) { _ in
            Task { await subscription.refresh() }
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: onboarding) { onboardingFlow }
        #else
        .sheet(isPresented: onboarding) { onboardingFlow.frame(minWidth: 520, minHeight: 640) }
        #endif
        // Outside the share sheet, so a shared photo's recipe can be tidied up on this device or another.
        .modifier(AIQueueRunner(householdID: householdID, client: aiJobClient, library: library))
    }

    /// A banner rather than a sheet of its own: the app may be open on store mode, cook mode, or any other sheet, and a
    /// share shouldn't interrupt them (or fail to appear over them).
    @ViewBuilder
    private var sharedBanner: some View {
        if let next = waitingShares.first, !household.needsOnboarding {
            Button { shared = next } label: {
                Label(waitingShares.count == 1 ? String(localized: "You shared something with Foon")
                                               : String(localized: "You shared \(waitingShares.count) things with Foon"),
                      systemImage: "square.and.arrow.down")
                    .font(.foonBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .background(Palette.cardSurface, in: .rect(cornerRadius: 16))
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens it")
        }
    }

    private func refreshShared() {
        let pending = SharedInbox.shared?.pending() ?? []
        // They've found the share sheet, so the tip on Ideas has done its job.
        if !pending.isEmpty { ShareToFoonTip().invalidate(reason: .actionPerformed) }
        waitingShares = pending.filter { !postponedShares.contains($0.id) }
    }

    private func finishShared(_ item: SharedItem, _ outcome: SharedItemSheet.Outcome) {
        switch outcome {
        case .postponed: postponedShares.insert(item.id)
        case .done(let tab):
            SharedInbox.shared?.remove(item)
            if let tab { selection = tab }
        }
        shared = nil
        refreshShared()
    }

    /// The owner's first-run setup, over the app until it's done; it ends on This Week.
    private var onboarding: Binding<Bool> {
        Binding(get: { household.needsOnboarding }, set: { _ in })
    }

    private var onboardingFlow: some View {
        OnboardingFlow { selection = .week }
            .environment(household)
            .environment(library)
            .environment(week)
    }

    @ViewBuilder
    private func screen(for tab: AppTab) -> some View {
        switch tab {
        case .week: WeekView()
        case .library: LibraryView()
        case .lists: ListsView()
        case .ideas: IdeasView()
        case .family: FamilyView()
        }
    }
}

#Preview {
    let store = HouseholdStore.preview()
    RootTabView(householdID: Household.sample.id, libraryClient: .preview(), weekClient: .preview(started: true),
                dinnerClient: .preview, ideasClient: .preview(), freezerClient: .preview)
        .environment(SessionStore(auth: .preview()))
        .environment(store)
        .environment(\.storeRunClient, .preview)
        .environment(\.forwardedReceiptClient, .preview())
        .task { await store.load() }
}
