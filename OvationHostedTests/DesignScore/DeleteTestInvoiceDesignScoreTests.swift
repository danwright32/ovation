import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct DeleteTestInvoiceFixture: Decodable {
    let number: String
    let venue: String
    let shootDate: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DeleteTestInvoiceDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/DeleteTestInvoice/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/DeleteTestInvoice/settled.json"

    static let question = "Delete test invoice 1042?"
    static let sentence = "It and its sent email record are removed for good."

    private static func panel(for fixture: DeleteTestInvoiceFixture) throws -> AskingPanelContent {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let number = try #require(Int64(fixture.number), "the fixture's number is not a number")
        return DeleteTestInvoiceAsking(invoice: invoice.persistentModelID, number: number,
                                       refusal: nil).panel
    }

    @MainActor
    private struct Drawn {
        let besidesButtons: [String]
        let buttons: [String]
        let deleteItColor: Color?

        init(_ panel: AskingPanelContent) throws {
            let drawn = try AskingPanel(content: panel, press: { _ in }).inspect()
            let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            let words = drawn.findAll(ViewType.Button.self)
                .compactMap { try? $0.labelView().text().string() }
            buttons = words
            besidesButtons = texts.filter { !words.contains($0) }
            deleteItColor = try? drawn.find(button: "Delete it").foregroundStyleShapeStyle(Color.self)
        }
    }

    @Test("the built spec names the picture of the design's window with its main area emptied, that area and the window, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(DeleteTestInvoiceFixture.self).number == "1042")

        let repository = spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: Self.settledPath))) as? [String: Any])
        #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent)
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == ["f1"])
        #expect(frames.first?["width"] as? Int == Int(spec.chromeSize.width))
    }

    @Test("the panel drawn for the score asks Delete test invoice 1042?, says its one sentence, and offers Keep it then Delete it in the harm color")
    func drawsTheSettledPanel() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let drawn = try Drawn(try Self.panel(for: spec.fixture(DeleteTestInvoiceFixture.self)))

        #expect(drawn.besidesButtons == [Self.question, Self.sentence])
        #expect(drawn.buttons == ["Keep it", "Delete it"])
        #expect(drawn.deleteItColor == AskingPanel.destructive)
        #expect(AskingPanel.destructive == Color(hex: 0x8C4A3C), "the design record's button.harm")
    }

    @Test("the score draws the live invoice screen under the panel, its foot offering Remind and Record a payment")
    func drawsTheLiveScreenUnderThePanel() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(DeleteTestInvoiceFixture.self)
        let words = try CancelInvoiceDesignScoreTests.footWords(under: CancelInvoiceDesignScoreTests.built(
            Self.panel(for: fixture),
            over: CancelInvoiceDesignScoreTests.screenBehindThePanel(number: fixture.number, venue: fixture.venue), in: spec))
        #expect(words.contains("Record a payment") && words.contains("Remind"), "the screen under the panel reads \(words)")
        #expect(words.contains("Invoice 1042"), "the screen under the panel reads \(words)")
        #expect(words.contains("\(fixture.venue), \(fixture.shootDate)"),
                "the screen under the panel does not write the fixture's venue under its shoot: \(words)")
    }

    @Test("the delete test invoice panel as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the delete test invoice panel was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(DeleteTestInvoiceFixture.self)
        let panel = try Self.panel(for: fixture)
        let screen = try CancelInvoiceDesignScoreTests.screenBehindThePanel(number: fixture.number, venue: fixture.venue)
        let drawn = try Drawn(panel)
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView of a sent invoice still owed, under InvoiceScreenView.askingSheet",
            view: { _ in CancelInvoiceDesignScoreTests.built(panel, over: screen, in: spec) },
            checks: { _ in
                [
                    DesignScoreCheck("D2", ok: drawn.besidesButtons.first == Self.question,
                                     detail: "the panel's heading reads \(drawn.besidesButtons.first ?? "nothing")"),
                    DesignScoreCheck("D3", ok: Array(drawn.besidesButtons.dropFirst()) == [Self.sentence],
                                     detail: "under its heading the panel reads \(Array(drawn.besidesButtons.dropFirst()))"),
                    DesignScoreCheck("D4", ok: drawn.buttons == ["Keep it", "Delete it"]
                                        && drawn.deleteItColor == AskingPanel.destructive,
                                     detail: "the panel's buttons read, in order, \(drawn.buttons), and Delete it is drawn in \(drawn.deleteItColor.map { "\($0)" } ?? "a color that could not be read")"),
                ]
            })
    }
}
