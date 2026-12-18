// ovation#1017. The built side of the delete test invoice panel's design score,
// against docs/design/settled/delete-test-invoice.html:
//
//     bash scripts/design-score.sh delete-test-invoice
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So DeleteTestInvoice/chrome-picture.mjs
// draws the settled file's own frame with the round's slot emptied, and writes that
// picture and the slot it measured into DeleteTestInvoice/built.json, which is the
// spec this reads. DeleteTestInvoice/settled.json is the round's own spec, kept
// beside it unchanged; the first test below holds the two to the same fixture and
// width.
//
// WHAT IS DRAWN IN THE SLOT IS THE SCREEN'S OWN COMPOSITION, `InvoiceScreenView.
// askingSheet`, put where the app puts the invoice screen: in the window below its
// title bar and beside the rail. From there it reaches the whole window, as the
// design's frame does. It is the panel the cancel question is asked in, given this
// question's words, so the two cannot come to look different.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a panel made of words cannot reach 100% however it is built.
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct DeleteTestInvoiceFixture: Decodable {
    let number: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DeleteTestInvoiceDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/DeleteTestInvoice/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/DeleteTestInvoice/settled.json"

    static let question = "Delete test invoice 1042?"
    static let sentence = "It and its sent email record are removed for good."

    /// The panel the screen asks with for the fixture's invoice.
    private static func panel(for fixture: DeleteTestInvoiceFixture) throws -> AskingPanelContent {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let number = try #require(Int64(fixture.number), "the fixture's number is not a number")
        return DeleteTestInvoiceAsking(invoice: invoice.persistentModelID, number: number,
                                       refusal: nil).panel
    }

    /// The asking panel as the invoice screen floats it, from where that screen sits
    /// in the window the chrome pictures: below the title bar and beside the rail.
    private static func built(_ panel: AskingPanelContent, in spec: DesignScoreSpec) -> AnyView {
        spec.framed(
            InvoiceScreenView.askingSheet(.init(panel: panel, press: { _ in }, escape: nil))
                .padding(.leading, OvationWindow.railWidth)
                .padding(.top, ShellView.titleBarHeight)
        )
    }

    /// What the panel draws, read off the view rather than the value it was given,
    /// so a check passes only on words and a color that reached the picture.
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

    @Test("the built spec names the picture of the design's own frame, the slot its veil covers, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(DeleteTestInvoiceFixture.self).number == "1042")

        // The round's own spec, which made the settled file, agrees on what both
        // sides draw: the same fixture file, at the same width.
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

    @Test("the delete test invoice panel as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the delete test invoice panel was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let panel = try Self.panel(for: spec.fixture(DeleteTestInvoiceFixture.self))
        let drawn = try Drawn(panel)
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView.askingSheet",
            view: { _ in Self.built(panel, in: spec) },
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
