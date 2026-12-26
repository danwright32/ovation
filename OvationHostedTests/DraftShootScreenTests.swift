import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1053 and ovation#1091, PRD 11r, 11s, 11u and 11v. A draft's shoots and written lines
/// changed the way Dan changes them: the draft opened from its row, Remove and Change
/// pressed on its own screen, and each answer written by the real writer to a real store.
///
/// IT STARTS AT `RootView`, for the reason `CorrectionScreenTests` gives: the writer
/// travels from the app through `RootView` and `ShellView` as a closure, and a layer
/// that forgets it draws a draft with nothing to press.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DraftShootScreenTests {

    private static let noon = Date(timeIntervalSince1970: 1_791_302_400)  // 6 Oct 2026
    private static let today = BusinessDate.stamping(noon)

    /// An unsent draft for the concert and the next day's matinee, which came from a
    /// booking, with Gallery prints and Album design.
    struct World {
        let container: ModelContainer
        let invoice: Invoice
        var id: PersistentIdentifier { invoice.persistentModelID }

        init() throws {
            container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: try #require(BusinessCalendar.day(forKey: "2026-08-29")),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            invoice.dueDate = try #require(BusinessCalendar.day(forKey: "2026-09-12"))
            context.insert(invoice)
            for (name, day, from, until) in [("Side by Side concert", "2026-08-29", "19:00", "21:00"),
                                             ("Side by Side matinee", "2026-08-30", "14:00", "16:00")] {
                let shoot = Shoot(name: name, when: .dayOnly(try #require(BusinessCalendar.day(forKey: day))),
                                  venue: "Cedar Hill Arts Center")
                shoot.shotFrom = ClockTime(from)
                shoot.shotUntil = ClockTime(until)
                invoice.add(shoot)
                invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                            describedAs: "Photography", for: shoot))
            }
            invoice.orderedShoots.last?.bookingKey = UUID().uuidString
            invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
            invoice.add(LineItem.flat(Money(dollars: 75), describedAs: "Album design"))
            try context.save()
        }

        func invoices() throws -> [Invoice] {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        }
    }

    private static func window(_ world: World) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let container = world.container
        return RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [world.invoice], heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            openInvoice: { id in
                let reader = ModelContext(container)
                guard let invoice = try? reader.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == id }) else { return nil }
                return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                              today: today, serviceTypes: [], documentsRoot: nil)
            },
            writeDraft: { invoice, change in
                await DraftChargesWriter.run(change, on: invoice, container: container, now: noon)
            },
            edits: InvoiceEditCommand())
    }

    /// What the hosted screen shows now, read again each time because the shell
    /// rebuilds the screen after every write.
    @MainActor
    final class Seen {
        var presenter: InvoiceScreenPresenter?
        var asking: AskingPanelContent?
        var linePanel: CorrectionLinePanel?
        var datePanel: AnotherDatePanel?
        var texts: [String] = []
        /// What a screen reader says for each button that says more than its word.
        var spoken: [String] = []
    }

    private static func look(at shell: ShellView) async throws -> Seen {
        let seen = Seen()
        var isOpen = false
        try await shell.inspection.inspect { view in
            isOpen = (try? view.find(InvoiceScreenView.self)) != nil
        }
        guard isOpen else { return seen }
        try await shell.screenInspection.inspect { screen in
            seen.presenter = try screen.actualView().presenter
            seen.asking = try? screen.find(AskingPanel.self).actualView().content
            seen.linePanel = try? screen.find(CorrectionLinePanel.self).actualView()
            seen.datePanel = try? screen.find(AnotherDatePanel.self).actualView()
            seen.texts = screen.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            seen.spoken = screen.findAll(ViewType.Button.self).compactMap { try? $0.accessibilityLabel().string() }
        }
        return seen
    }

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

    /// The window hosted with the draft opened from its row, as Dan opens it.
    private static func opened(_ world: World) async throws -> ShellView {
        let shell = try window(world).inspect().find(ShellView.self).actualView()
        ViewHosting.host(view: shell)
        let id = world.id
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self).actualView()
            let open = try #require(list.open, "the list was given no way to open a row")
            open(id)
        }
        _ = try await wait(in: shell) { $0.presenter != nil }
        return shell
    }

    private static func press(spoken: String, in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: spoken).button().tap()
        }
    }

    private static func answer(_ word: String, in shell: ShellView) async throws {
        try await shell.inspection.inspect { view in
            try view.find(AskingPanel.self).find(button: word).tap()
        }
    }

    @Test("Remove on a draft's booked shoot asks about its booking, and Never bill it takes it off with its booking recorded as never billed")
    func neverBillIt() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        let asked = try await Self.wait(in: shell) { $0.asking != nil }
        #expect(asked.asking?.title == "Remove Side by Side matinee, 30 Aug 2026?")
        #expect(asked.asking?.actions.map(\.word) == ["Keep it", "Bill it on its own invoice", "Never bill it"])
        #expect(try world.invoices().count == 1, "asking changed something")

        try await Self.answer("Never bill it", in: shell)
        let gone = try await Self.wait(in: shell) { $0.presenter?.shoots.count == 1 }

        #expect(gone.asking == nil)
        #expect(gone.presenter?.shoots.map(\.name) == ["Side by Side concert"])
        #expect(gone.presenter?.money.first { $0.label == "Total" }?.value == "691.36")
        let record = try #require(try world.invoices().first { $0.persistentModelID != world.id })
        guard case .deleted? = record.closure else {
            Issue.record("the booking is held on \(String(describing: record.closure)), not recorded as never billed")
            return
        }
        #expect(record.shoots.map(\.name) == ["Side by Side matinee"])
    }

    @Test("Bill it on its own invoice leaves a new unsent draft holding the booked shoot alone")
    func billItOnItsOwn() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await Self.answer("Bill it on its own invoice", in: shell)
        _ = try await Self.wait(in: shell) { $0.presenter?.shoots.count == 1 }

        let own = try #require(try world.invoices().first { $0.persistentModelID != world.id })
        #expect(own.closure == nil)
        #expect(own.sentStatus == .notSent)
        #expect(own.shoots.map(\.name) == ["Side by Side matinee"])
        #expect(own.client?.name == "Cedar Hill Youth Orchestra")
    }

    @Test("Keep it keeps the booked shoot and writes nothing")
    func keepIt() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Remove Side by Side matinee", in: shell)
        _ = try await Self.wait(in: shell) { $0.asking != nil }
        try await Self.answer("Keep it", in: shell)
        let kept = try await Self.wait(in: shell) { $0.asking == nil }

        #expect(kept.presenter?.shoots.count == 2)
        #expect(try world.invoices().count == 1)
    }

    @Test("Change on a draft's written line opens the line panel, and Remove the line takes it off the draft")
    func changeAWrittenLine() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change Gallery prints", in: shell)
        _ = try await Self.wait(in: shell) { $0.linePanel != nil }
        try await shell.screenInspection.inspect { view in
            try view.find(CorrectionLinePanel.self).find(button: "Remove the line").tap()
        }
        let gone = try await Self.wait(in: shell) { !($0.presenter?.lines.contains { $0.describes == "Gallery prints" } ?? true) }

        #expect(gone.linePanel == nil)
        let stored = try #require(try world.invoices().first)
        #expect(!stored.lineItems.contains { $0.summary == "Gallery prints" })
    }

    @Test("each shoot of a draft reads its name, then its date, then Change, spoken with the shoot's name")
    func eachShootDateCarriesChange() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        let seen = try await Self.look(at: shell)

        #expect(seen.spoken.filter { $0.hasPrefix("Change the date of ") }
                == ["Change the date of Side by Side concert", "Change the date of Side by Side matinee"])
        for (name, day) in [("Side by Side concert", "29 Aug 2026"), ("Side by Side matinee", "30 Aug 2026")] {
            let at = try #require(seen.texts.firstIndex(of: name), "the draft draws no row for \(name)")
            #expect(Array(seen.texts[at...].prefix(3)) == [name, day, "Change"])
        }
    }

    @Test("Change on a draft shoot's date opens When the shoot was on that shoot's day, and Save moves that shoot alone")
    func changeMovesOnlyThatShoot() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }
        let before = try #require(try world.invoices().first)
        let lines = before.lineItems.map(\.summary).sorted()
        let total = try await Self.look(at: shell).presenter?.money.first { $0.label == "Total" }?.value

        try await Self.press(spoken: "Change the date of Side by Side matinee", in: shell)
        let opened = try await Self.wait(in: shell) { $0.datePanel != nil }
        let panel = try #require(opened.datePanel, "Change opened no panel")
        #expect(panel.asks == .shootDay)
        #expect(opened.texts.contains("When the shoot was"))
        #expect(panel.due == "30 Aug 2026")
        #expect(try world.invoices().first?.orderedShoots.last?.when?.day.dayKey == "2026-08-30", "opening the panel moved the shoot")

        // As the panel's own Save does once it has read the date: it hands the day
        // over and leaves closing to the answer.
        panel.save(try #require(BusinessCalendar.day(forKey: "2026-09-05")))
        let moved = try await Self.wait(in: shell) {
            $0.datePanel == nil && $0.texts.contains("5 Sep 2026")
        }

        #expect(moved.datePanel == nil, "a shoot day the writer accepted left its panel open")
        let stored = try #require(try world.invoices().first)
        #expect(stored.orderedShoots.map(\.name) == ["Side by Side concert", "Side by Side matinee"])
        #expect(stored.orderedShoots.map { $0.when?.day.dayKey } == ["2026-08-29", "2026-09-05"])
        #expect(stored.orderedShoots.map(\.shotFrom) == [ClockTime("19:00"), ClockTime("14:00")])
        #expect(stored.orderedShoots.last?.bookingKey != nil, "the moved shoot lost its booking")
        #expect(stored.invoiceDate?.dayKey == "2026-08-29")
        #expect(stored.dueDate?.dayKey == "2026-09-12")
        #expect(stored.lineItems.map(\.summary).sorted() == lines)
        #expect(moved.presenter?.money.first { $0.label == "Total" }?.value == total)
        #expect(try world.invoices().count == 1)
    }

    @Test("a date saved for a draft's shoot that has since come off is refused in the panel, which stays open, and no shoot moves")
    func aRefusedShootDayStaysInThePanel() async throws {
        let world = try World()
        let shell = try await Self.opened(world)
        defer { ViewHosting.expel() }

        try await Self.press(spoken: "Change the date of Side by Side matinee", in: shell)
        let opened = try await Self.wait(in: shell) { $0.datePanel != nil }
        let panel = try #require(opened.datePanel, "Change opened no panel")
        let matinee = try #require(opened.presenter?.shoots.last?.charged)
        // The shoot comes off underneath the screen, as a second window's answer
        // would take it.
        try await DraftChargesWriter(modelContainer: world.container)
            .make(.bookedShoot(matinee, .neverBill), on: world.id, day: Self.today)

        panel.save(try #require(BusinessCalendar.day(forKey: "2026-09-05")))
        let refused = try await Self.wait(in: shell) { $0.datePanel?.refused != nil }

        #expect(refused.datePanel?.refused == InvoiceChargesRefusal.noSuchShoot.draftSentence)
        let kept = try #require(try world.invoices().first { $0.persistentModelID == world.id })
        #expect(kept.orderedShoots.map { $0.when?.day.dayKey } == ["2026-08-29"])
        #expect(kept.invoiceDate?.dayKey == "2026-08-29")
    }

    @Test("a draft drawn with nothing to write it carries no Change on a shoot's date")
    func noChangeWhereNothingWritesTheDraft() throws {
        let world = try World()
        let presenter = InvoiceScreenPresenter(invoice: world.invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: Self.today, serviceTypes: [], documentsRoot: nil)
        try #require(presenter.draftShootDays.count == 2, "the draft offers no shoot day, so this proves nothing")

        let drawn = try InvoiceScreenView(presenter: presenter, close: {}, resend: { _ in }).inspect()
        let spoken = drawn.findAll(ViewType.Button.self).compactMap { try? $0.accessibilityLabel().string() }

        #expect(!spoken.contains { $0.hasPrefix("Change the date of ") })
    }

    @Test("a draft's only shoot carries Change beside its date under the client's name")
    func theOnlyShootCarriesChange() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: try #require(BusinessCalendar.day(forKey: "2026-08-29")),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let shoot = Shoot(name: "Side by Side concert",
                          when: .dayOnly(try #require(BusinessCalendar.day(forKey: "2026-08-29"))),
                          venue: "Cedar Hill Arts Center")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250), describedAs: "Photography", for: shoot))
        try context.save()
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: Self.today, serviceTypes: [], documentsRoot: nil)

        let drawn = try InvoiceScreenView(presenter: presenter, close: {}, resend: { _ in },
                                          editingDraft: .init(change: { _ in }, askToRemoveShoot: { _, _ in })).inspect()
        let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let spoken = drawn.findAll(ViewType.Button.self).compactMap { try? $0.accessibilityLabel().string() }

        #expect(spoken.filter { $0.hasPrefix("Change the date of ") } == ["Change the date of Side by Side concert"])
        let at = try #require(texts.firstIndex(of: "Side by Side concert, 29 Aug 2026"))
        #expect(texts.indices.contains(at + 1) && texts[at + 1] == "Change")
    }

    /// The draft's screen as the shell draws it where the draft may change, with
    /// the platform's own time fields, which are the widest thing a row holds.
    private static func screen(_ world: World) -> InvoiceScreenView {
        let presenter = InvoiceScreenPresenter(invoice: world.invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: today, serviceTypes: [], documentsRoot: nil)
        return InvoiceScreenView(presenter: presenter, close: {}, setTime: { _, _, _ in }, resend: { _ in },
                                 editingDraft: .init(change: { _ in }, askToRemoveShoot: { _, _ in }))
    }

    @Test("each shoot of a draft takes two lines: its name, its date, Change and Remove, then Ran, its times and what is billed")
    func eachShootRowIsTwoLines() throws {
        let world = try World()

        let drawn = try Self.screen(world).inspect()
        let lines = drawn.findAll(ViewType.HStack.self).map { line in
            line.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }

        for (name, day) in [("Side by Side concert", "29 Aug 2026"), ("Side by Side matinee", "30 Aug 2026")] {
            let at = try #require(lines.firstIndex(of: [name, day, "Change", "Remove"]),
                                  "no line reads \(name), \(day), Change, Remove: \(lines.filter { $0.contains(name) })")
            let times = try #require(lines.indices.contains(at + 1) ? lines[at + 1] : nil)
            #expect(times.first == "Ran" && times.contains("to"), "the line under \(name) reads \(times)")
            #expect(times.last?.contains("billed as") == true, "the line under \(name) ends \(times.last ?? "with nothing")")
            #expect(times.last?.contains("rounded") == false, "each row repeats the rule the one shoot's sentence gives: \(times.last ?? "")")
        }
    }

    /// Where the two shoots' rows draw, from the screen's left edge to past the end
    /// of the longer name line, in the screen's points.
    private static let nameLines = CGRect(x: 0, y: 66, width: 360, height: 94)

    @Test("at the smallest window each shoot's name, date, Change and Remove draw as they do at the settled width, none cut short")
    func theShootNamesAreWholeAtTheSmallestWindow() throws {
        let world = try World()
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "ovation-draft-shoot-rows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // The width beside the rail in the window the design settles on, then in
        // the smallest window the app allows.
        let widths = [CGFloat(856), OvationWindow.minimumWidth - OvationWindow.railWidth]
        var rows: [[UInt8]] = []
        for width in widths {
            let file = directory.appending(path: "rows-\(Int(width)).png")
            try OffscreenShot.capture(Self.screen(world),
                                      size: CGSize(width: width, height: OvationWindow.minimumHeight),
                                      scheme: .light, to: file)
            rows.append(try OffscreenShot.bytes(of: Self.nameLines, in: file, drawnAt: width))
        }
        // Compared outside the expectation, which would otherwise print both pictures.
        let holdsWords = Set(rows[0]).count > 2
        #expect(holdsWords, "the region compared holds no words, so the comparison says nothing")
        let drawTheSame = rows[0] == rows[1]
        #expect(drawTheSame, "a shoot's name line draws differently at the smallest window than at the settled width")
    }
}
