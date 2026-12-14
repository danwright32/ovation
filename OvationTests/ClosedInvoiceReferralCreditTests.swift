import Foundation
import SwiftData
import Testing

/// ovation#923, PRD 5.8. Referral credit spent on an invoice that no longer bills.
///
/// WHAT MUST ALWAYS BE TRUE: a client's banked hours equal what they earned
/// minus what invoices that still bill have spent. So every way an invoice
/// closes gives its hours back, and Cancel and redraft carries them to the new
/// draft instead (Dan, 2026-12-13), never counting them twice and never losing
/// them, a retry included.
///
/// THE CREDIT IS SPENT THROUGH THE REAL WRITER, never planted, because the
/// balance is a sum over the log and a fixture writing its own entries would be
/// asserting against a shape only the fixture produces.
@MainActor
struct ClosedInvoiceReferralCreditTests {

    // MARK: every way an invoice closes

    @Test("a plain cancel gives the credit hours back to the client's balance")
    func aPlainCancelGivesTheHoursBack() async throws {
        let world = try await World()
        try world.send()
        #expect(try world.balance() == .zero)

        try await world.closer().cancel(world.invoiceID, reason: World.reason,
                                        on: World.today, now: World.now)

        #expect(try world.balance() == World.earned)
    }

    @Test("canceling a numbered invoice that was never sent gives the credit hours back")
    func cancelingANumberedUnsentInvoiceGivesTheHoursBack() async throws {
        let world = try await World()
        try world.number()
        #expect(try world.balance() == .zero)

        try await world.closer().cancel(world.invoiceID, reason: World.reason,
                                        on: World.today, now: World.now)

        #expect(try world.invoice(world.invoiceID).closure != nil)
        #expect(try world.balance() == World.earned)
    }

