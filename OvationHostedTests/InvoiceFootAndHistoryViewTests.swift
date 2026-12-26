import AppKit
import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#548 and ovation#556. The invoice screen's second foot word and its history
/// pane, pressed the way Dan presses them and asserted by what each hands back (L442).
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceFootAndHistoryViewTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    private static func context() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    /// A sent invoice for 375.00 plus tax, numbered 1123, created and sent.
    private static func sent(_ context: ModelContext, paid: Bool = false,
                             charging: Money = Money(dollars: 375)) -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity,
                              createdOn: .stamping(noon.addingTimeInterval(-10 * 86_400)))
        context.insert(invoice)
        invoice.add(LineItem.flat(charging, describedAs: "Photography"))
        invoice.number = 1_123
        invoice.recordSendState(.sent(route: .ovationSentIt, at: noon.addingTimeInterval(-5 * 86_400)))
        if paid {
            let payment = Payment(client: client, amount: invoice.total.fixturePrice, method: .check, receivedOn: today)
            context.insert(payment)
            context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: invoice.total.fixturePrice,
                                             allocatedOn: today, source: .recordedWithThePayment))
        }
        return invoice
    }

    private static func present(_ invoice: Invoice) -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
    }

    private static func text(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func button(_ words: String, in view: some View) throws -> InspectableView<ViewType.Button> {
        try view.inspect().find(ViewType.Button.self, where: { button in
            (try? button.labelView().text().string()) == words
        })
    }

    private final class Asked {
        var resent: [InvoiceMailKind] = []
        var toggled = 0
        /// The entries Open PDF was pressed on, by id, in order.
        var opened: [String] = []
        /// The Edit menu's actions pressed in the foot, in order.
        var menu: [InvoiceEditCommand.Entry] = []
    }

    // MARK: the foot (ovation#548)

    @Test("a sent invoice's foot offers Remind beside Record a payment, and Remind asks for a reminder")
    func remindIsOffered() throws {
        let asked = Asked()
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     resend: { asked.resent.append($0) })
        let said = try Self.text(in: view)
        #expect(said.contains("Remind"))
        #expect(said.contains("Record a payment"))
        try Self.button("Remind", in: view).tap()
        #expect(asked.resent == [.reminder])
    }

    @Test("a paid invoice's foot offers Send a copy beside Paid in full, and it asks for a copy")
    func sendACopyIsOffered() throws {
        let asked = Asked()
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context(), paid: true)),
                                     close: {}, resend: { asked.resent.append($0) })
        let said = try Self.text(in: view)
        #expect(said.contains("Paid in full"))
        #expect(said.contains("Send a copy"))
        #expect(!said.contains("Remind"))
        try Self.button("Send a copy", in: view).tap()
        #expect(asked.resent == [.copy])
    }

    @Test("with nowhere to send from, the word is drawn and cannot be pressed")
    func nowhereToSendFrom() throws {
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {})
        #expect(try Self.button("Remind", in: view).isDisabled())
    }

    @Test("why the sheet did not open is said on the line above the foot")
    func arefusalIsSaid() throws {
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     resend: { _ in }, refusedResend: "That invoice is no longer there.")
        #expect(try Self.text(in: view).contains("That invoice is no longer there."))
    }

    @Test("a draft's foot carries neither word")
    func adraftCarriesNeither() throws {
        let context = try Self.context()
        let invoice = Self.sent(context)
        invoice.recordSendState(.notSent)
        let view = InvoiceScreenView(presenter: Self.present(invoice), close: {}, resend: { _ in })
        let said = try Self.text(in: view)
        #expect(!said.contains("Remind"))
        #expect(!said.contains("Send a copy"))
    }

    private final class SeenFoot { var laid = InvoiceScreenView.FootLaid() }

    @MainActor
    static func footLaid(of view: some View, at width: CGFloat) -> InvoiceScreenView.FootLaid {
        let seen = SeenFoot()
        let measured = view
            .frame(width: width, height: 560)
            .onPreferenceChange(InvoiceScreenView.FootLaidKey.self) { seen.laid = $0 }
        let window = HostedWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 560),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: measured)
        HostedWindows.offscreen(window)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        window.close()
        return seen.laid
    }

    @MainActor
    static func unwrapped(_ view: some View) -> CGSize {
        NSHostingController(rootView: view.fixedSize())
            .sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    @MainActor
    static var dateLine: CGFloat {
        unwrapped(Text("Dated").typeFace(DueDateControl.dateStyle)).height
    }

    @Test("the date's reading sees a wrapped date: squeezed to 120 points it is taller than one line of its type")
    @MainActor
    func aWrappedDateIsSeen() throws {
        let presenter = Self.present(Self.sent(try Self.context()))
        let squeezed = DueDateControl(issued: presenter.issued, due: presenter.due, choices: presenter.dueChoices)
            .frame(width: 120)
            .reportsFootPlace(.date)

        let date = try #require(Self.footLaid(of: squeezed, at: 300).date, "the squeezed date reported nothing")

        #expect(date.height > Self.dateLine + 0.5,
                "squeezed, the date is \(date.height) points tall, where one line of its type is \(Self.dateLine)")
    }

    static var longestRefusal: String {
        let said = InvoiceRefusal.allCases.map(ReviewGate.sentence(for:))
            + InvoiceDocument.Refusal.allCases.map(ReviewGate.sentence(forCannotBeDrawn:))
        return said.max { $0.count < $1.count } ?? ""
    }

    @Test("at the narrowest width the invoice is laid out at, the foot's date stays on one line, the foot keeps one row, and the longest refusal sits on its own line above it, right aligned across the whole width")
    @MainActor
    func theFootsDateStaysOnOneLine() throws {
        let invoice = Self.sent(try Self.context())
        invoice.recordSendState(.notSent)
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed,
                                               launch: .notConfirmed,
                                               today: Self.today, documentsRoot: nil)
        let refusal = try #require(presenter.refusalAtTheFoot)
        #expect(refusal == Self.longestRefusal, "the fixture's refusal is not the longest the foot can say")
        let narrowest = InvoiceScreenView.HistoryLayout.narrowestInvoice

        let laid = Self.footLaid(of: InvoiceScreenView(presenter: presenter, close: {}, review: {}), at: narrowest)

        let date = try #require(laid.date, "the foot reported no date, so nothing was measured")
        let oneLine = Self.unwrapped(DueDateControl(issued: presenter.issued, due: presenter.due,
                                                    choices: presenter.dueChoices))
        #expect(date.height <= oneLine.height + 0.5,
                "the date is \(date.height) points tall where one line of it is \(oneLine.height)")
        #expect(date.width >= oneLine.width - 0.5,
                "the date was given \(date.width) points and needs \(oneLine.width)")
        let band = try #require(laid.band, "the foot reported no band")
        #expect(band.height <= InvoiceScreenView.FootBand.height + 0.5,
                "the foot is \(band.height) points tall where one row is \(InvoiceScreenView.FootBand.height)")
        let sentence = try #require(laid.sentences.first, "no sentence was reported with the foot")
        #expect(sentence.maxY <= band.minY + 0.5, "the refusal at \(sentence) is not above the foot at \(band)")
        let margin = narrowest - InvoiceScreenView.Column.sideMargin
        #expect(abs(sentence.maxX - margin) <= 1,
                "the refusal ends at \(sentence.maxX), not at the foot's right margin \(margin)")
        #expect(sentence.minX < date.maxX, "the refusal at \(sentence) does not use the width under the date")
    }

    @Test("a sent invoice's foot keeps one row: at the narrowest width Edit and resend and Cancel this invoice go behind More, and at the full width all four words stay",
          arguments: [InvoiceScreenView.HistoryLayout.narrowestInvoice, 856])
    @MainActor
    func aSentFootKeepsOneRow(width: CGFloat) throws {
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     resend: { _ in },
                                     menuActions: [.editAndResend: {}, .cancel: {}])

        let laid = Self.footLaid(of: view, at: width)

        let band = try #require(laid.band, "the foot reported no band")
        #expect(band.height <= InvoiceScreenView.FootBand.height + 0.5,
                "at \(width) the foot is \(band.height) points tall where one row is \(InvoiceScreenView.FootBand.height)")
        if width < 856 {
            let more = try #require(laid.more, "at \(width) the foot drew no More")
            let remind = try #require(laid.second, "at \(width) the foot reported no Remind")
            #expect(abs(remind.minX - more.maxX - InvoiceScreenView.FootBand.narrowGap) <= 0.5,
                    "More and Remind are \(remind.minX - more.maxX) points apart, not \(InvoiceScreenView.FootBand.narrowGap)")
        } else {
            #expect(laid.more == nil, "at \(width) the foot drew More where all four words fit")
        }
    }

    // MARK: the Edit menu's actions in the foot (ovation#1015, PRD 13d and 13e)

    /// The words drawn on the screen, in the order they are drawn, of the ones this
    /// case names. Read as text rather than as buttons, because Record a payment is
    /// an `ActionWord`, whose label is not a plain text.
    private static func words(_ wanted: [String], in view: some View) throws -> [String] {
        try text(in: view).filter(wanted.contains)
    }

    @Test("a sent invoice's foot reads Edit and resend, Cancel this invoice, Remind, Record a payment, in that order, and each of the first two runs what the Edit menu's entry runs")
    func theFootCarriesTheMenuActionsInOrder() throws {
        let asked = Asked()
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     resend: { _ in },
                                     menuActions: [.editAndResend: { asked.menu.append(.editAndResend) },
                                                   .cancel: { asked.menu.append(.cancel) }])
        let order = ["Edit and resend", "Cancel this invoice", "Remind", "Record a payment"]
        #expect(try Self.words(order + ["More"], in: view) == order + ["More", "Remind", "Record a payment"])

        try Self.button("Edit and resend", in: view).tap()
        try Self.button("Cancel this invoice", in: view).tap()
        #expect(asked.menu == [.editAndResend, .cancel])
    }

    @Test("More's list offers Edit and resend then Cancel this invoice, and each row runs what that Edit menu entry runs")
    func moreListsTheMenuActions() throws {
        let asked = Asked()
        let presenter = Self.present(Self.sent(try Self.context()))
        let actions: [InvoiceEditCommand.Entry: () -> Void] = [.editAndResend: { asked.menu.append(.editAndResend) },
                                                               .cancel: { asked.menu.append(.cancel) }]

        let rows = FootMoreWord.rows(for: presenter.footMenuEntries, open: presenter.editMenuFacts, actions: actions)
        #expect(rows.map(\.says) == ["Edit and resend", "Cancel this invoice"])
        for row in rows {
            FootMoreWord.run(row, of: presenter.footMenuEntries, open: presenter.editMenuFacts, actions: actions)
        }

        #expect(asked.menu == [.editAndResend, .cancel])
        #expect(FootMoreWord.rows(for: presenter.footMenuEntries, open: presenter.editMenuFacts, actions: [:]).isEmpty,
                "More offered a row with nothing to run")
    }

    private static func popovers(over host: NSWindow) -> [NSWindow] {
        NSApp.windows.filter { $0 !== host && $0.isVisible && $0.parent === host }
    }

    @Test("More is read to VoiceOver as More actions, saying what it holds")
    func moreIsReadAsMoreActions() throws {
        let presenter = Self.present(Self.sent(try Self.context()))
        let more = FootMoreWord(entries: presenter.footMenuEntries, open: presenter.editMenuFacts,
                                actions: [.editAndResend: {}, .cancel: {}])

        let said = try more.inspect().find(QuietFootWord.self).accessibilityLabel().string()

        #expect(said == "More actions")
    }

    @Test("with keyboard navigation on, Tab then Space opens More's list",
          .enabled("UNMEASURED: the Mac's Keyboard navigation setting is off, so no button takes the keyboard") {
              await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled }
          })
    func moreOpensFromTheKeyboard() async throws {
        let presenter = Self.present(Self.sent(try Self.context()))
        let host = RealClick.host(FootMoreWord(entries: presenter.footMenuEntries, open: presenter.editMenuFacts,
                                               actions: [.editAndResend: {}, .cancel: {}])
                                    .padding(40),
                                  size: CGSize(width: 320, height: 240))
        host.makeKey()
        #expect(Self.popovers(over: host).isEmpty, "More's list was open before More was pressed")
        let before = String(describing: host.firstResponder)
        let tab = RealKey.press(keyCode: 48, characters: "\t", in: host)
        let afterTab = String(describing: host.firstResponder)
        let space = RealKey.press(keyCode: 49, characters: " ", in: host)
        let opened = await RealKey.eventually { !Self.popovers(over: host).isEmpty }

        #expect(opened, "Tab then Space opened no list: key \(host.isKeyWindow), keyboard navigation \(NSApp.isFullKeyboardAccessEnabled), first responder \(before) then \(afterTab), Tab \(tab), Space \(space)")
    }

    @Test("a real Escape closes More's list")
    func escapeClosesMore() async throws {
        let presenter = Self.present(Self.sent(try Self.context()))
        let host = RealClick.host(FootMoreWord(entries: presenter.footMenuEntries, open: presenter.editMenuFacts,
                                               actions: [.editAndResend: {}, .cancel: {}], startsOpen: true)
                                    .padding(40),
                                  size: CGSize(width: 320, height: 240))
        let opened = await RealKey.eventually { !Self.popovers(over: host).isEmpty }
        let list = try #require(Self.popovers(over: host).first,
                                "More's list never opened, so Escape had nothing to close (opened: \(opened))")

        #expect(RealKey.escape(in: list) != .notSent)

        #expect(await RealKey.eventually { Self.popovers(over: host).isEmpty }, "a real Escape left More's list open")
    }

    @Test("where the Edit menu's entry would run nothing, the foot's word is drawn and cannot be pressed, as Remind's is")
    func nothingToRunDrawsTheWordUnpressable() throws {
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {})
        #expect(try Self.button("Edit and resend", in: view).isDisabled())
        #expect(try Self.button("Cancel this invoice", in: view).isDisabled())
        #expect(try Self.button("Remind", in: view).isDisabled())
    }

    /// A sent invoice with a correction waiting on it, opened by the real corrector.
    private static func beingCorrected() async throws -> Invoice {
        let context = try Self.context()
        let invoice = Self.sent(context)
        try context.save()
        try await InvoiceCorrector(modelContainer: context.container)
            .make(.open, on: invoice.persistentModelID, day: today)
        let wanted = invoice.persistentModelID
        return try #require(try ModelContext(context.container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == wanted })
    }

    /// What the foot holds back while a correction waits, though the menu offers
    /// both: Cancel there opens only its refusal, and Edit and resend reopens the
    /// correction already on screen, and a control that cannot be used is not shown.
    private static let heldBackWhileACorrectionWaits: Set<InvoiceEditCommand.Entry> = [.editAndResend, .cancel]

    @Test("every action the Edit menu offers a sent invoice is a word in its foot: owed, paid, comped, and with a correction waiting all but the two it holds back")
    func everyMenuActionIsInTheFoot() async throws {
        let comped = Self.sent(try Self.context(), charging: Money(dollars: 0))
        #expect(Self.present(comped).footAction == .none, "the comped invoice owes or is paid, so it tests nothing")
        let invoices = [("owed", Self.sent(try Self.context())),
                        ("paid", Self.sent(try Self.context(), paid: true)),
                        ("comped", comped),
                        ("correction waiting", try await Self.beingCorrected())]
        for (name, invoice) in invoices {
            let presenter = Self.present(invoice)
            let open = presenter.editMenuFacts
            #expect(open.sentStatus.wasSent, "the \(name) invoice is not sent, so it tests nothing")
            // WHAT THE MENU OFFERS, read off the menu's own entries and rules rather
            // than listed here, so an entry added to the menu is judged here too.
            let offered = InvoiceEditCommand.Entry.allCases
                .filter { InvoiceEditCommand.offers($0, open) }
            #expect(!offered.isEmpty, "the menu offers the \(name) invoice nothing, so nothing was judged")
            let heldBack = presenter.correction == nil ? [] : Self.heldBackWhileACorrectionWaits
            let expected = offered.filter { !heldBack.contains($0) }.map { InvoiceEditCommand.title($0, open) }
            let view = InvoiceScreenView(presenter: presenter, close: {})
            let drawn = try Self.words(offered.map { InvoiceEditCommand.title($0, open) }, in: view)
            #expect(drawn == expected, "the \(name) invoice's foot draws \(drawn) where it should draw \(expected)")
        }
    }

    @Test("no Edit and resend or Cancel this invoice in the foot while a correction waits")
    func noMenuWordsWhileACorrectionWaits() async throws {
        let presenter = Self.present(try await Self.beingCorrected())
        #expect(presenter.correction != nil, "no correction waits, so this tests nothing")
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     menuActions: [.editAndResend: {}, .cancel: {}])
        let said = try Self.text(in: view)
        #expect(!said.contains("Edit and resend"))
        #expect(!said.contains("Cancel this invoice"))
    }

    // MARK: the history (ovation#556)

    private static func history(isOpen: Bool, marked: Set<String> = [],
                                presses: InvoiceHistory.PDFPresses = .init(), opens: Bool = true, asked: Asked)
        -> InvoiceScreenView.HistoryControls {
        InvoiceScreenView.HistoryControls(isOpen: isOpen, marked: marked, toggle: { asked.toggled += 1 },
                                          pdfPresses: presses,
                                          openPDF: opens ? { asked.opened.append($0.id) } : nil)
    }

    /// Lays the screen out at `width`, in an offscreen window as the screen pictures
    /// are, and returns the width the invoice's body was laid out at.
    @MainActor
    private static func invoiceBodyWidth(of view: InvoiceScreenView, at width: CGFloat) -> CGFloat {
        final class Seen { var width: CGFloat = -1 }
        let seen = Seen()
        let measured = view
            .frame(width: width, height: 560)
            .onPreferenceChange(InvoiceScreenView.InvoiceBodyWidth.self) { seen.width = $0 }
        let window = HostedWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 560),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: measured)
        HostedWindows.offscreen(window)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        window.close()
        return seen.width
    }

    /// Dan, 2026-09-28 (ovation#597, PRD 51d): at half screen the pane covers the
    /// right of the invoice and the invoice KEEPS ITS FULL WIDTH underneath; at the
    /// full window it pushes, leaving the invoice 556. Measured on the laid out screen.
    @Test("under the covering pane the invoice keeps the whole width, and beside the pushing pane it keeps 556")
    @MainActor
    func theinvoiceKeepsItsWidthUnderTheCover() throws {
        let asked = Asked()
        func open() throws -> InvoiceScreenView {
            InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                              history: Self.history(isOpen: true, asked: asked))
        }
        let half = OvationWindow.minimumWidth - OvationWindow.railWidth
        #expect(Self.invoiceBodyWidth(of: try open(), at: half) == half,
                "at half screen the invoice is narrowed rather than covered")
        #expect(Self.invoiceBodyWidth(of: try open(), at: 856) == 856 - InvoiceScreenView.historyWidth)
    }

    @Test("History is a word in the header, and pressing it asks for the pane")
    func historyIsInTheHeader() throws {
        let asked = Asked()
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     history: Self.history(isOpen: false, asked: asked))
        try Self.button("History", in: view).tap()
        #expect(asked.toggled == 1)
    }

    @Test("open, the pane lists what the system did and the word says Hide history")
    func theopenPaneLists() throws {
        let asked = Asked()
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context(), paid: true)),
                                     close: {}, history: Self.history(isOpen: true, asked: asked))
        let said = try Self.text(in: view)
        #expect(said.contains("Draft created"))
        #expect(said.contains("Sent"))
        #expect(said.contains("Payment recorded"))
        #expect(said.contains { $0.hasPrefix("$") && $0.hasSuffix("by check") })
        _ = try Self.button("Hide history", in: view)
    }

    @Test("closed, the pane's entries are hidden from a screen reader")
    func theclosedPaneIsHidden() throws {
        let asked = Asked()
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     history: Self.history(isOpen: false, asked: asked))
        let pane = try view.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
        #expect(try pane.accessibilityHidden())
    }

    @Test("the payment just recorded is marked, and it alone")
    func thejustRecordedPaymentIsMarked() throws {
        let asked = Asked()
        let presenter = Self.present(Self.sent(try Self.context(), paid: true))
        let payment = try #require(presenter.history.entries.first { $0.what == "Payment recorded" })
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     history: Self.history(isOpen: true, marked: [payment.id], asked: asked))
        let spoken = try view.inspect().findAll(where: { (try? $0.accessibilityLabel().string()) != nil })
            .compactMap { try? $0.accessibilityLabel().string() }
        #expect(spoken.filter { $0.hasSuffix(InvoiceScreenView.justRecorded) }.count == 1)
        #expect(InvoiceScreenView.spoken(payment, marked: true).hasPrefix(payment.when))
    }

    @Test("a correction's entry says to a screen reader what it replaced, after who it went to")
    func acorrectionSaysWhatItReplacedAloud() throws {
        let corrected = InvoiceHistory.Entry(id: "message-1", when: "6 Oct", what: "Corrected invoice sent",
                                             more: "to booker@example.com", was: "Was $555.26 total, nothing owed",
                                             isPayment: false, pdf: nil)
        #expect(InvoiceScreenView.spoken(corrected, marked: false)
                    == "6 Oct, Corrected invoice sent, to booker@example.com, Was $555.26 total, nothing owed")
    }

    @Test("with nowhere to hold the pane, no History word is drawn")
    func noHistoryControlsNoWord() throws {
        let view = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {})
        #expect(!(try Self.text(in: view).contains("History")))
    }

    // MARK: reachable by VoiceOver (L20)

    /// The one view that says what the invoice is to VoiceOver, carrying the label
    /// "client, shoot, state". Whatever it holds is replaced by that one sentence, so
    /// any button inside it is swallowed: VoiceOver can neither reach nor press it.
    ///
    /// READ FROM THE VIEW TREE, because the rendered accessibility tree is not built
    /// offscreen: measured 2026-09-27, an NSHostingView in a window ordered back behind
    /// every other answers with one bare AXGroup and no children, so walking it finds no button
    /// whether or not one is reachable, which is no measurement at all (L411).
    private static func buttonsInsideTheInvoiceLabel(of view: some View) throws -> [String] {
        let labelled = try view.inspect().find(where: { node in
            ((try? node.accessibilityLabel().string()) ?? "").hasPrefix("Cedar Hill Youth Orchestra, ")
        })
        return labelled.findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
    }

    @Test("History and Back to the list are each their own button to VoiceOver, History saying whether the pane is expanded")
    func historyIsReachable() throws {
        let asked = Asked()
        let closed = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                       history: Self.history(isOpen: false, asked: asked))
        #expect(try Self.buttonsInsideTheInvoiceLabel(of: closed) == [],
                "the invoice's one combined element swallows these buttons")
        _ = try Self.button("Back to the list", in: closed)
        #expect(try Self.button("History", in: closed).accessibilityValue().string() == "collapsed")

        let open = InvoiceScreenView(presenter: Self.present(Self.sent(try Self.context())), close: {},
                                     history: Self.history(isOpen: true, asked: asked))
        #expect(try Self.button("Hide history", in: open).accessibilityValue().string() == "expanded")
        // And the invoice itself is still said, once, as one element.
        let spoken = try open.inspect().findAll(where: { (try? $0.accessibilityLabel().string()) != nil })
            .compactMap { try? $0.accessibilityLabel().string() }
        #expect(spoken.filter { $0.hasPrefix("Cedar Hill Youth Orchestra, ") && $0.hasSuffix(", Invoice 1123") }
                    .count == 1)
    }

    // MARK: Open PDF under each send (ovation#949, PRD 11j)

    final class Documents {
        let root = URL.temporaryDirectory
            .appending(path: "ovation-history-pane-\(UUID().uuidString)", directoryHint: .isDirectory)
        var store: DocumentStore { DocumentStore(root: root) }
        func keep(_ words: String) throws -> DocumentReference {
            try keep(Data("%PDF-1.7 \(words)".utf8))
        }
        func keep(_ pdf: Data) throws -> DocumentReference {
            try store.store(pdf, extension: "pdf")
        }
        deinit { try? FileManager.default.removeItem(at: root) }
    }

    private static let missing = "The PDF kept for this message is missing from Ovation's documents folder."

    /// A message Gmail accepted, recorded against the invoice as the sender records one.
    private static func record(_ kind: SentMessageKind, on invoice: Invoice, daysAgo: Int,
                               document: DocumentReference?, in context: ModelContext) {
        let message = SentMessage(kind: kind, recipients: ["booker@example.com"], copied: [],
                                  sentAt: noon.addingTimeInterval(TimeInterval(-daysAgo) * 86_400),
                                  subject: "Invoice 1123", gmailThreadID: "thread-1",
                                  messageID: "<\(daysAgo)@messages.example>", gmailMessageID: nil, document: document, figures: nil)
        context.insert(message)
        message.invoice = invoice
    }

    /// The design's own invoice in frames f10 and f11: sent, corrected and sent again,
    /// then paid, so the pane holds sends and entries that are not sends.
    private static func corrected(first: DocumentReference?, correction: DocumentReference?,
                                  keptIn documents: Documents) throws -> InvoiceScreenPresenter {
        let context = try context()
        let invoice = sent(context, paid: true)
        record(.invoice, on: invoice, daysAgo: 5, document: first, in: context)
        record(.correction, on: invoice, daysAgo: 1, document: correction, in: context)
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                      documentsRoot: documents.root)
    }

    /// Every text in the history pane, in the order it is drawn.
    private static func pane(of view: some View) throws -> [String] {
        try view.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func openPDFButtons(in view: some View) throws -> [InspectableView<ViewType.Button>] {
        try view.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ViewType.Button.self)
            .filter { (try? $0.labelView().text().string()) == "Open PDF" }
    }

    private static func entry(_ what: String, in presenter: InvoiceScreenPresenter) throws -> InvoiceHistory.Entry {
        try #require(presenter.history.entries.first { $0.what == what })
    }

    /// D17, frame f10.
    @Test("Sent and Corrected invoice sent each carry Open PDF on its own line below who it went to, no other entry does, and pressing one asks for that send's PDF")
    func eachSendCarriesOpenPDF() throws {
        let documents = Documents()
        let presenter = try Self.corrected(first: try documents.keep("as first sent"),
                                           correction: try documents.keep("as corrected"), keptIn: documents)
        let asked = Asked()
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     history: Self.history(isOpen: true, asked: asked))

        let said = try Self.pane(of: view)
        try #require(said.contains("Draft created") && said.contains("Payment recorded"),
                     "the pane holds no entry that is not a send, so nothing says only sends carry the control")
        // A correction's entry says what it replaced between who it went to and its PDF (ovation#1090).
        let was = try #require(try Self.entry("Corrected invoice sent", in: presenter).was)
        let sentAt = try #require(said.firstIndex(of: "Sent"))
        #expect(Array(said[sentAt...].prefix(3)) == ["Sent", "to booker@example.com", "Open PDF"])
        let correctedAt = try #require(said.firstIndex(of: "Corrected invoice sent"))
        #expect(Array(said[correctedAt...].prefix(4))
                    == ["Corrected invoice sent", "to booker@example.com", was, "Open PDF"])
        #expect(said.filter { $0 == "Open PDF" }.count == 2, "an entry that is not a send carries Open PDF")

        let buttons = try Self.openPDFButtons(in: view)
        try #require(buttons.count == 2)
        try buttons[1].tap()
        #expect(asked.opened == [try Self.entry("Corrected invoice sent", in: presenter).id])
        try buttons[0].tap()
        #expect(asked.opened.last == "sent")

        // The design draws it small, in the regular weight and the accent, so it
        // does not outweigh the entry it stands under.
        let words = try view.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ActionWord.self).map { try $0.actualView() }
            .filter { $0.word == InvoiceHistory.openPDFWord }
        try #require(words.count == 2)
        for word in words {
            #expect(word.style == .note)
            #expect(word.treatment == .heldBack)
            #expect(word.drawn == .note)
            #expect(word.ink == OvationPalette.accent)
        }
    }

    /// D18, frame f11.
    @Test("a send with no kept PDF says none was kept, a send whose kept PDF is missing says so, and neither carries Open PDF")
    func asendThatCannotOpenSaysWhyInItsPlace() throws {
        let documents = Documents()
        let gone = try documents.keep("as corrected")
        try FileManager.default.removeItem(at: try #require(documents.store.url(for: gone)))
        let presenter = try Self.corrected(first: nil, correction: gone, keptIn: documents)
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     history: Self.history(isOpen: true, asked: Asked()))

        let said = try Self.pane(of: view)
        let sent = try #require(said.firstIndex(of: "Sent"))
        #expect(Array(said[sent...].prefix(3))
                    == ["Sent", "to booker@example.com", "No PDF kept, sent before this version"])
        let was = try #require(try Self.entry("Corrected invoice sent", in: presenter).was)
        let corrected = try #require(said.firstIndex(of: "Corrected invoice sent"))
        #expect(Array(said[corrected...].prefix(4))
                    == ["Corrected invoice sent", "to booker@example.com", was, Self.missing])
        #expect(!said.contains("Open PDF"))
        #expect(try Self.openPDFButtons(in: view).isEmpty)
    }

    @Test("a pressed Open PDF reads Opening and cannot be pressed again, and a press that was refused reads its sentence, each on that send alone")
    func apressIsShownWhereTheControlWas() throws {
        let documents = Documents()
        let presenter = try Self.corrected(first: try documents.keep("as first sent"),
                                           correction: try documents.keep("as corrected"), keptIn: documents)
        let corrected = try Self.entry("Corrected invoice sent", in: presenter)
        var presses = InvoiceHistory.PDFPresses()
        _ = presses.press(corrected.id)

        let opening = InvoiceScreenView(presenter: presenter, close: {},
                                        history: Self.history(isOpen: true, presses: presses, asked: Asked()))
        var said = try Self.pane(of: opening)
        var at = try #require(said.firstIndex(of: "Corrected invoice sent"))
        let was = try #require(corrected.was)
        #expect(Array(said[at...].prefix(4)) == ["Corrected invoice sent", "to booker@example.com", was, "Opening"])
        #expect(try Self.openPDFButtons(in: opening).count == 1, "the one button left is the other send's Open PDF: the send being opened carries no control")

        let changed = "The PDF kept for this message has changed since it was sent, so it is not the one the client got."
        presses.finish(corrected.id, refusal: changed)
        let asked = Asked()
        let refused = InvoiceScreenView(presenter: presenter, close: {},
                                        history: Self.history(isOpen: true, presses: presses, asked: asked))
        said = try Self.pane(of: refused)
        at = try #require(said.firstIndex(of: "Corrected invoice sent"))
        #expect(Array(said[at...].prefix(5))
                    == ["Corrected invoice sent", "to booker@example.com", was, changed, "Try again"],
                "a refused press left its send with no way back")
        #expect(try Self.openPDFButtons(in: refused).count == 1, "the refused send still carries Open PDF")
        let sent = try #require(said.firstIndex(of: "Sent"))
        #expect(Array(said[sent...].prefix(3)) == ["Sent", "to booker@example.com", "Open PDF"])

        // THE WAY BACK IS A CONTROL OF THE SAME KIND, and it asks for the same send.
        let again = try refused.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ViewType.Button.self)
            .filter { (try? $0.labelView().text().string()) == "Try again" }
        try #require(again.count == 1)
        #expect(try again[0].accessibilityLabel().string()
                    == "Try again to open the PDF, Corrected invoice sent, \(corrected.when)")
        try again[0].tap()
        #expect(asked.opened == [corrected.id])
        let word = try #require(try refused.inspect()
            .find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ActionWord.self).map { try $0.actualView() }.first { $0.word == "Try again" })
        #expect(word.treatment == .heldBack)
        #expect(word.style == .note)
    }

    @Test("why a kept PDF cannot be opened is set on the design's line, however long the reason")
    func whyAPDFCannotBeOpened() throws {
        let documents = Documents()
        let presenter = try Self.corrected(first: nil, correction: try documents.keep("as corrected"), keptIn: documents)
        let corrected = try Self.entry("Corrected invoice sent", in: presenter)
        let size = CGSize(width: 856, height: 1_000)
        func paneEnds(_ reason: String) throws -> CGFloat {
            var presses = InvoiceHistory.PDFPresses()
            _ = presses.press(corrected.id)
            presses.finish(corrected.id, refusal: reason)
            let view = InvoiceScreenView(presenter: presenter, close: {},
                                         history: Self.history(isOpen: true, presses: presses, asked: Asked()))
            let words = CGRect(x: size.width - 196, y: 60, width: 180, height: size.height - 64)
            return try #require(DesignLineTests.marks(in: words, of: view, size: size, by: 60).last).upperBound
        }
        let ten = try paneEnds(DesignLineTests.elevenLines) - paneEnds(DesignLineTests.oneWord)
        let designs = 10 * OvationType.pdfRefusal.pitch
        #expect(abs(ten - designs) <= 1, "ten more lines are \(ten) tall, and the design's \(designs)")
    }

    @Test("why the PDF that went cannot be opened, said in the band over an invoice found without its charges, is set as the history sets it",
          arguments: [true, false])
    func whyThePDFThatWentCannotBeOpened(pressed: Bool) throws {
        let context = try Self.context()
        let invoice = Self.sent(context)
        let answer = UnsentAnswer(.invoice, clearing: SendAttempt(
            destination: ["booker@example.com"], copied: [], wasRedirected: false, renderSHA256: "a", startedAt: .now, document: nil))
        answer.foundAt = .now
        context.insert(answer)
        answer.invoice = invoice
        let found = try #require(Self.present(invoice).foundWithoutItsCharges)
        func bandIsTall(_ reason: String) -> CGFloat {
            NSHostingController(rootView: FoundWithoutItsChargesBand(
                found: found, pdf: pressed ? .couldNotOpen(reason) : .refused(reason), open: nil))
                .sizeThatFits(in: CGSize(width: 856, height: 2_000)).height
        }
        let ten = bandIsTall(DesignLineTests.elevenLines) - bandIsTall(DesignLineTests.oneWord)
        let designs = 10 * OvationType.pdfRefusal.pitch
        #expect(abs(ten - designs) <= 1, "ten more lines are \(ten) tall, and the design's \(designs)")
    }

    @Test("an invoice line with its venue under it is as tall as the two lines the design draws")
    func alineWithItsVenue() throws {
        let context = try Self.context()
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: Self.today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: Self.today)
        context.insert(invoice)
        for name in ["Autumn Evensong", "Winter Evensong", "Spring Evensong"] {
            invoice.add(Shoot(name: name, when: .dayOnly(Self.today), venue: "St Anne's"))
        }
        let presenter = Self.present(invoice)
        try #require(presenter.lines.filter { !$0.beneath.isEmpty }.count == 3)
        let size = CGSize(width: 856, height: 700)
        let betweenTheWordsAndTheHours = CGRect(x: 538, y: 100, width: 10, height: 390)
        let rules = try DesignLineTests.marks(in: betweenTheWordsAndTheHours,
                                              of: InvoiceScreenView(presenter: presenter, close: {}), size: size, by: 3)
        let rows = zip(rules.dropFirst(), rules).map { $0.upperBound - $1.upperBound }
        let designs = OvationType.line.pitch + 1 + OvationType.lineBeneath.pitch + 16 + InvoiceScreenView.Column.rule
        #expect(rows.filter { abs($0 - designs) <= 0.5 }.count == 3,
                "the rules stand \(rows) apart, and three lines of the design's \(designs) were drawn")
    }

    @Test("with nothing to open a file with, Open PDF is drawn and cannot be pressed")
    func nothingToOpenWith() throws {
        let documents = Documents()
        let presenter = try Self.corrected(first: try documents.keep("as first sent"),
                                           correction: try documents.keep("as corrected"), keptIn: documents)
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     history: Self.history(isOpen: true, opens: false, asked: Asked()))

        #expect(try Self.pane(of: view).filter { $0 == "Open PDF" }.count == 2)
        #expect(try Self.openPDFButtons(in: view).isEmpty)
    }

    /// Each entry is one element to VoiceOver, said as one sentence, and a button
    /// inside such an element can be neither reached nor pressed.
    @Test("each Open PDF is its own button to VoiceOver, saying which send it opens, and a sentence in its place is said with its entry")
    func openPDFIsReachable() throws {
        let documents = Documents()
        let gone = try documents.keep("as corrected")
        try FileManager.default.removeItem(at: try #require(documents.store.url(for: gone)))
        let presenter = try Self.corrected(first: try documents.keep("as first sent"), correction: gone,
                                           keptIn: documents)
        let view = InvoiceScreenView(presenter: presenter, close: {},
                                     history: Self.history(isOpen: true, asked: Asked()))
        let sent = try Self.entry("Sent", in: presenter)
        let corrected = try Self.entry("Corrected invoice sent", in: presenter)

        let button = try #require(try Self.openPDFButtons(in: view).first)
        #expect(try button.accessibilityLabel().string() == "Open PDF, Sent, \(sent.when)")
        let entries = try view.inspect().findAll(where: { node in
            ((try? node.accessibilityLabel().string()) ?? "").hasPrefix("\(sent.when), Sent")
        })
        try #require(!entries.isEmpty, "the entry is not said as one element, so nothing was judged")
        #expect(entries.allSatisfy { $0.findAll(ViewType.Button.self).isEmpty },
                "the entry's one combined element swallows Open PDF")

        let spoken = try view.inspect().findAll(where: { (try? $0.accessibilityLabel().string()) != nil })
            .compactMap { try? $0.accessibilityLabel().string() }
        let was = try #require(corrected.was)
        #expect(spoken.contains("\(corrected.when), Corrected invoice sent, to booker@example.com, \(was), \(Self.missing)"))
    }
}
