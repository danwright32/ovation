import Foundation
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct CopyToFixture: Decodable {
    let first: String
    let second: String
    let bad: String
    let said: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CopyToDesignScoreTests {

    static let folder = "OvationHostedTests/DesignScore/CopyTo"
    static let frames = ["f1", "f2", "f3", "f4"]

    private static func spec(_ frame: String) throws -> DesignScoreSpec {
        try DesignScoreSpec("\(folder)/built-\(frame).json")
    }

    private static func review(_ frame: String, _ fixture: CopyToFixture) async throws -> InvoiceReview {
        let review = try await ReviewSheetShotTests.review(redirected: false, dueToday: false,
                                                           day: Date(timeIntervalSince1970: 1_790_000_000))
        let copied = switch frame {
        case "f2", "f4": [fixture.first]
        case "f3": [fixture.first, fixture.second]
        default: [String]()
        }
        for address in copied {
            type(address, on: review)
            review.finishCopyingTo()
        }
        if frame == "f2" { type(fixture.second, on: review) }
        if frame == "f4" {
            type(fixture.bad, on: review)
            review.finishCopyingTo()
        }
        return review
    }

    private static func type(_ text: String, on review: InvoiceReview) {
        review.copyTo.addSomeone()
        review.copyTo.type(text)
    }

    private struct Drawn {
        let labels: [String]
        let row: [String]
        let removes: Set<String>
        let field: String?
        let sendIsOff: Bool

        @MainActor
        init(_ review: InvoiceReview) throws {
            let sheet = try ReviewSheet(presenter: review.presenter, review: review, close: {}).inspect()
            labels = try sheet.findAll(ReviewFieldLabel.self).map { try $0.actualView().text }
            let row = try sheet.find(CopyToRow.self)
            var words: [String] = []
            for said in row.findAll(ViewType.Text.self).compactMap({ try? $0.string() })
            where said == "Remove" || !words.contains(said) { words.append(said) }
            self.row = words.filter { !["", "Copy to", "Remove"].contains($0) }
            removes = Set(row.findAll(ViewType.Button.self).compactMap { try? $0.accessibilityLabel().string() })
            field = try? row.find(ViewType.TextField.self).input()
            sendIsOff = try ReviewFoot(review: review, cancel: {}).inspect().find(button: "Send").isDisabled()
        }

        var said: String {
            "the row reads \(row), its field \(field ?? "is not drawn"), it offers \(removes.sorted()), "
                + "and Send is \(sendIsOff ? "off" : "on")"
        }
    }

    private static func check(_ frame: String, _ drawn: Drawn, _ fixture: CopyToFixture) -> DesignScoreCheck {
        switch frame {
        case "f1":
            return DesignScoreCheck(
                "D1", ok: drawn.labels == ["Going to", "Copy to", "Subject", "Message"]
                    && drawn.row == ["Add someone"] && drawn.field == nil && drawn.removes.isEmpty,
                detail: "the fields are \(drawn.labels), and \(drawn.said)")
        case "f2":
            return DesignScoreCheck(
                "D2", ok: drawn.row == [fixture.first] && drawn.field == fixture.second
                    && drawn.removes == ["Remove \(fixture.first)"] && !drawn.sendIsOff,
                detail: drawn.said)
        case "f3":
            return DesignScoreCheck(
                "D3", ok: drawn.row == [fixture.first, fixture.second, "Add someone"] && drawn.field == nil
                    && drawn.removes == ["Remove \(fixture.first)", "Remove \(fixture.second)"] && !drawn.sendIsOff,
                detail: drawn.said)
        default:
            return DesignScoreCheck(
                "D4", ok: drawn.row == [fixture.first, fixture.said] && drawn.field == fixture.bad && drawn.sendIsOff,
                detail: drawn.said)
        }
    }

    @Test("each frame's built spec names the picture of that frame, the slot its row is drawn in, and the round's fixture and width")
    func readsTheSpecs() throws {
        let url = try Self.spec("f1").fixtureURL.deletingLastPathComponent().appending(path: "settled.json")
        let settled = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == Self.frames)
        let heights: [String: CGFloat] = ["f1": 67, "f2": 99, "f3": 119, "f4": 146]
        for frame in frames {
            let id = try #require(frame["id"] as? String)
            let spec = try Self.spec(id)
            #expect(spec.slot == CGRect(x: 591, y: 249, width: 356, height: try #require(heights[id])), "\(id)")
            #expect(spec.chromeURL.lastPathComponent == "chrome-\(id).png")
            #expect(spec.window == spec.slot.insetBy(dx: -4, dy: 0), "\(id)")
            #expect(frame["width"] as? Int == Int(spec.chromeSize.width), "\(id)")
            #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent, "\(id)")
        }
        #expect(try Self.spec("f1").fixture(CopyToFixture.self).said == CopyTo.notAnAddress)
    }

    @Test("each frame draws its state, and no frame passes another's check")
    func drawsTheSettledStates() async throws {
        let fixture = try Self.spec("f1").fixture(CopyToFixture.self)
        for frame in Self.frames {
            let drawn = try Drawn(try await Self.review(frame, fixture))
            for asked in Self.frames {
                let check = Self.check(asked, drawn, fixture)
                #expect(check.ok == (asked == frame), "\(check.id) on \(frame): \(check.detail)")
            }
        }
    }

    @Test("the Copy to row as built, in each settled state, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the Copy to row was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let fixture = try Self.spec("f1").fixture(CopyToFixture.self)
        var drawn: [String: (view: AnyView, check: DesignScoreCheck)] = [:]
        for frame in Self.frames {
            let review = try await Self.review(frame, fixture)
            let row = CopyToRow(review: review).frame(width: ReviewSheet.fieldWidth)
            drawn[frame] = (try Self.spec(frame).framed(row), Self.check(frame, try Drawn(review), fixture))
        }
        try DesignScoreCapture.capture(
            folder: folder, build: "CopyToRow",
            view: { drawn[$0]?.view ?? AnyView(EmptyView()) },
            checks: { drawn[$0].map { [$0.check] } ?? [] })
    }
}
