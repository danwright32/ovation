import Foundation
import SwiftData
import Testing

/// ovation#208 and ovation#1013. The client import every launch runs: read what
/// the store holds, carry out Downbeat's export against it, and save only what it
/// changed, through the undoing save.
///
/// A READ THAT FAILED AND A SAVE THAT FAILED ARE TWO NOTICES, and each leaves the
/// store as it was. A run that changed nothing must not save, and a run whose only
/// effect was a rename must, though it says nothing.
struct LaunchClientImportTests {

    private static let url = URL(fileURLWithPath: "/somewhere/Overture/downbeat-export.json")

    private struct Refused: LocalizedError {
        var errorDescription: String? { "refused on purpose" }
    }

    private static func bytes(_ id: UUID, name: String, email: String) -> Data {
        Data("""
        { "version": 3, "exportedAt": "2026-08-29T15:07:27Z",
          "bookings": [], "venues": [], "blockedDates": [],
          "clients": [{"id": "\(id.uuidString)", "displayName": "\(name)",
                       "email": "\(email)", "contractEmail": ""}] }
        """.utf8)
    }

    /// A store holding one client Downbeat knows, as `name`.
    private static func store(holding id: UUID, as name: String,
                              email: String, contract: String? = nil) throws -> ModelContainer {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: name, taxStatus: .neverRecorded)
        client.setEmail(email)
        client.setContractEmail(contract)
        client.downbeatClientID = id
        context.insert(client)
        try context.save()
        return container
    }

    private static func names(in container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<Client>()).map(\.name).sorted()
    }

    /// Counts the saves the undoing save asks of the store.
    private final class Saves: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.lock(); count += 1; lock.unlock() }
        var made: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    @Test("a client list that cannot be read is its own notice, and the store is unchanged")
    func anUnreadableClientListIsItsOwnNotice() throws {
        let id = UUID()
        let container = try Self.store(holding: id, as: "Old name", email: "old@example.com")

        let notices = ClientImportRunner.importAtLaunch(
            into: container, file: Self.url,
            contentsOf: { _ in Self.bytes(id, name: "New name", email: "new@example.com") },
            readHeld: { _ in throw Refused() })

        #expect(notices == [.couldNotRead(file: "downbeat-export.json", refusal: .notReadable(
            detail: "Ovation could not read its own client list: refused on purpose"))])
        #expect(try Self.names(in: container) == ["Old name"])
    }

    @Test("clients that cannot be saved are their own notice, and the store is unchanged")
    func clientsThatCannotBeSavedAreTheirOwnNotice() throws {
        let id = UUID()
        let container = try Self.store(holding: id, as: "Old name", email: "old@example.com")

        let notices = ClientImportRunner.importAtLaunch(
            into: container, file: Self.url,
            contentsOf: { _ in Self.bytes(id, name: "New name", email: "new@example.com") },
            save: { _ in throw Refused() })

        #expect(notices == [.couldNotRead(file: "downbeat-export.json", refusal: .notReadable(
            detail: "the clients could not be saved: refused on purpose"))])
        #expect(try Self.names(in: container) == ["Old name"])
    }

    @Test("a run whose only effect is a rename says nothing and is saved")
    func aRenameIsSaved() throws {
        let id = UUID()
        let container = try Self.store(holding: id, as: "Old name", email: "old@example.com")
        let saves = Saves()

        let notices = ClientImportRunner.importAtLaunch(
            into: container, file: Self.url,
            contentsOf: { _ in Self.bytes(id, name: "New name", email: "new@example.com") },
            save: { context in
                saves.add()
                try context.save()
            })

        #expect(notices.isEmpty)
        #expect(saves.made == 1)
        #expect(try Self.names(in: container) == ["New name"])
    }

    /// An export with no clients in it.
    @Test("a run that changes nothing saves nothing")
    func aRunThatChangesNothingSavesNothing() throws {
        let id = UUID()
        let container = try Self.store(holding: id, as: "Same name", email: "same@example.com")
        let saves = Saves()

        let notices = ClientImportRunner.importAtLaunch(
            into: container, file: Self.url,
            contentsOf: { _ in
                Data("""
                { "version": 3, "exportedAt": "2026-08-29T15:07:27Z",
                  "bookings": [], "venues": [], "blockedDates": [], "clients": [] }
                """.utf8)
            },
            save: { context in
                saves.add()
                try context.save()
            })

        #expect(notices.isEmpty)
        #expect(saves.made == 0, "a run with nothing to do saved \(saves.made) times")
        #expect(try Self.names(in: container) == ["Same name"])
    }

    /// THE COMMON LAUNCH: Downbeat's export holds the client exactly as Ovation
    /// already does. SwiftData counts assigning a field the value it holds as a
    /// change, so writing the fields again made this save on every launch
    /// (ovation#1049).
    @Test("a launch over a client that already agrees with Downbeat saves nothing")
    func aLaunchOverAnUnchangedClientSavesNothing() throws {
        let id = UUID()
        let container = try Self.store(holding: id, as: "Same name", email: "same@example.com",
                                       contract: "")
        let saves = Saves()

        let notices = ClientImportRunner.importAtLaunch(
            into: container, file: Self.url,
            contentsOf: { _ in Self.bytes(id, name: "Same name", email: "same@example.com") },
            save: { context in
                saves.add()
                try context.save()
            })

        #expect(notices.isEmpty)
        #expect(saves.made == 0, "a launch with nothing new saved \(saves.made) times")
        #expect(try Self.names(in: container) == ["Same name"])
    }
}
