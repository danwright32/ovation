import Foundation
import SwiftData
import Testing

/// ovation#47. Cancel and redraft: a sent invoice with a mistake is cancelled and a
/// fresh draft for the same booking takes its place, in one step.
///
/// IT IS `InvoiceCloser.cancel` AND NOTHING LOOSER. The refusals (a filed tax year,
/// money on the invoice, a draft, an invoice already closed) are the ones a plain
/// cancel applies, so this suite holds the same rules through the second door
/// rather than trusting that it shares them.
///
/// FOUR THINGS MUST ALWAYS BE TRUE, and each has a case seen to fail:
///   R1. A cancelled invoice's number is never used again.
///   R2. A booking is never left with two live invoices, nor with none.
///   R3. An invoice from a tax year already filed is never cancelled.
///   R4. Money paid on a sent invoice is never lost by cancelling it: such an
///       invoice is refused, and nothing is written.
@MainActor
struct CancelAndRedraftTests {

    // MARK: what it makes

    @Test("it cancels the invoice and makes a draft with the same client, kind, rate, tax rate, shoots, lines and booking key")
    func itmakesTheSameInvoiceAsADraft() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()

        let draftID = try await world.redraft(invoice)

        let old = try world.reread(invoice)
        guard case .cancelled(let on, let reason) = old.closure else {
            Issue.record("the original was not cancelled: \(String(describing: old.closure))")
            return
        }
        #expect(on.dayKey == World.today.dayKey)
        #expect(reason == World.reason)

        let draft = try world.read(draftID)
        #expect(draft.persistentModelID != old.persistentModelID)
        #expect(draft.closure == nil)
        #expect(draft.number == nil, "a draft carries no number until it is sent")
        #expect(!draft.numberHeldByAReview)
        #expect(draft.sentStatus == .notSent)
        #expect(draft.client?.id == old.client?.id)
        #expect(draft.kind == old.kind)
        #expect(draft.hourlyRate == old.hourlyRate)
        #expect(draft.taxRate == old.taxRate)
        #expect(draft.bookingKey == old.bookingKey)
        #expect(draft.invoiceDate?.dayKey == World.today.dayKey)
        #expect(draft.discount == old.discount)
        #expect(draft.createdOn?.dayKey == World.today.dayKey)
        #expect(draft.allocations.isEmpty && draft.refunds.isEmpty && draft.sentMessages.isEmpty)

        let oldShoots = old.orderedShoots
        let newShoots = draft.orderedShoots
        #expect(newShoots.count == oldShoots.count)
        for (was, now) in zip(oldShoots, newShoots) {
            #expect(now.id != was.id, "the draft shares a shoot row with the cancelled invoice")
            #expect(now.name == was.name)
            #expect(now.venue == was.venue)
            #expect(now.bookingKey == was.bookingKey)
            #expect(now.when == was.when)
            #expect(now.shotFrom == was.shotFrom)
            #expect(now.shotUntil == was.shotUntil)
        }

