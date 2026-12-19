import Foundation
import SwiftData
import Testing

/// ovation#1017. Version 14 keeps, on a client, every address it used to be reached
/// at. A real version 13 store, written through version 13's own frozen classes,
/// opens under version 14 with every row it held.
///
/// THE FIXTURE HOLDS A CLIENT WITH BOTH ADDRESSES AND AN INVOICE SENT TO ONE OF THEM,
/// with a correction's message beside it carrying what version 13 added. So the
/// client opens with both addresses and none it has left, the invoice still reads
/// as sent to its client, and version 13's own values are still on the message.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV14Tests {

    private static let sentAt = Date(timeIntervalSince1970: 1_794_531_600)
    private static let appliedAt = Date(timeIntervalSince1970: 1_796_100_000)

    @Test("a real version 13 store opens under version 14 with each client's addresses, and none it has left")
    func therealStoreMigratesFromVersionThirteen() async throws {
        try await ScratchStore.with("real-13") { url in
            try await EarlierVersionStore.write(OvationSchemaV13.self, at: url) { context in
                let client = OvationSchemaV13.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calder.example"
                client.contractEmail = "box@calder.example"
                client.paymentTermDays = 30
                let sent = OvationSchemaV13.Invoice()
                sent.number = 1_042
                sent.client = client
                sent.hourlyRate = Money(dollars: 250)
                sent.sentStatus = .sent(route: .ovationSentIt, at: Self.sentAt)
                let first = OvationSchemaV13.SentMessage()
                first.kind = .invoice
                first.recipients = ["office@calder.example"]
                first.sentAt = Self.sentAt
                first.invoice = sent
                let corrected = OvationSchemaV13.SentMessage()
                corrected.kind = .correction
                corrected.recipients = ["office@calder.example"]
                corrected.sentAt = Self.appliedAt
                corrected.appliedAt = Self.appliedAt
                corrected.establishedBy = .danSaidSo
                corrected.invoice = sent
                for model in [client, sent, first, corrected] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let container = try OvationSchema.container(at: url)
            let context = ModelContext(container)
            // THE CLIENT IS REACHED FROM THE INVOICE, never the invoice from the
            // client's list: with the relationship read from both ends this context
            // was not released, and the scratch store says so.
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.number == 1_042 },
                                       "the invoice was lost on the way")
            let client = try #require(invoice.client, "the invoice lost its client on the way")
            #expect(client.name == "Calder Street Theatre")
            #expect(client.email == "office@calder.example")
            #expect(client.contractEmail == "box@calder.example")
            #expect(client.paymentTermDays == 30)
            #expect(client.pastAddresses == nil, "addresses appeared that no version kept")
            #expect(client.ownAddresses == ClientAddresses(fields: ["office@calder.example", "box@calder.example"]))

            #expect(invoice.hourlyRate == Money(dollars: 250))
            #expect(invoice.sentMessages.count == 2)
            let corrected = try #require(invoice.sentMessages.first { $0.kind == .correction })
            #expect(corrected.appliedAt == Self.appliedAt, "version 13's own value was lost on the way")
            #expect(corrected.establishedBy == .danSaidSo)
            #expect(invoice.whyItIsNotATestInvoice == .reachedTheClient)
        }
    }

    @Test("an address a client leaves under version 14 is read back off the disk, beside the two it has now")
    func theaddressesLeftSurviveASave() async throws {
        try await ScratchStore.with("fourteen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let client = Client(name: "Calder Street Theatre", taxStatus: .notExempt)
                client.setEmail("office@calder.example")
                client.setContractEmail("box@calder.example")
                context.insert(client)
                let never = Client(name: "Drayton Arts", taxStatus: .exempt)
                never.setEmail("office@draytonarts.example")
                context.insert(never)
                try context.save()
                client.setEmail("frontdesk@calder.example")
                client.setContractEmail("treasurer@calder.example")
                try context.save()
            }
            let context = ModelContext(try OvationSchema.container(at: url))
            let clients = try context.fetch(FetchDescriptor<Client>())
            let moved = try #require(clients.first { $0.name == "Calder Street Theatre" })
            #expect(moved.email == "frontdesk@calder.example", "the addresses left were read over the one it has")
            #expect(moved.contractEmail == "treasurer@calder.example")
            #expect(moved.pastAddresses == ["office@calder.example", "box@calder.example"])
            #expect(moved.ownAddresses.areAmong(["box@calder.example"]))
            let never = try #require(clients.first { $0.name == "Drayton Arts" })
            #expect(never.pastAddresses == nil, "a client that never moved reads as having left an address")
            #expect(never.email == "office@draytonarts.example")
        }
    }
}
