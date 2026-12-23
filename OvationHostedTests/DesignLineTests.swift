import AppKit
import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DesignLineTests {

    private static func height(_ view: some View) -> CGFloat {
        NSHostingController(rootView: view.fixedSize())
            .sizeThatFits(in: CGSize(width: 2000, height: 2000)).height
    }

    private static let three = "one\ntwo\nthree"

    @Test("a line of text is the design's multiple of its size tall, in the styles the panels use",
          arguments: [OvationType.sentence, .sentenceStrong, .small, .row, .rowStrong])
    func oneLine(_ style: OvationType) {
        let height = Self.height(Text("Delete it").typeStyle(style))
        let designs = style.size * style.lineHeight
        #expect(abs(height - designs) <= 0.5, "one line of \(style) is \(height) tall, not \(designs)")
    }

    @Test("three lines are three times one, so the spacing between lines is the design's too")
    func threeLines() {
        let style = OvationType.sentence
        let height = Self.height(Text(Self.three).typeStyle(style))
        let designs = 3 * style.size * style.lineHeight
        #expect(abs(height - designs) <= 1, "three lines are \(height) tall, not \(designs)")
    }

    @Test("text left at the face's own line height is shorter than the design's")
    func theControl() {
        let style = OvationType.sentence
        let height = Self.height(Text(Self.three).font(style.font))
        #expect(height < 3 * style.size * style.lineHeight - 2, "plain text is already \(height) tall")
    }

    @Test("a line in a style's face takes the room the system font took at that size, so no row moves",
          arguments: [OvationType.body, .small, .detail, .row, .note, .label, .item, .line,
                      .figure, .figureRow, .figureDetail, .figureNote, .figureTotal])
    func theSystemFontsRoom(_ style: OvationType) {
        let one = Self.height(Text("Delete it").typeFace(style))
        let was = Self.height(Text("Delete it").font(.system(size: style.size)))
        #expect(abs(one - was) <= 0.5, "one line of \(style) is \(one) tall, and the system font's was \(was)")
    }

    @Test("wrapped text in the text face keeps the system font's room on every line",
          arguments: [OvationType.body, .small, .detail, .row, .note, .label, .item, .line])
    func wrappedTextKeepsItsRoom(_ style: OvationType) {
        let three = Self.height(Text(Self.three).typeFace(style))
        let was = Self.height(Text(Self.three).font(.system(size: style.size)))
        #expect(abs(three - was) <= 1, "three lines of \(style) are \(three) tall, and the system font's were \(was)")
    }

    @Test("a wrapped figure stands at its own face's line past the first, which is taller than the system font's",
          arguments: [OvationType.figure, .figureRow, .figureDetail, .figureNote, .figureTotal])
    func aWrappedFigureIsTaller(_ style: OvationType) {
        let three = Self.height(Text(Self.three).typeFace(style))
        let was = Self.height(Text(Self.three).font(.system(size: style.size)))
        let grows = 2 * (style.ownLine - style.systemLine)
        #expect(grows > 0, "\(style)'s own line is no taller than the system font's")
        #expect(abs(three - was - grows) <= 1, "three lines of \(style) are \(three) tall beside the system font's \(was)")
    }

    @Test("lines set further apart keep the same space between them in the style's face")
    func linesApart() {
        let style = OvationType.body
        let three = Self.height(Text(Self.three).typeFace(style, linesApart: 4))
        let was = Self.height(Text(Self.three).font(.system(size: style.size)).lineSpacing(4))
        #expect(abs(three - was) <= 1, "three lines are \(three) tall, and the system font's were \(was)")
    }

    @Test("a figure left at its own face's line height is taller than the system font's line")
    func theFaceAloneMovesARow() {
        let style = OvationType.figureRow
        let bare = Self.height(Text(Self.three).font(style.font))
        let was = Self.height(Text(Self.three).font(.system(size: style.size)))
        #expect(abs(bare - was) > 2, "the bare face is \(bare) tall beside the system font's \(was)")
    }
}
