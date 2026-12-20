import Foundation
import SwiftData
import Testing

/// ovation#950. What an invoice charges, as one value, and the one arithmetic that
/// prices it.
///
/// THE FIGURES ARE JUDGED AGAINST SOMETHING THE CODE DID NOT WRITE. The design
/// fixtures carry the money rows the design draws for each invoice, so the value's
/// pricing is held to those. The edge cases the design never drew are held to the
/// figures `Invoice` computed for them before it priced through the value, measured
/// by running both paths side by side and pinned here, so the switch cannot have
/// moved a total.
@MainActor
struct InvoiceChargesTests {

    /// The day a write that returns referral credit records it on.
    private static let today = BusinessDate.stamping(Date(timeIntervalSince1970: 1_794_531_600))

    private static func cents(_ written: String) throws -> Int64 {
        let digits = written.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        let negative = digits.hasPrefix("-")
        let number = try #require(Double(negative ? String(digits.dropFirst()) : digits), "\(written) is not money")
        let value = Int64((number * 100).rounded())
        return negative ? -value : value
    }

    @Test("every design fixture prices through the value to the money rows the design draws",
          arguments: try InvoiceFixtures.labels)
    func designFixturesPriceAsDrawn(label: String) throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let fixture = try #require(try InvoiceFixtures.expected().first { $0.label == label })
        let invoice = try InvoiceFixtures.invoice(from: fixture.input, in: context)
        let rows = Dictionary(fixture.money.map { ($0[0], $0[1]) }, uniquingKeysWith: { first, _ in first })

        let pricing = invoice.charges.pricing

