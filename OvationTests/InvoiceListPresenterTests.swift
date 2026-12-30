import Foundation
import SwiftData
import Testing

/// ovation#49, PRD section 6, 46a, 46d. The list itself: which rows are in which
/// band, in what order, and the counts the card carries.
///
/// THE CARD AND THE LIST ARE ONE DERIVATION READ TWICE, which is the fault PRD 46a
/// says in its own words its mapping exists to prevent, and which Dan found on
/// 2026-09-10 as a band saying 2 above a list that did not hold 2. So the counts
/// here are asserted AGAINST the rows they claim to count, never against a number
/// written beside them (L107).
@MainActor
struct InvoiceListPresenterTests {

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    /// 2026-11-12. Everything is written relative to it, so no case depends on
    /// when the suite runs (L130).
    private static let today = BusinessDate.stamping(Date(timeIntervalSince1970: 1_794_531_600))

    private static func day(_ offset: Int) -> BusinessDate {
        .stamping(Date(timeIntervalSince1970: 1_794_531_600 + Double(offset) * 86_400))
    }

    private static func client(_ context: ModelContext, _ name: String) -> Client {
        let client = Client(name: name, taxStatus: .notExempt)
        context.insert(client)
        return client
    }

    @discardableResult
    private static func invoice(
        _ context: ModelContext, for client: Client, shoot: BusinessDate? = today,
        due: BusinessDate? = nil, number: Int64? = nil, sent: Bool = false,
        amount: Int64 = 100
    ) -> Invoice {
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: shoot,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = due
        invoice.number = number
        if sent {
            invoice.recordSendState(.sent(route: .ovationSentIt,
                                       at: Date(timeIntervalSince1970: 1_794_000_000)))
        }
        invoice.add(LineItem.flat(Money(dollars: amount), describedAs: "Photography"))
        context.insert(invoice)
        return invoice
    }

    /// Puts a named shoot on an invoice, which is what the row's heavy column is.
    @discardableResult
    private static func shoot(_ invoice: Invoice, named name: String,
                              on day: BusinessDate) -> Shoot {
        let shoot = Shoot(name: name, when: .dayOnly(day), venue: nil)
        invoice.add(shoot)
        return shoot
    }

    private static func present(_ invoices: [Invoice],
                                held: [Client: Money] = [:]) -> InvoiceListPresenter {
        InvoiceListPresenter(invoices: invoices, heldMoney: held, today: today, sendsUnderWay: [], foundNotRecorded: [])
    }

    // MARK: which reading this is

    /// ovation#685 (L1019). The open invoice is read again when the list's reading
    /// changes, and the old list is gone by the time the next one is built in the
    /// cases that matter, so a key taken from the object's address can be handed
    /// straight to its successor and the refresh is skipped. Each list here is
    /// freed before the next is made, which is what lets an address repeat.
    @Test("a list built after the last one was freed never carries its reading")
    func everyListIsADifferentReading() {
        var seen = Set<UUID>()
        let lists = 64
        for _ in 0..<lists {
            seen.insert(Self.present([]).reading)
        }
        #expect(seen.count == lists, "two lists, one after the other, read as the same reading")
    }

    // MARK: the bands and their order

