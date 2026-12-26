import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1017, PRD 1f. Deleting a test invoice, driven the way Dan drives it: the
/// invoice opened from its row, the Edit menu's action pressed, and the asking
/// panel answered, against a real store with the real writer.
///
/// IT STARTS AT `RootView`, for the reason `WritersReachTheScreenTests` gives: the
/// writer travels from the app through `RootView` and `ShellView` as a closure, and
/// a layer that forgets it draws exactly the screen of a launch that cannot write.
/// That suite counts `writeTestInvoiceDeletion` among RootView's writers and leaves
/// the pressing of it to this one, because it is reached through a panel on an
/// invoice whose sends all missed its client.
///
/// What the panel says at each step, as a value, is
/// `OvationTests/DeleteTestInvoiceTests.swift`. This holds that the value reaches
/// the screen, in order, and that pressing its words does what they say.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DeleteTestInvoicePanelTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)  // 12 Nov 2026
    private static let today = BusinessDate.stamping(noon)

    /// Which invoices the writer was asked to delete.
    @MainActor
    final class Heard {
        var deleted: [PersistentIdentifier] = []
    }

    /// One sent invoice in a store that lives as long as the test.
    struct World {
        let container: ModelContainer
        let context: ModelContext
        let invoice: Invoice
        var id: PersistentIdentifier { invoice.persistentModelID }

        func count() throws -> Int {
            try ModelContext(container).fetchCount(FetchDescriptor<Invoice>())
        }

        func sentRecords() throws -> Int {
            try ModelContext(container).fetchCount(FetchDescriptor<SentMessage>())
        }
    }

    /// Invoice 1042, sent once to `recipient`. Its client's address is
    /// booker@example.com, so the default is a send that missed the client.
    private static func world(sentTo recipient: String = "dan.own@icloud.example",
                              bookingKey: String? = nil) throws -> World {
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
        shoot.bookingKey = bookingKey
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                    describedAs: "Photography", for: shoot))
        invoice.number = 1_042
        let message = SentMessage(kind: .invoice, recipients: [recipient], copied: [], sentAt: noon,
                                  subject: "Invoice 1042", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                  document: nil, figures: nil)
        context.insert(message)
        message.invoice = invoice
        invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        try context.save()
        return World(container: container, context: context, invoice: invoice)
    }

    /// The writer the app gives the window: the real one, which also says what it
    /// was asked for. No documents folder, as a launch under test has none.
    private static func realWriter(_ world: World, _ heard: Heard)
        -> (PersistentIdentifier) async -> DeleteTestInvoice.Outcome {
        { invoice in
            heard.deleted.append(invoice)
            return await DeleteTestInvoice.run(on: invoice, container: world.container, documentsRoot: nil)
        }
    }

    /// The window the app builds, reading each screen from the store afresh as the
    /// app's own source does, with the deletion writer given or absent.
    private static func window(
        _ world: World, edits: InvoiceEditCommand,
        writer: ((PersistentIdentifier) async -> DeleteTestInvoice.Outcome)?,
        cancelling: ((PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome)? = nil,
        newInvoice: NewInvoiceCommand? = nil,
        reviewer: InvoiceReviewer? = nil,
        shell: ShellPresenter? = nil,
        clients: ClientsPresenter? = nil
    ) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let roster = RosterPresenter(clients: [blocking], write: { _, _ in })
        let container = world.container
        return RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: roster,
            shell: shell ?? ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [world.invoice], heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            openInvoice: { id in
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil)
            },
            writeCancellation: cancelling,
            writeTestInvoiceDeletion: writer,
            clients: clients,
            edits: edits,
            reviewer: reviewer,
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
        /// The invoice screen's state, or nil where no invoice is on screen.
        var state: String?
        var listIsShowing = false
        /// Whether the list's foot draws the sentence a delete came to.
        var listSaysItWasDeleted = false
        var listFoot: String?
        var reviewIsOpen = false
        /// Whether a client's page's foot draws it.
        var clientsPageSaysItWasDeleted = false
    }

    static let deletedSentence = "Test invoice 1042 deleted."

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
                seen.state = try screen.actualView().presenter.state
            }
            seen.listIsShowing = (try? view.find(InvoiceListView.self)) != nil
            seen.listFoot = Self.foot(ShellView.listFootID, in: view)
            seen.listSaysItWasDeleted = seen.listFoot == deletedSentence
            seen.reviewIsOpen = (try? view.find(ReviewSheet.self)) != nil
            seen.clientsPageSaysItWasDeleted = Self.foot(ShellView.clientsPageFootID, in: view) == deletedSentence
        }
        return seen
    }

    /// What the foot named `id` says, or nil where it says nothing.
    private static func foot(_ id: String, in view: InspectableView<ViewType.View<ShellView>>) -> String? {
        try? view.find(viewWithAccessibilityIdentifier: id).text().string()
    }

    /// Waits, at a bound, for what a press starts in a task of its own.
    private static func wait(in shell: ShellView, looks: Int = 300, until done: (Seen) -> Bool) async throws -> Seen {
        var seen = try await look(at: shell)
        for _ in 0..<looks where !done(seen) {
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
    private static func asked(
        _ world: World, edits: InvoiceEditCommand,
        writer: ((PersistentIdentifier) async -> DeleteTestInvoice.Outcome)?,
        newInvoice: NewInvoiceCommand? = nil
    ) async throws -> ShellView {
        let shell = try shell(of: window(world, edits: edits, writer: writer, newInvoice: newInvoice))
        ViewHosting.host(view: shell)
        try await open(world, in: shell)
        #expect(InvoiceEditCommand.offersToDeleteTheTestInvoice(edits.open),
                "the menu was not told a test invoice is open, so it draws no Delete test invoice")
        let ask = try #require(edits.deleteTestInvoice,
                               "the menu was given nothing to run for Delete test invoice")
        ask(world.id)
        return shell
    }

    // MARK: D2 to D4, the panel

    @Test("Delete test invoice opens the panel titled Delete test invoice 1042? with its one sentence, and Keep it then Delete it")
    func thePanelAsksTheSettledQuestion() async throws {
        let world = try Self.world()
        let shell = try await Self.asked(world, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, Heard()))
        defer { ViewHosting.expel() }

        let seen = try await Self.wait(in: shell) { $0.panel != nil }
        #expect(seen.words == ["Keep it", "Delete it"])
        #expect(seen.texts == ["Delete test invoice 1042?", "It and its sent email record are removed for good.",
                               "Keep it", "Delete it"],
                "the panel says something besides its title, its sentence and its buttons")
        #expect(seen.panel?.actions.last?.look == .destructive, "Delete it is not drawn as the word that destroys")
        #expect(try world.count() == 1, "asking deleted something")
    }

    @Test("Keep it closes the panel, the writer is asked for nothing and the invoice stays on screen")
    func keepItWritesNothing() async throws {
        let world = try Self.world()
        let heard = Heard()
        let shell = try await Self.asked(world, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Keep it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.panel == nil }
        #expect(seen.panel == nil, "Keep it left the panel open")
        #expect(seen.state == "Invoice 1042")
        #expect(heard.deleted.isEmpty)
        #expect(try world.count() == 1)
        #expect(try world.sentRecords() == 1)
    }

    // MARK: Delete it

    @Test("Delete it removes the invoice and its sent record, returns to the list, and the list says Test invoice 1042 deleted.")
    func deleteItRemovesAndReturnsToTheList() async throws {
        let world = try Self.world()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try await Self.asked(world, edits: edits, writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }
        let before = try await Self.wait(in: shell) { $0.panel != nil }
        #expect(before.state == "Invoice 1042", "no invoice was on screen, so leaving it proves nothing")
        #expect(!before.listSaysItWasDeleted, "the list said so before anything was deleted")

        try await Self.press("Delete it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.listSaysItWasDeleted }
        #expect(heard.deleted == [world.id])
        #expect(try world.count() == 0, "the invoice is still in the store")
        #expect(try world.sentRecords() == 0, "its sent email record is still in the store")
        #expect(seen.panel == nil, "the panel stayed open over nothing")
        #expect(seen.state == nil, "the deleted invoice is still on screen")
        #expect(seen.listIsShowing, "the screen did not return to the list")
        #expect(seen.listSaysItWasDeleted, "the list does not say what was done")
        #expect(edits.open == nil, "the Edit menu still describes the deleted invoice")
    }

    @Test("Delete it on a test invoice opened from its client's page returns to that page, which says Test invoice 1042 deleted. and the list does not")
    func deleteItFromAClientsPageReturnsThere() async throws {
        let world = try Self.world()
        let edits = InvoiceEditCommand()
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let clients = ClientsPresenter(clients: try world.context.fetch(FetchDescriptor<Client>()))
        let client = try #require(world.invoice.client?.id, "the invoice has no client")
        let shell = try Self.shell(of: Self.window(world, edits: edits, writer: Self.realWriter(world, Heard()),
                                                   shell: presenter, clients: clients))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await shell.inspection.inspect { view in
            try view.find(ClientsView.self).actualView().selected = client
        }
        try await shell.inspection.inspect { view in
            let page = try view.find(ClientsView.self).actualView()
            let scroll = try #require(page.scroll, "the shell gave the client's page nowhere to keep its scroll")
            scroll.offset = 150
            let open = try #require(page.open, "the Clients screen was given no way to open an invoice")
            open(world.id)
        }
        let ask = try #require(edits.deleteTestInvoice, "the menu was given nothing to run for Delete test invoice")
        ask(world.id)
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Delete it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.state == nil && $0.clientsPageSaysItWasDeleted }
        #expect(presenter.selected == .clients, "the delete left the window on \(presenter.selected)")
        #expect(seen.state == nil, "the deleted invoice is still on screen")
        #expect(seen.clientsPageSaysItWasDeleted, "the client's page does not say what was done")
        #expect(!seen.listSaysItWasDeleted, "the list said it, though the window is on the client's page")
        // How far down the page comes back is measured on a page tall enough to
        // scroll, in ClientHistoryTests; this one is a single invoice.
        var page: (client: UUID?, pending: CGFloat?) = (nil, nil)
        try await shell.inspection.inspect { view in
            let clientsView = try view.find(ClientsView.self).actualView()
            page = (clientsView.selected, clientsView.scroll?.pending)
        }
        #expect(page.client == client, "the delete came to another client's page")
        #expect(page.pending == nil, "the scroll to put back was never taken by the page")

        presenter.go(to: .invoices)
        let list = try await Self.look(at: shell)
        #expect(list.listIsShowing)
        #expect(!list.listSaysItWasDeleted, "the list says again what was said on the client's page")
    }

    /// The window with the test invoice opened from its client's page and deleted,
    /// waited for until that page says so. A second client, with no invoices, is
    /// on the Clients screen too, and is handed back.
    private static func deletedFromItsClientsPage(_ world: World, presenter: ShellPresenter) async throws
        -> (shell: ShellView, other: UUID) {
        let other = Client(name: "Client 2", taxStatus: .exempt)
        other.setEmail("c2@example.example")
        world.context.insert(other)
        try world.context.save()
        let edits = InvoiceEditCommand()
        let clients = ClientsPresenter(clients: try world.context.fetch(FetchDescriptor<Client>()))
        let client = try #require(world.invoice.client?.id, "the invoice has no client")
        let shell = try shell(of: window(world, edits: edits, writer: realWriter(world, Heard()),
                                         shell: presenter, clients: clients))
        ViewHosting.host(view: shell)
        try await shell.inspection.inspect { view in
            try view.find(ClientsView.self).actualView().selected = client
        }
        try await shell.inspection.inspect { view in
            let open = try #require(try view.find(ClientsView.self).actualView().open,
                                    "the Clients screen was given no way to open an invoice")
            open(world.id)
        }
        let ask = try #require(edits.deleteTestInvoice, "the menu was given nothing to run for Delete test invoice")
        ask(world.id)
        _ = try await wait(in: shell) { $0.panel != nil }
        try await press("Delete it", in: shell)
        let seen = try await wait(in: shell) { $0.state == nil && $0.clientsPageSaysItWasDeleted }
        try #require(seen.clientsPageSaysItWasDeleted, "the client's page never said what was done")
        return (shell, other.id)
    }

    @Test("after a delete is said on a client's page, picking another client leaves no sentence at the foot, nor on coming back")
    func pickingAnotherClientClearsTheSentence() async throws {
        let world = try Self.world()
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let (shell, other) = try await Self.deletedFromItsClientsPage(world, presenter: presenter)
        defer { ViewHosting.expel() }
        let client = try #require(world.invoice.client?.id)

        try await shell.inspection.inspect { view in
            try view.find(ClientsView.self).actualView().selected = other
        }
        #expect(!(try await Self.wait(in: shell) { !$0.clientsPageSaysItWasDeleted }).clientsPageSaysItWasDeleted,
                "another client's page says what was done to an invoice that was not theirs")

        try await shell.inspection.inspect { view in
            try view.find(ClientsView.self).actualView().selected = client
        }
        #expect(!(try await Self.wait(in: shell) { !$0.clientsPageSaysItWasDeleted }).clientsPageSaysItWasDeleted,
                "the sentence came back with the client's page")
    }

    @Test("after a delete is said on a client's page, leaving Clients and coming back leaves no sentence at the foot")
    func leavingClientsClearsTheSentence() async throws {
        let world = try Self.world()
        let presenter = ShellPresenter(selected: .clients, rosterHasWork: { true })
        let (shell, _) = try await Self.deletedFromItsClientsPage(world, presenter: presenter)
        defer { ViewHosting.expel() }

        presenter.go(to: .invoices)
        _ = try await Self.look(at: shell)
        presenter.go(to: .clients)
        let back = try await Self.wait(in: shell) { !$0.listIsShowing && !$0.clientsPageSaysItWasDeleted }
        #expect(!back.listIsShowing, "the window did not come back to the Clients screen")
        #expect(!back.clientsPageSaysItWasDeleted, "the client's page still says what was done on an earlier visit")
    }

    @Test("a refusal left on the list by an earlier press gives way to the delete's sentence, so the list says the invoice was deleted")
    func anEarlierRefusalGivesWayToTheDelete() async throws {
        let world = try Self.world()
        let edits = InvoiceEditCommand()
        let noon = Self.noon
        let reviewer = InvoiceReviewer(container: world.container, footer: { .fixed }, launch: { .beforeAnyFixture },
                                       foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil, clock: { noon })
        let shell = try Self.shell(of: Self.window(world, edits: edits,
                                                   writer: Self.realWriter(world, Heard()), reviewer: reviewer))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let elsewhere = ModelContext(try OvationSchema.container(inMemory: true))
        let gone = Client(name: "Gone", taxStatus: .notExempt)
        elsewhere.insert(gone)
        try elsewhere.save()
        let refusal = ReviewOpenRefusal.noSuchInvoice.sentence
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self).actualView()
            let send = try #require(list.review, "the list was given no Send")
            send(gone.persistentModelID)
        }
        let refused = try await Self.wait(in: shell) { $0.listFoot == refusal }
        #expect(refused.listFoot == refusal, "no refusal was on the list, so what follows proves nothing")
        #expect(!refused.listSaysItWasDeleted)

        try await Self.open(world, in: shell)
        let ask = try #require(edits.deleteTestInvoice, "the menu was given nothing to run for Delete test invoice")
        ask(world.id)
        _ = try await Self.wait(in: shell) { $0.panel != nil }
        try await Self.press("Delete it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.listSaysItWasDeleted }
        #expect(try world.count() == 0, "the invoice is still in the store")
        #expect(seen.listIsShowing, "the screen did not return to the list")
        #expect(seen.listSaysItWasDeleted, "the old refusal is still said where the delete's sentence belongs")
    }

    private static func reviewer(_ world: World) -> InvoiceReviewer {
        let noon = Self.noon
        return InvoiceReviewer(container: world.container, footer: { .fixed }, launch: { .beforeAnyFixture },
                               foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                               makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                               loadSignature: HostedSignatures.loads,
                               documentsRoot: nil, clock: { noon })
    }

    private static func another(_ number: Int64, _ status: SentStatus, in world: World) throws -> PersistentIdentifier {
        let invoice = Invoice(client: world.invoice.client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
        world.context.insert(invoice)
        let shoot = Shoot(name: "Winter Gala", when: .dayOnly(today), venue: "St Anne's")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                    describedAs: "Photography", for: shoot))
        invoice.number = number
        invoice.recordSendState(status)
        try world.context.save()
        return invoice.persistentModelID
    }

    private static func deletedOnTheList(_ world: World, presenter: ShellPresenter? = nil) async throws -> ShellView {
        let edits = InvoiceEditCommand()
        let shell = try shell(of: window(world, edits: edits, writer: realWriter(world, Heard()),
                                         reviewer: reviewer(world), shell: presenter))
        ViewHosting.host(view: shell)
        try await open(world, in: shell)
        let ask = try #require(edits.deleteTestInvoice, "the menu was given nothing to run for Delete test invoice")
        ask(world.id)
        _ = try await wait(in: shell) { $0.panel != nil }
        try await press("Delete it", in: shell)
        let seen = try await wait(in: shell) { $0.listSaysItWasDeleted }
        try #require(seen.listSaysItWasDeleted, "the list never said what was done, so what follows proves nothing")
        return shell
    }

    private static func onTheList(of shell: ShellView, _ act: @escaping (InvoiceListView) throws -> Void) async throws {
        try await shell.inspection.inspect { view in
            try act(try view.find(InvoiceListView.self).actualView())
        }
    }

    @Test("after a delete is said on the list, the next thing done on the list leaves nothing said at its foot",
          arguments: ["Send", "Remind"])
    func theNextListActionClearsTheSentence(action: String) async throws {
        let world = try Self.world()
        let draft = try Self.another(1_043, .notSent, in: world)
        let sent = try Self.another(1_044, .sent(route: .ovationSentIt, at: Self.noon), in: world)
        let shell = try await Self.deletedOnTheList(world)
        defer { ViewHosting.expel() }

        try await Self.onTheList(of: shell) { list in
            let press = try #require(action == "Send" ? list.review : list.remind, "the list was given no \(action)")
            press(action == "Send" ? draft : sent)
        }

        let after = try await Self.wait(in: shell, looks: 60) { $0.reviewIsOpen }
        try #require(after.reviewIsOpen, "\(action) opened no review, so the list was not acted on")
        #expect(after.listFoot == nil, "after \(action) the list's foot says \(after.listFoot ?? "")")
    }

    @Test("a refusal said after a delete, then cleared by a Send that works, does not bring the delete's sentence back")
    func anOldSentenceNeverReturns() async throws {
        let world = try Self.world()
        let draft = try Self.another(1_043, .notSent, in: world)
        let shell = try await Self.deletedOnTheList(world)
        defer { ViewHosting.expel() }
        let elsewhere = ModelContext(try OvationSchema.container(inMemory: true))
        let gone = Client(name: "Gone", taxStatus: .notExempt)
        elsewhere.insert(gone)
        try elsewhere.save()
        let goneID = gone.persistentModelID

        try await Self.onTheList(of: shell) { list in
            let send = try #require(list.review, "the list was given no Send")
            send(goneID)
        }
        let refused = try await Self.wait(in: shell) { $0.listFoot == ReviewOpenRefusal.noSuchInvoice.sentence }
        try #require(refused.listFoot == ReviewOpenRefusal.noSuchInvoice.sentence,
                     "no refusal was said on the list, so what follows proves nothing")

        try await Self.onTheList(of: shell) { list in
            let send = try #require(list.review, "the list was given no Send")
            send(draft)
        }
        let sending = try await Self.wait(in: shell, looks: 60) { $0.reviewIsOpen }
        try #require(sending.reviewIsOpen, "Send opened no review, so the refusal was not cleared by an action that worked")
        #expect(sending.listFoot == nil, "once Send works the list's foot says \(sending.listFoot ?? "")")
    }

    @Test("after a delete is said on the list, leaving Invoices and coming back leaves nothing said at its foot")
    func leavingTheListClearsTheSentence() async throws {
        let world = try Self.world()
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { true })
        let shell = try await Self.deletedOnTheList(world, presenter: presenter)
        defer { ViewHosting.expel() }

        presenter.go(to: .clients)
        let away = try await Self.wait(in: shell) { !$0.listIsShowing }
        try #require(!away.listIsShowing, "the window never left the list, so coming back proves nothing")
        presenter.go(to: .invoices)

        let back = try await Self.wait(in: shell, looks: 30) { $0.listIsShowing && $0.listFoot == nil }
        #expect(back.listIsShowing, "the window did not come back to the list")
        #expect(back.listFoot == nil, "the list's foot still says \(back.listFoot ?? "") from an earlier visit")
    }

    // MARK: where it is not offered

    @Test("on an invoice that went to its client the menu draws no entry, and its action opens no panel")
    func arealInvoiceIsNeverAsked() async throws {
        let world = try Self.world(sentTo: "Booker@Example.com")
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, edits: edits, writer: Self.realWriter(world, heard)))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)
        let opened = try await Self.look(at: shell)
        try #require(opened.state == "Invoice 1042", "the invoice did not open, so nothing was judged")

        #expect(!InvoiceEditCommand.offersToDeleteTheTestInvoice(edits.open),
                "the menu offers to delete an invoice its client received")
        edits.deleteTestInvoice?(world.id)

        let seen = try await Self.look(at: shell)
        #expect(seen.panel == nil, "a real invoice was asked about being deleted")
        #expect(heard.deleted.isEmpty)
        #expect(try world.count() == 1)
    }

    // MARK: refusals

    @Test("on a test invoice made for a booking, the panel opens on the refusal's own sentence with only Close, and nothing is written")
    func abookingIsRefusedInThePanel() async throws {
        let world = try Self.world(bookingKey: "cedar-hill-2026-11-12")
        let heard = Heard()
        let shell = try await Self.asked(world, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard))
        defer { ViewHosting.expel() }

        let seen = try await Self.wait(in: shell) { $0.panel != nil }
        #expect(seen.texts == [
            "This invoice was made for a booking, so it is not deleted: the booking would be left with "
                + "no invoice against it. Cancel it instead. Nothing has been changed.",
            "Close",
        ])
        #expect(seen.words == ["Close"])

        try await Self.press("Close", in: shell)
        let after = try await Self.wait(in: shell) { $0.panel == nil }
        #expect(after.panel == nil)
        #expect(after.state == "Invoice 1042")
        #expect(heard.deleted.isEmpty, "a refused invoice still reached the writer")
        #expect(try world.count() == 1)
    }

    @Test("a refusal the writer makes after the question is said in the same panel with only Close, over the invoice")
    func aLateRefusalIsSaidInThePanel() async throws {
        let world = try Self.world()
        let sentence = TestInvoiceRefusal.carriesMoney.sentence
        let shell = try await Self.asked(world, edits: InvoiceEditCommand(),
                                         writer: { _ in .refused(sentence) })
        defer { ViewHosting.expel() }
        _ = try await Self.wait(in: shell) { $0.panel != nil }

        try await Self.press("Delete it", in: shell)

        let seen = try await Self.wait(in: shell) { $0.words == ["Close"] }
        #expect(seen.texts == [sentence, "Close"])
        #expect(seen.state == "Invoice 1042", "a refused delete left the invoice")
        #expect(!seen.listSaysItWasDeleted)
    }

    // MARK: one question at a time

    @Test("while the cancel panel is open the delete entry opens nothing over it, and the reverse")
    func onePanelAtATime() async throws {
        let world = try Self.world()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(
            world, edits: edits, writer: Self.realWriter(world, Heard()),
            cancelling: { _, _ in .refused("not asked in this test") }))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)
        let cancel = try #require(edits.cancelInvoice, "the menu was given nothing to run for Cancel this invoice")
        let delete = try #require(edits.deleteTestInvoice)

        cancel(world.id)
        let cancelPanel = try await Self.wait(in: shell) { $0.panel != nil }
        try #require(cancelPanel.panel?.title == "Cancel invoice 1042?", "the cancel panel never opened")
        delete(world.id)
        let stillCancel = try await Self.look(at: shell)
        #expect(stillCancel.panel?.title == "Cancel invoice 1042?", "the delete panel replaced the cancel panel")

        try await Self.press("Keep it", in: shell)
        _ = try await Self.wait(in: shell) { $0.panel == nil }
        delete(world.id)
        let deletePanel = try await Self.wait(in: shell) { $0.panel != nil }
        try #require(deletePanel.panel?.title == "Delete test invoice 1042?", "the delete panel never opened")
        cancel(world.id)
        let stillDelete = try await Self.look(at: shell)
        #expect(stillDelete.panel?.title == "Delete test invoice 1042?", "the cancel panel replaced the delete panel")
        #expect(try world.count() == 1)
    }

    // MARK: New invoice (ovation#914)

    @Test("while the delete panel is open New invoice is refused with the reason, and the refusal stops when the panel closes")
    func newInvoiceIsRefusedOverThePanel() async throws {
        let world = try Self.world()
        let heard = Heard()
        let command = NewInvoiceCommand()
        let shell = try await Self.asked(world, edits: InvoiceEditCommand(),
                                         writer: Self.realWriter(world, heard), newInvoice: command)
        defer { ViewHosting.expel() }
        let asking = try await Self.wait(in: shell) { $0.panel != nil }
        try #require(asking.panel != nil, "the delete panel never opened, so nothing below is judged")
        for _ in 0..<300 where command.whyTheScreenIsBusy == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(command.whyItCannotRun(container: world.container)
                == "The Delete test invoice panel is open. Close it before starting a new invoice.")
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        #expect(command.press(now: Self.noon, container: world.container, problems: problems) == nil)
        #expect(try world.count() == 1, "a draft was made under an open panel")
        let under = try await Self.look(at: shell)
        #expect(under.panel != nil, "the press closed the panel")
        #expect(heard.deleted.isEmpty, "the press reached the deletion writer")

        try await Self.press("Keep it", in: shell)
        for _ in 0..<300 where command.whyTheScreenIsBusy != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(command.whyItCannotRun(container: world.container) == nil)
    }

    // MARK: a launch with no store

    @Test("with no deletion writer the menu is given no action, and pressing nothing opens no panel")
    func noWriterNoAction() async throws {
        let world = try Self.world()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(world, edits: edits, writer: nil))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        try await Self.open(world, in: shell)

        let seen = try await Self.look(at: shell)
        #expect(seen.state == "Invoice 1042", "the invoice did not open, so nothing was judged")
        #expect(edits.deleteTestInvoice == nil)
        #expect(seen.panel == nil)
    }
}
