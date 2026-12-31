// ovation#1010. The built side of the date panel's design score, against
// docs/design/settled/date-panel.html:
//
//     bash scripts/design-score.sh date-panel --design docs/design/settled/date-panel.html
//
// THE DESIGN'S CHROME IS A CAPTURED PAGE, the settled invoice window, and a SwiftUI
// snapshot can only draw a picture's chrome. So DatePanel/chrome-picture.mjs draws
// the settled file's own first frame with the window's main area emptied, and
// writes that picture and the slot it measured into DatePanel/built.json, which is
// the spec this reads. DatePanel/settled.json is the round's own spec, kept beside
// it unchanged; the first test below holds the two to the same fixture and width.
//
// WHAT IS DRAWN IN THE SLOT IS THE SCREEN'S OWN COMPOSITION: the invoice screen
// with its correction waiting, and over it the sheet the screen floats a date panel
// in (`InvoiceScreenView.shootDaySheet`, `dateSheet`).
//
// THE BOOKED DAYS ARE READ FROM A STORE, the way the screen reads them: the
// fixture's client has shoots booked on 8, 22 and 29 August, and the panel is
// handed what `InvoiceScreenPresenter.bookings` made of them. The concert's
// booking is stored WITH ITS TIMES, 7:00 to 9:00 PM, as the design names it.
//
// TEXT DOES NOT MATCH ACROSS ENGINES (ovation#760 measured one line at 96.9%), so
// the picture half of a panel made of words cannot reach 100% however it is built.
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// The round's committed data, the same file the settled design's builder draws.
struct DatePanelFixture: Decodable {
    let number: String
    let shootName: String
    let shootDate: String
    let venue: String
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DatePanelDesignScoreTests {

    static let specPath = "OvationHostedTests/DesignScore/DatePanel/built.json"
    static let settledPath = "OvationHostedTests/DesignScore/DatePanel/settled.json"

    /// The decisions the settled design checks on a frame, all read here. D6 and D7
    /// are proven by `DatePanelTests`, and D8 by the picture.
    static let builtHere = ["D1", "D2", "D3", "D4", "D5"]

    /// The days of August the fixture's client has a shoot booked.
    static let bookedDays = ["2026-08-08", "2026-08-22", "2026-08-29"]

    /// What the settled design's own spec says of its frames and decisions.
    @MainActor
    private struct Settled {
        /// Each frame's id and the day of August it draws picked.
        let frames: [(id: String, day: Int)]
        /// The decisions checked on each frame, by the frame's id.
        let decisions: [String: [String]]
        let fixture: String
        let widths: [Int]

        init(beside spec: DesignScoreSpec) throws {
            let repository = spec.fixtureURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let read = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: repository.appending(path: DatePanelDesignScoreTests.settledPath)))
                as? [String: Any])
            let listed = try #require(read["frames"] as? [[String: Any]])
            frames = listed.compactMap { frame in
                guard let id = frame["id"] as? String,
                      let day = (frame["variant"] as? [String: Any])?["day"] as? Int else { return nil }
                return (id, day)
            }
            widths = listed.compactMap { $0["width"] as? Int }
            var checked: [String: [String]] = [:]
            for decision in try #require(read["decisions"] as? [[String: Any]]) {
                guard let id = decision["id"] as? String else { continue }
                for frame in decision["frames"] as? [String] ?? [] { checked[frame, default: []].append(id) }
            }
            decisions = checked
            fixture = try #require(read["fixture"] as? String)
        }
    }

    /// The fixture's invoice with its correction waiting, in a store where its
    /// client has the three bookings.
    private struct Booked {
        let screen: InvoiceScreenPresenter
        let shootDay: InvoiceScreenPresenter.Correcting.ShootDay
    }

    private static func instant(_ written: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: written))
    }

    private static func booked(_ fixture: DatePanelFixture) async throws -> Booked {
        let world = try CorrectionScreenTests.world(year: 2026, venue: fixture.venue)
        let writer = ModelContext(world.container)
        let client = try #require(try writer.fetch(FetchDescriptor<Client>()).first)
        let concert = try #require(try writer.fetch(FetchDescriptor<Shoot>()).first { $0.name == fixture.shootName })
        concert.bookingKey = "concert"
        // 7:00 to 9:00 PM on 29 Aug in New York.
        concert.when = try #require(ShootWhen(startsAt: try instant("2026-08-29T23:00:00Z"),
                                              endsAt: try instant("2026-08-30T01:00:00Z")))
        for (key, name) in [("2026-08-08", "Open rehearsal"), ("2026-08-22", "Dress rehearsal")] {
            let day = try #require(BusinessCalendar.day(forKey: key))
            let draft = Invoice(client: client, kind: .photography, invoiceDate: day,
                                hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            writer.insert(draft)
            let shoot = Shoot(name: name, when: .dayOnly(day), venue: nil)
            shoot.bookingKey = "booking on \(key)"
            draft.add(shoot)
        }
        try writer.save()

        try await world.make(.open)
        let shoot = try #require(try world.corrections().first?.charges.shoots.first)
        try await world.make(.endTime(shoot: shoot.id, try #require(ClockTime("21:00"))))
        let reader = ModelContext(world.container)
        let wanted = try #require(Int64(fixture.number), "the fixture's number is not a number")
        let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first { $0.number == wanted })
        let screen = InvoiceScreenPresenter(
            invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: CorrectionScreenTests.today,
            serviceTypes: try reader.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil)
        let facts = try #require(screen.correction, "the invoice was read with no correction waiting")
        return Booked(screen: screen, shootDay: try #require(facts.shootDays.first))
    }

    /// `day` of August 2026 as the screen writes a day.
    private static func written(_ day: Int) throws -> String {
        let key = String(format: "2026-08-%02d", day)
        return try #require(BusinessCalendar.day(forKey: key).flatMap(BusinessCalendar.shortDate))
    }

    /// The panel with `day` picked, holding what the screen read of the bookings.
    private static func panel(_ now: Booked, picking day: Int) throws -> AnotherDatePanel {
        AnotherDatePanel(asks: .shootDay, due: try written(day), example: now.shootDay.example,
                         booked: now.screen.bookings, refused: nil, save: { _ in }, close: {})
    }

    /// The invoice screen under the panel, as the app builds it for an invoice it holds.
    /// THE HISTORY WORD IS DRAWN CLOSED, because the shell always hands the screen a
    /// pane and the settled design's header shows it; with no pane the screen draws no
    /// History word, and the picture compared two headers that differed outside the
    /// panel (ovation#1084).
    private static func screen(_ now: Booked) -> InvoiceScreenView {
        InvoiceScreenView(
            presenter: now.screen, close: {}, resend: { _ in },
            history: InvoiceScreenView.HistoryControls(isOpen: false, marked: [], toggle: {}),
            correcting: .init(change: { _ in }, askToDiscard: {}, review: {},
                              askWentOut: {}, askDidNotGoOut: {}, askToRemoveShoot: { _ in }))
    }

    /// The invoice screen with the date panel floated over it. The shoot's own day
    /// is the sheet the screen opens; any other day is the same sheet once that
    /// day is picked in it.
    private static func built(_ now: Booked, picking day: Int) throws -> AnyView {
        let screen = Self.screen(now)
        if try written(day) == now.shootDay.day {
            let sheet = InvoiceScreenView.shootDaySheet(now.shootDay, booked: now.screen.bookings,
                                                        change: { _ in }, close: {})
            return AnyView(ZStack { screen; sheet })
        }
        let sheet = InvoiceScreenView.dateSheet(try panel(now, picking: day))
        return AnyView(ZStack { screen; sheet })
    }

    /// The settled design's checks for the frame that draws `day` picked, read off
    /// the drawn panel.
    private static func checks(_ now: Booked, picking day: Int,
                               fixture: DatePanelFixture) throws -> [DesignScoreCheck] {
        let panel = try panel(now, picking: day)
        let words = try DatePanelTests.texts(panel)
        let dots = try DatePanelTests.dots(panel).sorted()

        let columns = try? panel.inspect().find(ViewType.HStack.self, where: { row in
            (try? row.find(DateDigitsField.self)) != nil && (try? row.find(DateCalendar.self)) != nil
        })
        let fieldThenCalendar = (try? columns?.vStack(0).find(DateDigitsField.self)) != nil
            && (try? columns?.vStack(1).find(DateCalendar.self)) != nil

        // The field's own words in the order it draws them: a month, a slash, a
        // day, a slash and a year.
        let parts = (try? panel.inspect().find(DateDigitsField.self).findAll(ViewType.Text.self)
            .compactMap { try? $0.string() }) ?? []
        let wanted = ["08", "/", String(format: "%02d", day), "/", "2026"]

        let booking = "\(fixture.shootName), booked 7:00 to 9:00\u{a0}PM"
        let expected: Set<String> = ["When the shoot was", "Shoot date", "/", "2026", "\u{2039}", "August 2026",
                                     "\u{203A}", "S", "M", "T", "W", "F", "Cancel", "Save"]
        let unexplained = words.filter { !expected.contains($0) && Int($0).map((1...31).contains) != true }

        return [
            DesignScoreCheck(
                "D1", ok: fieldThenCalendar && parts == wanted && words.contains("August 2026"),
                detail: "the field is drawn before the calendar: \(fieldThenCalendar); the field reads \(parts); "
                    + "the calendar is headed August 2026: \(words.contains("August 2026"))"),
            DesignScoreCheck(
                "D2", ok: parts == wanted, detail: "the field reads \(parts) in its parts"),
            DesignScoreCheck(
                "D3", ok: dots == Self.bookedDays, detail: "the days carrying a dot are \(dots)"),
            DesignScoreCheck(
                "D4", ok: words.contains(booking),
                detail: "under the calendar reads \(words.filter { $0.contains("booked") })"),
            DesignScoreCheck(
                "D5", ok: unexplained.isEmpty && words.contains("August 2026"),
                detail: "besides its title, label, calendar and buttons the panel says \(unexplained)"),
        ]
    }

    @Test("the built spec names the picture of the design's own window, its main area, and the round's fixture, width and two frames")
    func readsTheSpec() throws {
        let spec = try DesignScoreSpec(Self.specPath)
        #expect(spec.chromeSize.width == 1112)
        #expect(spec.slot == CGRect(x: 232, y: 62, width: 856, height: 522))
        #expect(spec.window == CGRect(x: 24, y: 24, width: 1064, height: 560))
        #expect(try spec.fixture(DatePanelFixture.self).number == "1042")

        let settled = try Settled(beside: spec)
        #expect(settled.fixture == spec.fixtureURL.lastPathComponent)
        #expect(settled.frames.map(\.id) == ["f1", "f2"])
        #expect(settled.frames.map(\.day) == [29, 30])
        #expect(settled.widths.allSatisfy { $0 == Int(spec.chromeSize.width) })
        #expect(Set(settled.decisions.values.joined()) == Set(Self.builtHere),
                "the decisions the settled design checks on a frame are not the ones this suite reads")
    }

    @Test("the panel drawn for the score meets the design's check for the field beside the calendar, the three booked days, the booking named on its day and nothing written on a day without one")
    func drawsTheSettledPanel() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(DatePanelFixture.self)
        let settled = try Settled(beside: spec)
        let now = try await Self.booked(fixture)
        #expect(now.shootDay.day == fixture.shootDate)

        var read: Set<String> = []
        for frame in settled.frames {
            let wanted = settled.decisions[frame.id] ?? []
            for check in try Self.checks(now, picking: frame.day, fixture: fixture) where wanted.contains(check.id) {
                #expect(check.ok, "\(check.id) on \(frame.id): \(check.detail)")
                read.insert(check.id)
            }
        }
        #expect(read == Set(Self.builtHere), "the frames checked only \(read.sorted())")
    }

    @Test("the screen under the panel draws the History word the settled design shows beside the invoice number, closed, and Back to the list after it")
    func drawsTheHistoryToggle() async throws {
        let spec = try DesignScoreSpec(Self.specPath)
        let now = try await Self.booked(try spec.fixture(DatePanelFixture.self))
        let words = try Self.screen(now).inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        #expect(words.contains("History"), "the screen draws the buttons \(words), with no History toggle")
        let history = words.firstIndex(of: "History")
        let back = words.firstIndex(of: "Back to the list")
        #expect(history != nil && back != nil && history! < back!, "History is drawn before Back to the list in \(words)")
    }

    @Test("the date panel as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so the date panel was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let spec = try DesignScoreSpec(Self.specPath)
        let fixture = try spec.fixture(DatePanelFixture.self)
        let settled = try Settled(beside: spec)
        let days = Dictionary(uniqueKeysWithValues: settled.frames.map { ($0.id, $0.day) })
        let now = try await Self.booked(fixture)

        var unread: [String] = []
        var checked: [String: [DesignScoreCheck]] = [:]
        for frame in settled.frames {
            let wanted = settled.decisions[frame.id] ?? []
            do {
                let checks = try Self.checks(now, picking: frame.day, fixture: fixture)
                    .filter { wanted.contains($0.id) }
                checked[frame.id] = checks + wanted.filter { id in !checks.contains { $0.id == id } }.map {
                    DesignScoreCheck($0, ok: false, detail: "not read by this suite, which checks \(Self.builtHere)")
                }
            } catch {
                unread.append("\(frame.id): \(error)")
                checked[frame.id] = wanted.map { DesignScoreCheck($0, ok: false, detail: "could not be read: \(error)") }
            }
        }

        try DesignScoreCapture.capture(
            folder: folder,
            build: "InvoiceScreenView with a correction waiting and its date panel open",
            view: { frame in
                let view = days[frame].flatMap { try? Self.built(now, picking: $0) }
                return spec.framed(view ?? AnyView(Color.clear))
            },
            checks: { frame in checked[frame] ?? [] })
        #expect(unread.isEmpty, "a frame could not be read: \(unread)")
    }
}
