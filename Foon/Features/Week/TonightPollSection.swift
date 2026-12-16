import SwiftUI

/// Tonight's poll at the top of This Week: voting while it's open, then how it came out (docs/spec.md → Tonight poll).
struct TonightPollSection: View {
    @Environment(PollStore.self) private var polls: PollStore?
    @Environment(HouseholdStore.self) private var household
    @Environment(WeekStore.self) private var week
    @Environment(DinnerStore.self) private var dinner
    @Environment(LibraryStore.self) private var library
    @Environment(FreezerStore.self) private var freezer: FreezerStore?
    @Environment(IdeasStore.self) private var ideas: IdeasStore?
    @AppStorage("foon.dismissedPolls") private var dismissedRaw = ""
    @State private var votingAs: UUID?
    @State private var confirming: TonightChoice?
    @State private var rescuing = false

    private var tonight: WeekNight? {
        week.week?.nights.first { $0.date == week.todayDay }
    }

    private var canPlan: Bool {
        LibraryStore.canEdit(me: household.me, isOwner: household.household?.owner == household.userID)
    }

    private var dismissed: [String] { dismissedRaw.split(separator: ",").map(String.init) }

    var body: some View {
        if let polls, let tonight, let poll = polls.poll(for: tonight.id),
           !dinner.logs.contains(where: { $0.nightID == tonight.id }) {
            // Redrawn every minute, so voting turns into the result with the app left open. Reads the clock itself: the timeline's
            // date is the top of the minute, which would keep a poll ended just now looking open until the next one.
            TimelineView(.everyMinute) { _ in
                if poll.isOpen(at: .now) {
                    openCard(poll, night: tonight, polls: polls)
                } else if !dismissed.contains(poll.id.uuidString) {
                    resultCard(poll, night: tonight, polls: polls)
                }
            }
            .task(id: poll.id) { await catchUpLibrary(for: poll) }
            .confirmingTonightChoice($confirming) { choice in Task { await apply(choice) } }
            // Once the rescue settles tonight, "Nobody voted." has nothing left to say.
            .sheet(isPresented: $rescuing) { RescueSheet(nightID: tonight.id, chosen: { dismiss(poll) }) }
        }
    }

    // MARK: - Open

    private func openCard(_ poll: TonightPoll, night: WeekNight, polls: PollStore) -> some View {
        let voters = PollRules.voters(on: night, members: household.visibleMembers)
        let candidates = PollRules.votesAs(voters: voters, me: household.me)
        let voter = candidates.first { $0.id == votingAs } ?? candidates.first
        let myChoice = voter.flatMap { voter in poll.votes.first { $0.memberID == voter.id }?.choice }
        return VStack(alignment: .leading, spacing: 12) {
            Text("What's for dinner tonight?")
                .font(.foonHeadline)
                .foregroundStyle(Palette.ink)
            Text("Voting until \(poll.closesAt.formatted(date: .omitted, time: .shortened)). \(PollRules.votedCount(poll, voters: voters)) of \(voters.count) voted.",
                 comment: "Tonight poll: when it closes, and how many of those home have voted")
                .font(.foonCaption)
                .foregroundStyle(.secondary)
            if candidates.count > 1, let voter {
                Picker("Voting as", selection: Binding(get: { voter.id }, set: { votingAs = $0 })) {
                    ForEach(candidates) { Text($0.firstName).tag($0.id) }
                }
                .pickerStyle(.menu)
                .tint(Palette.paprika)
            }
            ForEach(poll.options.indices, id: \.self) { index in
                optionRow(poll.options[index], line: PollRules.voterLine(poll, option: index, voters: voters), isChosen: myChoice == index, night: night,
                          canVote: voter != nil && !polls.isWorking) {
                    guard let voter else { return }
                    Task { await polls.vote(poll, memberID: voter.id, option: index) }
                }
            }
            if voter == nil {
                Text("This one's for whoever's home tonight.").font(.foonCaption).foregroundStyle(.secondary)
            }
            if let message = polls.errorMessage {
                Text(message).font(.callout).foregroundStyle(.red)
            }
            if PollRules.canClose(poll, me: household.me, canPlan: canPlan) {
                Button("End the poll") { Task { await polls.close(poll) } }
                    .font(.foonCaption)
                    .buttonStyle(.bordered)
                    .tint(Palette.paprika)
                    .disabled(polls.isWorking)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Palette.cardSurface))
    }

