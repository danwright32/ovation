import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct WhichSendWentFixture: Decodable {
    struct Extra: Decodable {
        let name: String
        let amount: String
    }
    struct Send: Decodable {
        let at: String
        let total: String
        let extra: String
    }
    let number: String
    let client: String
    let shootName: String
    let venue: String
    let dated: String
    let due: String
    let foundOn: String
    let extra: Extra
    let sends: [Send]
}

struct TwoSendsMarkedUnsent {
    let container: ModelContainer
    let id: PersistentIdentifier
    let invoice: UUID
    let sends: [UUID]
    let foundAt: Date

    var found: FoundSend { FoundSend(at: foundAt, couldBe: sends) }

    init(_ fixture: WhichSendWentFixture, documents: URL?) throws {
        container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: fixture.client, taxStatus: .notExempt)
        client.setEmail("office@cedarhillyo.example")
        context.insert(client)
        let shot = try #require(BusinessCalendar.day(forKey: "2026-08-29"))
        let made = Invoice(client: client, kind: .photography, invoiceDate: shot,
                           hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        made.dueDate = BusinessCalendar.day(forKey: "2026-09-12")
        made.number = try #require(Int64(fixture.number))
        context.insert(made)
        let shoot = Shoot(name: fixture.shootName, when: .dayOnly(shot), venue: fixture.venue)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("21:00")
        made.add(shoot)
        made.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                 describedAs: "Concert photography", for: shoot))
        let prints = LineItem.flat(.zero, describedAs: fixture.extra.name)
        made.add(prints)
        let midnight = try #require(BusinessCalendar.startOfDay(forDayKey: "2026-08-30"))
        let minutes = [19 * 60 + 2, 19 * 60 + 9]
        for (send, minute) in zip(fixture.sends, minutes) {
            prints.unitAmount = Money(cents: try #require(Int64(send.extra.replacingOccurrences(of: ".", with: ""))))
            let page = try documents.map {
                try DocumentStore(root: $0).store(Data("%PDF-1.7 the \(send.at) send".utf8), extension: "pdf")
            }
            let attempt = SendAttempt(destination: ["office@cedarhillyo.example"], copied: [], wasRedirected: false,
                                      renderSHA256: "abc", startedAt: midnight.addingTimeInterval(TimeInterval(minute * 60)),
                                      document: page)
            made.keepChargesOfTheSend(attempt, figures: try #require(SentFigures(of: made)), in: context)
            UnsentAnswer.record(.invoice, clearing: attempt, on: made, in: context)
        }
        try context.save()
        id = made.persistentModelID
        invoice = made.id
        sends = made.unsentAnswers.sorted { $0.startedAt < $1.startedAt }.map(\.id)
        foundAt = midnight.addingTimeInterval(TimeInterval(minutes[1] * 60 + 20))
    }

    func stored() throws -> Invoice {
        let wanted = id
        return try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == wanted })
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct WhichSendWentDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/WhichSendWent/built.json"
    static let builtHere = ["D1", "D2", "D3", "D4", "D5"]

    static func fixture() throws -> WhichSendWentFixture {
        try DesignScoreSpec(specPath).fixture(WhichSendWentFixture.self)
    }

    private struct Settled {
        struct Frame {
            let id: String
            let panel: String
        }
        let frames: [Frame]
        let decisions: [String: [String]]
        let checks: [String: String]

        init(beside spec: DesignScoreSpec) throws {
            let read = try #require(try JSONSerialization.jsonObject(with: Data(
                contentsOf: spec.fixtureURL.deletingLastPathComponent().appending(path: "settled.json"))) as? [String: Any])
            frames = try #require(read["frames"] as? [[String: Any]]).map { frame in
                let variant = try #require(frame["variant"] as? [String: Any])
                return Frame(id: try #require(frame["id"] as? String), panel: try #require(variant["panel"] as? String))
            }
            var checked: [String: [String]] = [:]
            var said: [String: String] = [:]
            for decision in try #require(read["decisions"] as? [[String: Any]]) {
                let id = try #require(decision["id"] as? String)
                if let check = decision["check"] as? String { said[id] = check }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
            checks = said
        }
    }

    private static let now = Date(timeIntervalSince1970: 1_788_722_400)

    private static func screen(_ two: TwoSendsMarkedUnsent, documents: URL) throws -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(
            invoice: try two.stored(), footer: .fixed, launch: .beforeAnyFixture, today: .stamping(now),
            serviceTypes: [], documentsRoot: documents,
            firstSendFacts: .init(numbersShared: [], foundNotRecorded: two.found, firstSendsAreLookedFor: true))
    }

    private static func asking(_ panel: String, on presenter: InvoiceScreenPresenter) throws -> WhichSendAsking? {
        guard panel != "none" else { return nil }
        var asking = WhichSendAsking(try #require(presenter.firstSend?.which))
        if panel == "askingFirst" { _ = asking.press(.choose(asking.which.sends[0].id), at: now) }
        return asking
    }

    private static func view(_ panel: String, on presenter: InvoiceScreenPresenter) throws -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {}, setTime: { _, _, _ in }, setDueDate: { _ in }, addLine: { _, _ in },
            createType: { _, _ in }, setDiscount: { _ in },
            payment: .init(isOpen: false, open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            resend: { _ in }, history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }),
            editingDraft: .init(change: { _ in }, askToRemoveShoot: { _, _ in }), markUnsent: {},
            whichSend: .init(ask: {}, asking: try asking(panel, on: presenter), press: { _ in }, now: { now }),
            now: { now })
    }

    private struct Words {
        let texts: [String]
        let buttons: [String]
        var besides: [String] { texts.filter { !buttons.contains($0) } }

        init(_ view: some View) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string().wordsAsTheDesignWritesThem }
            buttons = drawn.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
        }
    }

    private static func checks(_ panel: String, on presenter: InvoiceScreenPresenter, _ fixture: WhichSendWentFixture,
                               settled: Settled) throws -> [DesignScoreCheck] {
        let drawn = try view(panel, on: presenter)
        let words = try Words(drawn)
        let band = words.texts.first { $0.hasPrefix("Gmail's Sent folder shows") }
        var met = [DesignScoreCheck("D1", ok: band.map { settled.checks["D1"] == "The band reads: " + $0 } == true,
                                    detail: "the band reads \"\(band ?? "nothing")\". ")]
        switch panel {
        case "none":
            let quiet = try drawn.inspect().findAll(QuietFootWord.self).map { try $0.actualView().word }
            let others = words.buttons.filter { ["Review", "Mark unsent", "Record a payment", "Remind"].contains($0) }
            let dated = words.texts.contains { $0.contains("Dated \(fixture.dated)") }
                && words.texts.contains { $0.contains(fixture.due) }
            met.append(DesignScoreCheck("D2", ok: quiet == [WhichSendAsking.word] && others.isEmpty && dated,
                                        detail: "the foot's quiet words are \(quiet), beside \(others). "))
        case "choosing":
            let controls = InvoiceScreenView.WhichSendControls(ask: {}, asking: nil, press: { _ in }, now: { now })
            let asked = try Words(WhichSendPanel(controls: controls, asking: try #require(try asking(panel, on: presenter)),
                                                 pdf: { presenter.pdfLines[$0.pdf.id] }, open: { _ in }))
            let rows = fixture.sends.map { "The \($0.at) send, for \($0.total)" }
            let each = ["Open PDF", WhichSendAsking.answer]
            met.append(DesignScoreCheck("D3", ok: Array(asked.besides.prefix(1)) == ["Which one does the client have?"]
                                            && rows.allSatisfy(asked.texts.contains)
                                            && rows.allSatisfy { settled.checks["D3"]?.contains($0) == true }
                                            && asked.buttons == each + each + ["Cancel"],
                                        detail: "the panel reads \(asked.texts). "))
            met.append(DesignScoreCheck("D4", ok: asked.besides == ["Which one does the client have?"] + rows,
                                        detail: "besides its words to press it reads \(asked.besides). "))
        case "askingFirst":
            let content = try #require(try asking(panel, on: presenter)).panel(at: now)
            let asked = try Words(AskingPanel(content: content, press: { _ in }))
            let title = "The client has the \(fixture.sends[0].at) send?"
            let says = "Invoice \(fixture.number) becomes sent, for \(fixture.sends[0].total). If that is the wrong one, "
                + "only a correction sent to the client can change it."
            met.append(DesignScoreCheck("D5", ok: asked.besides == [title, says]
                                            && [title, says].allSatisfy { settled.checks["D5"]?.contains($0) == true }
                                            && asked.buttons == ["Cancel", WhichSendAsking.answer]
                                            && words.texts.contains(title),
                                        detail: "the panel reads \(asked.besides) with \(asked.buttons). "))
        default: break
        }
        return met
    }

    static func withDocuments<T>(_ work: (URL) async throws -> T) async throws -> T {
        let documents = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        return try await work(documents)
    }

    @Test("every frame of saying which send went is built, and meets each check the design makes on it")
    func drawsTheSettledScreens() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(WhichSendWentFixture.self)
        let settled = try Settled(beside: spec)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(settled.frames.map(\.id) == ["f1", "f2", "f3"])
        #expect(Set(settled.decisions.values.joined()) == Set(Self.builtHere))
        try await Self.withDocuments { documents in
            let presenter = try Self.screen(try TwoSendsMarkedUnsent(fixture, documents: documents), documents: documents)
            for frame in settled.frames {
                let met = try Self.checks(frame.panel, on: presenter, fixture, settled: settled)
                for id in settled.decisions[frame.id] ?? [] {
                    let check = met.first { $0.id == id }
                    #expect(check?.ok == true, "\(frame.id) \(id): \(check?.detail ?? "nothing checked it")")
                }
            }
        }
    }

    @Test("each state is pictured at the ordinary window and at 868, light and dark, for a person to look at")
    func pictures() async throws {
        guard let named = ProcessInfo.processInfo.environment["OVATION_SHOT_DIR"], !named.isEmpty else {
            print("WHICH SEND WENT SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        let directory = URL(fileURLWithPath: named)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixture = try Self.fixture()
        for width in [CGFloat(1_064), 868] {
            let two = try TwoSendsMarkedUnsent(fixture, documents: nil)
            let list = InvoiceListPresenter(
                invoices: [try two.stored()], heldMoney: [:], today: .stamping(two.foundAt), sendsUnderWay: [],
                foundNotRecorded: [.init(email: .invoice, id: two.invoice, found: two.found)])
            try OffscreenShot.capture(AnyView(InvoiceListView(presenter: list, selected: .constant(nil), open: { _ in })),
                                      size: CGSize(width: width - OvationWindow.railWidth, height: 200), scheme: .light,
                                      to: directory.appending(path: "row-\(Int(width)).png"))
        }
        try await Self.withDocuments { documents in
            let presenter = try Self.screen(try TwoSendsMarkedUnsent(fixture, documents: documents), documents: documents)
            for panel in ["none", "choosing", "askingFirst"] {
                for width in [CGFloat(1_064), 868] {
                    let size = CGSize(width: width - OvationWindow.railWidth, height: 560)
                    for (scheme, called) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                        try OffscreenShot.capture(AnyView(try Self.view(panel, on: presenter)), size: size, scheme: scheme,
                                                  to: directory.appending(path: "\(panel)-\(Int(width))-\(called).png"))
                    }
                }
            }
        }
    }

    @Test("saying which send went as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so saying which send went was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(WhichSendWentFixture.self)
        let settled = try Settled(beside: spec)
        let panels = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0.panel) })
        try await Self.withDocuments { documents in
            let presenter = try Self.screen(try TwoSendsMarkedUnsent(fixture, documents: documents), documents: documents)
            var undrawn: [String] = []
            var unread: [String] = []
            try DesignScoreCapture.capture(
                folder: folder, build: "InvoiceScreenView where Gmail shows one of two sends went",
                view: { id in
                    do {
                        return spec.framed(AnyView(try Self.view(panels[id] ?? "none", on: presenter)))
                    } catch {
                        undrawn.append("\(id): \(error)")
                        return spec.framed(AnyView(Color.clear))
                    }
                },
                checks: { id in
                    var met: [DesignScoreCheck] = []
                    do {
                        met = try Self.checks(panels[id] ?? "", on: presenter, fixture, settled: settled)
                    } catch {
                        unread.append("\(id): \(error)")
                    }
                    return met + (settled.decisions[id] ?? []).filter { wanted in !met.contains { $0.id == wanted } }
                        .map { DesignScoreCheck($0, ok: false, detail: "not read by this suite") }
                })
            #expect(undrawn.isEmpty, "a frame could not be drawn: \(undrawn)")
            #expect(unread.isEmpty, "a frame could not be read: \(unread)")
        }
    }
}
