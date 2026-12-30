import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#914, PRD 2 and 2a. File > New invoice ON SCREEN: the draft it makes opens on
/// the invoice screen, its head offers an existing client and the date of the
/// work, each choice is written and read back, and leaving a draft nobody gave a
/// client removes it.
///
/// OVER A REAL STORE IN MEMORY AND THE REAL WRITER, through the shell `RootView`
/// builds, so the hops from the command to the screen and from the head to
/// `FromScratchDrafter` are the app's own. The one hop no test can drive is the menu
/// entry's own press, declared on the app's scene; the last case reads that entry
/// off the real menu bar.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct NewInvoiceScreenTests {

    /// Noon in New York on 2026-11-12.
    private static let noon = Date(timeIntervalSince1970: 1_794_502_800)
    private static let today = BusinessDate.stamping(noon)

    /// The window the app builds, over a store that lives as long as the test.
    struct World {
        let container: ModelContainer
        let source: InvoiceListSource
        let command: NewInvoiceCommand
        let problems: ProblemsStore
        let rail: ShellPresenter
        let shell: ShellView
        let clients: [PersistentIdentifier]
        let writes: Writes
    }

    /// The head's writes as the shell asked for them, counted in and out, so a
    /// test can wait for the ones in flight by name.
    @MainActor
    final class Writes {
        private(set) var asked = 0
        private(set) var answered = 0
        func begin() { asked += 1 }
        func end() { answered += 1 }

        /// Waits until every write asked for has answered.
        func settled() async throws {
            var tries = 0
            while answered != asked, tries < 300 {
                try await Task.sleep(nanoseconds: 10_000_000)
                tries += 1
            }
            try #require(answered == asked, "a write the shell asked for never answered")
        }
    }

    /// - Parameters:
    ///   - stored: a store made beforehand with `store(clients:)`, for a case that
    ///     needs an invoice in the list the window is built with. The window reads
    ///     its list once, as it is built.
    ///   - refusing: where given, every change from the head that `refusingWhere`
    ///     picks is refused with this sentence in place of being written.
    ///   - holdingDates: where given, a date of the work is held unanswered until
    ///     the case answers it, and nothing is written.
    ///   - writesLines: whether a line can be written, which is what opens a new draft
    ///     on its Photography line.
    ///   - edits: where given, the window has the Edit menu and a writer for
    ///     Delete this draft, which is what the menu's entry opens the panel with.
    private static func world(clients names: [String] = ["Gallery Nine", "Larkspur Strings"],
                              over stored: (ModelContainer, [PersistentIdentifier])? = nil,
                              refusing: String? = nil,
                              refusingWhere: @escaping (FromScratchChange) -> Bool = { $0 != .left },
                              holdingDates: WritersReachTheScreenTests.HeldAnswers? = nil,
                              edits: InvoiceEditCommand? = nil,
                              writesLines: Bool = false,
                              showing destination: Destination = .invoices) throws -> World {
        let (container, clients) = try stored ?? store(clients: names)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let source = InvoiceListSource(over: container, problems: problems, now: { noon })
        let command = NewInvoiceCommand()
        let writes = Writes()
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let rail = ShellPresenter(selected: destination, rosterHasWork: { true })
        let root = RootView(
            presenter: LaunchPresenter(store: problems), store: problems, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: rail,
            invoices: source.list,
            openInvoice: { id in source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil) },
            writeLine: !writesLines ? nil : { invoice, type, price in
                do {
                    try await InvoiceLineWriter(modelContainer: container)
                        .addLine(ofType: type, price: price, to: invoice, on: today)
                    return nil
                } catch {
                    return "\(error)"
                }
            },
            writePayment: { _, _ in nil },
            writeCleared: { _ in nil },
            writeDeletion: edits == nil ? nil : { _, _ in nil },
            edits: edits,
            writeFromScratch: { invoice, change in
                writes.begin()
                defer { writes.end() }
                if case .workDay = change, let holdingDates { return await holdingDates.hold() }
                if let refusing, refusingWhere(change) { return refusing }
                do {
                    try await FromScratchDrafter(modelContainer: container).apply(change, to: invoice)
                    return nil
                } catch let refusal as FromScratchChangeRefusal {
                    return refusal.sentence
                } catch {
                    return "\(error)"
                }
            },
            newInvoice: command,
            quitting: SavesBeforeQuitting())
        let shell = try root.inspect().find(ShellView.self).actualView()
        return World(container: container, source: source, command: command, problems: problems,
                     rail: rail, shell: shell, clients: clients, writes: writes)
    }

    /// A store holding these clients, each one a draft can be reviewed for.
    private static func store(clients names: [String]) throws -> (ModelContainer, [PersistentIdentifier]) {
        let container = try OvationSchema.container(inMemory: true)
        var made: [Client] = []
        for name in names {
            let client = Client(name: name, taxStatus: .notExempt)
            client.setEmail("accounts@\(name.lowercased().filter(\.isLetter)).example")
            container.mainContext.insert(client)
            made.append(client)
        }
        try container.mainContext.save()
        return (container, made.map(\.persistentModelID))
    }

    @MainActor
    final class Found {
        var screen: InvoiceScreenView?
        var words: [String] = []
        var buttons: [String] = []
        var panel: AnotherDatePanel?
    }

    /// The invoice screen as the shell draws it now, or nil while the list is showing.
    private static func current(in shell: ShellView) async throws -> InvoiceScreenView? {
        let found = Found()
        try await shell.inspection.inspect { view in
            found.screen = try? view.find(InvoiceScreenView.self).actualView()
        }
        return found.screen
    }

    /// Waits on a condition of the screen and gives up at a bound, so a change that
    /// never arrives fails with its name in place of a stalled run.
    private static func screen(in shell: ShellView, _ what: Comment,
                               where holds: (InvoiceScreenView) -> Bool) async throws
        -> InvoiceScreenView {
        var found = try await current(in: shell)
        var tries = 0
        while !(found.map(holds) ?? false), tries < 300 {
            try await Task.sleep(nanoseconds: 10_000_000)
            found = try await current(in: shell)
            tries += 1
        }
        let screen = try #require(found, what)
        try #require(holds(screen), what)
        return screen
    }

    /// Waits for the list to be showing again.
    private static func closed(in shell: ShellView) async throws {
        var open = try await current(in: shell) != nil
        var tries = 0
        while open, tries < 300 {
            try await Task.sleep(nanoseconds: 10_000_000)
            open = try await current(in: shell) != nil
            tries += 1
        }
        try #require(!open, "the invoice screen never closed")
    }

    private static func invoices(in container: ModelContainer) throws -> [Invoice] {
        try ModelContext(container).fetch(FetchDescriptor<Invoice>())
    }

    /// Waits until the store holds this many invoices.
    private static func settle(_ container: ModelContainer, at count: Int) async throws {
        var tries = 0
        while try invoices(in: container).count != count, tries < 300 {
            try await Task.sleep(nanoseconds: 10_000_000)
            tries += 1
        }
    }

    /// One choice made in the head, the way its lists and its panel make one.
    private static func choose(_ change: FromScratchChange, on screen: InvoiceScreenView) throws {
        let write = try #require(screen.changeFromScratch, "the head was given no way to write")
        write(change)
    }

    /// Presses New invoice the way the menu does, and answers the screen it opened.
    private static func pressNewInvoice(in world: World) async throws -> InvoiceScreenView {
        let before = world.command.asked
        await world.command.press(now: noon, container: world.container,
                                  problems: world.problems)?.value
        let asked = try #require(world.command.asked, "the press made no draft")
        try #require(asked != before, "the press asked for the draft that was already asked for")
        return try await Self.screen(in: world.shell, "the new draft never reached the invoice screen") {
            $0.presenter.editMenuFacts.id == asked && $0.presenter.fromScratch != nil
        }
    }

    private static func words(of shell: ShellView) async throws -> Found {
        let found = Found()
        try await shell.inspection.inspect { view in
            let heading = try view.find(FromScratchHeading.self)
            found.words = heading.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            found.buttons = heading.findAll(ViewType.Button.self)
                .compactMap { try? $0.labelView().text().string() }
        }
        return found
    }

    // MARK: Command N

    @Test("a draft from scratch offers its clients in name order, whatever order the store holds them in")
    func theClientChoicesAreInNameOrder() async throws {
        let world = try Self.world(clients: ["Larkspur Strings", "Gallery Nine"], showing: .invoices)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }

        let screen = try await Self.pressNewInvoice(in: world)

        #expect(screen.presenter.fromScratch?.clients?.map(\.name) == ["Gallery Nine", "Larkspur Strings"])
    }

    @Test("New invoice opens the draft it made on the invoice screen, whatever screen was showing, with a client and a date to choose")
    func newInvoiceOpensItsDraftOnTheInvoiceScreen() async throws {
        // ON THE CLIENTS SCREEN, so the case sees New invoice bring the invoices back.
        let world = try Self.world(showing: .clients)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        #expect(world.rail.selected == .clients)

        let screen = try await Self.pressNewInvoice(in: world)

        #expect(world.rail.selected == .invoices)
        #expect(try Self.invoices(in: world.container).map(\.persistentModelID) == [world.command.asked].compactMap { $0 })
        #expect(screen.presenter.client == "No client")
        #expect(screen.presenter.fromScratch?.clients?.map(\.name) == ["Gallery Nine", "Larkspur Strings"])
        #expect(screen.presenter.shoots.isEmpty, "a draft from scratch was given shoot times")
        let head = try await Self.words(of: world.shell)
        #expect(head.words.contains("No client"))
        #expect(head.buttons == ["Choose", "Set the date of the work"])
        #expect(world.problems.open.isEmpty)
    }

    @Test("a draft from scratch whose first send may have gone out shows its client as text, with the date still to choose")
    func adraftThatMayHaveGoneShowsItsClientAsText() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        let id = try #require(world.command.asked)
        try Self.choose(.client(world.clients[0]), on: screen)
        try await world.writes.settled()
        _ = try await Self.screen(in: world.shell, "the client never reached the screen") {
            $0.presenter.client == "Gallery Nine"
        }
        #expect(try await Self.words(of: world.shell).buttons == ["Change", "Set the date of the work"])

        let context = ModelContext(world.container)
        let sending = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        sending.number = 1_042
        sending.recordSendState(.attempting(SendAttempt(destination: ["accounts@gallerynine.example"], copied: [],
                                                        wasRedirected: false, renderSHA256: "abc",
                                                        startedAt: Self.noon, document: nil)))
        try context.save()
        try await SendSettler(modelContainer: world.container).markNotSent(id)
        let open = try #require(try await Self.current(in: world.shell))
        try Self.choose(.workDay(try #require(BusinessCalendar.day(forKey: "2026-11-10"))), on: open)
        _ = try await Self.screen(in: world.shell, "the date never reached the screen") {
            $0.presenter.fromScratch?.workDay == "10 Nov 2026" && $0.presenter.state.contains("1042")
        }

        let head = try await Self.words(of: world.shell)
        #expect(head.words.contains("Gallery Nine"))
        #expect(head.buttons == ["10 Nov 2026"])
    }

    /// ovation#937. Through the shell the app builds, so the word in the empty
    /// client picker reaches the same move the rail's Clients entry makes.
    @Test("in a store with no clients, the client picker's way to the Clients screen takes the window there")
    func theemptyClientPickerGoesToClients() async throws {
        let world = try Self.world(clients: [], showing: .invoices)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }

        let screen = try await Self.pressNewInvoice(in: world)
        #expect(screen.presenter.fromScratch?.clients?.isEmpty == true,
                "the draft was not given an empty list of clients")
        let found = OpenClients()
        try await world.shell.inspection.inspect { view in
            found.press = try view.find(FromScratchHeading.self).actualView().openClients
        }
        let press = try #require(found.press, "the heading was given no way to the Clients screen")

        press()

        #expect(world.rail.selected == .clients)
    }

    @MainActor
    final class OpenClients {
        var press: (() -> Void)?
    }

    @Test("Review is not offered on the new draft, and the foot says the gate's sentence for what is missing first")
    func theNewDraftIsRefusedReviewAtTheFoot() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }

        let screen = try await Self.pressNewInvoice(in: world)

        #expect(!screen.presenter.mayReview)
        let said = ReviewGate.sentence(for: .workDateNotGiven)
        #expect(screen.presenter.refusalAtTheFoot == said)
        let found = Found()
        try await world.shell.inspection.inspect { view in
            found.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        #expect(found.words.contains(said), "the foot did not say why Review is refused")
    }

    // MARK: choosing from the head

    @Test("a client and a date chosen in the head are written, and the head reads each back as its word")
    func whatTheHeadChoosesIsWrittenAndReadBack() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        var screen = try await Self.pressNewInvoice(in: world)
        let id = try #require(world.command.asked)

        try Self.choose(.client(world.clients[1]), on: screen)
        screen = try await Self.screen(in: world.shell, "the client never reached the head") {
            $0.presenter.client == "Larkspur Strings"
        }
        let workDay = try #require(BusinessCalendar.day(forKey: "2026-11-10"))
        try Self.choose(.workDay(workDay), on: screen)
        screen = try await Self.screen(in: world.shell, "the date never reached the head") {
            $0.presenter.fromScratch?.workDay == "10 Nov 2026"
        }

        let written = try #require(try Self.invoices(in: world.container)
            .first { $0.persistentModelID == id })
        #expect(written.client?.name == "Larkspur Strings")
        #expect(written.invoiceDate == workDay)
        let head = try await Self.words(of: world.shell)
        #expect(head.words.contains("Larkspur Strings"))
        #expect(head.buttons == ["Change", "10 Nov 2026"])
        #expect(screen.refused == nil)
    }

    @Test("a change the writer refuses is said in the head, and the draft keeps what it had")
    func arefusedChangeIsSaidInTheHead() async throws {
        let refusal = FromScratchChangeRefusal.clientNotHeld.sentence
        let world = try Self.world(refusing: refusal)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)

        try Self.choose(.client(world.clients[0]), on: screen)

        let after = try await Self.screen(in: world.shell, "the refusal never reached the head") {
            $0.refused == refusal
        }
        #expect(after.presenter.client == "No client")
        let found = Found()
        try await world.shell.inspection.inspect { view in
            found.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        #expect(found.words.contains(refusal))
    }

    @Test("Set the date of the work opens the panel that asks for it, and a date saved there is the head's change")
    func theDateWordOpensThePanelForTheDateOfTheWork() async throws {
        let (container, id) = try Self.draftFromScratch()
        let source = InvoiceListSource(over: container, problems: ProblemsStore(journal: InMemoryProblemsJournal()),
                                       now: { Self.noon })
        defer { source.stop() }
        let presenter = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))
        final class Heard { var changes: [FromScratchChange] = [] }
        let heard = Heard()
        let screen = InvoiceScreenView(presenter: presenter, close: {},
                                       changeFromScratch: { heard.changes.append($0) })
        ViewHosting.host(view: screen)
        defer { ViewHosting.expel() }
        let found = Found()
        try await screen.inspection.inspect { view in
            found.panel = try? view.find(AnotherDatePanel.self).actualView()
        }
        #expect(found.panel == nil, "the panel was open before anything asked for it")

        try await screen.inspection.inspect { view in
            try view.find(button: "Set the date of the work").tap()
        }
        try await screen.inspection.inspect { view in
            let panel = try view.find(AnotherDatePanel.self)
            found.panel = try panel.actualView()
            found.words = panel.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }

        let panel = try #require(found.panel, "pressing Set the date of the work opened no panel")
        #expect(found.words.contains("The date of the work"))
        #expect(!found.words.contains("When this invoice is due"))
        let workDay = try #require(BusinessCalendar.day(forKey: "2026-11-10"))
        panel.save(workDay)
        #expect(heard.changes == [.workDay(workDay)])
    }

    /// A real Escape closes the panel for the date of the work as its Cancel does,
    /// with nothing written (ovation#1011).
    @Test("a real Escape closes the panel for the date of the work, writing nothing")
    func aRealEscapeClosesTheDateOfTheWork() async throws {
        let (container, id) = try Self.draftFromScratch()
        let source = InvoiceListSource(over: container, problems: ProblemsStore(journal: InMemoryProblemsJournal()),
                                       now: { Self.noon })
        defer { source.stop() }
        let presenter = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))
        final class Heard { var changes: [FromScratchChange] = [] }
        let heard = Heard()
        let screen = InvoiceScreenView(presenter: presenter, close: {},
                                       changeFromScratch: { heard.changes.append($0) })
        let window = RealClick.host(screen, size: CGSize(width: 1064, height: 760))
        try await screen.inspection.inspect { view in
            try view.find(button: "Set the date of the work").tap()
        }
        let found = Found()
        func panelIsOpen() async throws -> Bool {
            try await screen.inspection.inspect { view in
                found.panel = try? view.find(AnotherDatePanel.self).actualView()
            }
            return found.panel != nil
        }
        #expect(try await RealKey.eventually { try await panelIsOpen() },
                "Set the date of the work opened no panel, so Escape has nothing to close")

        #expect(RealKey.escape(in: window) != .notSent)

        #expect(try await RealKey.eventually { !(try await panelIsOpen()) },
                "a real Escape did not close the panel for the date of the work")
        #expect(heard.changes.isEmpty)
    }

    // MARK: the date of the work and what the writer answers (ovation#994)

    /// The date panel as the hosted screen draws it now, and every sentence the
    /// screen is drawing with it.
    private static func datePanel(in shell: ShellView) async throws -> Found {
        let found = Found()
        try await shell.screenInspection.inspect { view in
            found.panel = try? view.find(AnotherDatePanel.self).actualView()
            found.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        return found
    }

    /// Waits on a condition of the panel and gives up at a bound.
    private static func datePanel(in shell: ShellView,
                                  until holds: (Found) -> Bool) async throws -> Found {
        var found = try await datePanel(in: shell)
        var tries = 0
        while !holds(found), tries < 300 {
            try await Task.sleep(nanoseconds: 10_000_000)
            found = try await datePanel(in: shell)
            tries += 1
        }
        return found
    }

    /// A new draft on screen with the panel for the date of the work open over it.
    private static func askingForTheDate(in world: World) async throws -> AnotherDatePanel {
        _ = try await Self.pressNewInvoice(in: world)
        try await world.shell.screenInspection.inspect { view in
            try view.find(button: "Set the date of the work").tap()
        }
        return try #require(try await Self.datePanel(in: world.shell).panel,
                            "Set the date of the work opened no panel")
    }

    @Test("Save in the panel for the date of the work leaves the panel open until the screen is told the date was saved")
    func theDatePanelWaitsForItsAnswer() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let workDay = try #require(BusinessCalendar.day(forKey: "2026-11-10"))
        let invoice = Invoice.draft(for: nil, kind: .fromScratchBeforeItHasALine, workDay: workDay,
                                    at: Money(dollars: 250), createdOn: Self.today)
        container.mainContext.insert(invoice)
        try container.mainContext.save()
        let source = InvoiceListSource(over: container, problems: ProblemsStore(journal: InMemoryProblemsJournal()),
                                       now: { Self.noon })
        defer { source.stop() }
        let presenter = try #require(source.screen(for: invoice.persistentModelID, footer: .fixed,
                                                   launch: .beforeAnyFixture, documentsRoot: nil))
        final class Heard { var changes: [FromScratchChange] = [] }
        let heard = Heard()
        // Nothing answers: the changes are only heard.
        let screen = InvoiceScreenView(presenter: presenter, close: {},
                                       changeFromScratch: { heard.changes.append($0) })
        ViewHosting.host(view: screen)
        defer { ViewHosting.expel() }
        try await screen.inspection.inspect { view in
            try view.find(button: "10 Nov 2026").tap()
        }
        try await screen.inspection.inspect { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        let found = Found()
        try await screen.inspection.inspect { view in
            found.panel = try? view.find(AnotherDatePanel.self).actualView()
        }

        #expect(heard.changes == [.workDay(workDay)])
        #expect(found.panel != nil, "the panel closed before its save was answered")
    }

    @Test("a date of the work the writer refuses leaves its panel open, with the refusal said in it and nowhere else")
    func arefusedDateOfTheWorkStaysInThePanel() async throws {
        let refusal = FromScratchChangeRefusal.carriesTheClientsMoney.sentence
        let world = try Self.world(refusing: refusal)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let panel = try await Self.askingForTheDate(in: world)

        // As the panel's own Save does once it has read the date (DueDateControlTests
        // holds that).
        panel.save(try #require(BusinessCalendar.day(forKey: "2026-11-10")))
        let refused = try await Self.datePanel(in: world.shell) { $0.panel?.refused == refusal }

        #expect(refused.panel != nil, "a refused date closed the panel as though it was saved")
        #expect(refused.panel?.refused == refusal)
        #expect(refused.words.filter { $0 == refusal }.count == 1)

        // Cancelled, the refusal has been read and is not said again in the head,
        // nor when the panel is opened again.
        try await world.shell.screenInspection.inspect { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Cancel").tap()
        }
        let cancelled = try await Self.datePanel(in: world.shell) { $0.panel == nil }
        #expect(cancelled.panel == nil)
        #expect(!cancelled.words.contains(refusal))
        try await world.shell.screenInspection.inspect { view in
            try view.find(button: "Set the date of the work").tap()
        }
        let reopened = try await Self.datePanel(in: world.shell) { $0.panel != nil }
        #expect(reopened.panel != nil, "the panel did not open again")
        #expect(reopened.panel?.refused == nil)
    }

    @Test("a second Save of the date of the work while the first is with the writer asks the writer once")
    func asecondSaveOfTheDateOfTheWorkIsIgnored() async throws {
        let dates = WritersReachTheScreenTests.HeldAnswers()
        let world = try Self.world(holdingDates: dates)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let panel = try await Self.askingForTheDate(in: world)
        let workDay = try #require(BusinessCalendar.day(forKey: "2026-11-10"))

        panel.save(workDay)
        await dates.arrived()
        #expect(try await Self.current(in: world.shell)?.waiting.date.isOut == true)
        panel.save(workDay)
        #expect(try await Self.datePanel(in: world.shell).panel != nil)
        #expect(world.writes.asked == 1, "a second press asked the writer again")

        dates.answer()
        let saved = try await Self.datePanel(in: world.shell) { $0.panel == nil }
        #expect(saved.panel == nil, "the one answer did not close the panel")
        #expect(world.writes.asked == 1, "a second press asked the writer again")
    }

    /// THE HEAD SAYS ITS LAST WRITE'S REFUSAL AND NO OLDER ONE, whichever of its
    /// controls each write came from.
    @Test("a date of the work the writer accepts clears the refusal of a client the head was saying")
    func anAcceptedDateClearsTheHeadsRefusal() async throws {
        let refusal = FromScratchChangeRefusal.clientNotHeld.sentence
        let world = try Self.world(refusing: refusal, refusingWhere: {
            if case .client = $0 { return true }
            return false
        })
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        try Self.choose(.client(world.clients[0]), on: screen)
        _ = try await Self.screen(in: world.shell, "the refusal never reached the head") { $0.refused == refusal }

        try Self.choose(.workDay(try #require(BusinessCalendar.day(forKey: "2026-11-10"))), on: screen)
        let dated = try await Self.screen(in: world.shell, "the head never read the date back") {
            $0.presenter.fromScratch?.workDay == "10 Nov 2026"
        }

        #expect(dated.refused == nil, "the head still says a refusal older than its last write")
        #expect(!(try await Self.datePanel(in: world.shell).words.contains(refusal)))
    }

    @Test("a client the writer accepts clears the refusal of a date of the work the head was saying")
    func anAcceptedChangeClearsADatesRefusal() async throws {
        let refusal = FromScratchChangeRefusal.carriesTheClientsMoney.sentence
        let world = try Self.world(refusing: refusal, refusingWhere: {
            if case .workDay = $0 { return true }
            return false
        })
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        // With no panel open, as a refusal that outlives its panel is held.
        try Self.choose(.workDay(try #require(BusinessCalendar.day(forKey: "2026-11-10"))), on: screen)
        _ = try await Self.screen(in: world.shell, "the refusal never reached the screen") { $0.waiting.date.refused == refusal }
        #expect(try await Self.datePanel(in: world.shell).words.filter { $0 == refusal }.count == 1)

        try Self.choose(.client(world.clients[0]), on: screen)
        let chosen = try await Self.screen(in: world.shell, "the head never read the client back") {
            $0.presenter.client == "Gallery Nine"
        }

        #expect(chosen.waiting.date.refused == nil, "the head still says a refusal older than its last write")
        #expect(!(try await Self.datePanel(in: world.shell).words.contains(refusal)))
    }

    @Test("a date of the work the writer accepts closes its panel, and the head reads the date back")
    func anAcceptedDateOfTheWorkClosesThePanel() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let panel = try await Self.askingForTheDate(in: world)

        panel.save(try #require(BusinessCalendar.day(forKey: "2026-11-10")))
        let saved = try await Self.datePanel(in: world.shell) { $0.panel == nil }

        #expect(saved.panel == nil, "an accepted date left the panel open")
        let head = try await Self.screen(in: world.shell, "the head never read the date back") {
            $0.presenter.fromScratch?.workDay == "10 Nov 2026"
        }
        #expect(head.waiting.date.refused == nil)
    }

    // MARK: the lists, as the one list draws them

    /// The popover each list is presented in is its own window, beyond a view tree
    /// test, so the translation into the list and back is the part a test can hold.
    @Test("each client becomes a row under its own identity, so two clients of one name write the one that was pressed")
    func eachClientRowFindsItsOwnClientBack() async throws {
        let world = try Self.world(clients: ["Gallery Nine", "Larkspur Strings", "Gallery Nine"])
        defer { world.source.stop() }
        await world.command.press(now: Self.noon, container: world.container,
                                  problems: world.problems)?.value
        let id = try #require(world.command.asked)
        let head = try #require(world.source.screen(for: id, footer: .fixed,
                                                    launch: .beforeAnyFixture, documentsRoot: nil)?.fromScratch)

        let clients = try #require(head.clients)
        let rows = FromScratchHeading.clientRows(for: clients)

        #expect(rows.map(\.says) == ["Gallery Nine", "Gallery Nine", "Larkspur Strings"])
        #expect(Set(rows.map(\.id)).count == 3, "two rows share an identity")
        for (row, client) in zip(rows, clients) {
            #expect(FromScratchHeading.change(choosing: row, among: clients) == .client(client.id))
        }
        #expect(Set(clients.map(\.id)) == Set(world.clients))
    }

    // MARK: leaving

    @Test("Back to the list on a new draft with no client removes the draft from the store")
    func backToTheListDiscardsADraftWithNoClient() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        try Self.choose(.workDay(try #require(BusinessCalendar.day(forKey: "2026-11-10"))), on: screen)
        let dated = try await Self.screen(in: world.shell, "the date never reached the head") {
            $0.presenter.fromScratch?.workDay == "10 Nov 2026"
        }
        #expect(try Self.invoices(in: world.container).count == 1)

        dated.close()

        try await Self.settle(world.container, at: 0)
        #expect(try Self.invoices(in: world.container).isEmpty, "the draft nobody gave a client is still there")
        try await Self.closed(in: world.shell)
    }

    @Test("Back to the list on a new draft that has a client keeps the draft")
    func backToTheListKeepsADraftWithAClient() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        try Self.choose(.client(world.clients[0]), on: screen)
        let chosen = try await Self.screen(in: world.shell, "the client never reached the head") {
            $0.presenter.client == "Gallery Nine"
        }

        chosen.close()

        try await Self.closed(in: world.shell)
        // A DISCARD WOULD BE A WRITE IN A TASK OF ITS OWN, started by the close.
        // That task was queued on the main actor before this one, so it has asked
        // for its write by the time this one has run, and the write is then waited
        // for by name.
        await Task { @MainActor in }.value
        try await world.writes.settled()
        #expect(try Self.invoices(in: world.container).map(\.persistentModelID) == [world.command.asked].compactMap { $0 })
    }

    /// A line typed by hand, through the line writer the invoice screen uses.
    private static func addLine(_ amount: Money, to id: PersistentIdentifier,
                                in container: ModelContainer) async throws {
        let context = container.mainContext
        let type = ServiceType(name: "Print, 16 by 20", role: .ordinary, defaultUnitAmount: amount)
        context.insert(type)
        try context.save()
        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: type.persistentModelID, price: .amount(amount), to: id, on: .stamping(Self.noon))
    }

    @Test("Back to the list on a new draft with no client and a line on it keeps the draft and its line")
    func backToTheListKeepsADraftWithNoClientAndALine() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        let id = try #require(world.command.asked)
        try await Self.addLine(Money(dollars: 400), to: id, in: world.container)

        screen.close()

        try await Self.closed(in: world.shell)
        await Task { @MainActor in }.value
        try await world.writes.settled()
        #expect(world.writes.asked == 1, "the shell never told the writer the draft was left, so nothing was decided")
        let kept = try Self.invoices(in: world.container)
        #expect(kept.map(\.persistentModelID) == [id], "a draft with a line on it was thrown away")
        #expect(kept.first?.lineItems.count == 1)
    }

    @Test("hours still in their field as a new draft with no client is left keep it, with its line, and no hours throw it away",
          arguments: ["2", "", "two"])
    func leavingKeepsTheHoursTyped(_ typed: String) async throws {
        let stored = try Self.store(clients: ["Gallery Nine"])
        for type in ServiceType.startingList() { stored.0.mainContext.insert(type) }
        try stored.0.mainContext.save()
        let world = try Self.world(over: stored, writesLines: true)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        try await world.shell.screenInspection.inspect { view in
            let fields = try view.find(AddingLineRow.self).findAll(ViewType.TextField.self)
            #expect(try fields.map { try $0.input() } == ["", "$250.00"], "the new draft opened with no Photography line")
            try #require(fields.first).setInput(typed)
        }

        screen.close()

        try await Self.closed(in: world.shell)
        try #require(try await RealKey.eventually { world.writes.asked == 1 }, "the writer never heard the draft was left")
        try await world.writes.settled()
        let kept = try Self.invoices(in: world.container)
        if typed == "2" {
            #expect(kept.count == 1, "the hours typed were thrown away with the draft")
            #expect(kept.first?.lineItems.map(\.billedHours) == [Hours(whole: 2)])
            #expect(kept.first?.subtotal == .priced(Money(dollars: 500)))
        } else {
            #expect(kept.isEmpty, "a line with no hours kept a draft nobody gave a client")
        }
    }

    @Test("a second New invoice over a draft with no client and a line on it keeps that draft")
    func asecondNewInvoiceKeepsADraftWithALine() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        _ = try await Self.pressNewInvoice(in: world)
        let first = try #require(world.command.asked)
        try await Self.addLine(Money(dollars: 400), to: first, in: world.container)

        _ = try await Self.pressNewInvoice(in: world)

        let second = try #require(world.command.asked)
        await Task { @MainActor in }.value
        try await world.writes.settled()
        #expect(world.writes.asked == 1, "the shell never told the writer the first draft was left")
        #expect(Set(try Self.invoices(in: world.container).map(\.persistentModelID)) == [first, second])
    }

    // MARK: coming back to one from the list

    @Test("a kept draft with a line and no client says No client on its row and offers Choose in place of Send, and pressing it opens that draft with its client still to choose")
    func chooseAClientOnAKeptDraftOpensIt() async throws {
        let stored = try Self.store(clients: ["Gallery Nine"])
        let id = try await FromScratchDrafter(modelContainer: stored.0)
            .draft(for: nil, workDay: BusinessCalendar.day(forKey: "2026-11-10"),
                   at: Pricing.standardHourlyRate, on: Self.today)
        try await Self.addLine(Money(dollars: 400), to: id, in: stored.0)
        let world = try Self.world(over: stored)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        #expect(try await Self.current(in: world.shell) == nil, "an invoice was open before anything was pressed")

        let found = Found()
        try await world.shell.inspection.inspect { view in
            found.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            found.buttons = view.findAll(ViewType.Button.self)
                .compactMap { try? $0.labelView().text().string() }
            try view.find(button: InvoiceListPresenter.Action.chooseAClient).tap()
        }
        #expect(found.words.contains("No client"), "the row does not say the draft has no client")
        #expect(!found.buttons.contains(InvoiceListPresenter.Action.send),
                "Send was offered on a draft with nobody to send it to")

        let screen = try await Self.screen(in: world.shell, "Choose opened no draft") {
            $0.presenter.editMenuFacts.id == id
        }
        #expect(screen.presenter.client == "No client")
        #expect(screen.presenter.fromScratch?.clientIsChosen == false)
        #expect(screen.presenter.lines.count == 1)
        let head = try await Self.words(of: world.shell)
        #expect(head.buttons.contains(InvoiceListPresenter.Action.chooseAClient),
                "the head does not offer the word the row was pressed on")
    }

    @Test("Add date on the list's row for a draft from scratch opens that draft on the invoice screen, where the date of the work is offered")
    func addDateOnADraftFromScratchOpensItWhereTheDateIsSet() async throws {
        let stored = try Self.store(clients: ["Gallery Nine"])
        let id = try await FromScratchDrafter(modelContainer: stored.0)
            .draft(for: stored.1[0], workDay: nil, at: Pricing.standardHourlyRate,
                   on: Self.today)
        let world = try Self.world(over: stored)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        #expect(try await Self.current(in: world.shell) == nil, "an invoice was open before anything was pressed")

        try await world.shell.inspection.inspect { view in
            try view.find(button: InvoiceListPresenter.Action.addDate).tap()
        }

        let screen = try await Self.screen(in: world.shell, "Add date opened no draft from scratch") {
            $0.presenter.editMenuFacts.id == id && $0.presenter.fromScratch != nil
        }
        #expect(screen.presenter.client == "Gallery Nine")
        let head = try await Self.words(of: world.shell)
        #expect(head.buttons.contains("Set the date of the work"))
    }

    @Test("a draft with no line offers Add a line on its row in place of Send, and pressing it opens that draft on the invoice screen")
    func addALineOnADraftWithNoLineOpensIt() async throws {
        let stored = try Self.store(clients: ["Gallery Nine"])
        let id = try await FromScratchDrafter(modelContainer: stored.0)
            .draft(for: stored.1[0], workDay: BusinessCalendar.day(forKey: "2026-11-10"),
                   at: Pricing.standardHourlyRate, on: Self.today)
        let world = try Self.world(over: stored)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        #expect(try await Self.current(in: world.shell) == nil, "an invoice was open before anything was pressed")

        let found = Found()
        try await world.shell.inspection.inspect { view in
            found.buttons = view.findAll(ViewType.Button.self)
                .compactMap { try? $0.labelView().text().string() }
            try view.find(button: InvoiceListPresenter.Action.addALine).tap()
        }
        #expect(!found.buttons.contains(InvoiceListPresenter.Action.send),
                "Send was offered on a draft with nothing to send")

        let screen = try await Self.screen(in: world.shell, "Add a line opened no draft") {
            $0.presenter.editMenuFacts.id == id
        }
        #expect(screen.presenter.client == "Gallery Nine")
        #expect(screen.presenter.lines.isEmpty, "the draft opened already has a line")
    }

    @Test("a second New invoice leaves the first draft, which had no client, and opens its own")
    func asecondNewInvoiceLeavesTheFirst() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        _ = try await Self.pressNewInvoice(in: world)
        let first = try #require(world.command.asked)

        _ = try await Self.pressNewInvoice(in: world)

        let second = try #require(world.command.asked)
        #expect(second != first)
        try await Self.settle(world.container, at: 1)
        #expect(try Self.invoices(in: world.container).map(\.persistentModelID) == [second])
    }

    /// What the invoice screen holds AS IT IS ON SCREEN: which invoice, and whether
    /// its date panel is open. Read through the hook the shell hands its screen,
    /// because a screen read out of the shell's body has state that was never
    /// installed, and its panel reads as closed whatever is on screen.
    private static func onScreen(in shell: ShellView) async throws
        -> (invoice: PersistentIdentifier, panelIsOpen: Bool) {
        let found = Found()
        try await shell.screenInspection.inspect { view in
            found.screen = try view.actualView()
            found.panel = try? view.find(AnotherDatePanel.self).actualView()
        }
        let screen = try #require(found.screen, "no invoice screen is on screen")
        return (screen.presenter.editMenuFacts.id, found.panel != nil)
    }

    @Test("New invoice pressed over an open draft starts the new draft's screen with nothing the last one left open: a date panel open on the first is closed on the second")
    func anewDraftsScreenKeepsNothingTheLastOneLeftOpen() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        _ = try await Self.pressNewInvoice(in: world)
        let first = try #require(world.command.asked)
        try await world.shell.screenInspection.inspect { view in
            try view.find(button: "Set the date of the work").tap()
        }
        let before = try await Self.onScreen(in: world.shell)
        try #require(before.invoice == first)
        try #require(before.panelIsOpen, "the panel never opened on the first draft, so nothing below is measured")

        _ = try await Self.pressNewInvoice(in: world)

        let second = try #require(world.command.asked)
        var after = try await Self.onScreen(in: world.shell)
        var tries = 0
        while after.invoice != second, tries < 300 {
            try await Task.sleep(nanoseconds: 10_000_000)
            after = try await Self.onScreen(in: world.shell)
            tries += 1
        }
        try #require(after.invoice == second, "the screen on screen never became the second draft's")
        #expect(!after.panelIsOpen, "the second draft opened with the first draft's date panel over it")
    }

    // MARK: what the menu is told

    @Test("while the payment sheet is open the shell tells New invoice why it must wait, and stops when the sheet closes")
    func theShellTellsTheMenuWhileASheetIsOpen() async throws {
        let world = try Self.world()
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        let screen = try await Self.pressNewInvoice(in: world)
        #expect(world.command.whyItCannotRun(container: world.container) == nil)

        let payment = try #require(screen.payment, "the screen was given no payment controls")
        payment.open()
        for _ in 0..<300 where world.command.whyTheScreenIsBusy == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(world.command.whyItCannotRun(container: world.container)
                == "A payment is being recorded. Close it before starting a new invoice.")
        #expect(world.command.press(now: Self.noon, container: world.container,
                                    problems: world.problems) == nil)
        #expect(try Self.invoices(in: world.container).count == 1, "a draft was made under an open sheet")

        payment.close()
        for _ in 0..<300 where world.command.whyTheScreenIsBusy != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(world.command.whyItCannotRun(container: world.container) == nil)
    }

    @Test("while the Delete this draft panel is open New invoice is refused with the reason, a press makes no draft and leaves the panel over its draft, and the refusal stops when the panel closes")
    func newInvoiceIsRefusedOverTheDeletePanel() async throws {
        let edits = InvoiceEditCommand()
        let world = try Self.world(edits: edits)
        ViewHosting.host(view: world.shell)
        defer { ViewHosting.expel(); world.source.stop() }
        _ = try await Self.pressNewInvoice(in: world)
        let draft = try #require(world.command.asked)
        let ask = try #require(edits.askToDeleteTheDraft, "the shell gave the menu nothing to open")
        ask(draft)
        _ = try await Self.screen(in: world.shell, "the Delete this draft panel never opened") {
            $0.deletion?.isOpen == true
        }
        for _ in 0..<300 where world.command.whyTheScreenIsBusy == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(world.command.whyItCannotRun(container: world.container)
                == "The Delete this draft panel is open. Close it before starting a new invoice.")
        #expect(world.command.press(now: Self.noon, container: world.container,
                                    problems: world.problems) == nil)
        #expect(try Self.invoices(in: world.container).count == 1, "a draft was made under an open panel")
        let under = try #require(try await Self.current(in: world.shell), "the draft left the screen")
        #expect(under.presenter.editMenuFacts.id == draft, "another invoice took the draft's place")
        #expect(under.deletion?.isOpen == true, "the press closed the panel")

        try #require(under.deletion).close()
        for _ in 0..<300 where world.command.whyTheScreenIsBusy != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(world.command.whyItCannotRun(container: world.container) == nil)
    }

    // MARK: with nothing to write through

    /// A draft from scratch in a store of its own, with one client to choose.
    private static func draftFromScratch() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let client = Client(name: "Gallery Nine", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice.draft(for: nil, kind: .fromScratchBeforeItHasALine, workDay: nil,
                                    at: Money(dollars: 250), createdOn: today)
        context.insert(invoice)
        try context.save()
        return (container, invoice.persistentModelID)
    }

    @Test("with nowhere to write, the head says the two as words and offers no control")
    func withNoWriterTheHeadOffersNoControl() throws {
        let (container, id) = try Self.draftFromScratch()
        let source = InvoiceListSource(over: container, problems: ProblemsStore(journal: InMemoryProblemsJournal()),
                                       now: { Self.noon })
        defer { source.stop() }
        let presenter = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        let screen = InvoiceScreenView(presenter: presenter, close: {})

        #expect(throws: (any Error).self) { _ = try screen.inspect().find(FromScratchHeading.self) }
        let words = try screen.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        #expect(words.contains("No client"))
        #expect(words.contains("No date given"))
        let buttons = try screen.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        #expect(!buttons.contains("Choose"))
        #expect(!buttons.contains("Set the date of the work"))
    }

    // MARK: clients that could not be read

    /// The words and the buttons of the screen for a draft from scratch handed
    /// these clients, where nil is clients that could not be read.
    private static func drawn(clients: [Client]?) throws -> (words: [String], buttons: [String]) {
        let (container, id) = try draftFromScratch()
        let invoice = try #require(try container.mainContext.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: today, clients: clients, documentsRoot: nil)
        let screen = InvoiceScreenView(presenter: presenter, close: {}, changeFromScratch: { _ in })
        let words = try screen.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let buttons = try screen.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        return (words, buttons)
    }

    @Test("where the clients could not be read the head says so and where to look, offers no client to choose, and still offers the date")
    func clientsThatCouldNotBeReadAreSaidInTheHead() throws {
        let drawn = try Self.drawn(clients: nil)

        #expect(drawn.words.contains("The clients could not be read, so this invoice's client cannot be "
                                     + "chosen or changed here. What went wrong is at the foot of the rail."))
        #expect(!drawn.buttons.contains("Choose"), "a list that was never read was offered to choose from")
        #expect(!drawn.buttons.contains("Change"))
        #expect(drawn.buttons.contains("Set the date of the work"))
    }

    /// THE CONTROL. Clients that were read and are none is a different state, and
    /// the head must not say a read failed that did not.
    @Test("where the store holds no client the head offers Choose and says nothing could not be read")
    func astoreWithNoClientIsNotSaidToBeUnreadable() throws {
        let drawn = try Self.drawn(clients: [])

        #expect(drawn.buttons.contains("Choose"))
        #expect(!drawn.words.contains { $0.contains("could not be read") })
    }

    // MARK: the pictures

    private static var shotDirectory: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"]
            ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    /// The head as Dan meets it, new, filled in and with clients that could not be
    /// read, at the window and at half his screen, and the client list at a studio's
    /// count, which no two client fixture can show. The lists hang in popovers, which
    /// are windows of their own, so the client list is photographed by itself.
    @Test("the head of a draft from scratch and its client list are captured, and dark draws the same, or it says it captured nothing")
    func captureTheHead() async throws {
        guard let directory = Self.shotDirectory else {
            print("NEW INVOICE SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let names = (1...40).map { "Client number \($0) of the Hudson Valley" } + ["Gallery Nine"]
        let world = try Self.world(clients: names)
        defer { world.source.stop() }
        await world.command.press(now: Self.noon, container: world.container,
                                  problems: world.problems)?.value
        let id = try #require(world.command.asked)
        let blank = try #require(world.source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))
        let asMade = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        let unread = InvoiceScreenPresenter(invoice: asMade, footer: .fixed, launch: .beforeAnyFixture,
                                            today: Self.today, clients: nil, documentsRoot: nil)
        let drafter = FromScratchDrafter(modelContainer: world.container)
        try await drafter.apply(.client(try #require(world.clients.last)), to: id)
        try await drafter.apply(.workDay(try #require(BusinessCalendar.day(forKey: "2026-11-10"))), to: id)
        let filled = try #require(world.source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))

        var written = 0
        for (name, presenter) in [("new", blank), ("filled", filled), ("clients-unread", unread)] {
            for (width, size) in [("", CGSize(width: 856, height: 560)),
                                  ("-half-screen", CGSize(width: 556, height: 560))] {
                let file = directory.appending(path: "invoice-from-scratch-\(name)\(width).png")
                let dark = directory.appending(path: "dark-check-from-scratch-\(name)\(width).png")
                for (scheme, url) in [(ColorScheme.light, file), (.dark, dark)] {
                    try OffscreenShot.capture(
                        InvoiceScreenView(presenter: presenter, close: {},
                                          changeFromScratch: { _ in },
                                          addLine: { _, _ in }, createType: { _, _ in },
                                          review: {},
                                          history: .init(isOpen: false, marked: [], toggle: {})),
                        size: size, scheme: scheme, to: url)
                }
                try LightAndDark.expectSame(file, dark, called: "invoice from scratch \(name)\(width)")
                try FileManager.default.removeItem(at: dark)
                written += 1
            }
        }
        let head = try #require(blank.fromScratch)
        let held = try #require(head.clients)
        #expect(held.count == 41)
        let list = directory.appending(path: "invoice-from-scratch-client-list.png")
        try OffscreenShot.capture(
            FromScratchHeading.clientList(FromScratchHeading.clientRows(for: held), openClients: nil,
                                          choose: { _ in }),
            size: CGSize(width: 420, height: 400), scheme: .light, to: list)
        written += 1
        #expect(written == 7)
        print("NEW INVOICE SHOTS: wrote \(written) into \(directory.path)")
    }

    /// A draft kept with a line and no client, on its row in the list beside a
    /// draft that is ready to send, and open on its own screen, each at the window
    /// and at half the screen.
    @Test("a draft kept with a line and no client is captured in the list and on its screen, and dark draws the same, or it says it captured nothing")
    func captureADraftKeptWithNoClient() async throws {
        guard let directory = Self.shotDirectory else {
            print("KEPT DRAFT SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixture = try await Self.listWithAKeptDraft()
        defer { fixture.source.stop() }
        let list = fixture.list
        let screen = try #require(fixture.source.screen(for: fixture.kept, footer: .fixed,
                                                        launch: .beforeAnyFixture, documentsRoot: nil))

        var written = 0
        for (width, size) in [("", CGSize(width: 856, height: 560)),
                              ("-half-screen", CGSize(width: 556, height: 560))] {
            let pictures: [(String, AnyView)] = [
                ("list", AnyView(InvoiceListView(presenter: list, selected: .constant(nil),
                                                 open: { _ in }, review: { _ in }))),
                ("screen", AnyView(InvoiceScreenView(
                    presenter: screen, close: {}, changeFromScratch: { _ in },
                    addLine: { _, _ in }, createType: { _, _ in }, review: {},
                    history: .init(isOpen: false, marked: [], toggle: {})))),
            ]
            for (name, view) in pictures {
                let file = directory.appending(path: "kept-with-no-client-\(name)\(width).png")
                let dark = directory.appending(path: "dark-check-kept-with-no-client-\(name)\(width).png")
                try OffscreenShot.capture(view, size: size, scheme: .light, to: file)
                try OffscreenShot.capture(view, size: size, scheme: .dark, to: dark)
                try LightAndDark.expectSame(file, dark, called: "kept with no client \(name)\(width)")
                try FileManager.default.removeItem(at: dark)
                written += 1
            }
        }
        #expect(written == 4)
        print("KEPT DRAFT SHOTS: wrote \(written) into \(directory.path)")
    }

    /// A list of two drafts made from scratch on one day: one with a client and a
    /// line, which offers Send, and one kept with a line and no client.
    private static func listWithAKeptDraft() async throws
        -> (source: InvoiceListSource, list: InvoiceListPresenter, kept: PersistentIdentifier) {
        let stored = try Self.store(clients: ["Gallery Nine"])
        let drafter = FromScratchDrafter(modelContainer: stored.0)
        let day = try #require(BusinessCalendar.day(forKey: "2026-11-10"))
        let ready = try await drafter.draft(for: stored.1.first, workDay: day,
                                            at: Pricing.standardHourlyRate, on: Self.today)
        try await Self.addLine(Money(dollars: 250), to: ready, in: stored.0)
        let kept = try await drafter.draft(for: nil, workDay: day,
                                           at: Pricing.standardHourlyRate, on: Self.today)
        try await Self.addLine(Money(dollars: 400), to: kept, in: stored.0)
        #expect(try await drafter.leave(kept) == .keptBecauseItIsNoLongerBlank)

        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let source = InvoiceListSource(over: stored.0, problems: problems, now: { Self.noon })
        return (source, try #require(source.list), kept)
    }

    /// Where the rules across a written picture of the list fall, top to bottom, in
    /// its own pixels: each run of rows whose left edge is not the page's color.
    private static func rules(across file: URL) throws -> [Int] {
        let picture = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
        var rules: [Int] = []
        var onARule = false
        let page = try #require(picture.colorAt(x: 2, y: 0))
        for y in 0..<picture.pixelsHigh {
            let isRule = try #require(picture.colorAt(x: 2, y: y)) != page
            if isRule, !onARule { rules.append(y) }
            onARule = isRule
        }
        return rules
    }

    @Test("the row that waits on Choose is as tall as the row beside it that offers Send",
          arguments: [CGFloat(856), 556])
    func theRowWaitingOnAClientIsAsTallAsAnyOther(width: CGFloat) async throws {
        let fixture = try await Self.listWithAKeptDraft()
        defer { fixture.source.stop() }
        let actions = fixture.list.bands.flatMap(\.rows).compactMap(\.action)
        #expect(actions == [InvoiceListPresenter.Action.send, InvoiceListPresenter.Action.chooseAClient])
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "ovation-kept-draft-row-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "list.png")
        try OffscreenShot.capture(
            InvoiceListView(presenter: fixture.list, selected: .constant(nil),
                            open: { _ in }, review: { _ in }),
            size: CGSize(width: width, height: 560), scheme: .light, pixelsToAPoint: OffscreenShot.measuring, to: file)

        // The rule under the column header, then one under each row.
        let rules = try Self.rules(across: file)
        try #require(rules.count == 3, "the picture holds \(rules.count) rules, not the header's and two rows'")
        #expect(rules[1] - rules[0] == rules[2] - rules[1],
                "the two rows are \(rules[1] - rules[0]) and \(rules[2] - rules[1]) pixels tall")
    }

    /// The head's own corner of a written picture, as bytes: its two rows of
    /// words, clear of the words at the right at either width.
    private static func headCorner(of file: URL, drawnAt width: CGFloat) throws -> [UInt8] {
        try OffscreenShot.bytes(of: CGRect(x: 0, y: 0, width: 300, height: 68), in: file, drawnAt: width)
    }

    @Test("at half the screen the head's words draw as they do at the window's width, none cut short",
          arguments: [false, true])
    func theHeadIsNotCutShortAtHalfTheScreen(filled: Bool) async throws {
        // A NAME SHORTER THAN THE ROW UNDER IT, which is the case where the row
        // under it decides how wide the head is.
        let world = try Self.world(clients: ["Al Roe"])
        defer { world.source.stop() }
        await world.command.press(now: Self.noon, container: world.container,
                                  problems: world.problems)?.value
        let id = try #require(world.command.asked)
        if filled {
            let drafter = FromScratchDrafter(modelContainer: world.container)
            try await drafter.apply(.client(try #require(world.clients.first)), to: id)
            try await drafter.apply(.workDay(try #require(BusinessCalendar.day(forKey: "2026-11-10"))), to: id)
        }
        let presenter = try #require(world.source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: nil))
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "ovation-from-scratch-head-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var corners: [[UInt8]] = []
        for width in [CGFloat(856), 556] {
            let file = directory.appending(path: "head-\(Int(width)).png")
            try OffscreenShot.capture(
                InvoiceScreenView(presenter: presenter, close: {},
                                  changeFromScratch: { _ in },
                                  addLine: { _, _ in }, createType: { _, _ in },
                                  review: {},
                                  history: .init(isOpen: false, marked: [], toggle: {})),
                size: CGSize(width: width, height: 560), scheme: .light, to: file)
            corners.append(try Self.headCorner(of: file, drawnAt: width))
        }
        // Compared outside the expectation, which would otherwise print both pictures.
        let holdsWords = Set(corners[0]).count > 2
        #expect(holdsWords, "the corner compared holds no words, so the comparison says nothing")
        let drawTheSame = corners[0] == corners[1]
        #expect(drawTheSame, "the head draws differently at half the screen than at the window's width")
    }

    // MARK: the menu bar

    /// The entry is declared on the app's scene, which no test can build, so it is
    /// read off the menu bar of the app this test is hosted in.
    @Test("the File menu holds New invoice on Command N")
    func theFileMenuHoldsNewInvoiceOnCommandN() throws {
        let bar = try #require(NSApp.mainMenu, "the test host has no menu bar")
        let entries = bar.items.compactMap(\.submenu).flatMap(\.items)
            .filter { $0.title == NewInvoiceCommand.title }

        let entry = try #require(entries.first, "no menu holds \(NewInvoiceCommand.title)")
        #expect(entries.count == 1)
        #expect(entry.menu?.title == "File")
        #expect(entry.keyEquivalent == "n")
        #expect(entry.keyEquivalentModifierMask == .command)
        let onCommandN = bar.items.compactMap(\.submenu).flatMap(\.items)
            .filter { $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == .command }
        #expect(onCommandN.map(\.title) == [NewInvoiceCommand.title],
                "another entry answers Command N")
    }
}
