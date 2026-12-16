import Foundation
import Network
import Supabase
import Synchronization

/// Server access for the offline cache, as closures so tests and previews can swap them out.
struct SyncClient: Sendable {
    /// The current week (the latest plan that has started and hasn't ended), its nights, the open
    /// lists plus the last day's check-offs, and the household's items.
    var fetchSnapshot: @Sendable (_ householdID: UUID, _ today: CalendarDay) async throws -> SyncSnapshot
    /// Sends one change. Returns the line's id when it's now another: an added line the server merged into an existing one, or
    /// the quick line a check-off followed after "Couldn't find it" moved its line.
    var send: @Sendable (_ change: OfflineChange) async throws -> UUID?
    /// Fires once the subscription is ready, then whenever the household's lists or items change on
    /// the server (Realtime). Payloads are ignored: the service re-pulls, which also keeps it safe
    /// from Realtime's unfiltered delete events (#6).
    var listChanges: @Sendable (_ householdID: UUID) -> AsyncStream<Void>
    /// Fires when the network comes back, so queued changes go out without waiting for another tap.
    var reconnects: @Sendable () -> AsyncStream<Void>
}

extension SyncClient {
    static func live(_ client: SupabaseClient) -> SyncClient {
        SyncClient(
            fetchSnapshot: { householdID, today in
                let plans: [PlanRow] = try await client.from("plans")
                    .select("id, household_id, week_start, approved_at")
                    .eq("household_id", value: householdID)
                    .lte("week_start", value: today.isoString)
                    .order("week_start", ascending: false)
                    .limit(1)
                    .execute()
                    .value
                let plan = plans.first.flatMap { $0.weekStart.adding(days: 6) >= today ? $0 : nil }

                let nights: [NightRow] = if let plan {
                    try await client.from("plan_nights")
                        .select("id, plan_id, date, effort, dinner_time, meal_id, quick_pick, locked, note, meals(name)")
                        .eq("plan_id", value: plan.id)
                        .order("date")
                        .execute()
                        .value
                } else { [] }

                let dayAgo = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400))
                let listItems: [ListItemRow] = try await client.from("list_items")
                    .select("id, household_id, item_id, list, urgency, source, note, quantity, plan_id, checked_at, created_at, "
                        + "list_item_nights(plan_nights(date, meals(name)))")
                    .eq("household_id", value: householdID)
                    .or("checked_at.is.null,checked_at.gte.\(dayAgo)")
                    .execute()
                    .value

                let items: [ItemRow] = try await client.from("items")
                    .select("id, household_id, canonical_name, category, keep_on_hand, stock_state, note")
                    .eq("household_id", value: householdID)
                    .execute()
                    .value

                return SyncSnapshot(plan: plan, nights: nights, listItems: listItems, items: items)
            },
            send: { change in
                switch change {
                case .setChecked(let listItemID, let checked):
                    // The database stamps who checked it and when.
                    let patch = CheckPatch(checkedAt: checked ? Date() : nil)
                    let updated: [LineID] = try await client.from("list_items").update(patch)
                        .eq("id", value: listItemID).select("id").execute().value
                    guard updated.isEmpty, checked else { return nil }
                    // Gone: "Couldn't find it" may have moved it to the quick list first (#201). What was bought is in the cart, so
                    // the line it moved to is checked off, if nobody has since. A line that went any other way has no trail.
                    let followed: [LineID] = try await client.from("list_items").update(patch)
                        .eq("moved_from", value: listItemID).is("checked_at", value: nil).select("id").execute().value
                    return followed.first?.id
                case .addToList(let householdID, let itemID, let list, let urgency, let source, let note, let lineID, let quantity, let planID, let replacing):
                    if let replacing {
                        let line: LineID = try await client.rpc("move_to_quick_list", params: MoveToQuickListParams(
                            targetLine: replacing, targetHousehold: householdID, targetItem: itemID,
                            itemNote: note, lineID: lineID, itemQuantity: quantity
                        )).select("id").single().execute().value
                        return line.id == lineID ? nil : line.id
                    }
                    let line: LineID = try await client.rpc("add_to_list", params: AddToListParams(
                        targetHousehold: householdID, targetItem: itemID, targetList: list,
                        itemUrgency: urgency, itemSource: source, itemNote: note, lineID: lineID, itemQuantity: quantity, itemPlan: planID
                    )).select("id").single().execute().value
                    return line.id == lineID ? nil : line.id
                case .setStock(let itemID, let state):
                    try await client.from("items")
                        .update(StockPatch(stockState: state, keepOnHand: state != nil))
                        .eq("id", value: itemID)
                        .execute()
                    return nil
                case .removeFromList(let listItemID):
                    try await client.from("list_items").delete().eq("id", value: listItemID).execute()
                    return nil
                case .restock(let itemID, let ifWas):
                    var update = try client.from("items").update(["stock_state": StockState.in.rawValue])
                        .eq("id", value: itemID).eq("keep_on_hand", value: true)
                    if let ifWas { update = update.eq("stock_state", value: ifWas.rawValue) }
                    try await update.execute()
                    return nil
                case .restoreStock(let itemID, let state):
                    try await client.from("items").update(["stock_state": state.rawValue])
                        .eq("id", value: itemID).eq("keep_on_hand", value: true)
                        .eq("stock_state", value: StockState.in.rawValue)
                        .execute()
                    return nil
                case .removeStapleLine(let listItemID):
                    try await client.from("list_items").delete().eq("id", value: listItemID)
                        .eq("source", value: ListItemSource.staple.rawValue).is("checked_at", value: nil).execute()
                    return nil
                case .teachReceiptAlias(let householdID, let rawText, let itemID):
                    try await client.rpc("teach_receipt_alias", params: TeachReceiptAliasParams(
                        targetHousehold: householdID, aliasText: rawText, targetItem: itemID
                    )).execute()
                    return nil
                case .tellFamilyCouldntFind(let householdID, let tappedAt):
                    try await client.rpc("tell_family_couldnt_find", params: TellFamilyCouldntFindParams(
                        targetHousehold: householdID, tappedAt: tappedAt
                    )).execute()
                    return nil
                case .finishTrip(let householdID, let tripID, let finishedAt):
                    try await client.rpc("record_shopping_trip", params: RecordShoppingTripParams(
                        tripID: tripID, targetHousehold: householdID, tripFinishedAt: finishedAt
                    )).execute()
                    return nil
                }
            },
            listChanges: { householdID in
                // A unique topic per subscription: the client reuses channels by topic, and a reused or
                // just-removed channel would silently stop delivering.
                let channel = client.channel("household-\(householdID.uuidString.lowercased())-\(UUID().uuidString)")
                let household = RealtimePostgresFilter.eq("household_id", value: householdID)
                let lines = channel.postgresChange(AnyAction.self, schema: "public", table: "list_items", filter: household)
                let items = channel.postgresChange(AnyAction.self, schema: "public", table: "items", filter: household)
                return AsyncStream { continuation in
                    let listening = Task {
                        try? await channel.subscribeWithError()
                        // One signal once subscribed, so a change made before the subscription was ready is pulled too.
                        continuation.yield()
                        await withTaskGroup(of: Void.self) { group in
                            group.addTask { for await _ in lines { continuation.yield() } }
                            group.addTask { for await _ in items { continuation.yield() } }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in
                        listening.cancel()
                        Task { await client.removeChannel(channel) }
                    }
                }
            },
            reconnects: {
                AsyncStream { continuation in
                    let monitor = NWPathMonitor()
                    let wasOnline = Mutex<Bool?>(nil)
                    monitor.pathUpdateHandler = { path in
                        let online = path.status == .satisfied
                        let before = wasOnline.withLock { state in
                            defer { state = online }
                            return state
                        }
                        if online, before == false { continuation.yield() }
                    }
                    monitor.start(queue: DispatchQueue(label: "com.andrikanich.foon.network"))
                    continuation.onTermination = { _ in monitor.cancel() }
                }
            }
        )
    }
}

