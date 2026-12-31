import Foundation
import SwiftData
import Testing

/// ovation#96 and ovation#692. Money that arrives before an invoice is sent: a
/// deposit recorded on a draft, a deposit recorded for a client with no draft yet,
/// held money moving onto and off a draft as its total changes, and deleting an
/// unsent draft with an answer about any money on it.
///
/// THE MOVES ARE DRIVEN THROUGH THE REAL PASS, `HeldMoneyPass` over the store, and the
/// real writers that change a draft's total, because Dan's three decisions of
/// 2026-12-12 are about what happens by itself after an ordinary edit. Calling
/// `placeHeldMoney` directly would prove the arithmetic and not that anything runs it.
///
/// EVERY CASE READS THE STORE BACK FROM A FRESH CONTEXT, because the writers each
/// save in a context of their own and what matters is what was committed.
@MainActor
struct DepositTests {

    /// 2026-09-26 12:00 America/New_York.
    private static let noon = Date(timeIntervalSince1970: 1_790_438_400)
    private static let today = BusinessDate.stamping(noon)

    private struct World {
        let container: ModelContainer
        let client: Client

        var allocator: PaymentAllocator { PaymentAllocator(modelContainer: container) }

        func invoice(_ id: UUID) throws -> Invoice {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first { $0.id == id })
        }

