import Foundation
import SwiftData
import Testing

@MainActor
enum LostSendFixture {

    static let begun = Date(timeIntervalSince1970: 1_794_531_600)
    static let foundAt = begun.addingTimeInterval(30)
    static let anHourOn = begun.addingTimeInterval(3_600)
    static let recipients = ["booker@client.example", "accounts@client.example"]
    static let page = DocumentReference(relativePath: "2026/a.pdf", sha256: String(repeating: "a", count: 64),
                                        byteCount: 4)

    static func attempt(from begun: Date = begun, to recipients: [String] = recipients) -> SendAttempt {
        SendAttempt(destination: recipients, copied: [], wasRedirected: false, renderSHA256: "abc", startedAt: begun,
                    document: page)
    }

    static func add(_ status: SentStatus, number: Int64? = 1_123, to container: ModelContainer,
                    canceled: Bool = false) throws -> PersistentIdentifier {
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("current@client.example")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = number
        invoice.recordSendState(status)
        if canceled {
            invoice.closure = .cancelled(on: try #require(BusinessCalendar.day(forKey: "2026-11-13")), reason: "a duplicate")
        }
        context.insert(invoice)
        try context.save()
        return invoice.persistentModelID
    }

    static func cancel(_ id: PersistentIdentifier, in container: ModelContainer) throws {
        let context = ModelContext(container)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
            .closure = .cancelled(on: try #require(BusinessCalendar.day(forKey: "2026-11-13")), reason: "a duplicate")
        try context.save()
    }

    static func sendAgain(_ id: PersistentIdentifier, _ status: SentStatus, in container: ModelContainer) throws {
        let context = ModelContext(container)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
            .recordSendState(status)
        try context.save()
    }

    static func markUnsent(_ id: PersistentIdentifier, in container: ModelContainer) async throws {
        try await SendSettler(modelContainer: container).markNotSent(id)
    }

    static func reread(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
    }

    static func message(_ id: String = "m1", to addresses: String = recipients.joined(separator: ", "),
                        at moment: Date = foundAt, label: String = "SENT") -> String {
        let milliseconds = Int64(moment.timeIntervalSince1970 * 1_000)
        return #"{"id":"\#(id)","labelIds":["\#(label)"],"internalDate":"\#(milliseconds)","payload":{"headers":[{"name":"To","value":"\#(addresses)"},{"name":"Subject","value":"Invoice 1123"}]}}"#
    }

    static func mailbox(_ messages: [String: String]) -> FakeMailbox {
        FakeMailbox(ids: messages.keys.sorted(), messages: messages)
    }
}
