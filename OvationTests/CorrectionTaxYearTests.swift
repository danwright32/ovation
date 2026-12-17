import Foundation
import SwiftData
import Testing

/// ovation#46, R3. A correction never changes the income of an earlier tax year.
///
/// THE RULE READS THE EXPORT'S OWN ROW. Where the invoice, or the invoice as
/// corrected, is dated in a year before this one, the correction is refused when
/// the row the tax export writes for it would differ in any column. A change to the
/// wording or the due date moves no column, so it goes through.
@MainActor
struct CorrectionTaxYearTests {

    /// 28 May 2026.
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)

    /// Kept so each invoice outlives the call that made it: a model read after its
    /// context is gone traps.
    private final class Contexts { var kept: [ModelContext] = [] }
    private let contexts = Contexts()

    private func sentInvoice(dated dayKey: String, due: String) throws -> Invoice {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        contexts.kept.append(context)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let day = try #require(BusinessCalendar.day(forKey: dayKey))
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.number = 1_042
        invoice.dueDate = BusinessCalendar.day(forKey: due)
        let shoot = Shoot(name: "Side by Side concert", when: .dayOnly(day), venue: nil)
        shoot.shotFrom = ClockTime(hour: 19, minute: 0)
        shoot.shotUntil = ClockTime(hour: 21, minute: 0)
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        invoice.recordSendState(.sent(route: .ovationSentIt, at: try #require(BusinessCalendar.startOfDay(forDayKey: dayKey))))
        return invoice
    }

    private static func flatLine(of charges: InvoiceCharges) throws -> InvoiceCharges.Line {
        try #require(charges.lines.first { $0.shootID == nil })
    }

    // MARK: an invoice from an earlier year

    @Test("a correction that changes the total of an earlier year's invoice is refused, naming the year")
    func anEarlierYearsTotalIsRefused() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")
        let line = try Self.flatLine(of: invoice.charges)
        let corrected = try invoice.charges.editingLine(line.id, summary: line.summary, hours: nil,
                                                        unitAmount: Money(dollars: 75))

        let refusal = CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now)

        #expect(refusal == .changesAnEarlierTaxYear(year: 2025))
        #expect(refusal?.sentence == "This invoice belongs to the 2025 tax year, and that year's income has "
            + "already been reported. This correction changes its income, so it cannot be sent. "
            + "A change to the wording or the due date can be.")
    }

    @Test("a correction that moves an earlier year's invoice into this year is refused")
    func movingOutOfAnEarlierYearIsRefused() throws {
        let invoice = try sentInvoice(dated: "2025-12-30", due: "2026-01-13")
        let shoot = try #require(invoice.charges.shoots.first)
        let corrected = try invoice.charges.movingShoot(shoot.id, to: try #require(BusinessCalendar.day(forKey: "2026-01-02")))
        #expect(corrected.pricing == invoice.charges.pricing, "the move changed the money, so it tests the total")

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now)
                == .redatesAnEarlierTaxYear(year: 2025))
    }

    /// ovation#952. The refusal stands, since the export row's date moves, and its
    /// sentence claims only that: nothing about the income changed.
    @Test("a correction that only moves an earlier year's invoice by a day is refused in a sentence about its date, not its income")
    func movingWithinAnEarlierYearIsRefused() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")
        let shoot = try #require(invoice.charges.shoots.first)
        let corrected = try invoice.charges.movingShoot(shoot.id, to: try #require(BusinessCalendar.day(forKey: "2025-08-30")))

        let refusal = CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now)

        #expect(refusal == .redatesAnEarlierTaxYear(year: 2025))
        #expect(refusal?.sentence == "This invoice belongs to the 2025 tax year, and that year's income has "
            + "already been reported. This correction changes the date it is listed under, so it cannot be sent. "
            + "A change to the wording or the due date can be.")
    }

    @Test("a correction that moves an earlier year's invoice and changes its total is refused for its income")
    func movingAndRepricingAnEarlierYearIsRefusedForItsIncome() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")
        let shoot = try #require(invoice.charges.shoots.first)
        let line = try Self.flatLine(of: invoice.charges)
        let corrected = try invoice.charges
            .movingShoot(shoot.id, to: try #require(BusinessCalendar.day(forKey: "2025-08-30")))
            .editingLine(line.id, summary: line.summary, hours: nil, unitAmount: Money(dollars: 75))

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now)
                == .changesAnEarlierTaxYear(year: 2025))
    }

    @Test("a wording fix on an earlier year's invoice is sent")
    func awordingFixIsAllowed() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")
        let line = try Self.flatLine(of: invoice.charges)
        let corrected = try invoice.charges.editingLine(line.id, summary: "Gallery prints, set of ten",
                                                        hours: nil, unitAmount: line.unitAmount)
        #expect(corrected != invoice.charges)

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now) == nil)
    }

    @Test("a due date change on an earlier year's invoice is sent")
    func adueDateChangeIsAllowed() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")
        var corrected = invoice.charges
        corrected.dueDate = BusinessCalendar.day(forKey: "2025-09-28")

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now) == nil)
    }

    @Test("the stamped day decides the year, so a 31 December invoice is an earlier year's on 1 January")
    func thestampedDayDecides() throws {
        let invoice = try sentInvoice(dated: "2026-12-31", due: "2027-01-14")
        let line = try Self.flatLine(of: invoice.charges)
        let corrected = try invoice.charges.editingLine(line.id, summary: line.summary, hours: nil,
                                                        unitAmount: Money(dollars: 75))
        let newYearsDay = try #require(BusinessCalendar.startOfDay(forDayKey: "2027-01-01"))
        let newYearsEve = try #require(BusinessCalendar.startOfDay(forDayKey: "2026-12-31"))

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: newYearsDay)
                == .changesAnEarlierTaxYear(year: 2026))
        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: newYearsEve) == nil)
    }

    // MARK: an invoice from this year

    @Test("a correction that changes the total of this year's invoice is sent, so the rule is not simply always on")
    func thisYearsTotalIsAllowed() throws {
        let invoice = try sentInvoice(dated: "2026-05-20", due: "2026-06-03")
        let line = try Self.flatLine(of: invoice.charges)
        let corrected = try invoice.charges.editingLine(line.id, summary: line.summary, hours: nil,
                                                        unitAmount: Money(dollars: 75))

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now) == nil)
    }

    @Test("a correction that moves this year's invoice into an earlier year is refused, naming that year")
    func movingIntoAnEarlierYearIsRefused() throws {
        let invoice = try sentInvoice(dated: "2026-01-02", due: "2026-01-16")
        let shoot = try #require(invoice.charges.shoots.first)
        let corrected = try invoice.charges.movingShoot(shoot.id, to: try #require(BusinessCalendar.day(forKey: "2025-12-30")))

        let refusal = CorrectionRefusal.refusingToSend(invoice, charging: corrected, now: Self.now)

        #expect(refusal == .movesIntoAnEarlierTaxYear(year: 2025))
        #expect(refusal?.sentence.contains("2025 tax year") == true)
        #expect(refusal?.sentence.contains("cannot be sent") == true)
    }

    @Test("a correction that changes nothing the export writes is sent whatever the year")
    func anunchangedCorrectionIsAllowed() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")

        #expect(CorrectionRefusal.refusingToSend(invoice, charging: invoice.charges, now: Self.now) == nil)
    }

    // MARK: the row the rule reads is the export's

    @Test("the row for what an invoice charges is the row the export writes for it")
    func therowIsTheExports() throws {
        let invoice = try sentInvoice(dated: "2025-08-29", due: "2025-09-12")
        let export = TaxExport.income(from: [invoice], in: .calendarYear(2025))

        #expect(export.document.rows == [TaxExport.incomeRow(invoice, charging: invoice.charges)])
    }
}
