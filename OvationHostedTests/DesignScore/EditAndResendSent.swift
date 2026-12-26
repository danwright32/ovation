import CoreGraphics
import Foundation
import PDFKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
struct EditAndResendSent {

    enum KeptPDFs { case bothOpen, neitherOpens }

    let screen: InvoiceScreenPresenter
    let firstPage: Data
    let correctedPage: Data
    private let documents: InvoiceFootAndHistoryViewTests.Documents

    init(_ fixture: EditAndResendFixture, keeping: KeptPDFs) async throws {
        let documents = InvoiceFootAndHistoryViewTests.Documents()
        let resources = try InvoicePDFResources.bundled()
        let world = try CorrectionScreenTests.world(venue: fixture.venue)
        let today = CorrectionScreenTests.today
        let firstPage = try Self.sendFromABooking(
            world, number: fixture.number, keptIn: keeping == .bothOpen ? documents : nil)

        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        let correcting = try world.stored()
        let correctedPage = try InvoicePDF.render(
            InvoiceDocument(correcting: correcting, settlement: try #require(CorrectionSettlement(of: correcting)),
                            correctedOn: today, footer: .fixed),
            resources: resources)
        let kept = try documents.keep(correctedPage)
        if keeping == .neitherOpens {
            try FileManager.default.removeItem(at: try #require(documents.store.url(for: kept)))
        }
        _ = try CorrectionScreenTests.accepted(world, at: today.instant, document: kept)
        let applied = await CorrectionSender(modelContainer: world.container).applyAccepted(on: world.id, at: today.instant)
        try #require(applied == .applied, "the accepted correction was not put on the invoice: \(applied)")

        self.documents = documents
        self.firstPage = firstPage
        self.correctedPage = correctedPage
        screen = InvoiceScreenPresenter(
            invoice: try world.stored(), footer: .fixed, launch: .beforeAnyFixture, today: today,
            serviceTypes: [world.prints], documentsRoot: documents.root)
    }

    private static let recipient = "office@cedarhillyo.example"

    static func sendFromABooking(_ world: CorrectionScreenTests.World, number: String,
                                 keptIn documents: InvoiceFootAndHistoryViewTests.Documents?) throws -> Data {
        let sending = ModelContext(world.container)
        let invoice = try #require(try sending.fetch(FetchDescriptor<Invoice>()).first)
        invoice.createdOn = try #require(BusinessCalendar.day(forKey: "2026-08-24"))
        try #require(invoice.orderedShoots.first).bookingKey = UUID().uuidString
        let page = try InvoicePDF.render(InvoiceDocument(invoice: invoice, footer: .fixed),
                                         resources: try InvoicePDFResources.bundled())
        let sentOn = try #require(BusinessCalendar.day(forKey: "2026-09-12"))
        let issued = SentMessage(
            kind: .invoice, recipients: [recipient], copied: [], sentAt: sentOn.instant, subject: "Invoice \(number)",
            gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
            document: try documents?.keep(page), figures: SentFigures(of: invoice))
        sending.insert(issued)
        issued.invoice = invoice
        try sending.save()
        return page
    }

    static func readsAsAnySentInvoice(_ view: InvoiceScreenView, _ fixture: EditAndResendFixture,
                                      width: CGFloat) throws -> DesignScoreCheck {
        let drawn = try view.inspect()
        let texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let buttons = drawn.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
        let banded = !drawn.findAll(where: {
            (try? $0.accessibilityIdentifier()) == InvoiceScreenView.correctionBandID
        }).isEmpty
        let editing = buttons.filter { ["Change", "Remove", "Add a line"].contains($0) }
        let fields = drawn.findAll(TimeDigitsField.self).count
        let owed = texts.firstIndex(of: "Outstanding").map { Array(texts[$0...].prefix(2)) }
        let lastRow = view.presenter.money.last.map { [$0.label, $0.value] }
        let laid = InvoiceFootAndHistoryViewTests.footLaid(of: view, at: width)
        let moreThenRemind = laid.menuWords.isEmpty && laid.more.flatMap { more in
            laid.second.map { more.maxX < $0.minX }
        } == true
        let wanted = ["Outstanding", fixture.owedOnceSent]
        return DesignScoreCheck(
            "D16",
            ok: !banded && editing.isEmpty && fields == 0 && owed == wanted && lastRow == wanted && moreThenRemind
                && buttons.contains("Remind") && texts.contains("Record a payment"),
            detail: "a band is drawn: \(banded); the words that edit are \(editing) and \(fields) time fields; the last "
                + "money row is \(lastRow ?? []), drawn as \(owed ?? []); the foot is laid out as More then Remind: "
                + "\(moreThenRemind), with \(laid.menuWords.count) of the menu's words beside them, and carries Record a "
                + "payment: \(texts.contains("Record a payment"))")
    }

    static func rows(ofTheHistoryIn view: InvoiceScreenView) throws -> [[String]] {
        try view.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ViewType.HStack.self)
            .map { $0.findAll(ViewType.Text.self).compactMap { try? $0.string() } }
    }

    private static func pressable(_ word: String, in view: InvoiceScreenView) throws -> Int {
        try view.inspect().find(viewWithAccessibilityIdentifier: InvoiceScreenView.historyPaneID)
            .findAll(ViewType.Button.self)
            .filter { (try? $0.labelView().text().string()) == word }.count
    }

