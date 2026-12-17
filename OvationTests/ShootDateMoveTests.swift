import Foundation
import SwiftData
import Testing

/// ovation#950. Moving a booked draft's shoot to another day, the invoice date with
/// it and the due date by the client's terms where the move would leave it behind.
///
/// EVERY CASE DRIVES THE ACTOR FROM A DIFFERENT CONTEXT THAN THE ONE READING THE
/// RESULT BACK, as the other writers' suites do, because the defect a writer actor
/// exists to prevent is two contexts that do not merge.
@MainActor
struct ShootDateMoveTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// A draft from a booking on 12 November, due on the 26th, for a client on
    /// thirty day terms.
    private static func booked() throws -> (ModelContainer, PersistentIdentifier, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.paymentTermDays = 30
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: try day("2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = try day("2026-11-26")
        context.insert(invoice)
        let shoot = Shoot(name: "Imaginary gala", when: .dayOnly(try day("2026-11-12")), venue: "Fictive Hall")
        shoot.bookingKey = "booking-1"
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 3), at: Money(dollars: 250),
                                    describedAs: "Photography", for: shoot))
        try context.save()
        return (container, invoice.persistentModelID, shoot.persistentModelID)
    }

    private static func read(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    @Test("the shoot moves, the invoice date follows it, and the due date moves by the same days")
    func theInvoiceDateFollows() async throws {
        let (container, invoiceID, shootID) = try Self.booked()

        try await ShootTimesWriter(modelContainer: container).moveShoot(shootID, to: try Self.day("2026-11-19"), on: .stamping(Self.noon))

        let invoice = try Self.read(invoiceID, in: container)
        #expect(invoice.orderedShoots.first?.day?.dayKey == "2026-11-19")
        #expect(invoice.invoiceDate?.dayKey == "2026-11-19")
        #expect(invoice.dueDate?.dayKey == "2026-12-03")
        #expect(invoice.orderedShoots.first?.bookingKey == "booking-1", "the shoot lost its booking")
    }

    @Test("the printed terms stay what they were, whatever terms the client now has")
    func theTermsStayAsPrinted() async throws {
        let (container, invoiceID, shootID) = try Self.booked()

        try await ShootTimesWriter(modelContainer: container).moveShoot(shootID, to: try Self.day("2026-12-03"), on: .stamping(Self.noon))

        let invoice = try Self.read(invoiceID, in: container)
        #expect(invoice.invoiceDate?.dayKey == "2026-12-03")
        #expect(invoice.dueDate?.dayKey == "2026-12-17", "fourteen days, as printed, not the client's thirty")
    }

    @Test("a sent invoice refuses the move and keeps its dates")
    func aSentInvoiceRefuses() async throws {
        let (container, invoiceID, shootID) = try Self.booked()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == invoiceID })
        invoice.number = 1_123
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        try context.save()

        await #expect(throws: ShootDateRefusal.invoiceWasSent) {
            try await ShootTimesWriter(modelContainer: container).moveShoot(shootID, to: try Self.day("2026-12-03"), on: .stamping(Self.noon))
        }
        let after = try Self.read(invoiceID, in: container)
        #expect(after.invoiceDate?.dayKey == "2026-11-12")
        #expect(after.orderedShoots.first?.day?.dayKey == "2026-11-12")
    }

    @Test("an unsettled send refuses the move")
    func anUnsettledSendRefuses() async throws {
        let (container, invoiceID, shootID) = try Self.booked()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == invoiceID })
        invoice.number = 1_123
        invoice.recordSendState(.couldNotDetermine(checkedAt: Self.noon))
        try context.save()

        await #expect(throws: ShootDateRefusal.sendIsUnsettled) {
            try await ShootTimesWriter(modelContainer: container).moveShoot(shootID, to: try Self.day("2026-12-03"), on: .stamping(Self.noon))
        }
        #expect(try Self.read(invoiceID, in: container).invoiceDate?.dayKey == "2026-11-12")
    }

    @Test("a shoot that is no longer there is refused by name")
    func aGoneShootIsRefused() async throws {
        let (container, _, shootID) = try Self.booked()
        let context = ModelContext(container)
        for shoot in try context.fetch(FetchDescriptor<Shoot>()) { context.delete(shoot) }
        try context.save()

        await #expect(throws: ShootDateRefusal.noSuchShoot) {
            try await ShootTimesWriter(modelContainer: container).moveShoot(shootID, to: try Self.day("2026-12-03"), on: .stamping(Self.noon))
        }
    }

    @Test("every refusal says what happened", arguments: ShootDateRefusal.allCases)
    func everyRefusalSaysWhatHappened(refusal: ShootDateRefusal) {
        #expect(!refusal.sentence.isEmpty)
        #expect(refusal.sentence.hasSuffix("."))
    }
}
