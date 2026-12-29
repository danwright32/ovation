import AppKit
import SwiftUI
import Testing
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoicePageViewTests {

    private static let cell = 12

    private static func bytes() throws -> Data {
        let page = InvoicePage()
        try ReviewSampleWorld.presenter(for: .ordinary).show(on: page)
        return try #require(page.bytes)
    }

    private static func inkByCell(of image: CGImage, width: Int, height: Int) throws -> [[Double]] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return stride(from: 0, to: height - cell + 1, by: cell).map { top in
            stride(from: 0, to: width - cell + 1, by: cell).map { left in
                var ink = 0.0
                for y in top..<(top + cell) {
                    for x in left..<(left + cell) { ink += 1 - Double(pixels[(y * width + x) * 4 + 1]) / 255 }
                }
                return ink / Double(cell * cell)
            }
        }
    }

    private static func drawnApart(_ bytes: Data, width: Int, height: Int, factor: CGFloat) throws -> CGImage {
        let provider = try #require(CGDataProvider(data: bytes as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height) - page.getBoxRect(.mediaBox).height * factor)
        context.scaleBy(x: factor, y: factor)
        context.drawPDFPage(page)
        return try #require(context.makeImage())
    }

    @Test("the page on screen is the invoice's PDF, whole and the right way up",
          arguments: [InvoicePageScale.fitted, .opened])
    func thePageIsThePDF(scale: InvoicePageScale) throws {
        let bytes = try Self.bytes()
        let size = CGSize(width: scale.width, height: scale.height)
        let picture = FileManager.default.temporaryDirectory.appending(path: "invoice-page-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: picture) }
        let density = OffscreenShot.measuring
        try OffscreenShot.capture(InvoicePaper(bytes: bytes, scale: scale), size: size, scheme: .light,
                                  pixelsToAPoint: density, to: picture)

        let shot = try #require(NSBitmapImageRep(data: Data(contentsOf: picture))?.cgImage)
        let (width, height) = (shot.width, shot.height)
        let shown = try Self.inkByCell(of: shot, width: width, height: height)
        let sent = try Self.inkByCell(of: Self.drawnApart(bytes, width: width, height: height, factor: scale.factor * density),
                                      width: width, height: height)
        let inner = 1..<(sent.count - 1), across = 1..<(sent[0].count - 1)
        var written = 0, worst = 0.0, place = ""
        for row in inner {
            for column in across {
                if sent[row][column] > 0.05 { written += 1 }
                let apart = abs(sent[row][column] - shown[row][column])
                if apart > worst { (worst, place) = (apart, "row \(row), column \(column)") }
            }
        }
        #expect(written > 100,"only \(written) areas of the PDF hold ink, so the comparison proves little")
        #expect(worst < 0.12, "the page differs from the PDF by \(worst) at \(place), of \(sent.count) rows and \(sent[0].count) columns")
    }

    @Test("VoiceOver can read what the page says")
    func thePageCanBeRead() throws {
        let view = DrawnInvoicePage()
        #expect(!view.isAccessibilityElement(), "a page with nothing on it was offered to VoiceOver")
        view.show(try Self.bytes(), at: .fitted)
        #expect(view.isAccessibilityElement())
        #expect(view.accessibilityRole() == .staticText)
        let words = try #require(view.accessibilityValue() as? String)
        #expect(words.contains("Invoice") && words.contains("$"), "VoiceOver would read: \(words)")
    }
}
