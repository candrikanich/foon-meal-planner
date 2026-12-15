import SwiftUI

/// One idea, and what happens to it. Planners: Plan it, Save to library, Not this week, Special occasion, Archive.
/// The person who asked (or entered it): Archive their own. There's no decline (docs/spec.md → Inbox rules).
/// Up top, the idea as a card with its allergy flags, then the note, who said me too, and the night it's planned.
struct RequestDetailView: View {
    @Environment(IdeasStore.self) private var ideas
    @Environment(HouseholdStore.self) private var household
    @Environment(LibraryStore.self) private var library
    @Environment(WeekStore.self) private var week
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showTab) private var showTab
    let requestID: UUID
    @State private var planning: LibraryMeal?
    @State private var savingToLibrary = false
    /// The idea's link, being read in From a link.
    @State private var readingLink: IdeaLink?

    private var request: DinnerRequest? { ideas.requests.first { $0.id == requestID } }

    /// The current week, even while This Week shows next week: that's the week "not this week" means.
    private var thisWeek: CalendarDay {
        WeekMath.start(of: week.todayDay, weekStart: (household.household?.planningSettings ?? HouseholdSettings()).weekStart)
    }

    /// A dated idea still ahead, or a dish that would get priority this week.
    private func canWait(_ request: DinnerRequest) -> Bool {
        guard request.status == .open else { return false }
        if let date = request.targetDate, date >= week.todayDay { return true }
        return !RequestBoard.wanted([request], weekStart: thisWeek, today: week.todayDay, members: household.members)
            .isEmpty
    }

    private var canPlan: Bool {
        LibraryStore.canEdit(me: household.me, isOwner: household.household?.owner == household.userID)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let request {
                    content(request)
                } else {
                    ContentUnavailableView("This idea is gone", systemImage: "lightbulb.slash",
                                           description: Text("Someone archived it."))
                }
            }
            .navigationTitle(request.map { RequestText.what($0, library: library) } ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $planning) { meal in
                PlanItSheet(meal: meal) { night in
                    await ideas.update(requestID, RequestUpdate(status: .planned, nightID: night))
                }
                .environment(\.showTab, ShowTabAction { tab in
                    // Go to This Week from inside Plan it: this sheet goes too.
                    showTab(tab)
                    dismiss()
                })
            }
            // Linked once the sheet is gone, since Plan it opens next and two sheets can't be up at once.
            .sheet(item: $readingLink, onDismiss: { Task { await linkDishFromTheLink() } }) { link in
                LinkImportView(sharedLink: link.url, name: link.name) { ideas.rememberDish($0, for: requestID) }
            }
            .onAppear { ideas.clearError() }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 440)
        #endif
    }

    private func content(_ request: DinnerRequest) -> some View {
        List {
            Group {
                Section {
                    hero(request)
                    meTooButton(request)
                }
                Section("The idea") {
                    if let note = request.note {
                        LabeledContent("Note") { Text(note).foregroundStyle(Palette.ink) }
                    }
                    LabeledContent("Me too") {
                        Text(RequestText.meToos(request, members: household.members) ?? String(localized: "Nobody yet"))
                    }
                    if let planned = request.plannedDate {
                        LabeledContent("The plan") {
                            Text(planned.date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        }
                    }
                    if let link = request.link {
                        Link(destination: link) { Label("Open the link", systemImage: "safari") }
                    }
                }
                if canPlan {
                    Section("What happens next") {
                        if let mealID = request.mealID {
                            if let meal = library.meal(mealID) {
                                Button("Plan it", systemImage: "calendar.badge.plus") { planning = meal }
                            } else if library.isLoading {
                                // The library is still loading: never offer to make a dish this idea already has.
                                Label("Loading the dish...", systemImage: "hourglass").foregroundStyle(.secondary)
                            } else {
                                // The reload after making it failed, or it's from another phone: never a dead end.
                                Button("Couldn't load the dish. Try again", systemImage: "arrow.clockwise") {
                                    Task { await library.load(members: household.members) }
                                }
                            }
                        } else {
                            Button(savingToLibrary ? "Saving..." : "Save to library", systemImage: "book") {
                                Task { await saveToLibrary(request) }
                            }
                            .disabled(savingToLibrary)
                        }
                        if canWait(request) {
                            // Back to Someday, and no me-too priority until next week.
                            Button("Not this week", systemImage: "arrow.uturn.right") {
                                Task { await ideas.update(requestID, RequestUpdate(clearDate: true, skipWeek: thisWeek)) }
                            }
                        }
                        if request.status != .special {
                            Button("Save for a special occasion", systemImage: "gift") {
                                Task { await ideas.update(requestID, RequestUpdate(status: .special)) }
                            }
                        } else {
                            Button("Back to Someday", systemImage: "tray") {
                                Task { await ideas.update(requestID, RequestUpdate(status: .open, clearDate: true)) }
                            }
                        }
                        archive
                    }
                } else if RequestBoard.canArchive(request, me: household.me, members: household.members) {
                    Section { archive }
                }
                if let message = ideas.errorMessage ?? library.errorMessage {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .foonRows()
        }
            .foonGrouped()
        .disabled(ideas.saving.contains(requestID))
    }

    /// The frame's card: the idea, who asked and for when, its allergy flags (never behind a tap) and its status.
    private func hero(_ request: DinnerRequest) -> some View {
        let from = household.members.first { $0.id == request.requestedByMemberID }
        let shown = RequestBoard.shown(request, today: week.todayDay)
        return HStack(alignment: .top, spacing: Spacing.m) {
            if let from { MemberAvatar(member: from, size: 36) }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(RequestText.what(request, library: library)).font(.foonTitle).foregroundStyle(Palette.ink)
                if let from {
                    Text(RequestText.from(from.firstName, request: request)).font(.foonBody).foregroundStyle(.secondary)
                }
                AllergyChips(check: IdeaAllergies.check(mealID: request.mealID, title: request.title, library: library.meals,
                                                        allergies: library.allergies, lookup: library.lookup))
                Chip(text: RequestText.status(shown), systemImage: RequestText.statusImage(shown),
                     tint: RequestText.statusTint(shown))
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    /// The list row's hand button, here too: anyone but the person who asked.
    @ViewBuilder
    private func meTooButton(_ request: DinnerRequest) -> some View {
        if let me = household.me, me.id != request.requestedByMemberID {
            let mine = request.plusOnes.contains(me.id)
            Button(mine ? "Take back your me too" : "Me too", systemImage: mine ? "hand.raised.fill" : "hand.raised") {
                Task { await ideas.toggleMeToo(request.id, memberID: me.id) }
            }
        }
    }

    private var archive: some View {
        Button("Archive", systemImage: "archivebox", role: .destructive) {
            Task { if await ideas.update(requestID, RequestUpdate(status: .archived)) { dismiss() } }
        }
    }

    /// A link is read and checked first (From a link, which keeps the name and link if it can't be). A name is made as it
    /// is. Either way the idea points at the dish, then goes on to Plan it. A dish already made, whose link failed, is
    /// linked rather than made again.
    private func saveToLibrary(_ request: DinnerRequest) async {
        guard !savingToLibrary else { return }
        savingToLibrary = true
        defer { savingToLibrary = false }
        library.clearError()
        guard let latest = await ideas.latestToSave(request) else { return }
        switch RequestBoard.librarySave(latest, made: ideas.madeDishes[requestID]) {
        case .read(let link):
            readingLink = link
        case .link(let mealID):
            await link(mealID)
        case .make(let draft):
            guard let made = await library.create(draft, from: .idea) else { return }
            await link(made)
        }
    }

    /// Cancel in From a link leaves no dish, so this does nothing.
    private func linkDishFromTheLink() async {
        guard !savingToLibrary, let mealID = ideas.madeDishes[requestID] else { return }
        savingToLibrary = true
        defer { savingToLibrary = false }
        await link(mealID)
    }

    private func link(_ mealID: UUID) async {
        guard await ideas.linkDish(mealID, to: requestID) else { return }
        planning = library.meal(mealID)
    }
}

#Preview("An idea") { ideaPreview() }
#Preview("An idea · Dark") { ideaPreview().preferredColorScheme(.dark) }
#Preview("An idea · AX2") { ideaPreview().dynamicTypeSize(.accessibility2) }

@MainActor
private func ideaPreview() -> some View {
    let household = HouseholdStore.preview()
    let ideas = IdeasStore(householdID: Household.sample.id, client: .preview())
    let library = LibraryStore(householdID: Household.sample.id, client: .preview())
    return RequestDetailView(requestID: DinnerRequest.samples[0].id)
        .environment(household)
        .environment(ideas)
        .environment(library)
        .environment(WeekStore(householdID: Household.sample.id, client: .preview(started: true)))
        .task {
            await household.load()
            await ideas.load()
            await library.load(members: Member.sampleFamily)
        }
}

