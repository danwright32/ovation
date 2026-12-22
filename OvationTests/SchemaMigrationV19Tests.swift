import Foundation
import SwiftData
import Testing

/// ovation#1165. Version 19 keeps Gmail's own id for each sent message. A real
/// version 18 store, written through version 18's own frozen classes, opens under
/// version 19 with every message it held, a reminder still waiting on Gmail
/// included, and none of them holding a Gmail id: nothing reads the Sent folder to
/// fill one in (Dan, 2026-12-21), so those rows keep the timing rules.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV19Tests {

    @Test("a real version 18 store opens under version 19 with its messages, none holding a Gmail id")
    func therealStoreMigratesFromVersionEighteen() async throws {
        let sentAt = Date(timeIntervalSince1970: 1_794_531_600)
        let since = sentAt.addingTimeInterval(3_600)
        try await ScratchStore.with("real-18") { url in
            try await EarlierVersionStore.write(OvationSchemaV18.self, at: url) { context in
                let client = OvationSchemaV18.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calderstreet.example"
                client.sendsStillToReadForPastAddresses = false
                let invoice = OvationSchemaV18.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .sent(route: .ovationSentIt, at: sentAt)
                let issuing = OvationSchemaV18.SentMessage()
                issuing.kind = .invoice
                issuing.recipients = ["office@calderstreet.example"]
                issuing.sentAt = sentAt
                issuing.subject = "Invoice 1123"
                issuing.gmailThreadID = "thread-9"
                issuing.messageID = "<m9@messages.example>"
                issuing.invoice = invoice
                let waiting = OvationSchemaV18.SentMessage()
                waiting.kind = .reminder
                waiting.recipients = ["office@calderstreet.example"]
                waiting.sentAt = since
                waiting.subject = "Re: Invoice 1123"
                waiting.unconfirmedSince = since
                waiting.threadAskedFor = "thread-9"
                waiting.invoice = invoice
                for model in [client, invoice, issuing, waiting] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first, "the invoice was lost on the way")
            let rows = invoice.everySentMessageRow
            #expect(rows.count == 2, "a message was lost on the way")
            #expect(rows.allSatisfy { $0.gmailMessageID == nil }, "a message from before version 19 arrived holding a Gmail id")
            #expect(invoice.orderedSentMessages.map(\.messageID) == ["<m9@messages.example>"])
            let reminder = try #require(rows.first { $0.kind == .reminder })
            #expect(reminder.unconfirmedSince == since)
            #expect(reminder.threadAskedFor == "thread-9")
        }
    }

    @MainActor
    @Test("a Gmail id is read back off the disk as it was kept")
    func agmailIDSurvivesTheDisk() async throws {
        try await ScratchStore.with("nineteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let row = SentMessage(kind: .invoice, recipients: ["office@calderstreet.example"],
                                      sentAt: Date(timeIntervalSince1970: 1_794_531_600), subject: "Invoice 1123",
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
