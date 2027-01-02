import Foundation
import SwiftData
import Testing

/// PRD 51v. The shoots a client has booked, as a date panel's calendar marks
/// them: read from the store's own shoots, on the day the invoice screen writes.
@MainActor
struct ClientBookingTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private static func instant(_ written: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: written))
    }

    private struct World {
        let context: ModelContext
        let client: Client

        init() throws {
            context = ModelContext(try OvationSchema.container(inMemory: true))
            client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
        }

        /// One invoice of `client`'s (or of `other`) covering one shoot.
        @discardableResult
        func invoice(_ name: String, when: ShootWhen?, booking: String?, for other: Client? = nil) -> Invoice {
            let invoice = Invoice(client: other ?? client, kind: .photography, invoiceDate: when?.day,
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            let shoot = Shoot(name: name, when: when, venue: nil)
            shoot.bookingKey = booking
            invoice.add(shoot)
            return invoice
        }
    }

    @Test("a booking that starts late in the evening is marked on its own day, the day the invoice screen writes, though the instant is already the next day in UTC")
    func aLateBookingIsOnItsOwnDay() throws {
        let world = try World()
        // 11:30 PM on 29 Aug in New York, which is 03:30 on 30 Aug in UTC.
        let late = try #require(ShootWhen(startsAt: try Self.instant("2026-08-30T03:30:00Z"),
                                          endsAt: try Self.instant("2026-08-30T04:30:00Z")))
        let invoice = world.invoice("Late set", when: late, booking: "A")
        try world.context.save()

        let booked = ClientBooking.of(world.client)

        #expect(booked.map(\.day.dayKey) == ["2026-08-29"])
        #expect(booked.first?.said == "Late set, booked 11:30\u{a0}PM to 12:30\u{a0}AM")
        let screen = InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                            today: try Self.day("2026-09-01"), documentsRoot: nil)
        #expect(screen.shoot == "Late set, 29 Aug 2026", "the screen wrote \(screen.shoot)")
        #expect(screen.bookings == booked)
    }

    @Test("a booking the store holds a day for and no times is named alone")
    func aDayOnlyBookingIsNamedAlone() throws {
        let world = try World()
        world.invoice("Side by Side concert", when: .dayOnly(try Self.day("2026-08-29")), booking: "A")

        let booked = ClientBooking.of(world.client)

        #expect(booked == [ClientBooking(id: "A", day: try Self.day("2026-08-29"),
                                         name: "Side by Side concert", times: nil)])
        #expect(booked.first?.said == "Side by Side concert")
    }

    @Test("a booking drafted with its booked times names them, though the shoot holds its day and no times to bill from")
    func aDraftedBookingNamesItsBookedTimes() throws {
        let world = try World()
        let invoice = world.invoice("Side by Side concert", when: .dayOnly(try Self.day("2026-08-29")), booking: "A")
        let shoot = try #require(invoice.shoots.first)
        // 7:00 to 9:00 PM on 29 Aug in New York; the end is already 30 Aug in UTC.
        shoot.bookedStartsAt = try Self.instant("2026-08-29T23:00:00Z")
        shoot.bookedEndsAt = try Self.instant("2026-08-30T01:00:00Z")

        let booked = ClientBooking.of(world.client)

        #expect(booked == [ClientBooking(id: "A", day: try Self.day("2026-08-29"),
                                         name: "Side by Side concert", times: "7:00 to 9:00\u{a0}PM")])
        #expect(booked.first?.said == "Side by Side concert, booked 7:00 to 9:00\u{a0}PM")
        #expect(shoot.shotFrom == nil && shoot.shotUntil == nil)
    }

    @Test("a shoot moved off the day it was booked for is named alone, not with times from another day")
    func aMovedShootDropsItsBookedTimes() throws {
        let world = try World()
        let invoice = world.invoice("Side by Side concert", when: .dayOnly(try Self.day("2026-08-30")), booking: "A")
        let shoot = try #require(invoice.shoots.first)
        shoot.bookedStartsAt = try Self.instant("2026-08-29T23:00:00Z")
        shoot.bookedEndsAt = try Self.instant("2026-08-30T01:00:00Z")

        #expect(ClientBooking.of(world.client).first?.said == "Side by Side concert")
    }

    @Test("two drafted bookings on one day come in the order they were booked for")
    func bookedTimesOrderOneDay() throws {
        let world = try World()
        let evening = world.invoice("Concert", when: .dayOnly(try Self.day("2026-08-22")), booking: "B")
        let morning = world.invoice("Rehearsal", when: .dayOnly(try Self.day("2026-08-22")), booking: "C")
        try #require(evening.shoots.first).bookedStartsAt = try Self.instant("2026-08-22T23:00:00Z")
        try #require(evening.shoots.first).bookedEndsAt = try Self.instant("2026-08-23T00:00:00Z")
        try #require(morning.shoots.first).bookedStartsAt = try Self.instant("2026-08-22T14:00:00Z")
        try #require(morning.shoots.first).bookedEndsAt = try Self.instant("2026-08-22T15:00:00Z")

        #expect(ClientBooking.of(world.client).map(\.id) == ["C", "B"])
    }

    @Test("only shoots a booking made are marked: one typed onto an invoice made from scratch, another client's and one with no day are not")
    func onlyBookedShootsOfThisClient() throws {
        let world = try World()
        let other = Client(name: "Harbor Winds", taxStatus: .notExempt)
        world.context.insert(other)
        world.invoice("Booked", when: .dayOnly(try Self.day("2026-08-08")), booking: "A")
        world.invoice("Typed by hand", when: .dayOnly(try Self.day("2026-08-09")), booking: nil)
        world.invoice("Somebody else's", when: .dayOnly(try Self.day("2026-08-10")), booking: "B", for: other)
        world.invoice("No day", when: nil, booking: "C")

        #expect(ClientBooking.of(world.client).map(\.name) == ["Booked"])
        #expect(ClientBooking.of(other).map(\.name) == ["Somebody else's"])
        #expect(ClientBooking.of(nil).isEmpty)
    }

    @Test("bookings come earliest first, two on one day by their start, and one booking on two invoices is marked once")
    func bookingsAreOrderedAndCountedOnce() throws {
        let world = try World()
        let evening = try #require(ShootWhen(startsAt: try Self.instant("2026-08-22T23:00:00Z"),
                                             endsAt: try Self.instant("2026-08-23T00:00:00Z")))
        let morning = try #require(ShootWhen(startsAt: try Self.instant("2026-08-22T14:00:00Z"),
                                             endsAt: try Self.instant("2026-08-22T15:00:00Z")))
        // The evening's key sorts before the morning's, so only the start can order them.
        world.invoice("Concert", when: evening, booking: "B")
        world.invoice("Side by Side concert", when: .dayOnly(try Self.day("2026-08-29")), booking: "D")
        world.invoice("Rehearsal", when: morning, booking: "C")
        world.invoice("Rehearsal", when: morning, booking: "C")
        world.invoice("Open day", when: .dayOnly(try Self.day("2026-08-08")), booking: "A")

        #expect(ClientBooking.of(world.client).map(\.id) == ["A", "C", "B", "D"])
    }

    @Test("a booking whose only invoice is canceled marks no day, and one canceled and drafted again is marked from the draft that replaced it")
    func aBookingOnACanceledInvoiceIsNotMarked() throws {
        let world = try World()
        let closedOn = try Self.day("2026-09-01")
        let canceled = world.invoice("Gala", when: .dayOnly(try Self.day("2026-08-08")), booking: "A")
        canceled.closure = .cancelled(on: closedOn, reason: "The gala was called off")
        // Canceled and drafted again: the same booking on the invoice that replaced it.
        let replaced = world.invoice("Concert", when: .dayOnly(try Self.day("2026-08-22")), booking: "C")
        replaced.closure = .cancelled(on: closedOn, reason: "Sent to the wrong address")
        world.invoice("Concert", when: .dayOnly(try Self.day("2026-08-22")), booking: "C")
        world.invoice("Side by Side concert", when: .dayOnly(try Self.day("2026-08-29")), booking: "D")

        let booked = ClientBooking.of(world.client)

        #expect(booked.map(\.id) == ["C", "D"])
        #expect(booked.map(\.day.dayKey) == ["2026-08-22", "2026-08-29"])
    }

    @Test("a shoot whose draft was deleted is still marked booked, because deleting a draft does not call the shoot off")
    func aDeletedDraftsShootIsMarked() throws {
        let world = try World()
        let deleted = world.invoice("Open day", when: .dayOnly(try Self.day("2026-08-15")), booking: "B")
        deleted.closure = .deleted(on: try Self.day("2026-09-01"), reason: "Never billed")
        world.invoice("Side by Side concert", when: .dayOnly(try Self.day("2026-08-29")), booking: "D")

        let booked = ClientBooking.of(world.client)

        #expect(booked.map(\.id) == ["B", "D"])
        #expect(booked.map(\.day.dayKey) == ["2026-08-15", "2026-08-29"])
    }

    @Test("a booking deleted and drafted again on another day is marked once, on the open draft's day with its times, though the deleted draft's day comes first")
    func aRedraftedBookingIsMarkedOnTheOpenDraftsDay() throws {
        let world = try World()
        let deleted = world.invoice("Concert", when: .dayOnly(try Self.day("2026-08-15")), booking: "C")
        let old = try #require(deleted.shoots.first)
        old.bookedStartsAt = try Self.instant("2026-08-15T14:00:00Z")
        old.bookedEndsAt = try Self.instant("2026-08-15T15:00:00Z")
        deleted.closure = .deleted(on: try Self.day("2026-09-01"), reason: "Redoing it")
        let open = world.invoice("Concert", when: .dayOnly(try Self.day("2026-08-22")), booking: "C")
        let shoot = try #require(open.shoots.first)
        // 7:00 to 9:00 PM on 22 Aug in New York.
        shoot.bookedStartsAt = try Self.instant("2026-08-22T23:00:00Z")
        shoot.bookedEndsAt = try Self.instant("2026-08-23T01:00:00Z")

        let booked = ClientBooking.of(world.client)

        #expect(booked == [ClientBooking(id: "C", day: try Self.day("2026-08-22"),
                                         name: "Concert", times: "7:00 to 9:00\u{a0}PM")])
    }
}
