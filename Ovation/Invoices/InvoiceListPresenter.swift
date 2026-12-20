// ovation#49, PRD section 6, 46, 46a, 46d, 46f, 46g. The invoice list, decided
// here rather than in a view.
//
// THE BANDS ARE NOT DRAWN (PRD 46). They decide the ORDER and nothing else: a
// heading reading "Send it today" over a row whose action word reads Send labels
// one fact three times, and with one to three invoices per band nearly every
// other line on screen would be a heading.
//
// THE CARD IS COUNTED FROM THE ROWS' OWN ACTIONS, which is the design record's
// derivation rather than a second one invented here (`docs/design/invoice-list.html`).
// Counting from the BANDS instead would be wrong twice over: a blocked draft sits
// in a band and must not be counted (PRD 46f), and a row the held money band moved
// must be counted where it is drawn rather than in the band it was taken out of
// (PRD 46d). Both fall out of reading the action, and neither falls out of reading
// the band. PRD 46a says in its own words that its mapping is unenforceable
// without this, and the fault it exists to prevent is one Dan found on 2026-09-10:
// a band saying 2 above a list that did not hold 2 (L107).
//
// IT READS NO STORE AND NO CLOCK. Everything arrives as an argument, which is what
// lets the whole surface be driven by a test without a window or a container, and
// what stops a row being right today and wrong tomorrow (L74, L130).
import Foundation
import SwiftData

@MainActor
@Observable
final class InvoiceListPresenter {

    /// One invoice, as one line (PRD 47).
    struct Row: Identifiable, Equatable {
        let invoiceID: PersistentIdentifier
        var id: PersistentIdentifier { invoiceID }

        /// The client, drawn lighter than the shoot beside it.
        let client: String
        /// THE SHOOT CARRIES THE WEIGHT, NOT THE CLIENT (Dan, 2026-09-09, settled
        /// against three alternatives and shown to him on a client holding three
        /// separate invoices for three shoots). Two invoices for one client in one
        /// week are told apart by what they were, not by the name repeated on both.
        /// On a combined invoice this is the LAST shoot, with `otherShoots` beside
        /// it, because the run reads forward to the one that closed it.
        let shoot: String
        /// How many shoots are on this invoice BESIDES the one named. Zero on an
        /// ordinary invoice, and PRD 5.1a's combined drafts are why it is not.
        let otherShoots: Int
        /// The shoot's date, a span across a combined invoice's shoots, or the
        /// words for having no date at all.
        let shootDate: String
        /// The number, or `draft`. PRD 46g: an invoice that took a number and was
        /// never sent says `draft` too, because this column means the client has
        /// this number, not that one was reserved.
        let number: String
        /// What it comes to, and on a part paid invoice what is left of it.
        let amount: String
        /// The exact thing to do, or nil where the band means there is nothing.
        let action: String?
        /// How long it has been overdue, and nil where it is not.
        let age: String?
        /// ovation#449. Every shoot on the invoice, the named one included, which a
        /// search matches against: a combined invoice names only its last shoot,
        /// and a search for its first must still find it.
        var shootNames: [String] = []
        /// ovation#914. Whether this is a draft made from scratch, whose date and
        /// client are set on the invoice screen, so `Add date` and `Choose` on it
        /// open that screen.
        var isADraftFromScratch = false

        /// Whether the card counts this row, which is decided by the ACTION and
        /// therefore cannot disagree with what the row offers.
        var isCountedOnCard: Bool { InvoiceListPresenter.cardLine(for: action) != nil }
    }

    /// One band and the rows in it. A band holding nothing is not here at all:
    /// PRD 46 draws no headings, so an empty band would be a gap in the list with
    /// nothing on screen saying what it is.
    struct BandRows: Equatable {
        let band: InvoiceBand
        let rows: [Row]
    }

    /// One line of the sidebar card (PRD 46a).
    struct CardLine: Equatable {
        let label: String
        let count: Int
    }

    private(set) var bands: [BandRows] = []
    private(set) var card: [CardLine] = []

