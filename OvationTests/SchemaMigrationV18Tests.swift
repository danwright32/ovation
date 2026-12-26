import Foundation
import SwiftData
import Testing

/// ovation#1150. Version 18 records whether a sent message is still waiting on Gmail.
/// A real version 17 store, written through version 17's own frozen classes, opens
/// under version 18 with every message it held, each one known to have gone and so
/// counted as before.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV18Tests {

    @Test("a real version 17 store opens under version 18 with its reminder, which arrives confirmed and counted")
    func therealStoreMigratesFromVersionSeventeen() async throws {
        let sentAt = Date(timeIntervalSince1970: 1_794_531_600)
        try await ScratchStore.with("real-17") { url in
            try await EarlierVersionStore.write(OvationSchemaV17.self, at: url) { context in
                let client = OvationSchemaV17.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calderstreet.example"
                client.sendsStillToReadForPastAddresses = false
                let invoice = OvationSchemaV17.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .sent(route: .ovationSentIt, at: sentAt)
                let message = OvationSchemaV17.SentMessage()
                message.kind = .reminder
                message.recipients = ["office@calderstreet.example"]
                message.sentAt = sentAt
                message.subject = "Re: Invoice 1123"
                message.gmailThreadID = "thread-9"
                message.messageID = "<m9@messages.example>"
                message.invoice = invoice
                for model in [client, invoice, message] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first, "the invoice was lost on the way")
            let message = try #require(invoice.everySentMessageRow.first, "the reminder was lost on the way")
            #expect(message.unconfirmedSince == nil, "a message from before version 18 arrived waiting on Gmail")
            #expect(message.threadAskedFor == nil)
            #expect(message.isConfirmed)
            #expect(invoice.orderedSentMessages.map(\.messageID) == ["<m9@messages.example>"])
            #expect(invoice.orderedSentMessages.first?.kind == .reminder)
        }
    }

    @MainActor
    @Test("a reminder waiting on Gmail is read back off the disk still waiting, with the thread it was sent into")
    func anunconfirmedRowSurvivesTheDisk() async throws {
        let since = Date(timeIntervalSince1970: 1_794_531_600)
        try await ScratchStore.with("eighteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let row = SentMessage.awaitingGmail(.reminder, to: ["office@calderstreet.example"], copied: [], since: since,
                                                    subject: "Re: Invoice 1123", threadAskedFor: "thread-9",
                                                    document: DocumentReference(relativePath: "a/b.pdf", sha256: "b", byteCount: 1),
                                                    figures: InvoiceSenderTests.pageFigures)
                context.insert(row)
                try context.save()
            }
            let row = try #require(try ModelContext(try OvationSchema.container(at: url))
                .fetch(FetchDescriptor<SentMessage>()).first)
            #expect(row.unconfirmedSince == since)
            #expect(row.threadAskedFor == "thread-9")
            #expect(row.gmailThreadID == nil, "the thread asked for was written as the thread Gmail reported")
            #expect(!row.isConfirmed)
        }
    }
}
