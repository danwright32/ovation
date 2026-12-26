import Foundation

@MainActor
@Observable
final class ReviewSheetPresenter {

    private let session: ReviewSession
    private let document: InvoiceDocument
    private let client: Client
    /// The invoice's due date, as it stood when this review opened. PRD 7's warning
    /// is about a stored date against today, so both ends are held: a fixture that
    /// pins only one walks into another state as real time passes (L130).
    private let dueDate: BusinessDate?
    /// Injected, because a warning computed from the clock at read time can never
    /// age and can never be tested (L74, L290).
    private let now: () -> Date
    /// Whether the page is the correction to a sent invoice, which the sheet says
    /// in front of the invoice's number.
    private let isCorrection: Bool

    private(set) var openedPage: Data?

    init(session: ReviewSession, document: InvoiceDocument, client: Client,
         dueDate: BusinessDate?, isCorrection: Bool = false, now: @escaping () -> Date) {
        self.isCorrection = isCorrection
        self.session = session
        self.document = document
        self.client = client
        self.dueDate = dueDate
        self.now = now
    }

    /// What the sheet is about, in the design's words: "Invoice 1123, A Client"
    /// (PRD 52, `docs/design/review-send.html`). Read from the DOCUMENT rather than
    /// from the invoice, so the line names what the page being reviewed says, not
    /// what the record says now; an edit since the render is ovation#42's question
    /// and `ReviewSession.isStale` is what answers it (L443).
    var subtitle: String {
        let number = document.strip.first { $0.first == "Invoice" }?.last ?? ""
        let client = document.strip.first { $0.first == "Bill to" }?.last ?? ""
        return (isCorrection ? "Corrected invoice" : "Invoice") + " \(number), \(client)"
    }

    // MARK: the page

    /// How many times the session has rendered, for the tests that hold this to one
    /// render however many times the page is shown (PRD 10c).
    var renderCount: Int { session.renderCount }

    /// THE render, the one the page shows, for the send to attach (PRD 10c, ovation#42).
    /// Through the session, which renders at most once, so the attachment cannot be a
    /// second rendering of the same invoice.
    func rendered() throws -> RenderedInvoice { try session.rendered() }

    /// Its bytes, which is what a test compares the attachment against.
    func renderedBytes() throws -> Data { try session.rendered().bytes }

    func show(on page: InvoicePageSink) throws {
        try session.show(on: page)
    }

    func openPage() throws { openedPage = try session.rendered().bytes }

    func closePage() { openedPage = nil }

    // MARK: the band about the due date (PRD 7, 52e, 52h)

    /// How close to the due date counts as close. Named rather than written into
    /// the sentence, because it is a judgement about when a warning is worth
    /// drawing and PRD 7 says only "close" (L401).
    static let closeWithinDays = 3

    /// The band, or nil on an ordinary send. It is INFORMATION: nothing can answer
    /// it except changing the date, so it carries no control (PRD 52e).
    ///
    /// COUNTED IN DAYS, from the business day each instant falls in, because two
    /// instants on one day are one day whatever the clock says (L39, ovation#64).
    var dueDateWarning: String? {
        guard document.figures.owed > .zero, let dueDate,
              let dueStart = BusinessCalendar.startOfDay(forDayKey: dueDate.dayKey),
              let written = BusinessCalendar.shortDate(dueDate)
        else { return nil }

        let days = BusinessCalendar.dayNumber(for: now()) - BusinessCalendar.dayNumber(for: dueStart)
        if days > 0 {
            let unit = days == 1 ? "day" : "days"
            return "This is already \(days) \(unit) past its due date of \(written)."
        }
        if days == 0 { return "This is due today, \(written)." }
        let ahead = -days
        guard ahead <= Self.closeWithinDays else { return nil }
        let unit = ahead == 1 ? "day" : "days"
        return "This is due in \(ahead) \(unit), on \(written)."
    }

    // MARK: who it goes to (PRD 52c)

    var recipients: [String] { client.recipientsForInvoices }

    /// Who was passed over, and nil in the ordinary case.
    ///
    /// SAYING WHY IS SAYING NOTHING when the address is whoever booked the shoot,
    /// which is 30 of the 31 real clients (PRD 52c). It is said only where the
    /// address is genuinely somewhere else AND there is a main address to name: a
    /// sentence reading "not , who booked it" is worse than no sentence at all.
    var passedOver: String? { client.passedOverForInvoices }

    /// The state where the invoice can go nowhere, stated rather than drawn as an
    /// empty list, because an empty list reads as a screen that has not loaded
    /// (L10, L67).
    var noRecipientsSentence: String? {
        recipients.isEmpty ? "This client has no address to send to, so nothing can go out." : nil
    }
}
