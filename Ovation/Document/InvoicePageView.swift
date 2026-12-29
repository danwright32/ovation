import AppKit
import PDFKit
import SwiftUI

struct InvoicePageView: NSViewRepresentable {
    let bytes: Data?
    let scale: InvoicePageScale

    func makeNSView(context: Context) -> DrawnInvoicePage { DrawnInvoicePage() }

    func updateNSView(_ view: DrawnInvoicePage, context: Context) { view.show(bytes, at: scale) }
}

final class DrawnInvoicePage: NSView {
    private var bytes: Data?
    private var document: PDFDocument?
    private var scale = InvoicePageScale.fitted

    private var page: PDFPage? { document?.page(at: 0) }

    var place: NSRect? {
        guard let page else { return nil }
        let paper = page.bounds(for: .mediaBox).size
        let height = paper.height * scale.factor
        return NSRect(x: bounds.minX, y: bounds.maxY - height, width: paper.width * scale.factor, height: height)
    }

    func show(_ bytes: Data?, at scale: InvoicePageScale) {
        guard bytes != self.bytes || scale != self.scale else { return }
        if bytes != self.bytes { document = bytes.flatMap(PDFDocument.init(data:)) }
        self.bytes = bytes
        self.scale = scale
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let page, let place, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: place.minX, y: place.minY)
        context.scaleBy(x: scale.factor, y: scale.factor)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
    }

    override func isAccessibilityElement() -> Bool { page != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { page?.string }
}
