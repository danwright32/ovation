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
        var height: CGFloat = 0
    }

    private struct ReadsItsBaseline: Layout {
        let read: Baseline

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let only = subviews.first?.dimensions(in: proposal) else { return .zero }
            let y = only[.firstTextBaseline]
            let height = only.height
            MainActor.assumeIsolated { (read.y, read.height) = (y, height) }
            return CGSize(width: only.width, height: only.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }

    private static func words(_ lines: Int) -> String {
        Array(repeating: "Hxg", count: lines).joined(separator: "\n")
    }

    private static func laid(_ view: some View) -> (y: CGFloat, height: CGFloat) {
        let read = Baseline()
        _ = height(ReadsItsBaseline(read: read) { view })
        return (read.y, read.height)
    }

    private static func inkHeights(_ views: [AnyView]) throws -> [CGFloat] {
        let (across, wide, high) = (13, 130, 130)
        let down = (views.count + across - 1) / across
        let size = CGSize(width: across * wide, height: down * high)
        let file = FileManager.default.temporaryDirectory.appending(path: "ovation-ink-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try OffscreenShot.capture(
            ZStack(alignment: .topLeading) {
                Color.white
                ForEach(views.indices, id: \.self) { index in
                    views[index].foregroundStyle(.black).fixedSize()
                        .offset(x: CGFloat(index % across * wide + 4), y: CGFloat(index / across * high + 30))
                }
            },
            size: size, scheme: .light, to: file)
        let picture = try #require(NSBitmapImageRep(data: Data(contentsOf: file))?.cgImage)
        let row = picture.width
        var gray = [UInt8](repeating: 255, count: row * picture.height)
        try gray.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(
                data: bytes.baseAddress, width: row, height: picture.height, bitsPerComponent: 8, bytesPerRow: row,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: row, height: picture.height))
        }
        let scale = row / Int(size.width)
        return try views.indices.map { index in
            let left = index % across * wide * scale
            let top = index / across * high * scale
            let inked = (top..<(top + high * scale)).filter { y in
                gray[(y * row + left)..<(y * row + left + wide * scale)].contains { $0 < 153 }
            }
            return CGFloat(try #require(inked.last) - (try #require(inked.first)) + 1) / CGFloat(scale)
        }
    }

    @Test("one, two and three lines are as tall as the design draws them, in every style",
          arguments: OvationType.allCases, [1, 2, 3])
    func asTallAsTheDesign(_ style: OvationType, _ lines: Int) {
        let height = Self.laid(Text(Self.words(lines)).typeStyle(style)).height
        let designs = CGFloat(lines) * style.size * style.lineHeight
        #expect(abs(height - designs) <= (lines == 1 ? 0.5 : 1.5),
                "\(lines) lines of \(style) are \(height) tall, not \(designs)")
    }

    @Test("however long the text, it is the design's height: whole points never add up", arguments: OvationType.allCases)
    func aLongText(_ style: OvationType) {
        let height = Self.laid(Text(Self.words(30)).typeStyle(style)).height
        let designs = 30 * style.size * style.lineHeight
        #expect(abs(height - designs) <= 1.5, "30 lines of \(style) are \(height) tall, not \(designs)")
    }

    @Test("words stand whole points tall, so a rule drawn under them falls on whole pixels",
          arguments: OvationType.allCases, [1, 2, 3])
    func wholePoints(_ style: OvationType, _ lines: Int) {
        let height = Self.laid(Text(Self.words(lines)).typeStyle(style)).height
        #expect(height > 0)
        #expect(abs(height - height.rounded()) < 0.001,
                "\(lines) lines of \(style) are \(height) tall, which smears the rule under them")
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
        let y = Self.laid(Text(Self.words(1)).typeStyle(style)).y
        let font = try #require(style.resolved())
        let designs = (style.size * style.lineHeight - style.ownLine) / 2 + font.ascender.rounded()
        #expect(abs(y - designs) <= 0.51, "\(style)'s baseline is \(y) down, not \(designs)")
    }

    @Test("no letter is cut off by its line, in the window that draws it: accents and tails reach as far as with room to spare",
          arguments: ["gjy", "\u{C5}\u{C9}", "\u{C5}\u{C9}gjy"])
    func nothingIsCut(_ word: String) throws {
        let styles = OvationType.allCases
        let drawn = try Self.inkHeights(styles.map { AnyView(Text(word).typeStyle($0)) }
                                        + styles.map { AnyView(Text(word).font($0.font)) }
                                        + styles.map { AnyView(Text(word + "\n" + word).typeStyle($0)) })
        for (index, style) in styles.enumerated() {
            let (one, roomy, two) = (drawn[index], drawn[index + styles.count], drawn[index + 2 * styles.count])
            #expect(abs(one - roomy) <= 0.5, "\(word) in \(style) draws \(one) points of ink, and \(roomy) with room")
            #expect(abs(two - roomy - style.pitch) <= 1.5,
                    "two lines of \(word) in \(style) draw \(two) points of ink, not \(roomy + style.pitch)")
        }
    }

    @Test("a letter that is cut off is seen: a heading held to its own line loses ink")
    func theCutControl() throws {
        let styles = [OvationType.pageTitle, .outcome]
        let drawn = try Self.inkHeights(styles.map { AnyView(Text("gjy").typeStyle($0).clipped()) }
                                        + styles.map { AnyView(Text("gjy").font($0.font)) })
        for (index, style) in styles.enumerated() {
            let (cut, roomy) = (drawn[index], drawn[index + styles.count])
            #expect(roomy - cut > 1, "\(style) cut to its line draws \(cut) points of \(roomy)")
        }
    }

    @Test("lines a screen still sets apart by hand keep the room they had")
    func linesApart() {
        let style = OvationType.body
        let three = Self.height(Text(Self.three).typeFace(style, linesApart: 4))
        let was = Self.height(Text(Self.three).font(.system(size: style.size)).lineSpacing(4))
        #expect(abs(three - was) <= 1, "three lines are \(three) tall, and the system font's were \(was)")
    }
}
