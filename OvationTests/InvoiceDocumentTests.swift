import Foundation
import SwiftData
import Testing

/// ovation#167, PRD 50 to 50f. WHAT THE INVOICE PDF SAYS, before anything is drawn.
///
/// THE EXPECTATION IS THE DESIGN'S OWN TEXT. `docs/design/invoice-pdf.expected.json`
/// is what the settled page draws for its seven fixture invoices, written by
/// `scripts/build-invoice-pdf-text.sh` from a rendering of `invoice-pdf.html`, and a
/// test asserting agreement with a design has to read the design (L638).
///
/// THE INVOICES ARE BUILT FROM THE SAME FILE. Each fixture carries the input the
/// design builds it from, and InvoiceFixtures builds it, the one builder this suite and
/// InvoicePDFRendererTests share, so no second copy of the fixtures can drift (L26).
/// What it asserts is that the app, given what the design was given, writes what the
/// design wrote.
struct InvoiceDocumentTests {

    // MARK: the design's invoices, from the one shared builder

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    // MARK: agreement with the design

    @Test("all eight design fixtures are read, so no comparison below runs over nothing")
    func theFixturesAreThere() throws {
        // EIGHT SINCE ovation#326, which added the settled receipt. It did NOT add
        // a second one for a deposit LARGER than the invoice: Dan settled that the
        // page says nothing about money left held, and `PaymentAllocator` refuses
        // to allocate past what is owed, so that invoice is paid EXACTLY and its
        // page is this page. A fixture for it would assert the same rows twice.
        #expect(try InvoiceFixtures.expected().count == 8)
    }

    @Test("each fixture's page says what the settled design draws, section by section")
    func eachFixtureSaysWhatTheDesignDraws() throws {
        for fixture in try InvoiceFixtures.expected() {
            let context = try Self.store()
            let document = try InvoiceDocument(invoice: try InvoiceFixtures.invoice(from: fixture.input, in: context),
                                               footer: .fixed)
            let name = fixture.label
            #expect(document.amountDueLabel == fixture.head.label, "\(name): the amount due label")
            #expect(document.amountDue == fixture.head.amount, "\(name): the amount due")
            #expect(document.dueLine == fixture.head.due, "\(name): the due line")
            #expect(document.strip == fixture.strip, "\(name): the strip")
            #expect(document.title == fixture.title, "\(name): the title")
            #expect(document.columns == fixture.columns, "\(name): the columns")
            #expect(document.items == fixture.items, "\(name): the lines, cell by cell and in order")
            #expect(document.money == fixture.money, "\(name): the money rows, in order")
            #expect(document.foot.map(\.label) == fixture.foot.map(\.label), "\(name): the footer blocks")
            #expect(document.foot.map(\.lines) == fixture.foot.map(\.lines), "\(name): the footer text")
        }
    }

    // MARK: the page prints the hours the times produced (ovation#43)

    /// PRD 50c and 51a. The client reconstructs every figure from the page, so the
    /// hours printed on a line have to be the ones the invoice actually charged.
    ///
    /// THE DESIGN'S FIXTURES CANNOT SEE THIS. They are generated from a page that
    /// draws the finished document, so their shoots carry no typed times and their
    /// lines carry stored hours; a renderer reading either would draw them
    /// identically (L101, L472). This is the case where the two disagree, which is
    /// the only place the change is visible at all.
    @Test("the page prints the hours the shoot's typed times produced, not the line's stored ones")
    func thepagePrintsTheDerivedHours() throws {
        let context = try Self.store()
        let invoice = try Self.ordinary(context)
        let shoot = try #require(invoice.orderedShoots.first)
        let line = try #require(invoice.orderedLineItems.first)
        #expect(line.hours == Hours(whole: 1), "the fixture's line carries one hour")

        // 19:32 to 21:10 is 1h38m, which rounds up to 1.75 hours.
        shoot.shotFrom = ClockTime("19:32")
        shoot.shotUntil = ClockTime("21:10")

        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
        let row = try #require(document.items.first)

        #expect(row[2] == "1.75 hrs", "the hours cell")
        #expect(row[3] == "$250.00", "the rate cell is untouched")
        #expect(row[4] == "$437.50", "and the amount is the derived hours at that rate")
        #expect(document.amountDue == "$476.33", "which carries through to what is owed")
    }