        func held() throws -> Money {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Client>())
                .first { $0.id == client.id }).moneyHeld
        }

        func payments() throws -> [Payment] {
            try ModelContext(container).fetch(FetchDescriptor<Payment>())
        }

        func history(_ id: UUID) throws -> [String] {
            InvoiceHistory(try invoice(id), readOn: .inTheFixturesYear).entries
                .map { [$0.when, $0.what, $0.more].compactMap { $0 }.joined(separator: " | ") }
        }
    }

    private static func world(clientNamed name: String = "Cedar Hill Youth Orchestra") throws -> World {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: name, taxStatus: .exempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        try context.save()
        return World(container: container, client: client)
    }

    /// A draft for the world's client as a booking makes one: one shoot with no times
    /// and its photography line with no hours, so it totals 0.00 until times are typed.
    /// With `from` and `until` the shoot is timed and the draft priced at $250 an hour.
    private static func draft(_ world: World, from: String? = nil, until: String? = nil)
        throws -> (invoice: UUID, invoiceID: PersistentIdentifier, shoot: PersistentIdentifier) {
        let context = ModelContext(world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>())
            .first { $0.id == world.client.id })
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity,
                              createdOn: today)
        context.insert(invoice)
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(today), venue: "St Anne's")
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Photography", for: shoot)
        invoice.add(line)
        line.hours = nil
        shoot.shotFrom = from.flatMap(ClockTime.init)
        shoot.shotUntil = until.flatMap(ClockTime.init)
        try context.save()
        return (invoice.id, invoice.persistentModelID, shoot.persistentModelID)
    }

    private static func attempt() -> SendAttempt {
        SendAttempt(destination: ["booker@example.com"], copied: [], wasRedirected: false,
                    renderSHA256: "x", startedAt: noon, document: nil)
    }

    private static func problems() -> ProblemsStore {
        ProblemsStore(journal: InMemoryProblemsJournal())
    }

    /// Waits on the condition itself, bounded, so a pass that never comes fails with
    /// its name rather than hanging the run.
    private static func eventually(_ condition: () throws -> Bool) async throws -> Bool {
        for _ in 0..<300 {
            if try condition() { return true }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return try condition()
    }

    // MARK: a failed save

    /// The money a failed write could move, read back from the store.
    private static func money(in world: World, _ first: UUID, _ second: UUID) throws -> [String] {
        try [world.invoice(first).amountPaid, world.invoice(second).amountPaid, world.held()].map { "\($0)" }
            + world.payments().map { "payment \($0.amount) cleared \(String(describing: $0.clearedOn))" }
    }

    /// Two priced drafts, $500 and $250. Every case but the two that record money
    /// first records $600 by check onto the first, which takes $500 and holds $100,
    /// and `removeHeld` then puts the $100 on the second.
    @Test("money recorded, placed, applied, cleared or released by a failed save is not stored by the next save",
          arguments: ["record", "deposit", "clear", "allocate", "apply", "place", "release", "removeHeld"])
    func afailedMoneyWriteIsNotLeftBehind(write: String) async throws {
        let world = try Self.world()
        let first = try Self.draft(world, from: "19:00", until: "21:00")
        let second = try Self.draft(world, from: "19:00", until: "20:00")
        let allocator = world.allocator
        var payment: PersistentIdentifier?
        if !["record", "deposit"].contains(write) {
            payment = try await allocator.record(Money(dollars: 600), method: .check, receivedOn: Self.today,
                                                 onto: first.invoiceID, press: UUID()).payment
        }
        if write == "removeHeld" { _ = try await allocator.applyHeldMoney(to: second.invoiceID, on: Self.today) }
        let before = try Self.money(in: world, first.invoice, second.invoice)

        await FailingSaves.failing(world.container) {
            switch write {
            case "record":
                _ = try await allocator.record(Money(dollars: 600), method: .check, receivedOn: Self.today,
                                               onto: first.invoiceID, press: UUID())
            case "deposit":
                _ = try await allocator.recordDeposit(Money(dollars: 300), method: .check, receivedOn: Self.today,
                                                      for: world.client.persistentModelID, press: UUID())
            case "clear":
                try await allocator.markCleared(try #require(payment), on: Self.today)
            case "allocate":
                try await allocator.allocate(Money(dollars: 50), from: try #require(payment),
                                             to: second.invoiceID, on: Self.today)
            case "apply":
                _ = try await allocator.applyHeldMoney(to: second.invoiceID, on: Self.today)
            case "place":
                _ = try await allocator.placeHeldMoney(on: Self.today)
            case "release":
                try await allocator.releaseAllAllocations(of: first.invoiceID, on: Self.today)
            default:
                _ = try await allocator.removeHeldMoney(from: second.invoiceID, on: Self.today)
            }
        }
        try FailingSaves.saveSomethingElse(in: world.container)

        #expect(try Self.money(in: world, first.invoice, second.invoice) == before)
    }

    // MARK: a payment on a draft (part 1)

    @Test("a payment on a priced draft goes on the draft up to what it owes, and the rest is held")
    func apaymentOnAPricedDraft() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "21:00")

        let recorded = try await world.allocator
            .record(Money(dollars: 600), method: .zelle, receivedOn: Self.today,
                    onto: draft.invoiceID, press: UUID())

        let read = try world.invoice(draft.invoice)
        #expect(read.total == .priced(Money(dollars: 500)))
        #expect(recorded.allocated == Money(dollars: 500))
        #expect(recorded.held == Money(dollars: 100))
        #expect(read.amountPaid == Money(dollars: 500))
        #expect(read.amountOutstanding == .priced(.zero), "an invoice never takes more than it is owed")
        #expect(try world.held() == Money(dollars: 100))
        let standing = try #require(read.allocations.only)
        #expect(!standing.isHeldMoney, "a deposit reads as an ordinary payment (PRD 14m)")
        #expect(try world.payments().count == 1, "one press is one payment")
    }

    @Test("a payment on a draft still at 0.00 is all held for the client, and named a deposit")
    func apaymentOnAnUnpricedDraftIsHeld() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world)

        let recorded = try await world.allocator
            .record(Money(dollars: 400), method: .check, receivedOn: Self.today,
                    onto: draft.invoiceID, press: UUID())

        #expect(recorded.allocated == .zero)
        #expect(recorded.held == Money(dollars: 400))
        #expect(try world.invoice(draft.invoice).amountPaid == .zero)
        #expect(try world.held() == Money(dollars: 400))
        let payment = try #require(try world.payments().only)
        #expect(payment.client?.id == world.client.id, "held money belongs to the client")
        let page = try #require(ClientsPresenter(clients: try ModelContext(world.container)
            .fetch(FetchDescriptor<Client>())).pages[world.client.id])
        #expect(page.heldSaid == "Deposit received 26 Sep")
    }

    @Test("the same press on a draft arriving twice records one payment")
    func onePressOnADraftIsOnePayment() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "21:00")
        let press = UUID()

        let first = try await world.allocator
            .record(Money(dollars: 200), method: .zelle, receivedOn: Self.today,
                    onto: draft.invoiceID, press: press)
        let second = try await world.allocator
            .record(Money(dollars: 200), method: .zelle, receivedOn: Self.today,
                    onto: draft.invoiceID, press: press)

        #expect(first == second)
        #expect(try world.payments().count == 1)
        #expect(try world.invoice(draft.invoice).amountPaid == Money(dollars: 200))
    }

    @Test("an unsettled send and a deleted draft take no payment, each refused by name")
    func unsettledAndClosedAreRefused() async throws {
        let world = try Self.world()
        let attempting = try Self.draft(world, from: "19:00", until: "21:00")
        let undetermined = try Self.draft(world, from: "19:00", until: "21:00")
        let deleted = try Self.draft(world, from: "19:00", until: "21:00")
        let context = ModelContext(world.container)
        for invoice in try context.fetch(FetchDescriptor<Invoice>()) {
            if invoice.id == attempting.invoice {
                invoice.recordSendState(.attempting(Self.attempt()))
            } else if invoice.id == undetermined.invoice {
                invoice.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
            } else if invoice.id == deleted.invoice {
                invoice.closure = .deleted(on: Self.today, reason: "never going to bill it")
            }
        }
        try context.save()

        for id in [attempting.invoiceID, undetermined.invoiceID] {
            await #expect(throws: PaymentRecordingRefusal.sendIsUnsettled) {
                try await world.allocator.record(Money(dollars: 100), method: .zelle,
                                                 receivedOn: Self.today, onto: id, press: UUID())
            }
        }
        await #expect(throws: PaymentRecordingRefusal.invoiceIsClosed) {
            try await world.allocator.record(Money(dollars: 100), method: .zelle,
                                             receivedOn: Self.today, onto: deleted.invoiceID,
                                             press: UUID())
        }
        #expect(try world.payments().isEmpty)
    }

    // MARK: a deposit before any booking (part 4)

    @Test("a deposit for a client with no invoice is held for them, named Deposit received")
    func adepositBeforeAnyBooking() async throws {
        let world = try Self.world()

        let recorded = try await world.allocator
            .recordDeposit(Money(dollars: 750), method: .zelle, receivedOn: Self.today,
                           for: world.client.persistentModelID, press: UUID())

        #expect(recorded.allocated == .zero)
        #expect(recorded.held == Money(dollars: 750))
        #expect(try world.held() == Money(dollars: 750))
        let payment = try #require(try world.payments().only)
        #expect(payment.method == .zelle)
        #expect(payment.receivedOn == Self.today)
        let page = try #require(ClientsPresenter(clients: try ModelContext(world.container)
            .fetch(FetchDescriptor<Client>())).pages[world.client.id])
        #expect(page.held == "$750.00")
        #expect(page.heldSaid == "Deposit received 26 Sep")
    }

    @Test("a deposit press arriving twice is one deposit, and nothing or less is refused")
    func adepositPressIsOneDeposit() async throws {
        let world = try Self.world()
        let press = UUID()

        try await world.allocator.recordDeposit(Money(dollars: 300), method: .check,
                                                receivedOn: Self.today,
                                                for: world.client.persistentModelID, press: press)
        let again = try await world.allocator
            .recordDeposit(Money(dollars: 300), method: .check, receivedOn: Self.today,
                           for: world.client.persistentModelID, press: press)

        #expect(again.held == Money(dollars: 300))
        #expect(try world.payments().count == 1)
        for asked in [Money.zero, Money(cents: -100)] {
            await #expect(throws: PaymentRecordingRefusal.amountIsNotPositive(asked: asked)) {
                try await world.allocator.recordDeposit(asked, method: .check,
                                                        receivedOn: Self.today,
                                                        for: world.client.persistentModelID,
                                                        press: UUID())
            }
        }
        #expect(try world.payments().count == 1)
    }

    @Test("a deposit for a client no longer in the store is refused by name and writes nothing")
    func adepositForAMissingClientIsRefused() async throws {
        let world = try Self.world()
        let context = ModelContext(world.container)
        let gone = Client(name: "Ashgrove Chamber Players", taxStatus: .exempt)
        context.insert(gone)
        try context.save()
        let goneID = gone.persistentModelID
        context.delete(gone)
        try context.save()

        await #expect(throws: PaymentRecordingRefusal.noSuchClient) {
            try await world.allocator.recordDeposit(Money(dollars: 100), method: .zelle,
                                                    receivedOn: Self.today, for: goneID,
                                                    press: UUID())
        }
        #expect(try world.payments().isEmpty)
    }

    // MARK: held money moving by itself

    /// Decision 1: a deposit recorded on a draft still at 0.00 is held, and moves
    /// onto that draft by itself once its hours are entered.
    @Test("a deposit held off a 0.00 draft moves onto it once its hours are entered, and the history says so")
    func decisionOneTheHoursArriveAfterTheDeposit() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world)
        let pass = HeldMoneyPass(over: world.container, problems: Self.problems(), now: { Self.noon })
        try await world.allocator.record(Money(dollars: 500), method: .zelle,
                                         receivedOn: Self.today, onto: draft.invoiceID,
                                         press: UUID())
        await pass.pass()
        #expect(try world.invoice(draft.invoice).amountPaid == .zero, "nothing fits a 0.00 draft")
        #expect(try world.held() == Money(dollars: 500))

        let times = ShootTimesWriter(modelContainer: world.container)
        try await times.setStart(ClockTime("19:00"), on: draft.shoot, on: .stamping(Self.noon))
        try await times.setEnd(ClockTime("20:30"), on: draft.shoot, on: .stamping(Self.noon))

        #expect(try await Self.eventually {
            try world.invoice(draft.invoice).amountPaid == Money(dollars: 375)
        }, "the pass did not put the deposit on the draft once it was priced")
        #expect(try world.held() == Money(dollars: 125))
        #expect(try world.history(draft.invoice).contains("26 Sep | Held money applied | $375.00"))
        withExtendedLifetime(pass) {}
    }

    /// Decision 2: a booking reaching Ovation for a client already holding deposit
    /// money gets that money on its new draft, up to the draft's total.
    @Test("a booking arriving for a client holding a deposit gets it on the new draft, up to its total")
    func decisionTwoTheBookingArrivesAfterTheDeposit() async throws {
        let record = try Self.bookingRecord()
        let world = try Self.world(clientNamed: "Ashgrove Chamber Players")
        let context = ModelContext(world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        client.downbeatClientID = record.client.id
        try context.save()
        let pass = HeldMoneyPass(over: world.container, problems: Self.problems(), now: { Self.noon })
        try await world.allocator.recordDeposit(Money(dollars: 1_000), method: .zelle,
                                                receivedOn: Self.today,
                                                for: world.client.persistentModelID, press: UUID())

        let outcome = try await BookingDrafter(modelContainer: world.container)
            .draft(from: record, at: Money(dollars: 250), on: Self.today,
                   launchDay: try #require(LaunchDay(dayKey: "2026-09-01")))
        guard case .drafted(let invoiceID) = outcome else {
            Issue.record("the booking was not drafted: \(outcome)")
            return
        }
        await pass.pass()
        let drafted = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).only)
        #expect(drafted.persistentModelID == invoiceID)
        #expect(drafted.amountPaid == .zero, "the new draft has no price yet, so nothing fits")
        let shoot = try #require(drafted.shoots.only).persistentModelID

        let times = ShootTimesWriter(modelContainer: world.container)
        try await times.setStart(ClockTime("19:00"), on: shoot, on: .stamping(Self.noon))
        try await times.setEnd(ClockTime("21:00"), on: shoot, on: .stamping(Self.noon))

        #expect(try await Self.eventually {
            try world.invoice(drafted.id).amountPaid == Money(dollars: 500)
        }, "the held deposit did not move onto the booking's draft")
        #expect(try world.held() == Money(dollars: 500), "only as much as the draft totals moves")
        #expect(try world.history(drafted.id).contains("26 Sep | Held money applied | $500.00"))
        withExtendedLifetime(pass) {}
    }

    /// Decision 3: an edit dropping a draft's total below the deposit recorded on it
    /// moves the amount over the new total to the client's held money.
    @Test("an edit below the deposit on a draft moves the excess to held money, and the history says so")
    func decisionThreeAnEditBelowTheDeposit() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "22:00")
        let pass = HeldMoneyPass(over: world.container, problems: Self.problems(), now: { Self.noon })
        try await world.allocator.record(Money(dollars: 500), method: .zelle,
                                         receivedOn: Self.today, onto: draft.invoiceID,
                                         press: UUID())
        await pass.pass()
        #expect(try world.invoice(draft.invoice).amountPaid == Money(dollars: 500))

        try await ShootTimesWriter(modelContainer: world.container)
            .setEnd(ClockTime("20:00"), on: draft.shoot, on: .stamping(Self.noon))

        #expect(try await Self.eventually {
            try world.invoice(draft.invoice).amountPaid == Money(dollars: 250)
        }, "the draft kept more of the deposit than its new total")
        let read = try world.invoice(draft.invoice)
        #expect(read.amountOutstanding == .priced(.zero), "an invoice never takes more than it is owed")
        #expect(try world.held() == Money(dollars: 250))
        let standing = try #require(read.allocations.filter { $0.releasedOn == nil }.only)
        #expect(!standing.isHeldMoney, "what stays on the draft is still the payment Dan recorded")
        let said = try world.history(draft.invoice)
        #expect(said.filter { $0.contains("Payment recorded") }
                == ["26 Sep | Payment recorded | $500.00 by Zelle"],
                "one payment is recorded once, however its share was changed afterwards")
        #expect(said.last == "26 Sep | Moved to held money | $250.00")
        #expect(try world.payments().count == 1, "moving money writes no new payment")
        withExtendedLifetime(pass) {}
    }

    // MARK: deleting an unsent draft (part 6, ovation#692)

    @Test("an unsent draft with no money is deleted, and keeps its shoots and their booking key")
    func adraftIsDeleted() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world)
        try Self.stampBookingKey("booking-1", on: draft.invoice, in: world)

        try await InvoiceCloser(modelContainer: world.container)
            .delete(draft.invoiceID, reason: "made by mistake", money: nil, on: Self.today)

        let read = try world.invoice(draft.invoice)
        #expect(read.closure == .deleted(on: Self.today, reason: "made by mistake"))
        #expect(read.shoots.map(\.bookingKey) == ["booking-1"])
        #expect(try world.history(draft.invoice).last == "26 Sep | Deleted")
    }

    @Test("a numbered, sent or unsettled invoice is not deleted, each refused by name")
    func onlyAnUnsentUnnumberedDraftIsDeleted() async throws {
        let world = try Self.world()
        let numbered = try Self.draft(world)
        let sent = try Self.draft(world)
        let unsettled = try Self.draft(world)
        let context = ModelContext(world.container)
        for invoice in try context.fetch(FetchDescriptor<Invoice>()) {
            if invoice.id == numbered.invoice { invoice.number = 1_126 }
            if invoice.id == sent.invoice {
                invoice.number = 1_127
                invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
            }
            if invoice.id == unsettled.invoice {
                invoice.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
            }
        }
        try context.save()
        let closer = InvoiceCloser(modelContainer: world.container)

        await #expect(throws: DraftDeletionRefusal.numbered(1_126)) {
            try await closer.delete(numbered.invoiceID, reason: "", money: nil, on: Self.today)
        }
        await #expect(throws: DraftDeletionRefusal.sent) {
            try await closer.delete(sent.invoiceID, reason: "", money: nil, on: Self.today)
        }
        await #expect(throws: DraftDeletionRefusal.sendIsUnsettled) {
            try await closer.delete(unsettled.invoiceID, reason: "", money: nil, on: Self.today)
        }
        let closures = try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).map(\.closure)
        #expect(closures.allSatisfy { $0 == nil }, "a refusal writes nothing")
    }

    @Test("a draft holding a deposit refuses until the caller says what happened to the money")
    func adraftHoldingMoneyNeedsAnAnswer() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "21:00")
        try await world.allocator.record(Money(dollars: 200), method: .zelle,
                                         receivedOn: Self.today, onto: draft.invoiceID,
                                         press: UUID())

        await #expect(throws: DraftDeletionRefusal.moneyIsNotAccountedFor(paid: Money(dollars: 200))) {
            try await InvoiceCloser(modelContainer: world.container)
                .delete(draft.invoiceID, reason: "shoot called off", money: nil, on: Self.today)
        }
        let read = try world.invoice(draft.invoice)
        #expect(read.closure == nil)
        #expect(read.amountPaid == Money(dollars: 200), "nothing was released")
    }

    @Test("a deposit kept for the client becomes held money when its draft is deleted")
    func akeptDepositIsHeld() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "21:00")
        try await world.allocator.record(Money(dollars: 200), method: .zelle,
                                         receivedOn: Self.today, onto: draft.invoiceID,
                                         press: UUID())

        try await InvoiceCloser(modelContainer: world.container)
            .delete(draft.invoiceID, reason: "shoot called off", money: .heldForTheClient,
                    on: Self.today)

        let read = try world.invoice(draft.invoice)
        #expect(read.closure == .deleted(on: Self.today, reason: "shoot called off"))
        #expect(read.amountPaid == .zero)
        #expect(read.refunds.isEmpty)
        #expect(try world.held() == Money(dollars: 200))
    }

    @Test("a refunded deposit records how much went back, when and how, and only the rest stays held")
    func arefundedDepositIsRecorded() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "21:00")
        try await world.allocator.record(Money(dollars: 200), method: .zelle,
                                         receivedOn: Self.today, onto: draft.invoiceID,
                                         press: UUID())
        let refundedOn = BusinessDate.stamping(Self.noon.addingTimeInterval(3 * 86_400))

        try await InvoiceCloser(modelContainer: world.container)
            .delete(draft.invoiceID, reason: "shoot called off",
                    money: .refunded(amount: Money(dollars: 150), on: refundedOn, method: .check),
                    on: Self.today)

        let read = try world.invoice(draft.invoice)
        let refund = try #require(read.refunds.only)
        #expect(refund.amount == Money(dollars: 150))
        #expect(refund.refundedOn == refundedOn)
        #expect(refund.method == .check)
        #expect(refund.payment != nil, "the refund names the payment it came out of")
        #expect(try world.held() == Money(dollars: 50))
        #expect(try world.history(draft.invoice).contains("29 Sep | Refund recorded | $150.00"))

        await #expect(throws: DraftDeletionRefusal.alreadyClosed(on: Self.today.dayKey)) {
            try await InvoiceCloser(modelContainer: world.container)
                .delete(draft.invoiceID, reason: "again", money: nil, on: Self.today)
        }
    }

    @Test("a refund larger than the deposit is refused by name and writes nothing")
    func arefundBeyondTheDepositIsRefused() async throws {
        let world = try Self.world()
        let draft = try Self.draft(world, from: "19:00", until: "21:00")
        try await world.allocator.record(Money(dollars: 200), method: .zelle,
                                         receivedOn: Self.today, onto: draft.invoiceID,
                                         press: UUID())

        await #expect(throws: DraftDeletionRefusal.refundExceedsWhatWasPaid(
            paid: Money(dollars: 200), asked: Money(dollars: 300))) {
            try await InvoiceCloser(modelContainer: world.container)
                .delete(draft.invoiceID, reason: "",
                        money: .refunded(amount: Money(dollars: 300), on: Self.today, method: .zelle),
                        on: Self.today)
        }
        #expect(try world.invoice(draft.invoice).closure == nil)
    }

    /// A deleted draft stays deleted, and the booking queue never
    /// drafts that booking again by itself.
    @Test("a deleted draft's booking is never drafted again by the queue")
    func adeletedDraftsBookingIsNotDraftedAgain() async throws {
        let record = try Self.bookingRecord()
        let world = try Self.world(clientNamed: "Ashgrove Chamber Players")
        let context = ModelContext(world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        client.downbeatClientID = record.client.id
        try context.save()
        let drafter = BookingDrafter(modelContainer: world.container)
        let launch = try #require(LaunchDay(dayKey: "2026-09-01"))
        guard case .drafted(let invoiceID) = try await drafter.draft(
            from: record, at: Money(dollars: 250), on: Self.today, launchDay: launch) else {
            Issue.record("the booking was not drafted")
            return
        }
        try await InvoiceCloser(modelContainer: world.container)
            .delete(invoiceID, reason: "made by mistake", money: nil, on: Self.today)

        let again = try await drafter.draft(from: record, at: Money(dollars: 250), on: Self.today,
                                            launchDay: launch)

        #expect(again == .alreadyDrafted(bookingKey: record.booking.id.uuidString))
        #expect(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).count == 1)
    }

    @Test("every deletion refusal says its own reason, in a sentence of its own")
    func everyDeletionRefusalSaysWhy() {
        let all: [DraftDeletionRefusal] = [
            .numbered(1_126), .sent, .sendIsUnsettled, .alreadyClosed(on: "2026-09-26"),
            .moneyIsNotAccountedFor(paid: Money(dollars: 200)),
            .refundExceedsWhatWasPaid(paid: Money(dollars: 200), asked: Money(dollars: 300)),
            .noSuchInvoice,
        ]
        let sentences = all.map(\.sentence)
        #expect(sentences.allSatisfy { !$0.isEmpty && $0.hasSuffix(".") })
        #expect(Set(sentences).count == all.count)
    }

    // MARK: fixtures

    private static func stampBookingKey(_ key: String, on id: UUID, in world: World) throws {
        let context = ModelContext(world.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.id == id })
        try #require(invoice.shoots.only).bookingKey = key
        try context.save()
    }

    /// The measured handoff record `BookingDrafterTests` drafts from, read from the
    /// same bytes so the booking cannot drift into a shape Downbeat never writes (L48).
    private static func bookingRecord(_ file: StaticString = #filePath) throws -> HandoffRecord {
        let here = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        let data = try Data(contentsOf: here.appending(path: "Fixtures/handoff-record-v3-2026-09-06.json"))
        guard case .read(let record) = HandoffRecord.read(data) else {
            throw BookingFixtureProblem.theRecordDidNotDecode
        }
        return record
    }

    private enum BookingFixtureProblem: Error { case theRecordDidNotDecode }
}

private extension Array {
    /// The one element, or nil where there is not exactly one.
    var only: Element? { count == 1 ? first : nil }
}
