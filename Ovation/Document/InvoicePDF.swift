// ovation#167, PRD 50 to 50f, plan A4. THE INVOICE PDF, drawn from an InvoiceDocument.
//
// EVERY WORD COMES FROM THE DOCUMENT. This file decides where things go and how they
// look, never what they say, so the page cannot disagree with what the review sheet
// and the tests read (InvoiceDocument.swift).
//
// THE GEOMETRY IS THE DESIGN RECORD'S, translated rather than copied.
// docs/design/invoice-pdf.html draws the page at 816 by 1056 CSS pixels, which is US
// Letter at 96dpi; this lays it out in those pixels and draws at 612 by 792 POINTS,
// every length the design's pixels times 0.75 (the design's first web idiom). Where the
// design leans on a web behaviour, flex rows and table columns, the same widths are
// computed here.
//
// CGFloat IS A LAYOUT QUANTITY, NOT MONEY (scripts/check-forbidden-constructs.sh).
// Every figure on the page arrives as text already written by PDFText from integer
// cents; nothing here computes an amount.
//
// MEASURED BEFORE IT WAS WRITTEN (recorded on ovation#167, 2026-09-14): Merriweather
// is a variable font and is set to its bold instance through the weight axis; the
// mark is drawn with drawPDFPage, which copies its paths into the page, so it stays
// vector with no image in the file.
import CoreGraphics
import CoreText
import Foundation

/// The bundled files the page is drawn with, each proven readable when this is made.
///
/// LOADED ONCE, CHECKED BY NAME. A font that cannot be read would otherwise fall back
/// to a system face without a word, and the page would ship in the wrong type (L42),
/// so every file is opened here and a missing one is refused naming it (L11).
struct InvoicePDFResources {

    enum Refusal: Error, Equatable {
        /// A font file that is missing or is not a font, by its file name.
        case fontUnreadable(String)
        /// Dan's mark is missing or is not a PDF. A different refusal from a font,
        /// because the remedy is a different file.
        case markUnreadable
    }

    static let regularFile = "Lato-Regular.ttf"
    static let boldFile = "Lato-Bold.ttf"
    static let serifFile = "Merriweather-Variable.ttf"
    static let markFile = "DanWright-black.pdf"

    /// Every file this reads, in the order it checks them.
    let files: [URL]

    fileprivate let regular: CTFontDescriptor
    fileprivate let bold: CTFontDescriptor
    fileprivate let serif: CTFontDescriptor
    fileprivate let mark: CGPDFPage

    /// The files inside a folder holding them flat, which is how Xcode copies them into
    /// Contents/Resources.
    init(folder: URL) throws {
        func url(_ name: String) -> URL { folder.appending(path: name) }
        func font(_ name: String) throws -> CTFontDescriptor {
            guard let found = CTFontManagerCreateFontDescriptorsFromURL(url(name) as CFURL) as? [CTFontDescriptor],
                  let first = found.first
            else { throw Refusal.fontUnreadable(name) }
            return first
        }
        regular = try font(Self.regularFile)
        bold = try font(Self.boldFile)
        serif = try font(Self.serifFile)
        guard let document = CGPDFDocument(url(Self.markFile) as CFURL), let page = document.page(at: 1) else {
            throw Refusal.markUnreadable
        }
        mark = page
        files = [Self.regularFile, Self.boldFile, Self.serifFile, Self.markFile].map(url)
    }

    /// The copies bundled with whatever is running: the app, or the pure test bundle,
    /// which compiles this file in and carries the same resources.
    static func bundled() throws -> InvoicePDFResources {
        guard let folder = Bundle(for: BundleMarker.self).resourceURL else {
            throw Refusal.fontUnreadable(regularFile)
        }
        return try InvoicePDFResources(folder: folder)
    }

    /// Only here so `Bundle(for:)` can find the bundle this code was compiled into.
    private final class BundleMarker {}
}

enum InvoicePDF {

    enum Failure: Error, Equatable {
        /// CoreGraphics would not make a PDF context to draw into.
        case contextUnavailable
        /// The invoice needs more than one page. Refused rather than cut off, because a
        /// client reading a truncated page cannot tell what is missing (plan A4).
        case overflowsOnePage
    }

    private static func pt(_ pixels: CGFloat) -> CGFloat { pixels * 0.75 }

    private static let pageWidth: CGFloat = 816
    private static let pageHeight: CGFloat = 1056

