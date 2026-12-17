import Foundation
import Observation
import SwiftData

/// Keeps the current week and the lists on the device. Pulls on launch, when lists or items change
/// on the server, and when the network comes back; writes apply to the cache at once and replay to
/// the server in order, so store mode works without signal.
///
/// Every replay and pull goes through one runner, one at a time: overlapping runs could send a
/// change twice, deliver changes out of order, or let an older snapshot wipe a change just sent.
@Observable @MainActor
final class SyncService {
    static let schema = Schema([CachedPlan.self, CachedNight.self, CachedListItem.self, CachedItem.self, PendingChange.self,
                                CachedReminders.self, NotificationRecord.self, CachedHousehold.self, CachedMember.self])

    private(set) var lastPulled: Date?
    private(set) var pendingCount = 0
    /// True while changes are waiting on the network.
    private(set) var isOffline = false

    let householdID: UUID
    private let context: ModelContext
    private let client: SyncClient
    private let today: @Sendable () -> CalendarDay

    /// Set on sign-out: no write may land in the cache after it is wiped.
    private(set) var isStopped = false
    private var isRunning = false
    /// Work requested while the runner was busy (true: pull too); the runner picks it up before it stops.
    private var requestedPull: Bool?
    /// Set after approving: the next pull to start drops staple lines the weekly list now covers. Only a pull that starts after
    /// the approve has its lines, and one already under way when it landed doesn't.
    private var dropStaplesAfterPull = false

    init(householdID: UUID, context: ModelContext, client: SyncClient,
         today: @escaping @Sendable () -> CalendarDay = { CalendarDay(Date()) }) {
        self.householdID = householdID
        self.context = context
        self.client = client
        self.today = today
        removeOtherHouseholds()
        pendingCount = pendingChanges().count
    }

    static func persistentContainer() throws -> ModelContainer {
        try ModelContainer(for: schema)
    }

    static func inMemoryContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// Removes everything cached on this device, queued changes included. Called on sign-out so the next
    /// person to sign in never sees another household's week or lists.
    static func clearCache(in context: ModelContext) throws {
        try context.delete(model: CachedPlan.self)
        try context.delete(model: CachedNight.self)
        try context.delete(model: CachedListItem.self)
        try context.delete(model: CachedItem.self)
        try context.delete(model: PendingChange.self)
        try context.delete(model: CachedReminders.self)
        try context.delete(model: NotificationRecord.self)
        try HouseholdCopy.clear(in: context)
        try context.save()
    }

