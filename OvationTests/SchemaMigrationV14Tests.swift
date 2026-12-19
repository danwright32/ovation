import Foundation
import SwiftData
import Testing

/// ovation#933. Version 14 records whether an invoice's not sent is Dan's own answer,
/// given with Mark unsent. A real version 13 store, written through version 13's own
/// frozen classes, opens under version 14 with every row it held, and every invoice
/// in it reads as nobody's answer, since nothing recorded one before.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV14Tests {

    @Test("a real version 13 store opens under version 14 with its invoices, none of them read as Dan's answer")
    func therealStoreMigratesFromVersionThirteen() async throws {
        let checkedAt = Date(timeIntervalSince1970: 1_794_531_600)
        try await ScratchStore.with("real-13") { url in
            try await EarlierVersionStore.write(OvationSchemaV13.self, at: url) { context in
                let client = OvationSchemaV13.Client()
                client.name = "Calder Street Theatre"
                let draft = OvationSchemaV13.Invoice()
                draft.number = 1_123
                draft.client = client
                draft.hourlyRate = Money(dollars: 250)
                let unsure = OvationSchemaV13.Invoice()
                unsure.number = 1_124
                unsure.client = client
                unsure.sentStatus = .couldNotDetermine(checkedAt: checkedAt)
                for model in [client, draft, unsure] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            let draft = try #require(invoices.first { $0.number == 1_123 }, "the draft was lost on the way")
            let unsure = try #require(invoices.first { $0.number == 1_124 }, "the unsure invoice was lost on the way")
            #expect(draft.hourlyRate == Money(dollars: 250))
            #expect(draft.sentStatus == .notSent)
            #expect(unsure.sentStatus == .couldNotDetermine(checkedAt: checkedAt))
            #expect(draft.client?.name == "Calder Street Theatre")
            #expect(!draft.notSentIsDansAnswer, "a draft nobody answered for reads as Dan's answer")
            #expect(!unsure.notSentIsDansAnswer)
        }
    }

    @Test("Dan's answer is read back off the disk, and only on the invoice he gave it for")
    func dansAnswerSurvivesASave() async throws {
        try await ScratchStore.with("fourteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                for number: Int64 in [1_123, 1_124] {
                    let invoice = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                                          hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
                    invoice.number = number
                    invoice.recordSendState(.couldNotDetermine(checkedAt: Date(timeIntervalSince1970: 1_794_531_600)))
                    context.insert(invoice)
                }
                try context.save()
            }
            do {
                let container = try OvationSchema.container(at: url)
                let id = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                    .first { $0.number == 1_123 }).persistentModelID
                try await SendSettler(modelContainer: container).markNotSent(id)
            }
            let invoices = try ModelContext(try OvationSchema.container(at: url)).fetch(FetchDescriptor<Invoice>())
            let answered = try #require(invoices.first { $0.number == 1_123 })
            let other = try #require(invoices.first { $0.number == 1_124 })
            #expect(answered.notSentIsDansAnswer)
            #expect(answered.sentStatus == .notSent)
            #expect(!other.notSentIsDansAnswer, "the answer was read onto an invoice it was not given for")
        }
    }
}
