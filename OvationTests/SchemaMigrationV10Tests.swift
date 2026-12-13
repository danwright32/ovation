import Foundation
import SwiftData
import Testing

/// ovation#47. Version 10 adds the link between a cancelled invoice and the draft
/// that replaced it. A real version 9 store, written through version 9's own frozen
/// classes, opens under version 10 with every row it held and NO link on any of
/// them: no invoice was cancelled and redrafted before version 10, so a link
/// appearing on one would be a history nobody made.
///
/// KEPT OUT OF `SchemaMigrationTests` because that file already carries one case
/// per earlier version; this one is the same shape for the newest step.
struct SchemaMigrationV10Tests {

    @Test("a real version 9 store opens under version 10, and no invoice arrives linked to another")
    func therealStoreMigratesFromVersionNine() async throws {
        try await ScratchStore.with("real-9") { url in
            let batch = UUID()
            try await EarlierVersionStore.write(OvationSchemaV9.self, at: url) { context in
                let client = OvationSchemaV9.Client()
                client.name = "Calder Street Theatre"
                let cancelled = OvationSchemaV9.Invoice()
                cancelled.number = 1_133
                cancelled.client = client
                cancelled.importBatchID = batch
                let other = OvationSchemaV9.Invoice()
                other.number = 1_134
                other.client = client
                let payment = OvationSchemaV9.Payment()
                payment.amount = Money(dollars: 250)
                payment.client = client
                let allocation = OvationSchemaV9.PaymentAllocation()
                allocation.amount = Money(dollars: 250)
                allocation.payment = payment
                allocation.invoice = cancelled
                allocation.source = .recordedWithThePayment
                for model in [client, cancelled, other, payment, allocation] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let container = try OvationSchema.container(at: url)
            let context = ModelContext(container)
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            #expect(Set(invoices.compactMap(\.number)) == [1_133, 1_134])
            #expect(invoices.allSatisfy { $0.replacedBy == nil && $0.replaces == nil },
                    "a link appeared on a row no redraft ever made")
            let first = try #require(invoices.first { $0.number == 1_133 })
            #expect(first.importBatchID == batch, "version 9's own field was lost on the way")
            #expect(first.client?.name == "Calder Street Theatre")
            let allocation = try #require(try context.fetch(FetchDescriptor<PaymentAllocation>()).first)
            #expect(allocation.invoice?.number == 1_133)
            #expect(allocation.amount == Money(dollars: 250))
        }
    }

    @Test("version 9 is frozen without the link version 10 added")
    func theolderVersionHasNoLink() {
        #expect(ObjectIdentifier(OvationSchemaV9.Invoice.self) != ObjectIdentifier(Invoice.self),
                "version 10 is using version 9's class, so the two describe one shape")
        #expect(ObjectIdentifier(OvationSchemaV9.Payment.self) != ObjectIdentifier(Payment.self))
    }

    @Test("the link is one relationship seen from both ends, and it survives a save")
    func thelinkIsSeenFromBothEnds() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let old = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                          hourlyRate: .zero, taxRate: .newYorkCity, createdOn: nil)
        let new = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                          hourlyRate: .zero, taxRate: .newYorkCity, createdOn: nil)
        context.insert(old)
        context.insert(new)
        old.replacedBy = new
        try context.save()

        let reader = ModelContext(container)
        let all = try reader.fetch(FetchDescriptor<Invoice>())
        let readOld = try #require(all.first { $0.id == old.id })
        let readNew = try #require(all.first { $0.id == new.id })
        #expect(readOld.replacedBy?.id == new.id)
        #expect(readNew.replaces?.id == old.id)
        #expect(readOld.replaces == nil)
        #expect(readNew.replacedBy == nil)
    }
}
