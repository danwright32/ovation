// ovation#47. The built side of the cancel panel's design score, against
// docs/design/settled/cancel-invoice.html:
//
//     bash scripts/design-score.sh cancel-invoice
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So CancelInvoice/chrome-picture.mjs
// draws the settled file's own frame with the round's slot emptied, and writes that
// picture and the slot it measured into CancelInvoice/built.json, which is the spec
// this reads. CancelInvoice/settled.json is the round's own spec, kept beside it
// unchanged; the first test below holds the two to the same fixture and width.
//
// WHAT IS DRAWN IN THE SLOT IS THE SCREEN'S OWN COMPOSITION, `InvoiceScreenView.
// askingSheet`, where the app puts it: over the invoice screen, which is the window
// below its title bar and beside the rail. The design's frame dims the whole window
// and centers the panel in it, and that difference is the score's to report, not
// this suite's to draw away.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a panel made of words cannot reach 100% however it is built.
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct CancelInvoiceFixture: Decodable {
    let number: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CancelInvoiceDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/CancelInvoice/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/CancelInvoice/settled.json"

    /// The panel the screen asks with for the fixture's invoice.
    private static func panel(for fixture: CancelInvoiceFixture) throws -> AskingPanelContent {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = Invoice(client: nil, kind: .photography, invoiceDate: nil,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let number = try #require(Int64(fixture.number), "the fixture's number is not a number")
        return CancelInvoiceAsking(invoice: invoice.persistentModelID, number: number,
                                   refusal: nil).panel
    }

    /// The asking panel as the invoice screen floats it, placed in the window the
    /// chrome pictures: below the title bar and beside the rail.
    private static func built(_ panel: AskingPanelContent, in spec: DesignScoreSpec) -> AnyView {
        spec.framed(
            InvoiceScreenView.askingSheet(.init(panel: panel, press: { _ in }, escape: nil))
                .padding(.leading, OvationWindow.railWidth)
                .padding(.top, ShellView.titleBarHeight)
        )
    }

    @Test("the built spec names the picture of the design's own frame, the slot its veil covers, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(CancelInvoiceFixture.self).number == "1042")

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

    @Test("the panel drawn for the score is titled Cancel invoice 1042? with Keep it, Cancel it, Cancel and redraft in that order, and no other text")
    func drawsTheSettledPanel() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let panel = try Self.panel(for: spec.fixture(CancelInvoiceFixture.self))
        let texts = try AskingPanel(content: panel, press: { _ in }).inspect()
            .findAll(ViewType.Text.self).map { try $0.string() }
        #expect(texts == ["Cancel invoice 1042?", "Keep it", "Cancel it", "Cancel and redraft"])
    }

    @Test("the cancel panel as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the cancel panel was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let panel = try Self.panel(for: spec.fixture(CancelInvoiceFixture.self))
        // What the panel draws, read off the view rather than the value it was
        // given, so a check passes only on words that reached the picture.
        let drawn = try AskingPanel(content: panel, press: { _ in }).inspect()
        let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let buttons = drawn.findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        let besides = texts.filter { !buttons.contains($0) }
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView.askingSheet",
            view: { _ in Self.built(panel, in: spec) },
            checks: { _ in
                [
                    DesignScoreCheck("D1", ok: besides == ["Cancel invoice 1042?"],
                                     detail: "besides its buttons the panel reads \(besides)"),
                    DesignScoreCheck("D2", ok: buttons == ["Keep it", "Cancel it", "Cancel and redraft"],
                                     detail: "the panel's buttons read, in order, \(buttons)"),
                ]
            })
    }
}
