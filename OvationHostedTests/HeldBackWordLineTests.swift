import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct HeldBackWordLineTests {

    static let belowTheBaseline = 3
    static let thickness = 1
    static let roundingBetweenRenderers = 2
    nonisolated static let styles: [OvationType] = [.note, .small, .body]

    @MainActor
    private struct Picture {
        let rows: [[UInt32]]
        let scale: Int
        let ground: UInt32

        init(_ view: some View, size: CGSize, scheme: ColorScheme = .light) throws {
            let file = URL.temporaryDirectory.appending(path: "ovation-held-back-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: file) }
            try OffscreenShot.capture(
                ZStack(alignment: .topLeading) {
                    OvationPalette.chrome
                    view.padding(10)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading),
                size: size, scheme: scheme, pixelsToAPoint: OffscreenShot.measuring, to: file)
            let bytes = try OffscreenShot.bytes(of: CGRect(origin: .zero, size: size), in: file, drawnAt: size.width)
            let points = Int(size.width * size.height)
            scale = Int((Double(bytes.count / 4) / Double(points)).squareRoot().rounded())
            let wide = Int(size.width) * scale
            rows = stride(from: 0, to: bytes.count, by: wide * 4).map { start in
                stride(from: start, to: start + wide * 4, by: 4).map { at in
                    UInt32(bytes[at]) << 16 | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2])
                }
            }
            ground = rows[0][0]
        }

        func isDrawnLike(_ other: Picture, in row: Int) -> Bool {
            zip(rows[row], other.rows[row]).allSatisfy { mine, theirs in
                [16, 8, 0].allSatisfy { shift in
                    abs(Int(mine >> UInt32(shift) & 0xFF) - Int(theirs >> UInt32(shift) & 0xFF)) <= HeldBackWordLineTests.roundingBetweenRenderers
                }
            }
        }

        var inked: [Int] { rows.indices.filter { row in rows[row].contains { $0 != ground } } }

        func longestRun(in row: Int) -> Int {
            var longest = 0, run = 0
            var last = ground
            for pixel in rows[row] {
                run = pixel != ground && pixel == last ? run + 1 : (pixel == ground ? 0 : 1)
                last = pixel
                longest = max(longest, run)
            }
            return longest
        }

        func lines(atLeast points: Int) -> [ClosedRange<Int>] {
            var found: [ClosedRange<Int>] = []
            for row in rows.indices where longestRun(in: row) >= points * scale {
                if let last = found.last, last.upperBound == row - 1 {
                    found[found.count - 1] = last.lowerBound...row
                } else {
                    found.append(row...row)
                }
            }
            return found
        }
    }

    private static func held(_ word: String, _ style: OvationType) -> ActionWord {
        ActionWord(word: word, style: style, press: {}, treatment: .heldBack)
    }

    private static func bare(_ word: String, _ style: OvationType, ink: Color = OvationPalette.accent) -> some View {
        Button {} label: { Text(word).typeFace(style) }
            .buttonStyle(WholeTarget())
            .foregroundStyle(ink)
    }

    private static func size(_ view: some View, in room: CGSize = CGSize(width: 10_000, height: 10_000)) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: room)
    }

    @Test("the settled designs draw a held back word's underline 3 pixels below its baseline")
    func theDesignsRule() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: repository.appending(path: "docs/design/settled/edit-and-resend.html"),
                              encoding: .utf8)
        let rules = page.matches(of: /\.heldback \{([^}]*)\}/).map(\.1)
        let rule = try #require(rules.first { $0.contains("text-decoration") }, "the design underlines no .heldback")
        #expect(rule.contains("text-decoration: underline;"))
        #expect(rule.contains("text-underline-offset: \(Self.belowTheBaseline)px;"))
        #expect(rule.contains("color: var(--accent);"))
    }

    @Test("a held back word is the bare word with one line under it, 3 points below the baseline, 1 point thick, in the accent, as wide as the word, the same in dark",
          arguments: styles, [ColorScheme.light, .dark])
    func theLineIsTheDesigns(style: OvationType, scheme: ColorScheme) throws {
        let word = "HEH"
        let room = CGSize(width: 120, height: 50)
        let bare = try Picture(Self.bare(word, style), size: room, scheme: scheme)
        let held = try Picture(Self.held(word, style), size: room, scheme: scheme)
        let scale = held.scale
        let baseline = try #require(bare.inked.last, "the bare word drew nothing") + 1
        let line = (baseline + Self.belowTheBaseline * scale)..<(baseline + (Self.belowTheBaseline + Self.thickness) * scale)

        #expect(held.inked.filter { $0 >= baseline } == Array(line),
                "below the baseline at row \(baseline) the word inks rows \(held.inked.filter { $0 >= baseline }), at \(scale) to a point")
        let moved = held.rows.indices.filter { !line.contains($0) && !held.isDrawnLike(bare, in: $0) }
        #expect(moved.isEmpty, "the word itself is drawn differently on these rows")

        let accent = try Picture(OvationPalette.accent.frame(width: 40, height: 20), size: room, scheme: scheme)
        let ink = accent.rows[20 * scale][20 * scale]
        let wide = Self.size(Self.bare(word, style)).width
        for row in line where held.rows.indices.contains(row) {
            let drawn = held.rows[row].filter { $0 == ink }.count
            #expect(abs(CGFloat(drawn) / CGFloat(scale) - wide) <= 1.5,
                    "the line is \(CGFloat(drawn) / CGFloat(scale)) points of the accent under a word \(wide) wide")
        }
    }

    @Test("the foot's main word is drawn as the bare word, with no line under it")
    func theMainWordHasNoLine() throws {
        let room = CGSize(width: 120, height: 50)
        let bare = try Picture(Self.bare("HEH", .prominentAction), size: room)
        func drawn(_ treatment: ActionWord.Treatment) throws -> Picture {
            try Picture(ActionWord(word: "HEH", style: .prominentAction, press: {}, treatment: treatment), size: room)
        }
        let main = try drawn(.main)
        #expect(main.inked == bare.inked)
        #expect(main.rows.indices.allSatisfy { main.isDrawnLike(bare, in: $0) })
        #expect(try drawn(.action).inked != bare.inked, "an underlined word draws no line either, so nothing was judged")
    }

    @Test("a held back word that wraps has a line under each of its lines, each as thick as one word's")
    func eachLineOfAWrappedWordIsUnderlined() throws {
        let word = "Send a copy of it"
        let width: CGFloat = 62
        let one = Self.size(Self.bare(word, .note))
        let wrapped = Self.size(Self.bare(word, .note), in: CGSize(width: width, height: 10_000))
        try #require(wrapped.height > one.height * 1.5, "the word did not wrap, so nothing was judged")

        let room = CGSize(width: 120, height: 90)
        let held = try Picture(Self.held(word, .note).frame(width: width, alignment: .leading), size: room)
        let bare = try Picture(Self.bare(word, .note).frame(width: width, alignment: .leading), size: room)
        let gaps = bare.rows.indices.dropFirst().filter { bare.inked.contains($0) && !bare.inked.contains($0 - 1) }
        let lines = held.lines(atLeast: 20)

        #expect(bare.lines(atLeast: 20).isEmpty, "the bare word already draws a line, so nothing was judged")
        #expect(lines.count == gaps.count && lines.count > 1, "\(gaps.count) lines of text are underlined \(lines.count) times")
        #expect(lines.allSatisfy { $0.count == Self.thickness * held.scale }, "the lines are drawn on rows \(lines)")
    }

    @Test("a held back word's underline fills whole pixels under every line, in each style it is drawn in, at two and at three lines",
          arguments: styles, [2, 3])
    func everyWrappedUnderlineFillsWholePixels(style: OvationType, wrapped: Int) throws {
        let one = "heheheh"
        let word = Array(repeating: one, count: wrapped).joined(separator: " ")
        let width = Self.size(Self.bare(one, style)).width + 2
        let room = CGSize(width: 120, height: 100)
        let held = try Picture(Self.held(word, style).frame(width: width, alignment: .leading), size: room)
        let accent = try Picture(OvationPalette.accent.frame(width: 40, height: 20), size: room)
        let ink = accent.rows[20 * accent.scale][20 * accent.scale]
        let lines = held.lines(atLeast: 20)

        #expect(lines.count == wrapped, "\(wrapped) lines of text are underlined \(lines.count) times")
        for line in lines {
            #expect(line.count == Self.thickness * held.scale, "\(style)'s underline is drawn on rows \(line)")
            #expect(line.allSatisfy { row in held.rows[row].filter { $0 == ink }.count >= 20 * held.scale },
                    "\(style)'s underline on rows \(line) is paler than the accent")
        }
    }

    @Test("the line takes no room: a held back word is exactly as big as the bare word, on one line and wrapped", arguments: styles)
    func theLineTakesNoRoom(style: OvationType) {
        for word in ["Change", "Open PDF", "Send a copy of it"] {
            #expect(Self.size(Self.held(word, style)) == Self.size(Self.bare(word, style)))
            let narrow = CGSize(width: 62, height: 10_000)
            #expect(Self.size(Self.held(word, style), in: narrow) == Self.size(Self.bare(word, style), in: narrow))
        }
    }

    @Test("a held back word is still pressed, and still says what it is told to")
    func theWordIsPressedAndSpoken() throws {
        var pressed = 0
        let word = ActionWord(word: "Change", style: .small, press: { pressed += 1 },
                              spoken: "Change Gallery prints", treatment: .heldBack)
        let button = try word.inspect().find(ViewType.Button.self)

        #expect(try button.labelView().text().string() == "Change")
        #expect(try button.accessibilityLabel().string() == "Change Gallery prints")
        try button.tap()
        #expect(pressed == 1)
    }

    @Test("a real click on a held back word lands exactly where it lands on the bare word")
    func theWordIsClickedWhereItWas() throws {
        func presses(_ view: (@escaping () -> Void) -> some View) throws -> [Int] {
            var pressed = 0
            var answered: [Int] = []
            let window = RealClick.host(
                view { pressed += 1 }.padding(20).frame(width: 140, height: 60, alignment: .topLeading),
                size: CGSize(width: 140, height: 60))
            defer { window.close() }
            try RealClick.sweep(x: 40, in: window, fromTop: 14, toTop: 46, step: 1) {
                answered.append(pressed)
                pressed = 0
            }
            return answered
        }
        let bare = try presses { press in
            Button(action: press) { Text("Open PDF").typeFace(.note) }.buttonStyle(WholeTarget())
        }
        let held = try presses { press in
            ActionWord(word: "Open PDF", style: .note, press: press, treatment: .heldBack)
        }
        #expect(held.contains(1), "no click reached the word. \(RealClick.said)")
        #expect(held == bare)
    }

    @Test("an action word, a remedy and a second word keep the ordinary underline",
          arguments: [ActionWord.Treatment.action, .remedy, .second])
    func otherWordsKeepTheirUnderline(treatment: ActionWord.Treatment) throws {
        let word = ActionWord(word: "Open PDF", style: .body, press: {}, treatment: treatment)
        let room = CGSize(width: 120, height: 50)

        let drawn = try Picture(word, size: room)
        let asBefore = try Picture(Self.bare("Open PDF", word.drawn, ink: word.ink).underline(), size: room)
        let bare = try Picture(Self.bare("Open PDF", word.drawn, ink: word.ink), size: room)

        let changed = drawn.rows.indices.filter { drawn.rows[$0] != asBefore.rows[$0] }
        let underlined = drawn.rows.indices.filter { !drawn.isDrawnLike(bare, in: $0) }
        #expect(changed.isEmpty, "the word is drawn differently on these rows")
        #expect(!underlined.isEmpty, "the word has no underline at all")
    }
}