        #expect(pricing.subtotal.price?.cents == (try Self.cents(try #require(rows["Subtotal"]))))
        let taxRow = try #require(rows.first { $0.key.hasPrefix("Sales tax") }?.value)
        #expect(pricing.tax.price?.cents == (try Self.cents(taxRow)))
        let totalRow = try #require(rows["Total due"] ?? rows["Total"])
        #expect(try #require(pricing.total.price).cents == (try Self.cents(totalRow)))
        if let discount = rows.first(where: { $0.key.hasPrefix("Discount") })?.value {
            #expect(pricing.discount.price.map { -$0.cents } == (try Self.cents(discount)))
        } else {
            #expect(pricing.discount.price == .zero)
        }
        if let credit = rows["Referral credit"] {
            #expect(-pricing.referralCredit.cents == (try Self.cents(credit)))
        }
        if let services = rows["Services"] {
            #expect(pricing.charged.cents == (try Self.cents(services)))
        }
        if let taxable = rows["Taxable"] {
            #expect(pricing.taxable.price?.cents == (try Self.cents(taxable)))
        }
        // And the invoice's own figures, held to the design's rows: the invoice reads
        // them from this same pricing, so comparing the two could never fail.
        #expect(invoice.subtotal.price?.cents == (try Self.cents(try #require(rows["Subtotal"]))))
        #expect(try #require(invoice.total.price).cents == (try Self.cents(totalRow)))
    }

    @Test("an edge case the design never drew prices as the invoice priced it before the value", arguments: InvoiceChargesEdge.allCases)
    func edgeCasesPriceAsBefore(edge: InvoiceChargesEdge) throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = try edge.build(in: context)

        let pricing = invoice.charges.pricing

        let prices = try #require(pricing.prices)
        #expect([prices.subtotal.cents, prices.discount.cents, prices.tax.cents, prices.total.cents]
                == edge.figures)
        #expect([invoice.subtotal, invoice.discountAmount, invoice.tax, invoice.total]
                == [prices.subtotal, prices.discount, prices.tax, prices.total].map(InvoiceAmount.priced))
    }

    @Test("a line's amount on the invoice is the value's amount for that line")
    func aLineAmountIsTheValuesAmount() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = try InvoiceChargesEdge.timedShoot.build(in: context)
        let charges = invoice.charges

        for line in invoice.orderedLineItems {
            let charged = try #require(charges.lines.first { $0.id == line.id })
            #expect(line.amount == charges.amount(of: charged))
        }
        #expect(charges.lines.map { $0.summary } == ["Photography", "Rush turnaround"])
        #expect(charges.lines.first?.shootID == charges.shoots.first?.id)
    }

    // MARK: putting charges back

    @Test("a value written back lands on the same rows, and an unchanged value changes nothing")
    func aValueWrittenBackLandsInPlace() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceChargesEdge.timedShoot.build(in: context)
        let before = invoice.charges

        try invoice.write(before, in: context, on: Self.today)
        #expect(invoice.charges == before)

        var changed = before
        changed.lines[1].summary = "Rush turnaround, 24 hours"
        changed.shoots[0].venue = "Fictive Annex"
        try invoice.write(changed, in: context, on: Self.today)
        #expect(invoice.charges == changed)
    }

    @Test("a change writing back cannot carry is refused, and the invoice is left as it was", arguments: [
        "a referral credit", "a tax status", "a new line", "a shoot taken away from under its line", "a line relinked",
    ])
    func aChangeItCannotCarryIsRefused(change: String) throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceChargesEdge.timedShoot.build(in: context)
        let before = invoice.charges
        var changed = before
        changed.lines[1].summary = "This must not be written"
        switch change {
        case "a referral credit":
            changed.referralCredit = ReferralCredit(hours: Hours(whole: 1), at: Money(dollars: 250), earnedFrom: nil)
        case "a tax status": changed.taxStatus = .exempt
        case "a new line":
            changed.lines.append(InvoiceCharges.Line(id: UUID(), summary: "Preview images", hours: nil,
                                                     unitAmount: .zero, serviceTypeID: nil, shootID: nil))
        case "a shoot taken away from under its line": changed.shoots.removeAll()
        default: changed.lines[0].shootID = nil
        }

        #expect(throws: InvoiceChargesRefusal.notWrittenHere) { try invoice.write(changed, in: context, on: Self.today) }
        #expect(invoice.charges == before)
    }

    /// WRITE REFUSES ON ITS OWN, whoever calls it, so a caller that forgets to ask
    /// cannot overwrite a document a client holds.
    @Test("writing back refuses a sent or unsettled invoice with the line writer's own refusals", arguments: [
        SentStatus.sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_531_600)),
        SentStatus.couldNotDetermine(checkedAt: Date(timeIntervalSince1970: 1_794_531_600)),
    ])
    func writingRefusesASentInvoice(status: SentStatus) throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceChargesEdge.timedShoot.build(in: context)
        invoice.number = 1_123
        invoice.recordSendState(status)
        let before = invoice.charges
        var changed = before
        changed.taxRate = TaxRate(thousandthsOfAPercent: 4_000)

        let expected: InvoiceLineRefusal
        if case .sent = status { expected = .invoiceWasSent } else { expected = .sendIsUnsettled }
        #expect(throws: expected) { try invoice.write(changed, in: context, on: Self.today) }
        #expect(invoice.charges == before)
    }

    @Test("writing back refuses a due date before the invoice date, by the due date writer's refusal")
    func writingRefusesADueDateBeforeTheInvoiceDate() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceChargesEdge.timedShoot.build(in: context)
        let before = invoice.charges
        var changed = before
        changed.dueDate = BusinessCalendar.day(forKey: "2026-11-11")

        #expect(throws: InvoiceDueDateRefusal.beforeTheInvoiceDate) { try invoice.write(changed, in: context, on: Self.today) }
        #expect(invoice.charges == before)
    }

    @Test("writing back refuses a value naming one line or one shoot twice", arguments: ["line", "shoot"])
    func writingRefusesARowNamedTwice(row: String) throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceChargesEdge.timedShoot.build(in: context)
        let before = invoice.charges
        var changed = before
        if row == "line" {
            changed.lines.append(changed.lines[0])
        } else {
            changed.shoots.append(changed.shoots[0])
        }

        #expect(throws: InvoiceChargesRefusal.namesARowTwice) { try invoice.write(changed, in: context, on: Self.today) }
        #expect(invoice.charges == before)
    }

    // MARK: one pricing path for a row and the total

    /// A LINE'S SHOOT IS FOUND AMONG ITS OWN INVOICE'S SHOOTS, the way the total
    /// finds it, so a line left pointing at another invoice's shoot prices the same
    /// on its row as in the total, and the rows on the page add up to it.
    @Test("a line pointing at another invoice's shoot prices the same on its row as in the total")
    func aRowAndTheTotalPriceALineOneWay() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceChargesEdge.importedHours.build(in: context)
        let elsewhere = try InvoiceChargesEdge.timedShoot.build(in: context)
        let strayShoot = try #require(elsewhere.orderedShoots.first)
        let stray = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 100), describedAs: "Second shooter",
                                    for: strayShoot)
        invoice.add(stray)
        if invoice.dueDate == nil { invoice.dueDate = invoice.invoiceDate }
        let charges = invoice.charges
        let expected = charges.lines.map { PDFText.amount(charges.amount(of: $0)) }
        #expect(Money.sum(of: charges.lines.map(charges.amount(of:))) == invoice.pricing.charged)

        let page = try InvoiceDocument(invoice: invoice, footer: .fixed, numberIfUnissued: 1)
        #expect(page.items.map { $0.last ?? "" } == charges.lines.map { PDFText.money(charges.amount(of: $0)) },
                "the page prints a line at another figure than the total counts it at")

        let today = try #require(BusinessCalendar.day(forKey: "2026-11-12"))
        let screen = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
        #expect(screen.lines.map(\.amount).sorted() == expected.sorted(),
                "the screen draws a line at another figure than the total counts it at, or leaves it out")
    }
}

