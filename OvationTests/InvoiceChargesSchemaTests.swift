import Foundation
import SwiftData
import Testing

/// ovation#950. Every stored attribute of an invoice, its lines and its shoots is
/// either carried by `InvoiceCharges` or named here as money or identity, with the
/// reason it stays behind.
///
/// THE LIST OF WHAT IS STORED IS READ FROM THE SCHEMA, never written here, so an
/// attribute added to a model fails the walk until it is placed. And a place in the
/// value is proved by changing the attribute on a stored invoice and watching the
/// value change, because a field the value names but never reads would pass a
/// check of names alone.
@MainActor
struct InvoiceChargesSchemaTests {

    enum Place {
        /// Carried by the value, at the place named.
        case charges(String)
        /// Money against the invoice, which a change of what it charges leaves alone.
        case money(String)
        /// What the invoice is, or what has happened to it, rather than what it charges.
        case identity(String)
    }

    static let places: [String: [String: Place]] = [
        "Invoice": [
            "id": .identity("Ovation's own identity, which no change of charges touches"),
            "number": .identity("an invoice keeps its number through a correction"),
            "numberHeldByAReview": .identity("whether a review holds the number, which belongs with the number"),
            "kind": .charges("kind"),
            "client": .identity("a correction never changes the client; a wrong client is Cancel and redraft"),
            "invoiceDate": .charges("invoiceDate"),
            "dueDate": .charges("dueDate"),
            "hourlyRate": .charges("hourlyRate"),
            "taxRate": .charges("taxRate"),
            "discount": .charges("discount"),
            "referralCredit": .charges("referralCredit"),
            "sentStatus": .identity("what became of the send, which a change of charges does not rewrite"),
            "taxStatusWhenSent": .charges("taxStatus, the status the tax is charged under"),
            "closure": .identity("how the invoice ended, which is not a charge"),
            "bookingKey": .identity("a lookup key for the booking it was drafted from"),
            "createdOn": .identity("the day the invoice was made"),
            "heldMoneyRemovedOn": .money("Dan's decision about the client's held money on this invoice"),
            "importKey": .identity("provenance, written once by the import"),
            "importBatchID": .identity("provenance, written once by the import"),
            "importedFingerprint": .identity("the import's stamp of what it wrote"),
            "shoots": .charges("shoots"),
            "lineItems": .charges("lines"),
            "allocations": .money("money that arrived, which stays with the invoice whatever it charges"),
            "refunds": .money("money given back, which stays with the invoice whatever it charges"),
            "sentMessages": .identity("the record of what was sent, which a change of charges adds to and never rewrites"),
            "replacedBy": .identity("the link Cancel and redraft makes between two invoices"),
            "replaces": .identity("the link Cancel and redraft makes between two invoices"),
        ],
        "LineItem": [
            "id": .charges("Line.id"),
            "sortIndex": .charges("the order of lines"),
            "summary": .charges("Line.summary"),
            "hours": .charges("Line.hours"),
            "unitAmount": .charges("Line.unitAmount"),
            "serviceType": .charges("Line.serviceTypeID"),
            "shoot": .charges("Line.shootID"),
            "invoice": .identity("the invoice that owns the line"),
        ],
        "Shoot": [
            "id": .charges("Shoot.id"),
            "name": .charges("Shoot.name"),
            "when": .charges("Shoot.when"),
            "venue": .charges("Shoot.venue"),
            "bookingKey": .charges("Shoot.bookingKey, so a copy of the shoot still answers the booking queue"),
            "sortIndex": .charges("the order of shoots"),
            "shotFrom": .charges("Shoot.shotFrom"),
            "shotUntil": .charges("Shoot.shotUntil"),
            "invoice": .identity("the invoice that owns the shoot"),
        ],
    ]

