import SwiftUI
import TipKit

/// The Ideas tab (docs/spec.md → Ideas tab): what the family wants, For this week, Later, Someday, and New finds, with
/// me too and one "I want..." button. Planners decide what happens to each; no hard decline and no limits.
struct IdeasView: View {
    @Environment(IdeasStore.self) private var ideas
    @Environment(HouseholdStore.self) private var household
    @Environment(LibraryStore.self) private var library
    @Environment(WeekStore.self) private var week
    @State private var asking = false
    @State private var open: DinnerRequest?
    @State private var showsShareTip = false
    private let shareTip = ShareToFoonTip()

    private var sections: RequestBoard.Sections {
        let today = week.todayDay
        let start = week.week?.start ?? WeekMath.start(of: today, weekStart: settings.weekStart)
        return RequestBoard.sections(ideas.requests, weekStart: start, today: today)
    }

    private var settings: HouseholdSettings { household.household?.planningSettings ?? HouseholdSettings() }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if showsShareTip, TipRules.eligible(onMac: FoonTips.onMac, canShop: false).contains(.shareToFoon) {
                        // The tip fills its white row, so no system-gray box sits inside the card.
                        Section {
                            TipView(shareTip)
                                .tipBackground(Palette.cardSurface)
                                .listRowInsets(EdgeInsets())
                        }
                    }
                    if let message = ideas.errorMessage {
                        Section { Text(message).foregroundStyle(.red) }
                    }
                    let sections = sections
                    section("For this week", sections.thisWeek)
                    section("Later", sections.later)
                    section("Someday", sections.someday)
                    section("New finds", sections.newFinds)
                    if ideas.hasLoaded && ideas.requests.isEmpty {
                        ContentUnavailableView {
                            Label("No ideas yet", systemImage: "lightbulb")
                        } description: {
                            Text("Want steak Friday, or crab legs someday? Ask here, and the planner sees it.")
                        }
                    }
                }
                .foonRows()
            }
                .foonGrouped()
            .navigationTitle("Ideas")
            .navigationSubtitle("What everyone is craving")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("I want...", systemImage: "plus") { asking = true }
                }
            }
            .refreshable {
                await ideas.load()
                if RequestBoard.needsLibraryReload(ideas.requests, library: library.meals, hasLoaded: library.hasLoaded) {
                    await library.load(members: household.members)
                }
            }
            .task {
                await ideas.load()
                if !library.hasLoaded { await library.load(members: household.members) }
            }
            // Only while it's showing, so a closed tip doesn't leave an empty row behind.
            .task { for await shows in shareTip.shouldDisplayUpdates { showsShareTip = shows } }
            .sheet(isPresented: $asking) { IWantSheet() }
            .sheet(item: $open) { request in RequestDetailView(requestID: request.id) }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ requests: [DinnerRequest]) -> some View {
        if !requests.isEmpty {
            Section(title) {
                // Not a Button around the row: the row's own Me too button stays separately tappable and reachable.
                ForEach(requests) { request in
                    RequestRow(request: request)
                        .onTapGesture { open = request }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open = request }
                }
            }
        }
    }
}

/// One idea: what, from whom, the note, me-toos, and its status.
struct RequestRow: View {
    @Environment(IdeasStore.self) private var ideas
    @Environment(HouseholdStore.self) private var household
    @Environment(LibraryStore.self) private var library
    @Environment(WeekStore.self) private var week
    let request: DinnerRequest