    @Test("the bands come back in the order the list draws them, and empty ones are not there")
    func bandsComeBackInOrderAndOnlyWhenTheyHold() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        // One draft today, one overdue, one draft ahead: three bands, and the ones
        // between and around them hold nothing.
        Self.invoice(context, for: client, shoot: Self.today)
        Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-16),
                     number: 1021, sent: true)
        let ahead = Self.invoice(context, for: client, shoot: Self.day(40))

        let list = Self.present([ahead] + context.registeredInvoices(excluding: ahead))
        #expect(list.bands.map(\.band) == [.draftShootToday, .overdue, .draftShootAhead])
        // AN EMPTY BAND IS NOT DRAWN AT ALL. PRD 46 draws no headings, so an empty
        // band would be empty air in the middle of the list with nothing saying
        // what the gap is.
        #expect(list.bands.allSatisfy { !$0.rows.isEmpty })
    }

    // MARK: a canceled invoice is not on the list (PRD 13b)

    @Test("a canceled invoice is in no band of the list, while the client's other invoices are")
    func aCanceledInvoiceIsNotOnTheList() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let overdue = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-16),
                                   number: 1021, sent: true)
        let canceled = Self.invoice(context, for: client, shoot: Self.day(-40), number: 1019,
                                    sent: true)
        canceled.closure = .cancelled(on: Self.day(-5), reason: "shoot did not happen")

        let list = Self.present([canceled, overdue])
        let drawn = list.bands.flatMap(\.rows).map(\.invoiceID)
        #expect(drawn == [overdue.persistentModelID])
        // Coming back from it, the list says the row is not here rather than
        // arriving as though nothing had been open.
        #expect(list.returning(to: canceled.persistentModelID) == .theRowHasGone)
    }

    @Test("an empty list says every invoice is settled, and says where the canceled ones are when they are all there is")
    func theEmptyListSaysWhyItIsEmpty() throws {
        let none = Self.present([])
        #expect(none.emptySentence == "Nothing is waiting. Every invoice is sent, paid and cleared.")

        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let canceled = Self.invoice(context, for: client, shoot: Self.day(-40), number: 1019,
                                    sent: true)
        canceled.closure = .cancelled(on: Self.day(-5), reason: "shoot did not happen")
        let list = Self.present([canceled])
        #expect(list.bands.isEmpty, "the list is not empty, so its empty sentence is never drawn")
        #expect(list.emptySentence
                == "No invoices are on this list, and the canceled ones are on each client's page.")
    }

    @Test("a search does not reach a canceled invoice, by its client, its shoot or its number")
    func aSearchDoesNotReachACanceledInvoice() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let kept = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-16),
                                number: 1021, sent: true)
        Self.shoot(kept, named: "Spring recital", on: Self.day(-30))
        let canceled = Self.invoice(context, for: client, shoot: Self.day(-40), number: 1019,
                                    sent: true)
        Self.shoot(canceled, named: "Winter matinee", on: Self.day(-40))
        canceled.closure = .cancelled(on: Self.day(-5), reason: "shoot did not happen")

        let list = Self.present([canceled, kept])
        for words in ["Harbor Light", "Winter matinee", "1019"] {
            list.query = words
            let found = list.shown.flatMap(\.rows).map(\.invoiceID)
            #expect(!found.contains(canceled.persistentModelID),
                    "searching \(words) reached the canceled invoice")
        }
        // The positive control: the same search still finds the invoice that bills.
        list.query = "Harbor Light"
        #expect(list.shown.flatMap(\.rows).map(\.invoiceID) == [kept.persistentModelID])
    }

    @Test("oldest first within each band, and the order does not depend on what the store returned")
    func oldestFirstWithinEachBand() throws {
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let newer = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(-3),
                                 number: 1044, sent: true)
        let older = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                                 number: 1026, sent: true)
        let middle = Self.invoice(context, for: client, shoot: Self.day(-20), due: Self.day(-9),
                                  number: 1030, sent: true)

        // HANDED IN THE WRONG ORDER DELIBERATELY. A collection read from a store
        // carries no order unless the read declares one, so a list that happened to
        // come back sorted would pass while declaring nothing (L343).
        let list = Self.present([newer, middle, older])
        let overdue = try #require(list.bands.first { $0.band == .overdue })
        #expect(overdue.rows.map(\.number) == ["1026", "1030", "1044"])
    }

    @Test("a dateless draft sorts with the oldest, because that is what it is treated as")
    func adatelessDraftSortsOldest() throws {
        let context = try Self.store()
        let client = Self.client(context, "Kestrel Quartet")
        let dated = Self.invoice(context, for: client, shoot: Self.day(-3))
        let dateless = Self.invoice(context, for: client, shoot: nil)

        let list = Self.present([dated, dateless])
        let band = try #require(list.bands.first { $0.band == .draftNeedsSending })
        // It is banded as needing sending on the reading that a missing date is
        // long ago, so it must SORT that way too or the row's position argues with
        // the band it is in (L545).
        #expect(band.rows.map(\.shootDate) == ["no date", Self.written(Self.day(-3))])
    }

    // MARK: held money, which moves rows rather than copying them

    @Test("a client holding money with two open invoices has both moved to the top band")
    func heldMoneyWithTwoOpenInvoicesMovesThem() throws {
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let one = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                               number: 1026, sent: true)
        let two = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(-3),
                               number: 1044, sent: true)

        let list = Self.present([one, two], held: [client: Money(dollars: 500)])
        #expect(list.bands.map(\.band) == [.toPlace])
        // MOVED, NOT COPIED (PRD 46d). Drawing an invoice twice is the fault Dan
        // found in the design file on 2026-09-10, and a count over the bands then
        // disagrees with the list.
        #expect(list.bands.flatMap(\.rows).count == 2)
    }

    @Test("with only one open invoice the money is applied and nothing is moved")
    func heldMoneyWithOneOpenInvoiceMovesNothing() throws {
        // PRD 14h: Ovation applies it itself when there is exactly one open
        // invoice, so there is nothing to ask and no band to ask it in.
        let context = try Self.store()
        let client = Self.client(context, "Riverside Wind Ensemble")
        let only = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                                number: 1033, sent: true)

        let list = Self.present([only], held: [client: Money(dollars: 500)])
        #expect(list.bands.map(\.band) == [.overdue])
    }

    @Test("a paid invoice is not an open one, so two invoices one of which is paid moves nothing")
    func apaidInvoiceIsNotOpen() throws {
        // PRD 14h states both halves, and both are asserted, because refusing only
        // the arithmetic leaves an invoice reading Paid in full beside a control
        // asking whether to put more money on it.
        let context = try Self.store()
        let client = Self.client(context, "Alder Street Opera")
        let open = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                                number: 1037, sent: true)
        let paid = Self.invoice(context, for: client, shoot: Self.day(-40), due: Self.day(-26),
                                number: 1031, sent: true)
        Self.settle(paid, in: context, on: Self.day(-25))

        let list = Self.present([open, paid], held: [client: Money(dollars: 500)])
        #expect(!list.bands.contains { $0.band == .toPlace })
    }

    @Test("a client holding nothing is never moved, however many invoices are open")
    func noHeldMoneyMovesNothing() throws {
        let context = try Self.store()
        let client = Self.client(context, "Ninth Street Players")
        let one = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                               number: 1029, sent: true)
        let two = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(-3),
                               number: 1040, sent: true)

        #expect(!Self.present([one, two]).bands.contains { $0.band == .toPlace })
        // And zero is not "some", which is the shape a presence check gets wrong
        // (L706).
        #expect(!Self.present([one, two], held: [client: .zero])
            .bands.contains { $0.band == .toPlace })
    }

    // DRAFTS COUNT AS OPEN INVOICES (ovation#453). Dan, 2026-09-23: "drafts COUNT
    // as open invoices for PRD 14j. A client with money on account and more than
    // one open invoice, drafts included, has it applied to none of them, and each
    // (draft or sent) offers `Use it here`; their drafts join the held money
    // band." The two cases below asserted the reverse, which had been read off
    // the design record's Cedar Hill fixture rather than decided, and they are
    // inverted rather than adjusted because that reading is what was reversed
    // (L252).

    @Test("a draft is one of the invoices held money could settle, so it joins the band")
    func adraftJoinsTheHeldMoneyBand() throws {
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let one = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                               number: 1026, sent: true)
        let two = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(-3),
                               number: 1044, sent: true)
        let draft = Self.invoice(context, for: client, shoot: Self.day(-2))

        let list = Self.present([one, two, draft], held: [client: Money(dollars: 500)])
        #expect(list.bands.map(\.band) == [.toPlace])
        let place = try #require(list.bands.first { $0.band == .toPlace })
        #expect(place.rows.map(\.number) == ["1026", "1044", "draft"])
        // EACH OFFERS `Use it here`, the draft as well as the sent ones, and the
        // card counts all three under To place rather than the draft under To send.
        #expect(place.rows.map(\.action) == Array(repeating: "Use it here", count: 3))
        #expect(list.card == [.init(label: "To place", count: 3)])
    }

    @Test("two drafts are more than one open invoice, so held money waits on both")
    func twodraftsWaitOnHeldMoney() throws {
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let a = Self.invoice(context, for: client, shoot: Self.day(-4))
        let b = Self.invoice(context, for: client, shoot: Self.day(-2))

        let list = Self.present([a, b], held: [client: Money(dollars: 500)])
        #expect(list.bands.map(\.band) == [.toPlace])
        #expect(list.bands.flatMap(\.rows).count == 2)
    }

    @Test("one draft and one sent invoice are two open invoices, and both wait")
    func adraftAndASentInvoiceBothWait() throws {
        // The issue's own case: money held against one issued invoice and one
        // draft. Before ovation#453 this counted as ONE open invoice, so the money
        // would have been applied to the sent one with no question asked.
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let sent = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(4),
                                number: 1044, sent: true)
        let draft = Self.invoice(context, for: client, shoot: Self.day(-2))

        let list = Self.present([sent, draft], held: [client: Money(dollars: 500)])
        let place = try #require(list.bands.first { $0.band == .toPlace })
        #expect(place.rows.map(\.number) == ["1044", "draft"])
        #expect(list.bands.count == 1)
    }

    // A DRAFT WITH NO PRICE YET SAYS NOTHING ABOUT HELD MONEY (Dan, 2026-09-27,
    // ovation#595): asked what an unpriced draft should show when its client is
    // holding money, he answered "Hide it entirely". Its `Use it here` could only
    // be refused (L109). It STILL COUNTS as open for PRD 14j, so a priced sibling
    // is still asked about rather than having the money put on it by itself.

    /// A draft whose one shoot has no times, so no hours and no amount (PRD 3c).
    private static func unpricedDraft(_ context: ModelContext, for client: Client,
                                      shoot day: BusinessDate) -> Invoice {
        let invoice = Invoice(client: client, kind: .fromABooking, invoiceDate: day,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity,
                              createdOn: nil)
        context.insert(invoice)
        invoice.add(Shoot(name: "Autumn Evensong", when: .dayOnly(day), venue: nil))
        return invoice
    }

    @Test("an unpriced draft is not moved to To place, and its priced sibling still is")
    func anunpricedDraftSaysNothingAboutHeldMoney() throws {
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let sent = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(4),
                                number: 1044, sent: true)
        let draft = Self.unpricedDraft(context, for: client, shoot: Self.day(-2))
        #expect(draft.isUnpriced, "the fixture has to be unpriced for this to prove anything")

        let list = Self.present([sent, draft], held: [client: Money(dollars: 500)])
        let place = try #require(list.bands.first { $0.band == .toPlace },
                                 "the draft still counts as open, so the sent one is asked about")
        #expect(place.rows.map(\.number) == ["1044"])
        #expect(place.rows.map(\.action) == ["Use it here"])
        let row = try #require(list.bands.flatMap(\.rows)
            .first { $0.invoiceID == draft.persistentModelID })
        #expect(row.action == "Add hours")
    }

    @Test("two unpriced drafts wait on Dan and neither offers the money")
    func twounpricedDraftsOfferNothing() throws {
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let a = Self.unpricedDraft(context, for: client, shoot: Self.day(-4))
        let b = Self.unpricedDraft(context, for: client, shoot: Self.day(-2))

        let list = Self.present([a, b], held: [client: Money(dollars: 500)])
        #expect(!list.bands.contains { $0.band == .toPlace })
        #expect(list.bands.flatMap(\.rows).map(\.action) == ["Add hours", "Add hours"])
    }

    @Test("an invoice whose send is unsettled is neither a draft nor sent, and does not count")
    func anunsettledSendIsNotCounted() throws {
        // WHAT THE DECISION DOES NOT SAY IS LEFT AS IT WAS. Dan's words name drafts
        // and sent invoices, and an invoice whose send could not be settled
        // (ovation#45, ovation#460) is neither: it keeps its own band and its own
        // question, `Did it go?`, rather than being swept into this one.
        let context = try Self.store()
        let client = Self.client(context, "Alder Street Opera")
        let draft = Self.invoice(context, for: client, shoot: Self.day(-2))
        let unsettled = Self.invoice(context, for: client, shoot: Self.day(-18),
                                     due: Self.day(-4), number: 1037)
        unsettled.recordSendState(.couldNotDetermine(
            checkedAt: Date(timeIntervalSince1970: 1_794_400_000)))

        let list = Self.present([draft, unsettled], held: [client: Money(dollars: 500)])
        #expect(!list.bands.contains { $0.band == .toPlace })
        #expect(list.bands.map(\.band) == [.draftNeedsSending, .sayWhetherItWasSent])
    }

    @Test("a first send Ovation lost touch with reads Did it go? under its number and counts under To confirm; one still with Gmail asks nothing")
    func aLostFirstSendAsksWhetherItWent() throws {
        let context = try Self.store()
        let lost = Self.invoice(context, for: Self.client(context, "Alder Street Opera"), shoot: Self.day(-18),
                                due: Self.day(-4), number: 1037)
        lost.recordSendState(.attempting(SendAttempt(
            destination: ["office@alder.example"], copied: [], wasRedirected: false, renderSHA256: "abc",
            startedAt: Self.today.instant, document: nil)))

        let asked = Self.present([lost])
        let row = try #require(asked.bands.flatMap(\.rows).first)
        #expect(row.number == "1037")
        #expect(row.action == InvoiceListPresenter.Action.didItGo)
        #expect(asked.card == [.init(label: "To confirm", count: 1)])

        let sending = InvoiceListPresenter(invoices: [lost], heldMoney: [:], today: Self.today,
                                           sendsUnderWay: [lost.id], foundNotRecorded: [])
        let waiting = try #require(sending.bands.flatMap(\.rows).first)
        #expect(waiting.number == "1037")
        #expect(waiting.action == nil)
        #expect(sending.card.isEmpty)
    }

    @Test("an invoice Gmail shows went out, which could not be recorded, shows its number and asks for nothing: lost, marked unsent, or with money held",
          arguments: [true, false], [Int64(0), 500])
    func aFoundFirstSendAsksForNothing(markedUnsent: Bool, held: Int64) throws {
        let context = try Self.store()
        let client = Self.client(context, "Alder Street Opera")
        let found = Self.invoice(context, for: client, shoot: Self.day(-18), due: Self.day(-4), number: 1037)
        let other = Self.invoice(context, for: client, shoot: Self.day(-3))
        let attempt = SendAttempt(destination: ["office@alder.example"], copied: [], wasRedirected: false, renderSHA256: "abc",
                                  startedAt: Self.today.instant, document: nil)
        found.recordSendState(.attempting(attempt))
        if markedUnsent {
            UnsentAnswer.record(.invoice, clearing: attempt, on: found, in: context)
            found.recordDansAnswerNotSent()
        }
        #expect(found.sentStatus == (markedUnsent ? .notSent : .attempting(attempt)))
        #expect(found.unsentAnswers.count == (markedUnsent ? 1 : 0))
        func rows(_ foundNotRecorded: Set<FoundNotRecorded.Named>) -> (row: InvoiceListPresenter.Row?, counted: Int) {
            let list = InvoiceListPresenter(invoices: [found, other], heldMoney: [client: Money(dollars: held)],
                                            today: Self.today, sendsUnderWay: [], foundNotRecorded: foundNotRecorded)
            return (list.bands.flatMap(\.rows).first { $0.invoiceID == found.persistentModelID },
                    list.card.map(\.count).reduce(0, +))
        }

        #expect(rows([]).row?.action != nil)
        let before = rows([]).counted
        let after = rows([.init(email: .invoice, id: found.id, found: FoundSend(at: Self.today.instant))])

        #expect(after.row != nil)
        #expect(after.row?.number == "1037")
        #expect(after.row?.action == nil)
        #expect(after.row?.isCountedOnCard == false)
        #expect(after.counted == before - 1)
    }

    @Test("an invoice whose email could be either of two sends asks Which went? among the sends to confirm, until it is settled",
          arguments: [Int64(0), 500])
    func aSendThatCouldBeEitherAsksWhichWent(held: Int64) throws {
        let context = try Self.store()
        let client = Self.client(context, "Alder Street Opera")
        let found = Self.invoice(context, for: client, shoot: Self.day(-18), due: Self.day(-4), number: 1037)
        let lost = Self.invoice(context, for: Self.client(context, "Linden Consort"), shoot: Self.day(-20), number: 1036)
        Self.invoice(context, for: client, shoot: Self.day(-3))
        for minutes in [0, 5] {
            let attempt = SendAttempt(destination: ["office@alder.example"], copied: [], wasRedirected: false, renderSHA256: "abc",
                                      startedAt: Self.today.instant.addingTimeInterval(TimeInterval(minutes * 60)), document: nil)
            UnsentAnswer.record(.invoice, clearing: attempt, on: found, in: context)
            lost.recordSendState(.attempting(attempt))
        }
        func list(couldBe: [UUID]) -> InvoiceListPresenter {
            InvoiceListPresenter(
                invoices: context.registeredInvoices(), heldMoney: [client: Money(dollars: held)], today: Self.today,
                sendsUnderWay: [], foundNotRecorded: [
                    .init(email: .invoice, id: found.id, found: FoundSend(at: Self.today.instant, couldBe: couldBe))])
        }
        func row(_ list: InvoiceListPresenter) throws -> InvoiceListPresenter.Row {
            try #require(list.bands.flatMap(\.rows).first { $0.invoiceID == found.persistentModelID })
        }
        let sends = found.unsentAnswers.map(\.id)

        let asked = list(couldBe: sends)
        #expect(try row(asked).action == "Which went?")
        #expect(try row(asked).number == "1037")
        #expect(try row(asked).age == nil)
        #expect(try row(asked).cardLine == "To confirm")
        #expect(asked.bands.first { $0.band == .sayWhetherItWasSent }?.rows.map(\.action) == ["Did it go?", "Which went?"])
        #expect(asked.card.first { $0.label == "To confirm" }?.count == 2)

        for other in [[], [sends[0]], [sends[0], UUID()]] {
            let held = list(couldBe: other)
            #expect(try row(held).action == nil)
            #expect(try row(held).isCountedOnCard == false)
        }

        found.recordSendState(.sent(route: .foundInTheMailbox, at: Self.today.instant))
        #expect(try row(list(couldBe: sends)).action != "Which went?")
        #expect(list(couldBe: sends).card.first { $0.label == "To confirm" }?.count == 1)
    }

    @Test("one client's held money never moves another client's invoices")
    func heldMoneyIsScopedToItsOwnClient() throws {
        let context = try Self.store()
        let holder = Self.client(context, "Cedar Hill Youth Orchestra")
        let other = Self.client(context, "Westfield Choral Society")
        let a = Self.invoice(context, for: holder, shoot: Self.day(-30), due: Self.day(-20),
                             number: 1026, sent: true)
        let b = Self.invoice(context, for: holder, shoot: Self.day(-10), due: Self.day(-3),
                             number: 1044, sent: true)
        let theirs = Self.invoice(context, for: other, shoot: Self.day(-20), due: Self.day(-6),
                                  number: 1035, sent: true)

        let list = Self.present([a, b, theirs], held: [holder: Money(dollars: 500)])
        let place = try #require(list.bands.first { $0.band == .toPlace })
        #expect(Set(place.rows.map(\.number)) == ["1026", "1044"])
        let overdue = try #require(list.bands.first { $0.band == .overdue })
        #expect(overdue.rows.map(\.number) == ["1035"])
    }

    // MARK: the card, counted from the rows it claims to count

    @Test("every card line's figure equals the rows it rolls up, on the same derivation")
    func thecardCountsTheRowsBeneathIt() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        Self.invoice(context, for: client, shoot: Self.today)               // to send
        Self.invoice(context, for: client, shoot: Self.day(-2))             // to send
        Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-16),
                     number: 1021, sent: true)                              // to chase
        let check = Self.invoice(context, for: client, shoot: Self.day(-20), due: Self.day(-6),
                                 number: 1033, sent: true)                  // to confirm
        Self.settle(check, in: context, on: Self.day(-5), method: .check, cleared: false)

        let list = Self.present(context.registeredInvoices())
        #expect(list.card == [.init(label: "To send", count: 2),
                              .init(label: "To chase", count: 1),
                              .init(label: "To confirm", count: 1)])
        for line in list.card {
            #expect(line.count == list.bands.flatMap(\.rows)
                .filter { $0.cardLine == line.label }
                .count)
        }
        // AND EVERY ROW THE CARD COUNTS IS A ROW ON THE SCREEN. The two halves
        // together are what stops a figure and the list under it coming apart.
        #expect(list.card.reduce(0) { $0 + $1.count }
                == list.bands.flatMap(\.rows).filter(\.isCountedOnCard).count)
    }

    @Test("a draft that cannot be sent yet is drawn and is not counted on the card")
    func ablockedDraftIsDrawnAndNotCounted() throws {
        // PRD 46f, Dan 2026-09-19. Its lines count things he can act on from the
        // list, and pressing the action on a blocked draft would do nothing.
        let context = try Self.store()
        let client = Self.client(context, "Kestrel Quartet")
        Self.invoice(context, for: client, shoot: Self.today)
        let blocked = Self.invoice(context, for: client, shoot: nil)

        let list = Self.present(context.registeredInvoices())
        let send = list.card.first { $0.label == "To send" }
        #expect(send?.count == 1, "the blocked draft was counted on the card")
        // AND IT IS STILL DRAWN. Not counting it must never become not showing it:
        // the row is how Dan finds out it needs a date at all (PRD 46f).
        #expect(list.bands.flatMap(\.rows).contains { $0.invoiceID == blocked.persistentModelID })
    }

    // MARK: a draft with no line (ovation#914)

    /// A draft that lacks only something to charge: a client whose tax status is
    /// answered, a kind, a date, and no line. A booked one has its shoot's times,
    /// so the hours are not what it waits for.
    private static func linelessDraft(_ context: ModelContext, for client: Client,
                                      offset: Int, booked: Bool) -> Invoice {
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: day(offset),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        if booked {
            let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(day(offset)), venue: nil)
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:30")
            invoice.add(shoot)
        }
        return invoice
    }

    @Test("a draft with no line offers Add a line where Send would be, is not counted to send, and says no price",
          arguments: [false, true], [-2, 0, 3])
    func adraftWithNoLineOffersAddALine(booked: Bool, offset: Int) throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let draft = Self.linelessDraft(context, for: client, offset: offset, booked: booked)
        #expect(draft.wasMadeFromScratch == !booked, "the fixture is not the kind of draft it says")
        #expect(draft.refusals == [.nothingIsBeingCharged], "something else stands in front of the line")

        let list = Self.present([draft])

        let row = try #require(list.bands.flatMap(\.rows).first { $0.invoiceID == draft.persistentModelID })
        #expect(row.action == InvoiceListPresenter.Action.addALine)
        #expect(row.amount == "no price")
        #expect(!row.isCountedOnCard)
        #expect(list.card.isEmpty, "a draft with nothing on it was counted as something to do")
    }

    @Test("once the draft has a line, Send is back on its row and the card counts it",
          arguments: [false, true])
    func adraftGivenALineOffersSendAgain(booked: Bool) throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let draft = Self.linelessDraft(context, for: client, offset: -2, booked: booked)
        #expect(Self.present([draft]).bands.flatMap(\.rows).map(\.action)
                == [InvoiceListPresenter.Action.addALine])

        draft.add(LineItem.flat(Money(dollars: 400), describedAs: "Print, 16 by 20"))

        let list = Self.present([draft])
        #expect(list.bands.flatMap(\.rows).map(\.action) == [InvoiceListPresenter.Action.send])
        #expect(list.card == [.init(label: "To send", count: 1)])
    }

    // MARK: a draft with no client (ovation#914)

    @Test("a draft with a line and no client says No client, waits on Choose where Send would be, and is not counted to send",
          arguments: [false, true])
    func adraftWithNoClientWaitsOnAClient(booked: Bool) throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let draft = Self.linelessDraft(context, for: client, offset: -2, booked: booked)
        draft.add(LineItem.flat(Money(dollars: 400), describedAs: "Print, 16 by 20"))
        #expect(Self.present([draft]).bands.flatMap(\.rows).map(\.action)
                == [InvoiceListPresenter.Action.send], "the fixture waits on something besides its client")

        draft.client = nil

        let list = Self.present([draft])
        let row = try #require(list.bands.flatMap(\.rows).first)
        #expect(row.client == "No client")
        #expect(row.action == InvoiceListPresenter.Action.chooseAClient)
        #expect(!row.isCountedOnCard)
        #expect(list.card.isEmpty, "a draft with nobody to send it to was counted to send")
    }

    /// THE SEND GATE ASKS FOR THE LINE BEFORE THE CLIENT, and the row names what
    /// the gate would say, so the two cannot name different things.
    @Test("a draft with neither a line nor a client names the line first, as the send gate does")
    func adraftWithNeitherNamesTheLineFirst() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let draft = Self.linelessDraft(context, for: client, offset: -2, booked: false)
        draft.client = nil

        let row = try #require(Self.present([draft]).bands.flatMap(\.rows).first)

        #expect(row.client == "No client")
        #expect(row.action == InvoiceListPresenter.Action.addALine)
        #expect(ReviewGate.refusal(for: draft, footer: .fixed, launch: .beforeAnyFixture)
                == ReviewGate.sentence(for: .nothingIsBeingCharged))
    }

    @Test("a line with nothing to count is not drawn, because a card of zeroes is noise")
    func acardLineWithNothingIsNotDrawn() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        Self.invoice(context, for: client, shoot: Self.today)

        let list = Self.present(context.registeredInvoices())
        #expect(list.card.map(\.label) == ["To send"])
    }

    @Test("a row the top band moved is counted under To place, never under the band it left")
    func amovedRowIsCountedWhereItIsDrawn() throws {
        // The design file derives the row's action once for exactly this reason:
        // counting it in the band it was taken out of is how the card and the list
        // come apart.
        let context = try Self.store()
        let client = Self.client(context, "Cedar Hill Youth Orchestra")
        let one = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-20),
                               number: 1026, sent: true)
        let two = Self.invoice(context, for: client, shoot: Self.day(-10), due: Self.day(-3),
                               number: 1044, sent: true)

        let list = Self.present([one, two], held: [client: Money(dollars: 500)])
        #expect(list.card == [.init(label: "To place", count: 2)])
        #expect(!list.card.contains { $0.label == "To chase" })
    }

    // MARK: what a row says

    @Test("a draft's invoice column says draft, and so does one holding a number it never sent with")
    func adraftSaysDraftEvenHoldingANumber() throws {
        // PRD 46g, Dan 2026-09-19. The column means the client has this number, not
        // that one was reserved.
        let context = try Self.store()
        let client = Self.client(context, "Riverside Wind Ensemble")
        let plain = Self.invoice(context, for: client, shoot: Self.day(-2))
        let holding = Self.invoice(context, for: client, shoot: Self.day(-1), number: 1041)

        let list = Self.present([plain, holding])
        let band = try #require(list.bands.first { $0.band == .draftNeedsSending })
        #expect(band.rows.map(\.number) == ["draft", "draft"])
    }

    @Test("a part paid row says which figure it is showing, because the export disagrees on purpose")
    func apartPaidRowNamesItsFigure() throws {
        // PRD section 6: under accrual the export carries the invoice's FULL value
        // in the year it was issued, so the same invoice is two different numbers
        // in two places deliberately, and an unlabelled pair reads as a defect.
        let context = try Self.store()
        let client = Self.client(context, "Westfield Choral Society")
        let part = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-16),
                                number: 1021, sent: true, amount: 1000)
        Self.settle(part, in: context, on: Self.day(-10), amount: Money(dollars: 400))

        let list = Self.present([part])
        let row = try #require(list.bands.flatMap(\.rows).first)
        #expect(row.amount.contains("owed of"))
        #expect(row.amount == "688.75 owed of 1,088.75", "a part paid row shows what is owed and the total")
    }

    @Test("a row paid beyond its total shows its total and never a negative amount owed")
    func anoverpaidRowShowsNothingNegative() throws {
        let context = try Self.store()
        let client = Self.client(context, "Westfield Choral Society")
        let over = Self.invoice(context, for: client, shoot: Self.day(-30), due: Self.day(-16),
                                number: 1022, sent: true, amount: 1000)
        Self.settle(over, in: context, on: Self.day(-10), amount: Money(dollars: 1200))
        try #require(over.amountOutstanding.price.map { $0 < .zero } == true, "the fixture no longer owes less than nothing")

        let row = try #require(Self.present([over]).bands.flatMap(\.rows).first)
        #expect(!row.amount.hasPrefix("-"))
        #expect(!row.amount.contains("owed"))
    }

    @Test("an ordinary row shows one figure and does not label it")
    func anordinaryRowIsJustTheAmount() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let plain = Self.invoice(context, for: client, shoot: Self.today, amount: 1000)

        let row = try #require(Self.present([plain]).bands.flatMap(\.rows).first)
        #expect(!row.amount.contains("owed"))
    }

    // MARK: the shoot, which carries the row's weight

    @Test("the shoot is its own field beside the client, never one string with both")
    func theshootIsItsOwnField() throws {
        // Dan, 2026-09-09: the shoot carries the weight and the client is drawn
        // lighter, settled against three alternatives. Flattening them into one
        // string makes that impossible to draw and the decision unenforceable.
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let invoice = Self.invoice(context, for: client, shoot: Self.today)
        Self.shoot(invoice, named: "Tosca, opening night", on: Self.today)

        let row = try #require(Self.present([invoice]).bands.flatMap(\.rows).first)
        #expect(row.client == "Harbor Light Opera")
        #expect(row.shoot == "Tosca, opening night")
        #expect(row.otherShoots == 0)
    }

    @Test("a combined invoice names its last shoot and counts the rest")
    func acombinedInvoiceNamesTheLastShoot() throws {
        // PRD 5.1a: Dan combines drafts, each shoot its own line, so the row has
        // several shoots to show in one cell.
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let invoice = Self.invoice(context, for: client, shoot: Self.day(-5))
        Self.shoot(invoice, named: "Tosca, dress rehearsal", on: Self.day(-5))
        Self.shoot(invoice, named: "Tosca, opening night", on: Self.day(-1))

        let row = try #require(Self.present([invoice]).bands.flatMap(\.rows).first)
        #expect(row.shoot == "Tosca, opening night")
        #expect(row.otherShoots == 1)
    }

    @Test("a run inside one month spans its dates without repeating the month")
    func arunInsideOneMonthCollapsesTheSpan() throws {
        let context = try Self.store()
        let client = Self.client(context, "Harbor Light Opera")
        let invoice = Self.invoice(context, for: client, shoot: Self.day(-5))
        Self.shoot(invoice, named: "Tosca, dress rehearsal", on: Self.day(-5))
        Self.shoot(invoice, named: "Tosca, opening night", on: Self.day(-1))

        let row = try #require(Self.present([invoice]).bands.flatMap(\.rows).first)
        // 7 to 11 Nov 2026, rather than "7 Nov 2026 to 11 Nov 2026".
        #expect(row.shootDate == "7 to 11 Nov 2026")
    }

    @Test("a comped invoice says comped rather than showing a zero among the money")
    func acompedInvoiceSaysSo() throws {
        // PRD 1b: a zero invoice is an ordinary invoice that happens to total
        // nothing, and a bare 0.00 in a column of money reads as a fault.
        let context = try Self.store()
        let client = Self.client(context, "Thornbury Youth Theatre")
        let comped = Self.invoice(context, for: client, shoot: Self.today, amount: 0)

        let row = try #require(Self.present([comped]).bands.flatMap(\.rows).first)
        #expect(row.amount == "comped")
    }

    /// ovation#983, Dan 2026-12-16: a total below zero shows its true negative, the
    /// same on the list, the invoice screen and the PDF. $375 of charges and a
    /// correction of minus $500, taxed at 8.875%: -125.00 and -11.09 of tax.
    @Test("a draft below zero shows its true negative total, which the lines the invoice screen prints add up to")
    func aDraftBelowZeroShowsItsTrueNegative() throws {
        let context = try Self.store()
        let client = Self.client(context, "Thornbury Youth Theatre")
        let draft = Self.invoice(context, for: client, shoot: Self.today, amount: 375)
        draft.add(LineItem.flat(Money(dollars: -500), describedAs: "Correction"))
        try #require(draft.total.price.map { $0 < .zero } == true, "the fixture no longer totals below zero")

        let row = try #require(Self.present([draft]).bands.flatMap(\.rows).first)
        #expect(row.amount == "-136.09")

        // The list prints no lines of its own, so its figure is added up from the
        // lines Dan reads when he opens the row.
        let screen = InvoiceScreenPresenter(invoice: draft, footer: .fixed, launch: .beforeAnyFixture,
                                            today: Self.today, serviceTypes: [], documentsRoot: nil)
        let lines = try screen.lines.map { try InvoiceFixtures.cents(printed: $0.amount) }.reduce(0, +)
        let tax = try #require(screen.money.first { $0.label.hasPrefix("Sales tax") })
        #expect(try InvoiceFixtures.cents(printed: row.amount)
                == lines + (try InvoiceFixtures.cents(printed: tax.value)))
    }

    // MARK: a check not cleared 7 days after it was recorded (ovation#546)

    /// A sent invoice paid in full by a check recorded that many days before today.
    private static func paidByCheck(_ context: ModelContext, for client: Client,
                                    recordedDaysAgo days: Int, number: Int64) -> Invoice {
        let invoice = Self.invoice(context, for: client, shoot: Self.day(-40), due: Self.day(-26),
                                   number: number, sent: true)
        Self.settle(invoice, in: context, on: Self.day(-days), method: .check, cleared: false)
        return invoice
    }

    @Test("a check not cleared 7 days after it was recorded leads the list, under held money")
    func alateCheckLeadsTheList() throws {
        let context = try Self.store()
        let saints = Self.client(context, "Saint Anne's Chamber Series")
        let linden = Self.client(context, "Linden Park Brass")
        let harbor = Self.client(context, "Harbor Light Opera")
        let late = Self.paidByCheck(context, for: saints, recordedDaysAgo: 9, number: 1033)
        let recent = Self.paidByCheck(context, for: linden, recordedDaysAgo: 3, number: 1036)
        // A draft whose shoot is today, which led the list before this.
        let today = Self.invoice(context, for: harbor, shoot: Self.today)

        let list = Self.present([recent, today, late])
        #expect(list.bands.map(\.band)
                == [.checkNotClearedAfterSevenDays, .draftShootToday, .checkNotCleared])
        #expect(list.bands.first?.rows.map(\.number) == ["1033"])
        // THE RECENT CHECK KEEPS ITS PLACE among the checks: only the late one moves.
        #expect(list.bands.last?.rows.map(\.number) == ["1036"])
    }

    @Test("two late checks are ordered by the day each check was recorded, oldest first")
    func lateChecksAreOrderedByTheirRecordedDay() throws {
        // PRD 46h: the check waiting longest is what makes an invoice late, so
        // among late checks it leads. The shoots run the OTHER way on purpose, so
        // an order read off the shoot date cannot pass this.
        let context = try Self.store()
        let saints = Self.client(context, "Saint Anne's Chamber Series")
        let linden = Self.client(context, "Linden Park Brass")
        let olderShootNewerCheck = Self.invoice(context, for: saints, shoot: Self.day(-60),
                                                due: Self.day(-46), number: 1020, sent: true)
        Self.settle(olderShootNewerCheck, in: context, on: Self.day(-8), method: .check,
                    cleared: false)
        let newerShootOlderCheck = Self.invoice(context, for: linden, shoot: Self.day(-30),
                                                due: Self.day(-16), number: 1030, sent: true)
        Self.settle(newerShootOlderCheck, in: context, on: Self.day(-20), method: .check,
                    cleared: false)

        let list = Self.present([olderShootNewerCheck, newerShootOlderCheck])
        let late = try #require(list.bands.first { $0.band == .checkNotClearedAfterSevenDays })
        #expect(late.rows.map(\.number) == ["1030", "1020"])
    }

    @Test("the late check carries no mark of its own: the same word, no age, counted as before")
    func alateCheckHasNoMarkOfItsOwn() throws {
        let context = try Self.store()
        let saints = Self.client(context, "Saint Anne's Chamber Series")
        let linden = Self.client(context, "Linden Park Brass")
        let late = Self.paidByCheck(context, for: saints, recordedDaysAgo: 9, number: 1033)
        let recent = Self.paidByCheck(context, for: linden, recordedDaysAgo: 3, number: 1036)

        let list = Self.present([late, recent])
        let rows = list.bands.flatMap(\.rows)
        let lateRow = try #require(rows.first { $0.number == "1033" })
        let recentRow = try #require(rows.first { $0.number == "1036" })
        // POSITION IS THE WHOLE CALLOUT (Dan, 2026-09-29). Its due date passed 26
        // days ago, and an age word there would be a mark the round did not choose.
        #expect(lateRow.action == InvoiceListPresenter.Action.markCleared)
        #expect(lateRow.age == nil)
        #expect(recentRow.age == nil)
        #expect(list.card == [InvoiceListPresenter.CardLine(label: "To confirm", count: 2)])
    }

    @Test("the seven days are counted from the recorded date against the injected day")
    func thesevenDaysAreCountedFromTheRecordedDate() throws {
        let context = try Self.store()
        let saints = Self.client(context, "Saint Anne's Chamber Series")
        let check = Self.paidByCheck(context, for: saints, recordedDaysAgo: 6, number: 1033)

        // Six days after it was recorded it is still an ordinary check.
        #expect(Self.present([check]).bands.map(\.band) == [.checkNotCleared])
        // The next day, read against a later injected day and nothing else changed,
        // it has turned late.
        let tomorrow = InvoiceListPresenter(invoices: [check], heldMoney: [:], today: Self.day(1),
                                            sendsUnderWay: [], foundNotRecorded: [])
        #expect(tomorrow.bands.map(\.band) == [.checkNotClearedAfterSevenDays])
    }

    @Test("a check that has cleared is paid, however long ago it was recorded")
    func aclearedCheckIsNeverLate() throws {
        let context = try Self.store()
        let saints = Self.client(context, "Saint Anne's Chamber Series")
        let invoice = Self.invoice(context, for: saints, shoot: Self.day(-40), due: Self.day(-26),
                                   number: 1033, sent: true)
        Self.settle(invoice, in: context, on: Self.day(-30), method: .check, cleared: true)
        #expect(Self.present([invoice]).bands.map(\.band) == [.paidOrCleared])
    }

    // MARK: searching the list (ovation#449)

    /// The design round's own search: one client, with invoices in three bands.
    private static func cedarHillAndOthers(_ context: ModelContext) -> [Invoice] {
        let cedar = Self.client(context, "Cedar Hill Youth Orchestra")
        let harbor = Self.client(context, "Harbor Light Opera")
        let overdue = Self.invoice(context, for: cedar, shoot: Self.day(-30), due: Self.day(-16),
                                   number: 1026, sent: true)
        Self.shoot(overdue, named: "Family concert", on: Self.day(-30))
        let draft = Self.invoice(context, for: cedar, shoot: Self.day(-2))
        Self.shoot(draft, named: "Side by Side concert", on: Self.day(-2))
        let paid = Self.invoice(context, for: cedar, shoot: Self.day(-60), due: Self.day(-46),
                                number: 1011, sent: true)
        // NO NAMED SHOOT ON THE PAID ONE: a shoot with no hours makes an invoice
        // unpriced, and an unpriced invoice is never paid (ovation#582).
        Self.settle(paid, in: context, on: Self.day(-50))
        let other = Self.invoice(context, for: harbor, shoot: Self.day(-25), due: Self.day(-11),
                                 number: 1021, sent: true)
        Self.shoot(other, named: "Tosca, opening night", on: Self.day(-25))
        let ahead = Self.invoice(context, for: harbor, shoot: Self.day(10))
        Self.shoot(ahead, named: "Autumn Winds", on: Self.day(10))
        return [overdue, draft, paid, other, ahead]
    }

    @Test("a search narrows the bands in place: each match stays in its band, a band with none goes")
    func asearchNarrowsTheBandsInPlace() throws {
        let context = try Self.store()
        let list = Self.present(Self.cedarHillAndOthers(context))
        list.query = "Cedar Hill"

        #expect(list.shown.map(\.band) == [.overdue, .draftNeedsSending, .paidOrCleared])
        #expect(list.shown.map { $0.rows.map(\.number) } == [["1026"], ["draft"], ["1011"]])
        // EACH MATCH KEEPS THE BAND IT CAME FROM: the narrowed list is the full one
        // with rows taken out, never a second reading of where they belong.
        for band in list.shown {
            let whole = try #require(list.bands.first { $0.band == band.band })
            #expect(band.rows.allSatisfy { row in whole.rows.contains(row) })
        }
        // AND THE CARD IS NOT NARROWED. It counts what needs Dan, and a search does
        // not change what needs him (the round held it identical).
        #expect(list.card == Self.present(Self.cedarHillAndOthers(try Self.store())).card)
    }

    @Test("no search, or one of only spaces, shows the whole list")
    func anemptySearchShowsEverything() throws {
        let context = try Self.store()
        let list = Self.present(Self.cedarHillAndOthers(context))
        #expect(list.shown == list.bands)
        list.query = "   "
        #expect(list.shown == list.bands)
        #expect(!list.isSearching)
    }

    @Test("a search ignores case and accents, and matches the shoot and the number too")
    func asearchMatchesClientShootAndNumber() throws {
        let context = try Self.store()
        let list = Self.present(Self.cedarHillAndOthers(context))

        list.query = "cedar hill"
        #expect(list.shown.flatMap(\.rows).count == 3)
        list.query = "TOSCA"
        #expect(list.shown.flatMap(\.rows).map(\.number) == ["1021"])
        list.query = "1011"
        #expect(list.shown.map(\.band) == [.paidOrCleared])
        #expect(list.shown.flatMap(\.rows).map(\.number) == ["1011"])
        list.query = "Cédar"
        #expect(list.shown.flatMap(\.rows).count == 3)
    }

    @Test("a combined invoice is found by any of its shoots, not only the one it names")
    func acombinedInvoiceIsFoundByAnyShoot() throws {
        let context = try Self.store()
        let harbor = Self.client(context, "Harbor Light Opera")
        let combined = Self.invoice(context, for: harbor, shoot: Self.day(-2))
        Self.shoot(combined, named: "Tosca, dress rehearsal", on: Self.day(-4))
        Self.shoot(combined, named: "Tosca, opening night", on: Self.day(-2))

        let list = Self.present([combined])
        list.query = "dress rehearsal"
        #expect(list.shown.flatMap(\.rows).map(\.shoot) == ["Tosca, opening night"])
    }

    @Test("the word draft is not a number, so searching it finds no invoice by its column")
    func draftIsNotSearchedAsANumber() throws {
        // A SEARCH IS NOT A STATE FILTER (the round's own reasoning: each match
        // keeps its band, so none is needed). `draft` is the column saying there is
        // no number, and matching it would turn the search into one.
        let context = try Self.store()
        let list = Self.present(Self.cedarHillAndOthers(context))
        list.query = "draft"
        #expect(list.shown.isEmpty)
    }

    @Test("a search matching nothing shows nothing, and the list still knows it holds invoices")
    func asearchMatchingNothing() throws {
        let context = try Self.store()
        let list = Self.present(Self.cedarHillAndOthers(context))
        list.query = "Westfield"
        #expect(list.shown.isEmpty)
        #expect(!list.bands.isEmpty)
        #expect(list.isSearching)
    }

    // MARK: helpers

    private static func written(_ day: BusinessDate) -> String {
        BusinessCalendar.shortDate(day) ?? ""
    }

    /// Puts money on an invoice through the real models.
    private static func settle(_ invoice: Invoice, in context: ModelContext, on day: BusinessDate,
                               method: PaymentMethod = .zelle, cleared: Bool = true,
                               amount: Money? = nil) {
        guard let paid = amount ?? invoice.total.price else {
            Issue.record("an invoice with no price cannot be settled in full")
            return
        }
        let payment = Payment(client: invoice.client, amount: paid, method: method,
                              receivedOn: day)
        context.insert(payment)
        if cleared, method.gainsAClearedStep { _ = payment.markCleared(on: day) }
        let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: paid,
                                           allocatedOn: day,
                                           source: .recordedWithThePayment)
        context.insert(allocation)
        invoice.allocations.append(allocation)
        payment.allocations.append(allocation)
    }
}

private extension ModelContext {
    /// Every invoice inserted in this test, in no particular order, which is the
    /// point: the presenter declares the order, not the store.
    func registeredInvoices(excluding: Invoice? = nil) -> [Invoice] {
        let all = (try? fetch(FetchDescriptor<Invoice>())) ?? []
        return all.filter { $0.persistentModelID != excluding?.persistentModelID }
    }
}
