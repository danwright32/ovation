import Foundation
import SwiftData
import Testing

@MainActor
struct DraftAgainTests {

    private static let noon = Date(timeIntervalSince1970: 1_790_438_400)
    private static let today = BusinessDate.stamping(noon)
    private static let rate = Money(dollars: 250)

    private struct World {
        let container: ModelContainer
        let deleted: PersistentIdentifier
        let record: HandoffRecord
        let launch: LaunchCutoff

        var drafter: BookingDrafter { BookingDrafter(modelContainer: container) }

        func again(launch: LaunchCutoff? = nil) async throws -> PersistentIdentifier {
            try await drafter.draftAgain(deleted, at: DraftAgainTests.rate, on: DraftAgainTests.today,
                                         launch: launch ?? self.launch)
        }

        func invoices() throws -> [Invoice] {
            try ModelContext(container).fetch(FetchDescriptor<Invoice>())
        }

        func invoice(_ id: PersistentIdentifier) throws -> Invoice {
            try #require(try invoices().first { $0.persistentModelID == id })
        }

        func delete(_ id: PersistentIdentifier) async throws {
            try await InvoiceCloser(modelContainer: container)
                .delete(id, reason: "", money: nil, on: DraftAgainTests.today)
        }

        func page() throws -> ClientsPresenter.Page {
            let clients = try ModelContext(container).fetch(FetchDescriptor<Client>())
            return try #require(ClientsPresenter(clients: clients).pages.values.first { !$0.invoices.isEmpty })
        }
    }

    private static func world(movedTo changed: String? = nil,
                              _ file: StaticString = #filePath) async throws -> World {
        let here = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        let data = try Data(contentsOf: here.appending(path: "Fixtures/handoff-record-v3-2026-09-06.json"))
        guard case .read(let record) = HandoffRecord.read(data) else { throw Unreadable() }
        let container = try OvationSchema.container(inMemory: true)
        let launch = try #require(LaunchDay(dayKey: "2026-09-01"))
        guard case .drafted(let invoice) = try await BookingDrafter(modelContainer: container)
            .draft(from: record, at: rate, on: today, launchDay: launch) else { throw Unreadable() }
        let world = World(container: container, deleted: invoice, record: record, launch: .confirmed(launch))
        if let changed {
            let shoot = try #require(try world.invoice(invoice).shoots.first).id
            let day = try #require(BusinessCalendar.day(forKey: changed))
            try await DraftChargesWriter(modelContainer: container)
                .make(.charges(.shootDay(shoot: shoot, day)), on: invoice, day: today)
        }
        try await world.delete(invoice)
        return world
    }

    private struct Unreadable: Error {}