    var body: some View {
        let from = household.members.first { $0.id == request.requestedByMemberID }
        HStack(alignment: .top, spacing: Spacing.m) {
            if let from { MemberAvatar(member: from, size: 36) }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(RequestText.what(request, library: library)).font(.foonHeadline).foregroundStyle(Palette.ink)
                if let from {
                    Text(RequestText.from(from.firstName, request: request)).font(.foonCaption).foregroundStyle(.secondary)
                }
                if let note = request.note { Text(note).font(.foonBody).foregroundStyle(Palette.ink) }
                HStack(spacing: Spacing.s) {
                    let shown = RequestBoard.shown(request, today: week.todayDay)
                    Chip(text: RequestText.status(shown), systemImage: RequestText.statusImage(shown),
                         tint: RequestText.statusTint(shown))
                    if !request.plusOnes.isEmpty {
                        Label(RequestText.meTooCount(request.plusOnes.count), systemImage: "hand.raised.fill")
                            .font(.foonCaption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if let me = household.me, me.id != request.requestedByMemberID {
                let mine = request.plusOnes.contains(me.id)
                Button {
                    Task { await ideas.toggleMeToo(request.id, memberID: me.id) }
                } label: {
                    Label(mine ? "Me too" : "Me too?", systemImage: mine ? "hand.raised.fill" : "hand.raised")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .tint(mine ? Palette.paprika : .secondary)
                .disabled(ideas.saving.contains(request.id))
                .accessibilityLabel(mine ? Text("Take back your me too") : Text("Me too"))
            }
        }
        .contentShape(Rectangle())
    }
}

/// The words for a request, kept out of the views so they're testable.
enum RequestText {
    /// The dish, the typed name, or the link's site.
    @MainActor
    static func what(_ request: DinnerRequest, library: LibraryStore) -> String {
        request.mealID.flatMap { library.meal($0)?.name } ?? request.title ?? request.link.map(ShareRouter.siteLabel)
            ?? String(localized: "An idea")
    }

    /// Who said me too, in family order: "Nora and Owen".
    static func meToos(_ request: DinnerRequest, members: [Member]) -> String? {
        let names = members.filter { request.plusOnes.contains($0.id) }.map(\.firstName)
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }

    static func meTooCount(_ count: Int) -> String {
        count == 1 ? String(localized: "1 me-too") : String(localized: "\(count) me-toos")
    }

    static func from(_ name: String, request: DinnerRequest) -> String {
        guard let date = request.targetDate else { return String(localized: "From \(name)") }
        let day = date.date().formatted(.dateTime.weekday(.wide))
        return String(localized: "From \(name), for \(day)", comment: "Idea row: who asked and the night they want it")
    }

    /// "Your idea made Friday: Crab legs" ("is on for tonight" and "tomorrow" when it is).
    @MainActor
    static func madeIt(_ request: DinnerRequest, library: LibraryStore, today: CalendarDay) -> String {
        madeIt(what: what(request, library: library), on: request.plannedDate, today: today)
    }

    static func madeIt(what: String, on date: CalendarDay?, today: CalendarDay) -> String {
        guard let date else {
            return String(localized: "Your idea made the plan: \(what)", comment: "Request news: the dish, night unknown")
        }
        if date == today {
            return String(localized: "Your idea is on for tonight: \(what)", comment: "Request news: the dish")
        }
        if date == today.adding(days: 1) {
            return String(localized: "Your idea is on for tomorrow: \(what)", comment: "Request news: the dish")
        }
        let day = date.date().formatted(.dateTime.weekday(.wide))
        return String(localized: "Your idea made \(day): \(what)", comment: "Request news: the weekday it's planned, then the dish")
    }

    static func status(_ shown: RequestBoard.Shown) -> String {
        switch shown {
        case .waiting: String(localized: "Asked", comment: "Idea status: asked for, not planned yet")
        case .planned(let day):
            String(localized: "Planned for \(day.date().formatted(.dateTime.weekday(.wide)))",
                   comment: "Idea status: the night it's planned")
        case .tried: String(localized: "Tried")
        case .specialOccasion: String(localized: "Special occasion")
        }
    }

    /// The status chip's icon: asked is a raised hand like me too, planned a check, tried a fork.
    static func statusImage(_ shown: RequestBoard.Shown) -> String {
        switch shown {
        case .waiting: "hand.raised.fill"
        case .planned: "checkmark"
        case .tried: "fork.knife"
        case .specialOccasion: "sparkles"
        }
    }

    /// Asked waits on a planner, so it takes the action color; planned is done, so herb; the rest are quiet.
    static func statusTint(_ shown: RequestBoard.Shown) -> Color {
        switch shown {
        case .waiting: Palette.paprika
        case .planned: Palette.herb
        case .tried, .specialOccasion: .secondary
        }
    }
}

#Preview("Rows") {
    let household = HouseholdStore.preview()
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    List {
        ForEach(DinnerRequest.samples) { RequestRow(request: $0) }
        RequestRow(request: DinnerRequest(requestedByMemberID: Member.sampleFamily[0].id, title: "Lasagna",
                                          status: .planned, plannedNightID: UUID(),
                                          plannedDate: CalendarDay(Date()).adding(days: 1)))
    }
    .environment(household)
    .environment(IdeasStore(householdID: Household.sample.id, client: .preview()))
    .environment(library)
    .environment(WeekStore(householdID: Household.sample.id, client: .preview()))
    .task {
        await household.load()
        await library.load(members: Member.sampleFamily)
    }
}

#Preview("Ideas, dark") {
    let household = HouseholdStore.preview()
    let ideas = IdeasStore(householdID: Household.sample.id, client: .preview())
    IdeasView()
        .environment(household)
        .environment(ideas)
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .preferredColorScheme(.dark)
        .task {
            await household.load()
            await ideas.load()
        }
}

#Preview("Ideas, accessibility size") {
    let household = HouseholdStore.preview()
    let ideas = IdeasStore(householdID: Household.sample.id, client: .preview())
    IdeasView()
        .environment(household)
        .environment(ideas)
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .dynamicTypeSize(.accessibility2)
        .task {
            await household.load()
            await ideas.load()
        }
}

#Preview("Ideas") {
    let household = HouseholdStore.preview()
    let ideas = IdeasStore(householdID: Household.sample.id, client: .preview())
    IdeasView()
        .environment(household)
        .environment(ideas)
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .task {
            await household.load()
            await ideas.load()
        }
}
