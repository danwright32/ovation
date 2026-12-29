import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoicePanelDesignTests {

    private static let panelContent: CGFloat = 342
    private static let datePanelContent: CGFloat = 482

    private static func starts(of view: some View, across columns: ClosedRange<CGFloat> = 0...panelContent,
                               tall: CGFloat) throws -> [CGFloat] {
        let size = CGSize(width: panelContent, height: tall)
        return try DesignLineTests.marks(
            in: CGRect(x: columns.lowerBound, y: 0, width: columns.upperBound - columns.lowerBound, height: tall),
            of: view.frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(OvationPalette.background),
            size: size, by: 8).map(\.lowerBound)
    }

    private static func stand(_ drawn: [CGFloat], at designs: [CGFloat]) -> Bool {
        drawn.count == designs.count && zip(drawn, designs).allSatisfy { abs($0 - $1) <= 1.5 }
    }

    private static func size(_ view: some View, across width: CGFloat = 2_000) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2_000))
    }

    private static func linePanel(_ hourly: InvoiceScreenPresenter.LineChange.Hourly? = nil) -> CorrectionLinePanel {
        CorrectionLinePanel(
            line: .init(line: UUID(), name: hourly == nil ? "Gallery prints" : "Editing", amount: "60.00", hourly: hourly),
            types: [], save: { _, _ in }, remove: {}, close: {})
    }

    @Test("a line's panel stands as the design draws it: title, Type, its chooser, Amount, its box, then the words")
    func aFlatLinesPanel() throws {
        let drawn = try Self.starts(of: Self.linePanel(), tall: 195)
        #expect(Self.stand(drawn, at: [7, 49, 66, 107, 125, 174]), "the panel's rows start at \(drawn)")
    }

    @Test("an hourly line's panel stands as the design draws it, with the worked out amount under both boxes")
    func anHourlyLinesPanel() throws {
        let drawn = try Self.starts(of: Self.linePanel(.init(hours: "2", rate: "75.00")), tall: 223)
        #expect(Self.stand(drawn, at: [7, 49, 66, 107, 125, 167, 202]), "the panel's rows start at \(drawn)")
    }

    @Test("a question stands as the design draws it: title, two lines of consequence, then the words")
    func anAskingPanel() throws {
        let panel = AskingPanel(content: AskingPanelContent(
            title: "Remove Side by Side matinee, 30 Aug 2026?",
            says: "Its line, 2 hours for 500.00, comes off the correction, and the total becomes 691.36.",
            actions: [.init(id: "keep", word: "Keep it", look: .quiet),
                      .init(id: "remove", word: "Remove the shoot", look: .destructive)]), press: { _ in })
        let drawn = try Self.starts(of: panel, tall: 122)
        #expect(Self.stand(drawn, at: [7, 48, 66, 100]), "the panel's rows start at \(drawn)")
    }

    @Test("a question asked to stand 16 off its title is 4 points taller than one that stands the usual 12")
    func aQuestionThatStandsFurtherOff() {
        func tall(_ under: CGFloat) -> CGFloat {
            Self.size(AskingPanel(content: AskingPanelContent(title: "Cancel invoice 1042?", actions: [], underTitle: under),
                                  press: { _ in }), across: Self.panelContent).height
        }
        #expect(tall(16) - tall(12) == 4)
    }

    @Test("an amount's box reaches the panel's far edge")
    func theAmountsBox() throws {
        let panel = Self.linePanel()
        let atItsFarEnd = try Self.starts(of: panel, across: 300...342, tall: 165)
        #expect(Self.stand(atItsFarEnd, at: [125]), "at the panel's far edge the rows start at \(atItsFarEnd)")
    }

    @Test("a box in a panel is 29 points tall, and what is typed in it is in the ordinary face")
    func aPanelsBox() throws {
        let typed = String(repeating: "i", count: 10)
        let box = PanelBox(text: .constant(typed), spoken: "Amount")
        #expect(abs(Self.size(box, across: 165).height - 28.9) <= 0.6, "a box is \(Self.size(box, across: 165).height) tall")

        func ends(in style: OvationType) throws -> CGFloat {
            8 + (typed as NSString).size(withAttributes: [.font: try #require(style.resolved())]).width
        }
        let (ordinary, figures) = (try ends(in: .row), try ends(in: .figureRow))
        try #require(figures - ordinary > 4, "the two faces are as wide as each other, so this cannot tell them apart")
        let past = CGRect(x: ordinary.rounded(.up) + 1, y: 6, width: figures - ordinary - 3, height: 16)
        #expect(try DesignLineTests.marks(in: past, of: box.frame(width: 165), size: CGSize(width: 165, height: 28), by: 30).isEmpty,
                "the figures run past \(ordinary), where the ordinary face ends")
    }

    @Test("a new service type's panel stands as the design draws it: title, Name, its box, what it charges, its box")
    func aNewServiceTypesPanel() throws {
        let panel = NewServiceTypePanel(name: .constant("Headshots"), usual: .constant("150.00"), refused: nil,
                                        create: {}, cancel: {})
        let drawn = try Self.starts(of: panel, tall: 195)
        #expect(Self.stand(Array(drawn.prefix(5)), at: [7, 49, 66, 111, 128]), "the panel's rows start at \(drawn)")
    }

    @Test("Return on what a new service type charges creates it once, and a refusal stands 12 points off the words under it")
    func aNewServiceTypesPanelCreatesAndRefuses() throws {
        var created = 0
        func panel(_ refused: String?) -> NewServiceTypePanel {
            NewServiceTypePanel(name: .constant("Headshots"), usual: .constant("150.00"), refused: refused,
                                create: { created += 1 }, cancel: {})
        }
        let boxes = try panel(nil).inspect().findAll(ViewType.TextField.self)
        #expect(try boxes.map { try $0.accessibilityLabel().string() } == ["Name", "What it usually charges"])
        try boxes[1].callOnSubmit()
        #expect(created == 1)

        let refusal = "There is already a Headshots."
        let taller = Self.size(panel(refusal), across: Self.panelContent).height
            - Self.size(panel(nil), across: Self.panelContent).height
        let words = Self.size(Text(refusal).typeFace(.small), across: Self.panelContent).height
        #expect(abs(taller - words - 12) <= 0.5, "a refusal \(words) tall made the panel \(taller) taller")
    }

    private final class TakesTheFirstPress: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    @Test("a click on the edge of a panel's box puts the keyboard in it, and the box wears a ring only then")
    func aPanelsBoxIsClickedAnywhere() async throws {
        let size = CGSize(width: 200, height: 70)
        let window = HostedWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                                  backing: .buffered, defer: false)
        window.contentView = TakesTheFirstPress(rootView: AnyView(
            PanelBox(text: .constant("60.00"), spoken: "Amount").frame(width: 160).padding(20)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(OvationPalette.background)))
        HostedWindows.offscreen(window)
        defer { window.close() }
        window.layoutIfNeeded()
        func click(_ point: NSPoint) throws {
            let press = try #require(RealClick.mouseEvent(.leftMouseDown, at: point, in: window))
            NSApp.postEvent(try #require(RealClick.mouseEvent(.leftMouseUp, at: point, in: window)), atStart: false)
            window.sendEvent(press)
            if let release = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
                window.sendEvent(release)
            }
        }
        func isDark(_ point: NSPoint) throws -> Bool {
            let view = try #require(window.contentView)
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / view.bounds.width
            let color = try #require(picture.colorAt(x: Int(point.x * scale), y: Int((view.bounds.height - point.y) * scale)))
            return color.redComponent < 0.6
        }
        let inThePadding = NSPoint(x: 23, y: size.height - 34)
        let onTheRing = NSPoint(x: 100, y: size.height - 18)
        window.makeFirstResponder(nil)
        #expect(try await RealKey.eventually { try !isDark(onTheRing) }, "a ring is drawn with no keyboard in the box")

        #expect(try await RealKey.eventually {
            if window.firstResponder is NSTextView { return true }
            try click(inThePadding)
            return false
        }, "a click on the box's padding did not put the keyboard in it")
        #expect(try await RealKey.eventually { try isDark(onTheRing) }, "the box wears no ring with the keyboard in it")
    }

    @Test("a chosen type is as big as the design's, and keeps the room its border took before it was chosen")
    func theChooserDoesNotMove() {
        func chooser(_ chosen: String?) -> CGSize {
            Self.size(TypeChooser(chosen: chosen, listIsOpen: .constant(false), types: [], choose: { _ in }))
        }
        #expect(abs(chooser("Editing").width - 74) <= 1, "the chooser is \(chooser("Editing").width) wide")
        #expect(abs(chooser("Editing").height - 24.9) <= 0.6, "the chooser is \(chooser("Editing").height) tall")
        #expect(chooser(nil).height == chooser("Editing").height)
    }

    @Test("a date's field is as wide as the design's, and a time's the same but for the second digit its hour keeps room for")
    func theDigitsFields() throws {
        let date = DateDigitsField(spoken: "Shoot date", date: .constant(BusinessCalendar.day(forKey: "2026-08-29")!),
                                   digits: .constant(DateDigits()), change: { _ in })
        let time = TimeDigitsField(spoken: "Start", time: ClockTime("19:00"), startsFrom: try #require(ClockTime("19:00")),
                                   reading: nil, change: { _ in })
        let secondHourDigit: CGFloat = 2
        #expect(abs(Self.size(date).width - 124) <= 0.6, "the date's field is \(Self.size(date).width) wide")
        #expect(abs(Self.size(time).width - 100.7 - secondHourDigit) <= 0.6,
                "the time's field is \(Self.size(time).width) wide")
    }

    @Test("a band over the client's name is as tall as the design's, its rule below it")
    func theBand() {
        let band = Self.size(HeadBand(id: "band") { BandWords("Correction to invoice 1042, not sent.") }, across: 856)
        #expect(abs(band.height - 39.15) <= 0.6, "the band is \(band.height) tall")
    }

    @Test("a held back word is the design's 11.5, wherever it stands")
    func aHeldBackWord() {
        let word = ActionWord.heldBack("Send a copy of it", press: {})
        #expect(word.treatment == .heldBack)
        #expect(abs(Self.size(word).width - 83.5) <= 1, "the word is \(Self.size(word).width) wide")
    }

    @Test("the date panel is as tall as the design's with a booking named, 2 points under its words included")
    func theDatePanelWithABooking() {
        let day = BusinessCalendar.day(forKey: "2026-08-29")!
        let panel = AnotherDatePanel(asks: .shootDay, due: "29 Aug 2026", example: day,
                                     booked: [ClientBooking(id: "b", day: day, name: "Side by Side concert",
                                                            times: "7:00 to 9:00 PM")],
                                     refused: nil, save: { _ in }, close: {})
        let tall = Self.size(panel, across: Self.datePanelContent).height
        #expect(abs(tall - 317.25) <= 1, "the panel is \(tall) tall inside its edges")
    }
}
