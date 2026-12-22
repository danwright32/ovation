// ovation#1059 and ovation#1102. The built side of the invoice nothing due design
// score, against docs/design/settled/invoice-nothing-due.html:
//
//     bash scripts/design-score.sh invoice-nothing-due
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice page, and a SwiftUI
// snapshot can only draw a picture's chrome. So InvoiceNothingDue/chrome-picture.mjs
// draws the settled file's own frame with the amount due box emptied, and writes that
// picture and the box it measured into InvoiceNothingDue/built.json, which is the spec
// f1 is framed by. Frame f2, a total below zero, is drawn in a page of its own with the
// money block emptied, written as below-chrome.png and built-below.json. Each frame's
// chrome is named in InvoiceNothingDue/settled.json, the round's own spec.
//
// WHAT IS DRAWN IN THE SLOT IS THE APP'S OWN PAGE: the PDF InvoicePDF writes for an
// invoice whose referral credit takes it to nothing, or below it for f2, rasterized at the design's width, with the
// slot's part of it cut out and put where the design's box was. Nothing is redrawn in
// SwiftUI, so the score compares the file the client receives.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so the
// picture half of a box made of words cannot reach 100% however it is built.
import CoreGraphics
import Foundation
import PDFKit
import SwiftData
import SwiftUI
import Testing
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct InvoiceNothingDueFixture: Decodable {
    struct BelowZero: Decodable {
        let money: [[String]]
    }
    let amountDue: String
    let dueLine: String
    let belowZero: BelowZero
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceNothingDueDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/InvoiceNothingDue/built.json"
    static let belowSpecPath = "OvationHostedTests/DesignScore/InvoiceNothingDue/built-below.json"
    static let settledPath = "OvationHostedTests/DesignScore/InvoiceNothingDue/settled.json"

    /// Invoice 1042: 2.24 hours of services at $250, a referral credit of the same 2.24
    /// hours, nothing paid, due June 3, 2026. No correction is applied: the score compares
    /// only the amount due box, which reads the same on a corrected page.
    private static func page() throws -> (document: InvoiceDocument, pdf: Data) {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let rate = Money(dollars: 250)
        let invoice = Invoice(client: client, kind: .fromABooking, invoiceDate: try day(5, 20),
                              hourlyRate: rate, taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = 1042
        invoice.dueDate = try day(6, 3)
        let shoot = Shoot(name: "Company showcase", when: .dayOnly(try day(5, 20)), venue: nil)
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(hundredths: 224), at: rate, describedAs: "Photography",
                                    for: shoot))
        invoice.referralCredit = ReferralCredit(hours: Hours(hundredths: 224), at: rate, earnedFrom: nil)
        try #require(invoice.total == .priced(.zero), "the fixture no longer comes to exactly nothing")
        try #require(invoice.amountPaid == .zero, "the fixture has money on it")
        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
        return (document, try InvoicePDF.render(document, resources: try InvoicePDFResources.bundled()))
    }

    /// ovation#1102. Invoice 1042 as the design's below zero page draws it: 2.00 hours of
    /// the Side by Side concert at $250 and $60 of gallery prints, under a referral credit
    /// of 3.00 hours, nothing paid, so its total is below zero.
    private static func belowZeroPage() throws -> (document: InvoiceDocument, pdf: Data) {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let rate = Money(dollars: 250)
        let invoice = Invoice(client: client, kind: .fromABooking, invoiceDate: try day(5, 20),
                              hourlyRate: rate, taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = 1042
        invoice.dueDate = try day(6, 3)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(try day(5, 20)),
                          venue: "Cedar Hill Arts Center")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(hundredths: 200), at: rate, describedAs: "Photography",
                                    for: shoot))
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        invoice.referralCredit = ReferralCredit(hours: Hours(hundredths: 300), at: rate, earnedFrom: nil)
        guard case .priced(let total) = invoice.total, total < .zero else {
            Issue.record("the fixture no longer totals below zero, it comes to \(invoice.total)")
            throw CancellationError()
        }
        try #require(invoice.amountPaid == .zero, "the fixture has money on it")
        let document = try InvoiceDocument(invoice: invoice, footer: .fixed)
        return (document, try InvoicePDF.render(document, resources: try InvoicePDFResources.bundled()))
    }

    /// Noon in New York on that day of 2026, so the business day is that day whatever the
    /// host's zone.
    private static func day(_ month: Int, _ day: Int) throws -> BusinessDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let components = DateComponents(year: 2026, month: month, day: day, hour: 12)
        return .stamping(try #require(calendar.date(from: components)))
    }

    /// The page's text with its spacing collapsed, read back from the file.
    private static func words(_ pdf: Data) throws -> String {
        let read = try #require(PDFDocument(data: pdf))
        return (read.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The slot's part of the page, rasterized at twice the design's width so a Mac drawing
    /// two pixels a point shows it pixel for pixel.
    private static func cut(_ pdf: Data, to slot: CGRect, pageWidth: CGFloat) throws -> CGImage {
        let provider = try #require(CGDataProvider(data: pdf as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        let media = page.getBoxRect(.mediaBox)
        let pixels: CGFloat = 2
        let scale = pageWidth / media.width * pixels
        let width = Int((media.width * scale).rounded()), height = Int((media.height * scale).rounded())
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: space,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.scaleBy(x: scale, y: scale)
        bitmap.drawPDFPage(page)
        let whole = try #require(bitmap.makeImage())
        let area = CGRect(x: slot.minX * pixels, y: slot.minY * pixels,
                          width: slot.width * pixels, height: slot.height * pixels)
        return try #require(whole.cropping(to: area), "the slot \(slot) is not on the page")
    }

    /// The design's check for D1, read off the file the app writes.
    private static func check(_ page: (document: InvoiceDocument, pdf: Data),
                              _ fixture: InvoiceNothingDueFixture) throws -> DesignScoreCheck {
        let text = try words(page.pdf)
        let date = fixture.dueLine.replacingOccurrences(of: "by ", with: "")
        let ok = page.document.amountDueLabel == "Amount due" && page.document.amountDue == fixture.amountDue
            && page.document.dueLine.isEmpty && text.contains(fixture.amountDue) && !text.contains(date)
        return DesignScoreCheck("D1", ok: ok,
                                detail: "the head reads \(page.document.amountDueLabel), \(page.document.amountDue), "
                                    + "line \"\(page.document.dueLine)\"; the file "
                                    + (text.contains(date) ? "prints" : "does not print") + " \(date)")
    }

    /// The design's check for D2, read off the file the app writes: the money block ends
    /// Total with its minus, then Balance due $0.00, and no row reads Total due.
    private static func belowZeroCheck(_ page: (document: InvoiceDocument, pdf: Data),
                                       _ fixture: InvoiceNothingDueFixture) throws -> DesignScoreCheck {
        let text = try words(page.pdf)
        let rows = page.document.money
        let printed = fixture.belowZero.money.allSatisfy { text.contains($0.joined(separator: " ")) }
        let ok = rows == fixture.belowZero.money && rows.suffix(2).map(\.first) == ["Total", "Balance due"]
            && rows.last?.last == "$0.00" && !rows.contains { $0.first == "Total due" }
            && printed && !text.contains("Total due")
        return DesignScoreCheck("D2", ok: ok,
                                detail: "the money block reads \(rows.map { $0.joined(separator: " ") }); the file "
                                    + (printed ? "prints" : "does not print") + " every row, and "
                                    + (text.contains("Total due") ? "prints" : "does not print") + " Total due")
    }

    @Test("the built spec names the picture of the design's own page, the amount due box, and the round's fixture and width")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 816)
        #expect(spec.slot == CGRect(x: 676, y: 46, width: 84, height: 60))
        #expect(try spec.fixture(InvoiceNothingDueFixture.self).amountDue == "$0.00")

        let repository = spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: Self.settledPath))) as? [String: Any])
        #expect(settled["fixture"] as? String == spec.fixtureURL.lastPathComponent)
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == ["f1", "f2"])
        #expect(frames.map { $0["chrome"] as? String } == ["due", "below"])
        #expect(frames.allSatisfy { $0["width"] as? Int == Int(spec.chromeSize.width) })

        let below = try DesignScoreSpec(Self.belowSpecPath)
        #expect(below.chromeSize.width == spec.chromeSize.width)
        #expect(below.fixtureURL == spec.fixtureURL)
        #expect(below.slot.minY > spec.slot.maxY, "the money block's slot is not below the head")
    }

    @Test("the below zero page drawn for the score ends Total with its minus, then Balance due $0.00")
    func drawsTheBelowZeroEnding() throws {
        let spec = try DesignScoreSpec(Self.belowSpecPath)
        let check = try Self.belowZeroCheck(Self.belowZeroPage(), spec.fixture(InvoiceNothingDueFixture.self))
        #expect(check.ok, "\(check.detail)")
    }

    @Test("the page drawn for the score reads Amount due $0.00 with no date under it")
    func drawsTheSettledHead() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let check = try Self.check(Self.page(), spec.fixture(InvoiceNothingDueFixture.self))
        #expect(check.ok, "\(check.detail)")
    }

    @Test("the invoice page as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the invoice page was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let below = try DesignScoreSpec(Self.belowSpecPath)
        let fixture = try spec.fixture(InvoiceNothingDueFixture.self)
        let page = try Self.page()
        let box = try Self.cut(page.pdf, to: spec.slot, pageWidth: spec.chromeSize.width)
        let check = try Self.check(page, fixture)
        let belowPage = try Self.belowZeroPage()
        let block = try Self.cut(belowPage.pdf, to: below.slot, pageWidth: below.chromeSize.width)
        let belowCheck = try Self.belowZeroCheck(belowPage, fixture)
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoicePDF.render, the amount due box and the money block below zero",
            view: { id in
                id == "f2" ? below.framed(Image(decorative: block, scale: 2).interpolation(.none))
                    : spec.framed(Image(decorative: box, scale: 2).interpolation(.none))
            },
            checks: { id in id == "f2" ? [belowCheck] : [check] })
    }
}
