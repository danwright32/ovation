import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct FootTipTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)
    private static let size = CGSize(width: 856, height: 560)
    private static let onReview = NSPoint(x: size.width - InvoiceScreenView.Column.sideMargin - 16, y: 26)

    static func draft(tax: TaxStatus, end: String? = "20:30") throws -> InvoiceScreenPresenter {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: tax)
        client.setEmail("booker@example.com")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
        context.insert(invoice)
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(today), venue: "St Anne's")
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = end.flatMap(ClockTime.init)
        invoice.add(shoot)
        if end != nil {
            invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                        describedAs: "Photography", for: shoot))
        }
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                      serviceTypes: [], documentsRoot: nil)
    }

    static func screen(_ presenter: InvoiceScreenPresenter) -> InvoiceScreenView {
        InvoiceScreenView(presenter: presenter, close: {}, setTime: { _, _, _ in }, setDueDate: { _ in },
                          answerTax: { _, _ in }, review: {})
    }

    @MainActor
    private final class Shown {
        final class Held { var laid = InvoiceScreenView.FootLaid() }

        private let held = Held()
        private var under: [(area: NSTrackingArea, owner: NSResponder)] = []
        let window: NSWindow
        var laid: InvoiceScreenView.FootLaid { held.laid }

        init(_ presenter: InvoiceScreenPresenter) {
            let held = held
            window = RealClick.host(FootTipTests.screen(presenter)
                .onPreferenceChange(InvoiceScreenView.FootLaidKey.self) { laid in
                    MainActor.assumeIsolated { held.laid = laid }
                }, size: FootTipTests.size)
        }

        func pointer(at point: NSPoint) throws {
            let content = try #require(window.contentView)
            var now: [(area: NSTrackingArea, owner: NSResponder)] = []
            func collect(_ view: NSView) {
                view.updateTrackingAreas()
                for area in view.trackingAreas {
                    let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                    guard let owner = area.owner as? NSResponder,
                          rect.contains(view.convert(point, from: nil)) else { continue }
                    now.append((area, owner))
                }
                view.subviews.forEach(collect)
            }
            collect(content)
            for left in under where !now.contains(where: { $0.area === left.area }) {
                left.owner.mouseExited(with: try event(.mouseExited, at: point, of: left.area))
            }
            for entered in now where !under.contains(where: { $0.area === entered.area }) {
                entered.owner.mouseEntered(with: try event(.mouseEntered, at: point, of: entered.area))
            }
            let moved = try #require(RealClick.mouseEvent(.mouseMoved, at: point, in: window))
            for area in now where area.area.options.contains(.mouseMoved) { area.owner.mouseMoved(with: moved) }
            under = now
        }

        private func event(_ type: NSEvent.EventType, at point: NSPoint, of area: NSTrackingArea) throws -> NSEvent {
            try #require(NSEvent.enterExitEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil))
        }

        var stop: NSView? {
            func find(_ view: NSView) -> NSView? {
                view is TabStop.StopView ? view : view.subviews.lazy.compactMap(find).first
            }
            return window.contentView.flatMap(find)
        }

        func redness(at point: CGPoint) -> CGFloat? {
            guard let view = window.contentView, let band = laid.band,
                  let drawn = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: drawn)
            let scale = CGFloat(drawn.pixelsWide) / view.bounds.width
            return drawn.colorAt(x: Int(point.x * scale), y: Int((point.y - band.maxY + view.bounds.height) * scale))?.redComponent
        }

        func tip(becomes shown: Bool) async -> Bool { await RealKey.eventually { (laid.tip != nil) == shown } }
    }

    @Test("where the foot has not said why Review cannot be pressed, the pointer over Review shows the design's tip saying it, above the word and ending at its right edge, and leaving takes it away")
    func thePointerShowsTheTip() async throws {
        let presenter = try Self.draft(tax: .neverRecorded)
        try #require(presenter.refusal != nil && presenter.refusalAtTheFoot == nil)
        let shown = Shown(presenter)
        #expect(shown.laid.tip == nil, "the tip was drawn with nothing over Review")

        try shown.pointer(at: Self.onReview)

        #expect(await shown.tip(becomes: true), "the pointer over Review showed no tip")
        let tip = try #require(shown.laid.tip)
        let band = try #require(shown.laid.band)
        #expect(tip.width == 244)
        #expect(abs(tip.maxX - (band.maxX - InvoiceScreenView.Column.sideMargin)) <= 0.5)
        #expect(abs(tip.maxY - (band.minY + 15 - 8)) <= 0.5, "the tip ends at \(tip.maxY), the foot starts at \(band.minY)")

        let onTheRule = CGPoint(x: tip.maxX - 30, y: band.minY + 0.5)
        #expect(await RealKey.eventually { shown.redness(at: onTheRule).map { $0 < 0.3 } ?? false },
                "the foot's rule is drawn across the tip: \(shown.redness(at: onTheRule) ?? -1) red where the tip is near black")

        try shown.pointer(at: NSPoint(x: 300, y: 300))
        #expect(await shown.tip(becomes: false), "the tip stayed once the pointer had left")
    }

    @Test("Tab brings the keyboard to a Review that cannot be pressed, which shows the tip, and Tab again takes it away")
    func theKeyboardShowsTheTip() async throws {
        let shown = Shown(try Self.draft(tax: .neverRecorded))
        shown.window.makeFirstResponder(shown.stop)
        for _ in 0..<10 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(shown.window.firstResponder === shown.stop && shown.laid.tip == nil,
                "the window handing Review the keyboard, with no Tab, opened the tip")
        shown.window.makeFirstResponder(nil)

        var tabs = 0
        while shown.laid.tip == nil, tabs < 40 {
            tabs += 1
            RealKey.press(keyCode: 48, characters: "\t", in: shown.window)
            for _ in 0..<5 where shown.laid.tip == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        }

        #expect(shown.laid.tip != nil, "\(tabs) Tabs never showed the tip")
        RealKey.press(keyCode: 48, characters: "\t", in: shown.window)
        #expect(await shown.tip(becomes: false), "the tip stayed once the keyboard had left")
    }

    @Test("a screen reader reads why Review waits on the word itself, with no pointer or keyboard on it")
    func aScreenReaderReadsTheReason() throws {
        let presenter = try Self.draft(tax: .neverRecorded)
        let waiting = try Self.screen(presenter).inspect().find(FootWaitingWord.self)

        let said = try waiting.find(ActionWord.self).find(ViewType.Text.self).accessibilityLabel().string()

        #expect(said == "Review, not yet: \(try #require(presenter.refusal))")
    }

    @Test("Review is the foot's main word whether it can be pressed, waits, or is refused above the foot, and so are a correction's own")
    func theMainWordOfEveryFoot() throws {
        func isMain(_ word: String, in view: some View) throws -> Bool {
            let drawn = try #require(try view.inspect().findAll(ActionWord.self).map { try $0.actualView() }
                .first { $0.word == word }, "\(word) is not drawn")
            return drawn.treatment == .main && drawn.drawn == .prominentAction
        }
        for presenter in [try Self.draft(tax: .notExempt), try Self.draft(tax: .neverRecorded),
                          try Self.draft(tax: .notExempt, end: nil)] {
            #expect(try isMain("Review", in: Self.screen(presenter)), "waiting on \(presenter.refusal ?? "nothing")")
        }
        let controls = InvoiceScreenView.CorrectionControls(change: { _ in }, askToDiscard: {}, review: {},
                                                            askWentOut: {}, askDidNotGoOut: {})
        #expect(try isMain("Review", in: CorrectionFootWords(foot: .review, controls: controls, onceTyped: { $0() })))
        #expect(try isMain("It went out", in: CorrectionFootWords(foot: .unsettled(wentOutConsequence: nil),
                                                                  controls: controls, onceTyped: { $0() })))
    }

    @Test("where the line above the foot says why, Review draws no tip of the same words, and a Review that can be pressed has none")
    func noTipWhereTheReasonIsSaid() throws {
        let said = try Self.draft(tax: .notExempt, end: nil)
        try #require(said.refusalAtTheFoot != nil)
        let ready = try Self.draft(tax: .notExempt)
        try #require(ready.refusal == nil)

        #expect(try Self.screen(said).inspect().findAll(FootWaitingWord.self).isEmpty)
        #expect(try Self.screen(ready).inspect().findAll(FootWaitingWord.self).isEmpty)
        #expect(try Self.screen(try Self.draft(tax: .neverRecorded)).inspect().findAll(FootWaitingWord.self).count == 1)
    }
}
