import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#318, PR B. The half of the review sheet that model level tests cannot
/// see: what is actually on it.
///
/// The precedent is the one RootViewTests names (postroll#846, #855): several
/// presenters shared one surface and every model level test passed while one
/// heading sat over another's buttons. These render the real sheet and read it.
///
/// THE WORDS COME FROM THE SETTLED DESIGN, `docs/design/review-send.html`, which is
/// the record of what Dan approved on 2026-09-09 (PRD 52): the title "Review and
/// send", the subtitle naming the invoice and client, "Press the page to read it at
/// full size" above the page, "Going to" over the recipients, and "not <address>,
/// who booked it" where somebody was passed over.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ReviewSheetViewTests {

    @Test("the sheet carries the title and names the invoice it is about")
    func thesheetNamesWhatItIsShowing() throws {
        let sheet = try Self.sheet()

        #expect(throws: Never.self) { try sheet.inspect().find(text: "Review and send") }
        #expect(throws: Never.self) { try sheet.inspect().find(text: "Invoice 1123, A Client") }
    }

    @Test("the way to open the page is on the sheet at rest, above the page")
    func thewayToOpenThePageIsVisibleAtRest() throws {
        let sheet = try Self.sheet()

        #expect(throws: Never.self) {
            try sheet.inspect().find(button: "Press the page to read it at full size")
        }
    }

    @Test("pressing it opens the page, and the sheet under it goes on saying the same thing")
    func pressingItOpensThePage() throws {
        let (sheet, presenter) = try Self.sheetAndPresenter()

        try sheet.inspect().find(button: "Press the page to read it at full size").tap()

        #expect(try presenter.openedPage == presenter.renderedBytes())
        #expect(throws: Never.self) {
            try sheet.inspect().find(button: "Press the page to read it at full size")
        }
    }

    @Test("the recipients are stated under Going to")
    func therecipientsAreStated() throws {
        let sheet = try Self.sheet(mainAddress: "booker@example.com")

        #expect(throws: Never.self) { try sheet.inspect().find(text: "Going to") }
        #expect(throws: Never.self) { try sheet.inspect().find(text: "booker@example.com") }
    }

    @Test("and nothing says why, because going to whoever booked it is the default")
    func theordinaryCaseExplainsNothing() throws {
        let sheet = try Self.sheet(mainAddress: "booker@example.com")

        #expect(throws: (any Error).self) {
            try sheet.inspect().find(ViewType.Text.self, where: {
                try $0.string().contains("who booked it")
            })
        }
    }

    @Test("a genuine override names who was passed over, in the design's words")
    func anoverrideNamesWhoWasPassedOver() throws {
        let sheet = try Self.sheet(mainAddress: "booker@example.com",
                                   overrideAddress: "accounts@example.com")

        #expect(throws: Never.self) { try sheet.inspect().find(text: "accounts@example.com") }
        #expect(throws: Never.self) {
            try sheet.inspect().find(text: "not booker@example.com, who booked it")
        }
    }

    @Test("a client with nowhere to send says so, rather than drawing an empty list")
    func nowhereToSendIsStated() throws {
        let sheet = try Self.sheet(mainAddress: "not an address")

        #expect(throws: Never.self) {
            try sheet.inspect().find(text: "This client has no address to send to, so nothing can go out.")
        }
    }

    @Test("a due date already past is a band across the sheet, under the title")
    func theDueDateBandIsDrawn() throws {
        let presenter = try ReviewSampleWorld.presenter(
            dueDate: .stamping(Date(timeIntervalSince1970: 1_789_000_000)),
            now: { Date(timeIntervalSince1970: 1_789_000_000 + 7 * 24 * 60 * 60) })
        let sheet = ReviewSheet(presenter: presenter, close: {})

        let said = try #require(presenter.dueDateWarning)
        #expect(said.contains("7 days past"))
        #expect(throws: Never.self) { try sheet.inspect().find(text: said) }
    }

    @Test("and an ordinary due date draws no band at all")
    func noBandOnAnOrdinaryInvoice() throws {
        let presenter = try ReviewSampleWorld.presenter(
            dueDate: .stamping(Date(timeIntervalSince1970: 1_789_000_000)),
            now: { Date(timeIntervalSince1970: 1_789_000_000 - 30 * 24 * 60 * 60) })
        let sheet = ReviewSheet(presenter: presenter, close: {})

        #expect(presenter.dueDateWarning == nil)
        #expect(throws: (any Error).self) {
            try sheet.inspect().find(ViewType.Text.self, where: {
                try $0.string().contains("due date")
            })
        }
    }

    @Test("the page carries an accessible name, so it is not an unnamed rectangle")
    func thepageIsNamed() throws {
        let sheet = try Self.sheet()

        #expect(throws: Never.self) {
            try sheet.inspect().find(viewWithAccessibilityLabel: "The invoice that ships, as it will be sent")
        }
    }

    @Test("each warning band stands the design's room above and below its words", arguments: [true, false])
    func theBandsStandTheDesignsRoom(redirected: Bool) async throws {
        let drawn = try await Self.drawn(redirected: redirected, dueToday: !redirected)
        let said = try #require(redirected ? drawn.review.destinationWarning : drawn.review.presenter.dueDateWarning)
        let across = try #require(try drawn.marks(in: CGRect(x: 3, y: 40, width: 4, height: 100), by: 5).first, "no band was drawn")
        let ruleAbove: CGFloat = 1
        let ruleBelow: CGFloat = redirected ? 0 : 1
        let band = (across.lowerBound + ruleAbove)...(across.upperBound - ruleBelow)
        let inside = CGRect(x: 20, y: band.lowerBound, width: 380, height: band.upperBound - band.lowerBound)
        let ink = try #require(try drawn.marks(in: inside, by: 40).first { $0.upperBound - $0.lowerBound > 3 },
                               "the band says nothing")
        let words = try Self.box(of: said, in: redirected ? .action : .body, inkedAt: ink)

        let designs = try Self.designs(/\.rs-band\.warn \{ padding: (\d+)px 20px;/)
        #expect(abs(words.lowerBound - band.lowerBound - designs) <= 0.6,
                "\(words.lowerBound - band.lowerBound) points above the words, and the design's \(designs)")
        #expect(abs(band.upperBound - words.upperBound - designs) <= 0.6,
                "\(band.upperBound - words.upperBound) points below the words, and the design's \(designs)")
    }

    @Test("Going to starts the design's room under the head, and Send ends the design's room above the sheet's edge")
    func theRailStandsTheDesignsRoom() async throws {
        let drawn = try await Self.drawn(redirected: false, dueToday: false)
        let rail = try drawn.marks(from: 423, to: 600, by: 40, startingAt: 50)
        let head = try #require(try drawn.marks(in: CGRect(x: 423, y: 50, width: 177, height: 28), by: 5).first,
                                "no rule was drawn under the head")
        let label = try Self.box(of: "GOING TO", in: .label, inkedAt: try #require(rail.first))
        let above = try Self.designs(/\.rs-rail \{ padding: (\d+)px 20px;/)
            + Self.designs(/\.rs-field \{ padding: (\d+)px 0/)
        #expect(abs(label.lowerBound - head.upperBound - above) <= 0.6,
                "\(label.lowerBound - head.upperBound) points above Going to, and the design's \(above)")

        let floor = drawn.size.height - ReviewSheet.edge
        let foot = CGRect(x: 600, y: floor - 44, width: 180, height: 44)
        let send = try #require(try drawn.marks(in: foot, by: 5).last, "no Send was drawn")
        let below = try Self.designs(/\.rs-foot \{ [^}]*padding: (\d+)px 24px/)
        #expect(abs(floor - send.upperBound - below) <= 1,
                "\(floor - send.upperBound) points below Send, and the design's \(below)")
    }

    @Test("each field's label stands the design's room above what is under it: the recipients, Add someone, the subject and the message")
    func theLabelsStandTheDesignsRoom() async throws {
        let drawn = try await Self.drawn(redirected: false, dueToday: false)
        let rail = try drawn.marks(from: 423, to: 600, by: 40, startingAt: 60)
        try #require(rail.count >= 7, "the rail holds \(rail)")
        let underMessage = CGRect(x: 440, y: rail[6].upperBound.rounded(.up) + 1, width: 160, height: 12)
        let box = try #require(try drawn.marks(in: underMessage, by: 5).last, "no message box was drawn")
        let half: CGFloat = 0.5
        let address = try Self.box(of: "booker@example.com", in: .figureDetail, inkedAt: rail[1])
        let addSomeone = try Self.box(of: "Add someone", in: .detail, inkedAt: rail[3])
        let subject = try Self.box(of: drawn.review.subject, in: .row, inkedAt: rail[5])
        let designs = try Self.designs(/\.rs-lab \{ [^}]*margin-bottom: (\d+)px;/)
        for (words, mark, under) in [("Going to", rail[0], address.lowerBound),
                                     ("Copy to", rail[2], addSomeone.lowerBound - CopyToRow.aboveAddSomeone),
                                     ("Subject", rail[4], subject.lowerBound),
                                     ("Message", rail[6], box.lowerBound + half)] {
            let label = try Self.box(of: words.uppercased(), in: .label, inkedAt: mark)
            #expect(abs(under - label.upperBound - designs) <= 0.6,
                    "\(under - label.upperBound) points under \(words), and the design's \(designs)")
        }
    }

    // MARK: staging

    @MainActor
    private struct Drawn {
        let review: InvoiceReview
        let size = CGSize(width: ReviewSheet.size.width, height: ReviewSheet.smallestHeight)

        func marks(in region: CGRect, by levels: Int) throws -> [ClosedRange<CGFloat>] {
            try DesignLineTests.marks(in: region, of: ReviewSheet(presenter: review.presenter, review: review, close: {})
                                        .background(OvationPalette.background),
                                      size: size, by: levels)
        }

        func marks(from left: CGFloat, to right: CGFloat, by levels: Int,
                   startingAt top: CGFloat = 0) throws -> [ClosedRange<CGFloat>] {
            try marks(in: CGRect(x: left, y: top.rounded(.up), width: right - left, height: size.height - top.rounded(.up)),
                      by: levels)
        }
    }

    private static func drawn(redirected: Bool, dueToday: Bool) async throws -> Drawn {
        Drawn(review: try await ReviewSheetShotTests.review(redirected: redirected, dueToday: dueToday,
                                                            day: Date(timeIntervalSince1970: 1_790_000_000)))
    }

    private static func box(of words: String, in style: OvationType,
                            inkedAt ink: ClosedRange<CGFloat>) throws -> ClosedRange<CGFloat> {
        let size = CGSize(width: 400, height: 60)
        let alone = Text(words).typeFace(style).foregroundStyle(.black)
        let marks = try DesignLineTests.marks(
            in: CGRect(origin: .zero, size: size),
            of: alone.padding(.top, 20).frame(width: size.width, height: size.height, alignment: .topLeading),
            size: size, by: 40)
        let inked = try #require(marks.first, "\(words) drew nothing")
        let top = ink.lowerBound - (inked.lowerBound - 20)
        return top...(top + DesignLineTests.height(alone))
    }

    private static func designs(_ rule: Regex<(Substring, Substring)>) throws -> CGFloat {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: repository.appending(path: "docs/design/settled/review-signature.html"),
                              encoding: .utf8)
        let found = try #require(page.firstMatch(of: rule), "the settled design no longer draws this")
        return CGFloat(try #require(Double(found.output.1)))
    }

    private static func sheet(mainAddress: String = "booker@example.com",
                              overrideAddress: String? = nil) throws -> ReviewSheet {
        try sheetAndPresenter(mainAddress: mainAddress, overrideAddress: overrideAddress).0
    }

    private static func sheetAndPresenter(
        mainAddress: String = "booker@example.com", overrideAddress: String? = nil
    ) throws -> (ReviewSheet, ReviewSheetPresenter) {
        let presenter = try ReviewSampleWorld.presenter(mainAddress: mainAddress,
                                                        overrideAddress: overrideAddress,
                                                        now: { Date(timeIntervalSince1970: 1_789_000_000) })
        return (ReviewSheet(presenter: presenter, close: {}), presenter)
    }
}
