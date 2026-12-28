import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CopyToRowTests {

    private static let first = "bookkeeper@cedarhillyo.example"
    private static let second = "treasurer@cedarhillyo.example"
    private static let unreadable = "treasurer@cedarhillyo"
    private static let size = CGSize(width: ReviewSheet.size.width, height: ReviewSheet.smallestHeight)
    private static let returnKey: (code: UInt16, types: String) = (36, "\r")
    private static let tabKey: (code: UInt16, types: String) = (48, "\t")

    private final class Pressed { var copied: [[String]] = [] }

    @MainActor
    private struct Hosted {
        let review: InvoiceReview
        let window: NSWindow
        let pressed: Pressed

        var field: NSTextField? { Self.field(in: window.contentView) }

        private static func field(in view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { field(in: $0) }.first
        }

        func box() async throws -> NSRect {
            let field = try await opened()
            return field.convert(field.bounds, to: nil)
        }

        func opened() async throws -> NSTextField {
            #expect(await RealKey.eventually { field.map { $0.currentEditor() != nil } == true },
                    "the field did not open with the keyboard in it")
            let shown = try #require(field)
            let box = shown.convert(shown.bounds, to: nil)
            #expect(try await RealKey.eventually { try isDrawn(OvationPalette.accent, leftOf: box) },
                    "the row never drew the keyboard as in its field, so a Tab sent now can leave it open")
            return shown
        }

        func type(_ text: String) async throws {
            review.copyTo.addSomeone()
            _ = try await opened()
            try RealKey.type(text, in: window)
            #expect(await RealKey.eventually { review.copyTo.typed == text })
        }

        func press(_ key: (code: UInt16, types: String)) {
            _ = RealKey.press(keyCode: key.code, characters: key.types, in: window)
        }

        func clickSend() throws {
            try RealClick.click(at: NSPoint(x: CopyToRowTests.size.width - 48, y: 28), in: window)
        }

        func isDrawn(_ color: Color, leftOf field: NSRect) throws -> Bool {
            let view = try #require(window.contentView)
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / view.bounds.width
            let wanted = try #require(NSColor(color).usingColorSpace(.sRGB))
            let row = Int((view.bounds.height - field.midY) * scale)
            return stride(from: Int((field.minX - 20) * scale), to: Int((field.minX - 2) * scale), by: 1).contains { x in
                guard let drawn = picture.colorAt(x: x, y: row) else { return false }
                return abs(drawn.redComponent - wanted.redComponent) < 0.04
                    && abs(drawn.greenComponent - wanted.greenComponent) < 0.04
                    && abs(drawn.blueComponent - wanted.blueComponent) < 0.04
            }
        }

        func settle() async { for _ in 0..<30 { try? await Task.sleep(nanoseconds: 10_000_000) } }
    }

    private static func review(redirected: Bool = false) async throws -> InvoiceReview {
        try await ReviewSheetShotTests.review(redirected: redirected, dueToday: false,
                                              day: Date(timeIntervalSince1970: 1_790_000_000))
    }

    private static func hosted() async throws -> Hosted {
        let made = try await review()
        let pressed = Pressed()
        let review = InvoiceReview(
            invoiceID: made.invoiceID, number: made.number, numberTakenHere: nil, presenter: made.presenter,
            subject: made.subject, message: made.message, destinationWarning: nil, goingTo: made.goingTo,
            send: { [made] sent in
                withExtendedLifetime(made) { pressed.copied.append(sent.copyTo.copied) }
            },
            settle: { _ in nil },
            loadSignature: HostedSignatures.loads, clock: { .now }, everySecond: InvoiceReview.everyRealSecond)
        await review.signatureSettled()
        let window = RealClick.host(ReviewSheet(presenter: review.presenter, review: review, close: {}), size: size)
        return Hosted(review: review, window: window, pressed: pressed)
    }

    private static func sheet(_ review: InvoiceReview) -> ReviewSheet {
        ReviewSheet(presenter: review.presenter, review: review, close: {})
    }

    private static func said(by view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func copy(_ addresses: [String], on review: InvoiceReview) {
        for address in addresses {
            review.copyTo.addSomeone()
            review.copyTo.type(address)
            review.copyTo.finish(goingTo: review.goingTo)
        }
    }

    @Test("Copy to stands between Going to and Subject and opens with Add someone alone")
    func itStandsBetweenGoingToAndSubject() async throws {
        let said = try Self.said(by: Self.sheet(try await Self.review()))
        let labels = said.filter { ["Going to", "Copy to", "Subject", "Message"].contains($0) }
        #expect(labels == ["Going to", "Copy to", "Subject", "Message"])
        let row = try #require(said.firstIndex(of: "Copy to"))
        #expect(Array(said[row...].dropFirst().prefix(2)) == ["Add someone", "Subject"])
    }

    @Test("each address copied is listed with a Remove named for it, and Add someone stands under them")
    func theListIsDrawnWithRemove() async throws {
        let review = try await Self.review()
        Self.copy([Self.first, Self.second], on: review)
        let sheet = Self.sheet(review)
        let said = try Self.said(by: sheet)
        let row = try #require(said.firstIndex(of: "Copy to"))
        #expect(Array(said[row...].prefix(5)) == ["Copy to", Self.first, "Remove", Self.second, "Remove"])
        let subject = try #require(said.firstIndex(of: "Subject"))
        #expect(said[row..<subject].last == "Add someone")

        let named = Set(try sheet.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.accessibilityLabel().string() })
        #expect(named == ["Remove \(Self.first)", "Remove \(Self.second)"])
        try sheet.inspect().find(ViewType.Button.self) {
            (try? $0.accessibilityLabel().string()) == "Remove \(Self.first)"
        }.tap()
        #expect(review.copyTo.copied == [Self.second])
    }

    @Test("a copied address wider than its row is shown whole, on as many lines as it needs")
    func aLongAddressIsShownWhole() async throws {
        func height(copying address: String) async throws -> CGFloat {
            let review = try await Self.review()
            Self.copy([address], on: review)
            #expect(review.copyTo.copied == [address])
            return NSHostingController(rootView: CopyToRow(review: review).frame(width: ReviewSheet.fieldWidth))
                .sizeThatFits(in: CGSize(width: ReviewSheet.fieldWidth, height: 2_000)).height
        }
        let long = "accounts.payable.and.receivable.for.the.whole.season@" + String(repeating: "cedarhillyouthorchestra.", count: 3) + "example"
        let font = try #require(OvationType.figureDetail.resolved())
        let lines = ((long as NSString).size(withAttributes: [.font: font]).width / ReviewSheet.fieldWidth).rounded(.up)
        #expect(lines >= 3)
        let grown = try await height(copying: long) - height(copying: Self.first)
        #expect(grown >= (lines - 1) * OvationType.figureDetail.line - 4,
                "the row grew \(grown) points for an address of at least \(lines) lines")
    }

    @Test("an open field takes the place of Add someone and is named Copy to")
    func theFieldTakesThePlaceOfAddSomeone() async throws {
        let review = try await Self.review()
        Self.copy([Self.first], on: review)
        review.copyTo.addSomeone()
        let sheet = Self.sheet(review)
        #expect(try !Self.said(by: sheet).contains("Add someone"))
        #expect(try sheet.inspect().find(ViewType.TextField.self).accessibilityLabel().string() == "Copy to")
    }

    @Test("an address that cannot be read stays in its field with the reason under it, and Send is off until it is cleared")
    func anUnreadableAddressTurnsSendOff() async throws {
        let review = try await Self.review()
        Self.copy([Self.unreadable], on: review)
        let sheet = Self.sheet(review)
        #expect(try sheet.inspect().find(ViewType.TextField.self).input() == Self.unreadable)
        #expect(try Self.said(by: sheet)
            .contains("This is not an email address. Nothing is sent until it is fixed or cleared."))
        let send = try sheet.inspect().find(button: "Send")
        #expect(send.isDisabled())
        #expect(try send.help().string() == CopyTo.notAnAddress)

        review.copyTo.type("")
        #expect(try !Self.said(by: Self.sheet(review)).contains(CopyTo.notAnAddress))
        #expect(try !Self.sheet(review).inspect().find(button: "Send").isDisabled())
    }

    @Test("the sheet that takes over once an email has gone names who was copied, recorded or not",
          arguments: [nil, "The disk is full."])
    func theSentSheetNamesWhoWasCopied(notRecorded: String?) async throws {
        let review = try await Self.review()
        review.state = .sent(at: Date(timeIntervalSince1970: 1_790_000_000), to: review.goingTo,
                             copied: [Self.first, Self.second], notRecorded: notRecorded)
        let said = try Self.said(by: Self.sheet(review))
        #expect(said.contains { $0.contains("copied to \(Self.first), \(Self.second)") }, "the sheet says \(said)")
        #expect(notRecorded.map(said.contains) ?? true)
    }

    @Test("the open field wears a ring while the keyboard is in it, and a red edge once its address cannot be read")
    func theFieldShowsItsStates() async throws {
        let hosted = try await Self.hosted()
        try await hosted.type(Self.unreadable)
        let field = try await hosted.box()
        #expect(try hosted.isDrawn(OvationPalette.accent, leftOf: field), "no ring is drawn with the keyboard in the field")
        #expect(try !hosted.isDrawn(OvationPalette.refusalRule, leftOf: field), "the edge is red before anything was refused")

        hosted.press(Self.tabKey)
        #expect(await RealKey.eventually { hosted.review.copyTo.isWaiting })
        await hosted.settle()

        #expect(try !hosted.isDrawn(OvationPalette.accent, leftOf: field), "the ring stayed once the keyboard had left")
        #expect(try hosted.isDrawn(OvationPalette.refusalRule, leftOf: field), "the edge of a refused address is not red")
    }

    @Test("a test send says under the list that nobody copied gets it")
    func atestSendSaysNobodyCopiedGetsIt() async throws {
        let review = try await Self.review(redirected: true)
        let sentence = "Nobody copied here gets this email while sends go to your test address."
        #expect(try !Self.said(by: Self.sheet(review)).contains(sentence))
        Self.copy([Self.first], on: review)
        #expect(try Self.said(by: Self.sheet(review)).contains(sentence))
    }

    @Test("forty copied addresses scroll in a box of their own and leave the message its room")
    func alongListKeepsItsOwnBox() async throws {
        let review = try await Self.review()
        func field(copying count: Int) -> CGFloat {
            Self.copy((0..<count).map { "person\($0)@cedarhillyo.example" }, on: review)
            return FixedSurfaceHeightTests.height(of: CopyToRow(review: review), width: ReviewSheet.fieldWidth)
        }
        let none = field(copying: 0)
        let one = field(copying: 1)
        let forty = field(copying: 40)
        #expect(none > 0)
        #expect(one > none)
        #expect(forty <= one + ReviewAddresses<EmptyView>.room(line: CopyToRow.line, apart: CopyToRow.below), "forty addresses made the row \(forty) tall")
        #expect(throws: Never.self) {
            try CopyToRow(review: review).inspect().find(ViewType.ViewThatFits.self)
                .find(ViewType.ScrollView.self).find(text: "person39@cedarhillyo.example")
        }
    }

    @Test("a real click on Add someone opens a field with the keyboard in it, and one on Remove takes the address off",
          arguments: [NSScroller.Style.overlay, .legacy])
    func realClicksOpenAndRemove(beside scrollBars: NSScroller.Style) async throws {
        let hosted = try await Self.hosted()
        try hosted.window.show(scrollBars)
        hosted.review.copyTo.addSomeone()
        let box = try await hosted.box()
        hosted.review.copyTo.finish(goingTo: [])
        #expect(await RealKey.eventually { hosted.field == nil })

        try RealClick.click(at: NSPoint(x: box.minX + 20, y: box.maxY - 6), in: hosted.window)
        _ = try await hosted.opened()

        hosted.review.copyTo.type(Self.first)
        hosted.review.copyTo.finish(goingTo: [])
        await hosted.settle()
        let removeEnds = ReviewSheet.size.width - 1 - ReviewSheet.railInset - scrollBars.room
        try RealClick.click(at: NSPoint(x: removeEnds - 12, y: box.maxY - 6), in: hosted.window)
        #expect(await RealKey.eventually { hosted.review.copyTo.copied.isEmpty }, "\(RealClick.said)")
        #expect(hosted.pressed.copied.isEmpty)
    }

    @Test("a real Return in the field adds the address and never presses Send, and with no field open it does")
    func areturnAddsAndNeverSends() async throws {
        let hosted = try await Self.hosted()
        try await hosted.type(Self.first)

        hosted.press(Self.returnKey)

        #expect(await RealKey.eventually { hosted.review.copyTo.copied == [Self.first] })
        await hosted.settle()
        #expect(hosted.pressed.copied.isEmpty, "Return in the address field sent the email")
        #expect(hosted.field == nil)

        hosted.press(Self.returnKey)
        #expect(await RealKey.eventually { hosted.pressed.copied == [[Self.first]] },
                "Return with no field open did not press Send, so the check above proves nothing")
    }

    @Test("a real Return on what cannot be read, or on nothing, does not press Send either",
          arguments: ["", "treasurer@cedarhillyo"])
    func areturnThatAddsNothingNeverSends(typed: String) async throws {
        let hosted = try await Self.hosted()
        try await hosted.type(typed)

        hosted.press(Self.returnKey)
        #expect(await RealKey.eventually { hosted.review.copyTo.isWaiting || hosted.review.copyTo.typed == nil },
                "Return never reached the field, so the checks below prove nothing")
        await hosted.settle()

        #expect(hosted.pressed.copied.isEmpty)
        #expect(hosted.review.copyTo.copied.isEmpty)
        #expect(hosted.review.copyTo.typed == (typed.isEmpty ? nil : typed))
    }

    @Test("a Return held down adds the address and does not go on to press Send")
    func aheldReturnNeverSends() async throws {
        let hosted = try await Self.hosted()
        try await hosted.type(Self.first)

        hosted.press(Self.returnKey)
        #expect(await RealKey.eventually { hosted.field == nil })
        try RealKey.hold(keyCode: Self.returnKey.code, characters: Self.returnKey.types, times: 5, in: hosted.window)
        await hosted.settle()

        #expect(hosted.pressed.copied.isEmpty, "a held Return sent the email")

        hosted.press(Self.returnKey)
        #expect(await RealKey.eventually { hosted.pressed.copied == [[Self.first]] },
                "a fresh Return did not press Send either, so the check above proves nothing")
    }

    @Test("leaving the field with a real Tab adds the address, and leaving it empty brings Add someone back")
    func leavingTheFieldAddsIt() async throws {
        let hosted = try await Self.hosted()
        try await hosted.type(Self.first)
        hosted.press(Self.tabKey)
        #expect(await RealKey.eventually { hosted.review.copyTo.copied == [Self.first] })
        #expect(await RealKey.eventually { hosted.field == nil })

        try await hosted.type("")
        hosted.press(Self.tabKey)
        #expect(await RealKey.eventually { hosted.review.copyTo.typed == nil })
        #expect(hosted.review.copyTo.copied == [Self.first])
        #expect(hosted.pressed.copied.isEmpty)
    }

    @Test("a real click on Send with an address still in its field sends to it as well")
    func aclickOnSendTakesTheAddressInTheField() async throws {
        let hosted = try await Self.hosted()
        Self.copy([Self.first], on: hosted.review)
        try await hosted.type(Self.second)

        try hosted.clickSend()

        #expect(await RealKey.eventually { hosted.pressed.copied == [[Self.first, Self.second]] },
                "sent to \(hosted.pressed.copied). \(RealClick.said)")
    }

    @Test("a real click on Send with an address that cannot be read in the field sends nothing and says why")
    func aclickOnSendStopsAtAnUnreadableAddress() async throws {
        let hosted = try await Self.hosted()
        try await hosted.type(Self.unreadable)

        try hosted.clickSend()

        #expect(await RealKey.eventually { hosted.review.whySendIsWaiting == CopyTo.notAnAddress })
        await hosted.settle()
        #expect(hosted.pressed.copied.isEmpty)
        #expect(hosted.field?.stringValue == Self.unreadable)
    }
}