    @Test("deleting a draft that carries a credit gives the hours back, with no write to the ledger")
    func deletingADraftGivesTheHoursBack() async throws {
        let world = try await World()
        let entriesBefore = try world.entries().count
        #expect(try world.balance() == .zero)

        try await world.closer().delete(world.invoiceID, reason: World.reason,
                                        money: nil, on: World.today)

        #expect(try world.balance() == World.earned)
        #expect(try world.entries().count == entriesBefore,
                "deleting a draft wrote to the ledger, which the read rule makes unnecessary")
    }

    @Test("cancel and redraft carries the credit to the new draft, and the balance does not move")
    func cancelAndRedraftCarriesTheCredit() async throws {
        let world = try await World()
        try world.send()
        let original = try #require(try world.invoice(world.invoiceID).referralCredit)

        let draftID = try await world.redraft()

        let draft = try world.invoice(draftID)
        #expect(draft.referralCredit == original, "the draft did not get the same credit")
        #expect(try world.invoice(world.invoiceID).referralCredit == original,
                "the cancelled invoice must keep the credit it went out with")
        #expect(try world.balance() == .zero, "the hours were counted twice or lost")
        #expect(try world.spent(on: draft.id) == World.earned,
                "the draft carries a credit the ledger never spent on it")
    }

    @Test("taking the carried credit off the redraft gives the hours back, so the spend is keyed on the draft")
    func removingTheCarriedCreditGivesTheHoursBack() async throws {
        let world = try await World()
        try world.send()
        let draftID = try await world.redraft()

        try await InvoiceReferralCreditWriter(modelContainer: world.container)
            .removeReferralCredit(on: draftID, on: World.today)

        #expect(try world.balance() == World.earned)
        #expect(try world.invoice(draftID).referralCredit == nil)
    }

    @Test("a second press of cancel and redraft spends nothing more")
    func aRetryDoesNotSpendTwice() async throws {
        let world = try await World()
        try world.send()

        let first = try await world.redraft()
        let second = try await world.redraft()

        #expect(first == second)
        let draft = try world.invoice(first)
        #expect(try world.entries().filter { $0.spentOnInvoiceID == draft.id }.count == 1)
        #expect(try world.balance() == .zero)
    }

    @Test("two presses of cancel and redraft at once spend the carried credit once")
    func twoPressesAtOnceSpendOnce() async throws {
        let world = try await World()
        try world.send()
        let one = world.closer()
        let other = world.closer()

        async let a = one.cancelAndRedraft(world.invoiceID, reason: World.reason,
                                           on: World.today, now: World.now)
        async let b = other.cancelAndRedraft(world.invoiceID, reason: World.reason,
                                             on: World.today, now: World.now)
        let (first, second) = try await (a, b)

        #expect(first == second)
        let carried = try world.entries().filter { $0.spentOnInvoiceID != world.originalUUID }
            .filter { $0.hours < .zero }
        #expect(carried.count == 1)
        #expect(try world.balance() == .zero)
    }

    @Test("a cancel and redraft refused by a rule spends nothing on any draft")
    func aRefusedRedraftSpendsNothing() async throws {
        let world = try await World()
        // Never sent, so cancelling is refused: a draft is deleted, not cancelled.
        let entriesBefore = try world.entries().count

        await #expect(throws: CancellationRefusal.neverIssued) {
            _ = try await world.redraft()
        }

        #expect(try world.entries().count == entriesBefore)
        #expect(try world.balance() == .zero)
    }

    @Test("a carry refused partway leaves nothing behind, so the next press is refused again rather than handed an unstored draft")
    func aRefusedCarryLeavesNothingBehind() async throws {
        let world = try await World()
        try world.send()
        try world.storeAZeroHourCredit()
        let closer = world.closer()

        await #expect(throws: ReferralRefusal.self) {
            _ = try await closer.cancelAndRedraft(world.invoiceID, reason: World.reason,
                                                  on: World.today, now: World.now)
        }
        await #expect(throws: ReferralRefusal.self) {
            _ = try await closer.cancelAndRedraft(world.invoiceID, reason: World.reason,
                                                  on: World.today, now: World.now)
        }

        #expect(try world.invoice(world.invoiceID).closure == nil)
        #expect(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).count == 1)
    }

    @Test("an invoice redrafted with no credit on it carries none")
    func noCreditCarriesNone() async throws {
        let world = try await World(applyingCredit: false)
        try world.send()

        let draftID = try await world.redraft()

        #expect(try world.invoice(draftID).referralCredit == nil)
        #expect(try world.balance() == World.earned)
    }

    // MARK: the read rule itself

    @Test("entries keyed to a closed invoice stop counting, spend and return alike, and earnings always count")
    func closedInvoiceEntriesStopCounting() throws {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "A company", taxStatus: .notExempt)
        context.insert(client)
        let open = Invoice(client: client, kind: .photography, invoiceDate: World.today,
                           hourlyRate: Money(dollars: 175), taxRate: .newYorkCity, createdOn: nil)
        let cancelled = Invoice(client: client, kind: .photography, invoiceDate: World.today,
                                hourlyRate: Money(dollars: 175), taxRate: .newYorkCity, createdOn: nil)
        cancelled.closure = .cancelled(on: World.today, reason: World.reason)
        let deleted = Invoice(client: client, kind: .photography, invoiceDate: World.today,
                              hourlyRate: Money(dollars: 175), taxRate: .newYorkCity, createdOn: nil)
        deleted.closure = .deleted(on: World.today, reason: World.reason)
        for invoice in [open, cancelled, deleted] { context.insert(invoice) }

        func entry(_ whole: Int64, _ invoice: Invoice?) {
            context.insert(ReferralLedgerEntry(
                client: client, hours: Hours(whole: whole), occurredOn: World.today,
                earnedFromBookingKey: invoice == nil ? "booking-\(whole)" : nil,
                spentOnInvoiceID: invoice?.id, note: nil))
        }
        entry(10, nil)
        entry(-2, open)
        entry(-3, cancelled)
        entry(-4, deleted)
        // A credit taken off a now cancelled invoice: spend and return net to zero
        // whether or not the pair counts.
        entry(-1, cancelled)
        entry(1, cancelled)
        try context.save()

        let read = try #require(try ModelContext(context.container).fetch(FetchDescriptor<Client>()).first)
        #expect(read.referralBalance == Hours(whole: 8))
    }

    // MARK: fixtures

    @MainActor
    private final class World {
        static let now = Date(timeIntervalSince1970: 1_790_352_000)  // 2026-09-25
        static let today = BusinessDate.stamping(now)
        static let reason = "Cancelled from the invoice screen"
        static let earned = Hours(whole: 5)

        let container: ModelContainer
        let context: ModelContext
        let invoiceID: PersistentIdentifier
        let originalUUID: UUID
        let clientID: PersistentIdentifier

        /// A client with five hours earned through the ledger, and an unnumbered
        /// draft charging enough to take all five, which the real writer spends.
        init(applyingCredit: Bool = true) async throws {
            container = try OvationSchema.container(inMemory: true)
            context = ModelContext(container)
            let day = try #require(BusinessCalendar.day(forKey: "2026-09-12"))
            let client = Client(name: "A fictional ensemble", taxStatus: .notExempt)
            context.insert(client)
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                                  hourlyRate: Money(dollars: 175), taxRate: .newYorkCity,
                                  createdOn: nil)
            invoice.add(LineItem.flat(Money(dollars: 1_000), describedAs: "Photography"))
            context.insert(invoice)
            try context.save()
            invoiceID = invoice.persistentModelID
            originalUUID = invoice.id
            clientID = client.persistentModelID

            try await ReferralLedger(modelContainer: container)
                .earn(Self.earned, for: clientID, fromBooking: "referred-booking", on: day)
            if applyingCredit {
                try await InvoiceReferralCreditWriter(modelContainer: container)
                    .applyReferralCredit(on: invoiceID, on: day)
            }
        }

        func closer() -> InvoiceCloser { InvoiceCloser(modelContainer: container) }

        func send() throws {
            let writer = ModelContext(container)
            let invoice = try #require(try writer.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == invoiceID })
            invoice.number = 1_200
            invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.now))
            try writer.save()
        }

        /// Gives the draft a number without sending it, which is how a send that never
        /// went out leaves an invoice.
        func number() throws {
            let writer = ModelContext(container)
            let invoice = try #require(try writer.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == invoiceID })
            invoice.number = 1_200
            try writer.save()
        }

        /// Replaces the invoice's credit with one of zero hours, as stored data can
        /// hold, since decoding skips the initializer that refuses it.
        func storeAZeroHourCredit() throws {
            let writer = ModelContext(container)
            let invoice = try #require(try writer.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == invoiceID })
            let valid = try #require(invoice.referralCredit)
            var fields = try #require(try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(valid)) as? [String: Any])
            fields["hours"] = try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(Hours.zero), options: .fragmentsAllowed)
            invoice.referralCredit = try JSONDecoder().decode(
                ReferralCredit.self, from: JSONSerialization.data(withJSONObject: fields))
            try writer.save()
        }

        func redraft() async throws -> PersistentIdentifier {
            try await closer().cancelAndRedraft(invoiceID, reason: Self.reason,
                                                on: Self.today, now: Self.now)
        }

        func invoice(_ id: PersistentIdentifier) throws -> Invoice {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == id })
        }

        func balance() throws -> Hours {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Client>())
                .first { $0.persistentModelID == clientID }).referralBalance
        }

        func entries() throws -> [ReferralLedgerEntry] {
            try ModelContext(container).fetch(FetchDescriptor<ReferralLedgerEntry>())
        }

        /// What stands spent on one invoice, as a positive number of hours.
        func spent(on invoiceID: UUID) throws -> Hours {
            let net = try entries().filter { $0.spentOnInvoiceID == invoiceID }
                .reduce(Hours.zero) { $0 + $1.hours }
            return Hours(hundredths: -net.hundredths)
        }
    }
}