    /// ovation#449. What Dan has typed into the list's search field, and empty
    /// where he is not searching.
    ///
    /// IT LIVES ON THE PRESENTER rather than on the view, because the view is
    /// taken down whenever an invoice is opened and built again when it closes.
    /// The presenter is not the longest lived holder either: a write builds a
    /// new one and a failed read leaves none, so every change is also reported
    /// through `queryChanged` to `InvoiceListSource`, which outlives both and
    /// hands the search to the next list it builds (L14).
    var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            shown = Self.narrow(bands, to: query)
            queryChanged?(query)
        }
    }

    /// Told of every change to `query`, by whatever keeps the search beyond this
    /// presenter's life.
    @ObservationIgnored var queryChanged: ((String) -> Void)?

    /// Whether a search is narrowing the list. Spaces alone are not a search.
    var isSearching: Bool { !Self.trimmed(query).isEmpty }

    /// Whether the store holds a canceled invoice, which is on no band (PRD 13b).
    private let holdsACancelledInvoice: Bool

    /// What the list says where it holds no invoice at all.
    ///
    /// A LIST EMPTIED BY CANCELED INVOICES IS NOT THE HEALTHY DAY'S. Those
    /// invoices were never paid, so it says where they are and makes no claim
    /// about payment.
    var emptySentence: String {
        holdsACancelledInvoice
            ? "No invoices are on this list, and the canceled ones are on each client's page."
            : "Nothing is waiting. Every invoice is sent, paid and cleared."
    }

    /// The bands as drawn: every band while nothing is being searched, and each
    /// narrowed to its matches while something is (ovation#449).
    ///
    /// A SEARCH NARROWS THE BANDS IN PLACE (Dan, 2026-09-29, from a rendered round
    /// of two, one variable). A band with matches stays, holding only them; a band
    /// with none is not drawn. EACH MATCH KEEPS THE BAND IT CAME FROM, because the
    /// narrowed list is `bands` with rows taken out rather than a second reading
    /// of where an invoice belongs: the partition `InvoiceBand.claims` proves is
    /// the one a search shows, so no separate state filter is needed to reach any
    /// state (L45). Rejected: replacing the bands with one flat list, which dropped
    /// the bands' own facts, the held money among them, while searching.
    ///
    /// THE CARD IS NOT NARROWED. It counts what needs Dan, and typing a client's
    /// name changes nothing about that; the round held it identical in both
    /// options.
    ///
    /// STORED, AND NARROWED ONCE PER CHANGE of the query or the list, never on
    /// read. The body reads it several times per pass and passes run on events
    /// that change no data, so a computed filter asked every row of every band
    /// again each time (L383, L471). `bands` is fixed for this presenter's life,
    /// so the query is the only input that moves.
    private(set) var shown: [BandRows] = []

    private nonisolated static func narrow(_ bands: [BandRows], to query: String) -> [BandRows] {
        let words = trimmed(query)
        guard !words.isEmpty else { return bands }
        return bands.compactMap { band in
            let matches = band.rows.filter { row($0, matches: words) }
            return matches.isEmpty ? nil : BandRows(band: band.band, rows: matches)
        }
    }

    /// Whether a row answers a search.
    ///
    /// EACH FIELD IS ASKED ON ITS OWN, never one string joined from them, so a
    /// search cannot match across the gap between a client and a shoot and find
    /// text that is in no record (L555). Case and accents are ignored, the way
    /// the Finder's own search ignores them.
    ///
    /// THE CLIENT, EVERY SHOOT AND THE NUMBER, and nothing else. `draft` in the
    /// number column says there is no number, and matching it would turn the
    /// search into the state filter the round decided it does not need; the
    /// dates and amounts are formatted words, whose spelling a search would have
    /// to guess.
    nonisolated static func row(_ row: Row, matches words: String) -> Bool {
        var fields = [row.client, row.shoot] + row.shootNames
        if row.number != "draft" { fields.append(row.number) }
        return fields.contains { $0.localizedStandardContains(words) }
    }

    private nonisolated static func trimmed(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Which reading of the store this list is: a new one every time the list is
    /// built, which is on every committed write, and never the same twice.
    ///
    /// STORED, NOT THE LIST'S ADDRESS (ovation#685, L1019). The invoice screen
    /// reads its invoice again when this changes. It used to key on the list's
    /// `ObjectIdentifier`, and an address names an object only while it lives:
    /// once the old list is freed the allocator hands its address to the next,
    /// so a list built after a write could compare equal to the one before it and
    /// the open invoice would go on showing what it said before the write. That
    /// held only because SwiftUI happened to keep the old list alive until the
    /// comparison, which nothing promised.
    let reading = UUID()

    /// - Parameters:
    ///   - invoices: every invoice in the store, in whatever order it came back.
    ///     The order is declared here and never inherited (L343).
    ///   - heldMoney: what Ovation is holding for each client, which PRD 46d needs
    ///     and no single invoice can answer about itself.
    ///   - today: the day the list is being read on, injected.
    init(invoices: [Invoice], heldMoney: [Client: Money], today: BusinessDate) {
        // TWO PASSES, AND THE FIRST ONE CANNOT BE SKIPPED. Whether an invoice
        // belongs in the held money band is a fact about its client's WHOLE set of
        // open invoices, so every invoice has to be read before any of them can be
        // banded (PRD 14j, 46d).
        let first = invoices.map {
            (invoice: $0, standing: InvoiceStanding(of: $0, today: today,
                                                    couldSettleMoreThanOne: false))
        }
        let waiting = Self.clientsWhoseMoneyCouldSettleMoreThanOne(first, heldMoney: heldMoney)
        holdsACancelledInvoice = first.contains { $0.standing.ending == .cancelled }

        var byBand: [InvoiceBand: [(Row, sortKey: Int)]] = [:]
        for (invoice, read) in first {
            // THE CLIENT QUALIFIES, THE INVOICE MOVES, and those are two different
            // questions. Held money waiting on a decision is a fact about a CLIENT,
            // so the set above is a set of clients; applying it to every invoice
            // that client has would sweep up their settled and cancelled
            // invoices too. Only the invoices the money could actually settle
            // move, drafts among them since ovation#453, which is the same
            // predicate the set was counted over (L16).
            //
            // A DRAFT WITH NO PRICE YET STAYS WHERE IT IS (Dan, 2026-09-27,
            // ovation#595: "Hide it entirely"). Its `Use it here` could only be
            // refused, because nothing can go on an amount nobody knows (L109). It
            // is still COUNTED above, so its client's other open invoice is still
            // asked about rather than having the money put on it by itself (14j).
            // The invoice screen draws no held money beneath a blank Total, for
            // the same reason.
            let moves = read.isOpenForHeldMoney && !invoice.isUnpriced
                && (invoice.client.map { waiting.contains($0) } ?? false)
            let standing = InvoiceStanding(of: invoice, today: today,
                                           couldSettleMoreThanOne: moves)
            // TOTAL BY CONSTRUCTION. `InvoiceBandTests` proves that exactly one
            // band claims every drawn state, so `first` here is the only one, and
            // a state claimed by nothing is an invoice that ended, deleted or
            // canceled, and nothing else (PRD 1b, 13b).
            guard let band = InvoiceBand.allCases.first(where: { $0.claims(standing) }) else {
                continue
            }
            let row = Self.row(for: invoice, standing: standing, band: band, today: today)
            // SORTED ON THE SAME NUMBER THE BAND WAS DECIDED FROM, so a row cannot
            // sit in a band on one reading of its date and be ordered by another
            // (L545). A dateless draft is banded as long ago and sorts that way.
            //
            // EXCEPT THE LATE CHECK, which is ordered by the day its check was
            // recorded (PRD 46h, ovation#546): the check waiting longest is what
            // makes an invoice late, so it leads, whatever its shoot date says.
            // An unreadable recorded day is already `Int.min` and leads too.
            let sortKey = band == .checkNotClearedAfterSevenDays
                ? (standing.checkRecordedDay ?? Int.min)
                : (standing.shootDay ?? Int.min)
            byBand[band, default: []].append((row, sortKey))
        }

        // OLDEST FIRST WITHIN EACH BAND (PRD section 6), with the invoice's own id
        // breaking a tie so two invoices on one day come back in the same order on
        // every run rather than in whatever order the store returned (L343, L419).
        bands = InvoiceBand.allCases.compactMap { band in
            guard let rows = byBand[band], !rows.isEmpty else { return nil }
            let ordered = rows.sorted {
                $0.sortKey != $1.sortKey ? $0.sortKey < $1.sortKey
                                         : ($0.0.client, $0.0.shoot) < ($1.0.client, $1.0.shoot)
            }
            return BandRows(band: band, rows: ordered.map(\.0))
        }

        card = Self.card(over: bands)
        shown = bands
    }

    // MARK: the card

    /// Which card line rolls up that action, and nil for an action no line counts.
    ///
    /// NIL IS A REAL ANSWER AND NOT A GAP. A blocked draft's action is the thing it
    /// is waiting for, and the card's lines count what Dan can act on from the list
    /// (PRD 46f). `Receipts to file` counts the other half of the product, which
    /// has no rows here at all.
    nonisolated static func cardLine(for action: String?) -> String? {
        switch action {
        case Action.send: return "To send"
        case Action.remind: return "To chase"
        case Action.markCleared, Action.markUnsent: return "To confirm"
        case Action.useItHere: return "To place"
        default: return nil
        }
    }

    /// The card's lines, in the order it draws them, counted from the rows.
    ///
    /// A LINE WITH NOTHING BEHIND IT IS NOT DRAWN, because the card's promise is
    /// that a number in it means this many things need you, and a row of zeroes is
    /// noise on the screen Dan works from every day.
    private static func card(over bands: [BandRows]) -> [CardLine] {
        var counts: [String: Int] = [:]
        for row in bands.flatMap(\.rows) {
            guard let line = cardLine(for: row.action) else { continue }
            counts[line, default: 0] += 1
        }
        return ["To place", "To send", "To chase", "To confirm"]
            .compactMap { label in
                counts[label].map { CardLine(label: label, count: $0) }
            }
    }

    // MARK: who the held money band moves

    /// The clients whose held money could settle more than one open invoice.
    ///
    /// PRD 14h and 14j are two halves of one rule and both are applied here. With
    /// exactly ONE open invoice Ovation applies the money itself and there is
    /// nothing to ask, so nothing moves. With more than one it applies it to none
    /// of them and asks on each, which is what this band is.
    ///
    /// ZERO IS NOT SOME. A client holding nothing has nothing to place, and a
    /// presence check that accepts any value would move every one of their invoices
    /// into a band asking a question about no money (L706).
    ///
    /// A DRAFT IS AN OPEN INVOICE HERE (Dan, 2026-09-23, ovation#453), and which
    /// invoices count is `InvoiceStanding.isOpenForHeldMoney` rather than a test
    /// written in this file, so applying the money on the invoice (ovation#185)
    /// counts the same set. The design record's Cedar Hill fixture still draws its
    /// draft outside the band, and that arrangement is what this reversed.
    ///
    /// IT IS DELIBERATELY NOT THE WHOLE QUESTION. Money recorded against a draft,
    /// and a deposit recorded before the booking reaches Ovation, are
    /// `PaymentAllocator`'s (ovation#96). This answers only whether an existing
    /// draft counts toward the more than one test.
    private static func clientsWhoseMoneyCouldSettleMoreThanOne(
        _ read: [(invoice: Invoice, standing: InvoiceStanding)],
        heldMoney: [Client: Money]
    ) -> Set<Client> {
        var open: [Client: Int] = [:]
        for (invoice, standing) in read where standing.isOpenForHeldMoney {
            guard let client = invoice.client else { continue }
            open[client, default: 0] += 1
        }
        return Set(open.compactMap { client, count in
            count > 1 && (heldMoney[client] ?? .zero) > .zero ? client : nil
        })
    }

    // MARK: what a row says

    /// The exact words a row's action can carry. Named rather than written at each
    /// site, because the card counts them and a typo in one place would silently
    /// stop a row being counted anywhere (L113, L611).
    enum Action {
        static let send = "Send"
        static let remind = "Remind"
        static let markCleared = "Mark cleared"
        /// ovation#471. What Dan may do about a send Ovation could not settle: say it
        /// did not go. Never "Mark sent", which is the one thing he may not assert.
        static let markUnsent = "Mark unsent"
        static let useItHere = "Use it here"
        static let addDate = "Add date"
        static let addHours = "Add hours"
        static let addTaxStatus = "Add tax status"
        /// ovation#914. What a draft with nothing on it waits for, in Send's place.
        /// THE INVOICE SCREEN'S OWN CONTROL READS THIS SAME WORD, so the row and the
        /// control it leads to cannot come to name the one act two ways.
        static let addALine = "Add a line"
        /// ovation#914. What a draft with nobody to send it to waits for, in Send's
        /// place. ONE WORD, because the client cell beside it already says there is
        /// no client. THE HEAD'S OWN CONTROL READS THIS SAME WORD, where a draft made
        /// from scratch chooses its client, so the row and the control it leads to
        /// cannot come to name the one act two ways.
        static let chooseAClient = "Choose"
        /// ovation#1003, PRD 11p. A sent invoice whose correction is not sent: the
        /// invoice foot's own word for sending it, so the two cannot drift apart.
        static let review = CorrectionFootWords.review
        /// ovation#1003, PRD 11p. A sent invoice whose correction's send Ovation
        /// cannot confirm, which only Dan's answer on the invoice settles.
        static let didItGo = "Did it go?"

        /// Every word, in one list, so what follows cannot be asked about a word
        /// nobody added to it (L41, L113).
        static let all = [send, remind, markCleared, markUnsent, useItHere,
                          addDate, addHours, addTaxStatus, addALine, chooseAClient, review, didItGo]

        /// Where pressing this word takes you, or nil where nothing does what the
        /// word says yet (ovation#450).
        ///
        /// THE WORD IS NOT CHANGED BY THIS, only how it is drawn and what
        /// pressing it does. PRD 46a counts the list's rows BY their action, and
        /// the sidebar card's five counts come off exactly these strings, so a
        /// word softened into "Add hours when you can" would silently move a
        /// count (L683).
        ///
        /// TOTAL, AND EACH ANSWER IS A DECISION. A word added later has to be
        /// answered here rather than taking a default that reads as considered
        /// (L113, L129). Each word's answer, as measured, with LIVE on the ones
        /// that have somewhere to go:
        ///
        ///   `Add hours`        the invoice screen, which the list already opens
        ///                      and which is where the shoot's times are typed
        ///                      (ovation#467). LIVE.
        ///   `Send`             the review sheet over that invoice, opened over
        ///                      the list (ovation#517). LIVE.
        ///   `Add date`         setting the invoice's own date. ON A DRAFT MADE
        ///                      FROM SCRATCH, the invoice screen, whose head
        ///                      offers the date of the work (ovation#914). LIVE.
        ///                      On any other invoice no screen offers it: there
        ///                      the invoice screen types the SHOOT's times and
        ///                      nothing else. Its answer depends on the row it
        ///                      is on.
        ///   `Use it here`      applying a client's held money to this invoice,
        ///                      PRD 14, which no screen offers.
        ///   `Mark cleared`     ovation#48.
        ///   `Mark unsent` settles the send in place, after Dan
        ///                      confirms (ovation#471). LIVE.
        ///   `Remind`           the review sheet on a reminder, over the list,
        ///                      the invoice screen's own Remind (ovation#548). LIVE.
        ///   `Add tax status`   the roster pass, which IS built and IS in the
        ///                      rail, and the list cannot navigate to another
        ///                      pane. Named here rather than left out, because
        ///                      this is the one whose destination exists and is
        ///                      still out of reach.
        ///   `Add a line`       the invoice screen, where a line is added to any
        ///                      draft, booked or made from scratch (ovation#914).
        ///                      LIVE.
        ///   `Choose`           ON A DRAFT MADE FROM SCRATCH, the invoice screen,
        ///                      whose head chooses the client (ovation#914). LIVE.
        ///                      On any other invoice no screen offers it: a booked
        ///                      invoice's client is its booking's. Like `Add date`,
        ///                      its answer depends on the row it is on.
        ///   `Review`           the invoice screen, whose foot sends the
        ///                      correction (ovation#1003). LIVE.
        ///   `Did it go?`       the invoice screen, whose foot holds Dan's two
        ///                      answers about the send (ovation#1003). LIVE.
        static func destination(of action: String, onADraftFromScratch: Bool) -> Destination? {
            switch action {
            case addHours, addALine, review, didItGo: return .theInvoiceScreen
            case addDate, chooseAClient: return onADraftFromScratch ? .theInvoiceScreen : nil
            case markUnsent: return .settleTheSend
            case send: return .theReviewSheet
            case remind: return .theReminderSheet
            default: return nil
            }
        }

        /// Somewhere a press can go.
        enum Destination: Equatable {
            case theInvoiceScreen
            /// Marking the send as not sent, in place, once Dan has confirmed.
            case settleTheSend
            /// The review sheet over that invoice, opened over the list (ovation#517).
            case theReviewSheet
            /// The same sheet on a reminder about that invoice (ovation#548).
            case theReminderSheet
        }
    }

    /// Where the list goes when it comes back, given the row that was open.
    ///
    /// AN EMPTY LIST IS NOT A ROW THAT LEFT. The empty state already says why no
    /// invoice is here (`emptySentence`), and a notice beside it would state one
    /// fact twice and contradict itself (L605, L10).
    func returning(to row: PersistentIdentifier?) -> ReturningToTheList {
        guard let row, !bands.isEmpty else { return .nothingInParticular }
        let here = bands.contains { $0.rows.contains { $0.invoiceID == row } }
        return here ? .showing(row) : .theRowHasGone
    }

    private static func row(for invoice: Invoice, standing: InvoiceStanding,
                            band: InvoiceBand, today: BusinessDate) -> Row {
        let shoots = invoice.orderedShoots
        // Bound first rather than read as `invoice.client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        let client = invoice.client
        return Row(
            invoiceID: invoice.persistentModelID,
            // A draft kept with no client says so, in the screen's own words. An
            // empty cell would read as a row still loading.
            client: client?.name ?? InvoiceScreenPresenter.noClient,
            shoot: shoots.last?.name ?? "",
            otherShoots: max(shoots.count - 1, 0),
            shootDate: span(of: shoots)
                ?? invoice.invoiceDate.flatMap(BusinessCalendar.shortDate) ?? "no date",
            // PRD 46g: `draft` whether or not a number is being held.
            number: invoice.sentStatus.wasSent
                ? invoice.number.map(String.init) ?? "draft"
                : "draft",
            amount: amount(invoice),
            action: correctionWord(for: invoice) ?? action(for: invoice, band: band),
            age: correctionWord(for: invoice) == nil ? age(of: standing, in: band) : nil,
            shootNames: shoots.map(\.name),
            isADraftFromScratch: invoice.isADraftFromScratch)
    }

    /// The dates a combined invoice covers, as one span, and nil where there is
    /// nothing to span.
    ///
    /// PRD 5.1a lets Dan combine several drafts onto one invoice, each shoot its
    /// own line, so the date column has several dates to show in one cell. It
    /// collapses what the two ends share, which is the design record's own rule
    /// (`docs/design/invoice-list.html`): a run inside one month reads
    /// "2 to 6 Sep 2026" rather than repeating the month twice.
    private static func span(of shoots: [Shoot]) -> String? {
        let days = shoots.compactMap(\.day)
        guard let first = days.first, let last = days.last, days.count > 1,
              let from = BusinessCalendar.shortDate(first),
              let to = BusinessCalendar.shortDate(last)
        else { return nil }
        guard from != to else { return to }
        let start = from.split(separator: " "), end = to.split(separator: " ")
        guard start.count == 3, end.count == 3 else { return from + " to " + to }
        if start[1] == end[1] && start[2] == end[2] { return "\(start[0]) to \(to)" }
        return "\(start[0]) \(start[1]) to \(to)"
    }

    /// What the row shows in the amount column.
    ///
    /// A PART PAID ROW SAYS WHICH FIGURE IT IS SHOWING (PRD section 6), and that is
    /// not decoration: under the accrual basis the year end export carries the
    /// invoice's FULL value in the year it was issued, so the same invoice is two
    /// different numbers in two places on purpose, and an unlabelled pair reads as
    /// a defect in one of them.
    ///
    /// AN UNPRICED DRAFT SAYS SO RATHER THAN SHOWING A ZERO (ovation#117, PRD 3c).
    /// A comped invoice really does come to nothing, and a surface inferring one
    /// from the other would draw two states that need opposite actions the same way.
    private static func amount(_ invoice: Invoice) -> String {
        guard case .priced(let total) = invoice.total,
              case .priced(let due) = invoice.amountDue else { return "no price" }
        // A DRAFT WITH NO LINE HAS NO PRICE EITHER, and is not a comp. A comped
        // invoice carries a line priced at zero; this one comes to zero because
        // nothing was put on it yet, which File > New invoice leaves in the list
        // as soon as the draft has a client. Asked of a draft only, so what an
        // invoice already sent says here does not move.
        if case .notSent = invoice.sentStatus, invoice.lineItems.isEmpty { return "no price" }
        // A COMPED SHOOT SAYS SO RATHER THAN SHOWING 0.00 (PRD 1b). A zero invoice
        // is an ordinary invoice that happens to total nothing, occasionally
        // drafted because a corporate client's accounts payable needs the
        // paperwork, and a bare 0.00 in a column of money reads as a fault.
        if total == .zero { return "comped" }
        // A TOTAL BELOW ZERO KEEPS ITS MINUS, written as the screen and the page
        // write it (Dan, 2026-12-16, ovation#983).
        guard invoice.paymentState == .partlyPaid else {
            return PDFText.signed(total, dollarSign: false)
        }
        return PDFText.amount(due) + " owed of " + PDFText.signed(total, dollarSign: false)
    }

    /// The exact thing to do about this row, or nil where the band means there is
    /// nothing to do yet.
    ///
    /// A BLOCKED DRAFT'S ACTION NAMES THE MISSING THING (PRD 46f, Dan 2026-09-19),
    /// even where that thing is a fact about the CLIENT and is answered elsewhere.
    /// `Open client` was drawn beside it and rejected: naming the destination makes
    /// one row read as a different kind of row when for the reader it is the same
    /// situation three times.
    private static func action(for invoice: Invoice, band: InvoiceBand) -> String? {
        switch band {
        case .toPlace: return Action.useItHere
        case .overdue: return Action.remind
        // THE SAME WORD AS ANY OTHER CHECK, so the card still counts it under To
        // confirm and nothing on the row marks it (ovation#546).
        case .checkNotCleared, .checkNotClearedAfterSevenDays: return Action.markCleared
        case .sayWhetherItWasSent: return Action.markUnsent
        case .draftShootToday, .draftNeedsSending:
            return blocker(of: invoice) ?? Action.send
        // NOTHING TO DO YET, and that is the band's whole meaning. An ahead draft
        // offering Send would put every future shoot in the card's To send count,
        // which is the view PRD section 6 says the ordering exists to replace.
        case .draftShootAhead: return blocker(of: invoice)
        // WAITING ON THEM, NOT ON DAN. Chasing is what the overdue band offers, and
        // offering it here would make every sent invoice a task the day it went.
        case .sentAwaitingPayment, .paidOrCleared: return nil
        }
    }

    /// The step a correction waiting on this invoice needs from Dan, which the row
    /// says in place of its age and its usual action (PRD 11p), or nil where none
    /// does. One Gmail accepted needs nothing from him: its charges go on by
    /// themselves, and the problems list says it where they cannot.
    private static func correctionWord(for invoice: Invoice) -> String? {
        switch invoice.correction?.waiting {
        case .notSent?: return Action.review
        case .unconfirmed?: return Action.didItGo
        case .accepted?, nil: return nil
        }
    }

    /// What this draft is waiting for, or nil when it is ready to go.
    ///
    /// ASKED IN `ReviewGate`'S OWN ORDER, never a second ranking written here, so
    /// the word on the row and the sentence on the send gate cannot name different
    /// things about one invoice (L118, L370). The footer's two reasons are
    /// deliberately not consulted: they stop every invoice in the app at once, and
    /// a list saying `Add date` on one row and a Settings problem on the rest would
    /// send Dan to the wrong screen (L111).
    private static func blocker(of invoice: Invoice) -> String? {
        if invoice.invoiceDate == nil { return Action.addDate }
        let refusals = invoice.refusals
        for refusal in ReviewGate.order where refusals.contains(refusal) {
            switch refusal {
            case .shootTimesNotGiven, .shootEndTimeNotGiven, .shootStartTimeNotGiven:
                return Action.addHours
            case .taxStatusNeverRecorded:
                return Action.addTaxStatus
            // THE REST ARE NOT MISSING FACTS, they are numbers already typed that
            // come to something the invoice cannot be sent as. The row cannot name
            // a thing to add, so it offers Send and the gate refuses with the
            // sentence that explains it, which is where that reasoning already
            // lives (ovation#136, ovation#384).
            case .durationLongerThanAShoot, .discountExceedsSubtotal, .totalBelowZero,
                 .paymentInstructionsNotSet, .contactDetailsNotSet:
                continue
            // ovation#914. A MISSING FACT, unlike those above, and the row names
            // it: a draft with nothing on it waits for a line, and Send on it could
            // only be refused. It holds for any unsent draft, booked or made from
            // scratch, and File > New invoice is what reaches it: its draft has no
            // line until one is added, and is kept in the list once it has a
            // client. Being a thing the draft waits for, it is not counted on the
            // card, like every other word this function answers.
            case .nothingIsBeingCharged:
                return Action.addALine
            // ovation#914. A MISSING KIND has no word in this column, so the row
            // goes on to whatever else the draft waits for, and the missing date of
            // the work is already `Add date` above. The launch day's three are
            // settings, like the footer's two, and are not this row's to say.
            case .kindNotChosen, .workDateNotGiven, .workBeforeLaunchDay,
                 .launchDayNotConfirmed, .launchDayUnreadable:
                continue
            }
        }
        // ovation#914. NOBODY TO SEND IT TO is a missing fact too, and the last one
        // asked, as the gate asks it: the gate reads this vocabulary first and the
        // document's own refusals, the missing client among them, after. A draft
        // made from scratch is kept with no client once something is typed on it,
        // and Send on it could only be refused. Bound first rather than read as
        // `invoice.client == nil` inline, for the compiler fault in ovation#497.
        let client = invoice.client
        if client == nil { return Action.chooseAClient }
        return nil
    }

    /// How long it has been overdue, as an age rather than an alarm (PRD 45).
    ///
    /// NO RED ANYWHERE (Dan, 2026-09-06: red "feels like something is wrong"). An
    /// overdue invoice is not an error: nothing failed, the money has not arrived.
    ///
    /// ONLY THE OVERDUE BAND IS OVERDUE. This read the due date alone, so an
    /// invoice PAID by a check that had not cleared carried the age of a debt it
    /// no longer owed, and a late check at the top of the list would have worn a
    /// mark Dan chose it should not have (ovation#546: position is the whole
    /// callout).
    private static func age(of standing: InvoiceStanding, in band: InvoiceBand) -> String? {
        guard band == .overdue,
              let dueDay = standing.dueDay, dueDay < InvoiceBand.today else { return nil }
        return "\(InvoiceBand.today - dueDay)d"
    }
}

