import Foundation
import SwiftData
import Testing

/// ovation#117, PRD 3c and 51b. A drafted invoice carries NO duration and cannot
/// be sent until Dan supplies one, so an unpriced draft is a state of its own.
///
/// WHY IT IS NOT A ZERO INVOICE, which is the whole reason this is an issue. PRD
/// 1b makes a zero total ordinary, occasionally wanted for a comped shoot, and
/// says no guard may refuse one. An unpriced draft rendered as an amount would be
/// indistinguishable from that on every screen while needing the opposite action
/// (L11). The list draws `no price` for one and `comped` for the other, settled
/// with Dan on 2026-09-09, and both say what they are rather than either being
/// inferred from a figure.
///
/// THE VOCABULARY IS THE DESIGN'S, `docs/design/rules/waiting.js`, which names the
/// thing that is missing rather than its class: a draft carrying a start time and
/// no end time is the ORDINARY state of every draft and asks for the END, by name.
@MainActor
struct UnpricedDraftTests {

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    private static func invoice(_ context: ModelContext,
                                taxStatus: TaxStatus = .notExempt) -> Invoice {
        let client = Client(name: "A company", taxStatus: taxStatus)
        client.email = "booker@example.com"
        context.insert(client)
        let invoice = Invoice(client: client, kind: .fromABooking,
                              invoiceDate: .stamping(Date(timeIntervalSince1970: 1_794_531_600)),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        // DUE 14 DAYS LATER, which PRD 7 says every invoice is. It was missing
        // until ovation#446, and two cases here passed BECAUSE of that: they assert
        // `ReviewGate` refuses nothing, and the gate could not see a missing due
        // date at all, so an invoice no page could be drawn from was being used to
        // prove that a comped one is allowed through. A fixture has to be what real
        // data is, not whatever makes the rule under test fire (L48).
        invoice.dueDate = .stamping(Date(timeIntervalSince1970: 1_794_531_600 + 14 * 86_400))
        context.insert(invoice)
        return invoice
    }

    @discardableResult
    private static func shoot(on invoice: Invoice, from: String?, until: String?) throws -> Shoot {
        let shoot = Shoot(name: "Autumn Evensong", when: nil, venue: "St Anne's")
        if let from { shoot.shotFrom = try #require(ClockTime(from)) }
        if let until { shoot.shotUntil = try #require(ClockTime(until)) }
        invoice.add(shoot)
        return shoot
    }

    // MARK: what the shoot says it is waiting on

    @Test("a shoot with neither time asks for both, and it is the only state that may")
    func neitherTimeAsksForBoth() throws {
        let context = try Self.store()
        let shoot = try Self.shoot(on: Self.invoice(context), from: nil, until: nil)

        #expect(shoot.timesMissing == .both)
    }

    /// The everyday draft, and the case the design's rule was written for.
    @Test("a start time and no end time asks for the END, by name")
    func astartWithNoEndAsksForTheEnd() throws {
        let context = try Self.store()
        let shoot = try Self.shoot(on: Self.invoice(context), from: "19:30", until: nil)

        #expect(shoot.timesMissing == .end)
    }

    @Test("and the other way round, which a booking with only a finish would give")
    func anendWithNoStartAsksForTheStart() throws {
        let context = try Self.store()
        let shoot = try Self.shoot(on: Self.invoice(context), from: nil, until: "21:00")

        #expect(shoot.timesMissing == .start)
    }

    @Test("a shoot with both times is waiting on nothing")
    func bothtimesWaitOnNothing() throws {
        let context = try Self.store()
        let shoot = try Self.shoot(on: Self.invoice(context), from: "19:30", until: "21:00")

        #expect(shoot.timesMissing == nil)
    }

    // MARK: the refusal, and the sentence it carries

    @Test("an unpriced draft refuses the send and names the time that is missing")
    func anunpricedDraftRefusesByName() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: "19:30", until: nil)

        #expect(invoice.refusals.contains(.shootEndTimeNotGiven))
        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) ==
                "Waiting on the time the shoot ended.")
    }

    @Test("a draft with neither time is asked for both rather than for one of them")
    func aneitherDraftIsAskedForBoth() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: nil, until: nil)

        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) ==
                "Waiting on the shoot's start and end times.")
    }

    @Test("a draft with only an end time is asked for the start")
    func anendOnlyDraftIsAskedForTheStart() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: nil, until: "21:00")

        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) ==
                "Waiting on the time the shoot started.")
    }

    /// PRD 51b's fixed order, which is the design's: the times, then the duration
    /// they produce, then the tax status. Dan's own argument for it: "what happens
    /// if I set the tax status before the hours? That line just disappears and
    /// nothing takes its place."
    @Test("the times are asked for before the tax status, which is the settled order")
    func thetimesComeBeforeTheTaxStatus() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context, taxStatus: .neverRecorded)
        try Self.shoot(on: invoice, from: "19:30", until: nil)

        #expect(invoice.refusals.contains(.shootEndTimeNotGiven))
        #expect(invoice.refusals.contains(.taxStatusNeverRecorded), "both are really present")
        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) ==
                "Waiting on the time the shoot ended.")
    }

    /// And Settings still comes before both, so the case above cannot be satisfied
    /// by a gate that simply always answers about the times (L159).
    @Test("but a Settings problem is still said before the times")
    func settingsStillComesFirst() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: nil, until: nil)
        var footer = InvoiceFooter.fixed
        footer.payment = ""

        #expect(ReviewGate.refusal(for: invoice, footer: footer, launch: .beforeAnyFixture) ==
                "Settings has no payment instructions, so no invoice can be sent.")
    }

    // MARK: the state has a name the surfaces ask for

    @Test("an invoice waiting on a time says it is unpriced")
    func thestateHasAName() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: "19:30", until: nil)

        #expect(invoice.isUnpriced)
    }

    /// THE CASE THE ISSUE EXISTS FOR. A comped invoice really does come to zero
    /// and is sendable; an unpriced one comes to zero because nothing has been
    /// priced yet and is not. The two must not answer the same question the same
    /// way (L11, PRD 1b).
    @Test("a comped invoice comes to nothing, is NOT unpriced, and is not refused")
    func acompedInvoiceIsNotAnUnpricedOne() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        let shoot = try Self.shoot(on: invoice, from: "19:00", until: "20:00")
        let line = LineItem.hourly(hours: Hours(whole: 1), at: .zero, describedAs: "Photography",
                                   for: shoot)
        invoice.add(line)

        #expect(invoice.total == .priced(.zero), "a comped shoot really does come to nothing")
        #expect(invoice.isUnpriced == false)
        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) == nil,
                "PRD 1b: no guard may refuse a zero invoice")
    }

    // MARK: an invoice with nothing on it at all (ovation#458)

    /// THE CASE ovation#458 WAS FILED FOR, and it is the comped invoice's twin.
    /// A shoot with both times and NO line item comes to zero, and until this
    /// refusal existed nothing anywhere caught it: `shootsWithNoHours` includes the
    /// shoot, `timesMissing` is nil because both times are present so no times
    /// refusal is inserted, the subtotal sums an empty list, and PRD 5.1b protects
    /// a zero total from every guard. It rendered cleanly and could be sent.
    @Test("an invoice with no line items at all is refused")
    func aninvoiceWithNoLinesIsRefused() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: "19:00", until: "20:00")

        #expect(invoice.total == .priced(.zero))
        #expect(invoice.refusals.contains(.nothingIsBeingCharged))
        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) ==
                "There is nothing on this invoice to charge for.")
    }

    /// THE POSITIVE CONTROL, AND IT IS THE WHOLE DIFFICULTY OF THIS REFUSAL. PRD
    /// 5.1b says a zero total is an ordinary comped invoice that no guard may
    /// refuse, so the refusal cannot be written as "the total is zero". What is
    /// wrong is having no LINES. A comped shoot has a line priced at zero, which is
    /// a different record saying a different thing (L11).
    @Test("and a comped invoice, which has a line priced at zero, is not")
    func acompedInvoiceIsStillAllowed() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        let shoot = try Self.shoot(on: invoice, from: "19:00", until: "20:00")
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: .zero,
                                    describedAs: "Photography", for: shoot))

        #expect(invoice.total == .priced(.zero), "both come to nothing, which is the point")
        #expect(!invoice.refusals.contains(.nothingIsBeingCharged))
        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture) == nil)
    }

    /// AND IT IS NOT FOLDED INTO `isUnpriced`, which is a different question. That
    /// one means the shoot has no duration yet, and its remedy on the list is
    /// `Add hours` (PRD 3c, 46f). Here the hours are in and the LINE was never
    /// made, so `Add hours` would send Dan to fill in something already filled in
    /// (L111). What the list should draw for this state is ovation#450's question,
    /// with the other seven action words.
    @Test("it is not the same state as an unpriced draft")
    func itisNotAnUnpricedDraft() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: "19:00", until: "20:00")

        #expect(invoice.isUnpriced == false)
    }

    @Test("an invoice whose shoots are all timed is not unpriced")
    func atimedInvoiceIsNotUnpriced() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        let shoot = try Self.shoot(on: invoice, from: "19:30", until: "21:00")
        // A LINE, because this case asserts the invoice carries NO refusals and an
        // invoice with no lines now carries one (ovation#458). It passed before
        // only because that refusal did not exist, which is the defect rather than
        // a property of a timed invoice: a fixture has to be what real data is
        // (L48).
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                    describedAs: "Photography", for: shoot))

        #expect(invoice.isUnpriced == false)
        #expect(invoice.refusals.isEmpty)
    }

    /// PRD 5.1a puts more than one shoot on an invoice, so one timed shoot must
    /// not answer for an untimed sibling.
    @Test("one timed shoot does not cover an untimed one beside it")
    func onetimedShootDoesNotCoverAnother() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: "19:30", until: "21:00")
        try Self.shoot(on: invoice, from: "14:00", until: nil)

        #expect(invoice.isUnpriced)
        #expect(invoice.refusals.contains(.shootEndTimeNotGiven))
    }

    /// A list drawing `no price` and a send control saying which time is missing
    /// are asked about one invoice, so neither may say it of an invoice the other
    /// does not.
    @Test("an invoice is unpriced exactly where its send is refused for a missing time", arguments: [
        ["", "", ""], ["19:30", "", ""], ["", "21:00", ""], ["19:30", "21:00", ""],
        ["", "", "hours"], ["19:30", "", "hours"], ["19:30", "21:00", "hours"],
    ])
    func unpricedAndTheRefusalsAgree(state: [String]) throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        let shoot = try Self.shoot(on: invoice, from: state[0].isEmpty ? nil : state[0],
                                   until: state[1].isEmpty ? nil : state[1])
        if !state[2].isEmpty {
            invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                        describedAs: "Autumn Evensong", for: shoot))
        }

        let refusedForATime = !invoice.refusals.isDisjoint(
            with: [.shootTimesNotGiven, .shootEndTimeNotGiven, .shootStartTimeNotGiven])
        #expect(invoice.isUnpriced == refusedForATime)
    }

    // MARK: what the year end export does with one

    /// PRD 24b and ovation#61. An unpriced draft must not silently reach a return
    /// as a zero. It cannot: it is never sent, so it is excluded and NAMED rather
    /// than counted, which is what `IncomeOmission` exists for (L540).
    @Test("an unpriced draft is excluded from income and named as never issued")
    func anunpricedDraftIsNamedInTheExport() throws {
        let context = try Self.store()
        let invoice = Self.invoice(context)
        try Self.shoot(on: invoice, from: "19:30", until: nil)
        let range = TaxExportRange.calendarYear(2026)

        let omissions = TaxExport.omissions(from: [invoice], in: range)

        #expect(omissions[.neverIssued] == 1)
        #expect(TaxExport.income(from: [invoice], in: range).rowsIncluded == 0,
                "and it is in no row, so no zero reaches the return")
    }

    // MARK: it has no total (ovation#924)

    /// The booking draft's shape: an untimed shoot whose line carries the rate and
    /// no hours. Arithmetic over that line comes to the rate plus tax.
    private static func bookingDraft(_ context: ModelContext) throws -> Invoice {
        let invoice = Self.invoice(context)
        let shoot = try Self.shoot(on: invoice, from: "19:30", until: nil)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Photography", for: shoot)
        line.hours = nil
        invoice.add(line)
        return invoice
    }

    @Test("an unpriced invoice and the charges it is read from have no total, and none is owed as a price")
    func anunpricedInvoiceHasNoTotal() throws {
        let context = try Self.store()
        let invoice = try Self.bookingDraft(context)

        #expect(invoice.isUnpriced)
        #expect(invoice.charges.pricing.total == .notPricedYet)
        #expect(invoice.total == .notPricedYet)
        #expect(invoice.amountDue == .notPricedYet)
        #expect(invoice.paymentState == .unpaid)
        #expect(!invoice.isPaidInFull)
        #expect(!invoice.refusals.contains(.totalBelowZero))
    }

    @Test("money on an unpriced invoice is never all of it, as before")
    func moneyOnAnUnpricedInvoiceIsPartOfIt() {
        #expect(InvoicePaymentState.standing(paid: Money(dollars: 10_000), total: .notPricedYet) == .partlyPaid)
        #expect(InvoicePaymentState.standing(paid: .zero, total: .notPricedYet) == .unpaid)
        #expect(InvoicePaymentState.standing(paid: .zero, total: .priced(.zero)) == .paid,
                "a priced comp owes nothing")
    }

    @Test("an income row for charges with no price leaves every figure of the price blank")
    func anincomeRowStatesNoPrice() throws {
        let context = try Self.store()
        let invoice = try Self.bookingDraft(context)

        let row = TaxExport.incomeRow(invoice, charging: invoice.charges)
        for column in ["Subtotal", "Discount", "Sales tax", "Total", "Amount outstanding"] {
            let index = try #require(TaxExport.incomeColumns.firstIndex(of: column))
            #expect(row[index] == .formatted(""), "\(column) said \(row[index])")
        }
    }

    @Test("an unpriced invoice has no subtotal, discount, taxable amount or tax")
    func anunpricedInvoiceHasNoFigures() throws {
        let context = try Self.store()
        let invoice = try Self.bookingDraft(context)
        invoice.discount = try #require(Discount(dollars: Money(dollars: 10)))

        #expect(invoice.subtotal == .notPricedYet)
        #expect(invoice.discountAmount == .notPricedYet)
        #expect(invoice.taxableAmount == .notPricedYet)
        #expect(invoice.tax == .notPricedYet)
        #expect(invoice.pricing.prices == nil)
    }

    /// Its subtotal is not known, so no discount can be said to exceed it; the
    /// refusals for its missing times say what it waits on.
    @Test("an unpriced invoice is not refused for a discount larger than a subtotal it does not have")
    func anunpricedInvoiceIsNotRefusedForItsDiscount() throws {
        let context = try Self.store()
        let invoice = try Self.bookingDraft(context)
        invoice.discount = try #require(Discount(dollars: Money(dollars: 10_000)))

        #expect(!invoice.refusals.contains(.discountExceedsSubtotal))
        #expect(invoice.refusals.contains(.shootEndTimeNotGiven))
    }

    /// No writer sends an invoice with no price: the send gate refuses it and a sent
    /// invoice's times and hours cannot be changed. Stored data is not proven, so the
    /// export does not sum around one: it has no total, and the check names it.
    @Test("a sent invoice with no price leaves the year with no total, and the check names it")
    func asentUnpricedInvoiceIsNamedByTheCheck() throws {
        let context = try Self.store()
        let invoice = try Self.bookingDraft(context)
        invoice.number = 1_123
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_531_600)))
        let range = TaxExportRange.calendarYear(2026)
        let income = TaxExport.income(from: [invoice], in: range)

        #expect(income.rowsIncluded == 1)
        #expect(income.total == nil)
        #expect(income.salesTax == nil)
        let check = TaxExportReconciliation.check(
            income: income, expenses: TaxExport.expenses(from: [], in: range),
            everyInvoice: [invoice], everyExpense: [], everyPayment: [], everyRefund: [])
        #expect(check.findings.contains(.issuedWithNoPrice(invoiceNumber: 1_123,
                                                           dayKey: invoice.invoiceDate?.dayKey ?? "")))
        #expect(!check.isComplete)
    }

    @Test("its page is not drawn, because it has no total to print")
    func itspageIsNotDrawn() throws {
        let context = try Self.store()
        let invoice = try Self.bookingDraft(context)
        invoice.number = 1_123

        #expect(InvoiceDocument.refusalToRender(invoice) == .notPricedYet)
        #expect(SentFigures(of: invoice) == nil)
    }
}
