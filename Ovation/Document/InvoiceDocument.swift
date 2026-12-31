// ovation#167, PRD 50 to 50f. WHAT THE INVOICE PDF SAYS, as text, before anything is drawn.
//
// THE PAGE'S WORDS ARE DECIDED HERE AND NOWHERE ELSE. The renderer lays these
// strings out and the review sheet shows that rendering, so a label or a figure
// is chosen once and the preview cannot say something the attachment does not.
//
// THE SHAPE IS THE DESIGN RECORD'S. docs/design/invoice-pdf.html builds its page
// from the same sections in the same order, and OvationTests/InvoiceDocumentTests
// holds this to what that page draws for its seven fixtures, read from
// docs/design/invoice-pdf.expected.json rather than restated (L638).
import Foundation

/// The text in the page's footer.
///
/// PRD 9: these come from settings, and ovation#319 gave them a place there. The
/// values live in `InvoiceFooterSetting`; `fixed` below is only what a field Dan
/// has never written falls back to.
///
/// THE PAYMENT TERMS ARE NOT HERE. They count the invoice's own days (Dan,
/// 2026-09-14), so they belong to the invoice rather than to a sentence fixed in
/// advance; `PDFText.terms(days:)` writes them.
struct InvoiceFooter: Equatable, Sendable {
    // VAR, BECAUSE THIS IS ALSO WHAT SETTINGS EDITS (ovation#319). The type the
    // page is built from and the type Dan types into are ONE type: a second
    // struct beside it would be two vocabularies for one fact, and the copy
    // between them is where a field added to one stops reaching the other (L317).
    var payment: String
    var note: String
    var contact: String

    /// What a field Dan has never written falls back to, and nothing else. It is
    /// no longer what any page is built from: `scripts/check-invoice-footer-source.sh`
    /// refuses a reference to it from anything that draws or sends (ovation#319).
    static let fixed = InvoiceFooter(
        payment: "Payment instructions available upon request.",
        note: "Thank you for having me at your performance. Galleries are delivered within two weeks after the shoot.",
        contact: "dan@danwrightphotography.com")

    /// Why this footer stops an invoice going out, each as its own reason.
    ///
    /// THE PAYMENT LINE AND THE CONTACT ARE REQUIRED, THE NOTE IS NOT (Dan,
    /// 2026-09-17). A page asking somebody for money that does not say how to pay
    /// it, or how to reach the person asking, is not worth sending. A note is a
    /// pleasantry, and its absence is simply a shorter page.
    ///
    /// THESE ARE NOT PROPERTIES OF AN INVOICE, which is why they are computed here
    /// and not in `Invoice.refusals`: they are identical for every invoice in the
    /// app, and an invoice cannot see a setting. `ReviewGate` puts the two
    /// together and is the only thing that should be asked whether an invoice may
    /// go out.
    var refusals: Set<InvoiceRefusal> {
        var found: Set<InvoiceRefusal> = []
        if payment.isBlankOnThePage { found.insert(.paymentInstructionsNotSet) }
        if contact.isBlankOnThePage { found.insert(.contactDetailsNotSet) }
        return found
    }
}

