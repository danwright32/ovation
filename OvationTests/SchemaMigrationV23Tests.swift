import Foundation
import SwiftData
import Testing

struct SchemaMigrationV23Tests {

    private static let sentAt = Date(timeIntervalSince1970: 1_794_531_600)

    @Test("a real version 22 store opens under version 23 with every invoice as it was and no It was on any")
    func therealStoreMigrates() async throws {
        try await ScratchStore.with("real-22") { url in
            try await EarlierVersionStore.write(OvationSchemaV22.self, at: url) { context in
                let client = OvationSchemaV22.Client()
                client.name = "Cedar Hill Youth Orchestra"
                let invoice = OvationSchemaV22.Invoice()
                invoice.number = 1_042
                invoice.client = client
                invoice.sentStatus = .sent(route: .ovationSentIt, at: Self.sentAt)
                let shoot = OvationSchemaV22.Shoot()
                shoot.name = "Autumn Evensong"
                shoot.invoice = invoice
                let sent = OvationSchemaV22.SentMessage()
                sent.recipients = ["booker@client.example"]
                sent.copied = ["treasurer@client.example"]
                sent.sentAt = Self.sentAt
                sent.invoice = invoice
                let draft = OvationSchemaV22.Invoice()
                draft.client = client
                for model in [client, invoice, shoot, sent, draft] as [any PersistentModel] { context.insert(model) }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            #expect(try context.fetchCount(FetchDescriptor<Invoice>()) == 2)
            let draft = try #require(try context.fetch(
                FetchDescriptor<Invoice>(predicate: #Predicate { $0.number == nil })).first)
            #expect(draft.itWas == nil)
            #expect(draft.client?.name == "Cedar Hill Youth Orchestra")
            let invoice = try #require(try context.fetch(
                FetchDescriptor<Invoice>(predicate: #Predicate { $0.number == 1_042 })).first)
            #expect(invoice.itWas == nil)
            #expect(invoice.sentStatus == .sent(route: .ovationSentIt, at: Self.sentAt))
            #expect(invoice.shootNamesInOrder == ["Autumn Evensong"])
            #expect(invoice.orderedSentMessages.first?.copied == ["treasurer@client.example"])
            #expect(invoice.client?.name == "Cedar Hill Youth Orchestra")
        }
    }

    @MainActor
    @Test("the It was an invoice went out with is read back off the disk")
    func theItWasSurvivesTheDisk() async throws {
        try await ScratchStore.with("twenty-three") { url in
            try OvationSchema.container(at: url).saveUndoingOnFailure { context in
                try InvoiceFixtures.invoice("Ordinary", in: context).itWas = "a fantastic concert"
                return {}
            }
            let context = ModelContext(try OvationSchema.container(at: url))
            #expect(try context.fetch(FetchDescriptor<Invoice>()).first?.itWas == "a fantastic concert")
        }
    }
}