    static func eachSendCarriesOpenPDF(_ view: InvoiceScreenView, _ fixture: EditAndResendFixture) throws -> DesignScoreCheck {
        let open = InvoiceHistory.openPDFWord
        let rows = try rows(ofTheHistoryIn: view)
        let asDrawn = rows.count == fixture.history.count && zip(rows, fixture.history).allSatisfy { row, entry in
            let begins = Array(row.prefix(entry.more == nil ? 2 : 3)) == [entry.when, entry.what] + (entry.more.map { [$0] } ?? [])
            return begins && (entry.pdf == "kept" ? row.last == open && row.filter { $0 == open }.count == 1
                                                  : !row.contains(open))
        }
        let sends = fixture.history.filter { $0.pdf == "kept" }.count
        let pressed = try pressable(open, in: view)
        return DesignScoreCheck("D17", ok: asDrawn && sends == 2 && pressed == sends,
                                detail: "the history's rows read \(rows), and \(pressed) Open PDF can be pressed")
    }

    static func eachSendSaysWhyItCannotOpen(_ view: InvoiceScreenView, _ fixture: EditAndResendFixture) throws -> DesignScoreCheck {
        let rows = try rows(ofTheHistoryIn: view)
        let sends = fixture.history.filter { $0.pdf == "kept" }
        let sentences = [fixture.pdfTrouble.notKept, fixture.pdfTrouble.absent]
        let said = sends.count == sentences.count && zip(sends, sentences).allSatisfy { entry, sentence in
            rows.contains { row in
                Array(row.prefix(3)) == [entry.when, entry.what, entry.more ?? ""] && row.last == sentence
            }
        }
        let open = rows.joined().contains(InvoiceHistory.openPDFWord)
        return DesignScoreCheck("D18", ok: said && !open,
                                detail: "the history's rows read \(rows), and Open PDF is drawn: \(open)")
    }

    struct PageRow {
        let says: String
        let box: CGRect
    }

    static func rows(ofThePage pdf: Data) throws -> [PageRow] {
        let page = try #require(PDFDocument(data: pdf)?.page(at: 0), "the page could not be read")
        let media = page.bounds(for: .mediaBox)
        let lines = (page.selection(for: media)?.selectionsByLine() ?? []).map {
            (says: ($0.string ?? "").filter { !$0.isWhitespace }, box: $0.bounds(for: page))
        }.filter { !$0.says.isEmpty }
        var rows: [[(says: String, box: CGRect)]] = []
        for line in lines.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.first, abs(last.box.midY - line.box.midY) < 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in
            let across = row.sorted { $0.box.minX < $1.box.minX }
            let box = across.dropFirst().reduce(across[0].box) { $0.union($1.box) }
            return PageRow(says: across.map(\.says).joined(), box: box.offsetBy(dx: 0, dy: media.height - box.minY - box.maxY))
        }
    }

    private static func darkest(_ box: CGRect, of pdf: Data) throws -> UInt8 {
        let wide: CGFloat = 612
        let at = box.applying(CGAffineTransform(scaleX: pageSize.width / wide, y: pageSize.width / wide)).integral
        let cut = try InvoiceNothingDueDesignScoreTests.cut(pdf, to: at, pageWidth: pageSize.width)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return try #require((0..<cut.width * cut.height).map { bytes[$0 * 4] }.min())
    }

    static func saysItIsCorrected(_ pdf: Data, _ fixture: EditAndResendFixture) throws -> DesignScoreCheck {
        let rows = try rows(ofThePage: pdf)
        let title = try #require(rows.firstIndex { $0.says == "Invoice" }, "the page has no title: \(rows.map(\.says))")
        let under = rows.dropFirst(title + 1).first
        let corrected = "Corrected \(fixture.correctedOn)".filter { !$0.isWhitespace }
        let strip = rows[..<title].suffix(2).map(\.says)
        let wanted = ["BILLTOINVOICEISSUED", "\(fixture.client)\(fixture.number)August29,2026".filter { !$0.isWhitespace }]
        let titleInk = try darkest(rows[title].box, of: pdf)
        let underInk = try under.map { try darkest($0.box, of: pdf) } ?? titleInk
        return DesignScoreCheck(
            "D19", ok: under?.says == corrected && strip == wanted && underInk >= 0x50 && titleInk < 0x30,
            detail: "the line under the title reads \(under?.says ?? "nothing"), its darkest ink \(underInk) where the title's is "
                + "\(titleInk), and the strip reads \(strip)")
    }

    static let pageSize = CGSize(width: 816, height: 1056)
    static let pageAt = CGPoint(x: 24, y: 24)
    static let around = Color(.sRGB, red: 233 / 255, green: 228 / 255, blue: 222 / 255)
    static let shade = (opacity: 0.18, down: CGFloat(2), blur: CGFloat(18))
    static let chromePath = "OvationHostedTests/DesignScore/EditAndResend/pdf-chrome.html"
    static let chromeRules = [
        "body { margin: 0px; background: rgb(233, 228, 222);", ".page { width: 816px; height: 1056px;",
        "box-shadow: rgba(0, 0, 0, 0.18) 0px 2px 18px;", "<body style=\"margin: 0px; padding: 24px;\">",
    ]

    var pageFrame: AnyView {
        get throws {
            let page = try InvoiceNothingDueDesignScoreTests.cut(
                correctedPage, to: CGRect(origin: .zero, size: Self.pageSize), pageWidth: Self.pageSize.width)
            return AnyView(
                ZStack(alignment: .topLeading) {
                    Self.around
                    Image(decorative: page, scale: 2)
                        .interpolation(.none)
                        .shadow(color: .black.opacity(Self.shade.opacity), radius: Self.shade.blur / 2, y: Self.shade.down)
                        .offset(x: Self.pageAt.x, y: Self.pageAt.y)
                })
        }
    }
}
