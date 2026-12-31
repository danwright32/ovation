import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ReviewSheetDesignTests {

    private static let day = Date(timeIntervalSince1970: 1_790_000_000)
    private static let smallest = CGSize(width: ReviewSheet.size.width, height: ReviewSheet.smallestHeight)
    private static let sheetEdge: CGFloat = 1

    private static func review(redirected: Bool = false, dueToday: Bool = false,
                               signature: @escaping SignatureLoad = HostedSignatures.loads,
                               awaitingSignature: Bool = true) async throws -> InvoiceReview {
        try await ReviewSheetShotTests.review(redirected: redirected, dueToday: dueToday, day: day,
                                              signature: signature, awaitingSignature: awaitingSignature)
    }

    private static func sheet(_ review: InvoiceReview, close: @escaping () -> Void = {}) -> ReviewSheet {
        ReviewSheet(presenter: review.presenter, review: review, close: close)
    }

    private static func buttons(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
    }

    @MainActor
    private struct Picture {
        let bitmap: NSBitmapImageRep
        let scale: CGFloat

        init(_ view: some View, size: CGSize, scrollBars: NSScroller.Style? = nil) throws {
            let file = FileManager.default.temporaryDirectory.appending(path: "ovation-review-design-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: file) }
            try OffscreenShot.capture(view.background(OvationPalette.background), size: size, scheme: .light, pixelsToAPoint: OffscreenShot.measuring,
                                      scrollBars: scrollBars, to: file)
            bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
            scale = CGFloat(bitmap.pixelsWide) / size.width
        }

        static func of(_ color: Color) throws -> [Int] {
            try Picture(color, size: CGSize(width: 20, height: 20)).at(10, 10)
        }

        func at(_ x: CGFloat, _ y: CGFloat) throws -> [Int] {
            let color = try #require(bitmap.colorAt(x: Int(x * scale), y: Int(y * scale)))
            return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
        }

        func across(_ band: ClosedRange<CGFloat>, from left: CGFloat, to right: CGFloat) throws -> ClosedRange<CGFloat> {
            let ground = try at(left, band.lowerBound)
            let marked = try (Int(left * scale)..<Int(right * scale)).filter { x in
                try (Int(band.lowerBound * scale)..<Int(band.upperBound * scale)).contains { y in
                    let color = try #require(bitmap.colorAt(x: x, y: y))
                    let seen = [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
                    return zip(seen, ground).contains { abs($0 - $1) > 40 }
                }
            }
            let first = try #require(marked.first, "nothing is drawn across \(band)")
            let last = try #require(marked.last)
            return CGFloat(first) / scale...CGFloat(last + 1) / scale
        }
    }

    private static func near(_ one: [Int], _ other: [Int]) -> Bool {
        zip(one, other).allSatisfy { abs($0 - $1) <= 2 }
    }

    private static func near(_ one: Color, _ other: [Int]) throws -> Bool { near(try Picture.of(one), other) }

    // MARK: the foot

    @Test("the foot holds Cancel at the left and Send at the right, each the design's 24 points in from the sheet's edge")
    func theFootHoldsCancelAndSend() async throws {
        let review = try await Self.review()
        let words = try Self.buttons(in: Self.sheet(review).foot)
        #expect(words == ["Cancel", "Send"])

        let drawn = try Picture(Self.sheet(review), size: Self.smallest)
        let foot = (Self.smallest.height - 40)...(Self.smallest.height - 16)
        let middle = Self.smallest.width / 2
        let cancel = try drawn.across(foot, from: 4, to: middle)
        let send = try drawn.across(foot, from: middle, to: Self.smallest.width - 4)

        #expect(ReviewFoot.inset == 24)
        #expect(abs(cancel.lowerBound - Self.sheetEdge - ReviewFoot.inset) <= 1.5,
                "Cancel starts \(cancel.lowerBound - Self.sheetEdge) points in")
        #expect(abs(Self.smallest.width - Self.sheetEdge - send.upperBound - ReviewFoot.inset) <= 0.5,
                "Send ends \(Self.smallest.width - Self.sheetEdge - send.upperBound) points in")
        #expect(try Self.near(OvationPalette.accent, drawn.at(send.lowerBound + 8, Self.smallest.height - 28)),
                "Send is not filled with the accent")
    }

    @Test("Cancel closes the sheet and sends nothing, and there is no other way out in the head")
    func cancelClosesAndSendsNothing() async throws {
        let review = try await Self.review()
        var closed = 0
        let sheet = Self.sheet(review) { closed += 1 }

        #expect(try !Self.buttons(in: sheet).contains("Close"))
        try sheet.inspect().find(button: "Cancel").tap()
        for _ in 0..<20 { await Task.yield() }
        #expect(closed == 1)
        #expect(review.state == .ready, "Cancel started a send: \(review.state)")

        await review.send()
        #expect(review.state != .ready, "a send leaves no trace on the review, so the check above proves nothing")
        #expect(closed == 1, "Send closed the sheet")
    }

    @Test("Send is refused with the reason it always had: the empty message, the signature still loading, the signature that did not load")
    func sendIsRefusedAsBefore() async throws {
        func send(_ review: InvoiceReview) throws -> (off: Bool, says: String) {
            let button = try Self.sheet(review).inspect().find(button: "Send")
            return (button.isDisabled(), try button.help().string())
        }
        let ready = try await Self.review()
        #expect(try send(ready) == (false, ""))
        ready.message = " \n"
        #expect(try send(ready) == (true, InvoiceMail.emptyMessage))

        let loading = try await Self.review(signature: HostedSignatures.neverAnswers, awaitingSignature: false)
        defer { loading.stopLoadingSignature() }
        #expect(try send(loading) == (true, InvoiceMail.waitingOnSignature))

        let refused = try await Self.review(signature: HostedSignatures.doesNotLoad)
        #expect(try send(refused) == (true, InvoiceMail.signatureDidNotLoad))
    }

    @Test("a Send that can't be pressed is the same button at 45 percent")
    func sendFadesWhenItWaits() async throws {
        let review = try await Self.review(signature: HostedSignatures.doesNotLoad)
        let drawn = try Picture(Self.sheet(review), size: Self.smallest)
        let faded = try Picture(ZStack { OvationPalette.chrome; OvationPalette.accent.opacity(0.45) },
                                size: CGSize(width: 20, height: 20)).at(10, 10)
        let send = try drawn.at(Self.smallest.width - Self.sheetEdge - ReviewFoot.inset - 8, Self.smallest.height - 28)
        #expect(Self.near(send, faded), "Send is drawn \(send), and the design's is \(faded)")
    }

    // MARK: the bands, the rules and the words

    @Test("the head and the foot are the design's chrome, the page's column its sunk ground, and the fields the sheet's own")
    func theBandsAreDarker() async throws {
        let drawn = try Picture(Self.sheet(try await Self.review()), size: Self.smallest)
        #expect(try Self.near(OvationPalette.chrome, drawn.at(700, 20)), "the head")
        #expect(try Self.near(OvationPalette.chrome, drawn.at(400, Self.smallest.height - 28)), "the foot")
        #expect(try Self.near(OvationPalette.sunk, drawn.at(20, 80)), "the page's column")
        #expect(try Self.near(OvationPalette.background, drawn.at(410, 200)), "the fields")
    }

    @Test("a rule stands under Going to, under Copy to and under Subject, across the fields' own width, and none under Message",
          arguments: [NSScroller.Style.overlay, .legacy])
    func rulesStandBetweenTheFields(beside scrollBars: NSScroller.Style) async throws {
        let drawn = try Picture(Self.sheet(try await Self.review()), size: Self.smallest, scrollBars: scrollBars)
        let rule = try Picture.of(OvationPalette.ruleSoft)
        func rules(at x: CGFloat) throws -> [CGFloat] {
            try stride(from: CGFloat(62), to: 282, by: 0.5).filter { Self.near(try drawn.at(x, $0), rule) }
        }
        let left = try rules(at: 424)
        #expect(left.count == 6, "the rules run at \(left), and three one point rules are six half points")
        #expect(try rules(at: 777 - scrollBars.room) == left)
        #expect(try rules(at: 777).isEmpty == (scrollBars == .legacy), "the scroll bar takes no room, or the rules run under it")
        #expect(try rules(at: 420).isEmpty, "a rule runs past the fields")
    }

    @Test("the labels are the design's spaced capitals, the address its figure face, and the way to open the page quiet")
    func theWordsAreInTheDesignsStyles() async throws {
        let sheet = Self.sheet(try await Self.review())
        let label = try Picture(sheet, size: Self.smallest).across(88...98, from: 420, to: 600)
        let font = try #require(OvationType.label.resolved())
        let spaced = ("GOING TO" as NSString).size(withAttributes: [.font: font, .kern: 1.26]).width - 1.26
        #expect(abs(label.upperBound - label.lowerBound - spaced) <= 2,
                "Going to is \(label.upperBound - label.lowerBound) points wide, and the design's spaced capitals \(spaced)")
        #expect(try sheet.inspect().find(text: "booker@example.com").attributes().font() == OvationType.figureDetail.font)
        #expect(try sheet.inspect().find(text: "Press the page to read it at full size").foregroundStyleShapeStyle(Color.self)
            == OvationPalette.quiet)
    }

    // MARK: what scrolls

    private static let longestLayout: Duration = .seconds(5)

    private static func layOut(until holds: () throws -> Bool) rethrows {
        let turnsItHoldsFor = 5
        let started = ContinuousClock.now
        var held = 0
        while held < turnsItHoldsFor, ContinuousClock.now - started < longestLayout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            held = try holds() ? held + 1 : 0
        }
    }

    private struct Scrolled {
        let shown: CGFloat
        let whole: CGFloat
        let message: (shown: CGFloat, whole: CGFloat)
        let lastLine: ClosedRange<CGFloat>
    }

    private static func scrolled(_ review: InvoiceReview, beside scrollBars: NSScroller.Style,
                                 pixelsToAPoint: CGFloat? = nil,
                                 doing act: (NSTextView) throws -> Void = { _ in },
                                 until settled: (Scrolled) -> Bool) throws -> Scrolled {
        let host = NSHostingView(rootView: sheet(review).frame(width: smallest.width, height: smallest.height))
        let window = HostedWindow(contentRect: NSRect(origin: .zero, size: smallest), styleMask: [.titled],
                                  backing: .buffered, defer: false)
        window.pixelsToAPoint = pixelsToAPoint
        window.contentView = host
        HostedWindows.offscreen(window)
        window.layoutIfNeeded()
        defer { window.close() }
        try window.show(scrollBars)
        layOut { host.fittingSize.height > 0 }
        func scrolls(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
        }
        let fields = try #require(scrolls(host).first { $0.convert($0.bounds, to: host).minX > 402 },
                                  "the fields stand in no scroll of their own")
        func texts(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(texts)
        }
        let whole = try #require(fields.documentView)
        let message = try #require(texts(whole).first { $0.isEditable }, "the message is nowhere among the fields")
        let box = try #require(message.enclosingScrollView)
        try act(message)
        func reading() -> Scrolled {
            let end = message.convert(NSRect(x: 0, y: message.bounds.maxY - 20, width: 1, height: 20), to: fields.contentView)
            return Scrolled(shown: fields.contentSize.height, whole: whole.frame.height,
                            message: (box.contentSize.height, wordsHeight(in: message) ?? .infinity),
                            lastLine: end.minY - fields.contentView.bounds.minY...end.maxY - fields.contentView.bounds.minY)
        }
        layOut { settled(reading()) }
        _ = try #require(wordsHeight(in: message), "the message's words cannot be measured")
        return reading()
    }

    private static func wordsHeight(in message: NSTextView) -> CGFloat? {
        guard let layout = message.textLayoutManager else { return nil }
        layout.ensureLayout(for: layout.documentRange)
        return layout.usageBoundsForTextContainer.height
    }

    @Test("an ordinary message is shown whole in its box at the smallest window, its last line included, on a display of either sharpness",
          arguments: [NSScroller.Style.overlay, .legacy], [CGFloat(1), 2])
    func anOrdinaryMessageIsNotCutShort(beside scrollBars: NSScroller.Style, pixelsToAPoint: CGFloat) async throws {
        let fields = try Self.scrolled(try await Self.review(), beside: scrollBars, pixelsToAPoint: pixelsToAPoint) {
            $0.shown > 300 && $0.message.whole > 100 && $0.message.whole <= $0.message.shown + 0.5
        }
        #expect(fields.shown > 300, "the fields were given \(fields.shown) points")
        #expect(fields.message.whole > 100, "the message is \(fields.message.whole) tall, so nothing was measured")
        #expect(fields.message.whole <= fields.message.shown + 0.5,
                "the message is \(fields.message.whole) tall in a box showing \(fields.message.shown), and nothing says more is below")
    }

    @Test("at the smallest window the longest message Ovation writes fits its box over a full signature, and the fields scroll above Cancel and Send",
          arguments: [NSScroller.Style.overlay, .legacy], [CGFloat(1), 2])
    func theLongestMessageFitsItsBoxOverAFullSignature(beside scrollBars: NSScroller.Style,
                                                       pixelsToAPoint: CGFloat) async throws {
        let review = try await Self.review(signature: HostedSignatures.loadsALongOne)
        review.message = try #require(try SampleClientMessages.all().max {
            ReviewMessage.height(of: $0.message, acrossEditor: 326) < ReviewMessage.height(of: $1.message, acrossEditor: 326)
        }).message
        let fields = try Self.scrolled(review, beside: scrollBars, pixelsToAPoint: pixelsToAPoint) {
            $0.whole > $0.shown && $0.message.whole <= $0.message.shown + 0.5
        }
        #expect(fields.message.whole <= fields.message.shown + 0.5,
                "the message is \(fields.message.whole) tall in a box showing \(fields.message.shown)")
        #expect(fields.whole > fields.shown, "the fields are \(fields.whole) tall in \(fields.shown), so something was squeezed")
        #expect(try Self.buttons(in: Self.sheet(review).foot) == ["Cancel", "Send"])
        let drawn = try Picture(Self.sheet(review), size: Self.smallest, scrollBars: scrollBars)
        let foot = Self.smallest.height - 28
        #expect(try Self.near(OvationPalette.accent,
                              drawn.at(Self.smallest.width - Self.sheetEdge - ReviewFoot.inset - 8, foot)), "Send is not drawn")
        #expect(try Self.near(OvationPalette.chrome, drawn.at(400, foot)), "the fields run over the foot")
    }

    @Test("a line typed at the end of a long message is in view, above the foot, under both bands, however many are copied",
          arguments: [0, 2, 12], [NSScroller.Style.overlay, .legacy])
    func typingALongMessageStaysInView(copied: Int, beside scrollBars: NSScroller.Style) async throws {
        let review = try await Self.review(redirected: true, dueToday: true)
        for person in 0..<copied {
            review.copyTo.addSomeone()
            review.copyTo.type("person\(person)@example.com")
            review.finishCopyingTo()
        }
        review.message += String(repeating: "\nOne more line", count: 30)
        let typed = try Self.scrolled(review, beside: scrollBars, doing: { message in
            message.window?.makeFirstResponder(message)
            message.setSelectedRange(NSRange(location: (message.string as NSString).length, length: 0))
            message.insertText("s", replacementRange: message.selectedRange())
        }, until: {
            $0.message.whole > $0.message.shown && $0.lastLine.lowerBound >= 0 && $0.lastLine.upperBound <= $0.shown
        })
        #expect(review.message.hasSuffix("lines"))
        #expect(typed.message.whole > typed.message.shown)
        #expect(typed.lastLine.lowerBound >= 0 && typed.lastLine.upperBound <= typed.shown,
                "the line being typed is at \(typed.lastLine) in \(typed.shown)")
    }

    private static func messageBox(of review: InvoiceReview, width: CGFloat,
                                   pixelsToAPoint: CGFloat) throws -> (whole: CGFloat, shown: CGFloat) {
        let field = NSHostingView(rootView: FillsOrScrolls { ReviewMessageField(review: review) })
        field.frame = NSRect(x: 0, y: 0, width: width, height: 60)
        let window = HostedWindow(contentRect: field.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.pixelsToAPoint = pixelsToAPoint
        window.contentView = field
        HostedWindows.offscreen(window)
        defer { window.close() }
        window.layoutIfNeeded()
        func texts(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(texts)
        }
        layOut { texts(field).contains { $0.isEditable } }
        let message = try #require(texts(field).first { $0.isEditable })
        let box = try #require(message.enclosingScrollView)
        layOut {
            let words = wordsHeight(in: message) ?? .infinity
            return words > ReviewMessage.smallestMessage && words <= box.contentSize.height + 0.5
        }
        return (try #require(wordsHeight(in: message), "the message's words cannot be measured"), box.contentSize.height)
    }

    @Test("a message is shown to its last line however narrow a scroll bar beside the fields leaves it, on a display of either sharpness",
          arguments: [356, 341, 300], [CGFloat(1), 2])
    func aMessageIsMeasuredAtItsOwnWidth(width: CGFloat, pixelsToAPoint: CGFloat) async throws {
        let review = try await Self.review()
        review.message = String(repeating: "Thank you for having me at the hall. ", count: 7)
        let message = try Self.messageBox(of: review, width: width, pixelsToAPoint: pixelsToAPoint)
        #expect(message.whole > ReviewMessage.smallestMessage, "the message is too short to be cut")
        #expect(message.whole <= message.shown + 0.5, "the message is \(message.whole) tall in a box showing \(message.shown)")
    }

    private final class Around: NSScrollView {
        final class Page: NSView { override var isFlipped: Bool { true } }
        var turns = 0
        override func scrollWheel(with event: NSEvent) { turns += 1 }
    }

    private static func turnsPassedOn(over review: InvoiceReview, fits: Bool,
                                      beside scrollBars: NSScroller.Style) throws -> Int {
        let field = NSHostingView(rootView: ReviewMessageField(review: review))
        field.frame = NSRect(x: 0, y: 0, width: 356, height: 300)
        let around = Around(frame: field.frame)
        let page = Around.Page(frame: NSRect(x: 0, y: 0, width: 356, height: 900))
        page.addSubview(field)
        around.documentView = page
        let window = HostedWindow(contentRect: field.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = around
        HostedWindows.offscreen(window)
        defer { window.close() }
        window.layoutIfNeeded()
        try window.show(scrollBars)
        func texts(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(texts)
        }
        layOut { texts(field).contains { $0.isEditable } }
        let message = try #require(texts(field).first { $0.isEditable })
        let box = try #require(message.enclosingScrollView)
        layOut { message.frame.height > 0 && ((wordsHeight(in: message) ?? .infinity) <= box.contentSize.height + 0.5) == fits }
        let turn = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                        wheel1: -20, wheel2: 0, wheel3: 0))
        message.scrollWheel(with: try #require(NSEvent(cgEvent: turn)))
        return around.turns
    }

    @Test("a scroll over a message that fits its box goes to the fields around it, and one over a longer message is the message's own",
          arguments: [0, 30], [NSScroller.Style.overlay, .legacy])
    func aScrollOverTheMessage(added: Int, beside scrollBars: NSScroller.Style) async throws {
        let review = try await Self.review()
        review.message += String(repeating: "\nOne more line", count: added)
        let passedOn = try Self.turnsPassedOn(over: review, fits: added == 0, beside: scrollBars)
        #expect(passedOn == (added == 0 ? 1 : 0), "the fields heard \(passedOn) turns")
    }

    @Test("both bands, an empty message and a long signature scroll the fields under a foot that stays, never squeezing the message",
          arguments: [NSScroller.Style.overlay, .legacy])
    func aCrowdedReviewScrollsItsFields(beside scrollBars: NSScroller.Style) async throws {
        let review = try await Self.review(redirected: true, dueToday: true, signature: HostedSignatures.loadsALongOne)
        review.message = ""
        let fields = try Self.scrolled(review, beside: scrollBars) { $0.whole > $0.shown }
        #expect(fields.whole > fields.shown, "the fields are \(fields.whole) tall in \(fields.shown), so something was squeezed")
        let roundItsText = OvationType.body.line - OvationType.body.ownLine
        #expect(fields.message.shown + roundItsText >= ReviewMessage.smallestMessage - 1,
                "the message's box is \(fields.message.shown + roundItsText) tall")
    }

    @Test("fields that run on under the foot fade out at its edge, and fields that all fit do not",
          arguments: [CGFloat(400), 100])
    func fieldsThatRunOnFadeOut(tall: CGFloat) throws {
        let size = CGSize(width: 100, height: 100)
        let host = NSHostingView(rootView: FillsOrScrolls { Color.black.frame(height: tall) }
            .frame(width: size.width, height: size.height).background(OvationPalette.background))
        let window = HostedWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                                  backing: .buffered, defer: false)
        window.contentView = host
        HostedWindows.offscreen(window)
        defer { window.close() }
        func isBlack(at y: CGFloat) throws -> Bool {
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / size.width
            let color = try #require(bitmap.colorAt(x: Int(50 * scale), y: Int(y * scale)))
            return max(color.redComponent, color.greenComponent, color.blueComponent) < 0.01
        }
        let fitsWhole = tall <= size.height
        try Self.layOut { try isBlack(at: 40) && isBlack(at: 98) == fitsWhole }
        #expect(try isBlack(at: 40), "the fields are not drawn, so nothing below was measured")
        #expect(try isBlack(at: 98) == fitsWhole, "the fields' last points are \(fitsWhole ? "faded" : "not faded")")
    }

    // MARK: what the sheet becomes

    @Test("a send's outcome takes the sheet over: no foot, no Cancel, and only the way onward its state always had")
    func theOutcomeTakesTheSheet() async throws {
        let review = try await Self.review()
        for (state, ways) in [
            (ReviewSendState.working(since: Self.day), []),
            (.sent(at: Self.day, to: ["booker@example.com"], copied: []), ["Done"]),
            (.refused("Gmail refused it."), ["Close", "Try again"]),
            (.couldNotTell("Gmail did not answer."), ["Mark unsent", "Close"]),
            (.notSentNotRecorded("Nothing was sent."), ["Mark unsent", "Close"]),
        ] {
            review.state = state
            let words = try Self.buttons(in: Self.sheet(review))
            #expect(words == ways, "\(state) offers \(words)")
            #expect(throws: (any Error).self, "\(state) still draws the foot") {
                try Self.sheet(review).inspect().find(ReviewFoot.self)
            }
        }
    }

    @Test("an outcome's sheet is the design's height for it: 237 while sending, 307 once refused in two lines")
    func theOutcomeIsAsTallAsTheDesigns() async throws {
        let review = try await Self.review()
        func height() -> CGFloat {
            NSHostingController(rootView: Self.sheet(review)).sizeThatFits(in: ReviewSheet.size).height
        }
        #expect(height() == ReviewSheet.size.height, "a ready review does not fill its sheet")
        review.state = .working(since: Self.day)
        #expect(abs(height() - 237.4) <= 1.5, "a send in progress is \(height()) tall")
        review.state = .refused("Gmail refused it after 3 seconds. Nothing was sent, and this is still a draft.")
        #expect(abs(height() - 306.6) <= 1.5, "a refused send is \(height()) tall")
    }

    @Test("the due date warning stands while the review is ready and goes once the send has started or ended, and the test address warning stays")
    func theDueDateWarningGoesWithTheReview() async throws {
        let review = try await Self.review(redirected: true, dueToday: true)
        let due = try #require(review.presenter.dueDateWarning)
        let redirected = try #require(review.destinationWarning)
        func says(_ words: String) throws -> Bool {
            (try? Self.sheet(review).inspect().find(text: words)) != nil
        }
        #expect(try says(due) && says(redirected))
        for state in [ReviewSendState.working(since: Self.day), .sent(at: Self.day, to: ["booker@example.com"], copied: []),
                      .refused("Gmail refused it."), .notSentNotRecorded("Nothing was sent."),
                      .couldNotTell("Gmail did not answer.")] {
            review.state = state
            #expect(try !says(due), "\(state) still warns about the due date")
            #expect(try says(redirected), "\(state) no longer says where the email goes")
        }
    }

    private static func outcomeWords(_ review: InvoiceReview) throws -> (place: NSRect, whole: CGFloat) {
        let view = NSHostingView(rootView: sheet(review).frame(width: smallest.width, height: smallest.height))
        let window = HostedWindow(contentRect: NSRect(origin: .zero, size: smallest), styleMask: [.titled],
                                  backing: .buffered, defer: false)
        window.contentView = view
        HostedWindows.offscreen(window)
        defer { window.close() }
        window.layoutIfNeeded()
        func scrolls(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
        }
        layOut { !scrolls(view).isEmpty }
        let words = try #require(scrolls(view).first, "the words do not scroll")
        let page = try #require(words.documentView)
        layOut { page.frame.height > words.bounds.height }
        return (words.convert(words.bounds, to: view), page.frame.height)
    }

    private static let longAnswer = "Gmail refused it. "
        + (1...60).map { "\n  \"line \($0)\": \"an answer from Google that runs on\"" }.joined()

    @Test("an outcome longer than the window scrolls its words under a heading and buttons that stay",
          arguments: ["refused", "could not tell", "sent and not recorded"])
    func aLongOutcomeKeepsItsButtons(outcome: String) async throws {
        let review = try await Self.review()
        review.state = switch outcome {
        case "refused": .refused(Self.longAnswer)
        case "could not tell": .couldNotTell(Self.longAnswer)
        default: .sent(at: Self.day, to: ["booker@example.com"], copied: [], notRecorded: Self.longAnswer)
        }
        let host = NSHostingController(rootView: Self.sheet(review))
        #expect(host.sizeThatFits(in: Self.smallest).height <= Self.smallest.height)
        #expect(host.sizeThatFits(in: CGSize(width: 900, height: 2_000)).height <= ReviewSheet.size.height,
                "a tall window lets the sheet grow past the height it is drawn for")

        let words = try Self.outcomeWords(review)
        #expect(words.whole > words.place.height)
        #expect(words.place.minY >= 54 + 30 && words.place.maxY <= Self.smallest.height - 54 - 30,
                "the words stand at \(words.place), over the heading or the buttons")
    }

    @Test("a send that did not go is headed in the design's red, and one that went in its ink")
    func aRefusalIsRed() async throws {
        let review = try await Self.review()
        func heading(_ words: String) throws -> Color {
            try Self.sheet(review).inspect().find(text: words).foregroundStyleShapeStyle(Color.self)
        }
        review.state = .refused("Gmail refused it.")
        #expect(try heading("Not sent") == OvationPalette.refusal)
        review.state = .sent(at: Self.day, to: ["booker@example.com"], copied: [])
        #expect(try heading(review.sentHeading) == OvationPalette.ink)
    }

    @Test("a send that stopped and could not be put back is headed Not sent in the refusal's red, with the way out its kind has",
          arguments: [false, true])
    func notSentAndNotRecorded(correction: Bool) async throws {
        let made = try await Self.review()
        let review = correction ? Self.correction(over: made) : made
        let sentence = "Nothing was sent. Ovation could not record that."
        review.state = .notSentNotRecorded(sentence)
        let sheet = Self.sheet(review)

        #expect(try sheet.inspect().find(text: "Not sent").foregroundStyleShapeStyle(Color.self) == OvationPalette.refusal)
        #expect(throws: (any Error).self) { try sheet.inspect().find(text: "Could not tell whether it went") }
        #expect(throws: Never.self) { try sheet.inspect().find(text: sentence) }
        #expect(try Self.buttons(in: sheet) == (correction ? ["Close"] : ["Mark unsent", "Close"]))

        review.state = .couldNotTell("Gmail did not answer.")
        #expect(throws: Never.self) { try Self.sheet(review).inspect().find(text: "Could not tell whether it went") }
    }

    private static func correction(over made: InvoiceReview) -> InvoiceReview {
        let day = day
        return InvoiceReview(
            invoiceID: made.invoiceID, number: made.number, numberTakenHere: nil, presenter: made.presenter,
            subject: made.subject, message: made.message, destinationWarning: nil, goingTo: made.goingTo,
            send: { _ in }, settle: { _ in nil }, loadSignature: HostedSignatures.loads,
            clock: { day }, everySecond: InvoiceReview.everyRealSecond,
            correcting: .init(
                charges: InvoiceCharges(kind: .photography, invoiceDate: nil, dueDate: nil,
                                        hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, taxStatus: nil,
                                        discount: nil, referralCredit: nil, shoots: [], lines: []),
                correctedOn: BusinessDate.stamping(day)))
    }
}