/// ovation#125. What the invoice list does when it comes back with a row in mind.
///
/// ROUND 1 OF ovation#111 SETTLED THAT THE INVOICE TAKES THE WHOLE SCREEN, so the
/// list goes away and comes back, and nothing said what you come back TO.
///
/// THREE ANSWERS, BECAUSE THEY NEED THREE DIFFERENT THINGS. The row is still
/// there and is scrolled back to; it was there and is not now, which is SAID; or
/// nothing was open and this is an ordinary arrival. Folding the middle one into
/// either of the others is how an invoice vanishes from under the eye (L426, L10).
enum ReturningToTheList: Equatable {
    /// Still here. Scroll to it and leave it selected.
    case showing(PersistentIdentifier)
    /// It was here and is not now.
    case theRowHasGone
    /// Nothing in mind, or nothing to come back to.
    case nothingInParticular

    /// What the list says about it, or nil where it says nothing.
    ///
    /// IT CLAIMS ONLY WHAT IT MEASURED. The list knows the row is not here and
    /// does not know why, so it does not say sent, or paid, or deleted: the
    /// causes each need their own sentence from whatever caused them (L11).
    var sentence: String? {
        switch self {
        case .theRowHasGone:
            return "The invoice you had open is not on this list any more."
        case .showing, .nothingInParticular:
            return nil
        }
    }
}
