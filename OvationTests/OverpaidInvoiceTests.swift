import Foundation
import SwiftData
import Testing

/// ovation#954. `Payment.overpaidInvoice`, the invoice a payment's held money came
/// off, which the Clients screen names as `Overpaid on invoice N` (PRD 14l). A
/// payment's allocations are a to-many with no order, so every case here is asked
/// over every order of the same allocations and must give one answer.
struct OverpaidInvoiceTests {

    private static func store() throws -> ModelContext {
        ModelContext(try OvationSchema.container(inMemory: true))
    }

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private struct World {
        let context: ModelContext
        let client: Client
        let payment: Payment

        init() throws {
            context = try OverpaidInvoiceTests.store()
            client = Client(name: "Harborlight Ballet", taxStatus: .notExempt)
            context.insert(client)
            payment = Payment(client: client, amount: Money(dollars: 1_000), method: .check,
                              receivedOn: try OverpaidInvoiceTests.day("2026-10-02"))
            context.insert(payment)
        }

        func invoice(_ number: Int64?) -> Invoice {
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: nil,
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = number
            return invoice
        }

        func share(on invoice: Invoice?, _ dollars: Int64, _ source: AllocationSource,
                   released: BusinessDate? = nil) throws -> PaymentAllocation {
            let allocation = PaymentAllocation(payment: payment, invoice: invoice, amount: Money(dollars: dollars),
                                               allocatedOn: try OverpaidInvoiceTests.day("2026-10-02"),
                                               source: source)
            allocation.releasedOn = released
            context.insert(allocation)
            return allocation
        }
    }

    /// Every order of `items`, so a rule that leans on list order meets the order
    /// that breaks it.
    private static func orders<T>(of items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index -> [[T]] in
            var rest = items
            let head = rest.remove(at: index)
            return orders(of: rest).map { [head] + $0 }
        }
    }

    /// The invoice number named for each order, read through the payment itself
    /// several times per order.
    private static func named(_ world: World, over allocations: [PaymentAllocation]) -> Set<Int64?> {
        var said: Set<Int64?> = []
        for order in orders(of: allocations) {
            for _ in 0..<10 {
                world.payment.allocations = order
                said.insert(world.payment.overpaidInvoice?.number)
            }
            said.insert(Payment.overpaidInvoice(among: order)?.number)
        }
        return said
    }

    @Test("a released share is preferred over a live one on another invoice, in every order")
    func areleasedShareWinsOverALiveOne() throws {
        let world = try World()
        let cameOff = world.invoice(1_126)
        let other = world.invoice(1_131)
        let shares = [
            try world.share(on: cameOff, 600, .recordedWithThePayment, released: try Self.day("2026-11-03")),
            try world.share(on: cameOff, 400, .recordedWithThePayment),
            try world.share(on: other, 500, .recordedWithThePayment),
        ]

        #expect(Self.named(world, over: shares) == [1_126])
    }

    @Test("of two released shares, the one released last names the invoice")
    func thelatestReleaseWins() throws {
        let world = try World()
        let earlier = world.invoice(1_126)
        let later = world.invoice(1_131)
        let shares = [
            try world.share(on: later, 300, .recordedWithThePayment, released: try Self.day("2026-11-20")),
            try world.share(on: earlier, 600, .recordedWithThePayment, released: try Self.day("2026-11-03")),
        ]

        #expect(Self.named(world, over: shares) == [1_131])
    }

    @Test("two shares released in the same moment are told apart by the lower invoice number")
    func atieIsBrokenByTheInvoiceNumber() throws {
        let world = try World()
        let moment = try Self.day("2026-11-03")
        let shares = [
            try world.share(on: world.invoice(1_140), 300, .recordedWithThePayment, released: moment),
            try world.share(on: world.invoice(1_126), 600, .recordedWithThePayment, released: moment),
            try world.share(on: world.invoice(1_131), 100, .recordedWithThePayment, released: moment),
        ]

        #expect(Self.named(world, over: shares) == [1_126])
    }

    @Test("two shares on one invoice released in the same moment still name that one invoice")
    func atieOnOneInvoiceIsThatInvoice() throws {
        let world = try World()
        let moment = try Self.day("2026-11-03")
        let cameOff = world.invoice(1_126)
        let shares = [
            try world.share(on: cameOff, 300, .recordedWithThePayment, released: moment),
            try world.share(on: cameOff, 600, .recordedWithThePayment, released: moment),
        ]

        #expect(Self.named(world, over: shares) == [1_126])
    }

    @Test("a direct overpayment names the invoice it was recorded onto")
    func adirectOverpaymentNamesItsInvoice() throws {
        let world = try World()
        let shares = [try world.share(on: world.invoice(1_126), 750, .recordedWithThePayment)]

        #expect(Self.named(world, over: shares) == [1_126])
    }

    @Test("held money given back later does not take the name from the invoice it was overpaid on")
    func heldMoneyNeverNamesTheInvoice() throws {
        let world = try World()
        let recorded = world.invoice(1_126)
        let placed = world.invoice(1_131)
        let shares = [
            try world.share(on: recorded, 750, .recordedWithThePayment),
            try world.share(on: placed, 250, .heldMoney, released: try Self.day("2026-11-20")),
        ]

        #expect(Self.named(world, over: shares) == [1_126])
    }

    @Test("money that only ever sat as held money names no invoice, so it reads as a deposit")
    func adepositNamesNoInvoice() throws {
        let world = try World()
        let shares = [
            try world.share(on: world.invoice(1_126), 400, .heldMoney, released: try Self.day("2026-11-03")),
            try world.share(on: world.invoice(1_131), 300, .heldMoney),
        ]

        #expect(Self.named(world, over: shares) == [nil])
        #expect(Payment.overpaidInvoice(among: []) == nil)
    }

    @Test("a share whose invoice is gone is passed over rather than naming nothing in its place")
    func ashareWithNoInvoiceIsPassedOver() throws {
        let world = try World()
        let shares = [
            try world.share(on: nil, 600, .recordedWithThePayment, released: try Self.day("2026-11-20")),
            try world.share(on: world.invoice(1_126), 400, .recordedWithThePayment,
                            released: try Self.day("2026-11-03")),
        ]

        #expect(Self.named(world, over: shares) == [1_126])
    }
}
