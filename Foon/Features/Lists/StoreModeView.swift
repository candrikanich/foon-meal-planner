import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Store mode: the whole trip by aisle in walking order (non-food last), big tap targets, checked items sink into
/// the cart, and the screen stays awake. Everything works offline; a second shopper's check-offs arrive over
/// Realtime when there's signal. "Couldn't find it" moves an item to the quick list for next time, and the row then offers a short note for the family.
struct StoreModeView: View {
    @Environment(SyncService.self) private var sync: SyncService?
    @Environment(HouseholdStore.self) private var household
    @Environment(LibraryStore.self) private var library: LibraryStore?
    @Environment(\.dismiss) private var dismiss
    @Query private var lines: [CachedListItem]
    @Query private var items: [CachedItem]
    /// The trip in progress, saved so closing store mode mid-trip keeps the cart and skipped items.
    @AppStorage private var savedTrip: String
    @State private var finished: ListBoard.Summary?
    /// The set-aside row the shopper is writing a note to the family about (#405).
    @State private var noting: ListEntry?
    /// The household's latest store run: what the family added during it is marked "Just added".
    let run: StoreRun?

    init(householdID: UUID, run: StoreRun? = nil) {
        _savedTrip = AppStorage(wrappedValue: "", ShoppingTrip.storageKey(householdID))
        self.run = run
    }

    private var entries: [ListEntry] { ListEntry.entries(lines: lines, items: items) }

    private var trip: ShoppingTrip { ShoppingTrip(rawValue: savedTrip) ?? ShoppingTrip(start: .now) }

