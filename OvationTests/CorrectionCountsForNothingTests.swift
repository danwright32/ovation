import Foundation
import SwiftData
import Testing

/// ovation#46, R2 and R6. While a correction waits to be sent, nothing that counts
/// reads it: the invoice's own figures, the list's bands and figures, the tax
/// export, held money, the Clients screen and the page a reminder or a copy sends
/// are each exactly what they were before it was opened, whatever the correction
/// would charge. Only the row's action word and age change, to Review (PRD 11p).
@MainActor
struct CorrectionCountsForNothingTests {

    /// 28 May 2026.
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)
    private static let today = BusinessDate.stamping(now)

    /// Every figure that counts for invoice 1042 and its client, read through a
    /// fresh context each time.
    struct Figures: Equatable {
        let total: InvoiceAmount
        let tax: InvoiceAmount
        let paid: Money
        let outstanding: InvoiceAmount
        let paymentState: InvoicePaymentState
        let standing: InvoiceStanding
        /// Every row's band and figures. A row's action and age are left out: a
        /// waiting correction puts Review in their place (PRD 11p), which is a word
        /// on the row, not a figure.
        let list: [ListedRow]
        let heldOnTheRail: String?
        let heldForTheClient: Money
        let export: CSVDocument
        let exportTotal: Money?
        let exportSalesTax: Money?
        let clients: ClientsPresenter
        /// The page a reminder or a copy is drawn from.
        let page: InvoiceDocument
    }

    struct ListedRow: Equatable {
        let band: InvoiceBand
        let client: String
        let shoot: String
        let shootDate: String
        let number: String
        let amount: String
    }

    private static func listed(_ bands: [InvoiceListPresenter.BandRows]) -> [ListedRow] {
        bands.flatMap { band in
            band.rows.map {
                ListedRow(band: band.band, client: $0.client, shoot: $0.shoot, shootDate: $0.shootDate,
                          number: $0.number, amount: $0.amount)
            }
        }
    }

    private static func action(on number: String, in container: ModelContainer) throws -> String? {
        let invoices = try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        let rows = InvoiceListPresenter(invoices: invoices, heldMoney: [:], today: today,
                                        sendsUnderWay: [], foundNotRecorded: []).shown.flatMap(\.rows)
        return try #require(rows.first { $0.number == number }).action
    }

    private static func figures(in container: ModelContainer) throws -> Figures {
        let context = ModelContext(container)
        let invoices = try context.fetch(FetchDescriptor<Invoice>())
            .sorted { ($0.number ?? 0) < ($1.number ?? 0) }
        let clients = try context.fetch(FetchDescriptor<Client>()).sorted { $0.name < $1.name }
        let invoice = try #require(invoices.first { $0.number == 1_042 })
        let client = try #require(invoice.client)
        let held = Dictionary(uniqueKeysWithValues: clients.map { ($0, $0.moneyHeld) })
        let export = TaxExport.income(from: invoices, in: .calendarYear(2026))
        return Figures(
            total: invoice.total, tax: invoice.tax, paid: invoice.amountPaid,
            outstanding: invoice.amountOutstanding, paymentState: invoice.paymentState,
            standing: InvoiceStanding(of: invoice, today: today, couldSettleMoreThanOne: false),
            list: listed(InvoiceListPresenter(invoices: invoices, heldMoney: held, today: today,
                                              sendsUnderWay: [], foundNotRecorded: []).shown),
            heldOnTheRail: InvoiceListSource.heldMoneyLine(clients),
            heldForTheClient: client.moneyHeld,
            export: export.document, exportTotal: export.total, exportSalesTax: export.salesTax,
            clients: ClientsPresenter(clients: clients),
            page: try InvoiceDocument(invoice: invoice, footer: .fixed))
    }

    /// Invoice 1042, sent and part paid by a payment that leaves money held, and
    /// invoice 1043 for the same client, sent and unpaid.
    private static func store() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("office@cedarhillyo.example")
        context.insert(client)
        let day = try #require(BusinessCalendar.day(forKey: "2026-05-20"))
        var made: [Invoice] = []
        for number in [Int64(1_042), 1_043] {
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            invoice.dueDate = BusinessCalendar.day(forKey: "2026-06-03")
            let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(day), venue: "Cedar Hill Arts Center")
            shoot.shotFrom = ClockTime(hour: 19, minute: 0)
            shoot.shotUntil = ClockTime(hour: 21, minute: 0)
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                        describedAs: "Concert photography", for: shoot))
            invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
            invoice.recordSendState(.sent(route: .ovationSentIt, at: now.addingTimeInterval(-10 * 86_400)))
            made.append(invoice)
        }
        let payment = Payment(client: client, amount: Money(dollars: 400), method: .check,
                              receivedOn: .stamping(now.addingTimeInterval(-86_400)))
        context.insert(payment)
        let allocation = PaymentAllocation(payment: payment, invoice: made[0], amount: Money(dollars: 300),
                                           allocatedOn: .stamping(now.addingTimeInterval(-86_400)),
                                           source: .recordedWithThePayment)
        context.insert(allocation)
        payment.allocations.append(allocation)
        made[0].allocations.append(allocation)
        try context.save()
        return (container, made[0].persistentModelID)
    }

    @Test("no figure that counts moves when a correction is opened, changed or discarded")
    func nothingCountsAWaitingCorrection() async throws {
        let (container, id) = try Self.store()
        let before = try Self.figures(in: container)
        // The fixture is one the figures can tell apart: part paid, money held.
        #expect(before.paymentState == .partlyPaid)
        #expect(before.heldForTheClient == Money(dollars: 100))
        #expect(before.export.rows.count == 2)
        let corrector = InvoiceCorrector(modelContainer: container)

        try await corrector.open(id, on: Self.today)
        #expect(try Self.figures(in: container) == before, "opening a correction moved a figure")

        // Everything a correction can change: a line's amount, a line taken off, the
        // rate, a discount, the shoot's day with the invoice date and the due date.
        try await corrector.change(id) { charges in
            let shoot = try #require(charges.shoots.first)
            let flat = try #require(charges.lines.first { $0.shootID == nil })
            var changed = try charges.removingLine(flat.id)
            changed.lines[0].unitAmount = Money(dollars: 400)
            changed.hourlyRate = Money(dollars: 400)
            changed.discount = Discount(percentBasisPoints: 1_000)
            changed.shoots[0].shotUntil = ClockTime(hour: 23, minute: 0)
            return try changed.movingShoot(shoot.id, to: try #require(BusinessCalendar.day(forKey: "2026-06-01")))
        }
        let waiting = try #require(try ModelContext(container).fetch(FetchDescriptor<InvoiceCorrection>()).first)
        // THE CONTROL: the correction really would charge something else, on another
        // day, so figures that had read it could not have stayed equal.
        #expect(waiting.charges.pricing.total != before.total)
        #expect(try #require(waiting.charges.pricing.total.price) > before.paid, "the correction would not change what is owed")
        #expect(waiting.charges.invoiceDate?.dayKey == "2026-06-01")
        #expect(try Self.figures(in: container) == before, "a waiting correction moved a figure")
        // The row's word is the one thing on the list a waiting correction changes.
        #expect(try Self.action(on: "1042", in: container) == InvoiceListPresenter.Action.review)

        try await corrector.discard(id)
        #expect(try Self.figures(in: container) == before, "discarding a correction moved a figure")
    }

    @Test("a correction that would be paid in full leaves the invoice owed, in the list and on the Clients screen")
    func anoverpayingCorrectionLeavesItOwed() async throws {
        let (container, id) = try Self.store()
        let before = try Self.figures(in: container)
        let corrector = InvoiceCorrector(modelContainer: container)
        try await corrector.open(id, on: Self.today)

        // Corrected down to less than was paid, which once sent leaves money held.
        try await corrector.change(id) { charges in
            var changed = charges
            changed.lines = changed.lines.filter { $0.shootID == nil }
            changed.shoots = []
            return changed
        }

        let waiting = try #require(try ModelContext(container).fetch(FetchDescriptor<InvoiceCorrection>()).first)
        #expect(try #require(waiting.charges.pricing.total.price) < before.paid)
        let after = try Self.figures(in: container)
        #expect(after == before)
        #expect(after.heldForTheClient == Money(dollars: 100), "money was held for a correction nobody has sent")
        #expect(after.paymentState == .partlyPaid)
    }
}
