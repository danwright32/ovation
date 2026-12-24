import AppKit
import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DesignLineTests {

    private static let three = "one\ntwo\nthree"

    private static func height(_ view: some View) -> CGFloat {
        NSHostingController(rootView: view.fixedSize())
            .sizeThatFits(in: CGSize(width: 2000, height: 2000)).height
    }

    @MainActor
    private final class Baseline {
        var y: CGFloat = 0
    }

    private struct ReadsItsBaseline: Layout {
        let read: Baseline

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let only = subviews.first?.dimensions(in: proposal) else { return .zero }
            let y = only[.firstTextBaseline]
            MainActor.assumeIsolated { read.y = y }
            return CGSize(width: only.width, height: only.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }

    private static func inkRows(_ view: some View, height: CGFloat) throws -> ClosedRange<Int> {
        let renderer = ImageRenderer(
            content: view.foregroundStyle(.black).padding(.top, 40)
                .frame(width: 260, height: height, alignment: .topLeading).background(.white))
        renderer.scale = 2
        let picture = try #require(renderer.cgImage)
        let (wide, high) = (picture.width, picture.height)
        var gray = [UInt8](repeating: 255, count: wide * high)
        try gray.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(
                data: bytes.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: wide, height: high))
        }
        let inked = (0..<high).filter { row in gray[(row * wide)..<((row + 1) * wide)].contains { $0 < 153 } }
        return try #require(inked.first)...(try #require(inked.last))
    }

    @Test("one, two and three lines are as tall as the design draws them, in every style",
          arguments: OvationType.allCases, [1, 2, 3])
    func asTallAsTheDesign(_ style: OvationType, _ lines: Int) {
        let words = Array(repeating: "Hxg", count: lines).joined(separator: "\n")
        let height = Self.height(Text(words).typeStyle(style))
        let designs = CGFloat(lines) * style.size * style.lineHeight
        #expect(abs(height - designs) <= 1, "\(lines) lines of \(style) are \(height) tall, not \(designs)")
    }

    @Test("the screens' older name for a style draws the same line", arguments: OvationType.allCases)
    func theOlderName(_ style: OvationType) {
        let named = Self.height(Text(Self.three).typeFace(style))
        #expect(named == Self.height(Text(Self.three).typeStyle(style)))
    }

    @Test("text left at its face's own line is not the design's height, tight or roomy",
          arguments: [OvationType.sentence, .body, .figureRow, .headName, .pageTitle])
    func theControl(_ style: OvationType) {
        let height = Self.height(Text(Self.three).font(style.font))
        let designs = 3 * style.size * style.lineHeight
        #expect(abs(height - designs) > 3, "plain text is already \(height) tall beside \(designs)")
    }

    @Test("the words stand in the middle of their line, as the design's half leading puts them",
          arguments: OvationType.allCases)
    func theBaseline(_ style: OvationType) throws {
        let read = Baseline()
        _ = Self.height(ReadsItsBaseline(read: read) { Text("Hxg").typeStyle(style) })
        let font = try #require(style.resolved())
        let designs = (style.size * style.lineHeight - style.ownLine) / 2 + font.ascender.rounded()
        #expect(abs(read.y - designs) <= 0.51, "\(style)'s baseline is \(read.y) down, not \(designs)")
    }

    @Test("no letter is cut off by its line: accents and tails draw as far as they do with room to spare",
          arguments: OvationType.allCases)
    func nothingIsCut(_ style: OvationType) throws {
        let tall = "\u{C5}\u{C9}gjy"
        let drawn = try Self.inkRows(Text(tall).typeStyle(style), height: 160)
        let roomy = try Self.inkRows(Text(tall).font(style.font), height: 160)
        #expect(abs(drawn.count - roomy.count) <= 1,
                "\(style) draws \(drawn.count) rows of ink, and \(roomy.count) with room")
    }

    @Test("lines a screen still sets apart by hand keep the room they had")
    func linesApart() {
        let style = OvationType.body
        let three = Self.height(Text(Self.three).typeFace(style, linesApart: 4))
        let was = Self.height(Text(Self.three).font(.system(size: style.size)).lineSpacing(4))
        #expect(abs(three - was) <= 1, "three lines are \(three) tall, and the system font's were \(was)")
    }
}
