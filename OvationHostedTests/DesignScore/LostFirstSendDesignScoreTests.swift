import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct LostFirstSendFixture: Decodable {
    struct Named: Decodable {
        let name: String
        let amount: String
    }
    struct Figures: Decodable { let total: String }
    struct Found: Decodable {
        let sentTotal: String
        let extra: Named
        let figures: Figures
    }
    struct InTheList: Decodable {
        let number: String
        let client: String
    }
    let number: String
    let client: String
    let shootName: String
    let venue: String
    let dated: String
    let due: String
    let figures: Figures
    let extra: Named
    let found: Found
    let inTheList: InTheList
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct LostFirstSendDesignScoreTests {

    static let folder = "OvationHostedTests/DesignScore/LostFirstSend/"
    static let builtHere = ["D1", "D2", "D3", "D4", "D5", "D6", "D8", "D12", "D13", "D14", "D15", "D16", "D17", "D18",
                            "D19", "D20", "D21"]

    @MainActor
    private struct Specs {
        let invoice: DesignScoreSpec
        let foot: DesignScoreSpec
        let row: DesignScoreSpec
        let read: CGRect
        let fixture: LostFirstSendFixture

        init() throws {
            invoice = try DesignScoreSpec(folder + "built-invoice.json")
            foot = try DesignScoreSpec(folder + "built-foot.json")
            row = try DesignScoreSpec(folder + "built-row.json")
            fixture = try invoice.fixture(LostFirstSendFixture.self)
            let written = try #require(try JSONSerialization.jsonObject(with: Data(
                contentsOf: foot.fixtureURL.deletingLastPathComponent().appending(path: "built-foot.json")))
                as? [String: Any])
            let box = try #require((written["chrome"] as? [String: Any])?["read"] as? [Int])
            try #require(box.count == 4)
            read = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
        }
    }

    @MainActor
    private struct Settled {
        struct Frame {
            let id: String
            let chrome: String
            let width: Int
            let draws: String
        }
        let frames: [Frame]
        let decisions: [String: [String]]
        let checks: [String: String]
        let elsewhere: [String]

        init(beside spec: DesignScoreSpec) throws {
            let read = try #require(try JSONSerialization.jsonObject(with: Data(
                contentsOf: spec.fixtureURL.deletingLastPathComponent().appending(path: "settled.json")))
                as? [String: Any])
            frames = try #require(read["frames"] as? [[String: Any]]).map { frame in
                let variant = try #require(frame["variant"] as? [String: Any])
                let parts = [variant["invoice"], variant["list"], variant["look"]].compactMap { $0 as? String }
                let asking = variant["asking"] as? Bool == true ? ["asking"] : []
                return Frame(id: try #require(frame["id"] as? String), chrome: try #require(frame["chrome"] as? String),
                             width: try #require(frame["width"] as? Int), draws: (parts + asking).joined(separator: " "))
            }
            var checked: [String: [String]] = [:]
            var said: [String: String] = [:]
            var proven: [String] = []
            for decision in try #require(read["decisions"] as? [[String: Any]]) {
                let id = try #require(decision["id"] as? String)
                if let check = decision["check"] as? String { said[id] = check }
                if decision["verify"] as? String == "elsewhere" { proven.append(id) }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
            checks = said
            elsewhere = proven
        }
    }

    private static func moment(_ day: String, _ hour: Int, _ minute: Int) throws -> Date {
        try #require(BusinessCalendar.startOfDay(forDayKey: day))
            .addingTimeInterval(TimeInterval(hour * 3_600 + minute * 60))
    }

    private static let recipients = ["office@cedarhillyo.example"]

    private static func attempt(at begun: Date, document: DocumentReference? = nil) -> SendAttempt {
        SendAttempt(destination: recipients, copied: [], wasRedirected: false, renderSHA256: "abc", startedAt: begun,
                    document: document)
    }

    private struct World {
        let container: ModelContainer
        let id: PersistentIdentifier
        let begun: Date

        func invoices(_ context: ModelContext) throws -> [Invoice] { try context.fetch(FetchDescriptor<Invoice>()) }

        func looked(at moment: Date) async throws {
            let recorder = SentFolderRecorder(modelContainer: container)
            try await recorder.recordLooks(foundNothing: try await recorder.lostSendsToCheck(), couldNotTell: [], at: moment)
        }

        func find(now: Date) async throws {
            let recorder = SentFolderRecorder(modelContainer: container)
            let lost = try #require(try await recorder.lostSendsToCheck().first)
            _ = try await recorder.settleSend(lost, foundAt: begun.addingTimeInterval(30), gmailMessageID: "m1", now: now)
        }
    }

    private static func concert(_ fixture: LostFirstSendFixture, prints: String, keepingCharges: Bool,
                                document: DocumentReference? = nil) throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: fixture.client, taxStatus: .notExempt)
        client.setEmail(recipients[0])
        context.insert(client)
        let shot = try #require(BusinessCalendar.day(forKey: "2026-08-29"))
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-09-12")
        invoice.number = try #require(Int64(fixture.number))
        context.insert(invoice)
        let shoot = Shoot(name: fixture.shootName, when: .dayOnly(shot), venue: fixture.venue)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("21:00")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        invoice.add(LineItem.flat(try money(prints), describedAs: fixture.extra.name))
        let begun = try moment("2026-08-30", 14, 0)
        let attempt = attempt(at: begun, document: document)
        if keepingCharges {
            invoice.keepChargesOfTheSend(attempt, figures: try #require(SentFigures(of: invoice)), in: context)
        }
        invoice.recordSendState(.attempting(attempt))
        try context.save()
        return World(container: container, id: invoice.persistentModelID, begun: begun)
    }

    private static func money(_ said: String) throws -> Money {
        Money(cents: try #require(Int64(said.replacingOccurrences(of: ".", with: ""))))
    }

    private static func screen(_ world: World, at now: Date, foundAt: Date? = nil,
                               documents: URL? = nil) throws -> InvoiceScreenPresenter {
        let context = ModelContext(world.container)
        let invoices = try world.invoices(context)
        return InvoiceScreenPresenter(
            invoice: try #require(invoices.first { $0.persistentModelID == world.id }), footer: .fixed,
            launch: .beforeAnyFixture, today: .stamping(now),
            serviceTypes: try context.fetch(FetchDescriptor<ServiceType>()), documentsRoot: documents,
            firstSendFacts: .init(numbersShared: invoices.numbersSharedByOpenInvoices, foundNotRecorded: foundAt.map { FoundSend(at: $0) },
                                  firstSendsAreLookedFor: true))
    }

    private struct Drawn {
        let id: PersistentIdentifier
        let now: Date
        let screens: [String: InvoiceScreenPresenter]
        let list: InvoiceListPresenter
        let row: InvoiceListPresenter.Row
        let problems: [String: [Problem]]
    }

    private static func shareTheNumber(in world: World) throws {
        let context = ModelContext(world.container)
        let first = try #require(try world.invoices(context).first)
        let other = Invoice(client: first.client, kind: .photography, invoiceDate: first.invoiceDate,
                            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        other.number = first.number
        other.recordSendState(.sent(route: .ovationSentIt, at: world.begun))
        context.insert(other)
        try context.save()
    }

    private static func opera(_ fixture: LostFirstSendFixture) throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: fixture.inTheList.client, taxStatus: .exempt)
        client.setEmail(recipients[0])
        context.insert(client)
        let shot = try #require(BusinessCalendar.day(forKey: "2026-08-24"))
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = try #require(Int64(fixture.inTheList.number))
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-09-01")
        context.insert(invoice)
        let shoot = Shoot(name: "La Boheme, act three", when: .dayOnly(shot), venue: nil)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("22:00")
        invoice.add(shoot)
        invoice.add(LineItem.flat(Money(dollars: 1_320), describedAs: "Production photography"))
        let begun = try moment("2026-09-01", 20, 0)
        invoice.recordSendState(.attempting(attempt(at: begun)))
        try context.save()
        return World(container: container, id: invoice.persistentModelID, begun: begun)
    }

    private static func problems(_ world: World, at now: Date) async -> [Problem] {
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        await UnconfirmedSends(read: UnconfirmedSends.reading(world.container, sentMatch: .allPassed), problems: problems, now: { now }).pass()
        return problems.open
    }

    private static func drawn(_ fixture: LostFirstSendFixture, documents: URL) async throws -> Drawn {
        let now = try moment("2026-09-06", 15, 20)
        let prints = fixture.extra.amount
        var screens: [String: InvoiceScreenPresenter] = [:]

        let world = try concert(fixture, prints: prints, keepingCharges: true)
        screens["mayHaveGoneOut notYet"] = try screen(world, at: now)
        screens["foundButNotRecorded"] = try screen(world, at: now, foundAt: world.begun)
        try await world.looked(at: try moment("2026-09-02", 9, 0))
        screens["mayHaveGoneOut notFoundLongAgo"] = try screen(world, at: now)
        try await world.looked(at: try moment("2026-09-06", 15, 10))
        screens["mayHaveGoneOut notFound"] = try screen(world, at: now)
        screens["mayHaveGoneOut notFound asking"] = screens["mayHaveGoneOut notFound"]
        try shareTheNumber(in: world)
        screens["mayHaveGoneOut numberShared"] = try screen(world, at: now)

        let changed = try concert(fixture, prints: prints, keepingCharges: true)
        try await SendSettler(modelContainer: changed.container).markNotSent(changed.id)
        let writing = ModelContext(changed.container)
        let line = try #require(try changed.invoices(writing).first?.orderedLineItems.last)
        line.unitAmount = try money(fixture.found.extra.amount)
        try writing.save()
        try await changed.find(now: now)
        screens["found"] = try screen(changed, at: now)

        let page = try DocumentStore(root: documents).store(Data("%PDF-1.7 what went".utf8), extension: "pdf")
        let unkept = try concert(fixture, prints: fixture.found.extra.amount, keepingCharges: false, document: page)
        try await SendSettler(modelContainer: unkept.container).markNotSent(unkept.id)
        try await unkept.find(now: now)
        screens["foundWithChargesNotKept"] = try screen(unkept, at: now, documents: documents)

        let night = try moment("2026-09-06", 23, 15)
        let inTheList = try opera(fixture)
        var problems: [String: [Problem]] = [:]
        problems["unconfirmed notYet"] = await Self.problems(inTheList, at: night)
        try await inTheList.looked(at: try moment("2026-09-02", 9, 0))
        problems["unconfirmed notFoundLongAgoInTheList"] = await Self.problems(inTheList, at: night)
        try await inTheList.looked(at: try moment("2026-09-06", 22, 40))
        problems["unconfirmed notFoundInTheList"] = await Self.problems(inTheList, at: night)
        let context = ModelContext(inTheList.container)
        let list = InvoiceListPresenter(invoices: try inTheList.invoices(context), heldMoney: [:], today: .stamping(night),
                                        sendsUnderWay: [], foundNotRecorded: [])
        let row = try #require(list.bands.flatMap(\.rows).first)
        try shareTheNumber(in: inTheList)
        problems["unconfirmed numberShared"] = await Self.problems(inTheList, at: night)

        let unsaved = FoundNotRecorded(email: .invoice, id: UUID(), number: try #require(Int64(fixture.inTheList.number)),
                                       client: fixture.inTheList.client, foundAt: try moment("2026-09-06", 20, 0))
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        _ = store.raise(kind: .foundSendNotRecorded, subject: unsaved.subject, sentence: unsaved.sentence(because: TheDiskIsFull(), readOn: .stamping(night)),
                        now: night, ifOpenAndRead: .updateQuietly)
        problems["notRecorded"] = store.open
        return Drawn(id: world.id, now: now, screens: screens, list: list, row: row, problems: problems)
    }

    private static func view(_ presenter: InvoiceScreenPresenter, now: Drawn,
                             asking: Bool = false) -> InvoiceScreenView {
        let corrects = presenter.correction != nil
        return InvoiceScreenView(
            presenter: presenter, close: {}, setTime: { _, _, _ in }, setDueDate: { _ in }, addLine: { _, _ in },
            createType: { _, _ in }, setDiscount: { _ in },
            payment: .init(isOpen: false, open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            review: {}, resend: { _ in }, history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }),
            asking: asking ? .init(panel: question(now), press: { _ in }, escape: nil) : nil,
            correcting: corrects ? .init(change: { _ in }, askToDiscard: {}, review: {}, askWentOut: {},
                                         askDidNotGoOut: {}, askToRemoveShoot: { _ in }) : nil,
            editingDraft: .init(change: { _ in }, askToRemoveShoot: { _, _ in }), markUnsent: {}, now: { now.now })
    }

    private static func question(_ now: Drawn) -> AskingPanelContent {
        CorrectionAsking.markUnsent(now.id, number: now.screens["mayHaveGoneOut notFound"]?.lostNumber).panel
    }

    private static func row(_ now: Drawn, in spec: DesignScoreSpec) -> some View {
        InvoiceListLine(row: now.row, idle: false,
                        shootUnderneath: OvationWindow.putsShootUnderneath(listWidth: spec.slot.width),
                        selected: .constant(nil), open: { _ in }, review: { _ in }, remind: { _ in })
            .ovationAppearance()
    }

    private static func footLine(_ problems: [Problem]) throws -> some View {
        let grouping = RailFoot.Grouping(problems)
        let newest = try #require(grouping.lines.first)
        return RailFootLine(name: grouping.name(of: newest), read: {}, isReading: .constant(false),
                            reading: FootReading(sentence: newest.sentence, done: {}))
            .ovationAppearance()
    }

    private static func reading(_ problems: [Problem]) throws -> FootReading {
        FootReading(sentence: try #require(problems.first).sentence, done: {})
    }

    private static func built(_ draws: String, now: Drawn, specs: Specs) throws -> AnyView? {
        if let presenter = now.screens[draws] {
            return AnyView(view(presenter, now: now, asking: draws.hasSuffix("asking")))
        }
        if draws == "row" { return AnyView(row(now, in: specs.row)) }
        guard let problems = now.problems[draws] else { return nil }
        let read = specs.read.offsetBy(dx: -specs.foot.slot.minX, dy: -specs.foot.slot.minY)
        return AnyView(try footLine(problems).overlay(alignment: .topLeading) {
            try? reading(problems).fixedSize().offset(x: read.minX, y: read.minY)
        })
    }

    private struct Words {
        let texts: [String]
        let buttons: [String]
        let fields: Int
        let times: Int

        init(_ view: some View) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string().wordsAsTheDesignWritesThem }
            buttons = drawn.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
            fields = drawn.findAll(ViewType.TextField.self).count
            times = drawn.findAll(TimeDigitsField.self).count + buttons.filter { $0 == "Not given" }.count
        }

        func follows(_ label: String, _ value: String) -> Bool {
            texts.indices.contains { texts[$0] == label && $0 + 1 < texts.count && texts[$0 + 1] == value }
        }

        var besides: [String] { texts.filter { !buttons.contains($0) } }

        func saying(_ part: String) -> String? { texts.first { $0.contains(part) } }
    }

    private static func isTheWholeBand(_ band: String?, of id: String, then rest: String, in settled: Settled) -> Bool {
        band.map { settled.checks[id] == "The band reads " + $0 + rest } == true
    }

    private static func said(_ sentence: String?, as id: String, by settled: Settled) -> DesignScoreCheck {
        let wanted = settled.checks[id] ?? ""
        let ok = sentence.map { $0.count > 60 && wanted.hasSuffix(" reads: " + $0) } ?? false
        return DesignScoreCheck(id, ok: ok, detail: "it reads \"\(sentence ?? "nothing")\". ")
    }

    private static let bandChecks = ["mayHaveGoneOut notFound": "D2", "mayHaveGoneOut notYet": "D13",
                                     "mayHaveGoneOut notFoundLongAgo": "D15", "mayHaveGoneOut numberShared": "D17"]
    private static let readChecks = ["unconfirmed notFoundInTheList": "D5", "unconfirmed notYet": "D14",
                                     "unconfirmed notFoundLongAgoInTheList": "D16", "unconfirmed numberShared": "D18",
                                     "notRecorded": "D19"]
    private static let footWords = ["Review", "Mark unsent", "Record a payment", "Remind", "Send a copy of it",
                                    "Discard correction", "It went out", "It did not go out", "Edit and resend"]

    private static func meanwhile(_ words: Words, _ fixture: LostFirstSendFixture) -> [DesignScoreCheck] {
        let head = words.texts.firstIndex(of: "Invoice \(fixture.number)").map { Array(words.texts[$0...].prefix(3)) } ?? []
        let changes = words.buttons.filter { ["Add a line", "Change", "Remove", "Another date"].contains($0) }
        return [
            DesignScoreCheck("D3", ok: head == ["Invoice \(fixture.number)", "History", "Back to the list"]
                                && !words.texts.contains { $0.hasPrefix("Draft") },
                             detail: "the head's right side reads \(head). "),
            DesignScoreCheck("D4", ok: words.texts.contains { $0.hasPrefix("Ran ") } && words.fields + words.times == 0 && changes.isEmpty
                                && !words.buttons.contains { $0.contains(fixture.due) },
                             detail: "the times are drawn with \(words.times) controls, beside \(words.fields) fields; "
                                + "the controls that change it are \(changes). "),
        ]
    }

    private static func checks(_ draws: String, now: Drawn, specs: Specs,
                               settled: Settled) throws -> [DesignScoreCheck] {
        let fixture = specs.fixture
        if let id = readChecks[draws] {
            let problems = try #require(now.problems[draws])
            let line = try Words(try footLine(problems))
            let name = draws == "notRecorded" ? "Send not recorded" : "Send unconfirmed"
            let box = try Words(try reading(problems))
            let reads = try #require(box.besides.first)
            let why = " (the disk is full)"
            let read = said(draws == "notRecorded" ? reads.replacingOccurrences(of: why, with: "") : reads, as: id, by: settled)
            let saysWhy = draws != "notRecorded" || reads.contains("could not record it as sent" + why + ".")
            return [DesignScoreCheck(id, ok: read.ok && saysWhy && line.texts.first == name && line.buttons == [RailFoot.readWord],
                                     detail: "the foot's line reads \(line.texts); Read: " + read.detail)]
        }
        if draws == "row" {
            let words = try Words(row(now, in: specs.row))
            let ages = words.texts.filter { $0.hasSuffix("d") && Int($0.dropLast()) != nil }
            return [DesignScoreCheck("D6", ok: words.texts.contains(fixture.inTheList.client)
                                        && words.texts.contains(fixture.inTheList.number)
                                        && words.buttons == ["Did it go?"] && ages.isEmpty,
                                     detail: "the row reads \(words.texts), pressing \(words.buttons). ")]
        }
        guard let presenter = now.screens[draws] else { return [] }
        let words = try Words(view(presenter, now: now))
        let foot = words.buttons.filter(footWords.contains)
        let dated = words.saying("Dated \(fixture.dated)") != nil && words.saying(fixture.due) != nil
        if let id = bandChecks[draws] {
            let quiet = try view(presenter, now: now).inspect().findAll(QuietFootWord.self).count
            return meanwhile(words, fixture) + [
                said(words.saying("may have gone out"), as: id, by: settled),
                DesignScoreCheck("D1", ok: foot == ["Mark unsent"] && quiet == 1 && dated,
                                 detail: "the foot offers \(foot), \(quiet) of them quiet. "),
            ]
        }
        switch draws {
        case "mayHaveGoneOut notFound asking":
            let panel = question(now)
            let asked = try Words(AskingPanel(content: panel, press: { _ in }))
            let wanted = "Invoice \(fixture.number) goes back to being a draft and keeps its number. If it did reach "
                + "the client, sending it again sends the same invoice twice."
            return meanwhile(words, fixture).filter { $0.id == "D3" } + [
                said(words.saying("may have gone out"), as: "D2", by: settled),
                DesignScoreCheck("D12", ok: asked.besides == ["Mark unsent?", wanted]
                                    && settled.checks["D12"]?.contains(wanted) == true
                                    && asked.buttons == ["Cancel", "Mark unsent"]
                                    && panel.actions.last?.look == .destructive,
                                 detail: "the panel reads \(asked.besides) with \(asked.buttons). "),
            ]
        case "foundButNotRecorded":
            let band = words.saying("could not record it")
            return meanwhile(words, fixture) + [
                DesignScoreCheck("D20", ok: isTheWholeBand(band, of: "D20", then: ", and the foot reads Dated \(fixture.dated), "
                                    + "due \(fixture.due) with no action.", in: settled)
                                    && foot.isEmpty && dated,
                                 detail: "the band reads \"\(band ?? "nothing")\"; the foot offers \(foot). "),
            ]
        case "found":
            let band = words.saying("Correction to invoice")
            return [DesignScoreCheck(
                "D8", ok: isTheWholeBand(band, of: "D8", then: " with Remind; \(fixture.found.extra.name) reads "
                    + "\(fixture.found.extra.amount) and the total \(fixture.found.figures.total); the foot offers "
                    + "Discard correction and Review.", in: settled)
                    && words.texts.contains(fixture.found.extra.amount) && words.follows("Total", fixture.found.figures.total)
                    && foot.contains("Remind") && Array(words.buttons.suffix(2)) == ["Discard correction", "Review"],
                detail: "the band reads \"\(band ?? "nothing")\"; the total is \(fixture.found.figures.total): "
                    + "\(words.follows("Total", fixture.found.figures.total)); the foot offers \(foot). ")]
        case "foundWithChargesNotKept":
            let band = words.saying("was marked unsent")
            return [DesignScoreCheck(
                "D21", ok: isTheWholeBand(band, of: "D21", then: ", followed by Open the PDF that went; the total reads "
                    + "\(fixture.found.figures.total) and the foot is a sent invoice's.", in: settled)
                    && words.buttons.contains("Open the PDF that went")
                    && words.follows("Total", fixture.found.figures.total)
                    && foot.contains("Record a payment") && !foot.contains("Mark unsent"),
                detail: "the band reads \"\(band ?? "nothing")\"; the buttons read \(words.buttons). ")]
        default:
            return []
        }
    }

    private static let pictured = ["mayHaveGoneOut notFound", "mayHaveGoneOut notYet", "mayHaveGoneOut notFoundLongAgo",
                                   "mayHaveGoneOut numberShared", "mayHaveGoneOut notFound asking", "foundButNotRecorded",
                                   "found", "foundWithChargesNotKept"]

    @Test("each state is pictured at the ordinary window and at 868, light and dark, for a person to look at")
    func pictures() async throws {
        guard let named = ProcessInfo.processInfo.environment["OVATION_SHOT_DIR"], !named.isEmpty else {
            print("LOST FIRST SEND SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        let directory = URL(fileURLWithPath: named)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let specs = try Specs()
        try await Self.withDocuments { documents in
            let now = try await Self.drawn(specs.fixture, documents: documents)
            let views = try Self.pictured.map { draws in
                (draws, AnyView(Self.view(try #require(now.screens[draws]), now: now, asking: draws.hasSuffix("asking"))))
            } + [("list", AnyView(InvoiceListView(presenter: now.list, heldMoney: nil, selected: .constant(nil),
                                                  open: { _ in })))]
                + now.problems.map { ($0.key + " read", AnyView(try Self.reading($0.value))) }
            for (name, view) in views {
                for width in [CGFloat(1_064), 868] {
                    let size = CGSize(width: width - OvationWindow.railWidth, height: 560)
                    for (scheme, called) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                        let file = "\(name.replacingOccurrences(of: " ", with: "-"))-\(Int(width))-\(called).png"
                        try OffscreenShot.capture(view, size: size, scheme: scheme, to: directory.appending(path: file))
                    }
                }
            }
        }
    }

    private static func withDocuments<T>(_ work: (URL) async throws -> T) async throws -> T {
        let documents = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        return try await work(documents)
    }

    @Test("the built specs name pictures of the design's own frames, and every decision it checks is on a frame or proven elsewhere")
    func readsTheSpecs() throws {
        let specs = try Specs()
        #expect(specs.invoice.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(specs.foot.slot == CGRect(x: 49, y: 918, width: 165, height: 19))
        #expect(specs.row.slot == CGRect(x: 236, y: 718, width: 856, height: 40))

        let settled = try Settled(beside: specs.invoice)
        #expect(settled.frames.map(\.id) == (1...14).map { "f\($0)" })
        #expect(settled.frames.allSatisfy { CGFloat($0.width) == ($0.chrome == "invoice" ? specs.invoice : specs.foot).chromeSize.width })
        #expect(Set(settled.decisions.values.joined()) == Set(Self.builtHere))
        #expect(settled.elsewhere == ["D7", "D9", "D10", "D11"])
    }

    @Test("the check that nothing on a lost send can be changed fails on the same invoice as a draft, whose times, lines and due date can")
    func d4CanFail() async throws {
        let specs = try Specs()
        try await Self.withDocuments { documents in
            let now = try await Self.drawn(specs.fixture, documents: documents)
            let world = try Self.concert(specs.fixture, prints: specs.fixture.extra.amount, keepingCharges: true)
            let lost = try Words(Self.view(try Self.screen(world, at: now.now), now: now))
            try await SendSettler(modelContainer: world.container).markNotSent(world.id)
            let draft = try Words(Self.view(try Self.screen(world, at: now.now), now: now))

            let d4 = { (words: Words) in Self.meanwhile(words, specs.fixture).first { $0.id == "D4" } }
            #expect(d4(lost)?.ok == true)
            #expect(d4(draft)?.ok == false)
            #expect(draft.times == 2)
            #expect(draft.buttons.contains("Review"), "a Review the foot offers is not read as a button, so D20 could not see it")
            #expect(draft.buttons.contains("Add a line"))
            #expect(draft.buttons.contains(specs.fixture.due))
            #expect(lost.texts.contains { $0.contains(specs.fixture.due) })
            #expect(!lost.buttons.contains { $0.contains(specs.fixture.due) })
        }
    }

    @Test("every one of the fourteen frames is built, and meets each check the design makes on it")
    func drawsTheSettledScreens() async throws {
        let specs = try Specs()
        let settled = try Settled(beside: specs.invoice)
        try await Self.withDocuments { documents in
            let now = try await Self.drawn(specs.fixture, documents: documents)
            for frame in settled.frames {
                #expect(try Self.built(frame.draws, now: now, specs: specs) != nil, "\(frame.id) is not built")
                let met = try Self.checks(frame.draws, now: now, specs: specs, settled: settled)
                for id in settled.decisions[frame.id] ?? [] {
                    let check = met.first { $0.id == id }
                    #expect(check?.ok == true, "\(frame.id) \(id): \(check?.detail ?? "nothing checked it")")
                }
            }
        }
    }

    @Test("a first send that may have gone out as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so a lost first send was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let specs = try Specs()
        let settled = try Settled(beside: specs.invoice)
        let frames = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0) })
        try await Self.withDocuments { documents in
            let now = try await Self.drawn(specs.fixture, documents: documents)
            var unread: [String] = []
            try DesignScoreCapture.capture(
                folder: folder,
                build: "InvoiceScreenView, InvoiceListLine and RailFootLine for a first send that may have gone out",
                view: { id in
                    guard let frame = frames[id] else { return specs.invoice.framed(Color.clear) }
                    let spec = ["list": specs.foot, "row": specs.row][frame.chrome] ?? specs.invoice
                    let view = (try? Self.built(frame.draws, now: now, specs: specs)).flatMap { $0 }
                    return spec.framed(view ?? AnyView(Color.clear))
                },
                checks: { id in
                    var checks: [DesignScoreCheck] = []
                    do {
                        checks = try Self.checks(frames[id]?.draws ?? "", now: now, specs: specs, settled: settled)
                    } catch {
                        unread.append("\(id): \(error)")
                    }
                    let unbuilt = (settled.decisions[id] ?? []).filter { decision in
                        !checks.contains { $0.id == decision }
                    }
                    return checks + unbuilt.map { DesignScoreCheck($0, ok: false, detail: "not read by this suite") }
                })
            #expect(unread.isEmpty, "a frame could not be read: \(unread)")
        }
    }
}

private extension InvoiceScreenPresenter {
    var lostNumber: Int64? {
        guard case .lost(let lost)? = firstSend else { return nil }
        return lost.number
    }
}
