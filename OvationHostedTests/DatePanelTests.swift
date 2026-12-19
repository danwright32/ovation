import AppKit
import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1010, PRD 51u to 51w. A date panel as drawn: a field of month, day and
/// year that takes numbers only, the calendar beside it, the client's booked days
/// marked on it, and every sentence whole inside the panel.
///
/// The panel is one component asked for three dates, so what is held here is held
/// for each of them, and the three are also opened from the invoice screen itself,
/// because a panel that is right when built by hand and never handed the client's
/// bookings by the screen would pass everything else here.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DatePanelTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    final class Pressed {
        var saved: [String] = []
    }

    /// What Cedar Hill has booked in the fixture: three days of August, two of
    /// them with their times, and a day of September no August page shows.
    private static func booked() throws -> [ClientBooking] {
        [ClientBooking(id: "A", day: try day("2026-08-08"), name: "Open rehearsal", times: nil),
         ClientBooking(id: "B", day: try day("2026-08-22"), name: "Dress rehearsal", times: "2:00 to 4:00 PM"),
         ClientBooking(id: "C", day: try day("2026-08-29"), name: "Side by Side concert", times: "7:00 to 9:00 PM"),
         ClientBooking(id: "D", day: try day("2026-09-19"), name: "Autumn gala", times: nil)]
    }

    private static func panel(due: String, booked: [ClientBooking] = [], refused: String? = nil,
                              asks: AnotherDatePanel.Asks = .shootDay,
                              pressed: Pressed = Pressed()) throws -> AnotherDatePanel {
        AnotherDatePanel(asks: asks, due: due, example: try day("2026-11-12"), booked: booked,
                         refused: refused, save: { pressed.saved.append($0.dayKey) }, close: {})
    }

    static func texts(_ view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    /// The days the drawn calendar puts a dot on.
    static func dots(_ view: some View) throws -> Set<String> {
        let prefix = DateCalendar.bookedID("")
        return Set(try view.inspect()
            .findAll(where: { (try? $0.accessibilityIdentifier())?.hasPrefix(prefix) == true })
            .compactMap { try? $0.accessibilityIdentifier() }
            .map { String($0.dropFirst(prefix.count)) })
    }

    // MARK: the field and the calendar are one date (51u)

    /// What the field's three parts read, "08/29/2026", a part half typed padded
    /// to its width.
    static func written<V: BaseViewType>(in view: InspectableView<V>) throws -> String {
        try view.find(DateDigitsField.self).findAll(ViewType.Text.self).compactMap { try? $0.string() }.joined()
    }

    private final class SeenParts { var parts: [DateDigits.Part: CGRect] = [:] }

    private final class Seen {
        var words: [String] = []
        var field = ""
    }

    /// The panel in a window that takes real clicks and keys, and where its field
    /// says it laid each part.
    private static func hosted(_ panel: AnotherDatePanel) -> (window: NSWindow, parts: SeenParts) {
        let seen = SeenParts()
        let window = RealClick.host(panel.onPreferenceChange(DateDigitsField.PartsKey.self) { seen.parts = $0 },
                                    size: CGSize(width: 560, height: 420))
        return (window, seen)
    }

    /// A real click on one part of the field.
    private static func click(_ part: DateDigits.Part, of seen: SeenParts, in window: NSWindow) throws {
        let frame = try #require(seen.parts[part], "the field laid no \(part)")
        // The field says where it is from the top of the window, title bar
        // included, and a click is placed from the window's bottom.
        try RealClick.click(at: NSPoint(x: frame.midX, y: window.frame.height - frame.midY), in: window)
        let holder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"
        #expect(window.firstResponder is DateDigitsKeys.KeyView,
                "a click on the field's \(part) left the keyboard with \(holder). \(RealClick.said)")
    }

    private static func read(_ panel: AnotherDatePanel) async throws -> Seen {
        let seen = Seen()
        try await panel.inspection.inspect { view in
            seen.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            seen.field = try Self.written(in: view)
        }
        return seen
    }

    /// Waits for the field to read `wanted`, and gives back what it read last.
    private static func field(of panel: AnotherDatePanel, comesToRead wanted: String) async throws -> String {
        var last = ""
        _ = try await RealKey.eventually {
            last = try await read(panel).field
            return last == wanted
        }
        return last
    }

    /// The must always be true of #1010: a date seen on the calendar can be chosen,
    /// and nothing typed into the field is then refused for its shape. The digits
    /// are real key presses after a real click on the field's month, 1/31/2027 as
    /// Dan typed it into the old text box, which refused it.
    @Test("digits typed into the date field move the calendar, a day picked on the calendar fills the field, and Save hands over the day picked")
    func digitsTypedAndADayPickedAreSaved() async throws {
        let pressed = Pressed()
        let panel = try Self.panel(due: "26 Nov 2026", asks: .workDay, pressed: pressed)
        let (window, parts) = Self.hosted(panel)
        #expect(try await Self.read(panel).field == "11/26/2026")
        try Self.click(.month, of: parts, in: window)

        let typed: [(UInt16, String)] = [(18, "1"), (44, "/"), (20, "3"), (18, "1"), (44, "/"),
                                         (19, "2"), (29, "0"), (19, "2"), (26, "7")]
        for (key, character) in typed {
            #expect(RealKey.press(keyCode: key, characters: character, in: window) == .firstResponder,
                    "\(character) did not reach the field")
        }
        let read = try await Self.field(of: panel, comesToRead: "01/31/2027")
        #expect(read == "01/31/2027", "1/31/2027 typed left the field reading \(read)")
        let words = try await Self.read(panel).words
        #expect(words.contains("January 2027"),
                "typing a date in January 2027 left the calendar on \(words.first { $0.hasSuffix(" 2026") || $0.hasSuffix(" 2027") } ?? "no month")")

        try await panel.inspection.inspect { view in
            try view.find(viewWithAccessibilityIdentifier: DateCalendar.dayID("2027-01-15")).button().tap()
        }
        let picked = try await Self.field(of: panel, comesToRead: "01/15/2027")
        #expect(picked == "01/15/2027", "the 15th picked on the calendar left the field reading \(picked)")
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        #expect(pressed.saved == ["2027-01-15"])
    }

    /// The keys that are not digits, pressed for real: an arrow steps the part the
    /// keyboard is in, Tab moves on a part, and Backspace with nothing typed moves
    /// back one. A year typed as far as 20 is not a date, so the Save pressed then
    /// saves nothing and the field goes back to the date it holds.
    @Test("a real arrow, Tab and Backspace reach the field, and a year half typed is put back by Save before anything is saved")
    func theOtherKeysAndAHalfTypedYear() async throws {
        let pressed = Pressed()
        let panel = try Self.panel(due: "29 Aug 2026", pressed: pressed)
        let (window, parts) = Self.hosted(panel)
        try Self.click(.day, of: parts, in: window)

        RealKey.press(keyCode: 126, characters: "\u{F700}", in: window)
        var read = try await Self.field(of: panel, comesToRead: "08/30/2026")
        #expect(read == "08/30/2026", "an up arrow in the day left the field reading \(read)")

        RealKey.press(keyCode: 48, characters: "\t", in: window)
        RealKey.press(keyCode: 19, characters: "2", in: window)
        RealKey.press(keyCode: 29, characters: "0", in: window)
        read = try await Self.field(of: panel, comesToRead: "08/30/  20")
        #expect(read == "08/30/  20", "Tab and then 20 left the field reading \(read)")

        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        read = try await Self.field(of: panel, comesToRead: "08/30/2026")
        #expect(read == "08/30/2026", "Save on a half typed year left the field reading \(read)")
        #expect(pressed.saved.isEmpty, "a year typed as far as 20 was saved as \(pressed.saved)")

        // Nothing is typed now, so Backspace moves the keyboard back to the day.
        RealKey.press(keyCode: 51, characters: "\u{7F}", in: window)
        RealKey.press(keyCode: 125, characters: "\u{F701}", in: window)
        read = try await Self.field(of: panel, comesToRead: "08/29/2026")
        #expect(read == "08/29/2026", "Backspace and a down arrow left the field reading \(read)")
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        #expect(pressed.saved == ["2026-08-29"])
    }

    @Test("the arrows turn the calendar's month and leave the date alone, and a day picked from the next month's first week turns the calendar to that month")
    func theCalendarTurnsAndPicks() async throws {
        let pressed = Pressed()
        let panel = try Self.panel(due: "29 Aug 2026", pressed: pressed)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }
        let seen = Seen()
        func read() async throws {
            try await panel.inspection.inspect { view in
                seen.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
            }
        }
        try await read()
        #expect(seen.words.contains("August 2026"))

        try await panel.inspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: "Previous month").button().tap()
        }
        try await read()
        #expect(seen.words.contains("July 2026"))
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        #expect(pressed.saved == ["2026-08-29"], "turning the month changed the date")

        try await panel.inspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: "Next month").button().tap()
        }
        // 5 Sep closes August's page, in the last of its six weeks.
        try await panel.inspection.inspect { view in
            try view.find(viewWithAccessibilityIdentifier: DateCalendar.dayID("2026-09-05")).button().tap()
        }
        try await read()
        #expect(seen.words.contains("September 2026"))
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        #expect(pressed.saved == ["2026-08-29", "2026-09-05"])

        // The stepper moves the day, 5 Sep to 6 Sep, and the field reads it.
        try await panel.inspection.inspect { view in
            try view.find(viewWithAccessibilityIdentifier: DateDigitsField.stepUpID).button().tap()
        }
        try await panel.inspection.inspect { view in
            seen.field = try Self.written(in: view)
        }
        #expect(seen.field == "09/06/2026")
    }

    // MARK: the client's booked days (51v)

    @Test("the calendar puts a dot on each day of the month the client has a shoot booked and on no other, and names the picked day's booking under it with its booked times")
    func bookedDaysAreMarkedAndNamed() throws {
        let panel = try Self.panel(due: "29 Aug 2026", booked: try Self.booked())

        #expect(try Self.dots(panel) == ["2026-08-08", "2026-08-22", "2026-08-29"])
        #expect(try Self.texts(panel).contains("Side by Side concert, booked 7:00 to 9:00 PM"))

        let dayOnly = try Self.panel(due: "8 Aug 2026", booked: try Self.booked())
        #expect(try Self.texts(dayOnly).contains("Open rehearsal"),
                "a booking with a day and no times is not named alone")
    }

    /// Dan, 2026-12-18: "no words at all. not even the key for what the dots mean".
    /// So every word the panel draws is accounted for, and a sentence about the
    /// dots or about nothing being booked would be one more.
    @Test("on a day with nothing booked nothing is written under the calendar, and no words anywhere explain the dots")
    func aDayWithNothingBookedSaysNothing() throws {
        let panel = try Self.panel(due: "30 Aug 2026", booked: try Self.booked())

        let words = try Self.texts(panel)

        #expect(try Self.dots(panel) == ["2026-08-08", "2026-08-22", "2026-08-29"])
        let expected: Set<String> = ["When the shoot was", "Shoot date", "/", "2026", "\u{2039}", "August 2026",
                                     "\u{203A}", "S", "M", "T", "W", "F", "Cancel", "Save"]
        let unexplained = words.filter { !expected.contains($0) && Int($0).map((1...31).contains) != true }
        #expect(unexplained.isEmpty, "the panel also says \(unexplained)")
        #expect(words.contains("August 2026"), "the calendar drew no month, so nothing was read")
    }

    // MARK: every sentence whole, at the narrowest window (51w)

    /// One of the app's own refusals, long enough that it has to wrap.
    private static let longRefusal = FromScratchChangeRefusal.carriesTheClientsMoney.sentence

    private final class SeenLaid { var laid = AnotherDatePanel.Laid() }

    /// Lays `sheet` out over the screen's part of a window of `size`, as the shell
    /// does beside its rail, and returns where the panel and its sentences went.
    private static func laid(_ sheet: some View, in size: CGSize) -> AnotherDatePanel.Laid {
        let seen = SeenLaid()
        let shell = HStack(spacing: 0) {
            Color.clear.frame(width: OvationWindow.railWidth)
            Color.clear.overlay { sheet }
        }
        .frame(width: size.width, height: size.height)
        .ovationWindowSpace()
        .onPreferenceChange(AnotherDatePanel.LaidKey.self) { seen.laid = $0 }
        let window = HostedWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: shell)
        HostedWindows.offscreen(window)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        window.close()
        return seen.laid
    }

    /// The height `words` need when wrapped at `width`, by the engine that drew them.
    private static func height(of words: AttributedString, at width: CGFloat) -> CGFloat {
        NSHostingController(rootView: Text(words).fixedSize(horizontal: false, vertical: true)
                                .frame(width: width, alignment: .leading))
            .sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }

    @Test("at the narrowest window no sentence of a date panel is cut short or runs past the panel, whichever date it asks for",
          arguments: AnotherDatePanel.Asks.allCases)
    func noSentenceIsCutOff(asks: AnotherDatePanel.Asks) throws {
        let long = ClientBooking(id: "L", day: try Self.day("2026-08-29"),
                                 name: "Side by Side concert with the Cedar Hill Youth Orchestra alumni",
                                 times: "11:30 AM to 12:45 PM")
        let panel = try Self.panel(due: "29 Aug 2026", booked: [long], refused: Self.longRefusal, asks: asks)
        let narrowest = CGSize(width: OvationWindow.minimumWidth, height: OvationWindow.minimumHeight)

        let laid = Self.laid(InvoiceScreenView.dateSheet(panel), in: narrowest)

        let card = try #require(laid.panel, "the panel reported no frame, so nothing was measured")
        #expect(CGRect(origin: .zero, size: narrowest).contains(card), "the panel is at \(card), outside the window")
        let said = laid.sentences.map { String($0.words.characters) }
        #expect(said == [asks.title, asks.label, Self.longRefusal, long.said], "the panel's sentences are \(said)")
        for sentence in laid.sentences {
            let says = String(sentence.words.characters)
            #expect(card.contains(sentence.frame), "\(says) is at \(sentence.frame), past the panel at \(card)")
            let needs = Self.height(of: sentence.words, at: sentence.frame.width)
            #expect(sentence.frame.height >= needs - 0.5,
                    "\(says) was given \(sentence.frame.height) points and needs \(needs) at \(sentence.frame.width) wide")
        }
        // The two long sentences have to wrap here, or the case holds nothing.
        for sentence in laid.sentences.suffix(2) {
            let oneLine = Self.height(of: sentence.words, at: 10_000)
            #expect(sentence.frame.height > oneLine * 1.5,
                    "\(String(sentence.words.characters)) fit on one line, so the fixture never wrapped")
        }
    }

    // MARK: the three panels, opened from the invoice screen (D6)

    /// A screen with one date panel opened on it as a person opens it, and a day in
    /// the month it opens on that the invoice's client has a shoot booked.
    private static func opened(_ asks: AnotherDatePanel.Asks) async throws -> (screen: InvoiceScreenView, booked: String) {
        let today = try day("2026-11-12")
        func booking(_ context: ModelContext, for client: Client, on key: String) throws {
            let other = Invoice(client: client, kind: .photography, invoiceDate: try day(key),
                                hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(other)
            let shoot = Shoot(name: "Autumn gala", when: .dayOnly(try day(key)), venue: nil)
            shoot.bookingKey = "booking on \(key)"
            other.add(shoot)
        }
        switch asks {
        case .due:
            let context = ModelContext(try OvationSchema.container(inMemory: true))
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: try day("2026-08-29"),
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            invoice.dueDate = try day("2026-09-12")
            context.insert(invoice)
            try booking(context, for: client, on: "2026-09-19")
            try context.save()
            let screen = InvoiceScreenView(
                presenter: InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                                  today: today, documentsRoot: nil),
                close: {}, setDueDate: { _ in })
            ViewHosting.host(view: screen)
            try await screen.inspection.inspect { view in
                let ask = try #require(try view.find(DueDateControl.self).actualView().askAnotherDate,
                                       "the screen offers no Another date")
                ask()
            }
            return (screen, "2026-09-19")
        case .workDay:
            let context = ModelContext(try OvationSchema.container(inMemory: true))
            let client = Client(name: "Gallery Nine", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice.draft(for: client, kind: .fromScratchBeforeItIsChosen,
                                        workDay: try day("2026-11-10"), at: Money(dollars: 250), createdOn: today)
            context.insert(invoice)
            try booking(context, for: client, on: "2026-11-21")
            try context.save()
            let screen = InvoiceScreenView(
                presenter: InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                                  today: today, clients: [client], documentsRoot: nil),
                close: {}, changeFromScratch: { _ in })
            ViewHosting.host(view: screen)
            try await screen.inspection.inspect { view in
                try view.find(button: "10 Nov 2026").tap()
            }
            return (screen, "2026-11-21")
        case .shootDay:
            let world = try CorrectionScreenTests.world()
            let writer = ModelContext(world.container)
            let client = try #require(try writer.fetch(FetchDescriptor<Client>()).first)
            try booking(writer, for: client, on: "2026-08-22")
            try writer.save()
            try await world.make(.open)
            let reader = ModelContext(world.container)
            let invoice = try #require(try reader.fetch(FetchDescriptor<Invoice>()).first { $0.number == 1_042 })
            let screen = InvoiceScreenView(
                presenter: InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                                  today: CorrectionScreenTests.today, documentsRoot: nil),
                close: {}, resend: { _ in },
                correcting: .init(change: { _ in }, askToDiscard: {}))
            ViewHosting.host(view: screen)
            try await screen.inspection.inspect { view in
                try view.find(viewWithAccessibilityLabel: "Change the date of Side by Side concert").button().tap()
            }
            return (screen, "2026-08-22")
        }
    }

    @Test("each of the three date panels opens from the invoice screen with the calendar beside a date field, the client's booked day marked on it",
          arguments: AnotherDatePanel.Asks.allCases)
    func everyDatePanelHasTheCalendar(asks: AnotherDatePanel.Asks) async throws {
        let (screen, booked) = try await Self.opened(asks)
        defer { ViewHosting.expel() }
        final class Found {
            var asks: AnotherDatePanel.Asks?
            var calendars = 0
            var fields = 0
            var dot = false
        }
        let found = Found()
        _ = try await RealKey.eventually {
            try await screen.inspection.inspect { view in
                guard let sheet = try? view.find(FloatingSheet<AnotherDatePanel>.self) else { return }
                found.asks = try sheet.find(AnotherDatePanel.self).actualView().asks
                found.calendars = sheet.findAll(DateCalendar.self).count
                found.fields = sheet.findAll(DateDigitsField.self).count
                found.dot = (try? sheet.find(viewWithAccessibilityIdentifier: DateCalendar.bookedID(booked))) != nil
            }
            return found.asks != nil
        }

        #expect(found.asks == asks, "the screen opened \(String(describing: found.asks))")
        #expect(found.calendars == 1)
        #expect(found.fields == 1)
        #expect(found.dot, "the day the client has a shoot booked, \(booked), carries no dot")
    }
}