private struct LineID: Decodable { let id: UUID }

struct TellFamilyCouldntFindParams: Encodable, Sendable {
    let targetHousehold: UUID
    let tappedAt: Date

    enum CodingKeys: String, CodingKey {
        case targetHousehold = "target_household"
        case tappedAt = "tapped_at"
    }
}

struct RecordShoppingTripParams: Encodable, Sendable {
    let tripID: UUID
    let targetHousehold: UUID
    let tripFinishedAt: Date

    enum CodingKeys: String, CodingKey {
        case tripID = "trip_id"
        case targetHousehold = "target_household"
        case tripFinishedAt = "trip_finished_at"
    }
}

struct TeachReceiptAliasParams: Encodable, Sendable {
    let targetHousehold: UUID
    let aliasText: String
    let targetItem: UUID

    enum CodingKeys: String, CodingKey {
        case targetHousehold = "target_household"
        case aliasText = "alias_text"
        case targetItem = "target_item"
    }
}

// Patches send nulls explicitly so clearing a value reaches the database.

private struct CheckPatch: Encodable, Sendable {
    let checkedAt: Date?
    enum CodingKeys: String, CodingKey { case checkedAt = "checked_at" }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(checkedAt, forKey: .checkedAt)
    }
}

private struct StockPatch: Encodable, Sendable {
    let stockState: StockState?
    let keepOnHand: Bool
    enum CodingKeys: String, CodingKey {
        case stockState = "stock_state"
        case keepOnHand = "keep_on_hand"
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(stockState, forKey: .stockState)
        try container.encode(keepOnHand, forKey: .keepOnHand)
    }
}

