import Foundation
import SwiftData
import Testing

/// ovation#1053, PRD 11r and 11s. A draft is changed by the correction's own
/// changes, and a shoot that came from a booking comes off it only with its booking
/// decided: billed on a draft of its own, or recorded as never billed.
///
/// EVERY CASE DRIVES THE WRITER FROM ONE CONTEXT AND READS THE RESULT FROM ANOTHER,
/// as the other writers' suites do, because the defect a writer exists to prevent is
/// two contexts that do not merge.
@MainActor
struct DraftChargesWriterTests {

    nonisolated static let today = BusinessDate.stamping(Date(timeIntervalSince1970: 1_791_302_400))  // 6 Oct 2026
    nonisolated static let matineeBooking = "8B0C6C55-6E6B-4A64-9A44-2B3C1D0E7F10"

    /// A draft for the concert and the next day's matinee, each with its line, then
    /// Gallery prints and one hour of Editing.
    struct World {
        let container: ModelContainer
        let id: PersistentIdentifier
        let client: PersistentIdentifier
        let prints: PersistentIdentifier

        init(matineeBooked: Bool = true) throws {
            container = try OvationSchema.container(inMemory: true)
            let context = ModelContext(container)
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            let prints = ServiceType(name: "Framed prints", role: .ordinary, defaultUnitAmount: Money(dollars: 90))
            context.insert(prints)
            let invoice = Invoice.draft(for: client, kind: .photography,
                                        workDay: BusinessCalendar.day(forKey: "2026-08-29"),
                                        at: Money(dollars: 250), createdOn: DraftChargesWriterTests.today)
            context.insert(invoice)
            let concert = Shoot(name: "Side by Side concert", when: BusinessCalendar.day(forKey: "2026-08-29").map(ShootWhen.dayOnly),
                                venue: "Cedar Hill Arts Center")
            concert.shotFrom = ClockTime("19:00")
            concert.shotUntil = ClockTime("21:00")
            invoice.add(concert)
            invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                        describedAs: "Concert photography", for: concert))
            let matinee = Shoot(name: "Side by Side matinee", when: BusinessCalendar.day(forKey: "2026-08-30").map(ShootWhen.dayOnly),
                                venue: "Cedar Hill Arts Center")
            matinee.shotFrom = ClockTime("14:00")
            matinee.shotUntil = ClockTime("16:00")
            if matineeBooked { matinee.bookingKey = DraftChargesWriterTests.matineeBooking }
            invoice.add(matinee)
            invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                        describedAs: "Matinee photography", for: matinee))
            invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
            invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 75), describedAs: "Editing"))
            try context.save()
            id = invoice.persistentModelID
            self.client = client.persistentModelID
            self.prints = prints.persistentModelID
        }

        func invoices() throws -> [Invoice] {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        }

        func draft() throws -> Invoice {
            let wanted = id
            return try #require(try invoices().first { $0.persistentModelID == wanted })
        }

        func shoot(_ name: String) throws -> InvoiceCharges.Shoot {
            try #require(try draft().charges.shoots.first { $0.name == name })
        }

        func line(_ summary: String) throws -> InvoiceCharges.Line {
            try #require(try draft().charges.lines.first { $0.summary == summary })
        }

        func make(_ change: DraftChange) async throws {
            try await DraftChargesWriter(modelContainer: container).make(change, on: id, day: DraftChargesWriterTests.today)
        }
    }

    // MARK: the correction's changes, on a draft

    @Test("a line charged by its own hours is changed on a draft by its hours and rate, its amount worked out")
    func anHourlyLineChangesOnADraft() async throws {
        let world = try World()
        let editing = try world.line("Editing")

        try await world.make(.charges(.hourlyLine(editing.id, type: nil, hours: Hours(whole: 2), rate: Money(dollars: 75))))

        let read = try world.draft()
        let changed = try #require(read.lineItems.first { $0.id == editing.id })
        #expect(changed.hours == Hours(whole: 2))
        #expect(changed.amount == Money(dollars: 150))
        #expect(read.correction == nil, "a draft is changed as it is, never through a correction")
    }

    @Test("a line on a draft is not given more hours than a shoot can run, and the refusal is true of a change")
    func aDraftLineKeepsTheCap() async throws {
        let world = try World()
        let editing = try world.line("Editing")

        await #expect(throws: InvoiceChargesRefusal.hoursLongerThanAShoot) {
            try await world.make(.charges(.hourlyLine(editing.id, type: nil, hours: Hours(whole: 20),
                                                      rate: Money(dollars: 75))))
        }

        #expect(try world.line("Editing").hours == Hours(whole: 1))
        #expect(InvoiceChargesRefusal.hoursLongerThanAShoot.sentence
            == "A shoot runs no longer than 12 hours, so nothing was saved.")
    }

    @Test("a line on a draft is not changed to a rate below zero")
    func aDraftLinesRateStaysAtZeroOrMore() async throws {
        let world = try World()
        let editing = try world.line("Editing")
        let before = editing.unitAmount

        await #expect(throws: InvoiceChargesRefusal.rateBelowZero) {
            try await world.make(.charges(.hourlyLine(editing.id, type: nil, hours: Hours(whole: 1),
                                                      rate: Money(dollars: -1))))
        }

        #expect(try world.line("Editing").unitAmount == before)
    }

    @Test("a written line on a draft is charged as another service type, its words and type both")
    func aLineTakesAnotherTypeOnADraft() async throws {
        let world = try World()
        let gallery = try world.line("Gallery prints")

        try await world.make(.charges(.line(gallery.id, type: world.prints, amount: Money(dollars: 90))))

        let changed = try #require(try world.draft().lineItems.first { $0.id == gallery.id })
        #expect(changed.summary == "Framed prints")
        #expect(changed.serviceType?.name == "Framed prints")
        #expect(changed.amount == Money(dollars: 90))
    }

    @Test("a shoot with no booking comes off a draft with its line, and the price follows the shoots left")
    func aShootWithNoBookingComesOff() async throws {
        let world = try World(matineeBooked: false)
        let matinee = try world.shoot("Side by Side matinee")

        try await world.make(.charges(.removeShoot(matinee.id)))

        let read = try world.draft()
        #expect(read.shoots.map(\.name) == ["Side by Side concert"])
        #expect(!read.lineItems.contains { $0.summary == "Matinee photography" })
        #expect(read.total == .priced(Money(cents: 69_136)), "2 hours at 250 with Gallery prints and Editing, taxed")
        #expect(try world.invoices().count == 1)
        #expect(try ModelContext(world.container).fetch(FetchDescriptor<Shoot>()).count == 1,
                "the shoot's row is deleted, not left behind with no invoice")
    }

    /// THE GUARD THE RISK IS ABOUT: a booked shoot must never just disappear, so the
    /// one change that takes a shoot off without asking refuses one from a booking.
    @Test("a shoot that came from a booking does not come off a draft by the plain Remove, and nothing changes")
    func aBookedShootDoesNotComeOffPlainly() async throws {
        let world = try World()
        let matinee = try world.shoot("Side by Side matinee")
        let before = try world.draft().charges

        await #expect(throws: InvoiceChargesRefusal.shootCameFromABooking) {
            try await world.make(.charges(.removeShoot(matinee.id)))
        }

        #expect(try world.draft().charges == before)
        #expect(try world.invoices().count == 1)
    }

    @Test("putting charges back on a draft without one of its booked shoots is refused whoever calls it")
    func writingRefusesToDropABookedShoot() throws {
        let world = try World()
        let context = ModelContext(world.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let matinee = try #require(invoice.shoots.first { $0.bookingKey != nil })

        #expect(throws: InvoiceChargesRefusal.shootCameFromABooking) {
            try invoice.write(try invoice.charges.removingShoot(matinee.id), in: context, on: Self.today)
        }
    }

    @Test("putting charges back on a draft with none of its shoots is refused whoever calls it, and nothing changes")
    func writingRefusesToDropEveryShoot() throws {
        let world = try World(matineeBooked: false)
        let context = ModelContext(world.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        var none = invoice.charges
        none.shoots = []
        none.lines.removeAll { $0.shootID != nil }

        #expect(throws: InvoiceChargesRefusal.onlyShoot) {
            try invoice.write(none, in: context, on: Self.today)
        }
        #expect(invoice.shoots.count == 2)
        #expect(invoice.lineItems.count == 4)
    }

    @Test("the only shoot stays on a draft, booked or not")
    func theOnlyShootStays() async throws {
        let world = try World(matineeBooked: false)
        try await world.make(.charges(.removeShoot(try world.shoot("Side by Side matinee").id)))
        let concert = try world.shoot("Side by Side concert")

        await #expect(throws: InvoiceChargesRefusal.onlyShoot) {
            try await world.make(.charges(.removeShoot(concert.id)))
        }
        await #expect(throws: InvoiceChargesRefusal.onlyShoot) {
            try await world.make(.bookedShoot(concert.id, .billOnItsOwn))
        }
        #expect(try world.invoices().count == 1)
    }

    @Test("the only shoot refused on a draft says to delete the draft, since a draft has no correction to discard")
    func theOnlyShootOnADraftSaysDeleteTheDraft() async throws {
        let world = try World(matineeBooked: false)
        try await world.make(.charges(.removeShoot(try world.shoot("Side by Side matinee").id)))
        let concert = try world.shoot("Side by Side concert")

        for change in [DraftChange.charges(.removeShoot(concert.id)), .bookedShoot(concert.id, .billOnItsOwn)] {
            let refused = await DraftChargesWriter.run(change, on: world.id, container: world.container,
                                                       now: Date(timeIntervalSince1970: 1_791_302_400))
            #expect(refused == "This is the draft's only shoot, so it stays. If the shoot did not happen, delete the draft.")
        }
    }

    // MARK: a booked shoot, with its booking decided

    @Test("Bill it on its own invoice moves the shoot and its line, unchanged, to a new draft for the same client")
    func billItOnItsOwnMakesADraftOfItsOwn() async throws {
        let world = try World()
        let matinee = try world.shoot("Side by Side matinee")
        let line = try world.line("Matinee photography")

        try await world.make(.bookedShoot(matinee.id, .billOnItsOwn))

        let left = try world.draft()
        #expect(left.shoots.map(\.name) == ["Side by Side concert"])
        #expect(!left.lineItems.contains { $0.id == line.id })
        #expect(left.total == .priced(Money(cents: 69_136)))
        let invoices = try world.invoices()
        #expect(invoices.count == 2)
        let own = try #require(invoices.first { $0.persistentModelID != world.id })
        #expect(own.client?.persistentModelID == world.client)
        #expect(own.closure == nil)
        #expect(own.sentStatus == .notSent)
        #expect(own.number == nil)
        #expect(own.shoots.count == 1)
        let moved = try #require(own.shoots.first)
        #expect(moved.id == matinee.id, "the shoot keeps its row, never a copy")
        #expect(moved.bookingKey == Self.matineeBooking, "still linked to its booking")
        #expect(moved.shotFrom == ClockTime("14:00") && moved.shotUntil == ClockTime("16:00"))
        #expect(own.lineItems.map(\.id) == [line.id])
        #expect(own.lineItems.first?.shoot?.id == matinee.id)
        #expect(own.invoiceDate == BusinessCalendar.day(forKey: "2026-08-30"), "dated from its shoot, as a booked draft is")
        #expect(own.createdOn == Self.today)
        #expect(own.total == .priced(Money(cents: 54_438)), "2 hours at 250, taxed")
    }

    @Test("Never bill it takes the shoot off and records its booking as never billed, as a deleted draft records one")
    func neverBillItRecordsTheBookingAsNeverBilled() async throws {
        let world = try World()
        let matinee = try world.shoot("Side by Side matinee")

        try await world.make(.bookedShoot(matinee.id, .neverBill))

        #expect(try world.draft().shoots.map(\.name) == ["Side by Side concert"])
        let invoices = try world.invoices()
        let record = try #require(invoices.first { $0.persistentModelID != world.id })
        guard case .deleted(let on, _)? = record.closure else {
            Issue.record("the booking's shoot is held on \(String(describing: record.closure)), not a deleted draft")
            return
        }
        #expect(on == Self.today)
        #expect(record.shoots.map(\.bookingKey) == [Self.matineeBooking])
        let standing = InvoiceStanding(of: record, today: Self.today, couldSettleMoreThanOne: false)
        #expect(!InvoiceBand.allCases.contains { $0.claims(standing) }, "a deleted draft is in no band of the list")
    }

    /// ASSUME IT RUNS TWICE: the second press reaches the writer after the first one
    /// moved the shoot, so it finds nothing to move and makes nothing.
    @Test("an answer given twice moves the shoot once and makes one draft")
    func anAnswerGivenTwiceMakesOneDraft() async throws {
        let world = try World()
        let matinee = try world.shoot("Side by Side matinee")

        async let first = Self.answered(world, matinee.id)
        async let second = Self.answered(world, matinee.id)
        let outcomes = await [first, second]

        #expect(outcomes.filter { $0 }.count == 1)
        #expect(try world.invoices().count == 2)
        #expect(try ModelContext(world.container).fetch(FetchDescriptor<Shoot>()).count == 2)
    }

    private static func answered(_ world: World, _ shoot: UUID) async -> Bool {
        do {
            try await world.make(.bookedShoot(shoot, .billOnItsOwn))
            return true
        } catch {
            return false
        }
    }

    @Test("an answer about a shoot with no booking is refused, since nothing about a booking was asked")
    func aShootWithNoBookingIsNotAnsweredAbout() async throws {
        let world = try World(matineeBooked: false)

        await #expect(throws: InvoiceChargesRefusal.notWrittenHere) {
            try await world.make(.bookedShoot(try world.shoot("Side by Side matinee").id, .neverBill))
        }
        #expect(try world.invoices().count == 1)
    }

    @Test("a sent invoice's shoot is not moved by an answer meant for a draft")
    func aSentInvoiceIsNotMoved() async throws {
        let world = try World()
        let context = ModelContext(world.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.today.instant))
        try context.save()

        await #expect(throws: InvoiceLineRefusal.invoiceWasSent) {
            try await world.make(.bookedShoot(try world.shoot("Side by Side matinee").id, .neverBill))
        }
        #expect(try world.invoices().count == 1)
    }
}

