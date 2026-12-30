import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct HoursAndRateFixture: Decodable {
    struct Written: Decodable {
        let name: String
        let rate: String
        let amount: String
    }
    struct Sums: Decodable {
        struct Row: Decodable {
            let label: String
            let figure: String
        }
        let rows: [Row]
    }
    let client: String
    let choose: String
    let state: String
    let askDate: String
    let date: String
    let due: String
    let waitsOnDate: String
    let waitsOnHours: String
    let hourly: String
    let rate: String
    let typed: String
    let written: Written
    let sums: Sums
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct HoursAndRateDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/HoursAndRate/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/HoursAndRate/settled.json"

    private static let noon = Date(timeIntervalSince1970: 1_800_032_400)
    private static let today = BusinessDate.stamping(noon)

    enum Moment: String, CaseIterable {
        case justOpened = "f1", hoursLeft = "f2", done = "f3"

        var decisions: [String] { self == .done ? ["D3", "D4", "D5"] : ["D1", "D2", "D3", "D4"] }
    }

    /// The fixture's invoice in a store of its own, which the presenter's types are read from.
    @MainActor
    struct Shown {
        let container: ModelContainer
        let presenter: InvoiceScreenPresenter
        let line: LineBeingAdded?
    }

    private static func shown(_ moment: Moment, _ fixture: HoursAndRateFixture) async throws -> Shown {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let client = Client(name: fixture.client, taxStatus: .notExempt)
        client.setEmail("office@cedarhillyo.example")
        context.insert(client)
        for type in ServiceType.startingList() { context.insert(type) }
        let day = moment == .justOpened ? nil : try #require(BusinessCalendar.day(forKey: "2027-01-15"))
        let invoice = Invoice.draft(for: client, kind: .fromScratchBeforeItHasALine, workDay: day,
                                    at: Pricing.standardHourlyRate, createdOn: today)
        if day != nil { invoice.dueDate = try #require(BusinessCalendar.day(forKey: "2027-01-31")) }
        context.insert(invoice)
        try context.save()

        func screen() throws -> InvoiceScreenPresenter {
            let reader = ModelContext(container)
            let stored = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first)
            return InvoiceScreenPresenter(invoice: stored, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                          serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()),
                                          clients: try reader.fetch(FetchDescriptor<Client>()), documentsRoot: nil)
        }
        let opened = try screen()
        var line = try #require(opened.lineItOpensWith, "a new invoice opened with no line")
        guard moment == .done else { return Shown(container: container, presenter: opened, line: line) }
        line.hours = fixture.typed
        let written = try #require(line.written, "the hours typed cannot be charged")
        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: written.type, price: written.price, to: invoice.persistentModelID, on: today)
        return Shown(container: container, presenter: try screen(), line: nil)
    }

    private static func view(_ shown: Shown) -> InvoiceScreenView {
        InvoiceScreenView(presenter: shown.presenter, close: {}, changeFromScratch: { _ in }, openClients: {},
                          addLine: { _, _ in }, createType: { _, _ in }, lineBeingAdded: shown.line,
                          review: {}, history: .init(isOpen: false, marked: [], toggle: {}),
                          editingDraft: .init(change: { _ in }, askToRemoveShoot: { _, _ in }))
    }

    private static func texts(_ view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    private static func row(_ shown: Shown) -> AddingLineRow? {
        shown.line.map { line in
            AddingLineRow(line: .constant(line), types: InvoiceScreenView.typeRows(for: shown.presenter.serviceTypes),
                          askNewType: {}, choose: { _ in }, commit: {}, escape: {},
                          columns: (66, 92, 96, 14, 24))
        }
    }

    private static func checks(_ moment: Moment, _ shown: Shown,
                               _ fixture: HoursAndRateFixture) throws -> [DesignScoreCheck] {
        let screen = view(shown)
        let words = try texts(screen)
        let fields = try row(shown).map { try $0.inspect().findAll(ViewType.TextField.self) } ?? []
        let labels = try fields.map { try $0.accessibilityLabel().string() }
        let typed = try fields.map { try $0.input() }
        let heading = try screen.inspect().find(FromScratchHeading.self).findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        let date = moment == .justOpened ? fixture.askDate : fixture.date
        let waits = [fixture.waitsOnDate, fixture.waitsOnHours].filter(words.contains)
        let expected = moment == .justOpened ? [fixture.waitsOnDate] : moment == .hoursLeft ? [fixture.waitsOnHours] : []
        let line = shown.presenter.lines.first
        let all = [
            DesignScoreCheck("D1", ok: labels == ["Hours", "Rate"], detail: "the row's fields are \(labels)"),
            DesignScoreCheck("D2", ok: shown.line?.chosen?.name == fixture.hourly && typed == ["", fixture.rate]
                                 && words.contains("Cancel"),
                             detail: "the row reads \(shown.line?.chosen?.name ?? "nothing") with \(typed) in its fields"),
            DesignScoreCheck("D3", ok: heading == [fixture.choose, date], detail: "the heading offers \(heading)"),
            DesignScoreCheck("D4", ok: waits == expected, detail: "the foot waits on \(waits)"),
            DesignScoreCheck("D5", ok: line?.amount == fixture.written.amount && words.contains(fixture.written.rate)
                                 && words.contains("2.0") && words.contains("Add a line")
                                 && line?.changes != nil
                                 && fixture.sums.rows.allSatisfy { words.contains($0.figure) },
                             detail: "the written row reads \(words)"),
        ]
        return all.filter { moment.decisions.contains($0.id) }
    }

    @Test("the built spec names the picture of the design's own window, and the settled design's frames and decisions are the ones drawn here")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        let repository = spec.fixtureURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let settled = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: repository.appending(path: Self.settledPath))) as? [String: Any])
        let frames = try #require(settled["frames"] as? [[String: Any]])
        #expect(frames.map { $0["id"] as? String } == Moment.allCases.map(\.rawValue))
        let decisions = try #require(settled["decisions"] as? [[String: Any]])
        for moment in Moment.allCases {
            let onFrame = decisions.filter { ($0["frames"] as? [String])?.contains(moment.rawValue) == true }
                .compactMap { $0["id"] as? String }
            #expect(onFrame == moment.decisions)
        }
    }

    @Test("the screen drawn for the score keeps each decision", arguments: Moment.allCases)
    func keepsTheDecisions(_ moment: Moment) async throws {
        let fixture = try DesignScoreSpec(Self.specPath).fixture(HoursAndRateFixture.self)
        let shown = try await Self.shown(moment, fixture)

        for check in try Self.checks(moment, shown, fixture) {
            #expect(check.ok, "\(check.id): \(check.detail)")
        }
    }

    @Test("an invoice made by hand as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the invoice was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(HoursAndRateFixture.self)
        var drawn: [String: (view: AnyView, checks: [DesignScoreCheck], held: Shown)] = [:]
        for moment in Moment.allCases {
            let shown = try await Self.shown(moment, fixture)
            drawn[moment.rawValue] = (spec.framed(Self.view(shown)), try Self.checks(moment, shown, fixture), shown)
        }
        let frames = drawn
        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView on an invoice made by hand",
            view: { id in frames[id]?.view ?? AnyView(EmptyView()) },
            checks: { id in frames[id]?.checks ?? [] })
    }
}
