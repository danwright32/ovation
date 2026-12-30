import Foundation
import PDFKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct CorrectionReferralCreditFixture: Decodable {
    struct Sheet: Decodable { let to: [String] }
    struct Message: Decodable {
        struct Figure: Decodable { let nothingDue: String }
        let opening: String
        let figure: Figure
        let credit: String
        let closing: String
    }
    struct WentOut: Decodable { let settled: String }
    struct Credit: Decodable { let hoursBack: String }
    struct Dates: Decodable { let due: String }
    let number: String
    let client: String
    let shootName: String
    let venue: String
    let sheet: Sheet
    let message: Message
    let wentOut: WentOut
    let credit: Credit
    let invoice: Dates
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct CorrectionReferralCreditDesignScoreTests {

    static let sheetSpecPath = "OvationHostedTests/DesignScore/CorrectionReferralCredit/built-f1.json"
    static let invoiceSpecPath = "OvationHostedTests/DesignScore/CorrectionReferralCredit/built-f2.json"
    static let settledPath = "OvationHostedTests/DesignScore/CorrectionReferralCredit/settled.json"

    /// 28 May 2026, the day the correction is made and its send begun.
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)
    private static let today = BusinessDate.stamping(now)
    /// 20 May 2026, when the invoice first went out.
    private static let firstSentAt = now.addingTimeInterval(-8 * 86_400)

    @MainActor
    private struct Settled {
        let frames: [(id: String, chrome: String, width: Int)]
        let fixture: String
        let checked: [String: [String]]

        init(beside spec: DesignScoreSpec) throws {
            let repository = spec.fixtureURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let read = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: repository.appending(path: CorrectionReferralCreditDesignScoreTests.settledPath)))
                as? [String: Any])
            frames = try #require(read["frames"] as? [[String: Any]]).compactMap { frame in
                guard let id = frame["id"] as? String, let chrome = frame["chrome"] as? String,
                      let width = frame["width"] as? Int else { return nil }
                return (id, chrome, width)
            }
            fixture = try #require(read["fixture"] as? String)
            var checked: [String: [String]] = [:]
            for decision in try #require(read["decisions"] as? [[String: Any]])
            where decision["verify"] as? String ?? "check" == "check" {
                let id = try #require(decision["id"] as? String)
                for frame in try #require(decision["frames"] as? [String], "\(id) names no frame") {
                    checked[frame, default: []].append(id)
                }
            }
            self.checked = checked
        }
    }

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// The correction, open for review and begun.
    private struct Corrected {
        let id: PersistentIdentifier
        let review: InvoiceReview
        /// The invoice screen once the correction's send was begun and never answered.
        let unsettled: InvoiceScreenPresenter
    }

    /// Invoice 1042 dated 20 May: the concert, 7:00 to 9:00 PM, and the Dress rehearsal,
    /// 7:00 to 8:00 PM, at 250.00 an hour, and Gallery prints. Its client earned three
    /// referral hours, the credit writer spent them on it, and it went out on 20 May for
    /// 65.33; on 28 May the Dress rehearsal is taken off. The review reads its settings
    /// from `settings`, which the caller names and deletes.
    private static func corrected(_ fixture: CorrectionReferralCreditFixture,
                                  settings: URL) async throws -> Corrected {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: fixture.client, taxStatus: .notExempt)
        client.setEmail(try #require(fixture.sheet.to.first, "the fixture's sheet goes to no one"))
        context.insert(client)
        let dated = try day("2026-05-20")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: dated,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = try #require(Int64(fixture.number), "the fixture's number is not a number")
        invoice.dueDate = try day("2026-06-03")
        for (name, summary, until) in [("Side by Side concert", "Concert photography", 21),
                                       ("Dress rehearsal", "Rehearsal photography", 20)] {
            let shoot = Shoot(name: name, when: .dayOnly(dated), venue: fixture.venue)
            shoot.shotFrom = ClockTime(hour: 19, minute: 0)
            shoot.shotUntil = ClockTime(hour: until, minute: 0)
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: Int64(until - 19)), at: Money(dollars: 250),
                                        describedAs: summary, for: shoot))
        }
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        try context.save()
        let id = invoice.persistentModelID

        try await ReferralLedger(modelContainer: container)
            .earn(Hours(whole: 3), for: client.persistentModelID, fromBooking: "cedar-hill-2026-04-02", on: today)
        try await InvoiceReferralCreditWriter(modelContainer: container).applyReferralCredit(on: id, on: today)
        let sending = ModelContext(container)
        let sent = try #require(try sending.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        sent.recordSendState(.sent(route: .ovationSentIt, at: firstSentAt))
        let issued = SentMessage(kind: .invoice, recipients: fixture.sheet.to, copied: [], sentAt: firstSentAt,
                                 subject: "Invoice 1042, Side by Side concert", gmailThreadID: "thread-first",
                                 messageID: "<first@messages.example>", gmailMessageID: nil, document: nil, figures: SentFigures(of: sent))
        sending.insert(issued)
        issued.invoice = sent
        try sending.save()

        let corrector = InvoiceCorrector(modelContainer: container)
        try await corrector.open(id, on: today)
        try await corrector.change(id) { charges in
            try charges.removingShoot(try #require(charges.shoots.last).id)
        }

        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@example.com","destination":"clients"}"#.utf8)
            .write(to: settings)
        let moment = now
        let reviewer = InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
                                       foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "not in a picture")) },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil, clock: { moment })
        let review = try await reviewer.openCorrection(id).get()
        await review.signatureSettled()

        // ITS SEND BEGUN, in a context of its own that is never saved, so the review
        // above reads the correction still waiting.
        let begun = ModelContext(container)
        begun.autosaveEnabled = false
        let held = try #require(try begun.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        try #require(held.correction).recordSendBegan(
            SendAttempt(destination: fixture.sheet.to, copied: [], wasRedirected: false, renderSHA256: "",
                        startedAt: now, document: nil),
            carrying: try #require(CorrectionSettlement(of: held)).figures)
        let unsettled = InvoiceScreenPresenter(
            invoice: held, footer: .fixed, launch: .beforeAnyFixture, today: today,
            serviceTypes: try begun.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
        return Corrected(id: id, review: review, unsettled: unsettled)
    }

    /// The message the fixture says the sheet opens with, for a correction that comes
    /// to nothing.
    /// A settings file of the case's own, deleted when the case ends, whether it passed.
    private static func withSettings(_ body: (URL) async throws -> Void) async throws {
        let settings = URL.temporaryDirectory
            .appending(path: "ovation-referral-correction-sending-\(UUID().uuidString).json")
        defer {
            do {
                if FileManager.default.fileExists(atPath: settings.path) {
                    try FileManager.default.removeItem(at: settings)
                }
            } catch {
                Issue.record("the case's settings file was left at \(settings.path): \(error)")
            }
        }
        try await body(settings)
    }

    private static func message(_ fixture: CorrectionReferralCreditFixture) -> String {
        fixture.message.opening + " " + fixture.message.figure.nothingDue + " " + fixture.message.credit
            + fixture.message.closing
    }

    private static func sheet(_ now: Corrected, on page: InvoicePage) throws -> AnyView {
        try now.review.presenter.show(on: page)
        return AnyView(
            FloatingSheet(below: ShellView.titleBarHeight, dim: .deep, reach: .container, place: .centered,
                          lift: .sheet) {
                ReviewSheet(presenter: now.review.presenter, review: now.review, page: page, close: {})
            }
        )
    }

    enum UnderTheSheet {
        case timed, waitingOnTheTimes
    }

    static let underTheSheet = UnderTheSheet.timed

    static func draftUnderTheSheet(_ fixture: CorrectionReferralCreditFixture,
                                   _ state: UnderTheSheet = underTheSheet) throws -> InvoiceScreenView {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: fixture.client, taxStatus: .notExempt)
        context.insert(client)
        let shot = try day("2026-08-29")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: shot)
        invoice.dueDate = try day("2026-09-12")
        context.insert(invoice)
        let shoot = Shoot(name: fixture.shootName, when: .dayOnly(shot), venue: nil)
        if state == .timed {
            shoot.shotFrom = ClockTime("18:30")
            shoot.shotUntil = ClockTime("21:00")
        }
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Concert photography", for: shoot)
        line.hours = nil
        invoice.add(line)
        invoice.add(LineItem.flat(Money(dollars: 75), describedAs: "Preview images"))
        try context.save()
        let presenter = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                               today: today, documentsRoot: nil)
        return InvoiceScreenView(
            presenter: presenter, close: {},
            setTime: { _, _, _ in },
            setDueDate: { _ in },
            review: {},
            history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }))
    }

    static func sheet(_ sheet: AnyView, over screen: InvoiceScreenView, in spec: DesignScoreSpec) -> AnyView {
        spec.framed(
            screen.overlay(alignment: .topLeading) {
                sheet
                    .frame(width: spec.window.width, height: spec.window.height)
                    .offset(x: spec.window.minX - spec.slot.minX, y: spec.window.minY - spec.slot.minY)
            }
        )
    }

    struct Said {
        var message = ""
        var sheet: [String] = []
        var page = ""
        var panel: [String] = []
    }

    private static func said(by sheet: AnyView, on page: InvoicePage) throws -> Said {
        let drawn = try sheet.inspect().find(ReviewSheet.self)
        let bytes = try #require(page.bytes, "the sheet was handed no page")
        let words = try #require(PDFDocument(data: bytes)?.string, "the sheet's page could not be read")
        return Said(message: try drawn.find(ViewType.TextEditor.self).input(),
                    sheet: drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() },
                    page: words.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    private static func said(by screen: InvoiceScreenView) throws -> Said {
        Said(panel: try screen.inspect().find(AskingPanel.self).findAll(ViewType.Text.self)
            .compactMap { try? $0.string() })
    }

    nonisolated static func checks(_ frame: String, _ said: Said,
                                   _ fixture: CorrectionReferralCreditFixture) -> [DesignScoreCheck] {
        func naming(_ words: [String], in places: [String]) -> [String] {
            places.filter { place in words.contains { place.localizedCaseInsensitiveContains($0) } }
        }
        switch frame {
        case "f1":
            let saysTheHours = said.message.contains(fixture.message.credit)
            let elsewhere = naming([fixture.credit.hoursBack, "referral balance", "back in your balance"], in: said.sheet + [said.page])
            let saysNothingIsDue = said.message.contains(fixture.message.figure.nothingDue)
            let dated = !naming([fixture.invoice.due, "due by"], in: [said.message]).isEmpty
            return [
                DesignScoreCheck("D1", ok: saysTheHours && !said.page.isEmpty && elsewhere.isEmpty,
                                 detail: "the message \(saysTheHours ? "says" : "does not say") the hours given back, the page "
                                     + "\(said.page.isEmpty ? "could not be read" : "was read"), and \(elsewhere) says them too"),
                DesignScoreCheck("D2", ok: saysNothingIsDue && !dated,
                                 detail: "the message \(saysNothingIsDue ? "says" : "does not say") nothing is due and "
                                     + "\(dated ? "names" : "does not name") a due date"),
            ]
        case "f2":
            let credit = naming(["referral", "credit", "hours"], in: said.panel)
            return [
                DesignScoreCheck("D3", ok: said.panel.first == "Count the correction to invoice \(fixture.number)?"
                                     && said.panel.contains(fixture.wentOut.settled) && credit.isEmpty,
                                 detail: "the panel reads \(said.panel)"),
            ]
        default:
            return []
        }
    }

    private static func wentOut(_ now: Corrected) throws -> AskingPanelContent {
        let facts = try #require(now.unsettled.correction, "the invoice was read with no correction")
        guard case .unsettled(let consequence) = facts.foot else {
            throw DesignScoreCaptureError.unreadable("the correction's foot is \(facts.foot), not unsettled")
        }
        return CorrectionAsking.wentOut(now.id, question: facts.wentOutQuestion, consequence: consequence).panel
    }

    private static func invoiceScreen(_ now: Corrected) throws -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: now.unsettled, close: {}, resend: { _ in },
            history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }),
            asking: .init(panel: try wentOut(now), press: { _ in }, escape: nil),
            correcting: .init(change: { _ in }, askToDiscard: {}, review: {},
                              askWentOut: {}, askDidNotGoOut: {}, askToRemoveShoot: { _ in }))
    }

    @Test("the built specs name the pictures of the design's own frames, their slots, and the round's fixture, width and chromes")
    func readsTheSpecs() throws {
        let sheet = try DesignScoreSpec(Self.sheetSpecPath)
        let invoice = try DesignScoreSpec(Self.invoiceSpecPath)
        #expect(sheet.chromeSize.width == 1112)
        #expect(sheet.slot == CGRect(x: 232, y: 62, width: 856, height: 582))
        #expect(sheet.window == CGRect(x: 24, y: 24, width: 1064, height: 620))
        #expect(invoice.chromeSize.width == 1112)
        #expect(invoice.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(invoice.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try sheet.fixture(CorrectionReferralCreditFixture.self).number == "1042")
        #expect(sheet.fixtureURL == invoice.fixtureURL)

        let settled = try Settled(beside: sheet)
        #expect(settled.fixture == sheet.fixtureURL.lastPathComponent)
        #expect(settled.frames.map(\.id) == ["f1", "f2"])
        #expect(settled.frames.map(\.chrome) == ["sheet", "invoice"])
        #expect(settled.frames.allSatisfy { $0.width == Int(sheet.chromeSize.width) })
    }

    @Test("the sheet drawn for the score opens with the settled message, and It went out asks with the settled sentence")
    func drawsTheSettledFrames() async throws {
        let spec = try DesignScoreSpec(Self.sheetSpecPath)
        let fixture = try spec.fixture(CorrectionReferralCreditFixture.self)
        try await Self.withSettings { settings in
            let now = try await Self.corrected(fixture, settings: settings)

            #expect(now.review.message == Self.message(fixture))
            // THE PAGE IS HANDED TO THE SHEET BEFORE ITS PICTURE, so a blank page in the
            // score's picture is never a page the sheet was not given.
            let page = InvoicePage()
            try now.review.presenter.show(on: page)
            #expect(page.bytes?.isEmpty == false, "the sheet was handed no page")
            let panel = try AskingPanel(content: try Self.wentOut(now), press: { _ in }).inspect()
                .findAll(ViewType.Text.self).compactMap { try? $0.string() }
            #expect(panel.contains("Count the correction to invoice \(fixture.number)?"), "\(panel)")
            #expect(panel.contains(fixture.wentOut.settled), "\(panel)")
        }
    }

    @Test("every decision the design checks is checked on the frame it names, passes on the screens as built, and fails alone once a screen says otherwise")
    func checksEachDecisionOnItsFrame() async throws {
        let spec = try DesignScoreSpec(Self.sheetSpecPath)
        let fixture = try spec.fixture(CorrectionReferralCreditFixture.self)
        let checked = try Settled(beside: spec).checked
        try #require(checked == ["f1": ["D1", "D2"], "f2": ["D3"]], "the design checks \(checked)")
        try await Self.withSettings { settings in
            let now = try await Self.corrected(fixture, settings: settings)
            let page = InvoicePage()
            let sheet = try Self.said(by: Self.sheet(now, on: page), on: page)
            let invoice = try Self.said(by: Self.invoiceScreen(now))
            #expect(sheet.page.contains("Referral credit") && sheet.sheet.contains("Review and send"),
                    "the page reads \(sheet.page) and the sheet \(sheet.sheet)")
            for (frame, said) in [("f1", sheet), ("f2", invoice)] {
                let checks = Self.checks(frame, said, fixture)
                #expect(checks.map(\.id) == checked[frame])
                for check in checks { #expect(check.ok, "\(check.id): \(check.detail)") }
            }

            func failing(_ frame: String, _ said: Said) -> [String] {
                Self.checks(frame, said, fixture).filter { !$0.ok }.map(\.id)
            }
            func changed(_ said: Said, _ change: (inout Said) -> Void) -> Said {
                var said = said
                change(&said)
                return said
            }
            let hours = "The other \(fixture.credit.hoursBack) hours are back in your referral balance."
            #expect(failing("f1", changed(sheet) { $0.sheet.append(hours) }) == ["D1"])
            #expect(failing("f1", changed(sheet) { $0.page += " " + hours }) == ["D1"])
            #expect(failing("f1", changed(sheet) { $0.page = "" }) == ["D1"])
            #expect(failing("f1", changed(sheet) {
                $0.message = $0.message.replacingOccurrences(of: fixture.message.credit, with: "")
            }) == ["D1"])
            #expect(failing("f1", changed(sheet) {
                $0.message = $0.message.replacingOccurrences(of: fixture.message.figure.nothingDue, with: "The total is now $0.00.")
            }) == ["D2"])
            #expect(failing("f1", changed(sheet) { $0.message += " It is due by \(fixture.invoice.due)." }) == ["D2"])
            #expect(failing("f2", changed(invoice) { $0.panel[0] = "Count this correction?" }) == ["D3"])
            #expect(failing("f2", changed(invoice) { $0.panel.removeAll { $0 == fixture.wentOut.settled } }) == ["D3"])
            #expect(failing("f2", changed(invoice) {
                $0.panel.append("\(fixture.credit.hoursBack) hours of its referral credit go back.")
            }) == ["D3"])
        }
    }

    @Test("the sheet is drawn over the live draft the design draws behind it, timed and priced, and over a draft waiting on its times once they are taken away")
    func drawsTheLiveScreenUnderTheSheet() async throws {
        let spec = try DesignScoreSpec(Self.sheetSpecPath)
        let fixture = try spec.fixture(CorrectionReferralCreditFixture.self)
        let repository = spec.fixtureURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let design = try String(contentsOf: repository.appending(path: "docs/design/settled/correction-referral-credit.html"),
                                encoding: .utf8)
        let drawn: UnderTheSheet = design.contains("billed as 2.5 hours") ? .timed : .waitingOnTheTimes
        #expect(Self.underTheSheet == drawn, "the score is drawn over a \(Self.underTheSheet) draft and the settled design draws a \(drawn) one")
        try await Self.withSettings { settings in
            let now = try await Self.corrected(fixture, settings: settings)
            let sheet = try Self.sheet(now, on: InvoicePage())
            let timed = try CancelInvoiceDesignScoreTests.footWords(under: Self.sheet(
                sheet, over: Self.draftUnderTheSheet(fixture, .timed), in: spec))
            #expect(timed.contains(fixture.client) && timed.contains("Preview images"),
                    "the screen under the sheet reads \(timed)")
            #expect(timed.contains("625.00") && !timed.contains("Needs hours"),
                    "the screen under the sheet reads \(timed)")
            let waiting = try CancelInvoiceDesignScoreTests.footWords(under: Self.sheet(
                sheet, over: Self.draftUnderTheSheet(fixture, .waitingOnTheTimes), in: spec))
            #expect(waiting.contains("Needs hours") && !waiting.contains("625.00"),
                    "the untimed screen under the sheet reads \(waiting)")
        }
    }

    @Test("the sheet drawn from the main area still dims the rail below the title bar, and leaves the title bar undimmed")
    func dimsTheWholeWindowBelowTheTitleBar() async throws {
        let spec = try DesignScoreSpec(Self.sheetSpecPath)
        let fixture = try spec.fixture(CorrectionReferralCreditFixture.self)
        let chrome = try Pixels(spec.chromeURL)
        let file = FileManager.default.temporaryDirectory
            .appending(path: "design-score-referral-dim-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try await Self.withSettings { settings in
            let now = try await Self.corrected(fixture, settings: settings)
            try DesignScoreCapture.render(
                Self.sheet(try Self.sheet(now, on: InvoicePage()), over: Self.draftUnderTheSheet(fixture), in: spec),
                width: Int(spec.chromeSize.width), height: Int(spec.chromeSize.height), to: file)
        }
        let drawn = try Pixels(file)
        func channels(_ picture: Pixels, _ x: Int, _ y: Int) -> [Int] {
            let at = (y * picture.width + x) * 4
            return picture.bytes[at..<at + 3].map { Int($0) }
        }
        let rail = (x: Int(spec.window.minX) + 76, y: Int(spec.window.minY) + 376)
        let titleBar = (x: Int(spec.slot.minX) + 368, y: Int(spec.window.minY) + 16)
        #expect(rail.x < Int(spec.slot.minX) && titleBar.y < Int(spec.slot.minY), "the points read are not outside the slot")
        let railBefore = channels(chrome, rail.x, rail.y)
        let railAfter = channels(drawn, rail.x, rail.y)
        #expect(zip(railBefore, railAfter).allSatisfy { $0 - $1 >= 2 },
                "the rail at \(rail) went from \(railBefore) to \(railAfter), not dimmed")
        let barBefore = channels(chrome, titleBar.x, titleBar.y)
        let barAfter = channels(drawn, titleBar.x, titleBar.y)
        #expect(zip(barBefore, barAfter).allSatisfy { abs($0 - $1) <= 2 },
                "the title bar at \(titleBar) went from \(barBefore) to \(barAfter)")
    }

    @Test("the referral credit correction as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the referral credit correction was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let sheetSpec = try DesignScoreSpec(Self.sheetSpecPath)
        let invoiceSpec = try DesignScoreSpec(Self.invoiceSpecPath)
        let fixture = try sheetSpec.fixture(CorrectionReferralCreditFixture.self)
        let settled = try Settled(beside: sheetSpec)
        let chromes = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0.chrome) })
        let draft = try Self.draftUnderTheSheet(fixture)
        try await Self.withSettings { settings in
            let now = try await Self.corrected(fixture, settings: settings)
            let page = InvoicePage()
            let sheet = try Self.sheet(now, on: page)
            let screen = try Self.invoiceScreen(now)
            let said = ["sheet": try Self.said(by: sheet, on: page), "invoice": try Self.said(by: screen)]

            var unread: [String] = []
            try DesignScoreCapture.capture(
                folder: folder,
                build: "ReviewSheet for a correction over the InvoiceScreenView of a timed draft, and InvoiceScreenView with It went out asking",
                view: { frame in
                    switch chromes[frame] {
                    case "sheet": return Self.sheet(sheet, over: draft, in: sheetSpec)
                    case "invoice": return invoiceSpec.framed(screen)
                    default:
                        unread.append("\(frame): no chrome named for it")
                        return sheetSpec.framed(Color.clear)
                    }
                },
                checks: { frame in
                    guard let drawn = chromes[frame].flatMap({ said[$0] }) else { return [] }
                    return Self.checks(frame, drawn, fixture)
                })
            #expect(unread.isEmpty, "a frame could not be drawn: \(unread)")
        }
    }
}
