import Foundation
import SwiftData
import Testing

/// ovation#1054. Version 17 records which of a client's past addresses were found
/// from its sends, whether its sends are still to be read for them, and which past
/// addresses Dan removed while they were. A real
/// version 16 store, written through version 16's own frozen classes, opens under
/// version 17 with every row it held, and every client in it waits to be read once.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV17Tests {

    @Test("a real version 16 store opens under version 17 with its clients and sends, each client still to be read and nothing found yet")
    func therealStoreMigratesFromVersionSixteen() async throws {
        let sentAt = Date(timeIntervalSince1970: 1_794_531_600)
        try await ScratchStore.with("real-16") { url in
            try await EarlierVersionStore.write(OvationSchemaV16.self, at: url) { context in
                let client = OvationSchemaV16.Client()
                client.name = "Calder Street Theatre"
                client.email = "office@calderstreet.example"
                client.pastAddresses = ["booker@calderstreet.example"]
                let invoice = OvationSchemaV16.Invoice()
                invoice.number = 1_123
                invoice.client = client
                invoice.sentStatus = .sent(route: .ovationSentIt, at: sentAt)
                invoice.notSentIsDansAnswer = false
                let message = OvationSchemaV16.SentMessage()
                message.recipients = ["treasurer@calderstreet.example"]
                message.sentAt = sentAt
                message.invoice = invoice
                for model in [client, invoice, message] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let context = ModelContext(try OvationSchema.container(at: url))
            let client = try #require(try context.fetch(FetchDescriptor<Client>()).first, "the client was lost on the way")
            #expect(client.name == "Calder Street Theatre")
            #expect(client.emailForInvoices == "office@calderstreet.example")
            #expect(client.addressesUsedBefore == ["booker@calderstreet.example"])
            #expect(client.sendsStillToReadForPastAddresses, "a client from before version 17 arrived already read")
            #expect(client.pastAddressesFoundFromSends == nil)
            #expect(client.pastAddressesRemovedWhileSendsUnread == nil)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            #expect(invoice.number == 1_123)
            #expect(invoice.sentMessages.map(\.recipients) == [["treasurer@calderstreet.example"]])
        }
    }

    @Test("a client made under version 17 is read back off the disk with nothing still to read")
    func anewClientIsSavedAsRead() async throws {
        try await ScratchStore.with("seventeen") { url in
            do {
                let context = ModelContext(try OvationSchema.container(at: url))
                let client = Client(name: "Calder Street Theatre", taxStatus: .exempt)
                client.setEmail("office@calderstreet.example")
                context.insert(client)
                try context.save()
            }
            let client = try #require(try ModelContext(try OvationSchema.container(at: url))
                .fetch(FetchDescriptor<Client>()).first)
            #expect(!client.sendsStillToReadForPastAddresses)
        }
    }
}
