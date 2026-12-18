import Foundation
import SwiftData
import Testing

/// A store holding one sent invoice, for the suites about sending and applying its
/// correction (ovation#952).
///
/// INVOICE 1042 COMES TO 881.89: a two hour concert and a one hour rehearsal at 250
/// an hour, a 60.00 flat line, and New York City's tax on 810.00. Removing the
/// rehearsal leaves 560.00 and 49.70 of tax, 609.70.
@MainActor
final class CorrectionWorld {
    static let now = Date(timeIntervalSince1970: 1_780_000_000)  // 2026-05-28
    static let today = BusinessDate.stamping(now)
    /// When the invoice first went out, eight days before `now`.
    static let firstSentAt = now.addingTimeInterval(-8 * 86_400)
    static let total = Money(cents: 88_189)
    static let totalWithoutTheRehearsal = Money(cents: 60_970)

    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try OvationSchema.container(inMemory: true)
        context = ModelContext(container)
    }

    func corrector() -> InvoiceCorrector { InvoiceCorrector(modelContainer: container) }
    func save() throws { try context.save() }

    /// Read through a fresh context, because each writer has its own.
    func reread(_ invoice: Invoice) throws -> Invoice {
        let id = invoice.persistentModelID
        return try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    func count<T: PersistentModel>(_ type: T.Type) throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<T>())
    }

    /// Invoice 1042, sent to a taxed client with an address, and the message that
    /// issued it with the figures its page said.
    func sentInvoice(recordingFirstSend: Bool = true) throws -> Invoice {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@client.example")
        context.insert(client)
        let day = BusinessCalendar.day(forKey: "2026-05-20")
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = 1_042
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-06-03")
        let shoots: [(name: String, summary: String, until: Int)] = [
            ("Side by Side concert", "Concert photography", 21),
            ("Dress rehearsal", "Rehearsal photography", 20),
        ]
        for (name, summary, until) in shoots {
            let shoot = Shoot(name: name, when: day.map { .dayOnly($0) }, venue: "Cedar Hill Arts Center")
            shoot.shotFrom = ClockTime(hour: 19, minute: 0)
            shoot.shotUntil = ClockTime(hour: until, minute: 0)
            invoice.add(shoot)
            invoice.add(LineItem.hourly(hours: Hours(whole: Int64(until - 19)), at: Money(dollars: 250),
                                        describedAs: summary, for: shoot))
        }
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.firstSentAt))
        if recordingFirstSend {
            let issued = SentMessage(kind: .invoice, recipients: ["booker@client.example"],
                                     sentAt: Self.firstSentAt, subject: "Invoice 1042, Side by Side concert",
                                     gmailThreadID: "thread-first", messageID: "<first@messages.example>",
                                     document: nil, figures: SentFigures(of: invoice))
            context.insert(issued)
            issued.invoice = invoice
        }
        try context.save()
        return invoice
    }

    /// Opens the correction to `invoice` and takes the rehearsal off it, which
    /// brings 881.89 down to 609.70.
    func correctByRemovingTheRehearsal(_ invoice: Invoice) async throws {
        let id = invoice.persistentModelID
        try await corrector().open(id, on: Self.today)
        try await corrector().change(id) { charges in
            try charges.removingShoot(try #require(charges.shoots.last).id)
        }
    }

    /// Records a check against `invoice`, received on `dayKey`.
    func pay(_ amount: Money, onto invoice: Invoice, on dayKey: String = "2026-05-25") async throws {
        try await PaymentAllocator(modelContainer: container).record(
            amount, method: .check, receivedOn: try #require(BusinessCalendar.day(forKey: dayKey)),
            onto: invoice.persistentModelID, press: UUID())
    }

    /// The service types in the store by id, as the apply resolves them.
    func serviceTypes(in context: ModelContext) throws -> [UUID: ServiceType] {
        Dictionary(try context.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0) },
                   uniquingKeysWith: { first, _ in first })
    }
}
