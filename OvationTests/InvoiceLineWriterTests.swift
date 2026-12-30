import Foundation
import SwiftData
import Testing

/// ovation#457, PRD 5.4. Adding a line to an invoice.
///
/// IT IS A WRITER OF MONEY AGAINST AN INVOICE, so it takes the store's
/// `MoneyWriteGate` like the other two. `PaymentAllocator` refuses an allocation
/// larger than `invoice.amountOutstanding`, which is derived from the invoice's
/// total, and a line changes that total: a line written while an allocation is
/// deciding leaves the allocation's ceiling describing an invoice that no longer
/// exists (ovation#175, L157).
///
/// EVERY CASE DRIVES THE ACTOR FROM A DIFFERENT CONTEXT THAN THE ONE READING THE
/// RESULT BACK, the arrangement the other writers' suites use, because the defect
/// it exists to prevent is two contexts that do not merge.
///
/// NOTHING HERE REFUSES A NEGATIVE AMOUNT, and that is a decision rather than a
/// gap. `LineItem.flat` says in terms that a flat line may be negative, and the
/// design record's own control refuses only an amount it cannot READ. A refusal
/// written here would contradict a recorded decision on the reasoning that a
/// negative line is a discount by another name, which is sound and is not mine to
/// settle (L542). `Invoice.refusals` still catches the harmful end of it with
/// `totalBelowZero`.
@MainActor
struct InvoiceLineWriterTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)

    private static func draft() throws
        -> (ModelContainer, PersistentIdentifier, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let type = ServiceType(name: "Rush turnaround", role: .ordinary,
                               defaultUnitAmount: Money(dollars: 150))
        context.insert(type)
        try context.save()
        return (container, invoice.persistentModelID, type.persistentModelID)
    }

    private static func read(_ id: PersistentIdentifier,
                             in container: ModelContainer) throws -> Invoice {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
    }

    // MARK: the line lands

    @Test("a line carries the type's name, its amount and the type itself")
    func alineCarriesItsTypeAndAmount() async throws {
        let (container, invoiceID, typeID) = try Self.draft()

        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: typeID, amount: Money(dollars: 150), to: invoiceID, on: .stamping(Self.noon))

        let lines = try Self.read(invoiceID, in: container).lineItems
        #expect(lines.count == 1)
        #expect(lines.first?.summary == "Rush turnaround")
        #expect(lines.first?.amount == Money(dollars: 150))
        #expect(lines.first?.serviceType?.name == "Rush turnaround")
    }

    private static func photography(in container: ModelContainer) throws -> PersistentIdentifier {
        let context = ModelContext(container)
        let type = ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil)
        context.insert(type)
        try context.save()
        return type.persistentModelID
    }

    @Test("a Photography line is its hours at its rate, whatever the rate, and is for no shoot")
    func anHourlyLineIsHoursTimesRate() async throws {
        let (container, invoiceID, _) = try Self.draft()
        let photography = try Self.photography(in: container)

        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: photography, price: .hours(Hours(hundredths: 150), rate: Money(dollars: 300)),
                     to: invoiceID, on: .stamping(Self.noon))

        let invoice = try Self.read(invoiceID, in: container)
        let line = try #require(invoice.lineItems.first)
        #expect(line.billedHours == Hours(hundredths: 150))
        #expect(line.unitAmount == Money(dollars: 300))
        #expect(line.amount == Money(dollars: 450))
        #expect(line.shoot == nil)
        #expect(invoice.subtotal.price == Money(dollars: 450))
    }

    @Test("Photography with no hours, hours that are not a shoot's, a rate below zero, and hours on a flat type are each refused and write nothing")
    func whatDoesNotFitIsRefused() async throws {
        let (container, invoiceID, rush) = try Self.draft()
        let photography = try Self.photography(in: container)
        let rate = Money(dollars: 250)
        let cases: [(PersistentIdentifier, LinePrice, InvoiceChargesRefusal)] = [
            (photography, .amount(Money(dollars: 500)), .photographyTakesHours),
            (photography, .hours(.zero, rate: rate), .hoursNotAboveZero),
            (photography, .hours(Hours(hundredths: -100), rate: rate), .hoursNotAboveZero),
            (photography, .hours(ShootDuration.cap + Hours(hundredths: 1), rate: rate), .hoursLongerThanAShoot),
            (photography, .hours(Hours(whole: 2), rate: Money(dollars: -1)), .rateBelowZero),
            (rush, .hours(Hours(whole: 2), rate: rate), .flatChargeTakesNoHours),
        ]

        for (type, price, refusal) in cases {
            await #expect(throws: refusal) {
                try await InvoiceLineWriter(modelContainer: container)
                    .addLine(ofType: type, price: price, to: invoiceID, on: .stamping(Self.noon))
            }
        }
        #expect(try Self.read(invoiceID, in: container).lineItems.isEmpty)

        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: photography, price: .hours(ShootDuration.cap, rate: rate), to: invoiceID,
                     on: .stamping(Self.noon))
        #expect(try Self.read(invoiceID, in: container).lineItems.count == 1)
    }

    /// A FLAT LINE HAS NO HOURS, and the whole charge is its unit amount, which
    /// is what `LineItem.flat` means by flat. The screen draws its hours and rate
    /// columns blank for exactly this reason: a quantity of nothing is not drawn.
    ///
    /// AND IT IS FOR NO SHOOT. PRD 4 puts rush turnaround and preview images on
    /// the invoice rather than on a shoot, and `LineItem.flat` takes no shoot at
    /// all so that none can be assigned: a flat charge that reached a shoot was
    /// priced as hours times its amount, and $150 of rush turnaround on a three
    /// hour shoot came to $450 on an invoice that totalled correctly against its
    /// own parts (ovation#431).
    @Test("an added flat line has no hours and belongs to no shoot")
    func anaddedLineHasNoHoursAndNoShoot() async throws {
        let (container, invoiceID, typeID) = try Self.draft()

        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: typeID, amount: Money(dollars: 75), to: invoiceID, on: .stamping(Self.noon))

        let line = try #require(try Self.read(invoiceID, in: container).lineItems.first)
        #expect(line.hours == nil)
        #expect(line.shoot == nil)
        #expect(line.amount == Money(dollars: 75))
    }

    /// A ZERO IS A LEGITIMATE COMPED LINE (PRD 5.1b), so it is written rather
    /// than refused. This is the case a guard written as "an amount must be
    /// positive" would silently take away.
    @Test("a line worth nothing is written, because a comped line is a real one")
    func azeroLineIsWritten() async throws {
        let (container, invoiceID, typeID) = try Self.draft()

        try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: typeID, amount: .zero, to: invoiceID, on: .stamping(Self.noon))

        #expect(try Self.read(invoiceID, in: container).lineItems.count == 1)
    }

    // MARK: what cannot be written

    @Test("a sent invoice is refused a new line, and keeps the lines it has")
    func asentInvoiceIsRefused() async throws {
        let (container, invoiceID, typeID) = try Self.draft()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == invoiceID })
        invoice.number = 1_123
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        try context.save()

        await #expect(throws: InvoiceLineRefusal.invoiceWasSent) {
            try await InvoiceLineWriter(modelContainer: container)
                .addLine(ofType: typeID, amount: Money(dollars: 150), to: invoiceID, on: .stamping(Self.noon))
        }
        #expect(try Self.read(invoiceID, in: container).lineItems.isEmpty)
    }

    /// RETIRED RATHER THAN DELETED (PRD 5.30), so the type is still there to be
    /// asked for and must be refused by name rather than not found.
    @Test("a retired service type is refused by its own name")
    func aretiredTypeIsRefused() async throws {
        let (container, invoiceID, typeID) = try Self.draft()
        let context = ModelContext(container)
        let type = try #require(try context.fetch(FetchDescriptor<ServiceType>())
            .first { $0.persistentModelID == typeID })
        type.retiredOn = BusinessCalendar.day(forKey: "2026-11-01")
        try context.save()

        await #expect(throws: InvoiceLineRefusal.serviceTypeIsRetired) {
            try await InvoiceLineWriter(modelContainer: container)
                .addLine(ofType: typeID, amount: Money(dollars: 150), to: invoiceID, on: .stamping(Self.noon))
        }
    }

    @Test("an invoice that is no longer there is refused by name")
    func agoneInvoiceIsRefused() async throws {
        let (container, invoiceID, typeID) = try Self.draft()
        let context = ModelContext(container)
        for each in try context.fetch(FetchDescriptor<Invoice>()) { context.delete(each) }
        try context.save()

        await #expect(throws: InvoiceLineRefusal.noSuchInvoice) {
            try await InvoiceLineWriter(modelContainer: container)
                .addLine(ofType: typeID, amount: Money(dollars: 150), to: invoiceID, on: .stamping(Self.noon))
        }
    }

    @Test("a service type that is no longer there is refused by name")
    func agoneTypeIsRefused() async throws {
        let (container, invoiceID, typeID) = try Self.draft()
        let context = ModelContext(container)
        for each in try context.fetch(FetchDescriptor<ServiceType>()) { context.delete(each) }
        try context.save()

        await #expect(throws: InvoiceLineRefusal.noSuchServiceType) {
            try await InvoiceLineWriter(modelContainer: container)
                .addLine(ofType: typeID, amount: Money(dollars: 150), to: invoiceID, on: .stamping(Self.noon))
        }
    }

    @Test("every refusal carries a sentence, and none of them is empty")
    func everyrefusalSaysSomething() {
        for refusal in InvoiceLineRefusal.allCases {
            #expect(refusal.sentence.isEmpty == false)
            #expect(refusal.sentence.hasSuffix("."))
        }
    }

    // MARK: it waits for the money gate

    /// THE EXCLUSION IS REAL OR IT IS DECORATION (L1). The wait is on the gate's
    /// own count of who is queued on it, never on a duration, so this measures
    /// the exclusion rather than the machine's load (L290).
    @Test("a line waits while something else is writing money against the store")
    func alineWaitsForTheGate() async throws {
        let (container, invoiceID, typeID) = try Self.draft()
        let gate = MoneyWriteGates.gate(for: container)
        await gate.lock()

        let writing = Task {
            try await InvoiceLineWriter(modelContainer: container)
                .addLine(ofType: typeID, amount: Money(dollars: 150), to: invoiceID, on: .stamping(Self.noon))
        }
        // WAIT UNTIL IT IS DEMONSTRABLY QUEUED, which is what makes the absence
        // below mean something rather than meaning it had not started (L159).
        //
        // AND THE WAIT ENDS ON EITHER OUTCOME, so a writer that stops taking the
        // gate fails this case with a sentence instead of spinning here until
        // the suite times out and names the assertion that was running rather
        // than the cost that caused it (L511). The bound is a count of turns
        // rather than a duration, so it is not a measurement of the machine.
        var queued = false
        for _ in 0 ..< 10_000 {
            if gate.waiting > 0 { queued = true; break }
            if try !Self.read(invoiceID, in: container).lineItems.isEmpty { break }
            await Task.yield()
        }

        #expect(queued, "the line writer never queued on the money gate")
        #expect(try Self.read(invoiceID, in: container).lineItems.isEmpty,
                "the line was written while the gate was held")

        gate.unlock()
        try await writing.value

        #expect(try Self.read(invoiceID, in: container).lineItems.count == 1)
    }

    // MARK: editing and removing a line (ovation#950)

    /// A draft with a shoot and its photography line, and a flat rush line.
    private static func booked() throws
        -> (container: ModelContainer, invoice: PersistentIdentifier, photography: PersistentIdentifier,
            rush: PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        let shoot = Shoot(name: "Imaginary gala", when: nil, venue: nil)
        shoot.shotFrom = ClockTime(hour: 19, minute: 0)
        shoot.shotUntil = ClockTime(hour: 22, minute: 0)
        invoice.add(shoot)
        let photography = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                          describedAs: "Photography", for: shoot)
        photography.hours = nil
        invoice.add(photography)
        let rush = LineItem.flat(Money(dollars: 150), describedAs: "Rush turnaround")
        invoice.add(rush)
        try context.save()
        return (container, invoice.persistentModelID, photography.persistentModelID, rush.persistentModelID)
    }

    private static func send(_ invoiceID: PersistentIdentifier, as status: SentStatus,
                             in container: ModelContainer) throws {
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == invoiceID })
        invoice.number = 1_123
        invoice.recordSendState(status)
        try context.save()
    }

    @Test("an edited line keeps its row and carries its new words and amount, and the total follows")
    func anEditedLineLands() async throws {
        let booked = try Self.booked()
        let rushBefore = try #require(try Self.read(booked.invoice, in: booked.container).lineItems
            .first { $0.persistentModelID == booked.rush }).id

        try await InvoiceLineWriter(modelContainer: booked.container)
            .editLine(booked.rush, summary: "Rush turnaround, 24 hours", hours: nil, unitAmount: Money(dollars: 200), on: .stamping(Self.noon))

        let invoice = try Self.read(booked.invoice, in: booked.container)
        let rush = try #require(invoice.lineItems.first { $0.persistentModelID == booked.rush })
        #expect(rush.id == rushBefore, "the line was put back as a new row")
        #expect(rush.summary == "Rush turnaround, 24 hours")
        #expect(rush.amount == Money(dollars: 200))
        #expect(invoice.subtotal.price == Money(dollars: 950))
    }

    @Test("a removed line leaves the invoice and the store, and the other line stays")
    func aRemovedLineLeaves() async throws {
        let booked = try Self.booked()

        try await InvoiceLineWriter(modelContainer: booked.container).removeLine(booked.rush, on: .stamping(Self.noon))

        let invoice = try Self.read(booked.invoice, in: booked.container)
        #expect(invoice.orderedLineItems.map(\.summary) == ["Photography"])
        let stored = try ModelContext(booked.container).fetch(FetchDescriptor<LineItem>())
        #expect(stored.count == 1, "the removed line is still in the store")
        #expect(invoice.subtotal.price == Money(dollars: 750))
    }

    @Test("a value refusal reaches the caller and writes nothing")
    func aValueRefusalWritesNothing() async throws {
        let booked = try Self.booked()
        let writer = InvoiceLineWriter(modelContainer: booked.container)

        await #expect(throws: InvoiceChargesRefusal.hoursComeFromTheShoot) {
            try await writer.editLine(booked.photography, summary: "Photography", hours: Hours(whole: 5),
                                      unitAmount: Money(dollars: 250), on: .stamping(Self.noon))
        }
        await #expect(throws: InvoiceChargesRefusal.lineChargesAShoot) {
            try await writer.removeLine(booked.photography, on: .stamping(Self.noon))
        }

        let invoice = try Self.read(booked.invoice, in: booked.container)
        #expect(invoice.lineItems.count == 2)
        #expect(invoice.lineItems.allSatisfy { $0.hours == nil })
    }

    @Test("a sent invoice refuses an edited or removed line, and keeps its lines as they were",
          arguments: [true, false])
    func aSentInvoiceRefusesEdits(edit: Bool) async throws {
        let booked = try Self.booked()
        try Self.send(booked.invoice, as: .sent(route: .ovationSentIt, at: Self.noon), in: booked.container)
        let writer = InvoiceLineWriter(modelContainer: booked.container)

        await #expect(throws: InvoiceLineRefusal.invoiceWasSent) {
            if edit {
                try await writer.editLine(booked.rush, summary: "Rush", hours: nil, unitAmount: .zero, on: .stamping(Self.noon))
            } else {
                try await writer.removeLine(booked.rush, on: .stamping(Self.noon))
            }
        }

        let rush = try #require(try Self.read(booked.invoice, in: booked.container).lineItems
            .first { $0.persistentModelID == booked.rush })
        #expect(rush.summary == "Rush turnaround")
        #expect(rush.amount == Money(dollars: 150))
    }

    @Test("an unsettled send refuses an edited or removed line", arguments: [true, false])
    func anUnsettledSendRefusesEdits(edit: Bool) async throws {
        let booked = try Self.booked()
        try Self.send(booked.invoice, as: .couldNotDetermine(checkedAt: Self.noon), in: booked.container)
        let writer = InvoiceLineWriter(modelContainer: booked.container)

        await #expect(throws: InvoiceLineRefusal.sendIsUnsettled) {
            if edit {
                try await writer.editLine(booked.rush, summary: "Rush", hours: nil, unitAmount: .zero, on: .stamping(Self.noon))
            } else {
                try await writer.removeLine(booked.rush, on: .stamping(Self.noon))
            }
        }
        #expect(try Self.read(booked.invoice, in: booked.container).lineItems.count == 2)
    }

    @Test("a line that is no longer there is refused by name")
    func aGoneLineIsRefused() async throws {
        let booked = try Self.booked()
        let context = ModelContext(booked.container)
        for line in try context.fetch(FetchDescriptor<LineItem>()) where line.persistentModelID == booked.rush {
            context.delete(line)
        }
        try context.save()

        await #expect(throws: InvoiceLineRefusal.noSuchLine) {
            try await InvoiceLineWriter(modelContainer: booked.container).removeLine(booked.rush, on: .stamping(Self.noon))
        }
    }

    @Test("an edited line waits while something else is writing money against the store")
    func anEditWaitsForTheGate() async throws {
        let booked = try Self.booked()
        let gate = MoneyWriteGates.gate(for: booked.container)
        await gate.lock()

        let writing = Task {
            try await InvoiceLineWriter(modelContainer: booked.container)
                .editLine(booked.rush, summary: "Rush", hours: nil, unitAmount: Money(dollars: 300), on: .stamping(Self.noon))
        }
        var queued = false
        for _ in 0 ..< 10_000 {
            if gate.waiting > 0 { queued = true; break }
            if try Self.read(booked.invoice, in: booked.container).subtotal.price != Money(dollars: 900) { break }
            await Task.yield()
        }

        #expect(queued, "the edit never queued on the money gate")
        #expect(try Self.read(booked.invoice, in: booked.container).subtotal.price == Money(dollars: 900),
                "the line was edited while the gate was held")

        gate.unlock()
        try await writing.value

        #expect(try Self.read(booked.invoice, in: booked.container).subtotal.price == Money(dollars: 1_050))
    }
}
