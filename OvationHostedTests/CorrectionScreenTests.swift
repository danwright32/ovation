import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#951, PRD 11a to 11e. Correcting a sent invoice, driven the way Dan drives
/// it: the invoice opened from its row, Edit and resend pressed in the Edit menu,
/// and the correction changed on the invoice's own screen, against a real store
/// with the real writer.
///
/// IT STARTS AT `RootView`, for the reason `WritersReachTheScreenTests` gives: the
/// writer travels from the app through `RootView` and `ShellView` as a closure, nil
/// is legitimate at every layer, and a layer that forgets it draws exactly the
/// screen of a launch that cannot write.
///
/// THE FIGURES ARE THE SETTLED DESIGN'S OWN (`docs/design/settled/edit-and-resend.html`).
/// What the screen is told to draw, as values, is
/// `OvationTests/CorrectionScreenPresenterTests.swift`; this holds that the values
/// reach the screen and that pressing its words does what they say.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CorrectionScreenTests {

    private static let noon = Date(timeIntervalSince1970: 1_791_302_400)  // 6 Oct 2026
    static let today = BusinessDate.stamping(noon)

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// What the writers were asked for.
    @MainActor
    final class Heard {
        var changes: [CorrectionChange] = []
    }

    /// Invoice 1042 in a store that lives as long as the test.
    struct World {
        let container: ModelContainer
        let invoice: Invoice
        let prints: ServiceType
        var id: PersistentIdentifier { invoice.persistentModelID }

        func stored() throws -> Invoice {
            let wanted = id
            return try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == wanted })
        }

        func corrections() throws -> [InvoiceCorrection] {
            try ModelContext(container).fetch(FetchDescriptor<InvoiceCorrection>())
        }

        @MainActor
        func make(_ change: CorrectionChange) async throws {
            try await InvoiceCorrector(modelContainer: container)
                .make(change, on: id, day: CorrectionScreenTests.today)
        }
    }

    /// - Parameter year: the year the invoice is dated, sent and paid in.
    /// - Parameter paid: whether the check for the whole of it was recorded.
    /// - Parameter editing: whether the last written line is one hour of Editing at
    ///   75.00, charged by its own hours, in place of Album design (D21).
    /// - Parameter matinee: whether the invoice also covers the next day's matinee,
    ///   2:00 to 4:00 PM (D23 to D26).
    static func world(year: Int = 2026, paid: Bool = true, editing: Bool = false,
                      matinee: Bool = false, venue: String = "Cedar Hill Arts Center") throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("office@cedarhillyo.example")
        context.insert(client)
        let prints = ServiceType(name: "Framed prints", role: .ordinary, defaultUnitAmount: Money(dollars: 90))
        context.insert(prints)
        let shot = try day("\(year)-08-29")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = try day("\(year)-09-12")
        invoice.number = 1_042
        context.insert(invoice)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(shot), venue: venue)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("20:30")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        if matinee {
            let next = Shoot(name: "Side by Side matinee", when: .dayOnly(try day("\(year)-08-30")),
                             venue: venue)
            next.shotFrom = ClockTime("14:00")
            next.shotUntil = ClockTime("16:00")
            invoice.add(next)
            invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                        describedAs: "Matinee photography", for: next))
        }
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        invoice.add(editing
            ? LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 75), describedAs: "Editing")
            : LineItem.flat(Money(dollars: 75), describedAs: "Album design"))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: try day("\(year)-09-12").instant))
        if paid {
            let received = try day("\(year)-09-26")
            let payment = Payment(client: client, amount: invoice.total.fixturePrice, method: .check,
                                  receivedOn: received)
            _ = payment.markCleared(on: try day("\(year)-10-02"))
            context.insert(payment)
            let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: invoice.total.fixturePrice,
                                               allocatedOn: received, source: .recordedWithThePayment)
            context.insert(allocation)
            payment.allocations.append(allocation)
            invoice.allocations.append(allocation)
        }
        try context.save()
        return World(container: container, invoice: invoice, prints: prints)
    }

    /// A reviewer that opens no sheet: its sender is unavailable, so it only refuses.
    private static func reviewer(_ world: World, _ heard: Heard) -> InvoiceReviewer {
        let noon = Self.noon
        return InvoiceReviewer(container: world.container, footer: { .fixed }, launch: { .beforeAnyFixture },
                        foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                        makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                        loadSignature: HostedSignatures.loads,
                        documentsRoot: nil, clock: { noon })
    }

    /// The window the app builds, reading each screen from the store afresh as the
    /// app's own source does, with the real corrector given or absent.
    ///
    /// - Parameter refusingShootDays: where given, a shoot's day is refused with this
    ///   sentence in place of being written. The corrector's own rules refuse no day
    ///   that leaves the correction open to change, and a race that would is not one
    ///   a test can hold still.
    /// - Parameter holdingDueDates: where given, a due date is held unanswered until
    ///   the case answers it, and nothing is written.
    /// - Parameter refusingLines: where given, a change to a written line from its
    ///   panel is refused with this sentence in place of being written.
    /// - Parameter holdingLines: where given, a change to a written line from its
    ///   panel is held unanswered until the case answers it, and nothing is written.
    /// - Parameter applies: whether an accepted correction's charges can be put on
    ///   from the screen, through the app's own call, at noon.
    private static func window(_ world: World, heard: Heard, edits: InvoiceEditCommand,
                               writes: Bool = true, reviews: Bool = false,
                               payments: Bool = false, applies: Bool = false,
                               refusingShootDays: String? = nil,
                               holdingDueDates: WritersReachTheScreenTests.HeldAnswers? = nil,
                               refusingLines: String? = nil,
                               holdingLines: WritersReachTheScreenTests.HeldAnswers? = nil,
                               foundInGmailAt: Date? = nil) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let roster = RosterPresenter(clients: [blocking], write: { _, _ in })
        let container = world.container
        return RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: roster,
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [world.invoice], heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            openInvoice: { id in
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                let types = (try? reader.fetch(FetchDescriptor<ServiceType>())) ?? []
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                              today: today, serviceTypes: types, documentsRoot: nil,
                                              firstSendFacts: .init(numbersShared: [], correctionFoundNotRecorded: foundInGmailAt.map { FoundSend(at: $0) },
                                                                    firstSendsAreLookedFor: false))
            },
            writePayment: payments ? { _, _ in nil } : nil,
            writeCleared: payments ? { _ in nil } : nil,
            writeCancellation: { invoice, choice in
                await CancelInvoice.run(choice, on: invoice, container: container, now: noon)
            },
            writeCorrection: writes ? { invoice, change in
                heard.changes.append(change)
                if case .shootDay = change, let refusingShootDays { return refusingShootDays }
                if case .dueDate = change, let holdingDueDates { return await holdingDueDates.hold() }
                switch change {
                case .line, .hourlyLine, .removeLine:
                    if let refusingLines { return refusingLines }
                    if let holdingLines { return await holdingLines.hold() }
                default: break
                }
                return await CorrectInvoice.run(change, on: invoice, container: container, now: noon)
            } : nil,
            applyAccepted: applies ? { invoice in
                await AcceptedCorrections.apply(invoice, over: container, problems: store, now: noon)
            } : nil,
            edits: edits,
            reviewer: reviews ? reviewer(world, heard) : nil)
    }

    private static func shell(of root: RootView) throws -> ShellView {
        try root.inspect().find(ShellView.self).actualView()
    }

    /// Opens the invoice from its row, as Dan does.
    private static func open(_ world: World, in shell: ShellView) async throws {
        let id = world.id
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self).actualView()
            let open = try #require(list.open, "the list was given no way to open a row")
            open(id)
        }
    }

    /// What is on screen now, read again each time because the shell rebuilds the
    /// screen after every write.
    @MainActor
    final class Seen {
        var isOpen = false
        var presenter: InvoiceScreenPresenter?
        var band: String?
        var buttons: [String] = []
        var texts: [String] = []
        var asking: AskingPanelContent?
        var linePanel: CorrectionLinePanel?
        var datePanel: AnotherDatePanel?
        var correcting: InvoiceScreenView.CorrectionControls?
        /// Whether the shell holds the payment sheet open, or nil where this
        /// window records no payments.
        var payingIsOpen: Bool?
    }

    private typealias Hosted = InspectableView<ViewType.View<InvoiceScreenView>>

    /// One step against the invoice screen AS IT IS HOSTED. The shell's own tree
    /// builds the screen again from nothing, so a panel the screen opened, or a row
    /// it is adding, is only ever there through the screen's own inspection.
    private static func onScreen(_ shell: ShellView, _ body: @escaping (Hosted) throws -> Void) async throws {
        try await shell.screenInspection.inspect { view in try body(view) }
    }

    private static func look(at shell: ShellView) async throws -> Seen {
        let seen = Seen()
        try await shell.inspection.inspect { view in
            seen.isOpen = (try? view.find(InvoiceScreenView.self)) != nil
        }
        guard seen.isOpen else { return seen }
        try await onScreen(shell) { screen in
            let actual = try screen.actualView()
            seen.presenter = actual.presenter
            seen.correcting = actual.correcting
            seen.payingIsOpen = actual.payment?.isOpen
            seen.band = try? screen
                .find(viewWithAccessibilityIdentifier: InvoiceScreenView.correctionBandID)
                .find(ViewType.Text.self).string()
            seen.buttons = screen.findAll(ViewType.Button.self)
                .compactMap { try? $0.labelView().text().string() }
            seen.texts = screen.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            seen.asking = try? screen.find(AskingPanel.self).actualView().content
            seen.linePanel = try? screen.find(CorrectionLinePanel.self).actualView()
            seen.datePanel = try? screen.find(AnotherDatePanel.self).actualView()
        }
        return seen
    }

    /// Waits, at a bound in time, for what a press starts in a task of its own.
    private static func wait(in shell: ShellView, until done: (Seen) -> Bool) async throws -> Seen {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var seen = try await look(at: shell)
        while !done(seen), clock.now < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
            seen = try await look(at: shell)
        }
        return seen
    }

    private static func press(_ word: String, in shell: ShellView) async throws {
        try await onScreen(shell) { view in try view.find(button: word).tap() }
    }

    /// Presses the control VoiceOver reads as `spoken`.
    private static func press(spoken: String, in shell: ShellView) async throws {
        try await onScreen(shell) { view in
            try view.find(viewWithAccessibilityLabel: spoken).button().tap()
        }
    }

    /// The window on screen with the invoice open and Edit and resend pressed.
    private static func correcting(_ world: World, heard: Heard, edits: InvoiceEditCommand,
                                   reviews: Bool = false,
                                   refusingShootDays: String? = nil,
                                   holdingDueDates: WritersReachTheScreenTests.HeldAnswers? = nil,
                                   refusingLines: String? = nil,
                                   holdingLines: WritersReachTheScreenTests.HeldAnswers? = nil) async throws -> ShellView {
        let shell = try shell(of: window(world, heard: heard, edits: edits, reviews: reviews,
                                         refusingShootDays: refusingShootDays,
                                         holdingDueDates: holdingDueDates,
                                         refusingLines: refusingLines, holdingLines: holdingLines))
        ViewHosting.host(view: shell)
        try await startCorrecting(world, edits: edits, in: shell)
        return shell
    }

    /// Opens the invoice in `shell`, hosted however the case hosts it, and presses
    /// Edit and resend.
    private static func startCorrecting(_ world: World, edits: InvoiceEditCommand,
                                        in shell: ShellView) async throws {
        try await open(world, in: shell)
        #expect(InvoiceEditCommand.offersToEditAndResend(edits.open),
                "the menu was not told a sent invoice is open, so it draws no Edit and resend")
        let ask = try #require(edits.editAndResend, "the menu was given nothing to run for Edit and resend")
        ask(world.id)
        _ = try await wait(in: shell) { $0.presenter?.correction != nil }
    }

    // MARK: a real Escape closes each panel (ovation#1011)

    /// The window on screen in a real window, with the correction open, so a key
    /// pressed in it reaches the panels the way Dan's does. Closed when the case ends.
    private static func correctingInAWindow(_ world: World, heard: Heard) async throws -> (ShellView, NSWindow) {
        let edits = InvoiceEditCommand()
        let shell = try shell(of: window(world, heard: heard, edits: edits))
        let window = RealClick.host(shell, size: CGSize(width: 1180, height: 820))
        try await startCorrecting(world, edits: edits, in: shell)
        return (shell, window)
    }

    @Test("a real Escape closes a line's panel as Cancel does, and changes nothing")
    func aRealEscapeClosesTheLinePanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let (shell, window) = try await Self.correctingInAWindow(world, heard: heard)
        try await Self.press(spoken: "Change Gallery prints", in: shell)
        let opened = try await Self.wait(in: shell) { $0.linePanel != nil }
        try #require(opened.linePanel != nil, "Change opened no panel, so Escape has nothing to close")

        #expect(RealKey.escape(in: window) != .notSent)

        let closed = try await Self.wait(in: shell) { $0.linePanel == nil }
        #expect(closed.linePanel == nil, "a real Escape did not close the line's panel")
        #expect(closed.presenter?.lines.map(\.amount) == ["375.00", "60.00", "75.00"])
        #expect(heard.changes == [.open])
    }

    @Test("a real Escape closes When the shoot was as Cancel does, and moves nothing")
    func aRealEscapeClosesTheShootDayPanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let (shell, window) = try await Self.correctingInAWindow(world, heard: heard)
        try await Self.press(spoken: "Change the date of Side by Side concert", in: shell)
        let opened = try await Self.wait(in: shell) { $0.datePanel != nil }
        try #require(opened.datePanel != nil, "Change opened no panel, so Escape has nothing to close")

        #expect(RealKey.escape(in: window) != .notSent)

        let closed = try await Self.wait(in: shell) { $0.datePanel == nil }
        #expect(closed.datePanel == nil, "a real Escape did not close When the shoot was")
        #expect(closed.presenter?.shoot == "Side by Side concert, 29 Aug 2026")
        #expect(heard.changes == [.open])
    }

    @Test("a real Escape on Discard the correction keeps editing, as Keep editing does")
    func aRealEscapeKeepsTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let (shell, window) = try await Self.correctingInAWindow(world, heard: heard)
        try await Self.press("Discard correction", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        try #require(asked.asking != nil, "Discard correction asked nothing, so Escape has nothing to close")

        #expect(RealKey.escape(in: window) != .notSent)

        let kept = try await Self.wait(in: shell) { $0.asking == nil }
        #expect(kept.asking == nil, "a real Escape did not close the question")
        #expect(kept.presenter?.correction != nil, "a real Escape discarded the correction")
        #expect(try world.corrections().count == 1)
        #expect(heard.changes == [.open])
    }

    // MARK: D2: Edit and resend

    @Test("Edit and resend opens the correction on the invoice's own screen, and pressing it again opens the same one")
    func editAndResendTwiceIsOneCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try await Self.correcting(world, heard: heard, edits: edits)
        defer { ViewHosting.expel() }

        let first = try await Self.look(at: shell)
        #expect(first.band
                    == "Correction to invoice 1042, not sent. The client has the version sent 12 Sep, for 555.26.")
        #expect(first.buttons.contains("Discard correction"))
        #expect(!first.buttons.contains("Send a copy"), "the foot still offers the sent invoice's own second word")
        #expect(try world.corrections().count == 1)

        let again = try #require(edits.editAndResend)
        again(world.id)
        _ = try await Self.wait(in: shell) { _ in heard.changes.count == 2 }

        #expect(heard.changes == [.open, .open])
        #expect(try world.corrections().count == 1, "a second press opened a second correction")
        #expect(try await Self.look(at: shell).presenter?.correction != nil)
    }

    @Test("Edit and resend in the foot opens the correction the Edit menu's entry opens, and the foot then offers neither it nor Cancel this invoice")
    func theFootsEditAndResendOpensTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try Self.shell(of: Self.window(world, heard: heard, edits: InvoiceEditCommand()))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)

        try await Self.press("Edit and resend", in: shell)
        let first = try await Self.wait(in: shell) { $0.presenter?.correction != nil }
        #expect(first.band
                    == "Correction to invoice 1042, not sent. The client has the version sent 12 Sep, for 555.26.")
        #expect(heard.changes == [.open])
        #expect(try world.corrections().count == 1)
        #expect(!first.buttons.contains("Edit and resend"))
        #expect(!first.buttons.contains("Cancel this invoice"))
        #expect(first.buttons.contains("Discard correction"), "the correction's foot is not drawn, so this tests nothing")
    }

    @Test("the correction's foot offers Discard correction and no Review, since nothing can send a correction yet")
    func theFootOffersOnlyDiscardCorrection() async throws {
        let world = try Self.world()
        let shell = try await Self.correcting(world, heard: Heard(), edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        let seen = try await Self.look(at: shell)

        #expect(seen.buttons.contains("Discard correction"))
        #expect(!seen.buttons.contains("Review"), "Review is drawn with nothing behind it")
    }

    @Test("Edit and resend closes the payment sheet it covers, so the sheet is not held open unseen and does not come back after Discard")
    func editAndResendClosesThePaymentSheet() async throws {
        let world = try Self.world(paid: false)
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, heard: Heard(), edits: edits, payments: true))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)
        try await Self.press("Record a payment", in: shell)
        let paying = try await Self.wait(in: shell) { $0.payingIsOpen == true }
        #expect(paying.payingIsOpen == true, "the payment sheet did not open, so this case tests nothing")

        let ask = try #require(edits.editAndResend, "the menu was given nothing to run for Edit and resend")
        ask(world.id)
        let correcting = try await Self.wait(in: shell) { $0.presenter?.correction != nil }

        #expect(correcting.presenter?.correction != nil)
        #expect(correcting.payingIsOpen == false, "the sheet is hidden by the correction and still held open")

        try await Self.press("Discard correction", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Discard it").tap()
        }
        let gone = try await Self.wait(in: shell) { $0.presenter?.correction == nil }

        #expect(gone.presenter?.correction == nil)
        #expect(gone.payingIsOpen == false, "the payment sheet came back once the correction was discarded")
    }

    @Test("with no correction writer the menu is given nothing to run, and a waiting correction is drawn with nothing to press")
    func noWriterNoCorrecting() async throws {
        let world = try Self.world()
        try await world.make(.open)
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, heard: Heard(), edits: edits, writes: false))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)

        let seen = try await Self.look(at: shell)

        #expect(edits.editAndResend == nil)
        #expect(seen.band != nil, "the screen stopped saying a correction waits")
        #expect(seen.correcting == nil)
        #expect(!seen.buttons.contains("Change"))
        #expect(!seen.buttons.contains("Discard correction"))
        #expect(!seen.buttons.contains("Review"))
        #expect(!seen.buttons.contains(InvoiceListPresenter.Action.addALine))
    }

    // MARK: D6, D7 and D8: changing it in place

    @Test("Change on a written line opens its panel, and Save changes the correction and never the sent invoice")
    func aLineIsChangedOnTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        #expect(try await Self.look(at: shell).buttons.filter { $0 == "Change" }.count == 3,
                "one for the shoot's date and one for each written line")

        try await Self.press(spoken: "Change Gallery prints", in: shell)
        let opened = try await Self.wait(in: shell) { $0.linePanel != nil }
        let panel = try #require(opened.linePanel, "Change opened no panel")
        #expect(panel.line.name == "Gallery prints")
        #expect(panel.line.amount == "60.00")
        #expect(opened.texts.contains("Change Gallery prints"))
        #expect(["Remove the line", "Cancel", "Save"].allSatisfy(opened.buttons.contains))

        panel.save(nil, .amount(Money(dollars: 80)))
        let saved = try await Self.wait(in: shell) { $0.presenter?.lines.map(\.amount).contains("80.00") == true }

        #expect(saved.linePanel == nil, "the panel stayed open after it saved")
        #expect(saved.presenter?.lines.map(\.amount) == ["375.00", "80.00", "75.00"])
        #expect(saved.presenter?.money.last?.label == "Owed once sent")
        let stored = try world.stored()
        #expect(PDFText.amount(stored.total.fixturePrice) == "555.26", "the sent invoice was changed")
        #expect(stored.orderedLineItems.map(\.unitAmount) == [Money(dollars: 250), Money(dollars: 60), Money(dollars: 75)])
    }

    @Test("Remove the line takes the line off the correction and leaves it on the sent invoice")
    func aLineIsRemovedFromTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change Album design", in: shell)
        let panel = try #require(try await Self.wait(in: shell) { $0.linePanel != nil }.linePanel)
        panel.remove()
        let removed = try await Self.wait(in: shell) { $0.presenter?.lines.count == 2 }

        #expect(removed.presenter?.lines.map(\.describes) == ["Side by Side concert", "Gallery prints"])
        #expect(removed.linePanel == nil)
        #expect(try world.stored().lineItems.count == 3, "the sent invoice lost a line")
    }

    // MARK: a line charged by its own hours (ovation#995)

    @Test("Change on a line charged by its own hours opens on its hours, and new hours land on the correction with the amount they make")
    func anHourlyLineIsChangedByItsHours() async throws {
        let world = try Self.world(editing: true)
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change Editing", in: shell)
        let opened = try await Self.wait(in: shell) { $0.linePanel != nil }
        let panel = try #require(opened.linePanel, "Change on Editing opened no panel")
        #expect(panel.line.hourly == .init(hours: "1", rate: "75.00"))
        #expect(opened.texts.contains("Change Editing"))
        #expect(opened.texts.contains("Amount 75.00"))
        #expect(["Remove the line", "Cancel", "Save"].allSatisfy(opened.buttons.contains))

        panel.save(nil, .hours(Hours(whole: 3), rate: Money(dollars: 75)))
        let saved = try await Self.wait(in: shell) { $0.presenter?.lines.map(\.amount).contains("225.00") == true }

        #expect(saved.linePanel == nil, "the panel stayed open after it saved")
        let editing = try #require(saved.presenter?.lines.first { $0.describes == "Editing" })
        #expect(editing.amount == "225.00")
        #expect(editing.changes?.hourly == .init(hours: "3", rate: "75.00"))
        let stored = try world.stored()
        #expect(stored.orderedLineItems.last?.hours == Hours(whole: 1), "the sent invoice was changed")
        #expect(stored.orderedLineItems.last?.unitAmount == Money(dollars: 75), "the sent invoice was changed")
    }

    // MARK: removing a shoot (ovation#992)

    @Test("each shoot of a correction with several carries Remove, which asks first naming its line and the total, and Keep it keeps it")
    func removeAsksFirst() async throws {
        let world = try Self.world(matinee: true)
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        #expect(asked.asking == AskingPanelContent(
            title: "Remove Side by Side matinee, 30 Aug 2026?",
            says: "Its line, 2 hours for 500.00, comes off the correction, and the total becomes 555.26.",
            actions: [.init(id: "keep", word: "Keep it", look: .quiet),
                      .init(id: "removeShoot", word: "Remove the shoot", look: .destructive)]))
        #expect(heard.changes == [.open], "asking removed something")

        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Keep it").tap()
        }
        let kept = try await Self.wait(in: shell) { $0.asking == nil }
        #expect(kept.presenter?.shoots.count == 2)
        #expect(try world.corrections().first?.charges.shoots.count == 2)
    }

    @Test("Remove the shoot takes the shoot and its line off the correction, and the sent invoice keeps both")
    func removeTheShootTakesItsLine() async throws {
        let world = try Self.world(matinee: true)
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Remove the shoot").tap()
        }
        let gone = try await Self.wait(in: shell) { $0.presenter?.shoots.count == 1 }

        #expect(gone.asking == nil)
        #expect(gone.presenter?.shoots.map(\.name) == ["Side by Side concert"])
        #expect(gone.presenter?.lines.map(\.describes) == ["Side by Side concert", "Gallery prints", "Album design"])
        #expect(gone.presenter?.shoot == "Side by Side concert, 29 Aug 2026")
        #expect(gone.presenter?.money.first { $0.label == "Total" }?.value == "555.26")
        #expect(!gone.buttons.contains("Remove"), "the last shoot still offers Remove")
        let held = try #require(try world.corrections().first).charges
        #expect(held.shoots.count == 1)
        #expect(held.lines.count == 3)
        let stored = try world.stored()
        #expect(stored.shoots.count == 2, "the sent invoice lost a shoot")
        #expect(stored.lineItems.count == 4, "the sent invoice lost a line")
    }

    @Test("a correction with one shoot draws no Remove")
    func theOnlyShootHasNoRemove() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        let seen = try await Self.look(at: shell)
        #expect(seen.presenter?.correction != nil)
        #expect(!seen.buttons.contains("Remove"))
    }

    @Test("a line's type is changed in its panel, to a type the store holds")
    func aLineIsChargedAsAnotherType() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change Gallery prints", in: shell)
        let panel = try #require(try await Self.wait(in: shell) { $0.linePanel != nil }.linePanel)
        #expect(panel.types.map(\.name).contains("Framed prints"), "the panel was not given the store's types")
        panel.save(world.prints.persistentModelID, .amount(Money(dollars: 60)))
        let saved = try await Self.wait(in: shell) {
            $0.presenter?.lines.map(\.describes).contains("Framed prints") == true
        }

        #expect(saved.presenter?.lines.map(\.describes) == ["Side by Side concert", "Framed prints", "Album design"])
        #expect(saved.presenter?.lines.map(\.amount) == ["375.00", "60.00", "75.00"],
                "choosing a type changed the amount that was typed")
        #expect(try world.stored().orderedLineItems.map(\.summary).contains("Gallery prints"))
    }

    @Test("the end time typed in the head lands on the correction, with the totals it produces")
    func theEndTimeLandsOnTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        let nine = try #require(ClockTime("21:00"))

        try await shell.inspection.inspect { view in
            let fields = try view.find(InvoiceScreenView.self).findAll(TimeDigitsField.self)
            let end = try #require(fields.last, "the times are not fields on a correction that may change")
            try end.actualView().change(nine)
        }
        let timed = try await Self.wait(in: shell) { $0.presenter?.shoots.first?.end == nine }

        #expect(timed.presenter?.lines.map(\.amount) == ["500.00", "60.00", "75.00"])
        #expect(timed.presenter?.money.map(\.value) == ["635.00", "56.36", "691.36", "-555.26", "136.10"])
        let stored = try world.stored()
        #expect(stored.orderedShoots.first?.shotUntil == ClockTime("20:30"), "the sent invoice's time moved")
        #expect(stored.amountDue == .priced(.zero))
    }

    @Test("Change beside the shoot opens When the shoot was, and Save moves the correction's shoot")
    func theShootDayLandsOnTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change the date of Side by Side concert", in: shell)
        let opened = try await Self.wait(in: shell) { $0.datePanel != nil }
        let panel = try #require(opened.datePanel, "Change opened no panel")
        #expect(opened.texts.contains("When the shoot was"))
        #expect(opened.texts.contains("Shoot date"))
        #expect(panel.due == "29 Aug 2026")

        // As the panel's own Save does once it has read the date (DueDateControlTests
        // holds that): it hands the day over and leaves closing to the answer.
        panel.save(try Self.day("2026-09-05"))
        let moved = try await Self.wait(in: shell) {
            $0.presenter?.shoot == "Side by Side concert, 5 Sep 2026" && $0.datePanel == nil
        }

        #expect(moved.presenter?.shoot == "Side by Side concert, 5 Sep 2026")
        #expect(moved.presenter?.issued == "5 Sep 2026")
        #expect(moved.datePanel == nil, "a shoot day the corrector accepted left its panel open")
        #expect(try world.stored().invoiceDate?.dayKey == "2026-08-29", "the sent invoice was redated")
    }

    @Test("a term chosen at the foot and a line added beneath the table both land on the correction")
    func theDueDateAndANewLineLandOnTheCorrection() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        let later = try Self.day("2026-09-28")
        let prints = world.prints.persistentModelID

        try await shell.inspection.inspect { view in
            let due = try view.find(DueDateControl.self).actualView()
            let save = try #require(due.save, "the due date is not a control on a correction that may change")
            save(later)
        }
        _ = try await Self.wait(in: shell) { $0.presenter?.due == "28 Sep 2026" }
        #expect(try await Self.look(at: shell).buttons.contains(InvoiceListPresenter.Action.addALine))
        try await Self.press(InvoiceListPresenter.Action.addALine, in: shell)
        try await Self.onScreen(shell) { view in
            try view.find(AddingLineRow.self).find(ViewType.Button.self).tap()
        }
        try await Self.onScreen(shell) { view in
            let row = try view.find(AddingLineRow.self).actualView()
            let choice = try #require(row.types.first { $0.says == "Framed prints" })
            row.choose(choice)
        }
        try await Self.onScreen(shell) { view in
            try view.find(AddingLineRow.self).actualView().commit()
        }
        let added = try await Self.wait(in: shell) { $0.presenter?.lines.count == 4 }

        #expect(added.presenter?.lines.last?.describes == "Framed prints")
        #expect(added.presenter?.lines.last?.amount == "90.00")
        #expect(heard.changes == [.open, .dueDate(later), .addLine(type: prints, price: .amount(Money(dollars: 90)))])
        let stored = try world.stored()
        #expect(stored.dueDate?.dayKey == "2026-09-12")
        #expect(stored.lineItems.count == 3)
    }

    // MARK: a date and what the corrector answers (ovation#994)

    /// Chooses Another date from the due date's list, as the list's last entry does.
    private static func askAnotherDate(in shell: ShellView) async throws {
        try await onScreen(shell) { view in
            let ask = try #require(try view.find(DueDateControl.self).actualView().askAnotherDate,
                                   "the correction offers no Another date")
            ask()
        }
    }

    /// How often the screen is drawing `sentence`, a panel floating over it included.
    private static func times(_ sentence: String, isSaidIn seen: Seen) -> Int {
        seen.texts.filter { $0 == sentence }.count
    }

    /// A correction's due date is typed into the invoice's own panel and answered by
    /// the corrector, so the panel has to hear the corrector's answer too.
    ///
    /// THE SHOOT MOVES UNDERNEATH THE SCREEN, as a second window's change would move
    /// it, and the invoice's date with it, past the due date the field is holding.
    /// So the panel's own Save hands over a date the corrector refuses while the
    /// correction can still be changed.
    @Test("a due date the corrector refuses leaves Another date open, with the refusal said in it and nowhere else")
    func aRefusedDueDateStaysInThePanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        let refusal = InvoiceDueDateRefusal.beforeTheInvoiceDate.sentence

        try await Self.askAnotherDate(in: shell)
        let open = try await Self.wait(in: shell) { $0.datePanel != nil }
        try #require(open.datePanel?.due == "12 Sep 2026", "Another date opened no panel holding the due date")
        let shoot = try #require(open.presenter?.correction?.shootDays.first?.shoot)
        try await world.make(.shootDay(shoot: shoot, try Self.day("2026-10-01")))
        try await Self.onScreen(shell) { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        let refused = try await Self.wait(in: shell) { $0.datePanel?.refused == refusal }

        #expect(heard.changes == [.open, .dueDate(try Self.day("2026-09-12"))])
        #expect(refused.presenter?.issued == "1 Oct 2026",
                "the screen never read the moved shoot, so the refusal below is not the corrector's")
        #expect(refused.datePanel != nil, "a refused date closed the panel as though it was saved")
        #expect(refused.datePanel?.refused == refusal)
        #expect(Self.times(refusal, isSaidIn: refused) == 1)
    }

    @Test("a second Save on a correction while the first due date is with the corrector asks the corrector once")
    func asecondSaveOnACorrectionIsIgnored() async throws {
        let world = try Self.world()
        let heard = Heard()
        let dates = WritersReachTheScreenTests.HeldAnswers()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(),
                                              holdingDueDates: dates)
        defer { ViewHosting.expel() }
        let due = try Self.day("2026-09-12")

        try await Self.askAnotherDate(in: shell)
        try await Self.onScreen(shell) { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        await dates.arrived()
        try await Self.onScreen(shell) { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        #expect(try await Self.look(at: shell).datePanel != nil)
        #expect(heard.changes == [.open, .dueDate(due)], "a second press asked the corrector again")

        dates.answer()
        let saved = try await Self.wait(in: shell) { $0.datePanel == nil }
        #expect(saved.datePanel == nil, "the one answer did not close the panel")
        #expect(heard.changes == [.open, .dueDate(due)], "a second press asked the corrector again")
    }

    @Test("a time the corrector accepts clears the refusal of a shoot day the head was saying")
    func anAcceptedTimeClearsAShootDaysRefusal() async throws {
        let world = try Self.world()
        let refusal = InvoiceChargesRefusal.noSuchShoot.sentence
        let shell = try await Self.correcting(world, heard: Heard(), edits: InvoiceEditCommand(),
                                              refusingShootDays: refusal)
        defer { ViewHosting.expel() }
        let before = try await Self.look(at: shell)
        let change = try #require(before.correcting?.change)
        let shoot = try #require(before.presenter?.correction?.shootDays.first?.shoot)
        let nine = try #require(ClockTime("21:00"))

        // With no panel open, as a refusal that outlives its panel is held.
        change(.shootDay(shoot: shoot, try Self.day("2026-09-05")))
        let said = try await Self.wait(in: shell) { Self.times(refusal, isSaidIn: $0) == 1 }
        try #require(Self.times(refusal, isSaidIn: said) == 1, "the refusal never reached the head")

        change(.endTime(shoot: shoot, nine))
        let timed = try await Self.wait(in: shell) {
            $0.presenter?.shoots.first?.end == nine && Self.times(refusal, isSaidIn: $0) == 0
        }

        #expect(timed.presenter?.shoots.first?.end == nine)
        #expect(Self.times(refusal, isSaidIn: timed) == 0, "the head still says a refusal older than its last write")
    }

    @Test("a shoot day the corrector accepts clears the refusal of a time the head was saying")
    func anAcceptedShootDayClearsATimesRefusal() async throws {
        let world = try Self.world()
        let refusal = ShootTimesRefusal.noSuchShoot.sentence
        let shell = try await Self.correcting(world, heard: Heard(), edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        let before = try await Self.look(at: shell)
        let change = try #require(before.correcting?.change)
        let shoot = try #require(before.presenter?.correction?.shootDays.first?.shoot)

        // A time for a shoot the correction does not hold, which the corrector refuses.
        change(.endTime(shoot: UUID(), try #require(ClockTime("21:00"))))
        let said = try await Self.wait(in: shell) { Self.times(refusal, isSaidIn: $0) == 1 }
        try #require(Self.times(refusal, isSaidIn: said) == 1, "the refusal never reached the head")

        change(.shootDay(shoot: shoot, try Self.day("2026-09-05")))
        let moved = try await Self.wait(in: shell) {
            $0.presenter?.shoot == "Side by Side concert, 5 Sep 2026" && Self.times(refusal, isSaidIn: $0) == 0
        }

        #expect(moved.presenter?.shoot == "Side by Side concert, 5 Sep 2026")
        #expect(Self.times(refusal, isSaidIn: moved) == 0, "the head still says a refusal older than its last write")
    }

    /// The correction's own send starts underneath the screen, as a second window's
    /// would, and a correction that may have gone out offers no due date to change.
    @Test("a due date refused because the correction may have gone out is said on the screen, where the panel it was typed in can no longer be drawn")
    func aRefusalThatTakesThePanelAwayIsSaid() async throws {
        let world = try Self.world()
        let shell = try await Self.correcting(world, heard: Heard(), edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        let refusal = CorrectionRefusal.sendMayHaveGone.sentence
        try await Self.askAnotherDate(in: shell)
        let open = try await Self.wait(in: shell) { $0.datePanel != nil }
        try #require(open.datePanel != nil, "Another date opened no panel")
        #expect(Self.times(refusal, isSaidIn: open) == 0)
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        correction.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        try context.save()

        try await Self.onScreen(shell) { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        let refused = try await Self.wait(in: shell) {
            $0.presenter?.correction?.mayChange == false && Self.times(refusal, isSaidIn: $0) > 0
        }

        #expect(refused.presenter?.correction?.mayChange == false,
                "the screen never read the correction's send, so nothing below is judged")
        #expect(refused.datePanel == nil)
        #expect(Self.times(refusal, isSaidIn: refused) == 1,
                "the refusal went unsaid when the panel it was typed in closed")
    }

    @Test("Another date on a correction closes once the corrector accepts the date")
    func anotherDateClosesOnceTheCorrectorAccepts() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        let shown = try #require(try await Self.look(at: shell).presenter?.due)
        let due = try #require(PaymentTerms.read(shown), "the correction shows no due date to save")

        try await Self.askAnotherDate(in: shell)
        try await Self.onScreen(shell) { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        _ = try await Self.wait(in: shell) { _ in heard.changes.count == 2 }
        let saved = try await Self.wait(in: shell) { $0.datePanel == nil }

        #expect(heard.changes == [.open, .dueDate(due)])
        #expect(saved.datePanel == nil, "an accepted date left the panel open")
    }

    @Test("a shoot day that is refused leaves When the shoot was open, with the refusal said in it and nowhere else")
    func aRefusedShootDayStaysInThePanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let refusal = InvoiceChargesRefusal.noSuchShoot.sentence
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(),
                                              refusingShootDays: refusal)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change the date of Side by Side concert", in: shell)
        let panel = try #require(try await Self.wait(in: shell) { $0.datePanel != nil }.datePanel,
                                 "Change opened no panel")
        panel.save(try Self.day("2026-09-05"))
        let refused = try await Self.wait(in: shell) { $0.datePanel?.refused == refusal }

        #expect(heard.changes.count == 2)
        #expect(refused.datePanel != nil, "a refused day closed the panel as though it was saved")
        #expect(refused.datePanel?.refused == refusal)
        #expect(Self.times(refusal, isSaidIn: refused) == 1)

        // Cancelled, the refusal has been read and is not said again behind the panel.
        try await Self.onScreen(shell) { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Cancel").tap()
        }
        let cancelled = try await Self.wait(in: shell) { $0.datePanel == nil }
        #expect(cancelled.datePanel == nil)
        #expect(Self.times(refusal, isSaidIn: cancelled) == 0)
    }

    @Test("a change the corrector refuses is said beneath the lines in its own sentence, and nothing is changed")
    func aRefusedChangeIsSaid() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }
        try await Self.press(spoken: "Change Gallery prints", in: shell)
        let panel = try #require(try await Self.wait(in: shell) { $0.linePanel != nil }.linePanel)

        // Its send starts underneath the open panel, as a second window's would.
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        correction.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        try context.save()
        panel.save(nil, .amount(Money(dollars: 80)))
        let refused = try await Self.wait(in: shell) {
            $0.texts.contains(CorrectionRefusal.sendMayHaveGone.sentence)
        }

        #expect(refused.texts.contains(CorrectionRefusal.sendMayHaveGone.sentence))
        #expect(try world.corrections().first?.charges.lines.map(\.unitAmount).contains(Money(dollars: 80)) == false)
    }

    // MARK: a line's panel waits on its answer (ovation#1014)

    /// Presses a word in the line panel floating over the screen.
    private static func pressInTheLinePanel(_ word: String, in shell: ShellView) async throws {
        try await onScreen(shell) { view in
            try view.find(FloatingSheet<CorrectionLinePanel>.self).find(button: word).tap()
        }
    }

    private static func lineChanges(_ heard: Heard) -> Int {
        heard.changes.filter {
            switch $0 {
            case .line, .hourlyLine, .removeLine: return true
            default: return false
            }
        }.count
    }

    @Test("Save on a line's panel leaves it open while the corrector has not answered, Cancel and a second Save do nothing, and the answer closes it")
    func aLinesPanelWaitsOnItsAnswer() async throws {
        let world = try Self.world()
        let heard = Heard()
        let lines = WritersReachTheScreenTests.HeldAnswers()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(),
                                              holdingLines: lines)
        defer { ViewHosting.expel() }
        try await Self.press(spoken: "Change Gallery prints", in: shell)
        try #require(try await Self.wait(in: shell) { $0.linePanel != nil }.linePanel != nil,
                     "Change opened no panel")

        try await Self.pressInTheLinePanel("Save", in: shell)
        await lines.arrived()
        try #require(try await Self.look(at: shell).linePanel != nil,
                     "the panel closed before the corrector answered")

        try await Self.pressInTheLinePanel("Cancel", in: shell)
        try await Self.pressInTheLinePanel("Save", in: shell)
        #expect(try await Self.look(at: shell).linePanel != nil, "Cancel closed the panel with its change still out")
        #expect(Self.lineChanges(heard) == 1, "a second Save asked the corrector again")

        lines.answer()
        let saved = try await Self.wait(in: shell) { $0.linePanel == nil }
        #expect(saved.linePanel == nil, "the answer did not close the panel")
        #expect(Self.lineChanges(heard) == 1)
    }

    @Test("a line change the corrector refuses leaves its panel open, with the refusal said in it once")
    func aRefusedLineStaysInItsPanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let refusal = CorrectionRefusal.sendMayHaveGone.sentence
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(),
                                              refusingLines: refusal)
        defer { ViewHosting.expel() }
        try await Self.press(spoken: "Change Gallery prints", in: shell)
        _ = try await Self.wait(in: shell) { $0.linePanel != nil }

        try await Self.pressInTheLinePanel("Save", in: shell)
        let refused = try await Self.wait(in: shell) { Self.times(refusal, isSaidIn: $0) > 0 }

        #expect(Self.lineChanges(heard) == 1)
        try #require(refused.linePanel != nil, "a refused change closed the panel as though it was saved")
        #expect(Self.times(refusal, isSaidIn: refused) == 1)

        // Cancelled, the refusal has been read and is not said again beneath the lines.
        try await Self.pressInTheLinePanel("Cancel", in: shell)
        let cancelled = try await Self.wait(in: shell) { $0.linePanel == nil }
        #expect(cancelled.linePanel == nil)
        #expect(Self.times(refusal, isSaidIn: cancelled) == 0)
    }

    @Test("new hours the corrector refuses leave the hourly line's panel open, with the refusal said in it once")
    func aRefusedHourlyLineStaysInItsPanel() async throws {
        let world = try Self.world(editing: true)
        let heard = Heard()
        let refusal = CorrectionRefusal.sendMayHaveGone.sentence
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(),
                                              refusingLines: refusal)
        defer { ViewHosting.expel() }
        try await Self.press(spoken: "Change Editing", in: shell)
        _ = try await Self.wait(in: shell) { $0.linePanel != nil }

        try await Self.pressInTheLinePanel("Save", in: shell)
        let refused = try await Self.wait(in: shell) { Self.times(refusal, isSaidIn: $0) > 0 }

        #expect(heard.changes.contains { if case .hourlyLine = $0 { return true }; return false })
        try #require(refused.linePanel != nil, "refused hours closed the panel as though they were saved")
        #expect(Self.times(refusal, isSaidIn: refused) == 1)
    }

    @Test("Remove the line refused by the corrector leaves the panel open, with the refusal said in it once")
    func aRefusedRemovalStaysInItsPanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let refusal = CorrectionRefusal.sendMayHaveGone.sentence
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(),
                                              refusingLines: refusal)
        defer { ViewHosting.expel() }
        try await Self.press(spoken: "Change Album design", in: shell)
        _ = try await Self.wait(in: shell) { $0.linePanel != nil }

        try await Self.pressInTheLinePanel("Remove the line", in: shell)
        let refused = try await Self.wait(in: shell) { Self.times(refusal, isSaidIn: $0) > 0 }

        #expect(refused.linePanel != nil, "a refused removal closed the panel")
        #expect(Self.times(refusal, isSaidIn: refused) == 1)
        #expect(refused.presenter?.lines.count == 3)
    }

    // MARK: D7: the line panel by itself

    /// What the panel handed the screen.
    @MainActor
    final class Asked {
        var saved: [PersistentIdentifier?] = []
        var amounts: [Money] = []
        var hours: [Hours] = []
        var removed = 0
        var closed = 0
        var edited = 0
    }

    /// The panel as the screen opens it on Gallery prints, or the line named, hosted
    /// alone so its own fields can be typed in.
    private static func linePanel(_ world: World, _ asked: Asked, on name: String = "Gallery prints",
                                  refused: String? = nil) async throws -> CorrectionLinePanel {
        try await world.make(.open)
        let reader = ModelContext(world.container)
        let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first)
        let screen = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                            today: today, serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()),
                                            documentsRoot: nil)
        let line = try #require(screen.lines.compactMap(\.changes).first { $0.name == name })
        return CorrectionLinePanel(
            line: line, types: screen.serviceTypes, refused: refused,
            save: { type, priced in
                asked.saved.append(type)
                switch priced {
                case .amount(let amount):
                    asked.amounts.append(amount)
                case .hours(let hours, let rate):
                    asked.hours.append(hours)
                    asked.amounts.append(rate)
                }
            },
            remove: { asked.removed += 1 }, close: { asked.closed += 1 },
            edited: { asked.edited += 1 })
    }

    @Test("the line panel's refusal is set on the line the design draws a panel's refusal on, however long it is")
    func theLinePanelsRefusalIsOnTheDesignsLine() async throws {
        func height(_ refusal: String) async throws -> CGFloat {
            DesignLineTests.height(try await Self.linePanel(try Self.world(), Asked(), refused: refusal))
        }
        let eleven = try await height(DesignLineTests.elevenLines)
        let one = try await height(DesignLineTests.oneWord)
        let designs = 10 * OvationType.dateRefusal.pitch
        #expect(abs(eleven - one - designs) <= 1, "ten more lines are \(eleven - one) tall, and the design's \(designs)")
    }

    @Test("the line panel says a refusal above its words, says when it is typed in, and never closes itself on Save or Remove")
    func theLinePanelWaitsAndSaysTheRefusal() async throws {
        let world = try Self.world()
        let asked = Asked()
        let refusal = CorrectionRefusal.sendMayHaveGone.sentence
        let panel = try await Self.linePanel(world, asked, refused: refusal)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            #expect(view.findAll(ViewType.Text.self).filter { (try? $0.string()) == refusal }.count == 1)
            try view.find(ViewType.TextField.self).setInput("80")
        }
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
            try view.find(button: "Remove the line").tap()
        }
        #expect(asked.edited >= 1, "typing told nobody, so a refusal of what was there before stays said")
        #expect(asked.amounts == [Money(dollars: 80)])
        #expect(asked.removed == 1)
        #expect(asked.closed == 0, "the panel closed itself as it asked for a change")
    }

    @Test("a line charged by its own hours opens on Hours and Rate side by side, with the Amount they make as text")
    func theHourlyPanelWorksTheAmountOut() async throws {
        let world = try Self.world(editing: true)
        let asked = Asked()
        let panel = try await Self.linePanel(world, asked, on: "Editing")
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            let fields = view.findAll(ViewType.TextField.self)
            #expect(try fields.map { try $0.accessibilityLabel().string() } == ["Hours", "Rate"])
            #expect(try fields.map { try $0.input() } == ["1", "75.00"])
            #expect(try view.find(text: "Amount 75.00").string() == "Amount 75.00")
            try fields[0].setInput("3")
        }
        try await panel.inspection.inspect { view in
            #expect((try? view.find(text: "Amount 225.00")) != nil, "the amount did not follow the hours typed")
            try view.find(button: "Save").tap()
        }
        #expect(asked.saved == [nil])
        #expect(asked.hours == [Hours(whole: 3)])
        #expect(asked.amounts == [Money(dollars: 75)])

        try await panel.inspection.inspect { view in
            try view.findAll(ViewType.TextField.self)[0].setInput("0")
        }
        try await panel.inspection.inspect { view in
            #expect(try view.find(button: "Save").isDisabled())
            #expect(view.findAll(ViewType.Text.self).allSatisfy { (try? $0.string())?.hasPrefix("Amount 0") != true },
                    "a figure the corrector refuses was said as the amount")
            try view.findAll(ViewType.TextField.self)[1].callOnSubmit()
        }
        #expect(asked.saved == [nil], "hours of zero were saved")
    }

    @Test("Save hands the screen the amount typed, with no type until one is chosen and that type once it is")
    func thePanelSavesWhatWasTypedAndChosen() async throws {
        let world = try Self.world()
        let asked = Asked()
        let panel = try await Self.linePanel(world, asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            #expect(try view.find(ViewType.TextField.self).input() == "60.00")
            try view.find(ViewType.TextField.self).setInput("80")
        }
        try await panel.inspection.inspect { view in try view.find(button: "Save").tap() }
        #expect(asked.saved == [nil])
        #expect(asked.amounts == [Money(dollars: 80)])

        try await panel.inspection.inspect { view in
            let chooser = try view.find(TypeChooser.self).actualView()
            #expect(chooser.chosen == "Gallery prints")
            let row = try #require(chooser.types.first { $0.says == "Framed prints" })
            chooser.choose(row)
        }
        try await panel.inspection.inspect { view in
            #expect(try view.find(TypeChooser.self).actualView().chosen == "Framed prints")
            #expect(try view.find(ViewType.TextField.self).input() == "80", "choosing a type changed the amount typed")
            try view.find(button: "Save").tap()
        }
        #expect(asked.saved == [nil, world.prints.persistentModelID])
        #expect(asked.amounts == [Money(dollars: 80), Money(dollars: 80)])
        #expect(asked.removed == 0)
    }

    @Test("Return in any of the line panel's boxes saves the line once", arguments: ["Gallery prints", "Editing"])
    func returnSavesTheLine(name: String) async throws {
        let world = try Self.world(editing: true)
        let asked = Asked()
        let panel = try await Self.linePanel(world, asked, on: name)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            let boxes = view.findAll(ViewType.TextField.self)
            #expect(boxes.count == (name == "Editing" ? 2 : 1))
            for (index, box) in boxes.enumerated() {
                try box.callOnSubmit()
                #expect(asked.saved.count == index + 1, "Return in box \(index + 1) saved \(asked.saved.count - index) times")
            }
        }
        #expect(asked.closed == 0 && asked.removed == 0)
    }

    @Test("an amount the panel cannot read leaves Save off, and Return saves nothing")
    func anUnreadableAmountSavesNothing() async throws {
        let world = try Self.world()
        let asked = Asked()
        let panel = try await Self.linePanel(world, asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in
            #expect(try !view.find(button: "Save").isDisabled())
            try view.find(ViewType.TextField.self).setInput("about eighty")
        }
        try await panel.inspection.inspect { view in
            let save = try view.find(button: "Save")
            #expect(save.isDisabled())
            try view.find(ViewType.TextField.self).callOnSubmit()
        }

        #expect(asked.saved.isEmpty)
        #expect(asked.closed == 0)
    }

    @Test("Remove the line and Cancel each hand the screen their own word, and neither saves")
    func thePanelRemovesAndCancels() async throws {
        let world = try Self.world()
        let asked = Asked()
        let panel = try await Self.linePanel(world, asked)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }

        try await panel.inspection.inspect { view in try view.find(button: "Remove the line").tap() }
        #expect(asked.removed == 1)
        #expect(asked.closed == 0)
        try await panel.inspection.inspect { view in try view.find(button: "Cancel").tap() }
        #expect(asked.closed == 1)
        #expect(asked.saved.isEmpty)
    }

    // MARK: the pictures

    /// The screen is looked at as well as read: every state this issue draws, at
    /// the window's size and at the half screen Dan works at. OPT IN, AND IT SAYS
    /// WHEN IT DID NOTHING.
    @Test("the correction screen, its two panels and its half screen width are captured, or it says it captured nothing")
    func captureTheCorrectionScreen() async throws {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"] ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        guard !named.isEmpty else {
            print("CORRECTION SCREEN SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        let directory = URL(fileURLWithPath: named)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let world = try Self.world()
        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        let reader = ModelContext(world.container)
        let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first)
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: Self.today, serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()),
                                               documentsRoot: nil)
        let facts = try #require(presenter.correction)
        let line = try #require(presenter.lines.compactMap(\.changes).first)
        let day = try #require(facts.shootDays.first)
        func screen() -> InvoiceScreenView {
            InvoiceScreenView(presenter: presenter, close: {}, resend: { _ in },
                              correcting: .init(change: { _ in }, askToDiscard: {}))
        }
        let window = CGSize(width: 856, height: 560)
        let halfScreen = CGSize(width: OvationWindow.minimumWidth - OvationWindow.railWidth, height: 560)

        var written = 0
        try OffscreenShot.capture(screen(), size: window, scheme: .light,
                                  to: directory.appending(path: "correction-waiting.png"))
        written += 1
        try OffscreenShot.capture(screen(), size: halfScreen, scheme: .light,
                                  to: directory.appending(path: "correction-waiting-half-screen.png"))
        written += 1
        try OffscreenShot.capture(
            ZStack {
                screen()
                InvoiceScreenView.lineSheet(line, types: presenter.serviceTypes, change: { _ in }, close: {})
            }, size: window, scheme: .light, to: directory.appending(path: "correction-line-panel.png"))
        written += 1
        try OffscreenShot.capture(
            ZStack {
                screen()
                InvoiceScreenView.shootDaySheet(day, booked: presenter.bookings, change: { _ in }, close: {})
            }, size: window, scheme: .light, to: directory.appending(path: "correction-shoot-day-panel.png"))
        written += 1
        #expect(written == 4)
        print("CORRECTION SCREEN SHOTS: wrote \(written) into \(directory.path)")
    }

    // MARK: D3: the band sends the version the client has

    @Test("the band's Send a copy of it opens the one review on a copy of the invoice the client has, at the total they were sent")
    func theBandSendsACopy() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand(), reviews: true)
        defer { ViewHosting.expel() }
        #expect(try await Self.look(at: shell).buttons.contains("Send a copy of it"))
        // The correction bills longer hours and a dearer line than the client was
        // sent, so a copy drawn from any of it would show.
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        try await Self.press(spoken: "Change Gallery prints", in: shell)
        let panel = try #require(try await Self.wait(in: shell) { $0.linePanel != nil }.linePanel)
        panel.save(nil, .amount(Money(dollars: 80)))
        let changed = try await Self.wait(in: shell) { $0.presenter?.lines.map(\.amount).contains("80.00") == true }
        #expect(changed.presenter?.lines.map(\.amount) == ["500.00", "80.00", "75.00"],
                "the correction charges what was sent, so this test could not tell the two apart")

        try await shell.inspection.inspect { view in
            try view.find(InvoiceScreenView.self)
                .find(viewWithAccessibilityIdentifier: InvoiceScreenView.correctionBandID)
                .find(button: "Send a copy of it").tap()
        }
        let floating = Floating()
        for _ in 0..<300 where floating.kind == nil {
            try await shell.inspection.inspect { view in
                let review = try? view.find(ReviewSheet.self).actualView().review
                floating.kind = review?.kind
                floating.says = try? review?.presenter.rendered().fingerprint
            }
            if floating.kind == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        }

        #expect(floating.kind == .copy, "the band's word did not open a copy of the sent invoice")
        // The same invoice with no correction at all says exactly what this copy says.
        let untouched = try Self.world()
        let told = try await Self.reviewer(untouched, Heard()).open(untouched.id, as: .copy).get()
        #expect(floating.says != nil)
        #expect(floating.says == (try told.presenter.rendered().fingerprint),
                "the copy does not say what the client was sent")
        #expect(try world.corrections().first?.sentStatus == .notSent)
    }

    final class Floating {
        var kind: InvoiceMailKind?
        /// Every string the copy's page decided, as one fingerprint.
        var says: String?
    }

    @Test("with no reviewer the band says which version the client has and offers no send")
    func noReviewerNoBandWord() async throws {
        let world = try Self.world()
        let shell = try await Self.correcting(world, heard: Heard(), edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        let seen = try await Self.look(at: shell)

        #expect(seen.band != nil)
        #expect(!seen.buttons.contains("Send a copy of it"))
    }

    // MARK: D9: Discard correction

    @Test("Discard correction asks with what it leaves, Keep editing keeps it, and Discard it puts the screen back on the sent invoice")
    func discardAsksThenDiscards() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.correcting(world, heard: heard, edits: InvoiceEditCommand())
        defer { ViewHosting.expel() }

        try await Self.press("Discard correction", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        #expect(asked.asking == AskingPanelContent(
            title: "Discard the correction to invoice 1042?",
            says: "Invoice 1042 stays as the client has it, for 555.26.",
            actions: [.init(id: "keep", word: "Keep editing", look: .quiet),
                      .init(id: "discard", word: "Discard it", look: .destructive)]))
        #expect(heard.changes == [.open], "asking discarded something")

        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Keep editing").tap()
        }
        let kept = try await Self.wait(in: shell) { $0.asking == nil }
        #expect(kept.presenter?.correction != nil)
        #expect(try world.corrections().count == 1)

        try await Self.press("Discard correction", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Discard it").tap()
        }
        let gone = try await Self.wait(in: shell) { $0.presenter?.correction == nil }

        #expect(gone.asking == nil)
        #expect(gone.band == nil)
        #expect(gone.presenter?.footAction == .paidInFull)
        #expect(gone.presenter?.money.last?.value == "555.26")
        #expect(try world.corrections().isEmpty)
        #expect(heard.changes == [.open, .discard])
    }

    /// The words a correction's foot can hold, in the order the screen draws them.
    private static func footWords(_ seen: Seen) -> [String] {
        seen.buttons.filter { ["Discard correction", "Review", "It did not go out", "It went out"].contains($0) }
    }

    /// Invoice 1042 open on screen with a correction whose send began at noon and
    /// was then looked for with Gmail out of reach: the attempt and its figures
    /// written first, as the send writes them, then the state that says only when
    /// Gmail could not be reached.
    private static func unsettled(_ world: World, heard: Heard, foundInGmailAt: Date? = nil) async throws -> ShellView {
        try await world.make(.open)
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        let invoice = try #require(correction.invoice)
        let figures = try #require(CorrectionSettlement(of: invoice)?.figures)
        correction.recordSendBegan(
            SendAttempt(destination: ["office@cedarhillyo.example"], copied: [], wasRedirected: false,
                        renderSHA256: "abc123", startedAt: noon, document: nil),
            carrying: figures)
        correction.recordSendState(.couldNotDetermine(checkedAt: noon.addingTimeInterval(3_600)))
        try context.save()
        let shell = try shell(of: window(world, heard: heard, edits: InvoiceEditCommand(), reviews: true,
                                         foundInGmailAt: foundInGmailAt))
        ViewHosting.host(view: shell)
        try await open(world, in: shell)
        return shell
    }

    @Test("a correction Gmail shows went out, not recorded yet, says so and offers only It went out")
    func aCorrectionFoundInGmailIsNotPutBack() async throws {
        let world = try Self.world()
        let shell = try await Self.unsettled(world, heard: Heard(), foundInGmailAt: Self.noon)
        defer { ViewHosting.expel() }

        let seen = try await Self.look(at: shell)

        #expect(Self.footWords(seen) == ["It went out"])
        #expect(seen.band == FoundNotRecorded.band(correctionTo: 1_042, foundAt: Self.noon, readOn: Self.today))
    }

    @Test("a correction whose send may have gone out offers only the two answers, and It did not go out puts it back to unsent")
    func aSendThatMayHaveGoneIsAnsweredFromTheFoot() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.unsettled(world, heard: heard)
        defer { ViewHosting.expel() }

        let seen = try await Self.look(at: shell)
        #expect(!seen.buttons.contains("Change"))
        #expect(Self.footWords(seen) == ["It did not go out", "It went out"])
        #expect(seen.band?.contains("may have gone out on ") == true,
                "the band does not say when the send began: \(seen.band ?? "no band")")

        try await Self.press("It did not go out", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        #expect(asked.asking == AskingPanelContent(
            title: "Put the correction back to unsent?",
            says: "If it did reach the client, sending it again sends them a second copy.",
            actions: [.init(id: "keep", word: "Cancel", look: .quiet),
                      .init(id: "didNotGoOut", word: "It did not go out", look: .accent)]))
        #expect(try world.corrections().first?.sendMayHaveGone == true, "asking alone put it back")

        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "It did not go out").tap()
        }
        let back = try await Self.wait(in: shell) { $0.asking == nil && $0.buttons.contains("Review") }

        #expect(Self.footWords(back) == ["Discard correction", "Review"])
        #expect(try world.corrections().count == 1)
        #expect(try world.corrections().first?.sendMayHaveGone == false)
        #expect(heard.changes.isEmpty)
    }

    @Test("It went out on a correction whose send may have gone out counts it, and the invoice carries it")
    func aSendThatMayHaveGoneIsCountedFromTheFoot() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.unsettled(world, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.press("It went out", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        #expect(asked.asking == AskingPanelContent(
            title: "Count the correction to invoice 1042?",
            says: "Its total becomes 555.26, with nothing outstanding.",
            actions: [.init(id: "keep", word: "Cancel", look: .quiet),
                      .init(id: "wentOut", word: "It went out", look: .accent)]))
        #expect(try world.corrections().count == 1, "asking alone counted it")

        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "It went out").tap()
        }
        let counted = try await Self.wait(in: shell) { $0.asking == nil && $0.presenter?.correction == nil }

        #expect(counted.asking == nil, "the panel stayed: \(counted.asking?.says ?? "with nothing said")")
        #expect(counted.band == nil)
        #expect(Self.footWords(counted).isEmpty)
        #expect(try world.corrections().isEmpty)
        let stored = try world.stored()
        #expect(stored.correctedOn?.dayKey == BusinessDate.stamping(Self.noon).dayKey)
        let message = try #require(stored.orderedSentMessages.last { $0.kind == .correction })
        #expect(message.establishedBy == .danSaidSo)
        #expect(message.recipients == ["office@cedarhillyo.example"])
        #expect(heard.changes.isEmpty)
    }

    // MARK: a correction Gmail accepted whose charges are not on (ovation#1018)

    static func acceptedNotApplied(_ world: World, document: DocumentReference? = nil) async throws -> Money {
        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        return try accepted(world, at: noon, document: document)
    }

    static func accepted(_ world: World, at moment: Date, document: DocumentReference? = nil) throws -> Money {
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        let invoice = try #require(correction.invoice)
        let settlement = try #require(CorrectionSettlement(of: invoice))
        let accepted = SentMessage(kind: .correction, recipients: ["office@cedarhillyo.example"], copied: [], sentAt: moment,
                                   subject: "Corrected invoice 1042", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                   document: document, figures: settlement.figures)
        accepted.establishedBy = .gmailAccepted
        context.insert(accepted)
        accepted.invoice = invoice
        correction.recordSendState(.sent(route: .ovationSentIt, at: moment))
        try context.save()
        return settlement.prices.total
    }

    private static func openedWithApplies(_ world: World) async throws -> ShellView {
        let shell = try shell(of: window(world, heard: Heard(), edits: InvoiceEditCommand(), applies: true))
        ViewHosting.host(view: shell)
        try await open(world, in: shell)
        return shell
    }

    @Test("D3: opening an invoice whose accepted correction was never applied puts its charges on by itself")
    func openingAppliesTheAcceptedCorrection() async throws {
        let world = try Self.world()
        let total = try await Self.acceptedNotApplied(world)
        let shell = try await Self.openedWithApplies(world)
        defer { ViewHosting.expel() }

        let applied = try await Self.wait(in: shell) { $0.presenter?.correction == nil }

        #expect(applied.presenter?.correction == nil, "the band still reads \(applied.band ?? "nothing")")
        #expect(applied.band == nil)
        #expect(try world.corrections().isEmpty)
        let stored = try world.stored()
        #expect(stored.total == .priced(total))
        #expect(stored.orderedSentMessages.filter { $0.kind == .correction }.map(\.appliedAt) == [Self.noon])
    }

    @Test("a try whose save fails says why and when it last tried with Try again and nothing in the foot, and Try again puts the charges on")
    func afailedTrySaysWhyAndTryAgainApplies() async throws {
        let world = try Self.world()
        let total = try await Self.acceptedNotApplied(world)
        let diskFull = NSError(domain: "NSSQLiteErrorDomain", code: 13, userInfo: ["NSSQLiteErrorDomain": 13])
        SaveStandIns.set({ _ in throw diskFull }, for: world.container)
        defer { SaveStandIns.set(nil, for: world.container) }
        let shell = try await Self.openedWithApplies(world)
        defer { ViewHosting.expel() }

        let failed = try await Self.wait(in: shell) { $0.buttons.contains("Try again") }

        let time = "12:00 PM"
        #expect(failed.band == "Correction to invoice 1042 went out on 6 Oct. Ovation could not put its charges "
            + "on the invoice: there was no room left on the disk. Last tried \(time).")
        #expect(failed.buttons.filter { ["Try again", "Review", "Discard correction", "It went out",
                                         "It did not go out", "Record a payment", "Remind"].contains($0) }
                == ["Try again"])
        #expect(failed.texts.contains("Outstanding"))
        #expect(!failed.texts.contains("Owed once sent"))
        #expect(try world.corrections().count == 1)

        SaveStandIns.set(nil, for: world.container)
        try await Self.press("Try again", in: shell)
        let applied = try await Self.wait(in: shell) { $0.presenter?.correction == nil }
        #expect(applied.presenter?.correction == nil, "the band still reads \(applied.band ?? "nothing")")
        #expect(try world.stored().total == .priced(total))
    }

    // MARK: D10: the refusal

    @Test("Cancel this invoice on an invoice being corrected is refused under its own question, with only Close")
    func cancelIsRefusedWhileACorrectionWaits() async throws {
        let world = try Self.world(paid: false)
        let edits = InvoiceEditCommand()
        let shell = try await Self.correcting(world, heard: Heard(), edits: edits)
        defer { ViewHosting.expel() }

        let cancel = try #require(edits.cancelInvoice)
        cancel(world.id)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }

        #expect(asked.asking == AskingPanelContent(
            title: "Cancel invoice 1042?",
            says: "A correction to this invoice is waiting, so it is not canceled. Discard the "
                + "correction first, then cancel it. Nothing has been changed.",
            actions: [.init(id: "close", word: "Close", look: .accent)]))
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: "Close").tap()
        }
        let closed = try await Self.wait(in: shell) { $0.asking == nil }
        #expect(closed.presenter?.correction != nil)
        #expect(try world.stored().closure == nil)
    }
}
