// ovation#1012. The built side of the review signature's design score, against
// docs/design/settled/review-signature.html:
//
//     bash scripts/design-score.sh review-signature
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled review and send sheet, and a
// SwiftUI snapshot can only draw a picture's chrome. So ReviewSignature/
// chrome-picture.mjs draws each of the settled file's frames with the round's slot
// hidden, and writes that picture, the slot it measured and the field's own box in
// it into ReviewSignature/built-<frame>.json, which are the specs this reads. A SPEC A FRAME, because the
// round greys the sheet's Send in two of its frames and each state's field is a
// different height. ReviewSignature/settled.json is the round's own spec, kept
// beside them unchanged; the first test below holds them to one fixture and width.
//
// WHAT IS DRAWN IN THE SLOT IS THE SHEET'S OWN MESSAGE FIELD, `ReviewMessageField`,
// over a review opened as the app opens one, its message the fixture's and its
// signature in the state the frame names. THE FIXTURE'S SIGNATURE IS HANDED OVER AS
// GMAIL WOULD HOLD IT: its lines as markup with the name bold and the address a
// link, and the design's own drawing of the mark as its picture, so the field draws
// it through the same reading every real signature goes through.
//
// SEND IS READ OFF THE SHEET'S OWN `ReviewMessage`, never off the chrome picture,
// which is the design's Send on both sides.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a field made of words cannot reach 100% however it is built.
import Foundation
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct ReviewSignatureFixture: Decodable {
    let message: String
    let signature: [String]
    let refused: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ReviewSignatureDesignScoreTests {

    static let folder = "OvationHostedTests/DesignScore/ReviewSignature"
    static let frames = ["f1", "f2", "f3"]
    private static let day = Date(timeIntervalSince1970: 1_790_000_000)
    private static let markSource = "https://pictures.example/mark.png"

    private static func spec(_ frame: String) throws -> DesignScoreSpec {
        try DesignScoreSpec("\(folder)/built-\(frame).json")
    }

    private static func json(_ name: String) throws -> [String: Any] {
        let url = try spec("f1").fixtureURL.deletingLastPathComponent().appending(path: name)
        let read = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try #require(read, "\(folder)/\(name) is not a spec")
    }

    /// The box in a frame's chrome picture of what the round's builder draws in
    /// the slot, which is the message field. The slot keeps room above and below
    /// it that is the sheet's.
    private static func field(_ frame: String) throws -> CGRect {
        let chrome = try #require(try json("built-\(frame).json")["chrome"] as? [String: Any])
        let box = try #require(chrome["field"] as? [NSNumber], "built-\(frame).json names no field")
        try #require(box.count == 4)
        return CGRect(x: box[0].doubleValue, y: box[1].doubleValue,
                      width: box[2].doubleValue, height: box[3].doubleValue)
    }

    /// The fixture's signature as Gmail would hold it, with the design's drawing
    /// of the mark as its picture, at the size the design draws it.
    private static func signature(_ fixture: ReviewSignatureFixture) throws -> ReviewSignature {
        try #require(fixture.signature.count == 3, "the fixture's signature is not a name, a business and an address")
        let url = try spec("f1").fixtureURL.deletingLastPathComponent().appending(path: "mark.png")
        let bytes = try Data(contentsOf: url)
        let picture = try #require(SignaturePicture(bytes: bytes), "mark.png is not a picture")
        // The sheet draws a signature a little smaller than Gmail does, pictures
        // included, so the markup asks for the mark that much larger.
        let width = Double(picture.image.width) / SignatureDrawing.scale
        let height = Double(picture.image.height) / SignatureDrawing.scale
        let html = #"<div><img src="\#(markSource)" width="\#(width)" height="\#(height)"></div>"#
            + "<div><b>\(fixture.signature[0])</b></div>"
            + "<div>\(fixture.signature[1])</div>"
            + #"<div><a href="https://\#(fixture.signature[2])">\#(fixture.signature[2])</a></div>"#
        return try #require(ReviewSignature(html: html, pictures: [markSource: picture]),
                            "the fixture's signature did not read as one")
    }

    /// A review in the state a frame draws, its message the fixture's. The one
    /// still loading asks until it is stopped, which whoever opens it must do.
    private static func review(_ frame: String, _ fixture: ReviewSignatureFixture) async throws -> InvoiceReview {
        let review: InvoiceReview
        switch frame {
        case "f1":
            let loaded = try signature(fixture)
            review = try await ReviewSheetShotTests.review(
                redirected: false, dueToday: false, day: day, signature: { _ in .success(loaded) })
        case "f2":
            review = try await ReviewSheetShotTests.review(
                redirected: false, dueToday: false, day: day,
                signature: HostedSignatures.neverAnswers, awaitingSignature: false)
        default:
            review = try await ReviewSheetShotTests.review(
                redirected: false, dueToday: false, day: day, signature: HostedSignatures.doesNotLoad)
        }
        review.message = fixture.message
        return review
    }

    private static func reviews(_ fixture: ReviewSignatureFixture) async throws -> [String: InvoiceReview] {
        var reviews: [String: InvoiceReview] = [:]
        for frame in frames { reviews[frame] = try await review(frame, fixture) }
        return reviews
    }

    /// What the sheet draws for a review, read off its views.
    private struct Drawn {
        let message: String
        let ruleIsBetween: Bool
        let signature: [String]
        let place: [String]
        let pressable: [String]
        let bars: [CGFloat]
        let sendIsOff: Bool

        @MainActor
        init(_ review: InvoiceReview) throws {
            let box = try ReviewMessageField(review: review).inspect().vStack().vStack(1)
            message = try box.textEditor(0).input()
            let place = try box.view(ReviewSignaturePlace.self, 1)
            ruleIsBetween = (try? place.vStack().view(DashedRule.self, 0)) != nil
            signature = (try? place.find(SignatureDrawing.self).findAll(ViewType.Text.self)
                .map { try $0.string() }) ?? []
            self.place = place.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            pressable = place.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
            bars = place.findAll(ViewType.Shape.self).compactMap { try? $0.fixedWidth() }
            sendIsOff = try ReviewMessage(review: review).inspect().find(button: "Send").isDisabled()
        }
    }

    /// The design's decisions, each as its check words it, read off what a frame
    /// draws.
    private static func checks(_ frame: String, _ drawn: Drawn,
                               _ fixture: ReviewSignatureFixture) -> [DesignScoreCheck] {
        let send = "Send is \(drawn.sendIsOff ? "off" : "on")"
        switch frame {
        case "f1":
            return [DesignScoreCheck(
                "D1",
                ok: drawn.message == fixture.message && drawn.ruleIsBetween && drawn.signature == fixture.signature,
                detail: "the box holds the message \(drawn.message == fixture.message ? "as written" : "changed"), "
                    + "\(drawn.ruleIsBetween ? "a dashed rule" : "no dashed rule"), then \(drawn.signature)")]
        case "f2":
            return [DesignScoreCheck(
                "D3", ok: drawn.bars.count == 4 && drawn.place.isEmpty && drawn.sendIsOff,
                detail: "the place holds bars \(drawn.bars) and the words \(drawn.place), and \(send)")]
        default:
            let said = drawn.place.filter { !drawn.pressable.contains($0) }
            return [
                DesignScoreCheck(
                    "D4",
                    ok: drawn.place == [fixture.refused, "Try again"] && drawn.pressable == ["Try again"] && drawn.sendIsOff,
                    detail: "the place reads \(drawn.place), \(drawn.pressable) can be pressed, and \(send)"),
                DesignScoreCheck("D5", ok: said == ["Your signature didn't load from Gmail."],
                                 detail: "the refusal reads \(said)"),
            ]
        }
    }

    /// The message field for a review, where the frame's design draws it.
    private static func built(_ review: InvoiceReview, _ frame: String) throws -> AnyView {
        let spec = try spec(frame)
        let field = try field(frame)
        return spec.framed(
            ReviewMessageField(review: review)
                .frame(width: field.width, height: field.height, alignment: .topLeading)
                .padding(.leading, field.minX - spec.slot.minX)
                .padding(.top, field.minY - spec.slot.minY)
        )
    }

    @Test("each frame's built spec names the picture of that frame, a slot holding its message field, and the round's fixture and width")
    func readsTheSpecs() throws {
        let settled = try Self.json("settled.json")
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == Self.frames)
        let slots: [String: CGRect] = [
            "f1": CGRect(x: 591, y: 232, width: 356, height: 352),
            "f2": CGRect(x: 591, y: 255, width: 356, height: 329),
            "f3": CGRect(x: 591, y: 256, width: 356, height: 283),
        ]
        for frame in frames {
            let id = try #require(frame["id"] as? String)
            let spec = try Self.spec(id)
            #expect(spec.slot == slots[id], "\(id)")
            #expect(frame["width"] as? Int == Int(spec.chromeSize.width), "\(id)")
            #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent, "\(id)")
            let field = try Self.field(id)
            #expect(spec.slot.contains(field), "\(id): the field is outside its slot")
            #expect(field.width == spec.slot.width && field.height > spec.slot.height - 24, "\(id)")
        }
        let fixture = try Self.spec("f1").fixture(ReviewSignatureFixture.self)
        #expect(fixture.refused == "Your signature didn't load from Gmail.")
        #expect(fixture.signature.count == 3)
    }

    @Test("each frame draws its state: the fixture's signature under the message and a rule, four bars and a Send that waits, the refusal with Try again and a Send that is off")
    func drawsTheSettledStates() async throws {
        let fixture = try Self.spec("f1").fixture(ReviewSignatureFixture.self)
        let reviews = try await Self.reviews(fixture)
        defer { reviews.values.forEach { $0.stopLoadingSignature() } }

        var failed: [String] = []
        for frame in Self.frames {
            let drawn = try Drawn(try #require(reviews[frame]))
            failed += Self.checks(frame, drawn, fixture).filter { !$0.ok }.map { "\($0.id) in \(frame): \($0.detail)" }
            #expect(drawn.message == fixture.message, "\(frame)")
            #expect(drawn.ruleIsBetween, "\(frame)")
        }
        #expect(failed.isEmpty)

        let loaded = try Drawn(try #require(reviews["f1"]))
        #expect(!loaded.sendIsOff)
        #expect(loaded.bars.isEmpty)
        // A check that passes on every frame decides nothing, so each is held to
        // fail on a frame that is not its own.
        let refused = try Drawn(try #require(reviews["f3"]))
        #expect(Self.checks("f1", refused, fixture).allSatisfy { !$0.ok })
        #expect(Self.checks("f2", loaded, fixture).allSatisfy { !$0.ok })
        #expect(Self.checks("f3", loaded, fixture).allSatisfy { !$0.ok })
    }

    @Test("the message field as built, in each of the signature's three states, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the review signature was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let fixture = try Self.spec("f1").fixture(ReviewSignatureFixture.self)
        let reviews = try await Self.reviews(fixture)
        defer { reviews.values.forEach { $0.stopLoadingSignature() } }
        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "ReviewMessageField",
            view: { frame in
                do {
                    return try Self.built(try #require(reviews[frame]), frame)
                } catch {
                    unread.append("\(frame): \(error)")
                    return AnyView(EmptyView())
                }
            },
            checks: { frame in
                do {
                    return Self.checks(frame, try Drawn(try #require(reviews[frame])), fixture)
                } catch {
                    unread.append("\(frame): \(error)")
                    return []
                }
            })
        #expect(unread.isEmpty, "a frame's field could not be drawn or read")
    }
}