/// One invoice the design never drew, with the figures `Invoice` gave it before it
/// priced through the value.
enum InvoiceChargesEdge: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case timedShoot = "a timed shoot prices its line from the times, not the line's hours"
    case creditAtAnotherRate = "a credit at another rate than the invoice's keeps the amount it was applied at"
    case discountOverSubtotal = "a dollar discount larger than the subtotal is taken in full"
    case creditOverLines = "a credit larger than the lines leaves a negative subtotal and a percent off it"
    case noClient = "no client charges tax, because nothing says it is exempt"
    case sentUnderAnotherStatus = "a sent invoice charges the status it went out under, not its client's now"
    case importedHours = "an imported line with hours and no shoot prices from its own hours"

    var testDescription: String { rawValue }

    /// subtotal, discount, tax, total, in cents.
    var figures: [Int64] {
        switch self {
        case .timedShoot: return [83_750, 0, 7_433, 91_183]
        case .creditAtAnotherRate: return [63_750, 7_969, 4_951, 60_732]
        case .discountOverSubtotal: return [10_000, 14_000, -355, -4_355]
        case .creditOverLines: return [-15_000, -1_500, -1_198, -14_698]
        case .noClient: return [33_333, 0, 2_958, 36_291]
        case .sentUnderAnotherStatus: return [40_000, 0, 0, 40_000]
        case .importedHours: return [73_125, 0, 6_490, 79_615]
        }
    }

    @MainActor
    func build(in context: ModelContext) throws -> Invoice {
        func invoice(client: Client?) -> Invoice {
            if let client { context.insert(client) }
            let invoice = Invoice(client: client, kind: .fromABooking,
                                  invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            return invoice
        }
        switch self {
        case .timedShoot:
            let invoice = invoice(client: Client(name: "Fictive Quartet", taxStatus: .notExempt))
            let shoot = Shoot(name: "Imaginary gala", when: nil, venue: "Fictive Hall")
            shoot.shotFrom = ClockTime(hour: 19, minute: 0)
            shoot.shotUntil = ClockTime(hour: 21, minute: 40)
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                        describedAs: "Photography", for: shoot))
            invoice.add(LineItem.flat(Money(dollars: 150), describedAs: "Rush turnaround"))
            return invoice
        case .creditAtAnotherRate:
            let invoice = invoice(client: Client(name: "Fictive Quartet", taxStatus: .notExempt))
            invoice.add(LineItem.flat(Money(dollars: 900), describedAs: "Photography"))
            invoice.referralCredit = ReferralCredit(hours: Hours(tenths: 15), at: Money(dollars: 175),
                                                    earnedFrom: nil)
            invoice.discount = Discount(percentBasisPoints: 1_250)
            return invoice
        case .discountOverSubtotal:
            let invoice = invoice(client: Client(name: "Fictive Quartet", taxStatus: .notExempt))
            invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Preview images"))
            invoice.discount = Discount(dollars: Money(dollars: 140))
            return invoice
        case .creditOverLines:
            let invoice = invoice(client: Client(name: "Fictive Quartet", taxStatus: .notExempt))
            invoice.add(LineItem.flat(Money(dollars: 100), describedAs: "Preview images"))
            invoice.referralCredit = ReferralCredit(hours: Hours(whole: 1), at: Money(dollars: 250),
                                                    earnedFrom: nil)
            invoice.discount = Discount(percentBasisPoints: 1_000)
            return invoice
        case .noClient:
            let invoice = invoice(client: nil)
            invoice.add(LineItem.flat(Money(cents: 33_333), describedAs: "Photography"))
            return invoice
        case .sentUnderAnotherStatus:
            let client = Client(name: "Fictive Quartet", taxStatus: .exempt)
            let invoice = invoice(client: client)
            invoice.add(LineItem.flat(Money(dollars: 400), describedAs: "Photography"))
            invoice.number = 1_123
            invoice.recordSendState(.sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_531_600)))
            client.taxStatus = .notExempt
            return invoice
        case .importedHours:
            let invoice = invoice(client: Client(name: "Fictive Quartet", taxStatus: .neverRecorded))
            invoice.add(LineItem.hourly(hours: Hours(hundredths: 325), at: Money(dollars: 225),
                                        describedAs: "Photography"))
            return invoice
        }
    }
}