    private func optionRow(_ option: TonightPoll.Option, line: PollRules.VoterLine, isChosen: Bool, night: WeekNight, canVote: Bool,
                           vote: @escaping () -> Void) -> some View {
        let allergies = allergyCheck(option, night: night)
        return Button(action: vote) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Palette.paprika)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.title).font(.foonBody).foregroundStyle(Palette.ink)
                    if let text = line.text {
                        Text(text).font(.foonCaption).foregroundStyle(.secondary)
                    }
                    AllergyChips(check: allergies)
                }
                Spacer(minLength: 0)
                if line.text == nil {
                    Text(0, format: .number).font(.foonCaption).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canVote)
        .accessibilityLabel(SwapRow.label(option.title, allergies: allergies,
                                          details: [line.spoken]))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: - Closed

    private func resultCard(_ poll: TonightPoll, night: WeekNight, polls: PollStore) -> some View {
        let voters = PollRules.voters(on: night, members: household.visibleMembers)
        let winners = PollRules.winners(poll, voters: voters).map { poll.options[$0] }
        let settled = winners.first { PollRules.holds(night, $0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(headline(winners: winners, settled: settled))
                    .font(.foonHeadline)
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                Button("Dismiss", systemImage: "xmark") { dismiss(poll) }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.borderless)
                    .tint(.secondary)
            }
            if settled == nil {
                ForEach(winners.indices, id: \.self) { index in
                    winnerRow(winners[index], line: voterLine(for: winners[index], in: poll, voters: voters), isTie: winners.count > 1, poll: poll, night: night, polls: polls)
                }
                if !winners.isEmpty, !canPlan {
                    Text("A planner can make it tonight's dinner.").font(.foonCaption).foregroundStyle(.secondary)
                }
                // Nothing to make it from: the rescue's ideas take over from the vote.
                if !winners.contains(where: isPlannable) {
                    Button("Find something quick", systemImage: "lifepreserver") { rescuing = true }
                        .font(.foonCaption)
                        .buttonStyle(.bordered)
                        .tint(Palette.paprika)
                        .accessibilityHint("Shows what you can make tonight in the time there is")
                }
            }
            if let message = polls.errorMessage {
                Text(message).font(.callout).foregroundStyle(.red)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Palette.cardSurface))
    }

    private func voterLine(for option: TonightPoll.Option, in poll: TonightPoll, voters: [Member]) -> PollRules.VoterLine {
        let index = poll.options.firstIndex(of: option) ?? 0
        return PollRules.voterLine(poll, option: index, voters: voters)
    }

    private func headline(winners: [TonightPoll.Option], settled: TonightPoll.Option?) -> String {
        if let settled {
            return String(localized: "\(settled.title) it is.", comment: "Tonight poll: the winner is now tonight's dinner")
        }
        switch winners.count {
        case 0: return String(localized: "Nobody voted.", comment: "Tonight poll closed with no votes")
        case 1: return String(localized: "\(winners[0].title) won.", comment: "Tonight poll closed with one winner")
        default:
            return String(localized: "It's a tie: \(winners.map(\.title).formatted(.list(type: .and))).",
                          comment: "Tonight poll closed with a tie")
        }
    }

    @ViewBuilder
    private func winnerRow(_ option: TonightPoll.Option, line: PollRules.VoterLine, isTie: Bool, poll: TonightPoll, night: WeekNight, polls: PollStore) -> some View {
        let allergies = allergyCheck(option, night: night)
        if isTie {
            Text(option.title).font(.foonBody).foregroundStyle(Palette.ink)
        }
        if let text = line.text {
            Text(text).font(.foonCaption).foregroundStyle(.secondary)
        }
        AllergyChips(check: allergies)
        if canPlan {
            Button { Task { await plan(option, poll: poll, night: night, polls: polls) } } label: {
                Text("Make \(option.title) tonight's dinner", comment: "Tonight poll: a planner puts the winner on tonight").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.paprika)
            .disabled(week.isBuilding)
        }
    }

    /// A dish added since the library loaded would otherwise read as unchecked for allergies, and as something that can't be planned.
    private func catchUpLibrary(for poll: TonightPoll) async {
        if !library.hasLoaded || PollRules.hasUnknownDish(poll, library: library.meals) {
            await library.load(members: household.members)
        }
    }

    private func plan(_ option: TonightPoll.Option, poll: TonightPoll, night: WeekNight, polls: PollStore) async {
        polls.clearError()
        await catchUpLibrary(for: poll)
        if option.freezerItemID != nil { await freezer?.load() }
        guard let choice = PollRules.swapChoice(for: option, library: library.meals, freezer: freezer?.items ?? [], today: week.todayDay) else {
            polls.note(String(localized: "\(option.title) can't be planned any more. Use Swap to pick something else."))
            return
        }
        if let pending = TonightChoice.confirmation(title: option.title, choice: choice, night: night,
                                                    week: week.week?.nights ?? []) {
            confirming = pending
            return
        }
        await apply(choice)
    }

    private func apply(_ choice: WeekStore.SwapChoice) async {
        guard let nightID = tonight?.id else { return }
        await TonightChoice.apply(choice, nightID: nightID, week: week, ideas: ideas, freezer: freezer)
    }

    /// Whether a winner can still go on tonight. A freezer item waits for the freezer to load before saying no.
    private func isPlannable(_ option: TonightPoll.Option) -> Bool {
        if option.freezerItemID != nil, freezer?.hasLoaded != true { return true }
        if option.mealID != nil, !library.hasLoaded { return true }
        return PollRules.swapChoice(for: option, library: library.meals, freezer: freezer?.items ?? [],
                                    today: week.todayDay) != nil
    }

    private func allergyCheck(_ option: TonightPoll.Option, night: WeekNight) -> AllergyCheck {
        guard let mealID = option.mealID else { return AllergyCheck() }
        return NightBadges.allergyCheck(dish: library.meal(mealID), library: library.meals, allergies: library.allergies,
                                        home: night.allergyHome(library.allergies), lookup: week.lookup(library.lookup))
    }

    private func dismiss(_ poll: TonightPoll) {
        // Only the last few can still show.
        dismissedRaw = (dismissed.suffix(4) + [poll.id.uuidString]).joined(separator: ",")
    }
}

