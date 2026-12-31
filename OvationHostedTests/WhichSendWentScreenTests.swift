import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct WhichSendWentScreenTests {

    private static let word = "Say which one went"
    private static let answer = "The client has this one"

    @MainActor
    private final class Told {
        var sends: [UUID] = []
        var refusal: String?
        var held: CheckedContinuation<Void, Never>?
        var holds = false

        func letGo() {
            held?.resume()
            held = nil
        }
    }

    private struct Shown {
        let two: TwoSendsMarkedUnsent
        let shell: ShellView
        let problems: ProblemsStore
        let told: Told
        let command: NewInvoiceCommand
        let opened: WritersReachTheScreenTests.OpenedFiles
    }

    private static func email(of two: TwoSendsMarkedUnsent) -> SentMailFound {
        SentMailFound(gmailMessageID: "m1", at: two.foundAt, threadID: "t1", messageID: "<m1@mail.example>",
                      subject: "Invoice 1042, Side by Side concert", recipients: ["office@cedarhillyo.example"])
    }

    private static func show(documents: URL, withoutAPDF: Bool = false,
                             in host: (ShellView) -> Void = { ViewHosting.host(view: $0) }) throws -> Shown {
        let fixture = try WhichSendWentDesignScoreTests.fixture()
        let two = try TwoSendsMarkedUnsent(fixture, documents: documents)
        if withoutAPDF {
            let context = ModelContext(two.container)
            let first = try #require(try context.fetch(FetchDescriptor<UnsentAnswer>()).first { $0.id == two.sends[0] })
            #expect(first.document != nil)
            first.document = nil
            try context.save()
        }
        let looked = two.foundAt.addingTimeInterval(3_600)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let found = FoundNotRecorded(email: .invoice, id: two.invoice, number: 1_042, client: nil, foundAt: two.foundAt)
        let error = FirstSendRefusal.couldBeOneOf(two.sends)
        _ = problems.raise(kind: .foundSendNotRecorded, subject: found.subject(because: error),
                           sentence: found.sentence(because: error, readOn: .stamping(looked)), now: looked,
                           ifOpenAndRead: .updateQuietly)
        let told = Told()
        let command = NewInvoiceCommand()
        let opened = WritersReachTheScreenTests.OpenedFiles()
        let source = InvoiceListSource(over: two.container, problems: problems, sendsUnderWay: SendsUnderWay(),
                                       sentMatch: .allPassed, now: { looked })
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let mail = Self.email(of: two)
        let root = RootView(
            presenter: LaunchPresenter(store: problems), store: problems, now: { looked },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }), invoices: source.list,
            openInvoice: { id in
                source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: documents)
            },
            writeDraft: { _, _ in nil },
            writeWhichSend: { invoice, send in
                told.sends.append(send)
                if told.holds { await withCheckedContinuation { told.held = $0 } }
                if let refusal = told.refusal { return refusal }
                do {
                    let outcome = try await InvoiceSender(modelContainer: two.container)
                        .settle(send, on: invoice, as: mail, now: looked)
                    return outcome == .recorded ? nil : "\(outcome)"
                } catch { return "\(error)" }
            },
            newInvoice: command, openFile: { file in await opened.open(file) })
        let shell = try root.inspect().find(ShellView.self).actualView()
        host(shell)
        return Shown(two: two, shell: shell, problems: problems, told: told, command: command, opened: opened)
    }

    @MainActor
    private final class Seen {
        var isOpen = false
        var texts: [String] = []
        var buttons: [String] = []
        var panel: [String]?
        var asking: AskingPanelContent?

        var band: String? { texts.first { $0.hasPrefix("Gmail's Sent folder shows") } }
    }

    private static func look(at shell: ShellView) async throws -> Seen {
        let seen = Seen()
        try await shell.inspection.inspect { view in seen.isOpen = (try? view.find(InvoiceScreenView.self)) != nil }
        guard seen.isOpen else { return seen }
        try await shell.screenInspection.inspect { screen in
            seen.texts = screen.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            seen.buttons = screen.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
            seen.panel = (try? screen.find(WhichSendPanel.self))?.findAll(ViewType.Text.self)
                .compactMap { try? $0.string() }
            seen.asking = try? screen.find(AskingPanel.self).actualView().content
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

    private static func open(_ shown: Shown) async throws -> Seen {
        try await shown.shell.inspection.inspect { view in
            let open = try #require(try view.find(InvoiceListView.self).actualView().open)
            open(shown.two.id)
        }
        return try await wait(in: shown.shell) { $0.isOpen }
    }

    private static func press(_ word: String, place: Int = 0, in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in
            let found = view.findAll(ViewType.Button.self, where: { try $0.labelView().text().string() == word })
            try #require(found.count > place, "no \(word) to press")
            try found[place].tap()
        }
    }

    private static func ask(about place: Int, in shown: Shown) async throws -> Seen {
        _ = try await open(shown)
        try await press(word, in: shown.shell)
        _ = try await wait(in: shown.shell) { $0.panel != nil }
        try await press(answer, place: place, in: shown.shell)
        return try await wait(in: shown.shell) { $0.asking != nil }
    }

    @Test("the invoice says which two sends it could be and offers one word, whose panel lists both and changes nothing when canceled")
    func thePanelListsBothSends() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents)
            defer { ViewHosting.expel() }

            let seen = try await Self.open(shown)
            #expect(seen.band == "Gmail's Sent folder shows invoice 1042 went out on 30 Aug. You marked two sends of it "
                + "unsent, and Ovation cannot tell which one went. The PDF on the email in Gmail shows which total the "
                + "client has.")
            #expect(seen.buttons.contains(Self.word))
            for other in ["Review", "Mark unsent", "Add a line", "Change", "Record a payment"] {
                #expect(!seen.buttons.contains(other))
            }

            try await Self.press(Self.word, in: shown.shell)
            let asked = try await Self.wait(in: shown.shell) { $0.panel != nil }
            #expect(asked.panel == ["Which one does the client have?",
                                    "The 7:02\u{a0}PM send, for 609.70", "Open PDF", Self.answer,
                                    "The 7:09\u{a0}PM send, for 691.36", "Open PDF", Self.answer, "Cancel"])
            for _ in 0..<300 where shown.command.whyTheScreenIsBusy == nil { try await Task.sleep(nanoseconds: 10_000_000) }
            #expect(shown.command.whyItCannotRun(container: shown.two.container)
                    == "The Say which one went panel is open. Close it before starting a new invoice.")

            try await Self.press("Cancel", in: shown.shell)
            let left = try await Self.wait(in: shown.shell) { $0.panel == nil && $0.buttons.contains(Self.word) }
            #expect(left.panel == nil)
            #expect(left.buttons.contains(Self.word), "the invoice itself was closed, not only its panel")
            #expect(shown.told.sends.isEmpty)
            #expect(try shown.two.stored().sentStatus == .notSent)
        }
    }

    @Test("the list's row asks Which went?, says it to a screen reader, and pressing it opens the invoice")
    func theRowOpensTheInvoice() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents)
            defer { ViewHosting.expel() }

            try await shown.shell.inspection.inspect { view in
                let list = try view.find(InvoiceListView.self)
                let row = try #require(try list.actualView().presenter.bands.flatMap(\.rows).first)
                #expect(InvoiceListView.spoken(row).hasSuffix("invoice 1042, 691.36, Which went?"))
                try list.find(button: "Which went?").tap()
            }
            let seen = try await Self.wait(in: shown.shell) { $0.isOpen }
            #expect(seen.buttons.contains(Self.word))
        }
    }

    @Test("Open PDF opens that send's own page")
    func openPDFOpensThatSends() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents)
            defer { ViewHosting.expel() }
            _ = try await Self.open(shown)
            try await Self.press(Self.word, in: shown.shell)
            _ = try await Self.wait(in: shown.shell) { $0.panel != nil }

            try await Self.press("Open PDF", place: 1, in: shown.shell)
            for _ in 0..<500 where shown.opened.files.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
            #expect(shown.opened.bytes.first == Data("%PDF-1.7 the 7:09 PM send".utf8))
            await shown.opened.answer()
        }
    }

    @Test("The client has this one asks first; Cancel goes back to the sends with nothing recorded, and the second press makes the invoice sent",
          arguments: [0, 1])
    func itAsksFirst(place: Int) async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents)
            defer { ViewHosting.expel() }
            let (name, total) = [("7:02\u{a0}PM", "609.70"), ("7:09\u{a0}PM", "691.36")][place]

            let asked = try await Self.ask(about: place, in: shown)
            let panel = try #require(asked.asking)
            #expect(panel.title == "The client has the \(name) send?")
            #expect(panel.says == "Invoice 1042 becomes sent, for \(total). If that is the wrong one, only a correction "
                + "sent to the client can change it.")
            #expect(panel.actions.map(\.word) == ["Cancel", Self.answer])
            #expect(panel.actions.map(\.look) == [.quiet, .accent])
            #expect(shown.told.sends.isEmpty)

            try await Self.press("Cancel", in: shown.shell)
            let back = try await Self.wait(in: shown.shell) { $0.asking == nil && $0.panel != nil }
            #expect(back.panel?.first == "Which one does the client have?")
            #expect(shown.told.sends.isEmpty)
            #expect(try shown.two.stored().sentStatus == .notSent)

            try await Self.press(Self.answer, place: place, in: shown.shell)
            _ = try await Self.wait(in: shown.shell) { $0.asking != nil }
            try await Self.press(Self.answer, in: shown.shell)
            let sent = try await Self.wait(in: shown.shell) { $0.panel == nil && !$0.buttons.contains(Self.word) }
            #expect(sent.panel == nil)
            #expect(shown.told.sends == [shown.two.sends[place]])
            #expect(try shown.two.stored().sentStatus.wasSent)
            #expect(try (shown.two.stored().correction != nil) == (place == 0))
        }
    }

    @Test("while Gmail is looked in the panel says so and offers nothing, and a refusal is said there with Close")
    func itSaysWhatItIsDoing() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents)
            defer { ViewHosting.expel() }
            shown.told.holds = true
            shown.told.refusal = "Ovation could not reach Gmail, so nothing was recorded."
            _ = try await Self.ask(about: 0, in: shown)

            try await Self.press(Self.answer, in: shown.shell)
            let looking = try await Self.wait(in: shown.shell) { $0.asking?.actions.isEmpty == true }
            #expect(looking.asking?.says == "Looking in Gmail's Sent folder, 0s")
            for _ in 0..<500 where shown.told.held == nil { try await Task.sleep(nanoseconds: 10_000_000) }
            shown.told.letGo()

            let refused = try await Self.wait(in: shown.shell) { $0.asking?.actions.map(\.word) == ["Close"] }
            #expect(refused.asking?.title == "The client has the 7:02\u{a0}PM send?")
            #expect(refused.asking?.says == "Ovation could not reach Gmail, so nothing was recorded.")
            #expect(try shown.two.stored().sentStatus == .notSent)
            try await Self.press("Close", in: shown.shell)
            let closed = try await Self.wait(in: shown.shell) { $0.panel == nil }
            #expect(closed.buttons.contains(Self.word))
        }
    }

    @Test("an invoice settled another way while the question is open is not settled again, and the panel says so")
    func settledWhileAsking() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents)
            defer { ViewHosting.expel() }
            _ = try await Self.ask(about: 0, in: shown)

            let settled = try await InvoiceSender(modelContainer: shown.two.container)
                .settle(shown.two.sends[1], on: shown.two.id, as: Self.email(of: shown.two), now: shown.two.foundAt)
            #expect(settled == .recorded)
            for problem in shown.problems.open { _ = shown.problems.resolve(problem.id, because: "recorded", now: shown.two.foundAt) }

            let seen = try await Self.wait(in: shown.shell) { $0.asking?.actions.map(\.word) == ["Close"] }
            #expect(seen.asking?.says == "Invoice 1042 was already recorded as sent, so nothing was changed.")
            #expect(shown.told.sends.isEmpty)
        }
    }

    @Test("a send's row fits inside the panel however long its name and total are", arguments: [
        ("7:02 PM send", Int64(60_970)), ("11:58 PM send on 31 Dec 2026", 1_269_136),
        ("1st 11:58:10 PM send on 31 Dec 2026", 12_569_136),
    ])
    func theRowFits(name: String, cents: Int64) {
        let design = InvoicePanelDesign.sends
        let room = design.width - design.padding.leading - design.padding.trailing
        let send = WhichSend.Send(id: UUID(), name: name, total: Money(cents: cents), pdf: .init(
            id: "unsent", when: "", what: name, more: nil, was: nil, isPayment: false, pdf: nil))
        let row = WhichSendRow(send: send, line: .openPDF, open: {}, choose: {})
        let drawn = NSHostingController(rootView: row).sizeThatFits(in: CGSize(width: room, height: 400))
        #expect(drawn.width <= room, "the row is \(drawn.width) wide, in \(room)")
    }

    @Test("a send with no PDF kept has no Open PDF, and can still be the one the client has")
    func noPDFKept() throws {
        let send = WhichSend.Send(id: UUID(), name: "7:02 PM send", total: Money(cents: 60_970), pdf: .init(
            id: "unsent", when: "", what: "", more: nil, was: nil, isPayment: false, pdf: .init(document: nil)))
        var chosen = 0
        for line in [InvoiceHistory.PDFLine.notKept, nil] {
            let row = try WhichSendRow(send: send, line: line, open: {}, choose: { chosen += 1 }).inspect()
            #expect(row.findAll(ViewType.Text.self).compactMap { try? $0.string() }
                    == ["The 7:02 PM send, for 609.70", Self.answer])
            try row.find(button: Self.answer).tap()
        }
        #expect(chosen == 2)
    }

    @Test("a send that kept no PDF is offered in the panel without Open PDF, and choosing it makes the invoice sent with no PDF on its message")
    func aSendWithNoPDFSettles() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let shown = try Self.show(documents: documents, withoutAPDF: true)
            defer { ViewHosting.expel() }
            _ = try await Self.open(shown)
            try await Self.press(Self.word, in: shown.shell)
            let rows = try await Self.wait(in: shown.shell) { $0.panel != nil }
            #expect(rows.panel == ["Which one does the client have?",
                                   "The 7:02\u{a0}PM send, for 609.70", Self.answer,
                                   "The 7:09\u{a0}PM send, for 691.36", "Open PDF", Self.answer, "Cancel"])

            try await Self.press(Self.answer, in: shown.shell)
            _ = try await Self.wait(in: shown.shell) { $0.asking != nil }
            try await Self.press(Self.answer, in: shown.shell)
            _ = try await Self.wait(in: shown.shell) { $0.panel == nil && !$0.buttons.contains(Self.word) }

            #expect(shown.told.sends == [shown.two.sends[0]])
            let sent = try shown.two.stored()
            #expect(sent.sentStatus.wasSent)
            #expect(sent.everySentMessageRow.count == 1)
            let message = try #require(sent.everySentMessageRow.first)
            #expect(message.document == nil)
        }
    }

    @Test("a real click on Say which one went opens the panel, and a real Escape closes it with nothing recorded")
    func realClicksReachThePanel() async throws {
        try await WhichSendWentDesignScoreTests.withDocuments { documents in
            let size = CGSize(width: 1_180, height: 820)
            var window: NSWindow?
            let shown = try Self.show(documents: documents, in: { window = RealClick.host($0, size: size) })
            let clicked = try #require(window)
            _ = try await Self.open(shown)

            var opened = false
            for y in stride(from: CGFloat(12), through: 60, by: 6) where !opened {
                try RealClick.click(at: NSPoint(x: size.width - 60, y: y), in: clicked)
                opened = try await Self.look(at: shown.shell).panel != nil
            }
            try #require(opened, "no click at the right of the foot opened the panel")
            #expect(RealKey.escape(in: clicked) != .notSent)
            let left = try await Self.wait(in: shown.shell) { $0.panel == nil && $0.buttons.contains(Self.word) }
            #expect(left.panel == nil)
            #expect(left.buttons.contains(Self.word), "the invoice itself was closed, not only its panel")
            #expect(shown.told.sends.isEmpty)
        }
    }
}
