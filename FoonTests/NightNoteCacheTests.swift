import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Foon

/// A night's note in the offline copy of the week (#419). Who wrote it isn't cached: the app never shows it.
@MainActor
struct NightNoteCacheTests {
    private let household = UUID()

    nonisolated private static func nightRow(id: UUID = UUID(), on day: CalendarDay = CalendarDay(year: 2026, month: 11, day: 2),
                                             note: String?) -> NightRow {
        NightRow(id: id, planID: UUID(), date: day, effort: .normal, dinnerTime: nil, mealID: nil, mealName: nil,
                 quickPick: nil, locked: false, note: note)
    }

    private func service(_ container: ModelContainer, serving rows: @escaping @Sendable () -> [NightRow]) -> SyncService {
        let household = household
        return SyncService(
            householdID: household, context: container.mainContext,
            client: .fake(snapshot: { SyncSnapshot(plan: nil, nights: rows(), listItems: [], items: []) }),
            today: { CalendarDay(year: 2026, month: 11, day: 3) })
    }

    private func cached(_ container: ModelContainer) throws -> [CachedNight] {
        try container.mainContext.fetch(FetchDescriptor<CachedNight>())
    }

    @Test func aPullKeepsEachNightsNote() async throws {
        let container = try SyncService.inMemoryContainer()
        let withNote = Self.nightRow(note: "Dinner at Grandma's")
        let without = Self.nightRow(on: CalendarDay(year: 2026, month: 11, day: 3), note: nil)
        await service(container) { [withNote, without] }.pull()
        let stored = try cached(container)
        #expect(stored.first { $0.id == withNote.id }?.note == "Dinner at Grandma's")
        #expect(stored.first { $0.id == without.id }?.note == nil)
    }

    /// The server clears a kid's note (delete_kid, consent withdrawn, anonymized) by nulling the column, so the next pull
    /// must leave nothing of it on the phone.
    @Test func aNoteTheServerClearedIsGoneFromThePhoneAfterTheNextPull() async throws {
        let container = try SyncService.inMemoryContainer()
        let id = UUID()
        let served = Mutex<String?>("Nora has practice till 6")
        let service = service(container) { [Self.nightRow(id: id, note: served.withLock { $0 })] }
        await service.pull()
        #expect(try cached(container).first?.note == "Nora has practice till 6")

        served.withLock { $0 = nil }
        await service.pull()
        let stored = try cached(container)
        #expect(stored.map(\.id) == [id])
        #expect(stored.first?.note == nil)
    }

    @Test func aNightRowReadsItsNoteAndToleratesAnOlderQueryWithout() throws {
        func decode(_ extra: String) throws -> NightRow {
            let json = """
            {"id": "00000000-0000-0000-0000-0000000000b1", "plan_id": "00000000-0000-0000-0000-0000000000b2",
             "date": "2026-11-02", "effort": "normal", "locked": false, "meals": null\(extra)}
            """
            return try JSONDecoder().decode(NightRow.self, from: Data(json.utf8))
        }
        #expect(try decode(", \"note\": \"Soccer at 5\"").note == "Soccer at 5")
        #expect(try decode(", \"note\": null").note == nil)
        #expect(try decode("").note == nil)
    }

    /// An older app's store has nights saved before `note` existed: the new models must open it, with no note.
    @Test func aNightSavedBeforeNotesExistedOpensWithNone() throws {
        let folder = URL.temporaryDirectory.appending(path: "foon-note-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "cache.store")
        let nightID = UUID()
        do {
            let older = Schema([CachedPlan.self, BeforeNote.CachedNight.self, CachedListItem.self, CachedItem.self,
                                PendingChange.self, CachedReminders.self, NotificationRecord.self])
            let container = try ModelContainer(for: older, configurations: ModelConfiguration(schema: older, url: url))
            let context = ModelContext(container)
            context.insert(BeforeNote.CachedNight(id: nightID, householdID: household))
            try context.save()
        }
        let container = try ModelContainer(for: SyncService.schema,
                                           configurations: ModelConfiguration(schema: SyncService.schema, url: url))
        let stored = try ModelContext(container).fetch(FetchDescriptor<CachedNight>())
        #expect(stored.map(\.id) == [nightID])
        #expect(stored.first?.note == nil)
    }

    @Test func signingOutWipesCachedNotes() async throws {
        let container = try SyncService.inMemoryContainer()
        await service(container) { [Self.nightRow(note: "Dinner at Grandma's")] }.pull()
        try SyncService.clearCache(in: container.mainContext)
        #expect(try cached(container).isEmpty)
    }
}

/// `CachedNight` as it was before #419 added `note`: same entity name and every other attribute, so a store written with
/// it carries the old model's hash. Keep in step with `CachedNight` minus `note`.
private enum BeforeNote {
    @Model
    final class CachedNight {
        @Attribute(.unique) var id: UUID
        var householdID: UUID
        var planID = UUID()
        var date = "2026-11-02"
        var effortRaw = NightEffort.normal.rawValue
        var dinnerTime: String?
        var mealID: UUID?
        var mealName: String?
        var quickPickRaw: String?
        var locked = false

        init(id: UUID, householdID: UUID) {
            self.id = id
            self.householdID = householdID
        }
    }
}