    var body: some View {
        let board = ListBoard.store(entries, tripStart: trip.start, skipped: trip.skipped)
        NavigationStack {
            List {
                Group {
                    if library?.lookup == .unread {
                        Section { AllergiesUnreadNote() }
                    }
                    if let progress = ListBoard.cartProgress(inCart: board.cart.count,
                                                             toGo: board.aisles.reduce(0) { $0 + $1.entries.count }) {
                        Section {
                            Text(progress).font(.foonHeadline).foregroundStyle(Palette.ink)
                        }
                    }
                    if board.aisles.isEmpty {
                        Section {
                            Label("Everything's in the cart", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Palette.herb)
                        }
                    }
                    ForEach(board.aisles) { aisle in
                        Section {
                            ForEach(aisle.entries) { entry in
                                Button { check(entry, true) } label: { row(entry, checked: false) }
                                    .buttonStyle(.plain)
                                    .swipeActions(edge: .trailing) {
                                        Button("Couldn't find it", systemImage: "questionmark.circle") {
                                            Task { await couldntFind(entry) }
                                        }
                                        .tint(Palette.caution)
                                    }
                                    .contextMenu {
                                        Button("Couldn't find it", systemImage: "questionmark.circle") {
                                            Task { await couldntFind(entry) }
                                        }
                                    }
                                    .accessibilityHint("Marks it in the cart")
                                    .accessibilityActions {
                                        Button("Couldn't find it") { Task { await couldntFind(entry) } }
                                    }
                            }
                        } header: {
                            Label(aisle.category.title, systemImage: aisle.category.systemImage).font(.foonHeadline)
                        }
                    }
                    if !board.nextTime.isEmpty {
                        Section {
                            ForEach(board.nextTime) { entry in
                                VStack(alignment: .leading, spacing: 6) {
                                    ListEntryRow(entry: entry).opacity(0.6)
                                    Button("Let the family know", systemImage: "bubble.left") { noting = entry }
                                        .font(.foonCaption)
                                        .buttonStyle(.borderless)
                                }
                            }
                        } header: {
                            Text("For next time")
                        } footer: {
                            Text("On the quick list for the next trip.")
                        }
                    }
                    if !board.cart.isEmpty {
                        Section("In the cart") {
                            ForEach(board.cart) { entry in
                                Button { check(entry, false) } label: { row(entry, checked: true) }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Takes it out of the cart")
                            }
                        }
                    }
                }
                .foonRows()
            }
            .foonGrouped()
            .navigationTitle("Store mode")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish trip") { Task { await finish() } }
                }
            }
            .sheet(item: $noting) { entry in
                FamilyNoteSheet(itemName: entry.name, existingNote: entry.lineNote) { typed in
                    Task { await sync?.letFamilyKnow(itemID: entry.itemID, typed: typed, existingNote: entry.lineNote) }
                }
            }
            .alert(summaryTitle, isPresented: Binding(get: { finished != nil }, set: { if !$0 { finished = nil } })) {
                Button("Done") { dismiss() }
            } message: {
                Text(summaryMessage)
            }
        }
        .onAppear {
            keepAwake(true)
            if ShoppingTrip(rawValue: savedTrip) == nil { savedTrip = ShoppingTrip(start: .now).rawValue }
        }
        .onDisappear { keepAwake(false) }
        .task {
            // Opened from a cold start with no signal: say the allergies can't be checked rather than show nothing (#428).
            if let library, library.shouldStartLoad(holding: []) { await library.load(members: household.members) }
        }
    }

    private func row(_ entry: ListEntry, checked: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(checked ? Palette.herb : Palette.paprika)
            ListEntryRow(entry: entry, large: true, justAdded: !checked && entry.justAdded(during: run))
                .opacity(checked ? 0.5 : 1)
                .strikethrough(checked)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    // MARK: - Actions

    private func check(_ entry: ListEntry, _ checked: Bool) {
        var updated = trip
        let changes = checked ? ListBoard.gotIt(entry) : ListBoard.putBack(entry, stockBefore: updated.stock(before: entry.itemID))
        updated.note(entry, checked: checked)
        savedTrip = updated.rawValue
        Task { await sync?.perform(changes) }
    }

    /// The item goes to the quick list for next time, and out of the aisles for this trip.
    private func couldntFind(_ entry: ListEntry) async {
        guard let sync, let householdID = household.household?.id else { return }
        let newLine = UUID()
        var updated = trip
        updated.skipped.formUnion(ListBoard.skippedLines(entry, newLineID: newLine))
        // Before the wait: another tap or Finish trip can happen during it, and this would write over them afterward.
        savedTrip = updated.rawValue
        await sync.perform(ListBoard.couldntFind(entry, householdID: householdID, newLineID: newLine))
    }

    /// Staples went back to in stock as they were checked off, so one marked low or out since stays that way.
    private func finish() async {
        // A second tap while the summary is up would record a second trip.
        guard finished == nil else { return }
        let current = trip
        let summary = ListBoard.summary(entries, tripStart: current.start, skipped: current.skipped)
        savedTrip = ""
        finished = summary
        if let householdID = household.household?.id,
           let record = ListBoard.finishTrip(householdID: householdID, summary: summary, at: .now) {
            await sync?.perform(record)
        }
    }

    private var summaryTitle: String {
        guard let finished else { return "" }
        return finished.got == 1 ? String(localized: "Got 1 item") : String(localized: "Got \(finished.got) items")
    }

    private var summaryMessage: String {
        guard let finished else { return "" }
        switch finished.left {
        case 0: return String(localized: "Nothing left on the list.")
        case 1: return String(localized: "1 item is still on the list for next time.")
        default: return String(localized: "\(finished.left) items are still on the list for next time.")
        }
    }

    /// The list stays on screen through the whole trip.
    private func keepAwake(_ awake: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = awake
        #endif
    }
}

@MainActor
private func storeModePreview() -> some View {
    StoreModeView(householdID: Household.sample.id,
                  run: StoreRun(id: UUID(), startedBy: nil, startedAt: .now.addingTimeInterval(-300),
                                endsAt: .now.addingTimeInterval(300)))
        .environment(HouseholdStore.preview())
        .modelContainer(SyncService.previewContainer())
}

@MainActor
private func offlineStoreModePreview() -> some View {
    let library = LibraryStore(householdID: Household.sample.id, client: .offline)
    return storeModePreview()
        .environment(library)
        .task { await library.load(members: Member.sampleFamily) }
}

#Preview { storeModePreview() }
#Preview("Dark") { storeModePreview().preferredColorScheme(.dark) }
#Preview("AX2") { storeModePreview().dynamicTypeSize(.accessibility2) }
#Preview("Offline launch") { offlineStoreModePreview() }
#Preview("Offline launch · Dark") { offlineStoreModePreview().preferredColorScheme(.dark) }
#Preview("Offline launch · AX2") { offlineStoreModePreview().dynamicTypeSize(.accessibility2) }
