import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#49, PRD section 6, 46, 46d, 47. The invoice list, rendered and read
/// rather than reasoned about.
///
/// WHY THESE ARE HOSTED, for the reason `RosterPassViewTests` gives: the precedent
/// is postroll#846 and #855, where presenters shared a surface, one heading landed
/// over another's buttons, and every model level test passed throughout. What
/// these assert lives in the binding, so they render the real view.
///
/// THEY RUN AT THE REAL COUNT (L606). A two row fixture and a green suite are the
/// two ways a screen ships unseen, and this one is a list whose whole job is to
/// hold everything. The count is the one the design record was settled at, eleven
/// invoices across five bands, plus the shapes ovation#49's sweep proved exist and
/// no design fixture holds.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceListViewTests {

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    private static let today = BusinessDate.stamping(Date(timeIntervalSince1970: 1_794_531_600))

    private static func day(_ offset: Int) -> BusinessDate {
        .stamping(Date(timeIntervalSince1970: 1_794_531_600 + Double(offset) * 86_400))
    }

    /// The design record's own population, built as the app records it: drafts to
    /// send, overdue invoices to chase, one uncleared check, one invoice whose
    /// send could not be determined, and one client holding money against two open
    /// invoices.
    private static func theRealList(_ context: ModelContext)
        -> (invoices: [Invoice], held: [Client: Money]) {
        func client(_ name: String) -> Client {
            let c = Client(name: name, taxStatus: .notExempt)
            context.insert(c)
            return c
        }
        func invoice(_ c: Client, _ shootName: String, on day: BusinessDate?,
                     due: BusinessDate? = nil, number: Int64? = nil, sent: Bool = false,
                     amount: Int64 = 1_240, priced: Bool = true) -> Invoice {
            let i = Invoice(client: c, kind: .photography, invoiceDate: day,
                            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            i.dueDate = due
            i.number = number
            if sent {
                i.recordSendState(.sent(route: .ovationSentIt,
                                     at: Date(timeIntervalSince1970: 1_794_000_000)))
            }
            let shoot = Shoot(name: shootName, when: day.map { .dayOnly($0) }, venue: nil)
            i.add(shoot)
            // PRICED THE WAY A REAL INVOICE IS: its charge is hours for its shoot, one
            // hour at the amount, so the total is unchanged. A flat line beside a shoot
            // with no hours is an UNPRICED draft by the app's own reading (PRD 3c), and
            // since ovation#595 an unpriced draft is kept out of the held money band,
            // so every invoice here had been standing in that state by accident (L48).
            // The one that is unpriced on purpose says so at its call site.
            if priced {
                i.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: amount),
                                      describedAs: "Photography", for: shoot))
            }
            context.insert(i)
            return i
        }

        let harbor = client("Harbor Light Opera")
        let westfield = client("Westfield Choral Society")
        let ninth = client("Ninth Street Players")
        let cedar = client("Cedar Hill Youth Orchestra")
        let saints = client("Saint Anne's Chamber Series")
        let alder = client("Alder Street Opera")
        let kestrel = client("Kestrel Quartet")

        var all: [Invoice] = []
        // TONIGHT'S SHOOT, STILL WAITING ON ITS TIMES: the everyday unpriced draft
        // (PRD 3c), and the one row here whose word is `Add hours`.
        all.append(invoice(harbor, "Tosca, opening night", on: today, amount: 3_700,
                           priced: false))
        all.append(invoice(westfield, "Autumn Evensong", on: day(-34), due: day(-34),
                           number: 1021, sent: true))
        all.append(invoice(ninth, "The Winter Guest", on: day(-12), due: day(-12),
                           number: 1029, sent: true, amount: 960))
        // ONE CLIENT WITH TWO OPEN INVOICES, which PRD 14j is about and which the
        // design record had none of until ovation#190.
        all.append(invoice(cedar, "Family concert", on: day(-29), due: day(-29),
                           number: 1026, sent: true, amount: 620))
        all.append(invoice(cedar, "Autumn Gala", on: day(-17), due: day(-17),
                           number: 1044, sent: true, amount: 1_400))
        all.append(invoice(cedar, "Side by Side concert", on: day(-2), amount: 1_400))
        // AN INVOICE HOLDING A NUMBER IT WAS NEVER SENT WITH (PRD 46g).
        all.append(invoice(harbor, "Autumn Winds", on: day(-1), number: 1041, amount: 780))
        // A DRAFT WITH NO SHOOT DATE, the state ovation#49 exists for.
        all.append(invoice(kestrel, "Quartet in E minor", on: nil, amount: 1_650))
        // A COMPED SHOOT, which PRD 1b says is an ordinary invoice.
        all.append(invoice(harbor, "Benefit matinee", on: day(-3), amount: 0))
        let check = invoice(saints, "Advent Vespers", on: day(-20), due: day(-6),
                            number: 1033, sent: true, amount: 1_100)
        Self.settle(check, in: context, on: day(-5), method: .check, cleared: false)
        all.append(check)
        let unknown = invoice(alder, "La Boheme, act three", on: day(-18), due: day(-4),
                              number: 1037, sent: true, amount: 1_320)
        unknown.recordSendState(.couldNotDetermine(
            checkedAt: Date(timeIntervalSince1970: 1_794_400_000)))
        all.append(unknown)

        return (all, [cedar: Money(dollars: 500)])
    }

    private static func view(_ context: ModelContext)
        -> (view: InvoiceListView, presenter: InvoiceListPresenter) {
        let (invoices, held) = theRealList(context)
        let presenter = InvoiceListPresenter(invoices: invoices, heldMoney: held, today: today,
                                             sendsUnderWay: [], foundNotRecorded: [])
        return (InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                selected: .constant(nil)), presenter)
    }

    // MARK: which action words are offered as controls (ovation#450)

    @Test("only the words with somewhere to go are drawn as controls, at the real count")
    func onlyliveWordsAreControls() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let presenter = InvoiceListPresenter(invoices: invoices, heldMoney: held, today: Self.today,
                                             sendsUnderWay: [], foundNotRecorded: [])
        var opened: [PersistentIdentifier] = []
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(nil), open: { opened.append($0) })

        let pressable = try view.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }
        let drawn = try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        let rows = presenter.bands.flatMap { $0.rows }
        let words = rows.compactMap { $0.action }

        // Every word is still on the screen, whether or not it can be pressed.
        for word in words {
            #expect(drawn.contains(word) || pressable.contains(word),
                    "the screen no longer says \(word)")
        }
        // AND ONLY THE LIVE ONES ARE CONTROLS, stated here rather than recomputed
        // from `Action.destination`. A check whose expected value and its actual
        // value come from the same lookup can only prove that lookup is
        // self-consistent (L70): written that way first, this passed with every
        // word made live, which is the whole defect.
        #expect(Set(pressable) == ["Add hours", "Did it go?"],
                "pressable is \(Set(pressable))")
        #expect(words.contains("Add hours") && words.contains("Did it go?"),
                "no row in the real population carries a live word, so this proves nothing")
        #expect(words.contains { $0 != "Add hours" && $0 != "Did it go?" },
                "every word in the population is a live one, so the other half proves nothing")
    }

    /// AND PRESSING A LIVE WORD OPENS THAT ROW'S INVOICE, addressed by the row it
    /// was pressed on rather than by whatever is selected (L166).
    @Test("pressing a live word opens the invoice of the row it is on")
    func pressingALiveWordOpensThatRow() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let presenter = InvoiceListPresenter(invoices: invoices, heldMoney: held, today: Self.today,
                                             sendsUnderWay: [], foundNotRecorded: [])
        var opened: [PersistentIdentifier] = []
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(nil), open: { opened.append($0) })
        let allRows = presenter.bands.flatMap { $0.rows }
        let wanted = try #require(allRows.first {
            InvoiceListPresenter.Action.destination(of: $0.action ?? "", onADraftFromScratch: $0.isADraftFromScratch) == .theInvoiceScreen
        })

        try view.inspect().find(button: wanted.action ?? "").tap()

        #expect(opened == [wanted.invoiceID])
    }

    @Test("every action word fits the action column as it is drawn")
    func everyActionWordFitsItsColumn() throws {
        let context = try Self.store()
        let id = Self.aDraftReadyToSend(context).persistentModelID
        for word in InvoiceListPresenter.Action.all {
            for fromScratch in [false, true] {
                let row = InvoiceListPresenter.Row(
                    invoiceID: id, client: "", shoot: "", otherShoots: 0, shootDate: "", number: "", amount: "",
                    action: word, age: nil, isADraftFromScratch: fromScratch)
                let line = InvoiceListLine(row: row, idle: false, shootUnderneath: false, selected: .constant(nil),
                                           open: { _ in }, review: { _ in }, remind: { _ in })
                let wide = NSHostingController(rootView: line.end(row))
                    .sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity)).width
                #expect(wide > 0)
                #expect(wide <= InvoiceListView.Column.action,
                        "\(word) is \(wide) wide, in \(InvoiceListView.Column.action)")
            }
        }
    }

    @Test("pressing Did it go? opens the invoice its row is about")
    func pressingDidItGoOpensThatInvoice() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let presenter = InvoiceListPresenter(invoices: invoices, heldMoney: held, today: Self.today,
                                             sendsUnderWay: [], foundNotRecorded: [])
        var opened: [PersistentIdentifier] = []
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(nil), open: { opened.append($0) })
        let wanted = try #require(presenter.bands.flatMap { $0.rows }.first {
            $0.action == InvoiceListPresenter.Action.didItGo
        }, "the real population has no unsettled send, so this proves nothing")

        try view.inspect().find(button: InvoiceListPresenter.Action.didItGo).tap()

        #expect(opened == [wanted.invoiceID])
    }

    /// ovation#517. SEND OPENS THE REVIEW OF THE ROW IT IS ON, and never the
    /// invoice screen: the sheet opens over the list, and closing it leaves Dan on
    /// the list (Dan, 2026-09-24).
    @Test("pressing Send asks to review the row it is on, and opens nothing else")
    func pressingSendReviewsThatRow() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let ready = Self.aDraftReadyToSend(context)
        let presenter = InvoiceListPresenter(invoices: invoices + [ready], heldMoney: held,
                                             today: Self.today, sendsUnderWay: [], foundNotRecorded: [])
        var opened: [PersistentIdentifier] = []
        var reviewed: [PersistentIdentifier] = []
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(nil), open: { opened.append($0) },
                                   review: { reviewed.append($0) })
        let wanted = try #require(presenter.bands.flatMap { $0.rows }.first {
            $0.action == InvoiceListPresenter.Action.send
        }, "the real population has no draft ready to send, so this proves nothing")

        try view.inspect().find(button: InvoiceListPresenter.Action.send).tap()

        #expect(reviewed == [wanted.invoiceID])
        #expect(opened.isEmpty)
    }

    @Test("with nothing to review a send, Send is drawn quiet")
    func nothingToReviewLeavesSendQuiet() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let presenter = InvoiceListPresenter(invoices: invoices + [Self.aDraftReadyToSend(context)],
                                             heldMoney: held, today: Self.today, sendsUnderWay: [], foundNotRecorded: [])
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(nil), open: { _ in })
        // A SEND ROW MUST BE THERE, or "not pressable" holds for a word never drawn.
        #expect(presenter.bands.flatMap { $0.rows }.contains { $0.action == InvoiceListPresenter.Action.send },
                "no row carries Send, so this proves nothing")

        let pressable = try view.inspect().findAll(ViewType.Button.self)
            .compactMap { try? $0.labelView().text().string() }

        #expect(!pressable.contains(InvoiceListPresenter.Action.send))
    }

    /// ONE DRAFT READY TO GO, added by the tests that need it rather than to the
    /// shared population, so no other test's count moves: a past shoot with its
    /// times typed is what leaves a draft's action as Send rather than the thing it
    /// is waiting on.
    private static func aDraftReadyToSend(_ context: ModelContext) -> Invoice {
        let client = Client(name: "Marlowe Early Music", taxStatus: .notExempt)
        context.insert(client)
        let ready = Invoice(client: client, kind: .photography, invoiceDate: day(-3),
                            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        let shoot = Shoot(name: "Candlemas", when: .dayOnly(day(-3)), venue: nil)
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("21:00")
        ready.add(shoot)
        ready.add(LineItem.hourly(hours: Hours(quarters: 8), at: Money(dollars: 250),
                                  describedAs: "Concert photography", for: shoot))
        context.insert(ready)
        return ready
    }

    /// AND WITH NO WAY TO OPEN AN INVOICE, NO WORD IS A CONTROL. The caller
    /// supplying nothing is the throwaway case, and a word offered with nowhere
    /// for the press to go is the defect this issue is about (L109).
    @Test("a list with nowhere to open an invoice offers no word as a control")
    func nowhereToOpenOffersNoControl() throws {
        let context = try Self.store()
        let (view, _) = Self.view(context)

        let pressable = try view.inspect().findAll(ViewType.Button.self)

        #expect(pressable.isEmpty, "\(pressable.count) word(s) were pressable with nowhere to go")
    }

    // MARK: coming back to the list (ovation#125)

    /// THE ROW YOU CAME BACK FOR IS NOT HERE, AND THE WINDOW SAYS SO. The
    /// presenter can decide this perfectly and the screen can still drop it,
    /// which is the second of the two testable surfaces (L442), and dropping it
    /// is the whole failure: an invoice that vanishes from under the eye.
    @Test("a selection that is no longer on the list is said in the window")
    func agoneSelectionIsDrawn() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let absent = invoices[0]
        let presenter = InvoiceListPresenter(invoices: Array(invoices.dropFirst()),
                                             heldMoney: held, today: Self.today, sendsUnderWay: [], foundNotRecorded: [])
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(absent.persistentModelID))

        let drawn = try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }

        #expect(drawn.contains(ReturningToTheList.theRowHasGone.sentence ?? ""),
                "the window said nothing about the row that left")
    }

    /// AND A LIST YOU CAME BACK TO NORMALLY SAYS NOTHING ABOUT IT. Without this,
    /// a screen that always carried the sentence would pass the case above
    /// (L159), and a list claiming on every return that something had gone would
    /// be worse than one that never said it.
    @Test("a selection that is still on the list draws no notice at all")
    func apresentSelectionDrawsNoNotice() throws {
        let context = try Self.store()
        let (invoices, held) = Self.theRealList(context)
        let presenter = InvoiceListPresenter(invoices: invoices, heldMoney: held,
                                             today: Self.today, sendsUnderWay: [], foundNotRecorded: [])
        let view = InvoiceListView(presenter: presenter, heldMoney: "500.00",
                                   selected: .constant(invoices[0].persistentModelID))

        let drawn = try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }

        #expect(!drawn.contains(ReturningToTheList.theRowHasGone.sentence ?? ""))
        #expect(!drawn.contains { $0.contains("not on this list") })
    }

    // MARK: every invoice is on the screen

    @Test("every invoice in the store is drawn, at the real count")
    func everyInvoiceIsDrawn() throws {
        let context = try Self.store()
        let (view, presenter) = Self.view(context)
        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }

        // THE COUNT IS ASSERTED, not a sample of it. A list whose job is to hold
        // everything is exactly the surface where a missing row is invisible.
        //
        // COMPUTED OUTSIDE THE MACRO, like the other chains in this file. `#expect`
        // expands into a macro that re-types the whole expression, and a chain of
        // flatMap into filter into count inside one is enough for the type checker
        // to give up: it compiled here and failed the CI build with "unable to
        // type-check this expression in reasonable time".
        let rows = presenter.bands.flatMap(\.rows)
        #expect(rows.count == 11)
        for row in rows {
            #expect(drawn.contains(row.shoot), "the screen is missing \(row.shoot)")
        }
    }

    @Test("the dateless draft is on the screen, saying it has no date")
    func thedatelessDraftIsDrawn() throws {
        let context = try Self.store()
        let (view, _) = Self.view(context)
        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(drawn.contains("Quartet in E minor"))
        #expect(drawn.contains("no date"))
        // AND IT OFFERS THE THING IT IS WAITING FOR (PRD 46f).
        #expect(drawn.contains("Add date"))
    }

    @Test("an invoice holding a number it never sent with says draft")
    func aheldNumberSaysDraft() throws {
        // PRD 46g, Dan 2026-09-19, chosen over showing the number with both drawn
        // on the real screen. The Invoice column means the client has this number.
        let context = try Self.store()
        let (_, presenter) = Self.view(context)
        let everyRow = presenter.bands.flatMap(\.rows)
        let holding = try #require(everyRow.first { (row: InvoiceListPresenter.Row) in
            row.shoot == "Autumn Winds"
        })
        #expect(holding.number == "draft")
    }

    // MARK: no headings, and no red

    @Test("no band heading is drawn, because the bands decide the order and nothing else")
    func nobandHeadingIsDrawn() throws {
        // PRD 46. The words below are the names of the bands as section 6 lists
        // them; none may appear on the screen.
        let context = try Self.store()
        let (view, _) = Self.view(context)
        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        for heading in ["Send it today", "Chase it", "Should have been sent",
                        "Confirm it cleared", "Waiting on them", "Nothing to do yet",
                        "Paid or cleared", "Canceled"] {
            #expect(!drawn.contains(heading), "a band heading is drawn: \(heading)")
        }
    }

    @Test("lateness is an age rather than an alarm")
    func latenessIsAnAge() throws {
        // PRD 45, Dan 2026-09-06: red "feels like something is wrong", and an
        // overdue invoice is not an error.
        let context = try Self.store()
        let (view, _) = Self.view(context)
        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(drawn.contains("34d"))
    }

    // MARK: the held money band

    @Test("the waiting band says what is held, above the invoices it could settle")
    func thewaitingBandSaysWhatIsHeld() throws {
        let context = try Self.store()
        let (view, presenter) = Self.view(context)
        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(drawn.contains("500.00 held"))
        // PRD 46d: it MOVES its rows rather than copying them, so the invoices are
        // drawn once, here. Three since ovation#453: Cedar Hill's two sent invoices
        // and its draft, because drafts count as open invoices (Dan, 2026-09-23).
        let place = try #require(presenter.bands.first { $0.band == .toPlace })
        #expect(place.rows.map(\.shoot)
            == ["Family concert", "Autumn Gala", "Side by Side concert"])
        let familyConcerts = presenter.bands.flatMap(\.rows)
            .filter { (row: InvoiceListPresenter.Row) in row.shoot == "Family concert" }
        #expect(familyConcerts.count == 1)
    }

    // MARK: the empty day

    @Test("an empty list says the healthy thing rather than drawing nothing")
    func anemptyListSaysSo() throws {
        // L610: a positive statement on the healthy day. Nothing drawn at all
        // reads as a screen that failed to load (L10).
        let presenter = InvoiceListPresenter(invoices: [], heldMoney: [:], today: Self.today,
                                             sendsUnderWay: [], foundNotRecorded: [])
        let view = InvoiceListView(presenter: presenter, heldMoney: nil,
                                   selected: .constant(nil))
        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        let saysSo = drawn.contains { (said: String) in said.contains("Nothing is waiting") }
        #expect(saysSo)
    }

    @Test("a list empty because every invoice was canceled says where they are, never that each is paid")
    func alistOfOnlyCanceledInvoicesSaysWhereTheyAre() throws {
        let context = try Self.store()
        let canceled = Self.aDraftReadyToSend(context)
        canceled.closure = .cancelled(on: Self.day(-1), reason: "the shoot was called off")
        let presenter = InvoiceListPresenter(invoices: [canceled], heldMoney: [:], today: Self.today,
                                             sendsUnderWay: [], foundNotRecorded: [])
        let view = InvoiceListView(presenter: presenter, heldMoney: nil, selected: .constant(nil))

        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(drawn.contains("No invoices are on this list, and the canceled ones are on each client's page."))
        #expect(!drawn.contains { $0.contains("paid and cleared") })
    }

    // MARK: searching (ovation#449)

    @Test("the list carries the platform's search field, and the healthy empty day does not")
    func thelistCarriesASearchField() throws {
        let context = try Self.store()
        let (view, _) = Self.view(context)
        #expect(try view.inspect().findAll(InvoiceSearchField.self).count == 1)

        let none = InvoiceListPresenter(invoices: [], heldMoney: [:], today: Self.today,
                                        sendsUnderWay: [], foundNotRecorded: [])
        let empty = InvoiceListView(presenter: none, heldMoney: nil, selected: .constant(nil))
        #expect(try empty.inspect().findAll(InvoiceSearchField.self).isEmpty)
    }

    @Test("a search draws only its matches, and the held money band stays over its own")
    func asearchDrawsOnlyItsMatches() throws {
        let context = try Self.store()
        let (view, presenter) = Self.view(context)
        presenter.query = "Cedar Hill"

        let drawn = try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        // CEDAR HILL'S THREE, and every other shoot in the eleven gone.
        for shoot in ["Family concert", "Autumn Gala", "Side by Side concert"] {
            #expect(drawn.contains(shoot), "a match is missing: \(shoot)")
        }
        for shoot in ["Tosca, opening night", "Autumn Evensong", "Advent Vespers",
                      "La Boheme, act three", "Quartet in E minor"] {
            #expect(!drawn.contains(shoot), "a row that does not match is still drawn: \(shoot)")
        }
        #expect(drawn.filter { $0 == "Cedar Hill Youth Orchestra" }.count == 3)
        #expect(drawn.contains("Money is waiting on a decision"))
    }

    @Test("a search that finds nothing says so, and never the healthy empty sentence")
    func asearchFindingNothingSaysSo() throws {
        let context = try Self.store()
        let (view, presenter) = Self.view(context)
        presenter.query = "  Linden Park "

        let drawn = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(drawn.contains("No invoice matches \u{201C}Linden Park\u{201D}."))
        #expect(!drawn.contains { $0.contains("Nothing is waiting") })
    }

    // MARK: a figure or a word in the amount column

    /// ovation#983, Dan 2026-12-16: a total below zero is a figure like any other
    /// total and is drawn as one, never in the quieter style of a word.
    @Test("a total below zero is drawn as a figure, and only words are drawn as words")
    func aTotalBelowZeroIsAFigure() {
        #expect(!InvoiceListView.isWord("-136.09"))
        #expect(!InvoiceListView.isWord("1,088.75"))
        #expect(!InvoiceListView.isWord("688.75 owed of 1,088.75"))
        #expect(InvoiceListView.isWord("comped"))
        #expect(InvoiceListView.isWord("no price"))
        #expect(InvoiceListView.isWord(""))
    }

    // MARK: what a screen reader hears

    @Test("a row is read as one line, in the order the line reads")
    func arowIsReadAsOneLine() throws {
        // L20 and PRD 5.41. Five separate labels would be read out as five
        // unrelated fragments, which is what a grid of Text views produces unless
        // the row says otherwise.
        let row = InvoiceListPresenter.Row(
            invoiceID: try Self.anyID(), client: "Westfield Choral Society",
            shoot: "Autumn Evensong", otherShoots: 0, shootDate: "18 Jul 2026",
            number: "1021", amount: "1,240.00", action: "Remind", age: "34d")
        #expect(InvoiceListView.spoken(row)
                == "Westfield Choral Society, Autumn Evensong, 18 Jul 2026, "
                + "invoice 1021, 1,240.00, 34d past due, Remind")
    }

    @Test("a draft is read as a draft rather than as an invoice number")
    func adraftIsReadAsADraft() throws {
        let row = InvoiceListPresenter.Row(
            invoiceID: try Self.anyID(), client: "Kestrel Quartet",
            shoot: "Quartet in E minor", otherShoots: 0, shootDate: "no date",
            number: "draft", amount: "1,650.00", action: "Add date", age: nil)
        #expect(InvoiceListView.spoken(row)
                == "Kestrel Quartet, Quartet in E minor, no date, draft, "
                + "1,650.00, Add date")
    }

    @Test("one shoot and several are separate words")
    func oneShootAndSeveralAreSeparateWords() {
        // "+1 shoots" is the kind of line that makes a person stop trusting the
        // rest of the screen.
        #expect(InvoiceListView.moreShoots(1) == "+1 shoot")
        #expect(InvoiceListView.moreShoots(2) == "+2 shoots")
    }

    // MARK: helpers

    /// A persistent id to build a Row with, taken from a real inserted invoice
    /// because `PersistentIdentifier` cannot be made up.
    private static func anyID() throws -> PersistentIdentifier {
        let context = try store()
        let client = Client(name: "A company", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        return invoice.persistentModelID
    }

    private static func settle(_ invoice: Invoice, in context: ModelContext,
                               on day: BusinessDate, method: PaymentMethod, cleared: Bool) {
        let payment = Payment(client: invoice.client, amount: invoice.total.fixturePrice,
                              method: method, receivedOn: day)
        context.insert(payment)
        if cleared { _ = payment.markCleared(on: day) }
        let allocation = PaymentAllocation(payment: payment, invoice: invoice,
                                           amount: invoice.total.fixturePrice, allocatedOn: day,
                                           source: .recordedWithThePayment)
        context.insert(allocation)
        invoice.allocations.append(allocation)
        payment.allocations.append(allocation)
    }
}
