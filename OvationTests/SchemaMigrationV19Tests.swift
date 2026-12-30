import Foundation
import SwiftData
import Testing

/// ovation#955. Version 19 keeps each send Dan said did not go, with the PDF it kept.
/// A real version 18 store, written through version 18's own frozen classes, opens
/// under version 19 with every invoice and message it held, and no answer invented.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV19Tests {

    @Test("a real version 18 store opens under version 19 with its invoice and message, and no answer")
    func therealStoreMigratesFromVersionEighteen() async throws {
        let sentAt = Date(timeIntervalSince1970: 1_794_531_600)
        try await ScratchStore.with("real-18") { url in
            try await EarlierVersionStore.write(OvationSchemaV18.self, at: url) { context in
                let client = OvationSchemaV18.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calderstreet.example"
                client.sendsStillToReadForPastAddresses = false
                let invoice = OvationSchemaV18.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .notSent
                invoice.notSentIsDansAnswer = true
                let message = OvationSchemaV18.SentMessage()
                message.kind = .reminder
                message.recipients = ["office@calderstreet.example"]
                message.sentAt = sentAt
                message.subject = "Re: Invoice 1123"
                message.messageID = "<m9@messages.example>"
                message.invoice = invoice
                for model in [client, invoice, message] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first, "the invoice was lost on the way")
            #expect(invoice.notSentIsDansAnswer)
            #expect(invoice.unsentAnswers.isEmpty, "an answer arrived that no version 18 store held")
            #expect(try context.fetch(FetchDescriptor<UnsentAnswer>()).isEmpty)
            #expect(invoice.orderedSentMessages.map(\.messageID) == ["<m9@messages.example>"])
        }
    }

    @MainActor
    @Test("an answer is read back off the disk with the send it cleared and the PDF that send kept")
    func ananswerSurvivesTheDisk() async throws {
        let startedAt = Date(timeIntervalSince1970: 1_794_531_600)
        let kept = DocumentReference(relativePath: "a/b.pdf", sha256: "b", byteCount: 1)
        try await ScratchStore.with("nineteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
                let attempt = SendAttempt(destination: ["office@calderstreet.example"], copied: [], wasRedirected: false,
                                          renderSHA256: "b", startedAt: startedAt, document: kept)
                UnsentAnswer.record(.correction, clearing: attempt, on: invoice, in: context)
                try context.save()
            }
            let invoice = try #require(try ModelContext(try OvationSchema.container(at: url))
                .fetch(FetchDescriptor<Invoice>()).first)
            let answer = try #require(invoice.unsentAnswers.first)
            #expect(answer.send == .correction)
            #expect(answer.destination == ["office@calderstreet.example"])
            #expect(answer.startedAt == startedAt)
            #expect(answer.document == kept)
        }
    }
}