    /// The positive control: with no typed times the page draws exactly what it
    /// drew before, so the case above cannot be satisfied by a renderer that has
    /// simply stopped reading the line (L159).
    @Test("and with no typed times it still prints the line's own hours")
    func thepageStillPrintsStoredHoursWithoutTimes() throws {
        let context = try Self.store()
        let document = try InvoiceDocument(invoice: try Self.ordinary(context), footer: .fixed)
        let row = try #require(document.items.first)

        #expect(row[2] == "1.0 hr")
        #expect(row[4] == "$250.00")
    }

    // MARK: the figures a send records are the ones the page prints (ovation#949)

    /// READ FROM THE PAGE'S OWN ROWS, never from the invoice beside it, so a figure
    /// recorded in the wrong field, or computed differently from the page, fails here.
    /// Every design fixture is checked, because between them they carry a discount,
    /// a referral credit, a payment, a receipt paid in full, an exempt client and a
    /// zero total.
    @Test("each figure a send records is the one its page prints, row by row, on every design fixture")
    func thefiguresAreThePagesOwn() throws {
        for fixture in try InvoiceFixtures.expected() {
            let context = try Self.store()
            let document = try InvoiceDocument(invoice: try InvoiceFixtures.invoice(from: fixture.input, in: context),
                                               footer: .fixed)
            let figures = document.figures
            let name = fixture.label
            func row(_ label: String) -> String? {
                document.money.first { $0.first.map { $0 == label || $0.hasPrefix(label + " (") } ?? false }?.last
            }

            let taxLabel = try #require(document.money.first { $0.first?.hasPrefix("Sales tax (") ?? false }?.first)
            #expect(row("Sales tax") == PDFText.money(figures.tax), "\(name): the tax")
            let taxed = figures.chargedUnder?.isTaxed ?? true
            #expect(taxLabel == "Sales tax (\(taxed ? figures.taxRate.description : "exempt"))",
                    "\(name): the status and rate the tax was charged under")
            #expect(row("Discount") == (figures.discount == .zero ? nil : PDFText.money(-figures.discount)),
                    "\(name): the discount")
            #expect(row("Payments received") == (figures.paid == .zero ? nil : PDFText.money(-figures.paid)),
                    "\(name): what was paid")
            if figures.paid == .zero && figures.total >= .zero {
                #expect(row("Total due") == PDFText.money(figures.total), "\(name): the total")
                #expect(figures.owed == figures.total, "\(name): with nothing paid, all of it is owed")
            } else {
                #expect(row("Total") == PDFText.money(figures.total), "\(name): the total")
                #expect(row("Balance due") == PDFText.money(figures.owed), "\(name): what is owed")
            }
            if document.amountDueLabel == "Amount due" {
                #expect(document.amountDue == PDFText.money(figures.owed), "\(name): the head's amount due")
            }
        }
    }

    /// AN EXEMPT CLIENT AND A ZERO TAXABLE AMOUNT BOTH CHARGE NO TAX, and the page
    /// tells them apart by the word beside it, so the record has to as well: the
    /// correction this version prepares for is mostly a tax status correction.
    @Test("an exempt page and a zero tax page both record no tax, and are told apart by the status they were charged under")
    func exemptAndZeroTaxAreToldApart() throws {
        let context = try Self.store()
        let exempt = try InvoiceDocument(invoice: try InvoiceFixtures.invoice("Tax exempt", in: context), footer: .fixed)
        let comped = try InvoiceDocument(invoice: try InvoiceFixtures.invoice("Comped, zero", in: context), footer: .fixed)

        #expect(exempt.figures.tax == .zero)
        #expect(comped.figures.tax == .zero)
        #expect(exempt.figures.chargedUnder == .exempt)
        #expect(comped.figures.chargedUnder?.isTaxed == true)
        #expect(comped.figures.taxRate == .newYorkCity)
    }

    /// The page clamps what is owed at nothing, so the record does too: a page
    /// saying $0.00 must never be recorded as owing a negative amount.
    @Test("what is owed is recorded as the page prints it, never below nothing")
    func owedIsClampedLikeThePage() throws {
        let context = try Self.store()
        let invoice = try InvoiceFixtures.invoice("Deposit applied", in: context)
        // A discount just short of the subtotal leaves less owed than was applied.
        invoice.discount = Discount(dollars: (try #require(invoice.subtotal.price)) - Money(dollars: 1))
        try #require(invoice.amountOutstanding.price.map { $0 < .zero } == true, "the fixture no longer owes less than nothing")

        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)

        #expect(document.money.last == ["Balance due", "$0.00"])
        #expect(document.figures.owed == .zero)
    }

    /// A deposit larger than what is priced so far, on a draft with a shoot still
    /// waiting on its times. The draft has no total, so no page states an amount
    /// due for it.
    @Test("an invoice holding more money than is priced so far, with a shoot waiting on its times, is not drawn")
    func overpaidUnpricedDraftIsNotDrawn() throws {
        let context = try Self.store()
        let invoice = try InvoiceFixtures.invoice("Deposit applied", in: context)
        invoice.discount = Discount(dollars: (try #require(invoice.subtotal.price)) - Money(dollars: 1))
        invoice.add(Shoot(name: "Second set", when: nil, venue: nil))
        try #require(invoice.isUnpriced, "the fixture no longer waits on a shoot's times")

        #expect(invoice.amountDue == .notPricedYet)
        #expect(throws: InvoiceDocument.Refusal.notPricedYet) {
            try InvoiceDocument(invoice: invoice, footer: .fixed)
        }
    }

    /// A referral credit larger than the charges takes the total below nothing.
    /// That invoice may not be sent, but its page is still drawn for review, and
    /// it must not ask for a negative amount at either end. Its total is still
    /// printed as it is (ovation#983), so the foot ends on what is owed beneath it.
    @Test("an invoice whose total is below nothing says $0.00 due at the head and the foot alike")
    func belowNothingHeadAndFootAgree() throws {
        let context = try Self.store()
        let invoice = try Self.ordinary(context)
        invoice.referralCredit = ReferralCredit(hours: Hours(hundredths: 200), at: Money(dollars: 250),
                                                earnedFrom: nil)
        try #require(invoice.total.price.map { $0 < .zero } == true, "the fixture no longer totals below nothing")

        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)

        #expect(document.amountDueLabel == "Amount due")
        #expect(document.amountDue == "$0.00")
        #expect(document.money.last == ["Balance due", "$0.00"])
    }

    /// ovation#983, Dan 2026-12-16: a total below zero shows its true negative, the
    /// same on the list, the invoice screen and the page. The ordinary $250.00 shoot
    /// with a correction of minus $500.00: a subtotal of -$250.00, -$22.19 of tax,
    /// and -$272.19. What is owed still reads $0.00 (ovation#959, ovation#971), so
    /// the foot prints the total and then what is owed, as it does once money is
    /// applied, rather than one row standing for both.
    @Test("a draft below zero prints its true negative total, its lines add up to it, and it owes $0.00")
    func belowZeroLinesAddUpToTheTotal() throws {
        let context = try Self.store()
        let invoice = try Self.ordinary(context)
        invoice.add(LineItem.flat(Money(dollars: -500), describedAs: "Correction"))
        try #require(invoice.total.price.map { $0 < .zero } == true, "the fixture no longer totals below zero")

        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
        func row(_ label: String) throws -> Int64 {
            let printed = try #require(document.money.first { $0.first == label }?.last, "no \(label) row")
            return try InvoiceFixtures.cents(printed: printed)
        }
        let taxRow = try #require(document.money.first { $0.first?.hasPrefix("Sales tax") ?? false }?.last)

        #expect(document.money.first { $0.first == "Total" } == ["Total", "-$272.19"])
        let lines = try document.items.map { try InvoiceFixtures.cents(printed: try #require($0.last)) }
            .reduce(0, +)
        #expect(try row("Subtotal") == lines)
        #expect(try row("Total") == lines + (try InvoiceFixtures.cents(printed: taxRow)))
        #expect(document.amountDue == "$0.00")
        #expect(document.money.last == ["Balance due", "$0.00"])
    }

    @Test("an invoice below zero with a deposit on it is never headed Paid in full, and says $0.00 due")
    func belowZeroWithADepositIsNotPaidInFull() throws {
        let context = try Self.store()
        let invoice = try InvoiceFixtures.invoice("Deposit applied", in: context)
        invoice.referralCredit = ReferralCredit(hours: Hours(hundredths: 200), at: Money(dollars: 250),
                                                earnedFrom: nil)
        try #require(invoice.total.price.map { $0 < .zero } == true, "the fixture no longer totals below zero")
        try #require(invoice.amountPaid > .zero, "the fixture no longer has money applied")

        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)

        #expect(document.amountDueLabel == "Amount due")
        #expect(document.amountDue == "$0.00")
        #expect(document.money.last == ["Balance due", "$0.00"])
    }

    /// PRD 11t (ovation#1059). A date is a demand, and nothing is being demanded, so
    /// the head says Amount due $0.00 and stops, as the message says nothing is due.
    @Test("an invoice that comes to $0.00 with nothing paid reads Amount due $0.00 with no date under it")
    func nothingDueHasNoDate() throws {
        let context = try Self.store()
        let comped = try InvoiceFixtures.invoice("Comped, zero", in: context)
        // ovation#1019's case: a referral credit covering every charge, nothing paid.
        let covered = try InvoiceFixtures.invoice("Tax exempt", in: context)
        covered.referralCredit = ReferralCredit(hours: Hours(hundredths: 100), at: Money(dollars: 250),
                                                earnedFrom: nil)
        try #require(covered.total.price == Money.zero, "the fixture no longer comes to exactly nothing")

        for invoice in [comped, covered] {
            try #require(invoice.amountPaid == .zero, "the fixture has money on it")
            let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
            #expect(document.amountDueLabel == "Amount due")
            #expect(document.amountDue == "$0.00")
            #expect(document.dueLine == "")
        }
    }

    @Test("an invoice with money owed keeps its due date, and one paid in full keeps the day it was paid")
    func owedAndPaidKeepTheirLine() throws {
        let context = try Self.store()
        let owed = try InvoiceDocument(invoice: try Self.ordinary(context), footer: .fixed)
        let paid = try InvoiceDocument(invoice: try InvoiceFixtures.invoice("Paid in full", in: context),
                                       footer: .fixed)

        #expect(owed.dueLine == "by November 8, 2026")
        #expect(paid.amountDueLabel == "Paid in full")
        #expect(paid.dueLine == "paid February 12, 2027")
    }

    @Test("an invoice with money still owed states what is owed as its amount due at the head and the foot")
    func stillOwedReadsTheSame() throws {
        let context = try Self.store()
        let partly = try InvoiceDocument(invoice: try InvoiceFixtures.invoice("Deposit applied", in: context),
                                         footer: .fixed)
        let unpaid = try InvoiceDocument(invoice: try Self.ordinary(context), footer: .fixed)

        #expect(partly.amountDue == "$172.19")
        #expect(partly.money.last == ["Balance due", "$172.19"])
        #expect(unpaid.amountDue == "$272.19")
        #expect(unpaid.money.last == ["Total due", "$272.19"])
    }

    // MARK: refusals, each by name (L11, L100)

    private static func ordinary(_ context: ModelContext) throws -> Invoice {
        try InvoiceFixtures.invoice("Ordinary", in: context)
    }

    private static func refusal(_ invoice: Invoice) -> InvoiceDocument.Refusal? {
        do {
            _ = try InvoiceDocument(invoice: invoice, footer: .fixed)
            return nil
        } catch let refusal as InvoiceDocument.Refusal {
            return refusal
        } catch {
            return nil
        }
    }

    @Test("an invoice with no number is refused, because the number is printed on what ships")
    func noNumberIsRefused() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.number = nil
        #expect(Self.refusal(invoice) == .noNumber)
    }

    @Test("an invoice with no date is refused rather than printed undated")
    func noInvoiceDateIsRefused() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.invoiceDate = nil
        #expect(Self.refusal(invoice) == .noInvoiceDate)
    }

    @Test("an invoice with no due date is refused, because the page leads with it")
    func noDueDateIsRefused() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.dueDate = nil
        #expect(Self.refusal(invoice) == .noDueDate)
    }

    @Test("an invoice with no client is refused, because Bill to would be empty")
    func noClientIsRefused() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.client = nil
        #expect(Self.refusal(invoice) == .noClient)
    }

    @Test("an invoice with neither a client nor a due date is refused for the client, because the due date is counted from the client's terms")
    func noClientIsSaidBeforeNoDueDate() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.client = nil
        invoice.dueDate = nil
        #expect(Self.refusal(invoice) == .noClient)
        #expect(ReviewGate.refusal(for: invoice, footer: .fixed, launch: .beforeAnyFixture)
                == "This invoice has no client, so there is nobody to send it to.")
    }

    @Test("a discount larger than the subtotal is refused rather than printing a negative amount due")
    func anOversizedDiscountIsRefused() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.discount = Discount(dollars: Money(dollars: 400))
        #expect(Self.refusal(invoice) == .discountExceedsSubtotal)
    }

    /// Dan, 2026-09-14: the footer's terms count the days between THIS invoice's date
    /// and its due date, because PRD 7 lets a due date move per client or per invoice
    /// and a fixed "14 days" would then contradict the date at the top of the page.
    /// Every design fixture is due in 14, so the moved date is asserted here (L101).
    @Test("a due date moved to 30 days is what the terms say, beside the due date at the top")
    func movedTermsFollowTheDueDate() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.dueDate = try InvoiceFixtures.businessDate("November 24, 2026")
        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
        #expect(document.dueLine == "by November 24, 2026")
        let payment = try #require(document.foot.first { $0.label == "Payment" })
        #expect(payment.lines.contains("Payment due within 30 days of the invoice date."))
        #expect(!payment.lines.contains { $0.contains("14") }, "no line may still state the old term")
    }

    // MARK: what an unwritten footer line does to the page (ovation#319)

    /// THE PAGE IS STILL BUILT WHEN SOMETHING REQUIRED IS MISSING, and that is a
    /// decision rather than an oversight. Dan reviews this page immediately before
    /// sending, so a page that refused to draw would leave him unable to SEE what is
    /// wrong with it; `ReviewGate` is what stops the send. These cases hold the page
    /// to leaving a block off rather than drawing a heading over a gap.

    @Test("an unwritten note leaves its block off the page rather than drawing an empty heading")
    func anEmptyNoteLeavesItsBlockOff() throws {
        let invoice = try Self.ordinary(try Self.store())
        var footer = InvoiceFooter.fixed
        footer.note = ""
        let document = try InvoiceDocument(invoice: invoice, footer: footer)

        // The others are untouched, so this is one block being left off rather than
        // the foot collapsing (L104).
        #expect(document.foot.map(\.label) == ["Payment", "Contact"])
    }

    @Test("unwritten contact details leave their block off the page")
    func anEmptyContactLeavesItsBlockOff() throws {
        let invoice = try Self.ordinary(try Self.store())
        var footer = InvoiceFooter.fixed
        footer.contact = ""
        let document = try InvoiceDocument(invoice: invoice, footer: footer)

        #expect(document.foot.map(\.label) == ["Payment", "Note"])
    }

    /// THE TERMS KEEP THE PAYMENT BLOCK ALIVE. They belong to the invoice and are
    /// never blank, so an unwritten payment line shortens that block rather than
    /// removing it, and the client is still told when the money is due.
    @Test("an unwritten payment line shortens its block but leaves the terms saying when it is due")
    func anEmptyPaymentKeepsTheTerms() throws {
        let invoice = try Self.ordinary(try Self.store())
        var footer = InvoiceFooter.fixed
        footer.payment = ""
        let document = try InvoiceDocument(invoice: invoice, footer: footer)

        let payment = try #require(document.foot.first { $0.label == "Payment" })
        #expect(payment.lines == ["Payment due within 14 days of the invoice date."])
    }

    /// SPACE IS NOT TEXT, and the page and the refusal read it the same way through
    /// one predicate (L70). A line of spaces would otherwise draw a blank gap under
    /// a heading while the send was allowed.
    @Test("a footer line holding only spaces is left off, exactly as an empty one is")
    func whitespaceIsLeftOffToo() throws {
        let invoice = try Self.ordinary(try Self.store())
        var footer = InvoiceFooter.fixed
        footer.note = "   \n  "
        let document = try InvoiceDocument(invoice: invoice, footer: footer)

        #expect(document.foot.map(\.label) == ["Payment", "Contact"])
    }

    /// AND A WRITTEN FOOTER STILL DRAWS ALL THREE, so none of the cases above can be
    /// satisfied by the foot simply having gone missing (L159).
    @Test("a footer with all three written still draws all three blocks")
    func acompleteFooterDrawsEverything() throws {
        let invoice = try Self.ordinary(try Self.store())
        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)

        #expect(document.foot.map(\.label) == ["Payment", "Note", "Contact"])
    }

    @Test("a due date before the invoice date is refused rather than printed as a negative term")
    func aDueDateBeforeTheInvoiceIsRefused() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.dueDate = try InvoiceFixtures.businessDate("October 24, 2026")
        #expect(Self.refusal(invoice) == .dueBeforeInvoiceDate)
    }

    /// A day key is stored beside its instant, and a store can hold one that is not a
    /// calendar day. Both places a date is written are asserted, because each reaches
    /// the refusal by its own route (L173).
    @Test("a stored date that is not a calendar day is refused, on the invoice or on a shoot")
    func anUnreadableDateIsRefused() throws {
        let nonsense = BusinessDate(storedInstant: Date(timeIntervalSince1970: 1_798_000_000),
                                    storedDayKey: "2026-13-40")

        let undated = try Self.ordinary(try Self.store())
        #expect(Self.refusal(undated) == nil, "the ordinary fixture is a page, so the refusal below is the date's")
        undated.invoiceDate = nonsense
        #expect(Self.refusal(undated) == .unreadableDate)

        let badShoot = try Self.ordinary(try Self.store())
        let shoot = try #require(badShoot.orderedShoots.first)
        shoot.when = .dayOnly(nonsense)
        #expect(Self.refusal(badShoot) == .unreadableDate)
    }

    // MARK: the discount's label

    /// PRD 5.4a: a discount is given as a percentage or an amount, and the page says
    /// which. The seven fixtures only reach a whole ten percent, so a share with a
    /// fraction, and an amount, are asserted here where nothing else would (L101).
    /// Labels only, so no rounding of the figures can move what is judged.
    @Test("a percentage discount names its share to the precision given, and an amount names none")
    func theDiscountLabelSaysWhatWasGiven() throws {
        for (discount, label) in [
            (Discount(percentBasisPoints: 1_000), "Discount (10%)"),
            (Discount(percentBasisPoints: 1_250), "Discount (12.5%)"),
            (Discount(percentBasisPoints: 3_333), "Discount (33.33%)"),
            (Discount(dollars: Money(dollars: 50)), "Discount"),
        ] {
            let invoice = try Self.ordinary(try Self.store())
            invoice.discount = try #require(discount)
            let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
            #expect(document.money.contains { $0.first == label }, "expected a row labelled \(label)")
        }
    }

    // MARK: PRD 5b

    /// The warning about an unrecorded status is Dan's and never the client's: the
    /// PDF charges the tax and shows it like any other invoice, and says nothing
    /// about the status.
    @Test("a client whose tax status was never recorded is charged and shown the tax, and told nothing")
    func anUnrecordedStatusChargesTaxSilently() throws {
        let invoice = try Self.ordinary(try Self.store())
        invoice.client?.taxStatus = .neverRecorded
        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
        #expect(document.money.contains(["Sales tax (8.875%)", "$22.19"]))
        let everything = ([document.amountDueLabel, document.amountDue, document.dueLine, document.title]
            + document.strip.flatMap { $0 } + document.items.flatMap { $0 }
            + document.money.flatMap { $0 } + document.foot.flatMap { [$0.label] + $0.lines })
            .joined(separator: " ").lowercased()
        #expect(!everything.contains("status"))
        #expect(!everything.contains("recorded"))
        #expect(!everything.contains("exempt"))
    }
}
