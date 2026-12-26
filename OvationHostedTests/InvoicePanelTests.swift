import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoicePanelTests {

    enum Panel: String, CaseIterable, CustomTestStringConvertible {
        case deleting = "delete-this-draft"
        case asking = "asking-panel"
        case sends = "say-which-one-went"
        case line = "change-a-line"
        case date = "date-panel"
        case newType = "new-service-type"
        case payment = "record-a-payment"

        var testDescription: String { rawValue }

        var design: Drawing {
            switch self {
            case .deleting: Drawing(from: ".askpanel.money", top: 64, width: 420)
            case .asking: Drawing(from: ".newpanel.askpanel", top: 210, width: 380)
            case .sends: Drawing(from: ".newpanel.askpanel.corrask.whichask", top: 210, width: 520)
            case .line: Drawing(from: ".newpanel.askpanel.corrlinepanel", top: 210, width: 380)
            case .date: Drawing(from: ".newpanel.calpanel.cal-beside", top: 56, width: 520)
            case .newType: Drawing(from: ".newpanel", top: 210, width: 344)
            case .payment: Drawing(from: ".sheetdim .sheet", top: nil, width: 360, veil: 0.18, isOutlined: false,
                                   right: 20, bottom: 16)
            }
        }
    }

    struct Drawing {
        let from: String
        let top: CGFloat?
        let width: CGFloat
        var veil: CGFloat = 0.14
        var isOutlined = true
        var right: CGFloat = 19
        var bottom: CGFloat = 15
    }

    struct Grayed {
        let word: String
        let type: OvationType
    }

    private static let window = CGSize(width: 1064, height: 620)
    private static let backdrop = NSColor(srgbRed: 0, green: 0.8, blue: 0.2, alpha: 1)
    private static let ink = Color(.sRGB, red: 31.0 / 255, green: 24.0 / 255, blue: 18.0 / 255, opacity: 1)
    private static let rule = Color(hex: 0xE0D0C4)
    private static let card = Color(hex: 0xFBF4EF)
    private static let faint = Color(hex: 0x6E5F50)

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private static func deposit() throws -> DraftDeletion {
        DraftDeletion(
            client: "Cedar Hill Youth Orchestra", clientShort: "Cedar Hill",
            shoot: "Side by Side concert, 29 Aug 2026",
            deposit: DraftDeletion.Deposit(amount: Money(dollars: 500), arrivals: 1, method: .zelle,
                                           on: try day("2026-08-20")),
            heldBefore: .zero, today: try day("2026-10-02"))
    }

    private static func sheet(_ panel: Panel, close: @escaping () -> Void = {}) throws -> AnyView {
        switch panel {
        case .deleting:
            return AnyView(DeleteDraftPanel(facts: try deposit(), refused: nil, isDeleting: false,
                                     delete: { _ in }, close: close))
        case .asking:
            return AnyView(InvoiceScreenView.askingSheet(.init(
                panel: AskingPanelContent(
                    title: "Delete test invoice 1042?",
                    says: "It and its sent email record are removed for good.",
                    actions: [.init(id: "keep", word: "Keep it", look: .quiet),
                              .init(id: "delete", word: "Delete it", look: .destructive)],
                    underTitle: 16),
                press: { _ in }, escape: close)))
        case .sends:
            let fixture = try WhichSendWentDesignScoreTests.fixture()
            let two = try TwoSendsMarkedUnsent(fixture, documents: nil)
            let which = try #require(WhichSend(try two.stored(), found: two.found, readOn: try day("2026-10-02")))
            return AnyView(WhichSendPanel(
                controls: .init(ask: {}, asking: nil, press: { if $0 == .close { close() } }, now: { two.foundAt }),
                asking: WhichSendAsking(which), pdf: { _ in .openPDF }, open: { _ in }))
        case .line:
            return AnyView(InvoiceScreenView.lineSheet(.init(line: UUID(), name: "Gallery prints", amount: ""),
                                                types: [], change: { _ in }, close: close))
        case .date:
            return AnyView(InvoiceScreenView.dateSheet(AnotherDatePanel(
                due: "", example: try day("2026-11-12"), booked: [], refused: nil,
                save: { _ in }, close: close)))
        case .newType:
            return AnyView(InvoiceScreenView.newTypeSheet(name: .constant(""), usual: .constant(""), refused: nil,
                                                   create: {}, cancel: close))
        case .payment:
            return AnyView(PaymentSheet(
                starts: .init(amount: "", received: try day("2026-10-02"), method: .zelle,
                              heading: "Record a payment on invoice 1123"),
                refused: nil, isRecording: false, record: { _ in }, close: close))
        }
    }

    private static func grayed(on panel: Panel) throws -> Grayed? {
        switch panel {
        case .deleting: return Grayed(word: DraftDeletionForm(try deposit()).deleteWord, type: .row)
        case .line: return Grayed(word: "Save", type: .row)
        case .newType: return Grayed(word: "Create", type: .row)
        case .payment: return Grayed(word: "Record", type: .prominentAction)
        case .asking, .sends, .date: return nil
        }
    }

    private static func shell(_ sheet: some View, rail: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 0) {
            Button(action: rail) { Color.white.frame(width: OvationWindow.railWidth) }
                .buttonStyle(.plain)
            VStack(spacing: 0) {
                Color.white.frame(height: ShellView.titleBarHeight)
                Color(nsColor: backdrop).overlay { sheet }
            }
        }
        .ovationWindowSpace()
    }

    private struct Drawn {
        let bitmap: NSBitmapImageRep
        let scale: CGFloat
        let box: CGRect

        typealias Shade = (r: CGFloat, g: CGFloat, b: CGFloat)

        @MainActor func pixel(_ x: Int, _ y: Int) -> Shade {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0, 0) }
            return (color.redComponent, color.greenComponent, color.blueComponent)
        }

        @MainActor func color(_ x: CGFloat, _ y: CGFloat) -> Shade {
            pixel(Int(x * scale), Int(y * scale))
        }

        @MainActor func edge() -> Shade {
            pixel(Int((box.minX * scale).rounded()), Int(box.midY * scale))
        }

        @MainActor func darkest(in region: CGRect) -> Shade {
            var found: Shade = (1, 1, 1)
            for y in Int(region.minY * scale)..<Int(region.maxY * scale) {
                for x in Int(region.minX * scale)..<Int(region.maxX * scale) {
                    let here = pixel(x, y)
                    if here.r + here.g + here.b < found.r + found.g + found.b { found = here }
                }
            }
            return found
        }
    }

    private static func far(_ one: Drawn.Shade, _ other: Drawn.Shade) -> CGFloat {
        max(abs(one.r - other.r), abs(one.g - other.g), abs(one.b - other.b))
    }

    private static func say(_ color: Drawn.Shade) -> String {
        "(\(Int((color.r * 255).rounded())), \(Int((color.g * 255).rounded())), \(Int((color.b * 255).rounded())))"
    }

    private static func draw(_ panel: Panel) throws -> Drawn {
        let environment = ProcessInfo.processInfo.environment
        let kept = environment["OVATION_SHOT_DIR"] ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"]
        let folder = kept.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        if let folder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let url = (folder ?? FileManager.default.temporaryDirectory)
            .appending(path: "invoice-panel-\(panel.rawValue)\(folder == nil ? "-\(UUID().uuidString)" : "").png")
        defer { if folder == nil { try? FileManager.default.removeItem(at: url) } }
        try OffscreenShot.capture(shell(try sheet(panel)), size: window, scheme: .light, to: url)
        let bitmap = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        let scale = CGFloat(bitmap.pixelsWide) / window.width
        let probe = Drawn(bitmap: bitmap, scale: scale, box: .zero)

        func isCard(_ x: Int, _ y: Int) -> Bool { probe.pixel(x, y).r > 0.7 }
        let firstRow = Int(ShellView.titleBarHeight * scale), firstColumn = Int(OvationWindow.railWidth * scale)
        var xs: [Int] = [], ys: [Int] = []
        for y in stride(from: firstRow, to: bitmap.pixelsHigh, by: 4) {
            for x in stride(from: firstColumn, to: bitmap.pixelsWide, by: 4) where isCard(x, y) {
                xs.append(x)
                ys.append(y)
            }
        }
        let roughLeft = try #require(xs.min(), "no panel was drawn"), roughRight = try #require(xs.max())
        let roughTop = try #require(ys.min()), roughBottom = try #require(ys.max())
        let midX = (roughLeft + roughRight) / 2, midY = (roughTop + roughBottom) / 2
        let row = (firstColumn..<bitmap.pixelsWide).filter { isCard($0, midY) }
        let column = (firstRow..<bitmap.pixelsHigh).filter { isCard(midX, $0) }
        let left = try #require(row.first), right = try #require(row.last)
        let top = try #require(column.first), bottom = try #require(column.last)
        let box = CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale,
                         width: CGFloat(right - left + 1) / scale, height: CGFloat(bottom - top + 1) / scale)
        return Drawn(bitmap: bitmap, scale: scale, box: box)
    }

    private static func camera(_ view: some View, size: CGSize) throws -> Drawn {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "invoice-panel-reference-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try OffscreenShot.capture(view.frame(width: size.width, height: size.height), size: size,
                                  scheme: .light, to: url)
        let bitmap = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        return Drawn(bitmap: bitmap, scale: CGFloat(bitmap.pixelsWide) / size.width,
                     box: CGRect(origin: .zero, size: size))
    }

    private static func shade(of swatch: some View) throws -> Drawn.Shade {
        try camera(swatch, size: CGSize(width: 40, height: 40)).color(20, 20)
    }

    private static func veiledWhite(_ veil: CGFloat) throws -> Drawn.Shade {
        try shade(of: Color.white.overlay(ink.opacity(veil)))
    }

    @Test("an invoice panel darkens the whole window, the sidebar and the title bar too, by its design's veil",
          arguments: Panel.allCases)
    func itDarkensTheWholeWindow(_ panel: Panel) throws {
        let drawn = try Self.draw(panel)
        let veiled = try Self.veiledWhite(panel.design.veil)
        let rail = drawn.color(20, Self.window.height - 20)
        let titleBar = drawn.color(Self.window.width - 24, ShellView.titleBarHeight / 2)

        #expect(Self.far(rail, veiled) < 0.012,
                "the sidebar is drawn \(Self.say(rail)), and \(panel.design.from)'s veil over white is \(Self.say(veiled))")
        #expect(Self.far(titleBar, veiled) < 0.012,
                "the title bar is drawn \(Self.say(titleBar)), and \(panel.design.from)'s veil over white is \(Self.say(veiled))")
    }

    @Test("an invoice panel sits where its design puts it on the window, at its design's width",
          arguments: Panel.allCases)
    func itSitsWhereItsDesignPutsIt(_ panel: Panel) throws {
        let drawn = try Self.draw(panel)
        let design = panel.design

        #expect(abs(drawn.box.midX - Self.window.width / 2) <= 1.5,
                "the panel's middle is \(drawn.box.midX) across a window \(Self.window.width) wide")
        #expect(abs(drawn.box.width - design.width) <= 1.5,
                "the panel is \(drawn.box.width) wide, and \(design.from) is \(design.width)")
        if let top = design.top {
            #expect(abs(drawn.box.minY - top) <= 1.5,
                    "the panel's top is \(drawn.box.minY) below the window's, and \(design.from) is \(top)")
        } else {
            #expect(abs(drawn.box.midY - Self.window.height / 2) <= 1.5,
                    "the panel's middle is \(drawn.box.midY) down a window \(Self.window.height) high")
        }
    }

    @Test("an invoice panel draws the outline its design gives it, and none where its design gives none",
          arguments: Panel.allCases)
    func itDrawsItsDesignsOutline(_ panel: Panel) throws {
        let drawn = try Self.draw(panel)
        let edge = drawn.edge()
        let expected = try Self.shade(of: panel.design.isOutlined ? Self.rule : Self.card)

        #expect(Self.far(edge, expected) < 0.02,
                "the panel's edge is drawn \(Self.say(edge)), and \(panel.design.from) draws \(Self.say(expected)) there")
    }

    @Test("a word that cannot be pressed is drawn in the design's gray, faded once",
          arguments: [Panel.deleting, .line, .newType, .payment])
    func aGrayedWordIsFadedOnce(_ panel: Panel) throws {
        let grayed = try #require(try Self.grayed(on: panel))
        let drawn = try Self.draw(panel)
        let font = try #require(grayed.type.resolved(), "the word's face is not registered")
        let wide = (grayed.word as NSString).size(withAttributes: [.font: font]).width
        let right = drawn.box.maxX - panel.design.right, bottom = drawn.box.maxY - panel.design.bottom
        let word = CGRect(x: right - wide + 3, y: bottom - 19, width: wide - 6, height: 17)
        let darkest = drawn.darkest(in: word)
        let sample = CGSize(width: wide.rounded(.up) + 20, height: 40)
        let once = try Self.camera(
            Text(grayed.word).font(grayed.type.font).foregroundStyle(Self.faint)
                .frame(width: sample.width, height: sample.height).background(Self.card),
            size: sample).darkest(in: CGRect(origin: .zero, size: sample).insetBy(dx: 2, dy: 2))
        try #require(Self.far(once, Self.shade(of: Self.card)) > 0.2, "the sample word was not drawn")

        #expect(Self.far(darkest, once) < 0.05,
                "\(grayed.word) is drawn as dark as \(Self.say(darkest)), and the design's gray drawn once is \(Self.say(once))")
    }

    @Test("the asking panel stands as tall as its design: a heading, one sentence and its words at the design's line heights, inside its outline")
    func theAskingPanelStandsAsTallAsItsDesign() throws {
        let drawn = try Self.draw(.asking)
        let designed: CGFloat = 1 + 16 + 21 * 1.55 + 16 + 13 * 1.45 + 14 + 13.5 * 1.55 + 14 + 1

        #expect(abs(drawn.box.height - designed) <= 1.5,
                "the asking panel is \(drawn.box.height) tall, and its design is \(designed)")
    }

    @Test("a click on the sidebar while a panel is open presses nothing under it",
          arguments: [Panel.payment, .newType])
    func aClickOnTheSidebarIsTakenByThePanel(_ panel: Panel) throws {
        var rail = 0
        let window = RealClick.host(Self.shell(try Self.sheet(panel), rail: { rail += 1 }), size: Self.window)

        try RealClick.click(at: NSPoint(x: OvationWindow.railWidth / 2, y: Self.window.height / 2), in: window)

        #expect(rail == 0, "the click reached the sidebar under the panel. \(RealClick.said)")
    }

    @Test("the veil that takes a click away closes Record a payment while it is untouched")
    func theVeilClosesAnUntouchedPaymentSheet() throws {
        var closed = 0
        let colors = try Self.sheet(.payment, close: { closed += 1 }).inspect().findAll(ViewType.Color.self)

        let tapped = colors.contains { (try? $0.callOnTapGesture()) != nil }

        #expect(tapped, "no veil on the sheet takes a tap, of \(colors.count) colors drawn")
        #expect(closed == 1, "a tap on the veil closed the untouched sheet \(closed) times")
    }

    @Test("the control: the same click with no panel open reaches the sidebar")
    func aClickOnTheSidebarWithNoPanelReachesIt() throws {
        var rail = 0
        let window = RealClick.host(Self.shell(EmptyView(), rail: { rail += 1 }), size: Self.window)

        try RealClick.click(at: NSPoint(x: OvationWindow.railWidth / 2, y: Self.window.height / 2), in: window)

        #expect(rail == 1, "the sidebar did not answer, so the case above measured nothing. \(RealClick.said)")
    }
}
