import Foundation
import SwiftData
import Testing

/// ovation#951. Version 12 adds the correction a sent invoice can carry while it
/// waits to be sent. A real version 11 store, written through version 11's own
/// frozen classes, opens under version 12 with every row it held and NO correction
/// on any invoice: none was opened before version 12, so one appearing would be an
/// edit nobody made.
///
/// KEPT OUT OF `SchemaMigrationTests` for the reason `SchemaMigrationV11Tests` gives.
struct SchemaMigrationV12Tests {

    @Test("a real version 11 store opens under version 12, and no invoice arrives with a correction")
    func therealStoreMigratesFromVersionEleven() async throws {
        let reference = DocumentReference(relativePath: "ab/abc123.pdf", sha256: "abc123", byteCount: 4_096)
        try await ScratchStore.with("real-11") { url in
            try await EarlierVersionStore.write(OvationSchemaV11.self, at: url) { context in
                let client = OvationSchemaV11.Client()
                client.name = "Calder Street Theatre"
                let sent = OvationSchemaV11.Invoice()
                sent.number = 1_133
                sent.client = client
                sent.sentStatus = .sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_531_600))
                sent.taxStatusWhenSent = .notExempt
                let shoot = OvationSchemaV11.Shoot()
                shoot.name = "Autumn Evensong"
                shoot.invoice = sent
                let line = OvationSchemaV11.LineItem()
                line.summary = "Concert photography"
                line.unitAmount = Money(dollars: 450)
                // HOURS OF ITS OWN, so the invoice has a price to carry across: an
                // untimed shoot with no line giving it hours waits on its times.
                line.hours = Hours(whole: 1)
                line.shoot = shoot
                line.invoice = sent
                let message = OvationSchemaV11.SentMessage()
                message.kind = .invoice
                message.subject = "Invoice 1133, Autumn Evensong"
                message.document = reference
                message.invoice = sent
                for model in [client, sent, shoot, line, message] as [any PersistentModel] {
                    context.insert(model)
                }
            }
            #expect(StoreCheckpoint.run(storeURL: url) == .checkpointed)

            let container = try OvationSchema.container(at: url)
            let context = ModelContext(container)
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            let invoice = try #require(invoices.first { $0.number == 1_133 }, "the invoice was lost on the way")
            #expect(invoice.correction == nil, "a correction appeared on an invoice nobody corrected")
            #expect(try context.fetchCount(FetchDescriptor<InvoiceCorrection>()) == 0)
            #expect(invoice.sentStatus.wasSent, "version 11's send state was lost on the way")
            #expect(invoice.taxStatusWhenSent == .notExempt)
            #expect(invoice.lineItems.map(\.summary) == ["Concert photography"])
            #expect(invoice.shoots.map(\.name) == ["Autumn Evensong"])
            #expect(invoice.subtotal.price == Money(dollars: 450), "the migrated invoice no longer prices as it did")
            let message = try #require(invoice.sentMessages.first)
            #expect(message.document == reference, "version 11's kept PDF was lost on the way")

            // AND THE MIGRATED STORE TAKES ONE, which a store that merely opened
            // with no table for the new entities would not.
            try await InvoiceCorrector(modelContainer: container)
                .open(invoice.persistentModelID, on: .stamping(Date(timeIntervalSince1970: 1_794_600_000)))
            let read = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).first)
            #expect(read.correction?.charges == read.charges)
        }
    }

    @Test("a correction keeps what it charges through a save, rows in their order")
    func thechargesSurviveASave() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let shootID = UUID()
        let day = try #require(BusinessCalendar.day(forKey: "2026-08-29"))
        let charges = InvoiceCharges(
            kind: .photography, invoiceDate: day,
            dueDate: BusinessCalendar.day(forKey: "2026-09-12"),
            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, taxStatus: .notExempt,
            discount: Discount(percentBasisPoints: 1_000),
            referralCredit: ReferralCredit(hours: Hours(whole: 1), at: Money(dollars: 250), earnedFrom: nil),
            shoots: [.init(id: shootID, name: "Side by Side concert", when: .dayOnly(day),
                           venue: "Cedar Hill Arts Center", bookingKey: "booking-7",
                           shotFrom: ClockTime(hour: 19, minute: 0), shotUntil: ClockTime(hour: 21, minute: 0))],
            lines: [.init(id: UUID(), summary: "Concert photography", hours: nil,
                          unitAmount: Money(dollars: 250), serviceTypeID: nil, shootID: shootID),
                    .init(id: UUID(), summary: "Gallery prints", hours: nil,
                          unitAmount: Money(dollars: 60), serviceTypeID: UUID(), shootID: nil),
                    .init(id: UUID(), summary: "Second shooter", hours: Hours(whole: 2),
                          unitAmount: Money(dollars: 90), serviceTypeID: nil, shootID: nil)])
        let correction = InvoiceCorrection(openedOn: day, chargedUnder: .notExempt)
        context.insert(correction)
        try correction.hold(charges, in: context)
        try context.save()

        let read = try #require(try ModelContext(container).fetch(FetchDescriptor<InvoiceCorrection>()).first)
        #expect(read.charges == charges)
        #expect(read.charges.pricing.total == charges.pricing.total)
        #expect(read.openedOn == day)
        #expect(read.sentStatus == .notSent)
    }

    @Test("deleting an invoice deletes the correction it carries, and the correction's rows")
    func thecorrectionGoesWithItsInvoice() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = Invoice(client: nil, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-08-29"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.add(Shoot(name: "Side by Side concert", when: nil, venue: nil))
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        let correction = InvoiceCorrection(openedOn: .stamping(Date(timeIntervalSince1970: 1_794_531_600)))
        context.insert(correction)
        try correction.hold(invoice.charges, in: context)
        invoice.correction = correction
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<CorrectionLine>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<CorrectionShoot>()) == 1)

        context.delete(invoice)
        try context.save()

        let reader = ModelContext(container)
        #expect(try reader.fetchCount(FetchDescriptor<InvoiceCorrection>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<CorrectionLine>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<CorrectionShoot>()) == 0)
    }
}