    /// An invoice with something in every field the value carries: two shoots, a
    /// timed line on the first and a flat line with a service type.
    private static func invoice(in context: ModelContext) throws -> Invoice {
        let client = Client(name: "Fictive Quartet", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .fromABooking,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-11-26")
        invoice.discount = Discount(percentBasisPoints: 1_000)
        invoice.referralCredit = ReferralCredit(hours: Hours(whole: 1), at: Money(dollars: 250), earnedFrom: nil)
        for name in ["Imaginary gala", "Imaginary rehearsal"] {
            let shoot = Shoot(name: name, when: .dayOnly(try #require(BusinessCalendar.day(forKey: "2026-11-12"))),
                              venue: "Fictive Hall")
            shoot.bookingKey = UUID().uuidString
            shoot.shotFrom = ClockTime(hour: 19, minute: 0)
            shoot.shotUntil = ClockTime(hour: 22, minute: 0)
            invoice.add(shoot)
        }
        invoice.add(LineItem.hourly(hours: Hours(whole: 3), at: Money(dollars: 250),
                                    describedAs: "Photography", for: invoice.orderedShoots.first))
        let type = ServiceType(name: "Rush turnaround", role: .ordinary, defaultUnitAmount: Money(dollars: 150))
        context.insert(type)
        let flat = LineItem.flat(Money(dollars: 150), describedAs: "Rush turnaround")
        flat.serviceType = type
        invoice.add(flat)
        return invoice
    }

    /// One change to each carried attribute, made on a stored invoice.
    static let changes: [String: (Invoice, ModelContext) throws -> Void] = [
        "Invoice.kind": { invoice, _ in invoice.kind = .licensing },
        "Invoice.invoiceDate": { invoice, _ in invoice.invoiceDate = BusinessCalendar.day(forKey: "2026-11-13") },
        "Invoice.dueDate": { invoice, _ in invoice.dueDate = BusinessCalendar.day(forKey: "2026-12-12") },
        "Invoice.hourlyRate": { invoice, _ in invoice.hourlyRate = Money(dollars: 275) },
        "Invoice.taxRate": { invoice, _ in invoice.taxRate = TaxRate(thousandthsOfAPercent: 4_000) },
        "Invoice.discount": { invoice, _ in invoice.discount = nil },
        "Invoice.referralCredit": { invoice, _ in invoice.referralCredit = nil },
        "Invoice.taxStatusWhenSent": { invoice, _ in invoice.taxStatusWhenSent = .exempt },
        "Invoice.shoots": { invoice, _ in invoice.add(Shoot(name: "Imaginary encore", when: nil, venue: nil)) },
        "Invoice.lineItems": { invoice, _ in invoice.add(LineItem.flat(.zero, describedAs: "Preview images")) },
        "LineItem.id": { invoice, _ in invoice.orderedLineItems[0].id = UUID() },
        "LineItem.sortIndex": { invoice, _ in invoice.orderedLineItems[0].sortIndex = 99 },
        "LineItem.summary": { invoice, _ in invoice.orderedLineItems[0].summary = "Photography, gala" },
        "LineItem.hours": { invoice, _ in invoice.orderedLineItems[1].hours = Hours(whole: 2) },
        "LineItem.unitAmount": { invoice, _ in invoice.orderedLineItems[0].unitAmount = Money(dollars: 300) },
        "LineItem.serviceType": { invoice, _ in invoice.orderedLineItems[1].serviceType = nil },
        "LineItem.shoot": { invoice, context in
            // The link is set only as a line is made, so the line is made again
            // with every other field the same and no shoot.
            let line = invoice.orderedLineItems[0]
            let unlinked = LineItem.hourly(hours: Hours(whole: 3), at: line.unitAmount,
                                           describedAs: line.summary, for: nil)
            unlinked.id = line.id
            unlinked.hours = line.hours
            invoice.lineItems.removeAll { $0.id == line.id }
            context.delete(line)
            invoice.lineItems.append(unlinked)
            unlinked.sortIndex = line.sortIndex
        },
        "Shoot.id": { invoice, _ in invoice.orderedShoots[1].id = UUID() },
        "Shoot.name": { invoice, _ in invoice.orderedShoots[0].name = "Imaginary gala, second night" },
        "Shoot.when": { invoice, _ in invoice.orderedShoots[0].when = nil },
        "Shoot.venue": { invoice, _ in invoice.orderedShoots[0].venue = "Fictive Annex" },
        "Shoot.bookingKey": { invoice, _ in invoice.orderedShoots[0].bookingKey = nil },
        "Shoot.sortIndex": { invoice, _ in invoice.orderedShoots[0].sortIndex = 99 },
        "Shoot.shotFrom": { invoice, _ in invoice.orderedShoots[1].shotFrom = ClockTime(hour: 18, minute: 0) },
        "Shoot.shotUntil": { invoice, _ in invoice.orderedShoots[1].shotUntil = nil },
    ]

    @Test("every attribute an invoice, a line or a shoot stores is carried by the charges or named with its reason")
    func everyStoredAttributeIsPlaced() throws {
        let schema = Schema(OvationSchema.models)
        for name in ["Invoice", "LineItem", "Shoot"] {
            let entity = try #require(schema.entities.first { $0.name == name }, "no \(name) in the schema")
            let stored = Set(entity.properties.map(\.name))
            #expect(stored.count > 3, "\(name): the schema listed \(stored.count) properties, so it is not being read")
            let placed = Set((Self.places[name] ?? [:]).keys)
            #expect(stored.subtracting(placed).isEmpty,
                    "\(name) stores attributes neither the charges carry nor this list places: \(stored.subtracting(placed).sorted())")
            #expect(placed.subtracting(stored).isEmpty,
                    "\(name): placed here but no longer stored: \(placed.subtracting(stored).sorted())")
        }
    }

    @Test("changing any attribute the charges carry changes the charges")
    func everyCarriedAttributeIsRead() throws {
        let carried = Self.places.flatMap { entity, attributes in
            attributes.compactMap { attribute, place -> String? in
                if case .charges = place { return "\(entity).\(attribute)" }
                return nil
            }
        }
        #expect(carried.count > 20, "only \(carried.count) carried attributes were found, so the list is not being read")
        #expect(Set(Self.changes.keys) == Set(carried),
                "a carried attribute has no change to prove it, or a change names nothing carried")
        for attribute in carried.sorted() {
            let change = try #require(Self.changes[attribute])
            let context = ModelContext(try OvationSchema.container(inMemory: true))
            let invoice = try Self.invoice(in: context)
            try context.save()
            let before = invoice.charges

            try change(invoice, context)

            #expect(invoice.charges != before, "\(attribute) changed and the charges did not")
        }
    }
}
