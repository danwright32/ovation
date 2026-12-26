import Foundation
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct DepositsFixture: Decodable {
    struct Figures: Decodable {
        let subtotal: String?
        let tax: String?
        let total: String?
    }
    struct Paid: Decodable {
        let on: String
        let method: String
        let amount: String
    }
    struct Money: Decodable {
        let figures: Figures
        let paid: Paid?
        let owedOnceSent: String?
        let reviewWaitsOn: String?
    }
    struct Draft: Decodable {
        let client: String
        let shootName: String
        let shootDate: String
        let venue: String
        let due: String
    }
    struct Sheet: Decodable {
        let received: String
        let method: String
        let onTheDraft: String
        let fromTheClient: String
    }
    struct Named: Decodable {
        let name: String
        let held: String?
    }
    struct Arrival: Decodable {
        let what: String
        let amount: String
    }
    struct Line: Decodable {
        let number: String?
        let shoot: String
        let date: String
        let amount: String?
        let said: String?
        let deleted: Bool?
    }
    struct Page: Decodable {
        let goesTo: String
        let bookedBy: String?
        let tax: String
        let held: String?
        let arrivals: [Arrival]?
        let referral: String?
        let invoices: [Line]
    }
    struct Row: Decodable {
        let client: String
        let shoot: String
        let date: String
        let amount: String
    }
    let draft: Draft
    let drafts: [String: Money]
    let sheet: Sheet
    let clients: [Named]
    let pages: [String: Page]
    let inTheList: Row
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DepositsDesignScoreTests {

    static let folder = "OvationHostedTests/DesignScore/Deposits/"
    static let builtHere = ["D1", "D2", "D3", "D4", "D5", "D6", "D7", "D8"]
    static let provenElsewhere = ["D9", "D10"]

    private static let noon = Date(timeIntervalSince1970: 1_790_956_800)
    private static let today = BusinessDate.stamping(noon)

    private struct Settled {
        struct Variant: Decodable, Equatable {
            var invoice: String?
            var client: String?
            var row: Bool?
            var sheet: Bool?
        }
        struct Frame: Decodable {
            let id: String
            let chrome: String
            let width: Int
            let variant: Variant
        }
        struct Decision: Decodable {
            let id: String
            let frames: [String]?
            let verify: String?
        }
        private struct Record: Decodable {
            let frames: [Frame]
            let decisions: [Decision]
        }
        let frames: [Frame]
        let decisions: [Decision]

        @MainActor
        init(beside spec: DesignScoreSpec) throws {
            let record = try JSONDecoder().decode(Record.self, from: Data(
                contentsOf: spec.fixtureURL.deletingLastPathComponent().appending(path: "settled.json")))
            (frames, decisions) = (record.frames, record.decisions)
        }

        func decided(on frame: String) -> [String] {
            decisions.filter { $0.frames?.contains(frame) == true }.map(\.id)
        }
    }

    @MainActor
    private struct Specs {
        let invoice: DesignScoreSpec
        let clients: DesignScoreSpec
        let list: DesignScoreSpec
        let fixture: DepositsFixture

        init() throws {
            invoice = try DesignScoreSpec(folder + "built-invoice.json")
            clients = try DesignScoreSpec(folder + "built-clients.json")
            list = try DesignScoreSpec(folder + "built-list.json")
            fixture = try invoice.fixture(DepositsFixture.self)
        }

        func named(_ chrome: String) throws -> DesignScoreSpec {
            try #require(["invoice": invoice, "clients": clients, "list": list][chrome], "no window called \(chrome)")
        }
    }

    private static func day(_ said: String) throws -> BusinessDate {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = (said.split(separator: " ").count == 2 ? said + " 2026" : said).split(separator: " ")
        try #require(parts.count == 3, "\(said) is not a day")
        let month = try #require(months.firstIndex(of: String(parts[1])), "\(said) names no month")
        let date = try #require(Int(parts[0]), "\(said) names no date")
        let key = String(format: "%@-%02d-%02d", String(parts[2]), month + 1, date)
        return try #require(BusinessCalendar.day(forKey: key), "\(said) is no day")
    }

    private static func money(_ said: String) throws -> Money {
        Money(cents: try #require(Int64(said.filter(\.isNumber)), "\(said) is not money"))
    }

    private static func pay(_ amount: Money, received: BusinessDate, over: Money = .zero, on invoice: Invoice?,
                            by client: Client, in context: ModelContext) {
        let payment = Payment(client: client, amount: amount + over, method: .zelle, receivedOn: received)
        context.insert(payment)
        guard let invoice else { return }
        context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: amount, allocatedOn: received,
                                         source: .recordedWithThePayment))
    }

    private static func draft(_ fixture: DepositsFixture, _ state: DepositsFixture.Money) throws -> Invoice {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: fixture.draft.client, taxStatus: .notExempt)
        client.setEmail("bookings@juniperrow.example")
        context.insert(client)
        let shot = try day(fixture.draft.shootDate)
        let invoice = Invoice.draft(for: client, kind: .fromABooking, workDay: shot, at: Money(dollars: 250),
                                    createdOn: today)
        context.insert(invoice)
        invoice.dueDate = try day(fixture.draft.due)
        let shoot = Shoot(name: fixture.draft.shootName, when: .dayOnly(shot), venue: fixture.draft.venue)
        invoice.add(shoot)
        let isTimed = state.figures.total != nil
        if isTimed {
            shoot.shotFrom = ClockTime("18:00")
            shoot.shotUntil = ClockTime("22:00")
        }
        let line = LineItem.hourly(hours: Hours(whole: 4), at: Money(dollars: 250),
                                   describedAs: fixture.draft.shootName, for: shoot)
        if !isTimed { line.hours = nil }
        invoice.add(line)
        if let paid = state.paid {
            pay(try money(paid.amount), received: try day(paid.on), on: invoice, by: client, in: context)
        }
        try context.save()
        return invoice
    }

    private struct Clients {
        let container: ModelContainer
        let presenter: ClientsPresenter
        let ids: [String: UUID]
    }

    private static func clients(_ fixture: DepositsFixture) throws -> Clients {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        var ids: [String: UUID] = [:]
        for named in fixture.clients {
            let page = fixture.pages[named.name]
            let client = Client(name: named.name, taxStatus: .notExempt)
            client.setEmail(page?.bookedBy ?? page?.goesTo ?? "office@\(named.name.filter(\.isLetter).lowercased()).example")
            if page?.bookedBy != nil { client.setContractEmail(page?.goesTo) }
            context.insert(client)
            ids[named.name] = client.id
            for arrival in page?.arrivals ?? [] where arrival.what.hasPrefix("Deposit received ") {
                pay(try money(arrival.amount),
                    received: try day(String(arrival.what.dropFirst("Deposit received ".count))),
                    on: nil, by: client, in: context)
            }
            if page == nil, let held = named.held {
                pay(try money(held), received: today, on: nil, by: client, in: context)
            }
            if page?.referral != nil {
                context.insert(ReferralLedgerEntry(client: client, hours: Hours(whole: 3), occurredOn: today,
                                                   earnedFromBookingKey: "a booking", note: nil))
            }
            for line in page?.invoices ?? [] {
                try store(line, for: client, overpaid: page?.arrivals ?? [], in: context)
            }
            if page?.tax == "Not recorded" { client.taxStatus = .neverRecorded }
        }
        try context.save()
        let presenter = ClientsPresenter(clients: try context.fetch(FetchDescriptor<Client>()))
        return Clients(container: container, presenter: presenter, ids: ids)
    }

    private static func store(_ line: DepositsFixture.Line, for client: Client,
                              overpaid: [DepositsFixture.Arrival], in context: ModelContext) throws {
        let day = try day(line.date)
        if line.deleted == true {
            let invoice = Invoice.draft(for: client, kind: .fromABooking, workDay: day, at: Money(dollars: 250),
                                        createdOn: day)
            context.insert(invoice)
            let shoot = Shoot(name: line.shoot, when: .dayOnly(day), venue: nil)
            shoot.bookingKey = UUID().uuidString
            invoice.add(shoot)
            invoice.closure = .deleted(on: today, reason: "")
            return
        }
        let total = try money(try #require(line.amount))
        let beforeTax = Money(dollars: Int64((Double(total.cents) / 108.875).rounded()))
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: day, hourlyRate: Money(dollars: 250),
                              taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let number = try #require(line.number)
        invoice.number = try #require(Int64(number), "\(number) is not an invoice's number")
        let shoot = Shoot(name: line.shoot, when: .dayOnly(day), venue: nil)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("20:00")
        invoice.add(shoot)
        invoice.add(LineItem.flat(beforeTax, describedAs: line.shoot))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: noon))
        guard line.said == "Paid" else { return }
        let over = overpaid.first { $0.what == "Overpaid on invoice \(line.number ?? "")" }
        pay(total, received: day, over: try over.map { try money($0.amount) } ?? .zero, on: invoice, by: client,
            in: context)
    }

    private struct Drawn {
        let drafts: [String: Invoice]
        let clients: Clients
        let row: InvoiceListPresenter.Row
    }

    private static func drawn(_ fixture: DepositsFixture) throws -> Drawn {
        let drafts = try fixture.drafts.mapValues { try draft(fixture, $0) }
        let list = InvoiceListPresenter(invoices: [try #require(drafts["part"])], heldMoney: [:], today: today,
                                        sendsUnderWay: [], foundNotRecorded: [])
        return Drawn(drafts: drafts, clients: try clients(fixture),
                     row: try #require(list.bands.flatMap(\.rows).first))
    }

    private static func screen(_ invoice: Invoice) -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                               documentsRoot: nil)
    }

    private static func view(_ presenter: InvoiceScreenPresenter) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: presenter, close: {}, setTime: { _, _, _ in }, setDueDate: { _ in },
            addLine: { _, _ in }, createType: { _, _ in },
            payment: .init(isOpen: false, open: {}, record: { _ in }, close: {}, markCleared: { _ in }),
            review: {}, history: .init(isOpen: false, marked: [], toggle: {}, openPDF: { _ in }))
    }

    private static func view(_ client: String, _ clients: Clients) -> ClientsView {
        ClientsView(presenter: clients.presenter, selected: .constant(clients.ids[client]),
                    writeTax: { _, _ in nil }, writeTerm: { _, _ in nil }, acknowledgeShared: { _ in nil },
                    open: { _ in }, recordPayment: { _ in }, draftAgain: { _ in nil })
    }

    private static func sheet(headed heading: String, amount: String, _ fixture: DepositsFixture) throws -> PaymentSheet {
        PaymentSheet(starts: .init(amount: amount, received: try day(fixture.sheet.received),
                                   method: try #require(PaymentMethod(rawValue: fixture.sheet.method.lowercased())),
                                   heading: heading),
                     refused: nil, isRecording: false, record: { _ in }, close: {})
    }

    private static func starts(_ variant: Settled.Variant, _ now: Drawn) throws -> InvoiceScreenPresenter.PaymentStart {
        if let client = variant.client {
            let page = try #require(now.clients.ids[client].flatMap { now.clients.presenter.pages[$0] })
            return ClientDeposit(for: page, today: today).starts
        }
        let draft = try #require(now.drafts[variant.invoice ?? ""])
        return try #require(screen(draft).paymentStarts)
    }

    private static func built(_ variant: Settled.Variant, _ now: Drawn, _ specs: Specs) throws -> AnyView {
        let fixture = specs.fixture
        if variant.row == true {
            return AnyView(InvoiceListLine(
                row: now.row, idle: true,
                shootUnderneath: OvationWindow.putsShootUnderneath(listWidth: specs.list.slot.width),
                selected: .constant(nil), open: { _ in }, review: { _ in }, remind: { _ in }).ovationAppearance())
        }
        let under: AnyView
        if let client = variant.client {
            under = AnyView(view(client, now.clients))
        } else {
            under = AnyView(view(screen(try #require(now.drafts[variant.invoice ?? ""]))))
        }
        guard variant.sheet == true else { return under }
        let typed = variant.client == nil ? fixture.sheet.onTheDraft : fixture.sheet.fromTheClient
        let sheet = try sheet(headed: try starts(variant, now).heading, amount: typed, fixture)
        return AnyView(under.overlay { sheet })
    }

    private struct Words {
        let texts: [String]
        let buttons: [String]

        @MainActor
        init(_ view: some View) throws {
            let drawn = try view.inspect()
            texts = drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            buttons = drawn.findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
        }

        func reads(_ run: [String]) -> Bool {
            texts.indices.contains { Array(texts[$0...].prefix(run.count)) == run }
        }

        func after(_ word: String, _ count: Int) -> [String] {
            texts.lastIndex(of: word).map { Array(texts[$0...].prefix(count + 1)) } ?? []
        }
    }

    private static func checks(_ variant: Settled.Variant, _ now: Drawn, _ fixture: DepositsFixture) throws
        -> [DesignScoreCheck] {
        if variant.row == true { return [listRow(now, fixture)] }
        if let client = variant.client { return try onAClientsPage(client, variant, now, fixture) }
        let draft = try #require(now.drafts[variant.invoice ?? ""])
        let screen = view(screen(draft))
        let words = try Words(screen)
        let foot = words.texts.filter { ["Record a payment", "Review"].contains($0) }
        let quiet = try screen.inspect().findAll(QuietFootWord.self).compactMap { try? $0.actualView().word }
        var met = [DesignScoreCheck(
            "D1", ok: foot == ["Record a payment", "Review"] && quiet == ["Record a payment"]
                && words.buttons.contains("Record a payment"),
            detail: "the foot offers \(foot), of them quiet \(quiet). ")]
        if let paid = fixture.drafts[variant.invoice ?? ""]?.paid,
           let figures = fixture.drafts[variant.invoice ?? ""]?.figures {
            let wanted = ["Total", figures.total ?? "", "Paid \(paid.on) by \(paid.method)", "-" + paid.amount,
                          "Outstanding", fixture.drafts[variant.invoice ?? ""]?.owedOnceSent ?? ""]
            met.append(DesignScoreCheck("D2", ok: words.reads(wanted),
                                        detail: "the figures read \(words.after("Total", 5)). "))
        }
        if variant.sheet == true {
            let heading = try starts(variant, now).heading
            let sheet = try Words(try sheet(headed: heading, amount: "", fixture))
            met.append(DesignScoreCheck("D3", ok: heading == "Record a payment on this draft" && isTheSheet(sheet, heading),
                                        detail: "the sheet reads \(sheet.texts). "))
        }
        return met
    }

    private static func isTheSheet(_ words: Words, _ heading: String) -> Bool {
        words.texts.first == heading && ["Amount", "Received", "By"].allSatisfy(words.texts.contains)
            && Array(words.buttons.suffix(2)) == ["Cancel", "Record"]
    }

    private static func onAClientsPage(_ client: String, _ variant: Settled.Variant, _ now: Drawn,
                                       _ fixture: DepositsFixture) throws -> [DesignScoreCheck] {
        if variant.sheet == true {
            let starts = try starts(variant, now)
            let sheet = try Words(try sheet(headed: starts.heading, amount: starts.amount, fixture))
            return [DesignScoreCheck(
                "D5", ok: starts.heading == "Record a payment from \(client)" && starts.amount.isEmpty
                    && isTheSheet(sheet, starts.heading),
                detail: "the sheet opens on \"\(starts.amount)\" and reads \(sheet.texts). ")]
        }
        let page = try #require(fixture.pages[client])
        let words = try Words(view(client, now.clients))
        var met = [DesignScoreCheck(
            "D4", ok: words.reads([client, "Record a payment"])
                && words.texts.contains("Money held") == (page.held != nil),
            detail: "after the client's name the page reads \(words.after(client, 1)), "
                + "with money held: \(words.texts.contains("Money held")). ")]
        guard let deleted = page.invoices.first(where: { $0.deleted == true }) else { return met }
        let row = ["draft", deleted.shoot, deleted.date, "deleted", "Draft again"]
        let kept = page.invoices.filter { $0.deleted != true }
        let next = kept.first?.number ?? ""
        met.append(DesignScoreCheck("D6", ok: words.reads(row + [next]),
                                    detail: "the invoices read \(words.after("Invoices", 6)). "))
        met.append(DesignScoreCheck(
            "D7", ok: !words.reads(row + [ClientInvoiceRows.chevron])
                && kept.allSatisfy { words.reads([$0.amount ?? "", $0.said ?? "", ClientInvoiceRows.chevron]) },
            detail: "\(words.texts.filter { $0 == ClientInvoiceRows.chevron }.count) chevrons are drawn. "))
        return met
    }

    private static func listRow(_ now: Drawn, _ fixture: DepositsFixture) -> DesignScoreCheck {
        let row = now.row
        return DesignScoreCheck(
            "D8", ok: row.client == fixture.inTheList.client && row.shoot == fixture.inTheList.shoot
                && row.shootDate == fixture.inTheList.date && row.number == "draft"
                && row.amount == fixture.inTheList.amount && row.action == nil,
            detail: "the row reads \(row.client), \(row.shoot), \(row.shootDate), \(row.number), \(row.amount), "
                + "offering \(row.action ?? "nothing"). ")
    }

    @Test("the world holds the clients, the money and the invoices the design draws")
    func holdsWhatTheDesignDraws() throws {
        let fixture = try Specs().fixture
        let now = try Self.drawn(fixture)
        #expect(now.clients.presenter.rows.map(\.name) == fixture.clients.map(\.name))
        #expect(now.clients.presenter.rows.map(\.held) == fixture.clients.map { $0.held.map { "$" + $0 } })
        for (name, wanted) in fixture.pages {
            let page = try #require(now.clients.ids[name].flatMap { now.clients.presenter.pages[$0] })
            #expect(page.goesTo == wanted.goesTo && page.bookedBy == wanted.bookedBy)
            #expect(page.arrivals.map(\.words) == (wanted.arrivals ?? []).map(\.what))
            #expect(page.arrivals.map(\.amount) == (wanted.arrivals ?? []).map { "$" + $0.amount })
            #expect(page.referral == wanted.referral)
            #expect(page.invoices.map(\.number) == wanted.invoices.map { $0.number ?? "draft" })
            #expect(page.invoices.map(\.date) == wanted.invoices.map(\.date))
            #expect(page.invoices.map(\.amount) == wanted.invoices.map { $0.amount ?? "deleted" })
            #expect(page.invoices.filter { $0.deletedBooking == nil }.map(\.status) == wanted.invoices.compactMap(\.said))
        }
    }

    @Test("the built specs name pictures of the design's own frames, and every decision is on a frame or proven elsewhere")
    func readsTheSpecs() throws {
        let specs = try Specs()
        let settled = try Settled(beside: specs.invoice)
        #expect(settled.frames.map(\.id) == (1...8).map { "f\($0)" })
        for frame in settled.frames {
            #expect(CGFloat(frame.width) == (try specs.named(frame.chrome)).chromeSize.width)
        }
        #expect(settled.decisions.filter { $0.frames != nil }.map(\.id) == Self.builtHere)
        #expect(settled.decisions.filter { $0.verify == "elsewhere" }.map(\.id) == Self.provenElsewhere)
    }

    @Test("every frame of the design is built, and meets each check the design makes on it")
    func drawsTheSettledScreens() throws {
        let specs = try Specs()
        let settled = try Settled(beside: specs.invoice)
        let now = try Self.drawn(specs.fixture)
        for frame in settled.frames {
            _ = try Self.built(frame.variant, now, specs)
            let met = try Self.checks(frame.variant, now, specs.fixture)
            #expect(met.map(\.id).sorted() == settled.decided(on: frame.id).sorted(), "\(frame.id)")
            for check in met { #expect(check.ok, "\(frame.id) \(check.id): \(check.detail)") }
        }
    }

    @Test("recording a deposit and drafting a deleted booking again as built, drawn for the design score")
    func matchesTheSettledDesign() throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the deposit screens were not drawn. "
                + "scripts/design-score.sh draws them.")
            return
        }
        let specs = try Specs()
        let settled = try Settled(beside: specs.invoice)
        let now = try Self.drawn(specs.fixture)
        let frames = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0) })
        var unread: [String] = []
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView, ClientsView, PaymentSheet and InvoiceListLine for a deposit",
            view: { id in
                do {
                    let frame = try #require(frames[id])
                    return try specs.named(frame.chrome).framed(try Self.built(frame.variant, now, specs))
                } catch {
                    unread.append("\(id): \(error)")
                    return specs.invoice.framed(Color.clear)
                }
            },
            checks: { id in
                do {
                    return try Self.checks(try #require(frames[id]).variant, now, specs.fixture)
                } catch {
                    unread.append("\(id): \(error)")
                    return settled.decided(on: id).map { DesignScoreCheck($0, ok: false, detail: "not read. ") }
                }
            })
        #expect(unread.isEmpty, "a frame could not be read: \(unread)")
    }
}