    /// Syncs, then keeps syncing on server changes and when the network comes back, until cancelled.
    func start() async {
        await sync()
        let client = client
        let household = householdID
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in client.listChanges(household) { await self.sync() } }
            group.addTask { for await _ in client.reconnects() { await self.sync() } }
        }
    }

    /// Replays queued changes, then (if asked) pulls a fresh snapshot. If the runner is busy, the work
    /// is queued for it and this returns at once.
    func sync(pull: Bool = true) async {
        requestedPull = (requestedPull ?? false) || pull
        guard !isRunning, !isStopped else { return }
        isRunning = true
        defer { isRunning = false }
        while let shouldPull = requestedPull {
            requestedPull = nil
            await replayOnce()
            if shouldPull { await pullOnce() }
        }
    }

    /// Stops the service for good (sign-out). Work still in flight finishes without touching the cache.
    func stop() {
        isStopped = true
    }

    /// Whether results that just arrived may still be written.
    private var mayWrite: Bool { !isStopped && !Task.isCancelled }

    func pull() async { await sync(pull: true) }
    func replayPending() async { await sync(pull: false) }

    /// Applies a change to the cache now and queues it for the server.
    func perform(_ change: OfflineChange) async {
        await perform([change])
    }

    /// One tap's changes, applied and queued together before anything waits on the network, so a second tap can't land
    /// between them (a check-off's restock after its own undo).
    func perform(_ changes: [OfflineChange]) async {
        // Stopped: the cache was (or is about to be) wiped, and a change landing now would outlive it.
        guard !isStopped else { return }
        var sequence = pendingChanges().map(\.sequence).max() ?? 0
        for change in changes {
            sequence += 1
            if let pending = try? PendingChange(sequence: sequence, householdID: householdID, change: change) {
                context.insert(pending)
                applyLocally(change, madeAt: pending.createdAt)
            } else {
                applyLocally(change, madeAt: .now)
            }
        }
        try? context.save()
        pendingCount = pendingChanges().count
        await sync(pull: false)
    }

    /// Adds an item to a list and returns the line's id, usable at once for a check-off.
    @discardableResult
    func addToList(itemID: UUID, list: ListKind, urgency: ListUrgency = .whenever,
                   source: ListItemSource = .manual, note: String? = nil, quantity: String? = nil,
                   planID: UUID? = nil) async -> UUID {
        let lineID = openLine(itemID: itemID, list: list)?.id ?? UUID()
        await perform(.addToList(householdID: householdID, itemID: itemID, list: list, urgency: urgency,
                                 source: source, note: note, lineID: lineID, quantity: quantity, planID: planID))
        return lineAliases[lineID] ?? lineID
    }

    /// "Let the family know" (#405): the note when there is one and it fits, then the tell, so the planners are sent to a list
    /// that already says why. The tell goes either way, and never costs an allergy note its place.
    func letFamilyKnow(itemID: UUID, typed: String, existingNote: String?) async {
        if let note = ListNotes.noteToAdd(typed, after: existingNote) {
            await addToList(itemID: itemID, list: .quick, note: note)
        }
        await perform(.tellFamilyCouldntFind(householdID: householdID, tappedAt: .now))
    }

    /// Marking a staple. Out means it has to be bought, so it goes on the quick list unless it's on a list already. Back in
    /// before anyone bought it, a staple line still open on the quick list comes off; lines added any other way stay.
    /// Turning keep on hand back on also says in, and that takes nothing off.
    func setStock(itemID: UUID, state: StockState?) async {
        // Read before any wait: a pull during one replaces the cached lines.
        let was = stockState(itemID)
        let open = openLines(itemID: itemID)
        let listed = !open.isEmpty
        let stapleLines = open.filter(Self.isOpenStapleLine).map(\.id)
        await perform(.setStock(itemID: itemID, state: state))
        switch state {
        case .out where !listed:
            await addToList(itemID: itemID, list: .quick, source: .staple)
        case .in where was == .out || was == .low:
            for id in stapleLines { await perform(.removeStapleLine(listItemID: id)) }
        default:
            break
        }
    }

    /// After approving: pulls the new weekly list, then takes a staple it has off the quick list, so it's listed once.
    func pullAfterApproving() async {
        dropStaplesAfterPull = true
        await pull()
    }

    private func dropStapleLinesOnTheWeeklyList() async {
        let open = (try? context.fetch(FetchDescriptor<CachedListItem>(predicate: #Predicate { $0.checkedAt == nil }))) ?? []
        let weekly = Set(open.filter { $0.list == .weekly }.map(\.itemID))
        let covered = open.filter { Self.isOpenStapleLine($0) && weekly.contains($0.itemID) }.map(\.id)
        for id in covered { await perform(.removeStapleLine(listItemID: id)) }
    }

    private static func isOpenStapleLine(_ line: CachedListItem) -> Bool {
        line.list == .quick && line.checkedAt == nil && line.sourceRaw == ListItemSource.staple.rawValue
    }

    /// Whether the cached item is a staple, including changes still queued. Nil when it isn't cached.
    func isKeptOnHand(_ itemID: UUID) -> Bool? {
        item(itemID)?.keepOnHand
    }

    func stockState(_ itemID: UUID) -> StockState? {
        item(itemID)?.stockState
    }

    /// Device line ids the server merged into existing lines (kept for this session).
    private var lineAliases: [UUID: UUID] = [:]

    // MARK: - Runner steps

    private func replayOnce() async {
        let pending = pendingChanges()
        guard !pending.isEmpty else {
            isOffline = false
            return
        }
        let entries = pending.compactMap { stored in
            stored.change.map { OfflineReplay.Entry(sequence: stored.sequence, change: $0, attempts: stored.attempts) }
        }
        let client = client
        let report = await OfflineReplay.replay(entries, aliases: lineAliases) { change in
            do {
                if let existing = try await client.send(change) { return .merged(into: existing) }
                return .sent
            } catch {
                return OfflineReplay.classify(error)
            }
        }
        guard mayWrite else { return }

        let finished = Set(report.sent + report.rejected)
        for stored in pending {
            if finished.contains(stored.sequence) || stored.change == nil {
                context.delete(stored)
            } else if let rewritten = report.rewritten[stored.sequence] {
                stored.payload = (try? JSONEncoder().encode(rewritten)) ?? stored.payload
            }
        }
        if let failed = report.failedAttempt, let stored = pending.first(where: { $0.sequence == failed }) {
            stored.attempts += 1
        }
        repointLines(report.aliases)
        try? context.save()
        // This phone already shows what the server just refused, and nothing else will say so: the server didn't change.
        // So does a staple line the server kept, because someone had added it another way, and a restock it passed over.
        // A restock with no stock to compare can't be passed over in a way this phone shows: if the server did restock,
        // Realtime's item change pulls it in.
        let keptMaybe = entries.contains { entry in
            switch entry.change {
            case .removeStapleLine, .restock(_, .some), .restoreStock: report.sent.contains(entry.sequence)
            default: false
            }
        }
        // A check-off that followed a moved line: this phone still has the line where it was.
        let followedMove = entries.contains { entry in
            if case .setChecked(let line, true) = entry.change { report.aliases[line] != nil } else { false }
        }
        if !report.rejected.isEmpty || keptMaybe || followedMove { requestedPull = true }
        pendingCount = pendingChanges().count
        isOffline = !report.remaining.isEmpty
    }

    private func pullOnce() async {
        let drop = dropStaplesAfterPull
        do {
            let snapshot = try await client.fetchSnapshot(householdID, today())
            guard mayWrite else { return }
            try replaceCache(with: snapshot)
            // The server hasn't seen queued changes yet, so they stay visible on top of the snapshot, each as of when it was
            // made: a line added before a store run mustn't read as added during it because a pull came later.
            for pending in pendingChanges() {
                if let change = pending.change { applyLocally(change, madeAt: pending.createdAt) }
            }
            try context.save()
            lastPulled = .now
            if drop {
                dropStaplesAfterPull = false
                await dropStapleLinesOnTheWeeklyList()
            }
        } catch {
            if OfflineReplay.classify(error) == .offline { isOffline = true }
        }
    }

    // MARK: - Cache

    /// Backstop for the sign-out wipe: only this household's data may stay on the device.
    private func removeOtherHouseholds() {
        let household = householdID
        try? context.delete(model: CachedPlan.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: CachedNight.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: CachedListItem.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: CachedItem.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: PendingChange.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: CachedReminders.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: NotificationRecord.self, where: #Predicate { $0.householdID != household })
        try? context.delete(model: CachedHousehold.self, where: #Predicate { $0.id != household })
        try? context.delete(model: CachedMember.self, where: #Predicate { $0.householdID != household })
        try? context.save()
    }

    /// The week starting `start` as the last pull left it, for This Week when the server can't be read (#419). Nil when the phone
    /// holds no plan for that week: only the current week's is cached.
    func cachedWeek(start: CalendarDay) -> OfflineWeek? {
        let household = householdID
        let weekStart = start.isoString
        let plans = (try? context.fetch(FetchDescriptor<CachedPlan>(predicate: #Predicate {
            $0.householdID == household && $0.weekStart == weekStart
        }))) ?? []
        guard let plan = plans.first else { return nil }
        let nights = (try? context.fetch(FetchDescriptor<CachedNight>(predicate: #Predicate {
            $0.householdID == household
        }))) ?? []
        return plan.offlineWeek(nights: nights)
    }

    private func pendingChanges() -> [PendingChange] {
        let household = householdID
        let descriptor = FetchDescriptor<PendingChange>(
            predicate: #Predicate { $0.householdID == household },
            sortBy: [SortDescriptor(\.sequence)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    private func replaceCache(with snapshot: SyncSnapshot) throws {
        let household = householdID
        try context.delete(model: CachedPlan.self, where: #Predicate { $0.householdID == household })
        try context.delete(model: CachedNight.self, where: #Predicate { $0.householdID == household })
        try context.delete(model: CachedListItem.self, where: #Predicate { $0.householdID == household })
        try context.delete(model: CachedItem.self, where: #Predicate { $0.householdID == household })

        let names = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.id, $0.canonicalName) })
        snapshot.plan.map { context.insert(CachedPlan($0, pulledAt: .now)) }
        snapshot.nights.forEach { context.insert(CachedNight($0, householdID: household)) }
        snapshot.items.forEach { context.insert(CachedItem($0)) }
        for row in snapshot.listItems {
            context.insert(CachedListItem(
                id: row.id, householdID: household, itemID: row.itemID, itemName: names[row.itemID] ?? "Item",
                list: row.list, urgency: row.urgency, source: row.source, note: row.note, checkedAt: row.checkedAt,
                quantity: row.quantity, planID: row.planID, createdAt: row.createdAt, nights: row.nights
            ))
        }
    }

    /// After a server merge, the device's line becomes the existing one.
    private func repointLines(_ aliases: [UUID: UUID]) {
        for (deviceLine, existing) in aliases {
            lineAliases[deviceLine] = existing
            guard let line = listLine(deviceLine) else { continue }
            if listLine(existing) == nil {
                line.id = existing
            } else {
                context.delete(line)
            }
        }
    }

    private func applyLocally(_ change: OfflineChange, madeAt: Date) {
        switch change {
        case .setChecked(let listItemID, let checked):
            guard let line = listLine(lineAliases[listItemID] ?? listItemID) else { return }
            line.checkedAt = checked ? (line.checkedAt ?? .now) : nil

        case .setStock(let itemID, let state):
            guard let item = item(itemID) else { return }
            item.stockState = state
            item.keepOnHand = state != nil

        case .removeFromList(let listItemID):
            if let line = listLine(lineAliases[listItemID] ?? listItemID) { context.delete(line) }

        case .restock(let itemID, let ifWas):
            // Re-applied after a pull, so it mirrors the server's check rather than overwriting the snapshot's stock.
            guard let item = item(itemID), item.keepOnHand, ifWas == nil || item.stockState == ifWas else { return }
            item.stockState = .in

        case .restoreStock(let itemID, let state):
            guard let item = item(itemID), item.keepOnHand, item.stockState == .in else { return }
            item.stockState = state

        case .removeStapleLine(let listItemID):
            if let line = listLine(lineAliases[listItemID] ?? listItemID), Self.isOpenStapleLine(line) { context.delete(line) }

        case .teachReceiptAlias, .finishTrip, .tellFamilyCouldntFind:
            break

        case .addToList(let household, let itemID, let list, let urgency, let source, let note, let lineID, let quantity, let planID, let replacing):
            // Mirrors add_to_list: merge into the item's open line on that list; urgency only goes up.
            if let open = openLine(itemID: itemID, list: list) {
                if urgency == .tonight { open.urgency = .tonight }
                open.note = ListNotes.merged(existing: open.note, incoming: note)
                if open.quantity == nil { open.quantity = quantity }
                // Something added on top of a staple's line makes it that line instead, so marking the staple in leaves it.
                if open.sourceRaw == ListItemSource.staple.rawValue { open.sourceRaw = source.rawValue }
            } else {
                context.insert(CachedListItem(
                    id: lineID, householdID: household, itemID: itemID, itemName: item(itemID)?.name ?? "Item",
                    list: list, urgency: urgency, source: source, note: note, checkedAt: nil, quantity: quantity, planID: planID,
                    createdAt: madeAt
                ))
            }
            if let replacing, let line = listLine(lineAliases[replacing] ?? replacing) { context.delete(line) }
        }
    }

    private func openLine(itemID: UUID, list: ListKind) -> CachedListItem? {
        let listRaw = list.rawValue
        return try? context.fetch(FetchDescriptor<CachedListItem>(predicate: #Predicate {
            $0.itemID == itemID && $0.listRaw == listRaw && $0.checkedAt == nil
        })).first
    }

    private func openLines(itemID: UUID) -> [CachedListItem] {
        (try? context.fetch(FetchDescriptor<CachedListItem>(predicate: #Predicate {
            $0.itemID == itemID && $0.checkedAt == nil
        }))) ?? []
    }

    private func listLine(_ id: UUID) -> CachedListItem? {
        try? context.fetch(FetchDescriptor<CachedListItem>(predicate: #Predicate { $0.id == id })).first
    }

    private func item(_ id: UUID) -> CachedItem? {
        try? context.fetch(FetchDescriptor<CachedItem>(predicate: #Predicate { $0.id == id })).first
    }
}
