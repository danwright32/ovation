// ovation#937. The built side of the empty pickers design score, against
// docs/design/settled/empty-pickers.html:
//
//     bash scripts/design-score.sh empty-pickers
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So EmptyPickers/chrome-picture.mjs
// draws the settled file's own frame with the window's main area emptied, and
// writes that picture, the slot and the corner the list hangs from into
// EmptyPickers/built.json, which is the spec this reads. EmptyPickers/settled.json
// is the round's own spec, kept beside it unchanged; the first test below holds the
// two to the same fixture and width.
//
// WHAT IS DRAWN IN THE SLOT IS THE SCREEN'S OWN: a draft New invoice made in a store
// with no client, and over it the client list the head's Choose opens, built by
// `FromScratchHeading.clientList`. In the app that list is a popover, a window of
// its own that macOS places, so it is hung at the corner the design hangs it from.
//
// D2 IS NOT READ HERE. It holds of every other popup list, and `EmptyPickerTests`
// opens each of them with nothing in it and reads its words.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a list made of words cannot reach 100% however it is built.
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct EmptyPickersFixture: Decodable {
    let clients: [String]
    let client: String
    let state: String
    let emptyClientList: String
    let goToClients: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct EmptyPickersDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/EmptyPickers/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/EmptyPickers/settled.json"

    /// Noon in New York on 2026-11-12.
    private static let noon = Date(timeIntervalSince1970: 1_794_502_800)

    private static var repository: URL {
        URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Where the design hangs the client list, measured by chrome-picture.mjs, as
    /// an offset into the slot.
    private static func listCorner(in spec: DesignScoreSpec) throws -> CGPoint {
        let read = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: specPath))) as? [String: Any])
        let corner = try #require(read["list"] as? [Int], "built.json names no corner for the list")
        try #require(corner.count == 2, "built.json's list corner is not [x, y]")
        return CGPoint(x: CGFloat(corner[0]) - spec.slot.minX, y: CGFloat(corner[1]) - spec.slot.minY)
    }

    /// A draft New invoice made over a store holding the fixture's clients and the starting types.
    private static func draft(_ fixture: EmptyPickersFixture) async throws -> InvoiceScreenPresenter {
        let container = try OvationSchema.container(inMemory: true)
        for name in fixture.clients {
            container.mainContext.insert(Client(name: name, taxStatus: .notExempt))
        }
        for type in ServiceType.startingList() { container.mainContext.insert(type) }
        try container.mainContext.save()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let source = InvoiceListSource(over: container, problems: problems, now: { noon })
        defer { source.stop() }
        let command = NewInvoiceCommand()
        await command.press(now: noon, container: container, problems: problems)?.value
        let id = try #require(command.asked, "New invoice made no draft")
        return try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture,
                                          documentsRoot: nil))
    }

    /// The client list the head opens, over the draft's own clients.
    private static func clientList(_ presenter: InvoiceScreenPresenter) throws -> some View {
        let head = try #require(presenter.fromScratch, "the draft has no head to choose a client in")
        let clients = try #require(head.clients, "the draft's clients could not be read")
        return FromScratchHeading.clientList(FromScratchHeading.clientRows(for: clients),
                                             openClients: {}, choose: { _ in })
    }

    /// The screen with its client list open where the design hangs it.
    private static func built(_ presenter: InvoiceScreenPresenter, in spec: DesignScoreSpec) throws -> AnyView {
        let corner = try listCorner(in: spec)
        let list = try clientList(presenter)
        return spec.framed(
            ZStack(alignment: .topLeading) {
                InvoiceScreenView(presenter: presenter, close: {}, changeFromScratch: { _ in },
                                  openClients: {}, addLine: { _, _ in }, createType: { _, _ in },
                                  lineBeingAdded: presenter.lineItOpensWith,
                                  review: {}, history: .init(isOpen: false, marked: [], toggle: {}))
                list.fixedSize().offset(x: corner.x, y: corner.y)
            }
        )
    }

    /// D1 read off the drawn list: its words in order, and a rule between them.
    private static func checks(_ presenter: InvoiceScreenPresenter,
                               fixture: EmptyPickersFixture) throws -> [DesignScoreCheck] {
        let drawn = try clientList(presenter).inspect()
        let words = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let rules = drawn.findAll(ViewType.Divider.self).count
        let wanted = [fixture.emptyClientList, fixture.goToClients]
        return [
            DesignScoreCheck("D1", ok: words == wanted && rules == 1,
                             detail: "the open client list reads \(words) with \(rules) rule(s) in it"),
        ]
    }

    @Test("the built spec names the picture of the design's own window, its main area, the list's corner, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try Self.listCorner(in: spec) == CGPoint(x: 108, y: 49))
        let fixture = try spec.fixture(EmptyPickersFixture.self)
        #expect(fixture.clients.isEmpty)

        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: Self.repository.appending(path: Self.settledPath))) as? [String: Any])
        #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent)
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == ["f1"])
        #expect(frames.first?["width"] as? Int == Int(spec.chromeSize.width))
        let decisions = try #require(settled["decisions"] as? [[String: Any]])
        let onFrames = decisions.filter { $0["frames"] != nil }.compactMap { $0["id"] as? String }
        #expect(onFrames == ["D1"], "the decisions the settled design checks on a frame are not the one this suite reads")
    }

    @Test("the client list drawn for the score reads the settled sentence and, below a rule, Go to Clients")
    func drawsTheSettledList() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(EmptyPickersFixture.self)
        let presenter = try await Self.draft(fixture)
        #expect(presenter.client == fixture.client)

        for check in try Self.checks(presenter, fixture: fixture) {
            #expect(check.ok, "\(check.id): \(check.detail)")
        }
    }

    @Test("the empty client list as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the empty client list was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(EmptyPickersFixture.self)
        let presenter = try await Self.draft(fixture)
        let checks = try Self.checks(presenter, fixture: fixture)
        let view = try Self.built(presenter, in: spec)

        try DesignScoreCapture.capture(
            folder: folder,
            build: "A draft New invoice in a store with no client, its client list open",
            view: { _ in view },
            checks: { _ in checks })
    }
}
