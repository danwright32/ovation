// ovation#457. Pictures of the invoice screen, so it can be judged by being
// looked at rather than described.
//
// SAME CAMERA AS THE OTHER TWO SHOT SUITES (ovation#318 B7, ovation#319), so a
// third copy of the window handling does not exist to disagree with them.
//
// ONE THEME, AND THE OTHER IS ASSERTED TO MATCH IT, which is not the usual rule
// and is the recorded decision rather than a shortcut. `OvationPalette`'s own
// header records it: there is no dark half, because Dan's Mac is set to dark and
// he accepted a bright window. So capturing both themes and filing two pictures
// would file the SAME picture twice while implying a comparison that cannot
// differ, which is worse than one picture (L606's reason, not its letter).
//
// SO THE SECOND CAPTURE IS A GUARD INSTEAD. It takes the dark one and asserts it
// is byte for byte the light one. That makes the claim real: the day a system
// colour or a material leaks onto this screen, the two diverge and this says so,
// which is exactly what a pair of identical files could never do (L1).
//
// MORE THAN ONE STATE, EVERY TIME. The states that matter are the ones no
// ordinary fixture produces: an invoice waiting on a time, and one carrying a
// credit and a discount at once, which is where the money block is longest and
// the columns have the most to line up.
//
// AT THE REAL SHAPE, not a two row fixture. A one line invoice is the commonest
// case and it is drawn, but so is a three line one, because the column widths
// exist to keep figures lined up down a page and one row cannot show that (L606,
// L578).
//
// OPT IN, AND IT SAYS WHEN IT DID NOTHING (L98).
import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceScreenShotTests {

    private static var outputDirectory: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"]
            ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    /// 2026-11-12, pinned so a picture taken today and one taken next week are the
    /// same picture (L130).
    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    @Test("the invoice screen is captured, and dark draws the same, or it says it captured nothing")
    func capturetheScreen() throws {
        guard let directory = Self.outputDirectory else {
            print("INVOICE SCREEN SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var written: [String] = []
        for state in State.allCases {
            let presenter = try Self.presenter(for: state)
            let file = directory.appending(path: "invoice-\(state.rawValue).png")
            try OffscreenShot.capture(
                // A REAL SETTER, so the time fields are drawn as the controls they
                // will be rather than as the plain text a nil setter draws. The
                // picture exists to show what Dan will meet.
                InvoiceScreenView(presenter: presenter, close: {},
                                  setTime: { _, _, _ in },
                                  answerTax: { _, _ in },
                                  addLine: { _, _ in }, createType: { _, _ in },
                                  setDiscount: { _ in },
                                  lineBeingAdded: Self.line(for: state, presenter: presenter),
                                  payment: Self.payment(for: state),
                                  review: {}, resend: { _ in },
                                  history: Self.history(for: state, presenter: presenter)),
                size: Self.windowSize, scheme: .light, to: file)
            written.append(file.lastPathComponent)

            // THE GUARD. The dark capture goes to a throwaway and is compared,
            // never filed beside the light one: two identical files read as a
            // comparison somebody made, and nobody made it.
            let darkFile = directory.appending(path: "dark-check-\(state.rawValue).png")
            try OffscreenShot.capture(
                InvoiceScreenView(presenter: presenter, close: {},
                                  setTime: { _, _, _ in },
                                  answerTax: { _, _ in },
                                  addLine: { _, _ in }, createType: { _, _ in },
                                  setDiscount: { _ in },
                                  lineBeingAdded: Self.line(for: state, presenter: presenter),
                                  payment: Self.payment(for: state),
                                  review: {}, resend: { _ in },
                                  history: Self.history(for: state, presenter: presenter)),
                size: Self.windowSize, scheme: .dark, to: darkFile)
            let light = try Data(contentsOf: file)
            let dark = try Data(contentsOf: darkFile)
            try FileManager.default.removeItem(at: darkFile)
            #expect(light == dark,
                    "\(state.rawValue) draws differently in dark, so something on this screen takes a colour from the system rather than from OvationPalette, whose header records that there is no dark half")
        }
        // THE COUNT IS ASSERTED, so a capture that silently wrote fewer than it
        // meant to is a failure rather than a shorter set nobody counts.
        #expect(written.count == State.allCases.count)

        // AND EACH STATE AT THE HALF SCREEN MINIMUM (ovation#110), the width Dan
        // works at, which no picture of this screen had ever been taken at.
        for state in State.allCases {
            let presenter = try Self.presenter(for: state)
            let file = directory.appending(path: "invoice-\(state.rawValue)-half-screen.png")
            try OffscreenShot.capture(
                InvoiceScreenView(presenter: presenter, close: {},
                                  setTime: { _, _, _ in },
                                  answerTax: { _, _ in },
                                  addLine: { _, _ in }, createType: { _, _ in },
                                  setDiscount: { _ in },
                                  lineBeingAdded: Self.line(for: state, presenter: presenter),
                                  payment: Self.payment(for: state),
                                  review: {}, resend: { _ in },
                                  history: Self.history(for: state, presenter: presenter)),
                size: Self.halfScreenSize, scheme: .light, to: file)
            written.append(file.lastPathComponent)
        }
        #expect(written.count == State.allCases.count * 2)
        print("INVOICE SCREEN SHOTS: wrote \(written.count) into \(directory.path)")
    }

    /// The states worth photographing, named rather than numbered.
    enum State: String, CaseIterable {
        /// One shoot, one line, nothing outstanding. The commonest invoice.
        case ordinary
        /// Three lines, a referral credit and a discount, which is where the money
        /// block is longest and the columns have the most to keep lined up.
        case theBusiestItGets
        /// Waiting on the time the shoot ended, which is the ordinary state of
        /// every draft (Dan, 2026-09-08) and the one the foot's refusal is for.
        case waitingOnATime
        /// A draft that took a number at Review and was never sent, so it holds
        /// that number until it is sent or closed (PRD 10c, ovation#411). No
        /// ordinary fixture produces it, and until this it had no surface at all.
        case holdingANumber
        /// The client's tax status was never recorded, which is 25 of Dan's 31
        /// real clients as the roster pass found them (ovation#298). The money
        /// block asks the question instead of drawing a tax figure and a total
        /// nobody has decided, and the two answers are in it.
        case waitingOnTheTaxStatus
        /// A discount, which 5 of 130 issued invoices carry. It is the state
        /// that puts a second control line into the money block, where the
        /// figures have the most to keep lined up against one right edge.
        case discounted
        /// ovation#983. A draft below zero: $375 of charges and a correction of
        /// minus $500, so the correction line, the subtotal, the tax and the total
        /// are drawn with their minus (Dan, 2026-12-16).
        case belowZero
        /// ovation#510. Sent and owed: the foot offers Record a payment.
        case sentAndOwed
        /// And the payment sheet open over it, floating centred (PRD 48a, 51m).
        case recordingAPayment
        /// 200.00 by a check that has not cleared: the payment line says so beside
        /// Mark cleared, and Outstanding carries the weight (PRD 51n, 14m).
        case partPaidByACheck
        /// Paid in full by one check that has not cleared: the quiet line under
        /// the Total, and Paid in full in the foot (round 2).
        case paidByACheckWaiting
        /// ovation#556, PRD 51o. Just after Record: the history pane open beside
        /// the invoice, pushing it across, with the new payment marked.
        case historyOpenAfterRecording
        /// ovation#596. Sent and owed, with every message recorded: the first send
        /// with who it went to, a reminder, and a copy to another address, so the
        /// pane is seen at its real content rather than only saying what was not
        /// recorded. Open, pushing at the full window and covering at half screen.
        /// Each send carries what can stand under one (ovation#949, PRD 11j): no PDF
        /// kept, Open PDF, and a kept PDF that is missing.
        case historyWithRecordedSends
        /// ovation#489, PRD 51p. Add a line just pressed: the row asks for a type,
        /// and Cancel stands where Add a line was.
        case addingALine
        /// ovation#489, PRD 51t. Rush turnaround chosen and its usual amount in the
        /// field: the chosen type stays the chooser, shaded with no border, and the
        /// shading reaches 8 past the columns on each side.
        case addingALineWithItsType
    }

    /// The line being added, for the two states that show one, and nil for the
    /// rest. SEEDED, because a picture cannot press Add a line.
    private static func line(for state: State, presenter: InvoiceScreenPresenter) -> LineBeingAdded? {
        switch state {
        case .addingALine:
            return LineBeingAdded()
        case .addingALineWithItsType:
            var line = LineBeingAdded()
            guard let rush = presenter.serviceTypes.first(where: { $0.name == "Rush turnaround" }) else {
                Issue.record("Rush turnaround is not offered, so the picture would show no chosen type")
                return line
            }
            line.choose(rush)
            return line
        default:
            return nil
        }
    }

    /// The history pane, open with the payment marked for the state that shows it,
    /// and closed everywhere else so the History word is in every picture.
    private static func history(for state: State, presenter: InvoiceScreenPresenter)
        -> InvoiceScreenView.HistoryControls {
        let open = state == .historyOpenAfterRecording || state == .historyWithRecordedSends
        let marked = state == .historyOpenAfterRecording ? Set(presenter.history.entries.filter(\.isPayment).map(\.id)) : []
        // A PRESS THAT OPENED NOTHING, on the later reminder, so the picture holds the
        // sentence a press leaves with Try again under it.
        var presses = InvoiceHistory.PDFPresses()
        if state == .historyWithRecordedSends,
           let pressed = presenter.history.entries.last(where: { $0.what == "Reminder sent" }) {
            _ = presses.press(pressed.id)
            presses.finish(pressed.id, refusal: InvoiceHistory.couldNotCopy)
        }
        return InvoiceScreenView.HistoryControls(isOpen: open, marked: marked, toggle: {},
                                                 pdfPresses: presses, openPDF: { _ in })
    }

    /// Payment controls that do nothing, open only for the state that shows the
    /// sheet, and nil for the drafts, which offer no payment.
    private static func payment(for state: State) -> InvoiceScreenView.PaymentControls? {
        switch state {
        case .sentAndOwed, .recordingAPayment, .partPaidByACheck, .paidByACheckWaiting,
             .historyOpenAfterRecording, .historyWithRecordedSends:
            return InvoiceScreenView.PaymentControls(
                isOpen: state == .recordingAPayment,
                open: {}, record: { _ in }, close: {}, markCleared: { _ in })
        default:
            return nil
        }
    }

    private static func presenter(for state: State) throws -> InvoiceScreenPresenter {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        // PRD 5.4's three seeded types, so the picture shows the screen a person
        // meets rather than one with nothing to add a line from.
        let types = [
            ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil),
            ServiceType(name: "Rush turnaround", role: .ordinary,
                        defaultUnitAmount: Money(dollars: 150)),
            ServiceType(name: "Preview images", role: .ordinary, defaultUnitAmount: nil),
        ]
        types.forEach { context.insert($0) }
        let client = Client(name: "Cedar Hill Youth Orchestra",
                            taxStatus: state == .waitingOnTheTaxStatus
                                ? .neverRecorded : .notExempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity,
                              createdOn: state == .historyOpenAfterRecording
                                  || state == .historyWithRecordedSends
                                  ? .stamping(noon.addingTimeInterval(-20 * 86_400)) : nil)
        invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
        context.insert(invoice)

        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(today), venue: "St Anne's")
        shoot.shotFrom = ClockTime("19:00")
        if state != .waitingOnATime { shoot.shotUntil = ClockTime("20:30") }
        if state == .holdingANumber { invoice.number = 1_123 }
        invoice.add(shoot)

        // A REAL DRAFT HAS ITS SHOOT AND NO PRICED LINE. PRD 3c: "A drafted
        // invoice carries NO duration, and cannot be sent until Dan supplies one.
        // Until then it has no hours and no amount." The row is drawn from the
        // SHOOT, with a word where the amount would be (round 3).
        if state != .waitingOnATime {
            invoice.add(LineItem.hourly(hours: shoot.billedHours ?? Hours(whole: 1),
                                        at: Money(dollars: 250),
                                        describedAs: "Photography", for: shoot))
        }
        if state == .discounted {
            invoice.discount = Discount(percentBasisPoints: 1_000)
        }
        if state == .belowZero {
            invoice.add(LineItem.flat(Money(dollars: -500), describedAs: "Correction"))
        }
        if state == .theBusiestItGets {
            invoice.add(LineItem.flat(Money(dollars: 150), describedAs: "Rush turnaround"))
            invoice.add(LineItem.flat(Money(dollars: 75), describedAs: "Preview images"))
            invoice.referralCredit = ReferralCredit(hours: Hours(whole: 1),
                                                    at: invoice.hourlyRate, earnedFrom: nil)
            invoice.discount = Discount(dollars: Money(dollars: 50))
        }
        let sentStates: [State] = [.sentAndOwed, .recordingAPayment, .partPaidByACheck,
                                   .paidByACheckWaiting, .historyOpenAfterRecording,
                                   .historyWithRecordedSends]
        if sentStates.contains(state) {
            invoice.number = 1_123
            if state == .historyWithRecordedSends {
                // EACH MESSAGE AS THE SENDER RECORDS ONE, the first on the day the
                // invoice went out, which its sent state carries too.
                let day: (Int) -> Date = { noon.addingTimeInterval(TimeInterval($0) * 86_400) }
                invoice.recordSendState(.sent(route: .ovationSentIt, at: day(-12)))
                // ovation#949, PRD 11j. WHAT CAN STAND UNDER A SEND, one each: a send from
                // before PDFs were kept, a kept PDF that verifies and so carries Open
                // PDF, a second such whose press `history(for:presenter:)` stages as
                // refused, and a kept PDF gone from the folder.
                let documents = DocumentStore(root: Self.keptPDFs)
                let kept = try documents.store(Data("%PDF-1.7 the reminder".utf8), extension: "pdf")
                let gone = DocumentReference(relativePath: DocumentStore.path(for: "0f0f", extension: "pdf"),
                                             sha256: "0f0f", byteCount: 9)
                let sends: [(SentMessageKind, [String], Int, DocumentReference?)] = [
                    (.invoice, ["booker@example.com"], -12, nil),
                    (.reminder, ["booker@example.com"], -3, kept),
                    (.reminder, ["booker@example.com"], -2, kept),
                    (.copy, ["accounts@example.com"], -1, gone),
                ]
                for (kind, to, offset, document) in sends {
                    let message = SentMessage(kind: kind, recipients: to, sentAt: day(offset),
                                              subject: "Invoice 1123, Autumn Evensong",
                                              gmailThreadID: "thread-1123",
                                              messageID: "<\(offset)@messages.example>", gmailMessageID: nil,
                                              document: document, figures: nil)
                    context.insert(message)
                    message.invoice = invoice
                }
            } else {
                invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
            }
        }
        let paidByCheck: Money? = state == .partPaidByACheck ? Money(dollars: 200)
            : state == .paidByACheckWaiting || state == .historyOpenAfterRecording ? invoice.total.fixturePrice : nil
        if let paidByCheck {
            let check = Payment(client: client, amount: paidByCheck, method: .check,
                                receivedOn: today)
            context.insert(check)
            context.insert(PaymentAllocation(payment: check, invoice: invoice,
                                             amount: paidByCheck, allocatedOn: today,
                                             source: .recordedWithThePayment))
        }
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                      serviceTypes: types, documentsRoot: Self.keptPDFs)
    }

    /// Where the pictured sends keep their PDFs. AT ONE FIXED PATH, because the PDFs
    /// are content addressed, so every run writing the same bytes agrees on the file
    /// and none is left behind per run.
    private static let keptPDFs = URL.temporaryDirectory
        .appending(path: "ovation-screen-shot-documents", directoryHint: .isDirectory)

    /// THE WINDOW'S OWN SIZE, from the design record: the invoice screen holds the
    /// window at 560px high rather than growing it, because an ordinary invoice is
    /// one line and a taller window is empty space that pushes the screen below
    /// the fold on a laptop. The width is the settled 1120px shell's content area
    /// less its rail.
    private static let windowSize = CGSize(width: 856, height: 560)
    /// The content area of the narrowest window, beside the rail (ovation#110).
    private static let halfScreenSize = CGSize(
        width: OvationWindow.minimumWidth - OvationWindow.railWidth, height: 560)
}