        let oldLines = old.orderedLineItems
        let newLines = draft.orderedLineItems
        #expect(newLines.count == oldLines.count)
        for (was, now) in zip(oldLines, newLines) {
            #expect(now.id != was.id)
            #expect(now.summary == was.summary)
            #expect(now.hours == was.hours)
            #expect(now.unitAmount == was.unitAmount)
            #expect(now.serviceType?.id == was.serviceType?.id)
            #expect(now.shoot?.name == was.shoot?.name)
            #expect(now.shoot.map { $0.invoice?.id == draft.id } ?? true,
                    "a line on the draft points at the cancelled invoice's shoot")
        }
        #expect(draft.total == old.total, "the draft does not come to what the invoice as sent did")

        // The cancelled invoice keeps everything it went out with.
        #expect(old.orderedShoots.count == 1 && old.orderedLineItems.count == 2)
    }

    /// THE WHOLE VALUE, NOT A LIST OF FIELDS, so a field `InvoiceCharges` carries is
    /// carried by a redraft without this test or the redraft naming it (ovation#950).
    @Test("the draft charges what the canceled invoice charged, on its own rows and dates")
    func theDraftChargesWhatTheOriginalCharged() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        let type = ServiceType(name: "Rush turnaround", role: .ordinary, defaultUnitAmount: Money(dollars: 150))
        world.context.insert(type)
        invoice.orderedLineItems[1].serviceType = type
        invoice.orderedShoots[0].shotFrom = ClockTime(hour: 19, minute: 0)
        invoice.orderedShoots[0].shotUntil = ClockTime(hour: 21, minute: 30)
        try world.save()

        let draftID = try await world.redraft(invoice)

        let old = try world.reread(invoice).charges
        let draft = try world.read(draftID).charges
        #expect(Set(draft.shoots.map(\.id)).isDisjoint(with: old.shoots.map(\.id)))
        #expect(Set(draft.lines.map(\.id)).isDisjoint(with: old.lines.map(\.id)))
        var expected = old
        expected.invoiceDate = draft.invoiceDate
        expected.dueDate = draft.dueDate
        #expect(draft.invoiceDate?.dayKey == World.today.dayKey)
        #expect(Self.byPosition(draft) == Self.byPosition(expected))
    }

    /// The value with every shoot and line identified by its position, so two
    /// invoices charging the same things on different rows compare equal.
    private static func byPosition(_ charges: InvoiceCharges) -> InvoiceCharges {
        func id(_ kind: Int, _ position: Int) -> UUID {
            UUID(uuidString: String(format: "00000000-0000-0000-%04d-%012d", kind, position)) ?? UUID()
        }
        let shootIDs = Dictionary(charges.shoots.enumerated().map { ($1.id, id(1, $0)) },
                                  uniquingKeysWith: { first, _ in first })
        var renamed = charges
        renamed.shoots = charges.shoots.enumerated().map { position, shoot in
            InvoiceCharges.Shoot(id: id(1, position), name: shoot.name, when: shoot.when, venue: shoot.venue,
                                 bookingKey: shoot.bookingKey, shotFrom: shoot.shotFrom, shotUntil: shoot.shotUntil)
        }
        renamed.lines = charges.lines.enumerated().map { position, line in
            InvoiceCharges.Line(id: id(2, position), summary: line.summary, hours: line.hours,
                                unitAmount: line.unitAmount, serviceTypeID: line.serviceTypeID,
                                shootID: line.shootID.flatMap { shootIDs[$0] })
        }
        return renamed
    }

    // MARK: when the draft falls due

    @Test("the draft of an invoice dated weeks ago is dated the day it is made and falls due the original's own terms after that day, keeping neither of the original's dates",
          arguments: [0, 7, 14, 30])
    func theDraftFallsDueItsTermsAfterTheDayItIsMade(terms: Int) async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_210, dayKey: "2026-08-20")
        let issued = try #require(invoice.invoiceDate)
        invoice.dueDate = BusinessCalendar.day(terms, after: issued)
        try world.save()

        let draft = try world.read(try await world.redraft(invoice))

        let expected = try #require(BusinessCalendar.day(terms, after: World.today))
        let due = draft.dueDate?.dayKey
        #expect(due == expected.dayKey)
        let originalDue = try world.reread(invoice).dueDate?.dayKey
        #expect(due != originalDue, "the cancelled invoice's due date was copied onto the draft")
        let dated = draft.invoiceDate?.dayKey
        #expect(dated == World.today.dayKey)
        let stillDated = try world.reread(invoice).invoiceDate?.dayKey
        #expect(stillDated == "2026-08-20", "the cancelled invoice keeps the date it went out with")
    }

    @Test("an invoice dated after the day it is redrafted is redrafted dated the day the draft is made too, and falls due its terms after that day")
    func aDraftOfAnInvoiceDatedAheadIsDatedTheDayItIsMade() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_211, dayKey: "2026-10-20")
        try world.save()

        let draft = try world.read(try await world.redraft(invoice))

        let dated = draft.invoiceDate?.dayKey
        #expect(dated == World.today.dayKey)
        let due = draft.dueDate?.dayKey
        #expect(due == "2026-10-09")
    }

    @Test("where the original stored no due date to read its terms from, the draft falls due the client's standing terms after the day it is made")
    func withNoTermsToReadTheClientsStandingTermsCount() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_212, dayKey: "2026-08-20")
        invoice.dueDate = nil
        let client = invoice.client
        client?.paymentTermDays = 30
        try world.save()

        let draft = try world.read(try await world.redraft(invoice))

        let expected = try #require(BusinessCalendar.day(30, after: World.today))
        let due = draft.dueDate?.dayKey
        #expect(due == expected.dayKey)
    }

    @Test("the cancelled invoice lands in the list's cancelled group and the draft in a draft group")
    func eachLandsInItsGroup() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()

        let draftID = try await world.redraft(invoice)

        let old = try world.reread(invoice)
        let draft = try world.read(draftID)
        #expect(World.bands(of: old) == [.cancelled])
        let draftBands = World.bands(of: draft)
        #expect(draftBands.count == 1)
        #expect(draftBands.allSatisfy { [.draftShootToday, .draftNeedsSending, .draftShootAhead].contains($0) },
                "the redraft landed in \(draftBands)")
    }

    // MARK: R1

    @Test("R1: the cancelled invoice's number is never issued again, and the draft takes the next one at review")
    func r1theNumberIsNeverReused() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()

        let draftID = try await world.redraft(invoice)
        let issued = try await InvoiceNumberAllocator(modelContainer: world.container).allocate(to: draftID)

        #expect(try world.reread(invoice).number == 1_200, "the cancelled invoice lost its number")
        #expect(issued != 1_200, "the redraft was issued the cancelled invoice's number")
        #expect(issued == 1_201)
    }

    // MARK: R2

    @Test("R2: a booking cancelled and redrafted has exactly one live invoice, and the booking queue still sees it drafted")
    func r2theBookingHasExactlyOneLiveInvoice() async throws {
        let world = try World()
        let record = try World.record()
        let client = Client(name: "Ashgrove Chamber Players", taxStatus: .notExempt)
        client.downbeatClientID = record.client.id
        client.email = "booking@ashgrove.example"
        world.context.insert(client)
        try world.save()
        let drafter = BookingDrafter(modelContainer: world.container)
        guard case .drafted(let firstID) = try await drafter.draft(
            from: record, at: Pricing.standardHourlyRate, on: World.today, launchDay: World.launchedEarlier) else {
            Issue.record("the fixture booking was not drafted")
            return
        }
        let first = try world.read(firstID)
        first.number = 40
        first.recordSendState(.sent(route: .ovationSentIt, at: World.now))
        try first.modelContext?.save()

        _ = try await world.closer().cancelAndRedraft(firstID, reason: World.reason,
                                                      on: World.today, now: World.now)

        let key = record.booking.id.uuidString
        let forBooking = try world.invoices().filter { invoice in
            invoice.shoots.contains { $0.bookingKey == key }
        }
        #expect(forBooking.count == 2)
        #expect(forBooking.filter { $0.closure == nil }.count == 1,
                "the booking has \(forBooking.filter { $0.closure == nil }.count) live invoices")

        let again = try await drafter.draft(from: record, at: Pricing.standardHourlyRate,
                                            on: World.today, launchDay: World.launchedEarlier)
        guard case .alreadyDrafted = again else {
            Issue.record("the booking queue drafted the booking again: \(again)")
            return
        }
        #expect(try world.invoices().count == 2)
    }

    @Test("R2: a second press of the same Cancel and redraft finds the first draft rather than making another")
    func r2asecondPressFindsTheFirstDraft() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()

        let first = try await world.redraft(invoice)
        let second = try await world.redraft(invoice)

        #expect(first == second)
        #expect(try world.invoices().count == 2, "a second press made a second draft")
        #expect(try world.invoices().filter { $0.closure == nil }.count == 1)
    }

    @Test("R2: two presses at once still make one draft")
    func r2twoPressesAtOnceMakeOneDraft() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()
        let id = invoice.persistentModelID
        let closer = world.closer()
        let other = world.closer()

        async let one = closer.cancelAndRedraft(id, reason: World.reason,
                                                on: World.today, now: World.now)
        async let two = other.cancelAndRedraft(id, reason: World.reason,
                                               on: World.today, now: World.now)
        let (a, b) = try await (one, two)

        #expect(a == b)
        #expect(try world.invoices().count == 2)
        #expect(try world.invoices().filter { $0.closure == nil }.count == 1)
    }

    @Test("R2: an invoice already cancelled plainly is refused, so no draft appears for a booking nobody asked to redraft")
    func r2aplainCancellationIsNotRedraftedLater() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()
        try await world.closer().cancel(invoice.persistentModelID, reason: World.reason,
                                        on: World.today, now: World.now)

        await #expect(throws: CancellationRefusal.alreadyClosed(on: World.today.dayKey)) {
            _ = try await world.redraft(invoice)
        }
        #expect(try world.invoices().count == 1)
    }

    @Test("R2: a draft is refused, because a draft is deleted rather than cancelled")
    func r2adraftIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: nil, sent: false)
        try world.save()

        await #expect(throws: CancellationRefusal.neverIssued) {
            _ = try await world.redraft(invoice)
        }
        #expect(try world.invoices().count == 1)
        #expect(try world.reread(invoice).closure == nil)
    }

    // MARK: R3

    @Test("R3: an invoice from a filed tax year is refused by name, and nothing is cancelled or drafted")
    func r3aprioryearInvoiceIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 12, dayKey: "2025-12-12")
        try world.save()

        await #expect(throws: CancellationRefusal.fromAPriorTaxYear(year: 2025)) {
            _ = try await world.redraft(invoice)
        }
        #expect(try world.reread(invoice).closure == nil, "a filed year's invoice was cancelled")
        #expect(try world.invoices().count == 1, "a draft was made though the cancel was refused")
        #expect(CancellationRefusal.fromAPriorTaxYear(year: 2025).sentence.contains("2025"))
    }

    // MARK: R4

    @Test("R4: a sent invoice with a payment on it is refused with the amount, and nothing is written")
    func r4apaidInvoiceIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        world.pay(invoice, Money(dollars: 450))
        try world.save()

        await #expect(throws: CancellationRefusal.paidAgainst(amount: Money(dollars: 450))) {
            _ = try await world.redraft(invoice)
        }
        await #expect(throws: CancellationRefusal.paidAgainst(amount: Money(dollars: 450))) {
            try await world.closer().cancel(invoice.persistentModelID, reason: World.reason,
                                            on: World.today, now: World.now)
        }
        try world.expectUntouched(invoice, paid: Money(dollars: 450))
        #expect(CancellationRefusal.paidAgainst(amount: Money(dollars: 450)).sentence
                == "450.00 has been paid against this invoice, so it can't be cancelled. "
                + "To correct it, use Edit and resend. Nothing has been changed.")
    }

    @Test("R4: held money applied to a sent invoice counts as money on it, and is refused the same way")
    func r4heldMoneyAppliedIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        world.pay(invoice, Money(dollars: 80), source: .heldMoney)
        try world.save()

        await #expect(throws: CancellationRefusal.paidAgainst(amount: Money(dollars: 80))) {
            _ = try await world.redraft(invoice)
        }
        try world.expectUntouched(invoice, paid: Money(dollars: 80))
    }

    // MARK: history

    @Test("each history says what happened in plain words, naming the other invoice")
    func eachHistoryNamesTheOther() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()

        let draftID = try await world.redraft(invoice)

        let cancelled = InvoiceHistory(try world.reread(invoice)).entries.last
        #expect(cancelled?.what == "Cancelled")
        #expect(cancelled?.more == "replaced by a new draft")

        let draft = try world.read(draftID)
        let created = InvoiceHistory(draft).entries.first
        #expect(created?.what == "Draft created")
        #expect(created?.more == "to replace invoice 1200")

        // Once the draft is numbered the cancelled invoice names it by that number.
        let issued = try await InvoiceNumberAllocator(modelContainer: world.container).allocate(to: draftID)
        let after = InvoiceHistory(try world.reread(invoice)).entries.last
        #expect(after?.more == "replaced by invoice \(issued)")
    }

    @Test("a plain cancellation's history names no replacement")
    func aplainCancellationNamesNone() async throws {
        let world = try World()
        let invoice = world.sentInvoice(number: 1_200)
        try world.save()
        try await world.closer().cancel(invoice.persistentModelID, reason: World.reason,
                                        on: World.today, now: World.now)

        let entry = InvoiceHistory(try world.reread(invoice)).entries.last
        #expect(entry?.what == "Cancelled")
        #expect(entry?.more == nil)
    }

    // MARK: fixtures

    @MainActor
    private final class World {
        static let now = Date(timeIntervalSince1970: 1_790_352_000)  // 2026-09-25
        static let today = BusinessDate.stamping(now)
        static let reason = "Cancelled from the invoice screen"
        static let launchedEarlier = LaunchDay(dayKey: "2026-09-01")!
        let container: ModelContainer
        let context: ModelContext

        init() throws {
            container = try OvationSchema.container(inMemory: true)
            context = ModelContext(container)
        }

        func closer() -> InvoiceCloser { InvoiceCloser(modelContainer: container) }
        func save() throws { try context.save() }

        func redraft(_ invoice: Invoice) async throws -> PersistentIdentifier {
            try await closer().cancelAndRedraft(invoice.persistentModelID, reason: Self.reason,
                                                on: Self.today, now: Self.now)
        }

        /// Read back through a FRESH context, because each writer has its own.
        func reread(_ model: Invoice) throws -> Invoice { try read(model.persistentModelID) }

        func read(_ id: PersistentIdentifier) throws -> Invoice {
            let reader = ModelContext(container)
            guard let found = try reader.fetch(FetchDescriptor<Invoice>())
                .first(where: { $0.persistentModelID == id }) else {
                throw CancellationRefusal.noSuchInvoice
            }
            return found
        }

        func invoices() throws -> [Invoice] {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        }

        static func bands(of invoice: Invoice) -> [InvoiceBand] {
            let standing = InvoiceStanding(of: invoice, today: today, couldSettleMoreThanOne: false)
            return InvoiceBand.allCases.filter { $0.claims(standing) }
        }

        /// A sent invoice for one booked shoot: an hourly line for the shoot, a
        /// flat line, a discount, so every part a redraft copies is present.
        @discardableResult
        func sentInvoice(number: Int64?, dayKey: String = "2026-09-12", sent: Bool = true) -> Invoice {
            let day = BusinessCalendar.day(forKey: dayKey)
            let client = Client(name: "A fictional ensemble", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                                  hourlyRate: Money(dollars: 175), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            invoice.dueDate = day.flatMap { BusinessCalendar.day(14, after: $0) }
            invoice.bookingKey = "booking-1"
            invoice.discount = Discount(dollars: Money(dollars: 25))
            let shoot = Shoot(name: "An imaginary gala", when: day.map { ShootWhen.dayOnly($0) },
                              venue: "A made up hall")
            shoot.bookingKey = "booking-1"
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: 3), at: Money(dollars: 175),
                                        describedAs: "Photography", for: shoot))
            invoice.add(LineItem.flat(Money(dollars: 150), describedAs: "Rush turnaround"))
            if sent {
                invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.now))
            }
            return invoice
        }

        @discardableResult
        func pay(_ invoice: Invoice, _ amount: Money,
                 source: AllocationSource = .recordedWithThePayment) -> Payment {
            let payment = Payment(client: invoice.client, amount: amount,
                                  method: .zelle, receivedOn: .stamping(Self.now))
            context.insert(payment)
            let allocation = PaymentAllocation(payment: payment, invoice: invoice,
                                               amount: amount, allocatedOn: .stamping(Self.now),
                                               source: source)
            context.insert(allocation)
            payment.allocations.append(allocation)
            invoice.allocations.append(allocation)
            return payment
        }

        /// A refused cancellation wrote nothing: the invoice is open, its money still
        /// stands against it, nothing was refunded, and no draft was made.
        func expectUntouched(_ invoice: Invoice, paid: Money) throws {
            let read = try reread(invoice)
            #expect(read.closure == nil, "an invoice carrying money was cancelled")
            #expect(read.amountPaid == paid, "the money on it moved")
            #expect(read.allocations.allSatisfy { $0.releasedOn == nil })
            #expect(read.refunds.isEmpty)
            #expect(read.replacedBy == nil)
            #expect(try invoices().count == 1, "a draft was made though the cancel was refused")
        }

        static func record(_ file: StaticString = #filePath) throws -> HandoffRecord {
            let here = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
            let data = try Data(contentsOf: here.appending(path: "Fixtures/handoff-record-v3-2026-09-06.json"))
            guard case .read(let record) = HandoffRecord.read(data) else {
                throw CancellationRefusal.noSuchInvoice
            }
            return record
        }
    }
}
