import AppKit
import SwiftUI
import Testing
@testable import Ovation

/// Text given a design record's line height is as tall as the browser draws it:
/// every line the multiple of its size, the first and the last included.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DesignLineTests {

    private static func height(_ text: String, size: CGFloat, multiple: CGFloat,
                               design: Font.Design = .default) -> CGFloat {
        let view = Text(text)
            .font(.system(size: size, design: design))
            .designLine(size: size, multiple: multiple, design: design)
            .fixedSize()
        return NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 2000, height: 2000)).height
    }

    @Test("a line of text is the design's multiple of its size tall, at the sizes the panels use",
          arguments: [(13.0, 1.45), (12.0, 1.55), (13.5, 1.55)])
    func oneLine(_ size: Double, _ multiple: Double) {
        let height = Self.height("Delete it", size: size, multiple: multiple)
        #expect(abs(height - size * multiple) <= 0.5, "one line is \(height) tall, not \(size * multiple)")
    }

    @Test("three lines are three times one, so the spacing between lines is the design's too")
    func threeLines() {
        let height = Self.height("one\ntwo\nthree", size: 13, multiple: 1.45)
        #expect(abs(height - 3 * 13 * 1.45) <= 1, "three lines are \(height) tall, not \(3 * 13 * 1.45)")
    }

    @Test("a serif heading is the design's multiple of its size tall")
    func serif() {
        let height = Self.height("Delete this draft", size: 21, multiple: 1.55, design: .serif)
        #expect(abs(height - 21 * 1.55) <= 0.5, "the heading is \(height) tall, not \(21 * 1.55)")
    }

    /// The control (L1): without it the same text is shorter than the design draws
    /// it, so the tests above measure the line height and not the text.
    @Test("text left at SwiftUI's own line height is shorter than the design's")
    func theControl() {
        let plain = Text("one\ntwo\nthree").font(.system(size: 13)).fixedSize()
        let height = NSHostingController(rootView: plain).sizeThatFits(in: CGSize(width: 2000, height: 2000)).height
        #expect(height < 3 * 13 * 1.45 - 2, "plain text is already \(height) tall")
    }
}
