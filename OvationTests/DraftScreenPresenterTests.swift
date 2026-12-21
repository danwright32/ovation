import Foundation
import SwiftData
import Testing

/// ovation#1053 and ovation#1091, PRD 11r, 11s and 11u. What the invoice screen is told to
/// draw for a draft with several shoots: Change on each written line and on each
/// shoot's date, Remove on each shoot, and the question Remove asks, as
/// `docs/design/settled/edit-and-resend.html` f16 to f18 settle it.
@MainActor
struct DraftScreenPresenterTests {

    private static func screen(_ invoice: Invoice) -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                               today: DraftChargesWriterTests.today, documentsRoot: nil)
    }

    @Test("each written line of a draft carries Change, flat by its amount and hourly by its hours and rate, and a shoot's line none")
    func writtenLinesCarryChange() throws {
        let world = try DraftChargesWriterTests.World()
        let screen = Self.screen(try world.draft())

        let changes = Dictionary(uniqueKeysWithValues: screen.lines.map { ($0.describes, $0.changes) })
        #expect(changes["Gallery prints"]??.amount == "60.00")
        #expect(changes["Gallery prints"]??.hourly == nil)
        #expect(changes["Editing"]??.hourly == .init(hours: "1", rate: "75.00"))
        #expect(changes["Side by Side concert"] == .some(nil))
        #expect(changes["Side by Side matinee"] == .some(nil))
    }

    @Test("a draft draws no band and its money block ends at Total")
    func aDraftHasNoBandAndEndsAtTotal() throws {
        let screen = Self.screen(try DraftChargesWriterTests.World().draft())

        #expect(screen.correction == nil)
        #expect(screen.money.map(\.label) == ["Subtotal", "Sales tax, 8.875%", "Total"])
        #expect(screen.money.last?.value == "1,235.73")
    }

    @Test("Remove on a booked shoot asks about its booking in the same question, with the line and the total left")
    func aBookedShootIsAskedAboutItsBooking() throws {
        let world = try DraftChargesWriterTests.World()
        let screen = Self.screen(try world.draft())

        let removal = try #require(screen.draftRemovals[try world.shoot("Side by Side matinee").id])
        #expect(removal.question == "Remove Side by Side matinee, 30 Aug 2026?")
        #expect(removal.consequence == "It came from a booking. Its line, 2 hours for 500.00, comes off this "
                + "draft, and the total becomes 691.36. Its booking is then billed nowhere unless you say so.")
        #expect(removal.asksAboutItsBooking)
    }

    @Test("Remove on a draft's shoot with no booking asks the correction's question, of this draft")
    func aShootWithNoBookingIsAskedPlainly() throws {
        let world = try DraftChargesWriterTests.World()
        let screen = Self.screen(try world.draft())

        let removal = try #require(screen.draftRemovals[try world.shoot("Side by Side concert").id])
        #expect(removal.question == "Remove Side by Side concert, 29 Aug 2026?")
        #expect(removal.consequence == "Its line, 2 hours for 500.00, comes off this draft, and the total becomes 691.36.")
        #expect(!removal.asksAboutItsBooking)
    }

    @Test("a draft's only shoot offers no Remove, and neither does a sent invoice")
    func noRemoveWhereTheShootStays() async throws {
        let world = try DraftChargesWriterTests.World(matineeBooked: false)
        try await world.make(.charges(.removeShoot(try world.shoot("Side by Side matinee").id)))
        #expect(Self.screen(try world.draft()).draftRemovals.isEmpty)

        let sent = try DraftChargesWriterTests.World()
        let context = ModelContext(sent.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        invoice.recordSendState(.sent(route: .ovationSentIt, at: DraftChargesWriterTests.today.instant))
        try context.save()
        let screen = Self.screen(invoice)
        #expect(screen.draftRemovals.isEmpty)
        #expect(screen.lines.allSatisfy { $0.changes == nil })
    }

    @Test("each shoot of a draft offers its day for changing, named by the shoot's own id, opening on that day")
    func eachShootOffersItsDay() throws {
        let world = try DraftChargesWriterTests.World()
        let screen = Self.screen(try world.draft())

        #expect(screen.draftShootDays.map(\.shoot)
                == [try world.shoot("Side by Side concert").id, try world.shoot("Side by Side matinee").id])
        #expect(screen.draftShootDays.map(\.name) == ["Side by Side concert", "Side by Side matinee"])
        #expect(screen.draftShootDays.map(\.day) == ["29 Aug 2026", "30 Aug 2026"])
        #expect(screen.draftShootDays.map(\.example.dayKey) == ["2026-08-29", "2026-08-30"])
    }

    @Test("a sent invoice offers no shoot day to change from the draft's controls, and neither does a draft closed as deleted")
    func noShootDayWhereTheDraftMayNotChange() throws {
        let sent = try DraftChargesWriterTests.World()
        let context = ModelContext(sent.container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        invoice.recordSendState(.sent(route: .ovationSentIt, at: DraftChargesWriterTests.today.instant))
        try context.save()
        #expect(Self.screen(invoice).draftShootDays.isEmpty)

        let closed = try DraftChargesWriterTests.World()
        let other = ModelContext(closed.container)
        let deleted = try #require(try other.fetch(FetchDescriptor<Invoice>()).first)
        deleted.closure = .deleted(on: DraftChargesWriterTests.today, reason: "Not needed")
        try other.save()
        #expect(Self.screen(deleted).draftShootDays.isEmpty)
    }
}
