import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#473, PRD 5.7. When this invoice is due, drawn.
///
/// THE APP PRINTED THE DUE DATE AS TEXT, so the one thing PRD 5.7 says is
/// overridable per invoice could not be overridden. The design record draws a
/// control: a button showing the date, a list of four terms each with the day it
/// lands on, and an "Another date..." entry that opens a panel.
///
/// WHAT A RULE DECIDES AND WHAT A PERSON SEES ARE TWO TESTABLE SURFACES (L442):
/// the presenter's terms are covered in `InvoiceScreenPresenterTests`, and this
/// is the other half.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct DueDateControlTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    private static func choices(_ issued: String = "2026-11-12",
                                due: String? = "2026-11-26") throws
        -> [InvoiceScreenPresenter.DueChoice] {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: issued),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = due.flatMap(BusinessCalendar.day(forKey:))
        context.insert(invoice)
        return InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: today, documentsRoot: nil).dueChoices
    }

    private static func text(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    @Test("the foot says when it was written and when it is due")
    func thefootSaysBoth() throws {
        let view = DueDateControl(issued: "12 Nov 2026", due: "26 Nov 2026",
                                  choices: try Self.choices(), save: { _ in })

        let drawn = try Self.text(in: view)

        #expect(drawn.contains("Dated 12 Nov 2026, due "))
        #expect(drawn.contains("26 Nov 2026"))
    }

    /// THE DATE IS A CONTROL when the invoice may be edited, which is what makes
    /// the requirement's "overridable per invoice" true rather than recorded.
    @Test("the due date is pressable on a draft")
    func theduedateIsPressable() throws {
        let view = DueDateControl(issued: "12 Nov 2026", due: "26 Nov 2026",
                                  choices: try Self.choices(), save: { _ in })

        let pressable = try view.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }

        #expect(pressable == ["26 Nov 2026"])
    }

    /// AND IT IS NOT OFFERED ON AN INVOICE THAT MAY NOT BE EDITED, rather than
    /// offered and then refused, because a control that opens onto a refusal is a
    /// dead control (L651, L109). The positive control above is what makes this
    /// absence mean something (L159).
    @Test("a sent invoice draws the date as a word, with nothing to press")
    func asentInvoiceHasNoControl() throws {
        let view = DueDateControl(issued: "12 Nov 2026", due: "26 Nov 2026",
                                  choices: try Self.choices())

        let pressable = try view.inspect().findAll(ViewType.Button.self)

        #expect(pressable.isEmpty)
        #expect(try Self.text(in: view).contains("26 Nov 2026"))
    }

    /// AND AN INVOICE WITH NO DATE OF ITS OWN OFFERS NO CONTROL EITHER, because
    /// there is nothing to count a term from, and it says which of the two
    /// reasons it is rather than sharing one silence (L11).
    @Test("an invoice with no date says why the due date cannot be set")
    func anundatedInvoiceSaysWhy() throws {
        let view = DueDateControl(issued: "", due: "", choices: [], save: { _ in })

        let pressable = try view.inspect().findAll(ViewType.Button.self)
        let spoken = try view.inspect().find(ViewType.Text.self, where: { text in
            (try? text.accessibilityLabel().string())?.contains("not yet") == true
        })

        #expect(pressable.isEmpty)
        #expect(try spoken.accessibilityLabel().string().contains("no date to count a term from"))
    }

    /// EVERY TERM CARRIES THE DAY IT LANDS ON, which is what the design record
    /// shows rather than leaving the reader to count fourteen days in their head.
    @Test("the four terms each name the day they land on")
    func thetermsNameTheirDays() throws {
        let choices = try Self.choices()

        #expect(choices.map(\.says) == ["On receipt", "7 days", "14 days", "30 days"])
        #expect(choices.map(\.lands)
                    == ["12 Nov 2026", "19 Nov 2026", "26 Nov 2026", "12 Dec 2026"])
    }

    // MARK: the terms as the one list draws them (ovation#457)

    /// THE TERMS AND THE SERVICE TYPES ARE ONE LIST, which the design record
    /// states and which this half of the conversion has to keep true. The
    /// popover the list is presented in is its own window, so no view tree test
    /// can reach it, and the translation into that list is therefore the only
    /// part of this that a test can hold (L442).
    @Test("each term becomes a row carrying its words and the day it lands on")
    func eachtermBecomesARow() throws {
        let choices = try Self.choices()

        let rows = DueDateControl.rows(for: choices)

        #expect(rows.map(\.says) == choices.map(\.says))
        #expect(rows.map(\.beside) == choices.map(\.lands))
        #expect(rows.contains { $0.isCurrent })
    }

    /// AND EVERY ROW FINDS ITS OWN TERM BACK. The row hands back an identity and
    /// the control looks the term up by it, so a row whose identity does not
    /// round trip saves a date the person did not pick, and every date on the
    /// screen still looks right (L15, L237).
    @Test("every row finds its way back to exactly one term")
    func everyrowFindsItsTermBack() throws {
        let choices = try Self.choices()

        let rows = DueDateControl.rows(for: choices)

        #expect(Set(rows.map(\.id)).count == choices.count, "two rows share an identity")
        for (row, term) in zip(rows, choices) {
            let found = choices.filter { $0.says == row.id }
            #expect(found.count == 1)
            #expect(found.first?.day.dayKey == term.day.dayKey)
        }
    }

    // MARK: another date (ovation#547 moved it into a floating sheet)

    final class Pressed {
        var saved: [String] = []
        var closed = 0
    }

    private static func panel(_ pressed: Pressed, asks: AnotherDatePanel.Asks = .due) -> AnotherDatePanel {
        AnotherDatePanel(asks: asks, due: "26 Nov 2026",
                         example: BusinessCalendar.day(forKey: "2026-11-12")!,
                         refused: nil, save: { pressed.saved.append($0.dayKey) },
                         close: { pressed.closed += 1 })
    }

    @Test("a date typed that cannot be read is refused by name, and the panel stays open")
    func anUnreadableDateIsRefused() async throws {
        let pressed = Pressed()
        let panel = Self.panel(pressed)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }
        try await panel.inspection.inspect { view in
            try view.find(ViewType.TextField.self).setInput("next Tuesday")
        }
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        final class Seen { var words: [String] = [] }
        let seen = Seen()
        try await panel.inspection.inspect { view in
            seen.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        #expect(seen.words.contains("Not a date Ovation can read. Write it like 12 Nov 2026."))
        #expect(pressed.saved.isEmpty)
        #expect(pressed.closed == 0)
    }

    /// SAVE IS A QUESTION UNTIL IT IS ANSWERED. The panel hands the date over and
    /// stays, because only whoever hears the writer's answer knows whether the date
    /// was saved, and a panel gone at the press has nowhere to say that it was not.
    /// Every date the panel can ask for is held to it, one added later included.
    @Test("Save hands a date that can be read over and never closes the panel itself, whichever date it asks for",
          arguments: AnotherDatePanel.Asks.allCases)
    func saveNeverClosesThePanel(asks: AnotherDatePanel.Asks) async throws {
        let pressed = Pressed()
        let panel = Self.panel(pressed, asks: asks)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }
        try await panel.inspection.inspect { view in
            try view.find(ViewType.TextField.self).setInput("3 Dec 2026")
        }
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        #expect(pressed.saved == ["2026-12-03"])
        #expect(pressed.closed == 0, "the panel closed before its save was answered")
    }

    /// A refusal answers the date that was in the field when Save was pressed, so an
    /// edit is what lets its holder drop it before the panel says it beside another.
    @Test("an edit to the field is reported, and opening the panel is not one")
    func anEditIsReported() async throws {
        final class Heard { var edits = 0 }
        let heard = Heard()
        let panel = AnotherDatePanel(due: "26 Nov 2026", example: BusinessCalendar.day(forKey: "2026-11-12")!,
                                     refused: "This invoice has been sent, so its date stays.",
                                     save: { _ in }, close: {}, edited: { heard.edits += 1 })
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }
        try await panel.inspection.inspect { _ in }
        #expect(heard.edits == 0)

        try await panel.inspection.inspect { view in
            try view.find(ViewType.TextField.self).setInput("next Tuesday")
        }
        for _ in 0..<200 where heard.edits == 0 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(heard.edits == 1)
    }

    /// The date that cannot be read is the one in the field now, and the writer's
    /// refusal was about a date that is no longer there.
    @Test("a date that cannot be read is the one sentence the panel says, over a refusal of the date before it")
    func onlyTheCurrentSentenceIsSaid() async throws {
        let refusal = "This invoice has been sent, so its date stays."
        let panel = AnotherDatePanel(due: "26 Nov 2026", example: BusinessCalendar.day(forKey: "2026-11-12")!,
                                     refused: refusal, save: { _ in }, close: {})
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }
        try await panel.inspection.inspect { view in
            try view.find(ViewType.TextField.self).setInput("next Tuesday")
        }
        try await panel.inspection.inspect { view in
            try view.find(button: "Save").tap()
        }
        final class Seen { var words: [String] = [] }
        let seen = Seen()
        try await panel.inspection.inspect { view in
            seen.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        #expect(seen.words.contains("Not a date Ovation can read. Write it like 12 Nov 2026."))
        #expect(!seen.words.contains(refusal))
    }

    @Test("Cancel closes the panel and saves nothing")
    func cancelClosesThePanel() async throws {
        let pressed = Pressed()
        let panel = Self.panel(pressed)
        ViewHosting.host(view: panel)
        defer { ViewHosting.expel() }
        try await panel.inspection.inspect { view in
            try view.find(button: "Cancel").tap()
        }
        #expect(pressed.saved.isEmpty)
        #expect(pressed.closed == 1)
    }

    @Test("asked for a shoot's day the panel is titled When the shoot was over a Shoot date field holding the day it was")
    func askedForAShootsDay() throws {
        let panel = AnotherDatePanel(asks: .shootDay, due: "29 Aug 2026",
                                     example: BusinessCalendar.day(forKey: "2026-08-29")!,
                                     refused: nil, save: { _ in }, close: {})
        let words = try Self.text(in: panel)
        #expect(words.contains("When the shoot was"))
        #expect(words.contains("Shoot date"))
        #expect(!words.contains("When this invoice is due"))
        #expect(try panel.inspect().find(ViewType.TextField.self).input() == "29 Aug 2026")
    }

    /// Why the last save did not happen is said in the panel, where the date is typed,
    /// rather than swallowed (L109).
    @Test("a refused save is said in the panel")
    func aRefusalIsSaid() throws {
        let panel = AnotherDatePanel(due: "26 Nov 2026", example: BusinessCalendar.day(forKey: "2026-11-12")!,
                                     refused: "This invoice has been sent, so its date stays.",
                                     save: { _ in }, close: {})
        #expect(try Self.text(in: panel).contains("This invoice has been sent, so its date stays."))
    }
}
