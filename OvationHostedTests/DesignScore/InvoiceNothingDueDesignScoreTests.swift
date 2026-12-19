// ovation#1059. The built side of the invoice nothing due design score, against
// docs/design/settled/invoice-nothing-due.html:
//
//     bash scripts/design-score.sh invoice-nothing-due
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice page, and a SwiftUI
// snapshot can only draw a picture's chrome. So InvoiceNothingDue/chrome-picture.mjs
// draws the settled file's own frame with the amount due box emptied, and writes that
// picture and the box it measured into InvoiceNothingDue/built.json, which is the spec
// this reads. InvoiceNothingDue/settled.json is the round's own spec, kept beside it
// unchanged.
//
// WHAT IS DRAWN IN THE SLOT IS THE APP'S OWN PAGE: the PDF InvoicePDF writes for an
// invoice whose referral credit takes it to nothing, rasterized at the design's width, with the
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
    let amountDue: String
    let dueLine: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceNothingDueDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/InvoiceNothingDue/built.json"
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
        #expect(frames.map { $0["id"] as? String } == ["f1"])
        #expect(frames.first?["width"] as? Int == Int(spec.chromeSize.width))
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
        let fixture = try spec.fixture(InvoiceNothingDueFixture.self)
        let page = try Self.page()
        let box = try Self.cut(page.pdf, to: spec.slot, pageWidth: spec.chromeSize.width)
        let check = try Self.check(page, fixture)
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoicePDF.render, the amount due box",
            view: { _ in spec.framed(Image(decorative: box, scale: 2).interpolation(.none)) },
            checks: { _ in [check] })
    }
}
