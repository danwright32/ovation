import Foundation
import SwiftData
import Testing

/// ovation#1165. Version 20 keeps Gmail's own id for each sent message. A real
/// version 18 store and a real version 19 store, each written through that
/// version's own frozen classes, open under version 20 with every row they held,
/// a reminder still waiting on Gmail and Dan's answer that a send did not go
/// included, and no message holding a Gmail id: nothing reads the Sent folder to
/// fill one in (Dan, 2026-12-21), so those rows keep the timing rules.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV20Tests {

    static let sentAt = Date(timeIntervalSince1970: 1_794_531_600)
    static let since = sentAt.addingTimeInterval(3_600)
    static let kept = DocumentReference(relativePath: "a/b.pdf", sha256: "b", byteCount: 1)

    @Test("a real version 18 store opens under version 20 with every row, no message holding a Gmail id")
    func therealStoreMigratesFromVersionEighteen() async throws {
        try await ScratchStore.with("real-18") { url in
            try await EarlierVersionStore.write(OvationSchemaV18.self, at: url) { context in
                let client = OvationSchemaV18.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calderstreet.example"
                client.sendsStillToReadForPastAddresses = false
                let invoice = OvationSchemaV18.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .sent(route: .ovationSentIt, at: Self.sentAt)
                let issuing = OvationSchemaV18.SentMessage()
                issuing.kind = .invoice
                issuing.recipients = ["office@calderstreet.example"]
                issuing.sentAt = Self.sentAt
                issuing.subject = "Invoice 1123"
                issuing.gmailThreadID = "thread-9"
                issuing.messageID = "<m9@messages.example>"
                issuing.invoice = invoice
                let waiting = OvationSchemaV18.SentMessage()
                waiting.kind = .reminder
                waiting.recipients = ["office@calderstreet.example"]
                waiting.sentAt = Self.since
                waiting.subject = "Re: Invoice 1123"
                waiting.unconfirmedSince = Self.since
                waiting.threadAskedFor = "thread-9"
                waiting.invoice = invoice
                for model in [client, invoice, issuing, waiting] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            #expect(try context.fetchCount(FetchDescriptor<Client>()) == 1, "the client was lost on the way")
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first, "the invoice was lost on the way")
            let rows = invoice.everySentMessageRow
            #expect(rows.count == 2, "a message was lost on the way")
            #expect(try context.fetchCount(FetchDescriptor<SentMessage>()) == 2)
            #expect(rows.allSatisfy { $0.gmailMessageID == nil }, "a message from before version 20 arrived holding a Gmail id")
            #expect(invoice.orderedSentMessages.map(\.messageID) == ["<m9@messages.example>"])
            let reminder = try #require(rows.first { $0.kind == .reminder })
            #expect(reminder.unconfirmedSince == Self.since)
            #expect(reminder.threadAskedFor == "thread-9")
            #expect(invoice.unsentAnswers.isEmpty)
        }
    }

    @Test("a real version 19 store opens under version 20 with every row and Dan's answer, no message holding a Gmail id")
    func therealStoreMigratesFromVersionNineteen() async throws {
        try await ScratchStore.with("real-19") { url in
            try await EarlierVersionStore.write(OvationSchemaV19.self, at: url) { context in
                let client = OvationSchemaV19.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calderstreet.example"
                client.sendsStillToReadForPastAddresses = false
                let invoice = OvationSchemaV19.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .notSent
                invoice.notSentIsDansAnswer = true
                let reminder = OvationSchemaV19.SentMessage()
                reminder.kind = .reminder
                reminder.recipients = ["office@calderstreet.example"]
                reminder.sentAt = Self.sentAt
                reminder.subject = "Re: Invoice 1123"
                reminder.gmailThreadID = "thread-9"
                reminder.messageID = "<m9@messages.example>"
                reminder.invoice = invoice
                let waiting = OvationSchemaV19.SentMessage()
                waiting.kind = .copy
                waiting.recipients = ["office@calderstreet.example"]
                waiting.sentAt = Self.since
                waiting.subject = "Invoice 1123"
                waiting.unconfirmedSince = Self.since
                waiting.invoice = invoice
                let answer = OvationSchemaV19.UnsentAnswer()
                answer.send = .invoice
                answer.destination = ["office@calderstreet.example"]
                answer.startedAt = Self.sentAt.addingTimeInterval(-60)
                answer.document = Self.kept
                answer.invoice = invoice
                for model in [client, invoice, reminder, waiting, answer] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            #expect(try context.fetchCount(FetchDescriptor<Client>()) == 1, "the client was lost on the way")
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first, "the invoice was lost on the way")
            #expect(invoice.notSentIsDansAnswer)
            let rows = invoice.everySentMessageRow
            #expect(rows.count == 2, "a message was lost on the way")
            #expect(try context.fetchCount(FetchDescriptor<SentMessage>()) == 2)
            #expect(rows.allSatisfy { $0.gmailMessageID == nil }, "a message from before version 20 arrived holding a Gmail id")
            #expect(rows.first { $0.kind == .copy }?.unconfirmedSince == Self.since)
            #expect(rows.first { $0.kind == .reminder }?.messageID == "<m9@messages.example>")
            #expect(try context.fetchCount(FetchDescriptor<UnsentAnswer>()) == 1, "Dan's answer was lost on the way")
            let answer = try #require(invoice.unsentAnswers.first)
            #expect(answer.send == .invoice)
            #expect(answer.destination == ["office@calderstreet.example"])
            #expect(answer.startedAt == Self.sentAt.addingTimeInterval(-60))
            #expect(answer.document == Self.kept)
        }
    }

    @MainActor
    @Test("a Gmail id is read back off the disk as it was kept")
    func agmailIDSurvivesTheDisk() async throws {
        try await ScratchStore.with("twenty") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let row = SentMessage(kind: .invoice, recipients: ["office@calderstreet.example"], copied: [],
                                      sentAt: Self.sentAt, subject: "Invoice 1123",
                                      gmailThreadID: "thread-9", messageID: nil, gmailMessageID: "18c0ffee",
                                      document: nil, figures: nil)
                context.insert(row)
                try context.save()
            }
            let row = try #require(try ModelContext(try OvationSchema.container(at: url))
                .fetch(FetchDescriptor<SentMessage>()).first)
            #expect(row.gmailMessageID == "18c0ffee")
            #expect(row.messageID == nil)
        }
    }
}
