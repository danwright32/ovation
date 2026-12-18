import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#547, PRD 48a. Every sheet floats, centred in the window, with every corner
/// rounded, and never hangs from the title bar (Dan, 2026-09-25: "I don't want it to
/// hang down because that makes the top flat and it's ugly").
///
/// THE SHAPE IS READ OFF A PICTURE, not off the modifiers, because a sheet can carry
/// every right modifier and still be drawn flat topped by whatever presents it: the
/// review sheet did, as a system sheet, while its own view said nothing about its top
/// (L442). So the floating sheet is drawn in a window of the sizes the design checks
/// measure, and the card is found by its colour and measured.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FloatingSheetTests {

    /// A colour the palette uses nowhere, so the card is found by it alone.
    private static let card = NSColor(srgbRed: 0, green: 0.8, blue: 0.2, alpha: 1)

    /// The card's box in points, top left origin, and the bitmap it was found in.
    private struct Drawn {
        let bitmap: NSBitmapImageRep
        let scale: CGFloat
        let box: CGRect

        @MainActor func isCard(_ x: CGFloat, _ y: CGFloat) -> Bool {
            FloatingSheetTests.isCard(bitmap, Int(x * scale), Int(y * scale))
        }
    }

    private static func isCard(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool {
        // BY ITS HUE, NOT ITS EXACT VALUES, because the picture is written in the
        // window's colour space and a saturated green moves by more than a rounding
        // in the conversion back. Nothing else in the picture is green at all: the
        // dim is brown and the backdrop grey.
        guard let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
        return colour.greenComponent - colour.redComponent > 0.35
            && colour.greenComponent - colour.blueComponent > 0.25
    }

    /// Draws a card that would be 800 by 560 if the window let it, the review
    /// sheet's size, floating in a window of `size`, and finds it.
    private static func draw(in size: CGSize) throws -> Drawn {
        let sheet = FloatingSheet(below: ShellView.titleBarHeight) {
            Color(nsColor: Self.card).frame(width: 800).frame(maxHeight: 560)
        }
        // Kept beside the other pictures where a folder is named, so a failure here
        // can be looked at rather than guessed about.
        let environment = ProcessInfo.processInfo.environment
        let kept = environment["OVATION_SHOT_DIR"] ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"]
        let folder = kept.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        if let folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let url = (folder ?? FileManager.default.temporaryDirectory)
            .appending(path: "floating-sheet-\(Int(size.width))x\(Int(size.height)).png")
        defer { if folder == nil { try? FileManager.default.removeItem(at: url) } }
        try OffscreenShot.capture(sheet, size: size, scheme: .light, to: url)
        let bitmap = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        let scale = CGFloat(bitmap.pixelsWide) / size.width

        // The card's edges, along the lines through the window's middle.
        let midX = bitmap.pixelsWide / 2, midY = bitmap.pixelsHigh / 2
        let column = (0..<bitmap.pixelsHigh).filter { isCard(bitmap, midX, $0) }
        let row = (0..<bitmap.pixelsWide).filter { isCard(bitmap, $0, midY) }
        let middle = bitmap.colorAt(x: midX, y: midY)?.usingColorSpace(.sRGB)
        let top = try #require(column.first, "no card found; the middle pixel is \(String(describing: middle))")
        let bottom = try #require(column.last)
        let left = try #require(row.first), right = try #require(row.last)
        let box = CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale,
                         width: CGFloat(right - left + 1) / scale,
                         height: CGFloat(bottom - top + 1) / scale)
        return Drawn(bitmap: bitmap, scale: scale, box: box)
    }

    /// The smallest window the app allows, where the room is least, and a roomy one.
    nonisolated private static let windows = [CGSize(width: OvationWindow.minimumWidth, height: OvationWindow.minimumHeight),
                                  CGSize(width: 1064, height: 900)]

    @Test("the sheet is centred below the title bar, with room left above and below it",
          arguments: windows)
    func itIsCentred(in window: CGSize) throws {
        let drawn = try Self.draw(in: window)
        let above = drawn.box.minY - ShellView.titleBarHeight
        let below = window.height - drawn.box.maxY
        let beside = (drawn.box.minX, window.width - drawn.box.maxX)

        #expect(abs(above - below) <= 1, "above \(above), below \(below)")
        #expect(abs(beside.0 - beside.1) <= 1, "left \(beside.0), right \(beside.1)")
        // FLOATING, NOT HANGING: never touching the title bar or the window's foot.
        #expect(above >= FloatingSheet<EmptyView>.margin - 1, "only \(above) points below the title bar")
        #expect(below >= FloatingSheet<EmptyView>.margin - 1, "only \(below) points above the window's foot")
    }

    @Test("every corner of the sheet is rounded, the top two as well as the bottom",
          arguments: windows)
    func everyCornerIsRounded(in window: CGSize) throws {
        let drawn = try Self.draw(in: window)
        let box = drawn.box
        let inset: CGFloat = 0.5
        let corners = [("top left", box.minX + inset, box.minY + inset),
                       ("top right", box.maxX - inset - 1 / drawn.scale, box.minY + inset),
                       ("bottom left", box.minX + inset, box.maxY - inset - 1 / drawn.scale),
                       ("bottom right", box.maxX - inset - 1 / drawn.scale,
                        box.maxY - inset - 1 / drawn.scale)]
        for (name, x, y) in corners {
            #expect(!drawn.isCard(x, y), "the \(name) corner is square")
        }
        // The control (L1): the edges beside each corner are the card's, so a corner
        // reading as not card is the rounding and not a box found in the wrong place.
        let along = FloatingSheet<EmptyView>.cornerRadius + 2
        #expect(drawn.isCard(box.minX + along, box.minY + inset))
        #expect(drawn.isCard(box.minX + inset, box.minY + along))
        #expect(drawn.isCard(box.maxX - along, box.maxY - inset - 1 / drawn.scale))
    }

    /// The review sheet is 560 points tall where the window has room, and gives way
    /// in the smallest window, whose 582 points under the title bar would otherwise
    /// leave it touching both edges. Its page scrolls, so nothing is lost.
    @Test("the review sheet asks for 560 points and gives way to a shorter window")
    func theReviewSheetGivesWay() throws {
        let presenter = try ReviewSampleWorld.presenter(mainAddress: "booker@example.com",
                                                        overrideAddress: nil)
        let host = NSHostingController(rootView: ReviewSheet(presenter: presenter, close: {}))
        let roomy = host.sizeThatFits(in: CGSize(width: 800, height: 900))
        let short = host.sizeThatFits(in: CGSize(width: 800, height: 520))

        #expect(roomy.height == 560)
        #expect(roomy.width == 800)
        #expect(short.height <= 520)
    }

    final class Pressed {
        var escaped = 0
        var outside = 0
    }

    private static let keyWindow = CGSize(width: 600, height: 400)

    /// A real Escape with nothing inside the sheet holding focus, which is where a
    /// click on the button that opened it leaves things.
    @Test("a real Escape with nothing focused reaches the sheet's own escape, and only that")
    func aRealEscapeCallsEscape() throws {
        let pressed = Pressed()
        let sheet = FloatingSheet(below: 0, outside: { pressed.outside += 1 },
                                  escape: { pressed.escaped += 1 }) { Text("card") }
        let window = RealClick.host(sheet, size: Self.keyWindow)
        defer { window.close() }

        #expect(RealKey.escape(in: window) == .keyEquivalent)

        #expect(pressed.escaped == 1)
        #expect(pressed.outside == 0)
    }

    /// With a field inside the sheet holding focus, Escape still closes the sheet,
    /// once, rather than being kept by the field.
    @Test("a real Escape while a field in the sheet has focus reaches escape once")
    func aRealEscapeFromAFieldCallsEscapeOnce() throws {
        let pressed = Pressed()
        let sheet = FloatingSheet(below: 0, escape: { pressed.escaped += 1 }) {
            TextField("Name", text: .constant("typed")).frame(width: 200)
        }
        let window = RealClick.host(sheet, size: Self.keyWindow)
        defer { window.close() }
        let field = try #require(Self.textField(in: window.contentView), "no field was drawn in the sheet")
        // The control: the field really holds focus, so the press starts from it.
        #expect(window.makeFirstResponder(field))

        _ = RealKey.escape(in: window)

        #expect(pressed.escaped == 1)
    }

    private static func textField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        for child in view.subviews {
            if let found = textField(in: child) { return found }
        }
        return nil
    }

    /// A click on the dimmed window around the sheet is swallowed, so nothing under
    /// it is pressed, and closes the sheet only where the sheet asked for that.
    @Test("a click outside the sheet reaches outside when given, and nothing beneath it")
    func aClickOutside() throws {
        var outside = 0
        let asked = FloatingSheet(below: 0, outside: { outside += 1 }, escape: nil) {
            Text("card")
        }
        try asked.inspect().zStack().color(0).callOnTapGesture()
        #expect(outside == 1)

        // Given none, the click is still taken, and does nothing.
        let unasked = FloatingSheet(below: 0, outside: nil, escape: nil) { Text("card") }
        #expect(throws: Never.self) {
            try unasked.inspect().zStack().color(0).callOnTapGesture()
        }
    }

    /// With no escape, as while a send is in flight, a real Escape is not taken by
    /// the sheet at all, so it closes nothing.
    @Test("with no escape given, a real Escape is not taken by the sheet")
    func noEscapeDoesNothing() throws {
        let pressed = Pressed()
        let sheet = FloatingSheet(below: 0, outside: { pressed.outside += 1 }, escape: nil) {
            Text("card")
        }
        let window = RealClick.host(sheet, size: Self.keyWindow)
        defer { window.close() }

        #expect(RealKey.escape(in: window) == .firstResponder)
        #expect(pressed.outside == 0)
    }

    #if DEBUG
    /// The Debug menu's review sheet samples float the review sheet with an escape
    /// of their own, so a real Escape closes a sample as its Close does.
    /// The sample's sheet takes Escape only once it is drawn, and nothing here can
    /// see it drawn, so the press is made again until it lands: a sample that never
    /// takes Escape still fails, after the wait.
    @Test("a real Escape closes a review sheet sample")
    func aRealEscapeClosesAReviewSample() async throws {
        let command = ReviewSamplesCommand()
        let window = RealClick.host(Color.clear.reviewSamples(command),
                                    size: CGSize(width: OvationWindow.minimumWidth,
                                                 height: OvationWindow.minimumHeight))
        defer { window.close() }
        command.press(.ordinary)
        try #require(command.showing == .ordinary, "the sample did not open, so Escape has nothing to close")

        let closed = await RealKey.eventually {
            #expect(RealKey.escape(in: window) != .notSent)
            return command.showing == nil
        }

        #expect(closed, "a real Escape did not close the sample")
    }
    #endif

    /// What a sheet floated over a screen's content was drawn as, in a window laid
    /// out as the shell lays it out: the rail at the left, the title bar over the
    /// content, and the window's space named as `ShellView` names it.
    private struct InShell {
        let bitmap: NSBitmapImageRep
        let scale: CGFloat
        let box: CGRect

        /// How bright the window is at a point, 1 for the white it was drawn on.
        @MainActor func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            let color = bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
            return color.map { min($0.redComponent, $0.greenComponent, $0.blueComponent) } ?? 0
        }

        @MainActor func green(_ point: CGPoint) -> CGFloat {
            bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?
                .usingColorSpace(.sRGB)?.greenComponent ?? 0
        }

        @MainActor func isCard(_ point: CGPoint) -> Bool {
            FloatingSheetTests.isCard(bitmap, Int(point.x * scale), Int(point.y * scale))
        }
    }

    private static let shellWindow = CGSize(width: 1064, height: 560)
    private static let panelSize = CGSize(width: 420, height: 200)

    /// What draws the picture: a real window, as the app is drawn, or SwiftUI's own
    /// renderer, as the design score draws the built side.
    enum Camera { case window, renderer }

    private static func drawInShell(reach: FloatingSheet<AnyView>.Reach,
                                    lift: FloatingSheet<AnyView>.Lift = .panel,
                                    camera: Camera = .window) throws -> InShell {
        let card = AnyView(
            ZStack(alignment: .top) {
                Color(nsColor: Self.card)
                // A dark block on the card, so a shadow cast onto the card shows.
                Color.black.frame(width: 200, height: 60).padding(.top, 20)
            }
            .frame(width: panelSize.width, height: panelSize.height))
        let shell = HStack(spacing: 0) {
            Color.white.frame(width: OvationWindow.railWidth)
            VStack(spacing: 0) {
                Color.white.frame(height: ShellView.titleBarHeight)
                FloatingSheet(below: 0, dim: .faint, reach: reach, place: .top(64), lift: lift) { card }
            }
        }
        .ovationWindowSpace()
        let bitmap: NSBitmapImageRep
        switch camera {
        case .window:
            let url = FileManager.default.temporaryDirectory
                .appending(path: "floating-sheet-in-shell-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: url) }
            try OffscreenShot.capture(shell, size: shellWindow, scheme: .light, to: url)
            bitmap = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        case .renderer:
            let renderer = ImageRenderer(content: shell.frame(width: shellWindow.width, height: shellWindow.height))
            renderer.scale = 2
            let picture = try #require(renderer.cgImage, "the renderer drew nothing")
            bitmap = NSBitmapImageRep(cgImage: picture)
        }
        let scale = CGFloat(bitmap.pixelsWide) / shellWindow.width

        // Every pixel of the card's color, read on a coarse grid then edged exactly.
        var cardPixels: [(Int, Int)] = []
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) where isCard(bitmap, x, y) {
                cardPixels.append((x, y))
            }
        }
        let xs = cardPixels.map(\.0), ys = cardPixels.map(\.1)
        let left = try #require(xs.min(), "no card drawn"), right = try #require(xs.max())
        let top = try #require(ys.min()), bottom = try #require(ys.max())
        let box = CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale,
                         width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale)
        return InShell(bitmap: bitmap, scale: scale, box: box)
    }

    @Test("a panel reaching the window dims the rail and the title bar, and sits where it is placed from the window's top, centered on the window")
    func aPanelReachingTheWindow() throws {
        let drawn = try Self.drawInShell(reach: .window)
        let window = Self.shellWindow

        #expect(abs(drawn.box.minX - (window.width - Self.panelSize.width) / 2) <= 2,
                "the panel's left is \(drawn.box.minX)")
        #expect(abs(drawn.box.minY - 64) <= 2, "the panel's top is \(drawn.box.minY)")
        #expect(drawn.brightness(100, 300) < 0.95, "the rail is not dimmed")
        #expect(drawn.brightness(600, 20) < 0.95, "the title bar is not dimmed")
        #expect(drawn.brightness(900, 500) < 0.95, "the content is not dimmed")
    }

    /// The control: a sheet reaching only its container leaves the rail and the
    /// title bar alone and centers on the content, so the test above can tell the two.
    @Test("a sheet reaching its container leaves the rail and the title bar undimmed and centers on the content")
    func aSheetReachingItsContainer() throws {
        let drawn = try Self.drawInShell(reach: .container)
        let content = Self.shellWindow.width - OvationWindow.railWidth

        #expect(abs(drawn.box.minX - (OvationWindow.railWidth + (content - Self.panelSize.width) / 2)) <= 2,
                "the panel's left is \(drawn.box.minX)")
        #expect(abs(drawn.box.minY - (ShellView.titleBarHeight + 64)) <= 2, "the panel's top is \(drawn.box.minY)")
        #expect(drawn.brightness(100, 300) > 0.99, "the rail is dimmed")
        #expect(drawn.brightness(600, 20) > 0.99, "the title bar is dimmed")
    }

    /// One of the invoice screen's own panels, drawn where the shell puts the invoice
    /// screen: beside a white rail and under a white title bar, over green, so the
    /// panel is the only light thing on the green and the dim shows on the white.
    private static func drawOverTheInvoice(_ sheet: some View) throws -> InShell {
        let shell = HStack(spacing: 0) {
            Color.white.frame(width: OvationWindow.railWidth)
            VStack(spacing: 0) {
                Color.white.frame(height: ShellView.titleBarHeight)
                Color(nsColor: Self.card).overlay { sheet }
            }
        }
        .ovationWindowSpace()
        let url = FileManager.default.temporaryDirectory
            .appending(path: "invoice-panel-in-shell-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try OffscreenShot.capture(shell, size: shellWindow, scheme: .light, to: url)
        let bitmap = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        let scale = CGFloat(bitmap.pixelsWide) / shellWindow.width

        // The panel's card is the palette's light background. The green behind it has
        // no red in it, dimmed or not, so every pixel light in all three is the card.
        var xs: [Int] = [], ys: [Int] = []
        for y in stride(from: Int(ShellView.titleBarHeight * scale), to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: Int(OvationWindow.railWidth * scale), to: bitmap.pixelsWide, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      min(color.redComponent, color.greenComponent, color.blueComponent) > 0.85 else { continue }
                xs.append(x)
                ys.append(y)
            }
        }
        let left = try #require(xs.min(), "no panel drawn"), right = try #require(xs.max())
        let top = try #require(ys.min()), bottom = try #require(ys.max())
        let box = CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale,
                         width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale)
        return InShell(bitmap: bitmap, scale: scale, box: box)
    }

    /// The settled designs draw every panel the invoice asks with on one veil over
    /// the whole window, `.newpanel`'s 210 points below its top and centered across
    /// it, the rail included.
    @Test("a panel the invoice asks with dims the rail and the title bar, and sits 210 points below the window's top, centered on the window",
          arguments: ["the asking panel", "the line panel"])
    func theInvoicesAskingPanelsReachTheWindow(_ which: String) throws {
        let sheet = which == "the asking panel"
            ? AnyView(InvoiceScreenView.askingSheet(.init(
                panel: AskingPanelContent(title: "Cancel invoice 1042?", says: nil,
                                          actions: [.init(id: "keep", word: "Keep it", look: .quiet)]),
                press: { _ in }, escape: nil)))
            : AnyView(InvoiceScreenView.lineSheet(
                .init(line: UUID(), name: "Gallery prints", amount: "60.00"),
                types: [], change: { _ in }, close: {}))
        let drawn = try Self.drawOverTheInvoice(sheet)
        let window = Self.shellWindow

        #expect(abs(drawn.box.width - AskingPanel.width) <= 2, "the panel is \(drawn.box.width) wide")
        #expect(abs(drawn.box.midX - window.width / 2) <= 2, "the panel's middle is \(drawn.box.midX) across")
        #expect(abs(drawn.box.minY - 210) <= 2, "the panel's top is \(drawn.box.minY)")
        #expect(drawn.brightness(100, 300) < 0.95, "the rail is not dimmed")
        #expect(drawn.brightness(600, 20) < 0.95, "the title bar is not dimmed")
    }

    /// The card's shadow is cast by its outline. Nothing drawn on the card casts one
    /// onto it, as the dark block would if the shadow were applied to each thing drawn,
    /// which SwiftUI's renderer does where a window does not.
    @Test("nothing drawn on a sheet casts a shadow onto the sheet itself, in a window or the renderer",
          arguments: ["panel", "sheet"], ["window", "renderer"])
    func nothingOnTheCardCastsAShadow(_ lift: String, _ camera: String) throws {
        let drawn = try Self.drawInShell(reach: .window, lift: lift == "panel" ? .panel : .sheet,
                                         camera: camera == "window" ? .window : .renderer)
        let underTheBlock = CGPoint(x: drawn.box.midX, y: drawn.box.minY + 20 + 60 + 16)
        let farFromIt = CGPoint(x: drawn.box.minX + 10, y: drawn.box.maxY - 10)
        #expect(drawn.isCard(underTheBlock) && drawn.isCard(farFromIt), "a point read is not on the card")
        let shaded = drawn.green(underTheBlock), clear = drawn.green(farFromIt)
        #expect(abs(shaded - clear) < 0.02, "the card under its dark block is \(shaded) green, and \(clear) away from it")
    }
}

