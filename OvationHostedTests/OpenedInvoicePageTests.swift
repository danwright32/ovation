import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct OpenedInvoicePageTests {

    nonisolated private static let smallest = CGSize(width: OvationWindow.minimumWidth, height: OvationWindow.minimumHeight)
    nonisolated private static let wide = CGSize(width: 1180, height: 820)
    nonisolated private static let tall = CGSize(width: 1180, height: 1_000)
    private static let returnKey: (code: UInt16, types: String) = (36, "\r")
    private static let tabKey: (code: UInt16, types: String) = (48, "\t")
    private static let spaceKey: (code: UInt16, types: String) = (49, " ")
    private static let endKey: (code: UInt16, types: String) = (119, "\u{F72B}")
    nonisolated private static let unfinished = "treas"
    nonisolated private static let finished = "treasurer@cedarhillyo.example"

    private final class Heard {
        var copied: [[String]] = []
        var closed = 0
        var announced: [String] = []
    }

    @MainActor
    private struct Hosted {
        let review: InvoiceReview
        let window: NSWindow
        let size: CGSize
        let heard: Heard

        private func all<View: NSView>(_ kind: View.Type, in view: NSView?) -> [View] {
            guard let view else { return [] }
            return ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { all(kind, in: $0) }
        }

        func scrollBars(in page: NSView) -> [NSScroller] { all(NSScroller.self, in: page) }
        private var pages: [DrawnInvoicePage] { all(DrawnInvoicePage.self, in: window.contentView) }
        var opened: DrawnInvoicePage? { pages.first { $0.frame.width > 600 } }
        var fitted: DrawnInvoicePage? { pages.first { $0.frame.width < 600 } }
        var message: NSTextView? {
            all(NSTextView.self, in: window.contentView).first { $0.isEditable && !$0.isFieldEditor }
        }
        var copyTo: NSTextField? { all(NSTextField.self, in: window.contentView).first { $0.isEditable } }

        func place(of view: DrawnInvoicePage) throws -> (page: NSRect, shown: NSRect) {
            let page = try #require(view.place, "the page view holds no page")
            return (view.convert(page, to: nil),
                    view.convert(view.visibleRect.intersection(view.bounds), to: nil))
        }

        func openPage() async throws {
            try #require(await RealKey.eventually { fitted?.place != nil }, "the sheet shows no page to press")
            let page = try place(of: try #require(fitted)).shown
            try RealClick.click(at: NSPoint(x: page.midX, y: page.maxY + 17), in: window)
            try #require(await RealKey.eventually { opened?.place != nil },
                         "pressing the words above the page did not open it. \(RealClick.said)")
        }

        func press(_ key: (code: UInt16, types: String)) {
            _ = RealKey.press(keyCode: key.code, characters: key.types, in: window)
        }

        func passATurn() async { for _ in 0..<20 { try? await Task.sleep(nanoseconds: 10_000_000) } }

        private var sheetEnds: CGFloat { (size.width + ReviewSheet.size.width) / 2 }
        private var sheetFoot: CGFloat {
            let room = size.height - ShellView.titleBarHeight
            return (room - min(ReviewSheet.size.height, room - 36)) / 2
        }
        var send: NSPoint { NSPoint(x: sheetEnds - 48, y: sheetFoot + 28) }
        var cancel: NSPoint { NSPoint(x: sheetEnds - ReviewSheet.size.width + 40, y: sheetFoot + 28) }
        var close: NSPoint {
            let half: CGFloat = 15
            let underThePage = size.height - ShellView.titleBarHeight - OpenedInvoicePage.edge
                - InvoicePageScale.opened.height - OpenedInvoicePage.aboveClose - half
            return NSPoint(x: size.width / 2, y: max(OpenedInvoicePage.edge + half, underThePage))
        }

        func pressWhereOnlyCloseAnswers(_ point: NSPoint) throws {
            try RealClick.click(at: point, in: window, clickCount: 2)
        }
    }

    private static func over(_ review: InvoiceReview, _ heard: Heard) -> ReviewOverWindow {
        ReviewOverWindow(presenter: review.presenter, review: review, close: { heard.closed += 1 },
                         announce: { heard.announced.append($0) })
    }

    private static func review(_ heard: Heard, loadSignature: @escaping SignatureLoad) async throws -> InvoiceReview {
        let made = try await ReviewSheetShotTests.review(redirected: false, dueToday: false,
                                                         day: Date(timeIntervalSince1970: 1_790_000_000))
        return InvoiceReview(
            invoiceID: made.invoiceID, number: made.number, numberTakenHere: nil, presenter: made.presenter,
            subject: made.subject, message: made.message, destinationWarning: nil, goingTo: made.goingTo,
            send: { [made] sent in
                withExtendedLifetime(made) { heard.copied.append(sent.copyTo.copied) }
            },
            settle: { _ in nil }, loadSignature: loadSignature, clock: { .now },
            everySecond: InvoiceReview.everyRealSecond)
    }

    private static func hosted(_ size: CGSize = smallest) async throws -> Hosted {
        let heard = Heard()
        let review = try await review(heard, loadSignature: HostedSignatures.loads)
        await review.signatureSettled()
        let window = RealClick.host(over(review, heard), size: size)
        return Hosted(review: review, window: window, size: size, heard: heard)
    }

    // MARK: what can be read

    @Test("the opened page's whole width is in the window, at the size it is read at and in the middle",
          arguments: [smallest, wide], [NSScroller.Style.overlay, .legacy])
    func theWholeWidthIsInTheWindow(size: CGSize, beside scrollBars: NSScroller.Style) async throws {
        let hosted = try await Self.hosted(size)
        try await hosted.openPage()
        try hosted.window.show(scrollBars)

        let paper = 612 * InvoicePageScale.opened.factor
        func isWhole() throws -> Bool {
            let (page, shown) = try hosted.place(of: try #require(hosted.opened))
            return page.minX >= shown.minX - 1 && page.maxX <= shown.maxX + 1
                && shown.minX >= 0 && shown.maxX <= size.width - scrollBars.room
        }
        _ = try await RealKey.eventually { try isWhole() }
        let (page, shown) = try hosted.place(of: try #require(hosted.opened))
        #expect(try isWhole(), "the page runs from \(page.minX) to \(page.maxX), and \(shown.minX) to \(shown.maxX) is shown")
        #expect(abs(page.width - paper) <= 1, "the page is drawn \(page.width) wide")
        #expect(abs(page.midX - (size.width - scrollBars.room) / 2) <= 1, "the middle of the page stands at \(page.midX)")
        #expect(hosted.review.presenter.renderCount == 1, "the opened page was drawn a second time")
    }

    @Test("neither page has scroll bars of its own, which would cover its right and lower edges on a Mac that always shows them")
    func noScrollBarCoversThePage() async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()
        for page in [try #require(hosted.fitted), try #require(hosted.opened)] {
            let bars = hosted.scrollBars(in: page)
            #expect(bars.isEmpty, "a page \(page.frame.width) wide holds \(bars.count) scroll bars of its own")
        }
    }

    @Test("the page scrolls to its last line above a Close that has not moved",
          arguments: [NSScroller.Style.overlay, .legacy])
    func theLastLineIsReached(beside scrollBars: NSScroller.Style) async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()
        try hosted.window.show(scrollBars)
        let before = try hosted.place(of: try #require(hosted.opened))
        #expect(before.page.minY < before.shown.minY - 100, "the whole page is in the window already, so nothing scrolled")

        let reached = try await RealKey.eventually {
            hosted.press(Self.endKey)
            let (page, shown) = try hosted.place(of: try #require(hosted.opened))
            return page.minY >= shown.minY - 1
        }
        let (page, shown) = try hosted.place(of: try #require(hosted.opened))
        #expect(reached, "the page's foot is at \(page.minY), and it is shown down to \(shown.minY)")
        #expect(shown.minY >= hosted.close.y + 15, "the page's last line is under Close")

        try hosted.pressWhereOnlyCloseAnswers(hosted.close)
        #expect(await RealKey.eventually { hosted.opened == nil }, "Close moved with the page. \(RealClick.said)")
        #expect(hosted.heard.closed == 0)
    }

    @Test("a turn of the wheel over the page or beside it goes to what scrolls the page")
    func theWheelIsOverThePage() async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()
        let page = try #require(hosted.opened)
        let shown = try hosted.place(of: page).shown
        let scrolls = try #require(page.enclosingScrollView)
        for x in [shown.midX, shown.minX / 2, (shown.maxX + hosted.size.width) / 2] {
            let hit = hosted.window.contentView?.hitTest(NSPoint(x: x, y: shown.midY))
            #expect(hit?.enclosingScrollView === scrolls, "at \(x) the wheel turns over \(hit.map { "\(type(of: $0))" } ?? "nothing")")
        }
    }

    @Test("in a window taller than the page, Close stands under it")
    func closeStandsUnderAPageThatFits() async throws {
        let hosted = try await Self.hosted(Self.tall)
        try await hosted.openPage()
        let (page, shown) = try hosted.place(of: try #require(hosted.opened))
        #expect(shown.minY <= page.minY + 1, "the page does not fit, so this measured nothing")

        for beside in [NSPoint(x: hosted.close.x + 60, y: hosted.close.y), NSPoint(x: hosted.close.x, y: hosted.close.y - 40)] {
            try hosted.pressWhereOnlyCloseAnswers(beside)
            await hosted.passATurn()
            try #require(hosted.opened != nil, "the space at \(beside) answered as Close does, so the press below proves nothing")
        }
        try hosted.pressWhereOnlyCloseAnswers(hosted.close)
        #expect(await RealKey.eventually { hosted.opened == nil }, "Close is not under the page. \(RealClick.said)")
        #expect(hosted.heard.closed == 0)
    }

    // MARK: the ways back

    @Test("a real Escape closes the page and leaves the sheet, and the next one closes the sheet")
    func escapeClosesThePageFirst() async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()

        #expect(RealKey.escape(in: hosted.window) != .notSent)
        #expect(await RealKey.eventually { hosted.opened == nil }, "Escape left the page open")
        #expect(hosted.heard.closed == 0, "Escape closed the sheet under the page")

        #expect(RealKey.escape(in: hosted.window) != .notSent)
        #expect(await RealKey.eventually { hosted.heard.closed == 1 })
    }

    @Test("a press outside the page closes it and reaches neither Send nor Cancel under it, however fast it is repeated",
          arguments: [true, false])
    func apressOutsideReachesNothing(overSend: Bool) async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()
        let under = overSend ? hosted.send : hosted.cancel

        try RealClick.click(at: under, in: hosted.window)
        #expect(await RealKey.eventually { hosted.opened == nil }, "a press outside left the page open. \(RealClick.said)")
        try RealClick.click(at: under, in: hosted.window, clickCount: 2)
        await hosted.passATurn()
        #expect(hosted.heard.copied.isEmpty, "a double click outside the page sent the email")
        #expect(hosted.heard.closed == 0, "a double click outside the page closed the sheet")

        try RealClick.click(at: under, in: hosted.window)
        #expect(await RealKey.eventually { overSend ? hosted.heard.copied.count == 1 : hosted.heard.closed == 1 },
                "a fresh press there did nothing either, so the checks above prove nothing. \(RealClick.said)")
    }

    @Test("a real press on the small page opens it")
    func apressOnTheSmallPageOpensIt() async throws {
        let hosted = try await Self.hosted()
        try #require(await RealKey.eventually { hosted.fitted?.place != nil })
        let fitted = try hosted.place(of: try #require(hosted.fitted)).shown
        try RealClick.click(at: NSPoint(x: fitted.midX, y: fitted.midY), in: hosted.window)
        #expect(await RealKey.eventually { hosted.opened?.place != nil }, "\(RealClick.said)")
    }

    @Test("the second press of a double click on the small page leaves the page open")
    func adoubleClickOpensAndStaysOpen() async throws {
        let hosted = try await Self.hosted()
        try #require(await RealKey.eventually { hosted.fitted?.place != nil })
        let fitted = try hosted.place(of: try #require(hosted.fitted)).shown
        let outsideTheOpened = NSPoint(x: fitted.minX + 10, y: fitted.midY)
        #expect(outsideTheOpened.x < (hosted.size.width - InvoicePageScale.opened.width) / 2, "the press lands on the opened page, so it proves nothing")
        try RealClick.click(at: outsideTheOpened, in: hosted.window)
        try #require(await RealKey.eventually { hosted.opened != nil })

        try RealClick.click(at: outsideTheOpened, in: hosted.window, clickCount: 2)
        await hosted.passATurn()
        #expect(hosted.opened != nil, "a double click opened the page and closed it again")
    }

    @Test("a press on the opened page itself leaves it open")
    func apressOnThePageKeepsIt() async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()
        let page = try hosted.place(of: try #require(hosted.opened)).shown
        try RealClick.click(at: NSPoint(x: page.midX, y: page.midY), in: hosted.window)
        await hosted.passATurn()
        #expect(hosted.opened != nil)
    }

    // MARK: what is under it

    @Test("Return, Tab and Space with the page open reach neither Send nor Cancel, and Return sends once it is closed")
    func noKeyReachesTheSheet() async throws {
        let hosted = try await Self.hosted()
        try await hosted.openPage()
        hosted.press(Self.returnKey)
        for _ in 0..<12 {
            hosted.press(Self.tabKey)
            hosted.press(Self.spaceKey)
            hosted.press(Self.returnKey)
        }
        await hosted.passATurn()
        #expect(hosted.heard.copied.isEmpty, "a key pressed with the page open sent the email")
        #expect(hosted.heard.closed == 0, "a key pressed with the page open closed the sheet")
        #expect(hosted.opened != nil)

        RealKey.escape(in: hosted.window)
        #expect(await RealKey.eventually { hosted.opened == nil })
        #expect(await RealKey.eventually {
            if hosted.heard.copied.isEmpty { hosted.press(Self.returnKey) }
            return hosted.heard.copied.count == 1
        }, "Return with the page closed did not send, so the check above proves nothing")
    }

    @Test("a send waiting on the signature closes a page opened meanwhile, so what became of it is in view")
    func asendClosesThePage() async throws {
        let heard = Heard()
        var answered = false
        let review = try await Self.review(heard) { _ in
            _ = await RealKey.eventually { answered }
            return .failure(.notSignedIn)
        }
        review.copyTo.addSomeone()
        review.copyTo.type(Self.finished)
        let sending = Task { await review.send() }
        try #require(await RealKey.eventually { review.approvedCopied == [Self.finished] }, "the send never began")
        #expect(heard.copied.isEmpty, "the send did not wait on the signature")
        try review.presenter.openPage()
        answered = true
        await sending.value
        #expect(heard.copied == [[Self.finished]], "the send went no further, so nothing was hidden")
        #expect(review.presenter.openedPage == nil)
    }

    @Test("with the page open VoiceOver hears that it opened, finds Close by name and nothing of the sheet under it")
    func voiceOverIsOnThePage() async throws {
        let hosted = try await Self.hosted()
        func hears() throws -> (sheetIsHidden: Bool, buttons: [String]) {
            let view = try Self.over(hosted.review, hosted.heard).inspect()
            let sheet = try view.find(FloatingSheet<ReviewSheet>.self)
            let opened = try? view.find(OpenedInvoicePage.self)
            return ((try? sheet.accessibilityHidden()) ?? false,
                    opened?.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() } ?? [])
        }
        #expect(try hears() == (false, []))
        #expect(hosted.heard.announced.isEmpty)

        try await hosted.openPage()
        #expect(try hears() == (true, ["Close"]))
        #expect(await RealKey.eventually { hosted.heard.announced == ["The invoice page is open"] },
                "VoiceOver was told \(hosted.heard.announced)")

        RealKey.escape(in: hosted.window)
        #expect(await RealKey.eventually { hosted.opened == nil })
        #expect(try hears() == (false, []))
    }

    @Test("an address being typed is as it was when the page closes, added to nobody and still being typed",
          arguments: [unfinished, finished])
    func atypedAddressSurvives(typed: String) async throws {
        let hosted = try await Self.hosted()
        hosted.review.copyTo.addSomeone()
        #expect(await RealKey.eventually { hosted.copyTo?.currentEditor() != nil })
        try RealKey.type(typed, in: hosted.window)
        #expect(await RealKey.eventually { hosted.review.copyTo.typed == typed })

        try await hosted.openPage()
        await hosted.passATurn()
        try RealKey.type("zz", in: hosted.window)
        hosted.press(Self.returnKey)
        hosted.press(Self.tabKey)
        await hosted.passATurn()
        #expect(hosted.review.copyTo.typed == typed, "the field holds \(hosted.review.copyTo.typed ?? "nothing")")
        #expect(hosted.review.copyTo.copied.isEmpty, "opening the page copied somebody on the email")
        #expect(!hosted.review.copyTo.isWaiting, "opening the page refused an address still being typed")

        RealKey.escape(in: hosted.window)
        #expect(await RealKey.eventually { hosted.opened == nil && hosted.copyTo?.currentEditor() != nil },
                "the keyboard did not go back to the field")
        #expect(hosted.review.copyTo.typed == typed)
        try RealKey.type("u", in: hosted.window)
        #expect(await RealKey.eventually { hosted.review.copyTo.typed == typed + "u" },
                "the field holds \(hosted.review.copyTo.typed ?? "nothing")")
        #expect(hosted.review.copyTo.copied.isEmpty)
    }

    @Test("a message being typed is as it was when the page closes, and typing goes on where it stopped")
    func atypedMessageSurvives() async throws {
        let hosted = try await Self.hosted()
        #expect(await RealKey.eventually { hosted.message != nil })
        let message = try #require(hosted.message)
        #expect(hosted.window.makeFirstResponder(message))
        message.setSelectedRange(NSRange(location: 0, length: 0))
        try RealKey.type("Hello ", in: hosted.window)
        #expect(await RealKey.eventually { hosted.review.message.hasPrefix("Hello ") })
        let written = hosted.review.message

        try await hosted.openPage()
        await hosted.passATurn()
        try RealKey.type("zz", in: hosted.window)
        hosted.press(Self.returnKey)
        await hosted.passATurn()
        #expect(hosted.review.message == written, "typing with the page open changed the message under it")

        RealKey.escape(in: hosted.window)
        #expect(await RealKey.eventually { hosted.opened == nil && hosted.window.firstResponder === hosted.message })
        try RealKey.type("again", in: hosted.window)
        #expect(await RealKey.eventually { hosted.review.message == "Hello again" + written.dropFirst("Hello ".count) },
                "the message now starts \(hosted.review.message.prefix(20))")
    }
}