    private static func edit(_ id: PersistentIdentifier, in world: World, _ change: (Invoice) throws -> Void) throws {
        let context = ModelContext(world.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id })
        try change(invoice)
        try context.save()
    }

    @Test("Draft again makes the draft the booking queue made, and leaves the deleted one deleted")
    func itMakesTheQueuesDraft() async throws {
        let world = try await Self.world()

        let made = try await world.again()

        let draft = try world.invoice(made)
        let deleted = try world.invoice(world.deleted)
        #expect(draft.closure == nil && draft.sentStatus == .notSent && draft.number == nil)
        #expect(draft.client?.id == deleted.client?.id && draft.client != nil)
        #expect(draft.invoiceDate == deleted.invoiceDate && draft.dueDate == deleted.dueDate)
        #expect(draft.createdOn?.dayKey == Self.today.dayKey)
        #expect(draft.hourlyRate == Self.rate && draft.kind == .fromABooking)
        let shoot = try #require(draft.shoots.first)
        let booked = try #require(deleted.shoots.first)
        #expect(draft.shoots.count == 1 && shoot.id != booked.id)
        #expect(shoot.name == booked.name && shoot.day == booked.day && shoot.venue == booked.venue)
        #expect(shoot.bookingKey == world.record.booking.id.uuidString)
        #expect(shoot.bookedStartsAt == world.record.booking.startsAt)
        #expect(shoot.bookedEndsAt == world.record.booking.endsAt)
        #expect(shoot.shotFrom == nil && shoot.shotUntil == nil)
        #expect(draft.lineItems.map(\.summary) == ["Photography"] && draft.lineItems.first?.hours == nil)
        guard case .deleted = deleted.closure else {
            Issue.record("the deleted draft came back")
            return
        }
        #expect(InvoiceHistory(draft, readOn: .inTheFixturesYear).entries.first { $0.what == "Draft created" }?.more
                == "to replace a deleted draft")
    }

    @Test("what was typed on the deleted draft does not come back with its booking")
    func whatWasTypedDoesNotComeBack() async throws {
        let world = try await Self.world()
        try Self.edit(world.deleted, in: world) { invoice in
            invoice.shoots.first?.shotFrom = ClockTime("19:00")
            invoice.shoots.first?.shotUntil = ClockTime("21:00")
            invoice.discount = Discount(dollars: Money(dollars: 50))
            invoice.add(LineItem.flat(Money(dollars: 150), describedAs: "Rush turnaround"))
        }

        let draft = try world.invoice(try await world.again())

        #expect(draft.shoots.first?.shotFrom == nil && draft.discount == nil)
        #expect(draft.lineItems.map(\.summary) == ["Photography"])
    }

    @Test("a date typed on the deleted draft does not come back: the booking's own day dates the new one",
          arguments: ["2026-08-20", "2026-11-02"])
    func achangedDateDoesNotComeBack(changed: String) async throws {
        let world = try await Self.world(movedTo: changed)
        let deleted = try world.invoice(world.deleted)
        #expect(deleted.shoots.first?.day?.dayKey == changed && deleted.invoiceDate?.dayKey == changed)

        let draft = try world.invoice(try await world.again())

        #expect(draft.shoots.first?.day == BusinessCalendar.day(forKey: world.record.booking.startDate))
        #expect(draft.invoiceDate?.dayKey == world.record.booking.startDate)
        #expect(try world.invoice(world.deleted).shoots.first?.day?.dayKey == changed)
    }

    @Test("a booking before launch day stays QuickBooks's, though its deleted draft was moved past launch day")
    func achangedDateDoesNotCrossLaunchDay() async throws {
        let world = try await Self.world(movedTo: "2026-11-02")
        let later = try #require(LaunchDay(dayKey: "2026-10-01"))

        await #expect(throws: DraftAgainRefusal.billedInQuickBooks(shootOn: world.record.booking.startDate)) {
            try await world.again(launch: .confirmed(later))
        }
        #expect(try world.invoices().count == 1)
    }

    @Test("a shoot drafted before its booked times were kept is drafted again on the only day it holds")
    func ashootWithNoBookedTimes() async throws {
        let world = try await Self.world()
        try Self.edit(world.deleted, in: world) { invoice in
            invoice.shoots.first?.bookedStartsAt = nil
            invoice.shoots.first?.bookedEndsAt = nil
        }
        let held = try #require(try world.invoice(world.deleted).shoots.first?.day)

        let draft = try world.invoice(try await world.again())

        #expect(draft.shoots.first?.day == held && draft.invoiceDate == held)
    }

    @Test("pressing Draft again twice, one after the other or at once, makes one draft")
    func pressingTwiceMakesOne() async throws {
        let world = try await Self.world()

        async let first = world.again()
        async let second = world.again()
        let made = try await [first, second]
        let third = try await world.again()

        #expect(Set(made + [third]).count == 1)
        #expect(try world.invoices().filter { $0.closure == nil }.count == 1)
        #expect(try world.invoices().count == 2)
    }

    @Test("a booking already on another invoice is not drafted again")
    func aBookingOnAnotherInvoiceIsNotDraftedAgain() async throws {
        let world = try await Self.world()
        let context = ModelContext(world.container)
        let other = Invoice.draft(for: try context.fetch(FetchDescriptor<Client>()).first, kind: .photography,
                                  workDay: Self.today, at: Self.rate, createdOn: Self.today)
        context.insert(other)
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(Self.today), venue: nil)
        shoot.bookingKey = world.record.booking.id.uuidString
        other.add(shoot)
        try context.save()

        await #expect(throws: DraftAgainRefusal.alreadyDraftedAgain) { try await world.again() }
        #expect(try world.invoices().count == 2)
        #expect(try world.page().invoices.first { $0.deletedBooking != nil }?.deletedBooking == .draftedAgain)
    }

    @Test("a second draft that is deleted too can be drafted again, from its own row only")
    func theSecondDraftCanBeDraftedAgain() async throws {
        let world = try await Self.world()
        let second = try await world.again()
        try await world.delete(second)

        let rows = try world.page().invoices
        #expect(rows.first { $0.invoiceID == world.deleted }?.deletedBooking == .draftedAgain)
        #expect(rows.first { $0.invoiceID == second }?.deletedBooking == .mayBeDraftedAgain)
        await #expect(throws: DraftAgainRefusal.alreadyDraftedAgain) { try await world.again() }

        _ = try await world.drafter.draftAgain(second, at: Self.rate, on: Self.today, launch: world.launch)
        #expect(try world.invoices().filter { $0.closure == nil }.count == 1)
    }

    @Test("a Draft again that could not be saved leaves nothing behind, and the next press drafts once")
    func aFailedSaveLeavesNothing() async throws {
        let world = try await Self.world()

        await FailingSaves.failing(world.container) { _ = try await world.again() }
        try FailingSaves.saveSomethingElse(in: world.container)

        #expect(try world.invoices().count == 1)
        #expect(try world.page().invoices.map(\.deletedBooking) == [.mayBeDraftedAgain])
        _ = try await world.again()
        #expect(try world.invoices().count == 2)
    }

    @Test("a Draft again that could not be saved says so in a sentence, and one that worked says nothing")
    func aFailedSaveIsSaid() async throws {
        let world = try await Self.world()
        SaveStandIns.set({ _ in throw FailingSaves.DiskFull() }, for: world.container)
        let failed = await DraftAgain.run(on: world.deleted, container: world.container,
                                          launch: world.launch, now: Self.noon)
        SaveStandIns.set(nil, for: world.container)

        #expect(failed?.hasPrefix("That booking could not be drafted again: ") == true)
        #expect(await DraftAgain.run(on: world.deleted, container: world.container,
                                     launch: world.launch, now: Self.noon) == nil)
    }

    @Test("a shoot QuickBooks billed is not drafted again, nor is any while the launch day is not confirmed")
    func quickBooksIsNotBilledTwice() async throws {
        let world = try await Self.world()
        let later = try #require(LaunchDay(dayKey: "2027-01-01"))
        let shootDay = try #require(try world.invoice(world.deleted).shoots.first?.day).dayKey

        await #expect(throws: DraftAgainRefusal.billedInQuickBooks(shootOn: shootDay)) {
            try await world.again(launch: .confirmed(later))
        }
        let why = try #require(LaunchCutoff.notConfirmed.whyDraftingWaits)
        await #expect(throws: DraftAgainRefusal.launchDayWaits(why)) {
            try await world.again(launch: .notConfirmed)
        }
        #expect(try world.invoices().count == 1)
    }

    @Test("only a deleted draft that holds a booking can be drafted again")
    func onlyADeletedBooking() async throws {
        let world = try await Self.world()
        let made = try await world.again()
        await #expect(throws: DraftAgainRefusal.notADeletedBooking) {
            try await world.drafter.draftAgain(made, at: Self.rate, on: Self.today, launch: world.launch)
        }
        try Self.edit(world.deleted, in: world) { $0.shoots.first?.bookingKey = nil }
        await #expect(throws: DraftAgainRefusal.notADeletedBooking) { try await world.again() }
    }

    @Test("the queue never drafts a booking Draft again drafted")
    func theQueueLeavesItAlone() async throws {
        let world = try await Self.world()
        _ = try await world.again()
        let launch = try #require(world.launch.confirmed)

        let queue = try await world.drafter.draft(from: world.record, at: Self.rate, on: Self.today,
                                                  launchDay: launch)

        #expect(queue == .alreadyDrafted(bookingKey: world.record.booking.id.uuidString))
        #expect(try world.invoices().count == 2)
    }

    @Test("every refusal of Draft again says its own reason")
    func everyRefusalSaysWhy() {
        let all: [DraftAgainRefusal] = [
            .noSuchInvoice, .notADeletedBooking, .alreadyDraftedAgain, .noShootDay,
            .launchDayWaits("Confirm the launch day first."), .billedInQuickBooks(shootOn: "2026-08-30"),
        ]
        #expect(Set(all.map(\.sentence)).count == all.count)
        #expect(all.allSatisfy { $0.sentence.hasSuffix(".") })
        #expect(DraftAgainRefusal.billedInQuickBooks(shootOn: "2026-08-30").sentence.contains("30 Aug 2026"))
    }

    @Test("a deleted draft's booking is one row of its client's invoices, by the day it was booked for, and offers Draft again")
    func theDeletedBookingIsListed() async throws {
        let world = try await Self.world()
        let deleted = try world.invoice(world.deleted)
        let date = try #require(deleted.invoiceDate)
        let context = ModelContext(world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        for (number, day) in [(1_131, try #require(BusinessCalendar.day(1, after: date))), (1_126, date),
                              (1_119, try #require(BusinessCalendar.day(-1, after: date)))] {
            let kept = Invoice(client: client, kind: .photography, invoiceDate: day,
                               hourlyRate: Self.rate, taxRate: .newYorkCity, createdOn: nil)
            context.insert(kept)
            kept.number = Int64(number)
            kept.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        }
        try context.save()

        let rows = try world.page().invoices
        #expect(rows.map(\.number) == ["1131", "1126", "draft", "1119"])
        let row = rows[2]
        #expect(row.invoiceID == world.deleted && row.deletedBooking == .mayBeDraftedAgain)
        #expect(row.shoot == deleted.shoots.first?.name)
        #expect(row.date == BusinessCalendar.shortDate(date))
        #expect(row.amount == "deleted" && row.status.isEmpty && !row.isSent)
    }

    @Test("a deleted booking's row, its place and its spoken label go by the day it was booked for, not a date typed on it",
          arguments: ["2026-08-20", "2026-11-02"])
    func theRowSaysTheBookedDay(typed: String) async throws {
        let world = try await Self.world(movedTo: typed)
        let booked = try #require(BusinessCalendar.day(forKey: world.record.booking.startDate))
        let said = try #require(BusinessCalendar.shortDate(booked))
        let context = ModelContext(world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
        for (number, day) in [(1_131, 1), (1_119, -1)] {
            let kept = Invoice(client: client, kind: .photography, invoiceDate: BusinessCalendar.day(day, after: booked),
                               hourlyRate: Self.rate, taxRate: .newYorkCity, createdOn: nil)
            context.insert(kept)
            kept.number = Int64(number)
            kept.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        }
        try context.save()

        let rows = try world.page().invoices
        #expect(rows.map(\.number) == ["1131", "draft", "1119"])
        #expect(rows.first { $0.number == "draft" }?.date == said)
        #expect(rows.first { $0.number == "draft" }?.draftAgainLabel.hasSuffix(", \(said)") == true)

        _ = try await world.again()
        #expect(try world.page().invoices.first { $0.deletedBooking == .draftedAgain }?.date == said)
    }

    @Test("a deleted draft of two bookings is dated by the earliest one still waiting to be drafted again")
    func twoBookingsAreDatedByTheEarliestWaiting() async throws {
        let world = try await Self.world()
        let later = try #require(BusinessCalendar.day(forKey: world.record.booking.startDate))
        let earlier = try #require(BusinessCalendar.day(-3, after: later))
        let earlierBooking = UUID().uuidString
        try Self.edit(world.deleted, in: world) { invoice in
            let shoot = Shoot(name: "Dress rehearsal", when: .dayOnly(earlier), venue: nil)
            shoot.bookingKey = earlierBooking
            invoice.add(shoot)
        }
        func date() throws -> String? {
            try world.page().invoices.first { $0.invoiceID == world.deleted }?.date
        }
        #expect(try world.invoice(world.deleted).orderedShoots.map(\.dayItWasBookedFor) == [later, earlier])
        #expect(try date() == BusinessCalendar.shortDate(earlier))

        let context = ModelContext(world.container)
        let other = Invoice.draft(for: try context.fetch(FetchDescriptor<Client>()).first, kind: .photography,
                                  workDay: Self.today, at: Self.rate, createdOn: Self.today)
        context.insert(other)
        let taken = Shoot(name: "Dress rehearsal", when: .dayOnly(earlier), venue: nil)
        taken.bookingKey = earlierBooking
        other.add(taken)
        try context.save()

        #expect(try date() == BusinessCalendar.shortDate(later))
    }

    @Test("a deleted booking whose shoot has no day is dated by its invoice, never left blank")
    func aBookingWithNoDayIsDatedByItsInvoice() async throws {
        let world = try await Self.world()
        try Self.edit(world.deleted, in: world) { invoice in
            for shoot in invoice.shoots {
                shoot.bookedStartsAt = nil
                shoot.bookedEndsAt = nil
                shoot.when = nil
            }
        }
        let dated = try #require(try world.invoice(world.deleted).invoiceDate)

        let row = try #require(try world.page().invoices.first { $0.invoiceID == world.deleted })
        #expect(row.deletedBooking == .mayBeDraftedAgain)
        #expect(row.date == BusinessCalendar.shortDate(dated))
    }

    @Test("once drafted again, the deleted row says so and the new draft is an ordinary row")
    func theRowSaysItWasDraftedAgain() async throws {
        let world = try await Self.world()
        let made = try await world.again()

        let rows = try world.page().invoices
        #expect(rows.map(\.invoiceID) == [made, world.deleted])
        #expect(rows.map(\.deletedBooking) == [nil, .draftedAgain])
        #expect(rows.map(\.status) == ["Draft", "Drafted again"])
    }

    @Test("a deleted draft that held no booking is not listed, and neither is on the invoice list")
    func onlyBookingsAreListed() async throws {
        let world = try await Self.world()
        #expect(InvoiceListPresenter(invoices: try world.invoices(), heldMoney: [:], today: Self.today,
                                     sendsUnderWay: [], foundNotRecorded: [])
            .bands.flatMap(\.rows).isEmpty)

        try Self.edit(world.deleted, in: world) { $0.shoots.first?.bookingKey = nil }
        let clients = try ModelContext(world.container).fetch(FetchDescriptor<Client>())
        #expect(ClientsPresenter(clients: clients).pages.values.allSatisfy { $0.invoices.isEmpty })
    }
}