    /// PRD 50: the letterhead's inks, as the design record writes them.
    private enum Ink {
        static let text = color(0x22, 0x1F, 0x20)
        static let muted = color(0x57, 0x54, 0x4F)
        static let label = color(0x6B, 0x67, 0x62)
        static let hairline = color(0xE4, 0xE1, 0xDD)
        static let bar = color(0x7F, 0xA9, 0x9E)

        /// A colour channel is not money: CGColor takes CGFloat and has no integer form.
        static func color(_ red: Int, _ green: Int, _ blue: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        }
    }

    /// Draws the page and returns the PDF's bytes.
    static func render(_ document: InvoiceDocument, resources: InvoicePDFResources) throws -> Data {
        let bytes = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: pt(pageWidth), height: pt(pageHeight))
        guard let consumer = CGDataConsumer(data: bytes as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil)
        else { throw Failure.contextUnavailable }
        var page = Page(context: context, resources: resources)
        context.beginPDFPage(nil)
        do {
            try page.draw(document)
        } catch {
            context.endPDFPage()
            context.closePDF()
            throw error
        }
        context.endPDFPage()
        context.closePDF()
        return bytes as Data
    }

    private struct Page {
        let context: CGContext
        let resources: InvoicePDFResources
        var cursor: CGFloat = 0

        private let left: CGFloat = 64
        private var width: CGFloat { pageWidth - 64 * 2 }
        private var floor: CGFloat { pageHeight - 54 }

        init(context: CGContext, resources: InvoicePDFResources) {
            self.context = context
            self.resources = resources
        }

        // MARK: type

        private enum Face { case regular, bold, serifBold }

        private struct Style {
            var face: Face
            var px: CGFloat
            var ink: CGColor
            var tracking: CGFloat = 0
            var uppercase = false
            var tabular = false
            var leading: CGFloat = 1.55

            var lineHeight: CGFloat { (px * leading * 64).rounded(.down) / 64 }
        }

        private func font(_ style: Style) -> CTFont {
            let size = pt(style.px)
            switch style.face {
            case .regular: return CTFontCreateWithFontDescriptor(resources.regular, size, nil)
            case .bold: return CTFontCreateWithFontDescriptor(resources.bold, size, nil)
            case .serifBold:
                let weightAxis = (0x77 << 24) | (0x67 << 16) | (0x68 << 8) | 0x74
                let opticalSizeAxis = (0x6F << 24) | (0x70 << 16) | (0x73 << 8) | 0x7A
                var attributes: [CFString: Any] = [
                    kCTFontVariationAttribute: [weightAxis: 700, opticalSizeAxis: style.px],
                ]
                if style.tabular {
                    attributes[kCTFontFeatureSettingsAttribute] = [
                        [kCTFontOpenTypeFeatureTag: "tnum", kCTFontOpenTypeFeatureValue: 1] as [CFString: Any],
                    ]
                }
                let bold = CTFontDescriptorCreateCopyWithAttributes(resources.serif, attributes as CFDictionary)
                return CTFontCreateWithFontDescriptor(bold, size, nil)
            }
        }

        private static let body = Style(face: .regular, px: 10.5, ink: Ink.text)
        private static let bodyBold = Style(face: .bold, px: 10.5, ink: Ink.text)
        private static let muted = Style(face: .regular, px: 10.5, ink: Ink.muted)
        /// `.lbl`: 8px bold capitals tracked 0.14em, line height 1.
        ///
        /// THE TRACKING STAYS, AND IT HAS A COST. A PDF's text layer reads tracked capitals
        /// as separate letters, so a client copying this label gets "A M O U N T D U E";
        /// names, dates and figures are untracked and copy exactly. ActualText written
        /// through CoreGraphics tags did not change what PDFKit reads. Dan saw the page with
        /// and without the spacing and kept it (2026-09-14, ovation#167).
        private static let label = Style(face: .bold, px: 8, ink: Ink.label, tracking: 0.14, uppercase: true, leading: 1)
        private static let big = Style(face: .serifBold, px: 25, ink: Ink.text, tabular: true, leading: 1.1)
        private static let title = Style(face: .serifBold, px: 27, ink: Ink.text, tracking: -0.01, leading: 1.1)

        private func attributed(_ string: String, _ style: Style, _ font: CTFont) -> NSAttributedString {
            NSAttributedString(string: style.uppercase ? string.uppercased() : string, attributes: [
                // LIGATURES OFF. Lato joins ti, ft and ffi into single glyphs the PDF's text
                // layer cannot map back, so a client copying "Meeting" got "Mee+ng" and
                // "matinee" read "maBnee" (measured 2026-09-14). The page must say in its
                // text exactly what it says in ink.
                kCTLigatureAttributeName as NSAttributedString.Key: 0,
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: style.ink,
                kCTTrackingAttributeName as NSAttributedString.Key: pt(style.px) * style.tracking,
            ])
        }

        private func lines(_ string: String, _ style: Style, _ font: CTFont, width: CGFloat) -> [CTLine] {
            let attributed = attributed(string, style, font)
            let setter = CTTypesetterCreateWithAttributedString(attributed)
            var lines: [CTLine] = []
            var start = 0
            while start < attributed.length {
                let count = max(CTTypesetterSuggestLineBreak(setter, start, Double(pt(width))), 1)
                lines.append(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)))
                start += count
            }
            return lines
        }

        @discardableResult
        private func text(_ string: String, _ style: Style, x: CGFloat, top: CGFloat, width: CGFloat,
                          alignment: CTTextAlignment = .left) -> CGFloat {
            let font = font(style)
            let ascent = (CTFontGetAscent(font) / pt(1)).rounded()
            let descent = (CTFontGetDescent(font) / pt(1)).rounded()
            let aboveText = ((style.lineHeight - ascent - descent) / 2).rounded(.down)
            let lines = lines(string, style, font, width: width)
            for (index, line) in lines.enumerated() {
                let baseline = (top + CGFloat(index) * style.lineHeight + aboveText + ascent).rounded()
                let hanging = CTLineGetTrailingWhitespaceWidth(line) / pt(1) - style.px * style.tracking
                let wide = CTLineGetTypographicBounds(line, nil, nil, nil) / pt(1) - hanging
                context.textPosition = CGPoint(x: pt(alignment == .right ? x + width - wide : x),
                                               y: pt(pageHeight - baseline))
                CTLineDraw(line, context)
            }
            return CGFloat(lines.count) * style.lineHeight
        }

        private func rule(top: CGFloat, x: CGFloat, width: CGFloat, ink: CGColor) {
            context.setFillColor(ink)
            context.fill(CGRect(x: pt(x), y: pt(pageHeight - top.rounded() - 1), width: pt(width), height: pt(1)))
        }

        private func checkRoom() throws {
            if cursor > floor { throw Failure.overflowsOnePage }
        }

        // MARK: the page, top to bottom, in the design's order

        mutating func draw(_ document: InvoiceDocument) throws {
            cursor = 54
            head(document)
            strip(document)
            cursor += text(document.title, Self.title, x: left, top: cursor, width: width)
            if let corrected = document.correctedLine {
                cursor += 5
                cursor += text(corrected, Self.muted, x: left, top: cursor, width: width)
            }
            cursor += 18
            try items(document)
            cursor += 20
            try money(document)
            cursor += 30
            try foot(document)
            footbar()
        }

        /// The mark at the left, contained in 218 by 54 pixels; the amount due at the right.
        private mutating func head(_ document: InvoiceDocument) {
            let box = CGRect(x: pt(left), y: pt(pageHeight - cursor - 54), width: pt(218), height: pt(54))
            let bounds = resources.mark.getBoxRect(.mediaBox)
            let scale = min(box.width / bounds.width, box.height / bounds.height)
            context.saveGState()
            context.translateBy(x: box.minX, y: box.minY + (box.height - bounds.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            context.drawPDFPage(resources.mark)
            context.restoreGState()

            var top = cursor
            top += text(document.amountDueLabel, Self.label, x: left, top: top, width: width, alignment: .right)
            top += 5
            top += text(document.amountDue, Self.big, x: left, top: top, width: width, alignment: .right)
            top += 3
            top += text(document.dueLine, Self.muted, x: left, top: top, width: width, alignment: .right)
            cursor = max(top, cursor + 54) + 30
        }

        /// Bill to, Invoice, Issued: three equal columns between two rules.
        private mutating func strip(_ document: InvoiceDocument) {
            rule(top: cursor, x: left, width: width, ink: Ink.text)
            let gap: CGFloat = 34
            let column = (width - gap * CGFloat(document.strip.count - 1)) / CGFloat(max(document.strip.count, 1))
            var tallest: CGFloat = 0
            for (index, pair) in document.strip.enumerated() {
                let x = left + CGFloat(index) * (column + gap)
                var top = cursor + 1 + 12
                top += text(pair.first ?? "", Self.label, x: x, top: top, width: column)
                top += 4
                top += text(pair.count > 1 ? pair[1] : "", Self.body, x: x, top: top, width: column)
                tallest = max(tallest, top - cursor)
            }
            cursor += tallest + 12
            rule(top: cursor, x: left, width: width, ink: Ink.hairline)
            cursor += 1 + 24
        }

        /// Description, Hours, Rate, Amount, at the design's column widths.
        private mutating func items(_ document: InvoiceDocument) throws {
            let widths = [width - 74 - 84 - 96, 74, 84, 96]
            var xs: [CGFloat] = []
            var x = left
            for w in widths { xs.append(x); x += w }
            var headTall: CGFloat = 0
            for (index, heading) in document.columns.enumerated() where index < widths.count {
                headTall = max(headTall, text(heading, Self.label, x: xs[index], top: cursor, width: widths[index],
                                              alignment: index == 0 ? .left : .right))
            }
            cursor += headTall + 7
            rule(top: cursor, x: left, width: width, ink: Ink.text)
            cursor += 1
            for row in document.items {
                var top = cursor + 9
                let described = text(row[0], Self.bodyBold, x: xs[0], top: top, width: widths[0])
                var descriptionTall = described
                if row.count > 1, !row[1].isEmpty {
                    descriptionTall += 2 + text(row[1], Self.muted, x: xs[0], top: top + described + 2, width: widths[0])
                }
                var figuresTall: CGFloat = 0
                for index in 2..<min(row.count, 5) {
                    figuresTall = max(figuresTall, text(row[index], Self.body, x: xs[index - 1], top: top,
                                                        width: widths[index - 1], alignment: .right))
                }
                top += max(descriptionTall, figuresTall) + 9
                cursor = top
                try checkRoom()
                rule(top: cursor, x: left, width: width, ink: Ink.hairline)
                cursor += 1
            }
        }

        /// The money block, 268 pixels wide at the right, with the heavy last row.
        private mutating func money(_ document: InvoiceDocument) throws {
            let blockWidth: CGFloat = 268
            let x = left + width - blockWidth
            for (index, row) in document.money.enumerated() {
                let last = index == document.money.count - 1
                let label = row.first ?? ""
                let figure = row.count > 1 ? row[1] : ""
                if label == "Taxable" {
                    cursor += 3
                    rule(top: cursor, x: x, width: blockWidth, ink: Ink.hairline)
                    cursor += 1 + 3
                }
                if last {
                    cursor += 5
                    rule(top: cursor, x: x, width: blockWidth, ink: Ink.text)
                    cursor += 1 + 8
                } else {
                    cursor += 5
                }
                let tall = max(text(label, Self.body, x: x, top: cursor, width: blockWidth),
                               text(figure, last ? Self.bodyBold : Self.body, x: x, top: cursor, width: blockWidth,
                                    alignment: .right))
                cursor += tall + 5
                try checkRoom()
            }
        }

        /// Payment, Note, Contact: three equal columns under a hairline.
        private mutating func foot(_ document: InvoiceDocument) throws {
            rule(top: cursor, x: left, width: width, ink: Ink.hairline)
            cursor += 1 + 12
            let gap: CGFloat = 30
            let count = CGFloat(max(document.foot.count, 1))
            let column = (width - gap * (count - 1)) / count
            var tallest: CGFloat = 0
            for (index, block) in document.foot.enumerated() {
                let x = left + CGFloat(index) * (column + gap)
                var top = cursor
                top += text(block.label, Self.label, x: x, top: top, width: column)
                for line in block.lines {
                    top += 4
                    top += text(line, Self.body, x: x, top: top, width: column)
                }
                tallest = max(tallest, top - cursor)
            }
            cursor += tallest
            try checkRoom()
        }

        /// The letterhead's colour bar across the foot of the page, 20 pixels tall.
        private func footbar() {
            context.setFillColor(Ink.bar)
            context.fill(CGRect(x: 0, y: 0, width: pt(pageWidth), height: pt(20)))
        }
    }
}