/// Keeps tonight's poll current while This Week is on screen. Nothing tells a phone about a vote until server push. On the screen
/// and not the section, which is empty until there's a poll, and an empty view's tasks never run.
struct TonightPollRefresh: ViewModifier {
    @Environment(PollStore.self) private var polls: PollStore?
    @Environment(WeekStore.self) private var week
    @Environment(\.scenePhase) private var scenePhase

    private var tonightID: UUID? {
        week.week?.nights.first { $0.date == week.todayDay }?.id
    }

    func body(content: Content) -> some View {
        content
            .task(id: tonightID) {
                guard let polls, let tonightID else { return }
                while !Task.isCancelled {
                    await polls.load(nightID: tonightID)
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, let polls, let tonightID { Task { await polls.load(nightID: tonightID) } }
            }
    }
}

/// A poll with votes from the sample family, open until `closesIn` seconds from now.
private struct PollPreview: View {
    var closesIn: TimeInterval = 600
    @State private var household = HouseholdStore.preview()
    @State private var week = WeekStore(householdID: Household.sample.id, client: .preview(started: true))
    @State private var polls = PollStore(client: .preview)

    var body: some View {
        ScrollView {
            TonightPollSection().padding()
        }
        .background(Palette.cream)
        .environment(polls)
        .environment(household)
        .environment(week)
        .environment(DinnerStore(householdID: Household.sample.id, client: .preview))
        .environment(LibraryStore(householdID: Household.sample.id, client: .preview()))
        .task {
            await household.load()
            await week.load(settings: HouseholdSettings())
            guard let tonight = week.week?.nights.first(where: { $0.date == week.todayDay }) else { return }
            let family = household.members
            let votes = [(0, 1), (1, 1), (4, 0)].compactMap { index, choice in
                family.indices.contains(index) ? TonightPoll.Vote(memberID: family[index].id, choice: choice) : nil
            }
            let poll = TonightPoll(nightID: tonight.id, options: [.init(quickPick: .takeout), .init(quickPick: .leftovers),
                                                                  .init(quickPick: .freezerRaid)],
                                   closesAt: .now.addingTimeInterval(closesIn), votes: votes)
            polls = PollStore(client: PollClient(latest: { _ in poll }, start: { _, _, _ in }, vote: { _, _, _ in }, close: { _ in }))
            await polls.load(nightID: tonight.id)
        }
    }
}

#Preview("Open, light") { PollPreview() }

#Preview("Open, dark") { PollPreview().preferredColorScheme(.dark) }

#Preview("Open, largest text") { PollPreview().dynamicTypeSize(.accessibility2) }

#Preview("Closed, largest text") { PollPreview(closesIn: -60).dynamicTypeSize(.accessibility2) }