/// The booking queue is never consumed, so whether a booking is offered for billing
/// again is the drafter's own answer, asked here of the real drafter and the real
/// handoff record.
@MainActor
struct DraftChargesWriterBookingTests {

    private static func record() throws -> HandoffRecord {
        let here = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
        let data = try Data(contentsOf: here.appending(path: "Fixtures/handoff-record-v3-2026-09-06.json"))
        guard case .read(let record) = HandoffRecord.read(data) else {
            Issue.record("the fixture record did not decode")
            throw CancellationError()
        }
        return record
    }

    private static let launched = LaunchDay(dayKey: "2026-09-01")!

    /// The record drafted, and a second, unbooked shoot added to its draft.
    private static func drafted() async throws -> (ModelContainer, PersistentIdentifier, UUID) {
        let container = try OvationSchema.container(inMemory: true)
        let outcome = try await BookingDrafter(modelContainer: container)
            .draft(from: try record(), at: Pricing.standardHourlyRate, on: DraftChargesWriterTests.today,
                   launchDay: launched)
        guard case .drafted(let id) = outcome else {
            Issue.record("the record was not drafted: \(outcome)")
            throw CancellationError()
        }
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let booked = try #require(invoice.shoots.first).id
        let other = Shoot(name: "Rehearsal", when: invoice.shoots.first?.when, venue: nil)
        invoice.add(other)
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Pricing.standardHourlyRate,
                                    describedAs: "Rehearsal photography", for: other))
        try context.save()
        return (container, id, booked)
    }

    private static func draftAgain(_ container: ModelContainer) async throws -> BookingDraftOutcome {
        try await BookingDrafter(modelContainer: container)
            .draft(from: try record(), at: Pricing.standardHourlyRate, on: DraftChargesWriterTests.today,
                   launchDay: launched)
    }

    @Test("a booking answered Never bill it is not drafted again by the booking queue")
    func neverBilledIsNotOfferedAgain() async throws {
        let (container, id, booked) = try await Self.drafted()

        try await DraftChargesWriter(modelContainer: container)
            .make(.bookedShoot(booked, .neverBill), on: id, day: DraftChargesWriterTests.today)

        let left = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        #expect(!left.shoots.contains { $0.id == booked }, "the shoot is still on the draft, so nothing was decided")
        guard case .alreadyDrafted = try await Self.draftAgain(container) else {
            Issue.record("the booking was offered for billing again")
            return
        }
        #expect(try ModelContext(container).fetch(FetchDescriptor<Invoice>()).count == 2)
    }

    @Test("a booking answered Bill it on its own invoice is not drafted a second time by the booking queue")
    func billedOnItsOwnIsNotDraftedTwice() async throws {
        let (container, id, booked) = try await Self.drafted()

        try await DraftChargesWriter(modelContainer: container)
            .make(.bookedShoot(booked, .billOnItsOwn), on: id, day: DraftChargesWriterTests.today)

        let left = try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        #expect(!left.shoots.contains { $0.id == booked }, "the shoot is still on the draft, so nothing was decided")
        guard case .alreadyDrafted = try await Self.draftAgain(container) else {
            Issue.record("the booking was drafted a second time")
            return
        }
    }

    /// THE CONTROL: a booked shoot that simply vanished is drafted again, which is
    /// why each answer keeps the shoot's row somewhere the drafter asks.
    @Test("a booked shoot deleted outright would be drafted again")
    func aDeletedShootIsDraftedAgain() async throws {
        let (container, _, booked) = try await Self.drafted()
        let context = ModelContext(container)
        let shoot = try #require(try context.fetch(FetchDescriptor<Shoot>()).first { $0.id == booked })
        context.delete(shoot)
        try context.save()

        guard case .drafted = try await Self.draftAgain(container) else {
            Issue.record("the control did not redraft, so the two cases above prove nothing")
            return
        }
    }
}
