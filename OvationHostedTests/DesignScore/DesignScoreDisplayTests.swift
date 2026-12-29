import AppKit
import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DesignScoreDisplayTests {

    static func picture(_ wide: Int, _ high: Int) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    static func refusal(window: CGImage, plain: CGImage) throws -> DesignScoreCaptureError? {
        let kept = (DesignScoreCapture.handedBack, DesignScoreCapture.plainHandedBack)
        defer { (DesignScoreCapture.handedBack, DesignScoreCapture.plainHandedBack) = kept }
        DesignScoreCapture.handedBack = { _ in window }
        DesignScoreCapture.plainHandedBack = { _ in plain }
        let url = FileManager.default.temporaryDirectory.appending(path: "design-score-display-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try DesignScoreCapture.render(AnyView(Color.white), width: 40, height: 30, to: url)
            return nil
        } catch let error as DesignScoreCaptureError {
            return error
        }
    }

    @Test("a window pictured at the wrong size beside a plain window pictured right is the window's fault, naming both")
    func blamesTheWindow() throws {
        let refused = try Self.refusal(window: Self.picture(79, 59), plain: Self.picture(200, 120))
        guard case .render(let why)? = refused else {
            Issue.record("the capture answered \(String(describing: refused))")
            return
        }
        #expect(why.contains("pictured 79 by 59 pixels, no whole multiple of the 40 by 30 points it shows"), "\(why)")
        #expect(why.contains("with \(DesignScoreDisplay.words(DesignScoreDisplay.attached()))"), "\(why)")
        #expect(why.hasSuffix("a plain window of 100 by 60 points pictured 200 by 120 pixels"), "\(why)")
    }

    @Test("a plain window pictured at the wrong size too is the display's fault, and the refusal says so")
    func blamesTheDisplay() throws {
        let refused = try Self.refusal(window: Self.picture(79, 59), plain: Self.picture(182, 110))
        guard case .displayScale(let why)? = refused else {
            Issue.record("the capture answered \(String(describing: refused))")
            return
        }
        #expect(why.hasSuffix("a plain window of 100 by 60 points pictured 182 by 110 pixels"), "\(why)")
        #expect(refused?.description.contains("could not be measured on this display") == true)
    }

    @Test("a window pictured at a whole multiple is drawn, whatever a plain window would be")
    func drawsAWholeMultiple() throws {
        #expect(try Self.refusal(window: Self.picture(80, 60), plain: Self.picture(182, 110)) == nil)
    }

    @Test("a picture is a whole multiple only when both sides grew by the same whole number",
          arguments: [(100, 60, true), (200, 120, true), (182, 110, false), (200, 110, false), (99, 59, false), (0, 0, false)])
    func readsAWholeMultiple(wide: Int, high: Int, whole: Bool) {
        let plain = DesignScoreCapture.PlainWindow(wide: 100, high: 60, pixelsWide: wide, pixelsHigh: high)
        #expect(plain.isWholeMultiple == whole)
    }

    @Test("the displays are counted and each is described, asleep or not")
    func describesTheDisplays() {
        let awake = DesignScoreDisplay(points: CGSize(width: 1512, height: 982),
                                       pixels: CGSize(width: 3024, height: 1964), scale: 2, asleep: false)
        let asleep = DesignScoreDisplay(points: CGSize(width: 1920, height: 1080),
                                        pixels: CGSize(width: 2880, height: 1620), scale: 1.5, asleep: true)
        #expect(DesignScoreDisplay.words([]) == "0 displays")
        #expect(DesignScoreDisplay.words([awake]) == "1 display: 1512 by 982 points in 3024 by 1964 pixels at scale 2")
        #expect(DesignScoreDisplay.words([awake, asleep])
            == "2 displays: 1512 by 982 points in 3024 by 1964 pixels at scale 2; 1920 by 1080 points in 2880 by 1620 pixels at scale 1.5, asleep")
    }
}
