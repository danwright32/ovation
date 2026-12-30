import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct LostFirstSendScreenTests {

    static let begun = CorrectionScreenTests.today.instant
    static let looked = begun.addingTimeInterval(3_600)
    private static let markUnsent = "Mark unsent"

    static func lost(_ world: CorrectionScreenTests.World, document: DocumentReference? = nil) throws {
        let context = ModelContext(world.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        invoice.recordSendState(.attempting(SendAttempt(
            destination: ["office@cedarhillyo.example"], copied: [], wasRedirected: false, renderSHA256: "abc", startedAt: begun,
            document: document)))
        try context.save()
    }

    private static func world(document: DocumentReference? = nil) throws -> CorrectionScreenTests.World {
        let world = try CorrectionScreenTests.world(paid: false)
        try lost(world, document: document)
        return world
    }

    private struct Shown {
        let shell: ShellView
        let source: InvoiceListSource
        let problems: ProblemsStore
    }

    private static func show(_ world: CorrectionScreenTests.World,
                             problems: ProblemsStore = ProblemsStore(journal: InMemoryProblemsJournal()),
                             documents: URL? = nil,
                             openFile: ((URL) async -> String?)? = nil,
                             newInvoice: NewInvoiceCommand? = nil,
                             sendsUnderWay: SendsUnderWay = SendsUnderWay(),
                             in host: (ShellView) -> Void = { ViewHosting.host(view: $0) }) throws -> Shown {
        let looked = Self.looked
        let source = InvoiceListSource(over: world.container, problems: problems, sendsUnderWay: sendsUnderWay,
                                       sentMatch: .allPassed, now: { looked })
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let root = RootView(
            presenter: LaunchPresenter(store: problems), store: problems, now: { looked },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: source.list,
            openInvoice: { id in
                source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture, documentsRoot: documents)
            },
            writeTime: { _, _, _ in nil }, writeDueDate: { _, _ in nil }, writeLine: { _, _, _ in nil },
            writeServiceType: { _, _ in nil }, writeDiscount: { _, _ in nil }, writePayment: { _, _ in nil },
            writeCleared: { _ in nil }, writeDraft: { _, _ in nil },
            reviewer: InvoiceReviewer(container: world.container, footer: { .fixed }, launch: { .beforeAnyFixture },
                                      foundNotRecorded: problems.sendFound, sentMatch: .allPassed, settingsFile: nil,
                                      makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                      loadSignature: HostedSignatures.loads, documentsRoot: documents,
                                      clock: { looked }),
            newInvoice: newInvoice, openFile: openFile)
        let shell = try root.inspect().find(ShellView.self).actualView()
        host(shell)
        return Shown(shell: shell, source: source, problems: problems)
    }

    @MainActor
    private final class Seen {
        var isOpen = false
        var texts: [String] = []
        var buttons: [String] = []
        var asking: AskingPanelContent?

        var band: String? { texts.first { $0.contains("may have gone out") || $0.contains("Gmail") } }
    }

    private static func look(at shell: ShellView) async throws -> Seen {
        let seen = Seen()
        try await shell.inspection.inspect { view in
            seen.isOpen = (try? view.find(InvoiceScreenView.self)) != nil
            guard !seen.isOpen else { return }
            let list = try view.find(InvoiceListView.self)
            seen.texts = list.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            seen.buttons = list.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
        }
        guard seen.isOpen else { return seen }
        try await shell.screenInspection.inspect { screen in
            seen.texts = screen.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            seen.buttons = screen.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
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

    private static func open(_ shell: ShellView) async throws -> Seen {
        try await shell.inspection.inspect { view in
            try view.find(InvoiceListView.self).find(button: "Did it go?").tap()
        }
        return try await wait(in: shell) { $0.isOpen }
    }

    private static func openFromTheList(_ world: CorrectionScreenTests.World, in shell: ShellView) async throws -> Seen {
        try await shell.inspection.inspect { view in
            let open = try #require(try view.find(InvoiceListView.self).actualView().open, "the list opens nothing")
            open(world.id)
        }
        return try await wait(in: shell) { $0.isOpen }
    }

    private static func press(_ word: String, in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in try view.find(button: word).tap() }
    }

    private static func pressInThePanel(_ word: String, in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in
            try view.find(AskingPanel.self).find(button: word).tap()
        }
    }

    private static func stored(_ world: CorrectionScreenTests.World) throws -> Invoice { try world.stored() }

    @Test("the list's row reads Did it go? under its number, never Mark unsent, and pressing it opens the invoice")
    func therowOpensTheInvoice() async throws {
        let shown = try Self.show(try Self.world())
        defer { ViewHosting.expel() }

        let list = try await Self.look(at: shown.shell)
        #expect(list.buttons.contains("Did it go?"))
        #expect(!list.buttons.contains(Self.markUnsent))
        #expect(list.texts.contains("1042"))

        #expect(try await Self.open(shown.shell).isOpen)
    }

    @Test("the invoice says it may have gone out and when Ovation last looked, reads Invoice 1042, and offers Mark unsent alone")
    func theinvoiceSaysWhatIsKnown() async throws {
        let world = try Self.world()
        let shown = try Self.show(world)
        defer { ViewHosting.expel() }

        let before = try await Self.open(shown.shell)
        #expect(before.band?.contains("It has not looked in Gmail's Sent folder yet.") == true)
        #expect(before.texts.contains("Invoice 1042"))
        #expect(!before.texts.contains { $0.hasPrefix("Draft") })
        #expect(before.buttons.contains(Self.markUnsent))
        for word in Self.changesADraft { #expect(!before.buttons.contains(word)) }

        let recorder = SentFolderRecorder(modelContainer: world.container)
        try await recorder.recordLooks(foundNothing: try await recorder.lostSendsToCheck(), couldNotTell: [], at: Self.looked)
        try await Self.press("Back to the list", in: shown.shell)
        #expect(try await Self.wait(in: shown.shell) { !$0.isOpen }.isOpen == false)
        let after = try await Self.open(shown.shell)
        #expect(after.band?.contains("today and did not find it.") == true, "\(after.band ?? "no band")")
    }

    private static let changesADraft = ["Review", "Add a line", "Record a payment", "Change"]

    @Test("the same invoice marked unsent offers every word that changes a draft, so a lost send's offering none is not the words being missing")
    func adraftOffersEveryWord() async throws {
        let world = try Self.world()
        try await SendSettler(modelContainer: world.container).markNotSent(world.id)
        let shown = try Self.show(world)
        defer { ViewHosting.expel() }

        let draft = try await Self.openFromTheList(world, in: shown.shell)

        for word in Self.changesADraft { #expect(draft.buttons.contains(word), "no \(word)") }
    }

    @Test("while Mark unsent is asking, New invoice is refused naming that panel, and the refusal stops when it closes")
    func newInvoiceNamesTheMarkUnsentPanel() async throws {
        let world = try Self.world()
        let command = NewInvoiceCommand()
        let shown = try Self.show(world, newInvoice: command)
        defer { ViewHosting.expel() }
        _ = try await Self.open(shown.shell)

        try await Self.press(Self.markUnsent, in: shown.shell)
        _ = try await Self.wait(in: shown.shell) { $0.asking != nil }
        for _ in 0..<300 where command.whyTheScreenIsBusy == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(command.whyItCannotRun(container: world.container)
                == "The Mark unsent panel is open. Close it before starting a new invoice.")

        try await Self.pressInThePanel("Cancel", in: shown.shell)
        for _ in 0..<300 where command.whyTheScreenIsBusy != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(command.whyItCannotRun(container: world.container) == nil)
    }

    @Test("while Remove is asking about a draft's shoot, New invoice is refused naming that panel, never a correction")
    func newInvoiceNamesTheRemoveShootPanel() async throws {
        let world = try CorrectionScreenTests.world(paid: false, matinee: true)
        try Self.lost(world)
        try await SendSettler(modelContainer: world.container).markNotSent(world.id)
        let command = NewInvoiceCommand()
        let shown = try Self.show(world, newInvoice: command)
        defer { ViewHosting.expel() }
        _ = try await Self.openFromTheList(world, in: shown.shell)

        try await Self.press("Remove", in: shown.shell)
        let asked = try await Self.wait(in: shown.shell) { $0.asking != nil }
        #expect(asked.asking?.actions.map(\.word) == ["Keep it", "Remove the shoot"])
        for _ in 0..<300 where command.whyTheScreenIsBusy == nil { try await Task.sleep(nanoseconds: 10_000_000) }

        #expect(command.whyItCannotRun(container: world.container)
                == "The Remove shoot panel is open. Close it before starting a new invoice.")
    }

    @Test("Mark unsent asks first; Cancel changes nothing, and Mark unsent makes it a draft with Review")
    func markUnsentAsksFirst() async throws {
        let world = try Self.world()
        let shown = try Self.show(world)
        defer { ViewHosting.expel() }
        _ = try await Self.open(shown.shell)

        try await Self.press(Self.markUnsent, in: shown.shell)
        let asked = try await Self.wait(in: shown.shell) { $0.asking != nil }
        let panel = try #require(asked.asking)
        #expect(panel.title == "Mark unsent?")
        #expect(panel.says == "Invoice 1042 goes back to being a draft and keeps its number. If it did reach the "
            + "client, sending it again sends the same invoice twice.")
        #expect(panel.actions.map(\.word) == ["Cancel", Self.markUnsent])
        #expect(panel.actions.map(\.look) == [.quiet, .destructive])

        try await Self.pressInThePanel("Cancel", in: shown.shell)
        let kept = try await Self.wait(in: shown.shell) { $0.asking == nil }
        #expect(kept.band?.contains("may have gone out") == true)
        #expect(try Self.stored(world).sentStatus != .notSent)

        try await Self.press(Self.markUnsent, in: shown.shell)
        _ = try await Self.wait(in: shown.shell) { $0.asking != nil }
        try await Self.pressInThePanel(Self.markUnsent, in: shown.shell)
        let draft = try await Self.wait(in: shown.shell) { $0.asking == nil && $0.buttons.contains("Review") }
        #expect(draft.band == nil)
        #expect(draft.buttons.contains("Review"))
        #expect(!draft.buttons.contains(Self.markUnsent))
        #expect(try Self.stored(world).sentStatus == .notSent)
        #expect(try Self.stored(world).number == 1_042)
    }

    @Test("a send found while Mark unsent is asking stays sent, and the panel says so")
    func afindWinsOverMarkUnsent() async throws {
        let world = try Self.world()
        let shown = try Self.show(world)
        defer { ViewHosting.expel() }
        _ = try await Self.open(shown.shell)
        try await Self.press(Self.markUnsent, in: shown.shell)
        _ = try await Self.wait(in: shown.shell) { $0.asking != nil }

        let recorder = SentFolderRecorder(modelContainer: world.container)
        let send = try #require(try await recorder.lostSendsToCheck().first)
        _ = try await recorder.settleSend(send, foundAt: Self.begun.addingTimeInterval(30), gmailMessageID: "m1",
                                          now: Self.looked)
        try await Self.pressInThePanel(Self.markUnsent, in: shown.shell)

        let refused = try await Self.wait(in: shown.shell) { $0.asking?.actions.map(\.word) == ["Close"] }
        #expect(refused.asking?.says == "This invoice was sent, so it cannot be marked unsent.")
        #expect(try Self.stored(world).sentStatus.wasSent)
    }

    @Test("while a found send cannot be recorded the open invoice says Gmail shows it went out and offers no Mark unsent, and goes back once that clears")
    func afoundSendNotRecorded() async throws {
        let world = try Self.world()
        let shown = try Self.show(world)
        defer { ViewHosting.expel() }
        _ = try await Self.open(shown.shell)

        let found = FoundNotRecorded(email: .invoice, id: world.invoice.id, number: 1_042, client: nil,
                                     foundAt: Self.begun.addingTimeInterval(30))
        let raised = shown.problems.raise(kind: .foundSendNotRecorded, subject: found.subject, sentence: found.sentence,
                                          now: Self.looked, ifOpenAndRead: .updateQuietly)

        let says = "Gmail's Sent folder shows invoice 1042 went out on 6 Oct, but Ovation could not record it as "
            + "sent. It tries again every hour."
        let seen = try await Self.wait(in: shown.shell) { $0.band == says }
        #expect(seen.band == says)
        #expect(seen.texts.contains("Invoice 1042"))
        for word in [Self.markUnsent, "Review"] { #expect(!seen.buttons.contains(word)) }

        _ = shown.problems.resolve(raised.id, because: "recorded", now: Self.looked)
        let cleared = try await Self.wait(in: shown.shell) { $0.buttons.contains(Self.markUnsent) }
        #expect(cleared.buttons.contains(Self.markUnsent))
    }

    @Test("a send still with Gmail is not called lost: no band, no Mark unsent, no Review, and nothing to press in the list")
    func asendStillUnderWay() async throws {
        let world = try Self.world()
        let sends = SendsUnderWay()
        sends.began(world.invoice.id)
        let shown = try Self.show(world, sendsUnderWay: sends)
        defer { ViewHosting.expel() }

        let list = try await Self.look(at: shown.shell)
        #expect(list.texts.contains("1042"))
        #expect(Set(list.texts + list.buttons).isDisjoint(with: InvoiceListPresenter.Action.all))
        let open = try #require(shown.source.screen(for: world.id, footer: .fixed, launch: .beforeAnyFixture,
                                                    documentsRoot: nil))
        #expect(open.firstSend == .underWay)
        #expect(open.firstSend?.band(at: Self.looked) == nil)
        #expect(open.footAction == InvoiceScreenPresenter.FootAction.none)
    }

    @Test("a send found after it was marked unsent, with no charges kept, says the page may differ and opens the PDF that went; with none kept it offers no word",
          arguments: [true, false])
    func afoundSendWithNoChargesKept(keptAPDF: Bool) async throws {
        let documents = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let bytes = Data("%PDF-1.7 what went".utf8)
        let kept = keptAPDF ? try DocumentStore(root: documents).store(bytes, extension: "pdf") : nil
        let world = try Self.world(document: kept)
        try await SendSettler(modelContainer: world.container).markNotSent(world.id)
        let recorder = SentFolderRecorder(modelContainer: world.container)
        let send = try #require(try await recorder.lostSendsToCheck().first)
        _ = try await recorder.settleSend(send, foundAt: Self.begun.addingTimeInterval(30), gmailMessageID: "m1",
                                          now: Self.looked)
        let opened = Opened()
        let shown = try Self.show(world, documents: documents, openFile: { url in
            await opened.took(url)
            return nil
        })
        defer { ViewHosting.expel() }
        _ = try await Self.openFromTheList(world, in: shown.shell)

        let seen = try await Self.wait(in: shown.shell) { $0.band != nil }
        #expect(seen.band == "Invoice 1042 was marked unsent, and Gmail now shows it did go out on 6 Oct. Ovation did "
            + "not keep what that email charged, so this page may differ from the PDF the client has.")
        #expect(seen.texts.contains("Record a payment"))
        #expect(seen.buttons.contains("Open the PDF that went") == keptAPDF)
        guard keptAPDF else { return }

        try await Self.press("Open the PDF that went", in: shown.shell)
        for _ in 0..<500 where await opened.files.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        let file = try #require(await opened.files.first)
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test("a real click on Did it go? opens the invoice, one on Mark unsent asks, and a real Escape leaves the send as it was")
    func realClicksReachTheQuestion() async throws {
        let world = try Self.world()
        let size = CGSize(width: 1_180, height: 820)
        var window: NSWindow?
        let shown = try Self.show(world, in: { window = RealClick.host($0, size: size) })
        let clicked = try #require(window)

        let opened = try await Self.click(from: size.height - 100, by: -8, at: size.width - 45, in: clicked,
                                          until: { try await Self.look(at: shown.shell).isOpen })
        try #require(opened, "no click down the list's action column opened the invoice")
        let asked = try await Self.click(from: 12, by: 6, at: size.width - 60, in: clicked,
                                         until: { try await Self.look(at: shown.shell).asking != nil })
        try #require(asked, "no click at the right of the foot asked Mark unsent?")

        #expect(RealKey.escape(in: clicked) != .notSent)
        let closed = try await Self.wait(in: shown.shell) { $0.asking == nil }
        #expect(closed.asking == nil)
        #expect(closed.buttons.contains(Self.markUnsent))
        #expect(try Self.stored(world).sentStatus != .notSent)
    }

    private static func click(from start: CGFloat, by step: CGFloat, at x: CGFloat, in window: NSWindow,
                              until done: () async throws -> Bool) async throws -> Bool {
        for index in 0..<40 {
            try RealClick.click(at: NSPoint(x: x, y: start + CGFloat(index) * step), in: window)
            if try await done() { return true }
        }
        return false
    }

    private actor Opened {
        private(set) var files: [URL] = []
        func took(_ file: URL) { files.append(file) }
    }
}