extension String {
    /// Whether this would print as nothing.
    ///
    /// ONE PREDICATE, because the page and the refusal have to agree about what
    /// empty means (L70, L16): a footer that refuses the send and a page that
    /// draws the block anyway would be two answers to one question. A line of
    /// spaces is empty, because it draws a blank gap under a heading, which is the
    /// fault rather than the remedy.
    var isBlankOnThePage: Bool {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct InvoiceDocument: Equatable, Sendable {

    /// Why an invoice cannot be written as a page. Each is its own case, so what
    /// Dan is told names the one thing that is missing (L11).
    ///
    /// AN UNRECORDED TAX STATUS IS NOT ONE OF THESE. PRD 5b charges the tax and
    /// shows it like any other invoice; the refusal to SEND belongs to
    /// `Invoice.refusals`, and the page Dan reviews before that refusal is the same
    /// page as always.
    enum Refusal: Error, Equatable, Sendable, CaseIterable {
        case noNumber
        case noInvoiceDate
        case noDueDate
        case noClient
        case discountExceedsSubtotal
        /// A stored day key that is not a calendar day. Refused rather than printed
        /// as something plausible (L50).
        case unreadableDate
        /// The terms would be a negative number of days, which is a mistake in the
        /// dates rather than a term to print.
        case dueBeforeInvoiceDate
        /// A shoot on it waits on its times, so it has no total to print
        /// (ovation#924).
        case notPricedYet
    }

    struct FootBlock: Equatable, Sendable {
        let label: String
        let lines: [String]
    }

    enum Standing: Equatable, Sendable {
        case paidInFull(on: String)
        case nothingDue
        case owed(by: DueDay)
    }

    struct DueDay: Equatable, Sendable {
        let day: BusinessDate
        let written: String

        func hasPassed(by now: Date) -> Bool { day.dayKey < BusinessCalendar.dayKey(for: now) }
    }

    let amountDueLabel: String
    let amountDue: String
    let standing: Standing
    /// "by June 3, 2026", "paid May 25, 2026", or empty where nothing is owed and
    /// nothing was paid, and the page draws no line.
    let dueLine: String
    /// Label and value pairs: Bill to, Invoice, Issued.
    let strip: [[String]]
    let title: String
    /// "Corrected October 6, 2026", the quiet line under the title on a page that
    /// replaces one the client already had, or nil on a page that replaces none
    /// (ovation#952).
    let correctedLine: String?
    let columns: [String]
    /// One row per line item, in the invoice's order: description, the line
    /// beneath it, hours, rate, amount. An empty string is an empty cell.
    let items: [[String]]
    /// Label and figure pairs, top to bottom.
    let money: [[String]]
    let foot: [FootBlock]
    /// The sales tax status this page is charged under, so the send can refuse a
    /// render taken under a status that has since moved (review of ovation#600).
    let chargedUnder: TaxStatus?
    /// The figures this page says, taken from the invoice at the moment the page is
    /// built, so the send records what the client was shown rather than what the
    /// invoice says by the time Gmail answers (ovation#949).
    let figures: SentFigures

    /// Why this invoice could never be drawn as a page, or nil where it can.
    ///
    /// ASKED BY `ReviewGate` (ovation#446), and this file's own reasoning further
    /// down is why it has to be: the page is deliberately still BUILT when an
    /// optional line is missing, so Dan can see what is wrong with it, and "the
    /// refusal belongs to `ReviewGate`, which stops the send". Until ovation#446
    /// the gate knew about none of these, so Review would open over an invoice no
    /// page could be made from at all, offering an approval that could not be given
    /// (L109). The missing due date ovation#446 was filed about was one of five of
    /// exactly that shape.
    ///
    /// IT BUILDS THE DOCUMENT AND REPORTS WHAT THAT SAID, rather than carrying a
    /// second copy of the preconditions. A copy would be one list the page is drawn
    /// from and another the gate judges by, and two same named rules either side of
    /// a boundary implement different things for ever (L370, L263). Building is
    /// string assembly and no rendering, so asking costs a page of strings.
    ///
    /// THE NUMBER IS NOT ASKED, and it is excluded structurally rather than
    /// filtered out afterwards (L362). Review is what ISSUES the number
    /// (ovation#327), so an invoice about to be correctly reviewed has none, and a
    /// gate that refused for that would refuse every invoice it exists to let
    /// through. The stand in below is what carries the question past the number,
    /// and it never leaves this function.
    static func refusalToRender(
        _ invoice: Invoice, footer: InvoiceFooter = .fixed
    ) -> Refusal? {
        do {
            _ = try InvoiceDocument(invoice: invoice, footer: footer,
                                    numberIfUnissued: numberStandingInForOneNotYetIssued)
            return nil
        } catch let refusal as Refusal {
            return refusal
        } catch {
            // UNREACHABLE, and refused rather than waved through if it ever is.
            // The initialiser throws `Refusal` and nothing else; a gate that read
            // an unknown error as "nothing wrong" would open the sheet on the one
            // case nobody anticipated (L42).
            return .unreadableDate
        }
    }

    /// Never printed, never stored, and never seen: it exists only so
    /// `refusalToRender` can ask about everything BELOW the number.
    private static let numberStandingInForOneNotYetIssued: Int64 = 1

    /// Everything a page is drawn from, whichever record holds it: an invoice's own
    /// rows, or a correction's charges with the money on the invoice it corrects.
    /// One list, so the two pages cannot come to differ in what they read.
    private struct Source {
        let number: Int64
        let clientName: String
        let charges: InvoiceCharges
        let lines: [PageLine]
        let figures: SentFigures
        let prices: InvoicePrices
        let isPaidInFull: Bool
        let settledOn: BusinessDate?
        /// The day the correction this page carries went out, or goes out.
        let correctedOn: BusinessDate?
    }

    /// One line of the page with the shoot printed beneath it, where it has one.
    private struct PageLine {
        let charge: InvoiceCharges.Line
        let shootName: String?
        let venue: String?
        let day: BusinessDate?
    }

    /// - Parameter numberIfUnissued: used in place of the invoice's own number, and
    ///   supplied only by `refusalToRender`. Nil everywhere else, so a real render
    ///   of an unnumbered invoice is still refused by name.
    init(invoice: Invoice, footer: InvoiceFooter, numberIfUnissued: Int64? = nil) throws {
        guard let number = invoice.number ?? numberIfUnissued else { throw Refusal.noNumber }
        guard invoice.invoiceDate != nil else { throw Refusal.noInvoiceDate }
        // THE CLIENT IS ASKED FOR BEFORE THE DUE DATE, because the due date is
        // counted from the client's standing terms, on a booked draft as on one
        // made from scratch (`Invoice.standingDueDate`). An invoice with neither is
        // missing the client first: naming the due date would send Dan to set a
        // date that the client's terms set, on an invoice that still has nobody to
        // go to (ovation#914). One with a client and no due date is still told so.
        // Bound first and then unwrapped, never unwrapped straight off the invoice,
        // for the compiler fault that depends on how files are batched (ovation#497).
        let billed = invoice.client
        guard let client = billed else { throw Refusal.noClient }
        guard invoice.dueDate != nil else { throw Refusal.noDueDate }
        guard let figures = SentFigures(of: invoice), let prices = invoice.pricing.prices else {
            throw Refusal.notPricedYet
        }
        let lines = invoice.orderedLineItems.map { item -> PageLine in
            let shoot = item.shoot
            return PageLine(charge: InvoiceCharges.Line.reading(item), shootName: shoot?.name,
                            venue: shoot?.venue, day: shoot?.day)
        }
        try self.init(Source(number: number, clientName: client.name, charges: invoice.charges,
                             lines: lines, figures: figures, prices: prices,
                             isPaidInFull: invoice.isPaidInFull, settledOn: invoice.settledOn,
                             correctedOn: invoice.correctedOn),
                      footer: footer)
    }

    /// The page of the correction waiting on `invoice`: what the correction charges,
    /// with the invoice's number, client and money as they stand once it is applied.
    ///
    /// DRAWN FROM THE SETTLEMENT THE APPLY WRITES, so once the correction is applied
    /// a page drawn from the invoice says the same figures (ovation#952).
    ///
    /// - Parameter correctedOn: the day the correction goes out, printed under the
    ///   title.
    init(correcting invoice: Invoice, settlement: CorrectionSettlement, correctedOn: BusinessDate,
         footer: InvoiceFooter) throws {
        guard let number = invoice.number else { throw Refusal.noNumber }
        let billed = invoice.client
        guard let client = billed else { throw Refusal.noClient }
        let charges = settlement.charges
        guard charges.invoiceDate != nil else { throw Refusal.noInvoiceDate }
        guard charges.dueDate != nil else { throw Refusal.noDueDate }
        let lines = charges.lines.map { line -> PageLine in
            let shoot = charges.shoot(of: line)
            return PageLine(charge: line, shootName: shoot?.name, venue: shoot?.venue, day: shoot?.when?.day)
        }
        try self.init(Source(number: number, clientName: client.name, charges: charges, lines: lines,
                             figures: settlement.figures, prices: settlement.prices,
                             isPaidInFull: settlement.isPaidInFull, settledOn: settlement.settledOn,
                             correctedOn: correctedOn),
                      footer: footer)
    }

    private init(_ source: Source, footer: InvoiceFooter) throws {
        let charges = source.charges
        guard let invoiceDate = charges.invoiceDate else { throw Refusal.noInvoiceDate }
        guard let dueDate = charges.dueDate else { throw Refusal.noDueDate }
        chargedUnder = charges.taxStatus
        let figures = source.figures
        self.figures = figures
        // The charges' own predicate, so the page and the send cannot disagree
        // about what an oversized discount is (L16).
        if charges.refusals.contains(.discountExceedsSubtotal) { throw Refusal.discountExceedsSubtotal }
        // The terms are the signed day count, so a due date before the invoice date
        // is refused below rather than read as due on receipt.
        guard let issued = PDFText.date(invoiceDate), let due = PDFText.date(dueDate),
              let days = InvoiceCharges.termDays(from: invoiceDate, to: dueDate)
        else { throw Refusal.unreadableDate }
        guard let terms = PDFText.terms(days: days) else { throw Refusal.dueBeforeInvoiceDate }

        // PAID IN FULL IS A RECEIPT, NOT A BILL (Dan, 2026-09-20, ovation#326).
        // PRD 14h applies held money by itself when a client has exactly one open
        // invoice, so a deposit covering the whole amount leaves nothing owed
        // BEFORE the invoice has ever been sent. Such an invoice is not sent
        // asking for money; Dan keeps it and sends it when a client asks what
        // their deposit bought, so it is still outbound copy and owes the cold
        // read (PRD 41a, ovation#50).
        //
        // CHOSEN FROM RENDERINGS, against leading with `Amount due $0.00` beside
        // a date the money is wanted by, which is what falls out unchanged: a
        // date is a demand, and nothing is being demanded.
        //
        // THE FIGURE IS WHAT THIS INVOICE CAME TO, never what was handed over.
        // The two are equal only when the deposit matches the bill exactly, and
        // a larger one would otherwise state this invoice is for an amount it is
        // not.
        if source.isPaidInFull {
            // A RECEIPT WITHOUT THE DAY THE MONEY ARRIVED IS NOT DRAWN. The
            // placeholder for a missing required value is a detection, so it
            // refuses rather than printing a blank where a date belongs (L67).
            guard let settledOn = source.settledOn,
                  let paidWritten = PDFText.date(settledOn)
            else { throw Refusal.unreadableDate }
            amountDueLabel = "Paid in full"
            amountDue = PDFText.money(figures.total)
            dueLine = "paid " + paidWritten
            standing = .paidInFull(on: paidWritten)
        } else {
            amountDueLabel = "Amount due"
            // What is still owed, which is the total unless money is already
            // applied (Dan, 2026-09-14, ovation#167).
            amountDue = PDFText.money(figures.owed)
            // NOTHING OWED AND NOTHING PAID IS NOT A DEMAND (Dan, 2026-12-18, PRD
            // 11t): the head stops at $0.00, as the message says nothing is due.
            dueLine = figures.owed == .zero && figures.paid == .zero ? "" : "by " + due
            standing = figures.owed == .zero ? .nothingDue : .owed(by: DueDay(day: dueDate, written: due))
        }
        strip = [["Bill to", source.clientName], ["Invoice", String(source.number)], ["Issued", issued]]
        title = "Invoice"
        // THE STRIP KEEPS ITS THREE PAIRS on a corrected page (Dan, 2026-12-14): the
        // correction is said once, in a line read with the title.
        if let correctedOn = source.correctedOn {
            guard let written = PDFText.date(correctedOn) else { throw Refusal.unreadableDate }
            correctedLine = "Corrected " + written
        } else {
            correctedLine = nil
        }
        columns = ["Description", "Hours", "Rate", "Amount"]
        items = try source.lines.map { try Self.row($0, pricedBy: charges) }
        money = Self.moneyRows(charges, prices: source.prices, figures: figures,
                               taxed: charges.taxStatus?.isTaxed ?? true)
        // A BLOCK WITH NOTHING TO SAY IS LEFT OFF, rather than drawn as a heading
        // over a gap (ovation#319). The page is still BUILT when a required line is
        // missing, and that is deliberate: Dan reviews this page before sending,
        // and a page that refused to draw would leave him unable to see what is
        // wrong with it. The refusal belongs to `ReviewGate`, which stops the send.
        //
        // THE TERMS KEEP THE PAYMENT BLOCK ALIVE. They are the invoice's own, never
        // blank, so an unwritten payment line shortens that block rather than
        // removing it, and "Payment due within 14 days" still reaches the client.
        foot = [
            FootBlock(label: "Payment", lines: [footer.payment, terms]),
            FootBlock(label: "Note", lines: [footer.note]),
            FootBlock(label: "Contact", lines: [footer.contact]),
        ]
        .map { FootBlock(label: $0.label, lines: $0.lines.filter { !$0.isBlankOnThePage }) }
        .filter { !$0.lines.isEmpty }
    }

    /// A shoot's line is named for the shoot, with its venue and day beneath. An
    /// extra is a type and an amount (PRD 51f), and the app holds no field for a
    /// line of detail beneath it, so none is written.
    ///
    /// PRICED BY THE INVOICE'S CHARGES, the value its total is summed from, so a row
    /// and the total it adds into find the line's shoot the same way.
    private static func row(_ line: PageLine, pricedBy charges: InvoiceCharges) throws -> [String] {
        let charge = line.charge
        let billedHours = charges.billedHours(of: charge)
        var beneath: [String] = []
        if let venue = line.venue, !venue.isEmpty { beneath.append(venue) }
        if let day = line.day {
            guard let written = PDFText.date(day) else { throw Refusal.unreadableDate }
            beneath.append(written)
        }
        return [
            line.shootName ?? charge.summary,
            beneath.joined(separator: ", "),
            // THE HOURS THE LINE ACTUALLY CHARGES (ovation#43). A shoot that has
            // been timed decides them, so the figure the client reads and the times
            // Dan typed are one fact rather than two that can be made to disagree.
            billedHours.map(PDFText.hours) ?? "",
            billedHours == nil ? "" : PDFText.money(charge.unitAmount),
            PDFText.money(charges.amount(of: charge)),
        ]
    }

    /// PRD 8 and 5.4a. The referral credit is its own block above the subtotal, the
    /// lines totalled as Services above it (Dan, 2026-09-14, ovation#131 and
    /// ovation#167); with no credit the two are one number and it is written once.
    /// A discount sits below the subtotal and the tax is charged on what is left.
    private static func moneyRows(_ charges: InvoiceCharges, prices: InvoicePrices, figures: SentFigures,
                                  taxed: Bool) -> [[String]] {
        var rows: [[String]] = []
        let credit = charges.referralCredit?.amount ?? .zero
        if credit > .zero {
            rows.append(["Services", PDFText.money(prices.subtotal + credit)])
            rows.append(["Referral credit", PDFText.money(-credit)])
        }
        rows.append(["Subtotal", PDFText.money(prices.subtotal)])
        if let discount = charges.discount {
            let share = discount.percentBasisPoints.map { " (\(percent($0)))" } ?? ""
            rows.append(["Discount" + share, PDFText.money(-prices.discount)])
            rows.append(["Taxable", PDFText.money(prices.taxable)])
        }
        let rate = taxed ? charges.taxRate.description : "exempt"
        rows.append(["Sales tax (\(rate))", PDFText.money(prices.tax)])
        // Money already applied sits BELOW the total (PRD 14k), and the page then
        // ends on what is still owed: Total, Payments received, Balance due (Dan,
        // 2026-09-14, ovation#167, chosen by looking at four wordings).
        //
        // A TOTAL BELOW ZERO ENDS THE SAME WAY with nothing applied (Dan,
        // 2026-12-16, ovation#983): the total is printed as it is, as the list and
        // the invoice screen show it, and what is owed beneath it reads $0.00
        // (ovation#959). One `Total due` row cannot carry both figures.
        if figures.paid > .zero || figures.total < .zero {
            rows.append(["Total", PDFText.money(figures.total)])
            if figures.paid > .zero {
                rows.append(["Payments received", PDFText.money(-figures.paid)])
            }
            // STILL `Balance due` when nothing is left owed (Dan, 2026-09-20,
            // ovation#326), chosen against repeating `Paid in full` from the
            // head, against `Nothing outstanding`, and against ending on
            // `Payments received` with no closing row. One vocabulary for this
            // block whatever state it is in, and the head already carries the
            // state, so a foot repeating it would say one fact twice on one page.
            //
            // NOTHING IS SAID ABOUT MONEY LEFT HELD, which is Dan's decision
            // rather than an omission: PRD 14k states that on the invoice SCREEN,
            // which is his surface, and the client's copy is not also a statement
            // of their account.
            rows.append(["Balance due", PDFText.money(figures.owed)])
        } else {
            // Nothing applied and a total at or above zero: all of it is owed, so
            // the total and what is owed are one figure.
            rows.append(["Total due", PDFText.money(figures.owed)])
        }
        return rows
    }

    /// 1,000 basis points is "10%", 1,250 is "12.5%", 3,333 is "33.33%": to the
    /// precision it was given, and no further.
    private static func percent(_ basisPoints: Int64) -> String {
        let whole = basisPoints / 100
        let part = basisPoints % 100
        guard part != 0 else { return "\(whole)%" }
        return part % 10 == 0 ? "\(whole).\(part / 10)%" : "\(whole).\(part < 10 ? "0" : "")\(part)%"
    }
}
