import Foundation
import Testing

/// ovation#950. The changes a draft or a correction can make to what an invoice
/// charges, as pure functions of the value: each returns the changed value or
/// refuses by name, and touches nothing else.
struct InvoiceChargesEditTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    private static let gala = UUID()
    private static let rehearsal = UUID()
    private static let photography = UUID()
    private static let rush = UUID()

    /// A booked invoice: one shoot on 12 November with its photography line, and a
    /// flat rush charge, due on the 26th.
    private static func booked() throws -> InvoiceCharges {
        InvoiceCharges(
            kind: .photography,
            invoiceDate: try day("2026-11-12"), dueDate: try day("2026-11-26"),
            hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, taxStatus: .notExempt,
            discount: nil, referralCredit: nil,
            shoots: [InvoiceCharges.Shoot(id: gala, name: "Imaginary gala", when: .dayOnly(try day("2026-11-12")),
                                          venue: "Fictive Hall", bookingKey: "booking-1",
                                          shotFrom: ClockTime(hour: 19, minute: 0),
                                          shotUntil: ClockTime(hour: 22, minute: 0))],
            lines: [
                InvoiceCharges.Line(id: photography, summary: "Photography", hours: nil,
                                    unitAmount: Money(dollars: 250), serviceTypeID: nil, shootID: gala),
                InvoiceCharges.Line(id: rush, summary: "Rush turnaround", hours: nil,
                                    unitAmount: Money(dollars: 150), serviceTypeID: nil, shootID: nil),
            ])
    }

    // MARK: editing a line

    @Test("a flat line's summary and amount change, and nothing else does")
    func aFlatLineIsEdited() throws {
        let before = try Self.booked()

        let after = try before.editingLine(Self.rush, summary: "Rush turnaround, 24 hours",
                                           hours: nil, unitAmount: Money(dollars: 200))

        var expected = before
        expected.lines[1].summary = "Rush turnaround, 24 hours"
        expected.lines[1].unitAmount = Money(dollars: 200)
        #expect(after == expected)
        #expect(after.pricing.charged == Money(dollars: 950))
    }

    @Test("a line with no shoot can be given hours, and is then priced by them")
    func aLineWithNoShootTakesHours() throws {
        let after = try Self.booked().editingLine(Self.rush, summary: "Second shooter", hours: Hours(tenths: 25),
                                                   unitAmount: Money(dollars: 100))

        #expect(after.lines[1].hours == Hours(tenths: 25))
        #expect(after.amount(of: after.lines[1]) == Money(dollars: 250))
    }

    @Test("a shoot's line takes its hours from the shoot's times, so new hours on it are refused")
    func aShootLineRefusesHours() throws {
        let before = try Self.booked()

        #expect(throws: InvoiceChargesRefusal.hoursComeFromTheShoot) {
            try before.editingLine(Self.photography, summary: "Photography", hours: Hours(whole: 4),
                                   unitAmount: Money(dollars: 250))
        }
        // Its words and its rate still change, with its hours left as they are.
        let after = try before.editingLine(Self.photography, summary: "Photography, gala", hours: nil,
                                           unitAmount: Money(dollars: 275))
        #expect(after.lines[0].summary == "Photography, gala")
        #expect(after.amount(of: after.lines[0]) == Money(dollars: 825))
    }

    @Test("a blank summary is refused, because the line would print with no words")
    func aBlankSummaryIsRefused() throws {
        #expect(throws: InvoiceChargesRefusal.summaryIsBlank) {
            try Self.booked().editingLine(Self.rush, summary: "  \n", hours: nil, unitAmount: Money(dollars: 150))
        }
    }

    @Test("hours of zero or less are refused, because no line charges for no time")
    func hoursAtOrBelowZeroAreRefused() throws {
        for hours in [Hours.zero, Hours(tenths: -5)] {
            #expect(throws: InvoiceChargesRefusal.hoursNotAboveZero) {
                try Self.booked().editingLine(Self.rush, summary: "Rush", hours: hours, unitAmount: Money(dollars: 150))
            }
        }
    }

    @Test("a comped line at zero and a negative amount are written, as adding a line writes them")
    func anyAmountIsWritten() throws {
        for amount in [Money.zero, Money(dollars: -50)] {
            let after = try Self.booked().editingLine(Self.rush, summary: "Rush", hours: nil, unitAmount: amount)
            #expect(after.lines[1].unitAmount == amount)
        }
    }

    @Test("a line the invoice does not have is refused, not added")
    func anUnknownLineIsRefused() throws {
        #expect(throws: InvoiceChargesRefusal.noSuchLine) {
            try Self.booked().editingLine(UUID(), summary: "Rush", hours: nil, unitAmount: .zero)
        }
        #expect(throws: InvoiceChargesRefusal.noSuchLine) { try Self.booked().removingLine(UUID()) }
    }

    // MARK: removing a line

    @Test("removing a flat line takes it and its charge away and leaves the rest")
    func aFlatLineIsRemoved() throws {
        let before = try Self.booked()

        let after = try before.removingLine(Self.rush)

        #expect(after.lines.map(\.id) == [Self.photography])
        #expect(after.shoots == before.shoots)
        #expect(after.pricing.charged == Money(dollars: 750))
    }

    @Test("a shoot's line is refused removal, because the shoot would stay on the invoice uncharged")
    func aShootLineIsNotRemoved() throws {
        #expect(throws: InvoiceChargesRefusal.lineChargesAShoot) {
            try Self.booked().removingLine(Self.photography)
        }
    }

    // MARK: moving a shoot's date

    @Test("moving the shoot moves the invoice date with it, and a due date still after it stays")
    func theInvoiceDateFollowsTheShoot() throws {
        let after = try Self.booked().movingShoot(Self.gala, to: try Self.day("2026-11-19"),
                                                   terms: PaymentTerms.standing(days: 14))

        #expect(after.shoots[0].when == .dayOnly(try Self.day("2026-11-19")))
        #expect(after.invoiceDate?.dayKey == "2026-11-19")
        #expect(after.dueDate?.dayKey == "2026-11-26", "a due date still after the invoice date is Dan's to keep")
    }

    @Test("a due date the move would leave before the invoice date is moved by the client's terms")
    func aDueDateLeftBehindIsMovedByTerms() throws {
        let after = try Self.booked().movingShoot(Self.gala, to: try Self.day("2026-12-03"),
                                                   terms: PaymentTerms.standing(days: 30))

        #expect(after.invoiceDate?.dayKey == "2026-12-03")
        #expect(after.dueDate?.dayKey == "2027-01-02")
        #expect(!InvoiceCharges.isDue(after.dueDate, before: after.invoiceDate))
    }

    @Test("a due date equal to the new invoice date stays, because on receipt is a real term")
    func aDueDateOnTheDayStays() throws {
        let after = try Self.booked().movingShoot(Self.gala, to: try Self.day("2026-11-26"),
                                                   terms: PaymentTerms.standing(days: 14))

        #expect(after.dueDate?.dayKey == "2026-11-26")
    }

    @Test("on an invoice with two shoots the invoice is dated by the earlier one after the move")
    func twoShootsDateByTheEarlier() throws {
        var before = try Self.booked()
        before.shoots.append(InvoiceCharges.Shoot(id: Self.rehearsal, name: "Imaginary rehearsal",
                                                  when: .dayOnly(try Self.day("2026-11-10")), venue: nil,
                                                  bookingKey: "booking-2", shotFrom: nil, shotUntil: nil))
        before.invoiceDate = try Self.day("2026-11-10")

        let later = try before.movingShoot(Self.gala, to: try Self.day("2026-11-20"),
                                           terms: PaymentTerms.standing(days: 14))
        #expect(later.invoiceDate?.dayKey == "2026-11-10", "the rehearsal is still the earlier shoot")

        let earlier = try before.movingShoot(Self.gala, to: try Self.day("2026-11-05"),
                                             terms: PaymentTerms.standing(days: 14))
        #expect(earlier.invoiceDate?.dayKey == "2026-11-05")
    }

    @Test("a timed shoot keeps its clock times and its length when it moves across the clock change")
    func aTimedShootKeepsItsTimes() throws {
        var before = try Self.booked()
        // 7pm to 10pm in New York on 28 October 2026, the week before the clocks go back.
        let starts = try #require(ShootWhen(startsAt: Date(timeIntervalSince1970: 1_793_228_400),
                                             endsAt: Date(timeIntervalSince1970: 1_793_239_200)))
        before.shoots[0].when = starts
        let startDay = starts.day

        let moved = try #require(BusinessCalendar.day(7, after: startDay))
        let after = try before.movingShoot(Self.gala, to: moved, terms: PaymentTerms.standing(days: 14))

        guard case .timed(let newStart, let newEnd) = try #require(after.shoots[0].when),
              case .timed(let oldStart, let oldEnd) = starts else {
            Issue.record("the moved shoot is no longer timed")
            return
        }
        #expect(newStart.dayKey == moved.dayKey)
        #expect(newEnd.timeIntervalSince(newStart.instant) == oldEnd.timeIntervalSince(oldStart.instant))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        #expect(calendar.dateComponents([.hour, .minute], from: newStart.instant)
                == calendar.dateComponents([.hour, .minute], from: oldStart.instant))
    }

    @Test("a shoot the invoice does not have is refused")
    func anUnknownShootIsRefused() throws {
        #expect(throws: InvoiceChargesRefusal.noSuchShoot) {
            try Self.booked().movingShoot(UUID(), to: try Self.day("2026-11-19"), terms: PaymentTerms.standard)
        }
    }

    @Test("every refusal has its own sentence")
    func everyRefusalHasItsOwnSentence() {
        let sentences = InvoiceChargesRefusal.allCases.map(\.sentence)
        #expect(Set(sentences).count == sentences.count)
        #expect(sentences.allSatisfy { !$0.isEmpty && $0.hasSuffix(".") })
    }
}