struct MoveToQuickListParams: Encodable, Sendable {
    let targetLine: UUID
    let targetHousehold: UUID
    let targetItem: UUID
    let itemNote: String?
    let lineID: UUID
    let itemQuantity: String?

    enum CodingKeys: String, CodingKey {
        case targetLine = "target_line"
        case targetHousehold = "target_household"
        case targetItem = "target_item"
        case itemNote = "item_note"
        case lineID = "line_id"
        case itemQuantity = "item_quantity"
    }

    // PostgREST matches functions by argument names, so every argument is sent, null included.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(targetLine, forKey: .targetLine)
        try container.encode(targetHousehold, forKey: .targetHousehold)
        try container.encode(targetItem, forKey: .targetItem)
        try container.encode(itemNote, forKey: .itemNote)
        try container.encode(lineID, forKey: .lineID)
        try container.encode(itemQuantity, forKey: .itemQuantity)
    }
}

private struct AddToListParams: Encodable, Sendable {
    let targetHousehold: UUID
    let targetItem: UUID
    let targetList: ListKind
    let itemUrgency: ListUrgency
    let itemSource: ListItemSource
    let itemNote: String?
    let lineID: UUID
    let itemQuantity: String?
    let itemPlan: UUID?

    enum CodingKeys: String, CodingKey {
        case targetHousehold = "target_household"
        case targetItem = "target_item"
        case targetList = "target_list"
        case itemUrgency = "item_urgency"
        case itemSource = "item_source"
        case itemNote = "item_note"
        case lineID = "line_id"
        case itemQuantity = "item_quantity"
        case itemPlan = "item_plan"
    }

    // PostgREST matches functions by argument names, so every argument is sent, null included.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(targetHousehold, forKey: .targetHousehold)
        try container.encode(targetItem, forKey: .targetItem)
        try container.encode(targetList, forKey: .targetList)
        try container.encode(itemUrgency, forKey: .itemUrgency)
        try container.encode(itemSource, forKey: .itemSource)
        try container.encode(itemNote, forKey: .itemNote)
        try container.encode(lineID, forKey: .lineID)
        try container.encode(itemQuantity, forKey: .itemQuantity)
        try container.encode(itemPlan, forKey: .itemPlan)
    }
}

extension SyncClient {
    /// No server: an empty week, no changes, no reconnects.
    static let preview = SyncClient(
        fetchSnapshot: { _, _ in SyncSnapshot(plan: nil, nights: [], listItems: [], items: []) },
        send: { _ in nil },
        listChanges: { _ in AsyncStream { $0.finish() } },
        reconnects: { AsyncStream { $0.finish() } }
    )
}
