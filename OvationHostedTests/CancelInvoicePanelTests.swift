import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#47, PRD 13 and 13a. Cancelling a numbered invoice, sent or a draft never
/// sent that holds a deposit (ovation#946), driven the way Dan drives
/// it: the invoice opened from its row, the Edit menu's action pressed, and the
/// asking panel answered, against a real store with the real writer.
///
/// IT STARTS AT `RootView`, for the reason `WritersReachTheScreenTests` gives: the
/// writer travels from the app through `RootView` and `ShellView` as a closure, nil
/// is legitimate at every layer, and a layer that forgets it draws exactly the
/// screen of a launch that cannot write. That suite counts `writeCancellation` among
/// RootView's writers and leaves the pressing of it to this one, because it is
/// reached through a panel (the question on a sent invoice, the deposit panel on a
/// numbered draft never sent) rather than by one press on a draft.
///
/// What the panel says at each step, as a value, is
/// `OvationTests/CancelInvoiceTests.swift`. This holds that the value reaches the
/// screen, in order, and that pressing its words does what they say.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CancelInvoicePanelTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)  // 12 Nov 2026
    private static let today = BusinessDate.stamping(noon)

    /// What the writer was asked for, and which invoices the shell opened.
    @MainActor
    final class Heard {
        var choices: [CancelInvoice.Choice] = []
        var opened: [PersistentIdentifier] = []
    }

    /// One numbered invoice, sent or never sent, in a store that lives as long as the test.
    struct World {
        let container: ModelContainer
        let context: ModelContext
        let invoice: Invoice
        var id: PersistentIdentifier { invoice.persistentModelID }

        func stored(_ id: PersistentIdentifier) throws -> Invoice? {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == id })
        }

        func count() throws -> Int {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>()).count
        }
    }

    private static func world(paid: Money? = nil, sent: Bool = true) throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
        context.insert(invoice)
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(today), venue: "St Anne's")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                    describedAs: "Photography", for: shoot))
        invoice.number = 1_042
        if sent {
            invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        }
        if let paid {
            let payment = Payment(client: client, amount: paid, method: .zelle, receivedOn: today)
            context.insert(payment)
            let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: paid,
                                               allocatedOn: today, source: .recordedWithThePayment)
            context.insert(allocation)
            payment.allocations.append(allocation)
            invoice.allocations.append(allocation)
        }
        try context.save()
        return World(container: container, context: context, invoice: invoice)
    }

    /// The writer the app gives the window: the real one, which also says what it
    /// was asked for.
    private static func realWriter(_ world: World, _ heard: Heard)
        -> (PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome {
        { invoice, choice in
            heard.choices.append(choice)
            return await CancelInvoice.run(choice, on: invoice, container: world.container, now: noon)
        }
    }

    /// The window the app builds, reading each screen from the store afresh as the
    /// app's own source does, with the cancellation writer given or absent.
    private static func window(
        _ world: World, heard: Heard, edits: InvoiceEditCommand,
        writer: ((PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome)?,
        newInvoice: NewInvoiceCommand? = nil
    ) -> RootView {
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
                heard.opened.append(id)
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
            },
            writeCancellation: writer,
            edits: edits,
            newInvoice: newInvoice)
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
        var panel: AskingPanelContent?
        var words: [String] = []
        var texts: [String] = []
        var state: String?
        var band: String?
        var bandDrawn: String?
        var footIsDrawn = false
    }

    private static func look(at shell: ShellView) async throws -> Seen {
        let seen = Seen()
        try await shell.inspection.inspect { view in
            if let panel = try? view.find(AskingPanel.self) {
                seen.panel = try panel.actualView().content
                seen.words = panel.findAll(ViewType.Button.self)
                    .compactMap { try? $0.labelView().text().string() }
                seen.texts = panel.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            }
            if let screen = try? view.find(InvoiceScreenView.self) {
                let presenter = try screen.actualView().presenter
                seen.state = presenter.state
                seen.band = presenter.cancelledBand
                seen.bandDrawn = try? screen
                    .find(viewWithAccessibilityIdentifier: InvoiceScreenView.cancelledBandID)
                    .text().string()
                seen.footIsDrawn = (try? screen.find(DueDateControl.self)) != nil
            }
        }
        return seen
    }

    /// Waits, at a bound, for what a press starts in a task of its own.
    private static func wait(in shell: ShellView, until done: (Seen) -> Bool) async throws -> Seen {
        var seen = try await look(at: shell)
        for _ in 0..<300 where !done(seen) {
            try await Task.sleep(nanoseconds: 10_000_000)
            seen = try await look(at: shell)
        }
        return seen
    }

    private static func press(_ word: String, in shell: ShellView) async throws {
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: word).tap()
        }
    }

    /// The window on screen with the invoice open and the menu's action pressed.
    private static func asked(_ world: World, heard: Heard, edits: InvoiceEditCommand,
                              writer: ((PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome)?,
                              newInvoice: NewInvoiceCommand? = nil,
                              host: (ShellView) -> Void = { ViewHosting.host(view: $0) }
    ) async throws -> ShellView {
        let shell = try shell(of: window(world, heard: heard, edits: edits, writer: writer,
                                         newInvoice: newInvoice))
        host(shell)
        try await open(world, in: shell)
        #expect(InvoiceEditCommand.offersToCancel(edits.open),
                "the menu was not told a numbered invoice is open, so it draws no Cancel this invoice")
        let ask = try #require(edits.cancelInvoice, "the menu was given nothing to run for Cancel this invoice")
        ask(world.id)
        return shell
    }

    // MARK: a numbered draft never sent that holds a deposit (ovation#946)

    /// Delete refuses it for its number, so Cancel is its only way out of the list,
    /// and cancelling it has to say what happened to the deposit first.
    @Test("Cancel on a numbered draft never sent holding a deposit opens the deposit panel in place of the question, and cancels with the money kept on the client")
    func aDepositOnANeverSentDraftIsAskedAbout() async throws {
        let world = try Self.world(paid: Money(dollars: 200), sent: false)
        let heard = Heard()
        let shell = try await Self.asked(world, heard: heard, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }

        // THE SCREEN'S OWN CONTROLS, read through the shell, because a search cannot
        // pass the floating sheet the panel is drawn in. What the panel then says
        // from these facts is `DraftDeletionTests`'.
        func screen() async throws -> InvoiceScreenView? {
            var found: InvoiceScreenView?
            try await shell.inspection.inspect { view in
                found = try? view.find(InvoiceScreenView.self).actualView()
            }
            return found
        }
        var current = try await screen()
        for _ in 0..<300 where current?.deletion?.isOpen != true {
            try await Task.sleep(nanoseconds: 10_000_000)
            current = try await screen()
        }
        let controls = try #require(current?.deletion, "the screen was given no deposit panel")
        #expect(controls.isOpen, "Cancel opened no deposit panel")
        #expect(controls.cancels, "the panel that opened deletes rather than cancels")
        #expect(try await Self.look(at: shell).panel == nil, "the short question opened as well")
        let facts = try #require(current?.presenter.cancelling?.deposit, "the panel has no deposit to ask about")
        let form = DraftDeletionForm(facts)
        #expect(form.title == "Cancel invoice 1042?")
        #expect(form.handsOver == nil, "Cancel could be pressed before the deposit was answered")
        #expect(heard.choices.isEmpty)

        controls.delete(.heldForTheClient)

        var stored = try world.stored(world.id)
        for _ in 0..<300 where stored?.closure == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
            stored = try world.stored(world.id)
        }
        #expect(heard.choices == [.cancelSettlingTheDeposit(.heldForTheClient)])
        guard case .cancelled? = stored?.closure else {
            Issue.record("it was not cancelled: \(String(describing: stored?.closure))")
            return
        }
        #expect(stored?.number == 1_042, "the number was not kept")
        #expect(stored?.amountPaid == .zero, "the deposit still stands against the cancelled invoice")
        #expect(stored?.client?.moneyHeld == Money(dollars: 200), "the kept deposit is not on the client")
        let seen = try await Self.wait(in: shell) { $0.band != nil }
        #expect(seen.band == "Canceled 12 Nov 2026")
        #expect(try await screen()?.deletion?.isOpen != true, "the deposit panel stayed open over the cancelled invoice")
    }

    // MARK: D1 and D2

    @Test("Cancel this invoice opens the panel titled Cancel invoice 1042? with no other text, and Keep it, Cancel it, Cancel and redraft in that order")
    func thePanelAsksTheShortQuestion() async throws {
        let world = try Self.world()
        let shell = try await Self.asked(world, heard: Heard(), edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, Heard()))
        defer { ViewHosting.expel() }

        let seen = try await Self.wait(in: shell) { $0.panel != nil }
        #expect(seen.words == ["Keep it", "Cancel it", "Cancel and redraft"])
        #expect(seen.texts == ["Cancel invoice 1042?", "Keep it", "Cancel it", "Cancel and redraft"],
                "the panel says something besides its title and its buttons")
        #expect(try world.stored(world.id)?.closure == nil, "asking wrote something")
    }

    @Test("Keep it closes the panel and the writer is asked for nothing")
    func keepItWritesNothing() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.asked(world, heard: heard, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Keep it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.panel == nil }
        #expect(seen.panel == nil, "Keep it left the panel open")
        #expect(heard.choices.isEmpty)
        #expect(try world.stored(world.id)?.closure == nil)
    }

    final class Hosted { var window: NSWindow? }

    /// A real Escape, pressed in a real window after the menu's action opened the
    /// panel, closes it as Keep it does (ovation#1011).
    @Test("a real Escape closes the cancel panel as Keep it does, and the writer is asked for nothing")
    func aRealEscapeKeepsIt() async throws {
        let world = try Self.world()
        let heard = Heard()
        let hosted = Hosted()
        let shell = try await Self.asked(world, heard: heard, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard),
                                         host: { hosted.window = RealClick.host($0, size: CGSize(width: 1180, height: 820)) })
        let window = try #require(hosted.window)
        _ = try await Self.wait(in: shell) { $0.panel != nil }
        try #require(try await Self.look(at: shell).panel != nil, "the menu's action opened no panel, so Escape has nothing to close")

        #expect(RealKey.escape(in: window) != .notSent)

        let seen = try await Self.wait(in: shell) { $0.panel == nil }
        #expect(seen.panel == nil, "a real Escape left the panel open")
        #expect(heard.choices.isEmpty)
        #expect(try world.stored(world.id)?.closure == nil)
    }

    // MARK: Cancel it

    @Test("Cancel it stores the fixed reason and the panel then says Invoice 1042 canceled. with only Close")
    func cancelItSaysTheOutcome() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.asked(world, heard: heard, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Cancel it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.words == ["Close"] }
        #expect(heard.choices == [.cancel])
        #expect(seen.texts == ["Invoice 1042 canceled.", "Close"])
        let stored = try #require(try world.stored(world.id))
        guard case .cancelled(let on, let reason) = stored.closure else {
            Issue.record("the invoice was not cancelled: \(String(describing: stored.closure))")
            return
        }
        #expect(reason == "Cancelled from the invoice screen")
        #expect(on.dayKey == Self.today.dayKey)
        #expect(stored.number == 1_042)
        #expect(stored.sentMessages.isEmpty, "cancelling sent the client something")
        #expect(try world.count() == 1, "a plain cancel made a draft")
    }

    @Test("once canceled, the band above the lines reads Canceled 12 Nov 2026 and the foot is gone")
    func theBandReadsCancelledAndTheDate() async throws {
        let world = try Self.world()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try await Self.asked(world, heard: heard, edits: edits,
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }
        let before = try await Self.wait(in: shell) { $0.panel != nil }
        #expect(before.bandDrawn == nil, "a live invoice already drew a band")
        #expect(before.footIsDrawn, "the live invoice drew no foot, so its absence later proves nothing")

        try await Self.press("Cancel it", in: shell)
        _ = try await Self.wait(in: shell) { $0.words == ["Close"] }
        try await Self.press("Close", in: shell)

        let after = try await Self.wait(in: shell) { $0.panel == nil }
        #expect(after.panel == nil, "Close left the panel open")
        #expect(after.bandDrawn == "Canceled 12 Nov 2026")
        #expect(!after.footIsDrawn, "a cancelled invoice still draws its foot")
        #expect(after.state == "Invoice 1042", "the cancelled invoice is no longer the one on screen")
        #expect(!InvoiceEditCommand.offersToCancel(edits.open),
                "the menu still offers to cancel an invoice that is cancelled")
    }

    // MARK: Cancel and redraft

    @Test("Cancel and redraft cancels the invoice, closes the panel and opens the new draft in its place")
    func redraftOpensTheNewDraft() async throws {
        let world = try Self.world()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try await Self.asked(world, heard: heard, edits: edits,
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Cancel and redraft", in: shell)

        let seen = try await Self.wait(in: shell) { $0.state == "Draft" }
        #expect(heard.choices == [.cancelAndRedraft])
        #expect(seen.state == "Draft", "the screen still shows \(seen.state ?? "nothing")")
        #expect(seen.panel == nil, "the panel stayed open over the new draft")
        #expect(seen.footIsDrawn && seen.bandDrawn == nil)
        let old = try #require(try world.stored(world.id))
        let draft = try #require(old.replacedBy, "no draft was linked to the cancelled invoice")
        #expect(heard.opened.last == draft.persistentModelID, "the shell did not open the draft that was made")
        #expect(edits.open?.id == draft.persistentModelID, "the Edit menu still describes the cancelled invoice")
        guard case .cancelled(_, let reason) = old.closure else {
            Issue.record("the original was not cancelled")
            return
        }
        #expect(reason == "Cancelled from the invoice screen")
    }

    // MARK: D4

    @Test("on an invoice with a payment on it, Cancel this invoice opens the panel on the refusal's own sentence with only Close, and nothing is written")
    func aPaidInvoiceIsRefusedInThePanel() async throws {
        let world = try Self.world(paid: Money(dollars: 450))
        let heard = Heard()
        let shell = try await Self.asked(world, heard: heard, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }

        let seen = try await Self.wait(in: shell) { $0.panel != nil }
        #expect(seen.texts == [
            "450.00 has been paid against this invoice, so it can't be canceled. "
                + "To correct it, use Edit and resend. Nothing has been changed.",
            "Close",
        ])
        #expect(seen.words == ["Close"])

        try await Self.press("Close", in: shell)
        let after = try await Self.wait(in: shell) { $0.panel == nil }
        #expect(after.panel == nil)
        #expect(heard.choices.isEmpty, "a refused invoice still reached the writer")
        #expect(try world.stored(world.id)?.closure == nil)
    }

    @Test("a refusal the writer makes after the question is said in the same panel with only Close")
    func aLateRefusalIsSaidInThePanel() async throws {
        let world = try Self.world()
        let sentence = CancellationRefusal.fromAPriorTaxYear(year: 2025).sentence
        let shell = try await Self.asked(world, heard: Heard(), edits: InvoiceEditCommand(),
                                         writer: { _, _ in .refused(sentence) })
        defer { ViewHosting.expel() }
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Cancel it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.words == ["Close"] }
        #expect(seen.texts == [sentence, "Close"])
    }

    // MARK: New invoice (ovation#914)

    @Test("while the cancel panel is open New invoice is refused with the reason, a press makes no draft and leaves the panel over its invoice, and the refusal stops when the panel closes")
    func newInvoiceIsRefusedOverTheCancelPanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let command = NewInvoiceCommand()
        let shell = try await Self.asked(world, heard: heard, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard), newInvoice: command)
        defer { ViewHosting.expel() }
        let asking = try await Self.wait(in: shell) { $0.panel != nil }
        try #require(asking.panel != nil, "the cancel panel never opened, so nothing below is judged")
        for _ in 0..<300 where command.whyTheScreenIsBusy == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(command.whyItCannotRun(container: world.container)
                == "The Cancel this invoice panel is open. Close it before starting a new invoice.")
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        #expect(command.press(now: Self.noon, container: world.container, problems: problems) == nil)
        #expect(try world.count() == 1, "a draft was made under an open panel")
        let under = try await Self.look(at: shell)
        #expect(under.state == "Invoice 1042", "another invoice took its place")
        #expect(under.panel != nil, "the press closed the panel")
        #expect(heard.choices.isEmpty, "the press reached the cancellation writer")

        try await Self.press("Keep it", in: shell)
        for _ in 0..<300 where command.whyTheScreenIsBusy != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(command.whyItCannotRun(container: world.container) == nil)
    }

    // MARK: a launch with no store

    @Test("the asking panel dims the window behind it at the .14 its design record draws, lighter than a sheet's dim")
    func theAskingDimIsTheRecords() throws {
        let panel = AskingPanelContent(title: "Cancel invoice 1042?", says: nil, actions: [])
        let sheet = InvoiceScreenView.askingSheet(.init(panel: panel, press: { _ in }, escape: nil))
        let drawn = try #require(sheet as? InvoicePanel<AskingPanel>)
        #expect(drawn.design == .asking)
        #expect(drawn.design.isOutlined, "an outlined design is the one the frame gives the faint veil")
        let faint = FloatingSheet<AskingPanel>.Dim.faint.colour
        #expect(faint == OvationPalette.ink.opacity(0.14))
    }

    // MARK: the foot (ovation#1015, PRD 13d)

    @Test("Cancel this invoice in the foot opens the same panel the Edit menu's entry opens, and writes nothing")
    func theFootOpensTheMenusPanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, heard: heard, edits: edits,
                                                   writer: Self.realWriter(world, heard)))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)
        #expect(try await Self.look(at: shell).state == "Invoice 1042", "the invoice did not open, so nothing was judged")

        try await shell.inspection.inspect { view in
            try view.find(InvoiceScreenView.self).find(button: "Cancel this invoice").tap()
        }
        let seen = try await Self.wait(in: shell) { $0.panel != nil }

        #expect(seen.texts == ["Cancel invoice 1042?", "Keep it", "Cancel it", "Cancel and redraft"])
        #expect(heard.choices.isEmpty)
        #expect(try world.stored(world.id)?.closure == nil, "asking wrote something")
    }

    @Test("with no cancellation writer the foot's Cancel this invoice is drawn and cannot be pressed, as the menu's entry is greyed")
    func noWriterTheFootsWordIsUnpressable() async throws {
        let world = try Self.world()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, heard: Heard(), edits: edits, writer: nil))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)

        var disabled: Bool?
        try await shell.inspection.inspect { view in
            disabled = try view.find(InvoiceScreenView.self).find(button: "Cancel this invoice").isDisabled()
        }
        #expect(disabled == true)
        #expect(edits.cancelInvoice == nil)
    }

    @Test("with no cancellation writer the menu is given no action, and pressing nothing opens no panel")
    func noWriterNoAction() async throws {
        let world = try Self.world()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, heard: Heard(), edits: edits, writer: nil))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)

        let seen = try await Self.look(at: shell)
        #expect(seen.state == "Invoice 1042", "the invoice did not open, so nothing was judged")
        #expect(edits.cancelInvoice == nil)
        #expect(seen.panel == nil)
    }
}
