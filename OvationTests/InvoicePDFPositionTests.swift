import CoreGraphics
import CryptoKit
import Foundation
import PDFKit
import SwiftData
import Testing

struct InvoicePDFPositionTests {

    struct Line: Decodable {
        let text: String
        let size: CGFloat
        let baseline: CGFloat
        let left: CGFloat?
        let right: CGFloat?
        let width: CGFloat
    }

    struct Rule: Decodable, Equatable {
        let top: CGFloat
        let left: CGFloat
        let width: CGFloat
    }

    struct Case: Decodable {
        let label: String
        let input: InvoiceFixtures.Given?
        let correctedOn: String?
        let lines: [Line]
        let rules: [Rule]
    }

    struct Design: Decodable {
        let design: String
        let correctedDesign: String
        let mostShootsOnOnePage: Int
        let cases: [Case]
    }

    private static func repository(_ file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func design() throws -> Design {
        let url = repository().appending(path: "OvationTests/Fixtures/invoice-pdf-positions.json")
        return try JSONDecoder().decode(Design.self, from: Data(contentsOf: url))
    }

    static let labels: [String] = (try? design().cases.map(\.label)) ?? []

    private static func document(_ drawn: Case, in context: ModelContext) throws -> InvoiceDocument {
        let invoice = try drawn.input.map { try InvoiceFixtures.invoice(from: $0, in: context) }
            ?? InvoiceFixtures.invoice(drawn.label, in: context)
        if let correctedOn = drawn.correctedOn {
            let sent = try InvoiceFixtures.businessDate(correctedOn).instant
            let message = SentMessage(
                kind: .correction, recipients: ["office@cedarhillyo.example"], copied: [], sentAt: sent, subject: nil,
                gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
            context.insert(message)
            message.invoice = invoice
            message.appliedAt = sent
        }
        return try InvoiceDocument(invoice: invoice, footer: .fixed)
    }

    private static func render(_ label: String) throws -> (drawn: Case, pdf: Data) {
        let drawn = try #require(try design().cases.first { $0.label == label })
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        return (drawn, try InvoicePDF.render(try document(drawn, in: context), resources: try InvoicePDFResources.bundled()))
    }

    struct Run: Equatable {
        let size: CGFloat
        let baseline: CGFloat
        let left: CGFloat
    }

    struct Page {
        var runs: [Run] = []
        var rules: [Rule] = []
        var text: PDFPage

        init(_ pdf: Data) throws {
            let provider = try #require(CGDataProvider(data: pdf as CFData))
            let page = try #require(CGPDFDocument(provider)?.page(at: 1))
            let parts = try #require(CGPDFContentStreamGetStreams(CGPDFContentStreamCreateWithPage(page)))
            var stream = ""
            for at in 0..<CFArrayGetCount(parts) {
                let part = unsafeBitCast(CFArrayGetValueAtIndex(parts, at), to: CGPDFStreamRef.self)
                var format = CGPDFDataFormat.raw
                stream += String(decoding: try #require(CGPDFStreamCopyData(part, &format)) as Data, as: UTF8.self)
            }
            text = try #require(PDFDocument(data: pdf)?.page(at: 0))
            func pixels(_ written: Substring) throws -> CGFloat { try #require(Double(written)) / 0.75 }
            for found in stream.matches(of: /([\d.]+)\s+0\s+0\s+[\d.]+\s+([\d.]+)\s+([\d.]+)\s+Tm/) {
                let run = Run(size: try pixels(found.1), baseline: 1056 - (try pixels(found.3)), left: try pixels(found.2))
                if let last = runs.last, last.size == run.size, last.baseline == run.baseline, run.size > 20 { continue }
                runs.append(run)
            }
            for found in stream.matches(of: /([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+0?\.75\s+re/) {
                rules.append(Rule(top: 1056 - (try pixels(found.2)) - 1, left: try pixels(found.1), width: try pixels(found.3)))
            }
        }
    }

    private static let widestDriftOfTheBundledLato: CGFloat = 4

    private static func near(_ one: CGFloat, _ other: CGFloat, within: CGFloat = 0.05) -> Bool { abs(one - other) <= within }

    private static func drawing(in path: String) throws -> String {
        let page = try String(contentsOf: repository().appending(path: path), encoding: .utf8)
        let drawn = page.replacing(/<section class="record">[\s\S]*?<\/section>/, with: "")
        return SHA256.hash(data: Data(drawn.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    @Test("the design's positions were read from both pages as they are designed now")
    func thePositionsAreTheDesignsOwn() throws {
        let measured = try Self.design()
        let again = "changed since its positions were read: run node OvationTests/Fixtures/invoice-pdf-positions.mjs"
        #expect(measured.design == (try Self.drawing(in: "docs/design/invoice-pdf.html")),
                "docs/design/invoice-pdf.html \(again)")
        #expect(measured.correctedDesign == (try Self.drawing(in: "docs/design/settled/edit-and-resend.html")),
                "docs/design/settled/edit-and-resend.html \(again)")
        let added = ["Many shoots", "Long names", "Below zero", "Every element, part paid", "Corrected"]
        #expect(Self.labels == (try InvoiceFixtures.labels) + added, "an invoice the design draws has no positions here")
    }

    @Test("every line of text sits on the design's baseline, at its size and its left edge, and nothing else is drawn", arguments: labels)
    func everyLineIsWhereTheDesignDrawsIt(label: String) throws {
        let (drawn, pdf) = try Self.render(label)
        var runs = try Page(pdf).runs
        for line in drawn.lines {
            let sameHeight = runs.indices.filter { Self.near(runs[$0].baseline, line.baseline) && Self.near(runs[$0].size, line.size) }
            let wanted = line.left ?? line.right.map { $0 - line.width } ?? 0
            let nearest = sameHeight.min { abs(runs[$0].left - wanted) < abs(runs[$1].left - wanted) }
            guard let found = nearest else {
                Issue.record("\(label): \(line.text) belongs at \(line.baseline) down, size \(line.size), and is not there")
                continue
            }
            let exact = line.size > 20 || line.left != nil
            #expect(Self.near(runs[found].left, wanted, within: exact ? 0.05 : Self.widestDriftOfTheBundledLato),
                    "\(label): \(line.text) begins \(runs[found].left) across, and the design begins it at \(wanted)")
            runs.remove(at: found)
        }
        #expect(runs.isEmpty, "\(label): text is drawn where the design has none: \(runs)")
    }

    @Test("every line under the page and its table is where the design rules it", arguments: labels)
    func everyRuleIsWhereTheDesignDrawsIt(label: String) throws {
        let (drawn, pdf) = try Self.render(label)
        let rules = try Page(pdf).rules
        #expect(rules.count == drawn.rules.count)
        for (rule, wanted) in zip(rules, drawn.rules) {
            #expect(Self.near(rule.top, wanted.top) && Self.near(rule.left, wanted.left) && Self.near(rule.width, wanted.width),
                    "\(label): a rule is \(rule), and the design's is \(wanted)")
        }
    }

    @Test("every line of text is whole, breaks on the design's word and ends at the design's edge", arguments: labels)
    func everyLineEndsWhereTheDesignEndsIt(label: String) throws {
        let (drawn, pdf) = try Self.render(label)
        let page = try Page(pdf).text
        for line in drawn.lines {
            let left = line.left ?? (line.right ?? 0) - line.width
            let band = CGRect(x: (left - 6) * 0.75, y: (1056 - line.baseline) * 0.75, width: (line.width + 12) * 0.75, height: line.size * 0.4)
            let read = try #require(page.selection(for: band), "\(label): no text where \(line.text) belongs")
            let words = (read.string ?? "").filter { !$0.isWhitespace }.lowercased()
            #expect(words == line.text.filter { !$0.isWhitespace }.lowercased())
            let spaceAfterTheLastLetter = [8: 0.14, 27: -0.01][line.size, default: 0] * line.size
            let ends = read.bounds(for: page).maxX / 0.75 + spaceAfterTheLastLetter
            let exact = line.size > 20 || line.right != nil
            #expect(Self.near(ends, left + line.width, within: exact ? 0.05 : Self.widestDriftOfTheBundledLato),
                    "\(label): \(line.text) ends \(ends) across, and the design ends it at \(left + line.width)")
        }
    }

    @Test("the most shoots the design fits on a page are drawn, and one more is refused rather than cut off")
    func thePageHoldsWhatTheDesignsPageHolds() throws {
        let design = try Self.design()
        let many = try #require(design.cases.first { $0.label == "Many shoots" })
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceFixtures.invoice(from: try #require(many.input), in: context)
        let resources = try InvoicePDFResources.bundled()
        #expect(invoice.orderedLineItems.count == design.mostShootsOnOnePage)
        _ = try InvoicePDF.render(InvoiceDocument(invoice: invoice, footer: .fixed), resources: resources)
        let shoot = Shoot(name: "One too many", when: .dayOnly(try InvoiceFixtures.businessDate("March 10, 2027")), venue: "Fairhaven Opera House")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(hundredths: 125), at: Money(dollars: 250), describedAs: "Photography", for: shoot))
        #expect(throws: InvoicePDF.Failure.overflowsOnePage) {
            try InvoicePDF.render(InvoiceDocument(invoice: invoice, footer: .fixed), resources: resources)
        }
    }

    @Test("a note typed on two lines is drawn on two lines, one line's height apart, with nothing in place of the break")
    func aBreakInTheNoteIsABreakOnThePage() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        var footer = InvoiceFooter.fixed
        footer.note = "First line\nSecond line"
        let page = try Page(InvoicePDF.render(InvoiceDocument(invoice: invoice, footer: footer),
                                              resources: try InvoicePDFResources.bundled()))
        let note = page.runs.filter { Self.near($0.left, 64 + (688 - 60) / 3 + 30) && $0.size == 10.5 }.map(\.baseline)
        #expect(note == [514, 530])
        let words = try #require(page.text.string).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(words.contains { $0.hasSuffix("First line") } && words.contains { $0.hasSuffix("Second line") }, "\(words)")
    }
}
