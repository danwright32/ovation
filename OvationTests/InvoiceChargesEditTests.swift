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

    /// THE ovation#431 SHAPE: $150 of rush turnaround given three hours would come
    /// to $450 on an invoice that adds up against its own parts.
    @Test("a flat charge is refused hours rather than multiplied by them")
    func aFlatChargeRefusesHours() throws {
        #expect(throws: InvoiceChargesRefusal.flatChargeTakesNoHours) {
            try Self.booked().editingLine(Self.rush, summary: "Rush turnaround", hours: Hours(whole: 3),
                                          unitAmount: Money(dollars: 150))
        }
    }

    @Test("a line charged by its own hours takes new hours, and refuses having them cleared")
    func aLineByItsOwnHoursTakesHours() throws {
        var before = try Self.booked()
        before.lines[1].hours = Hours(whole: 2)
        before.lines[1].unitAmount = Money(dollars: 100)

        let after = try before.editingLine(Self.rush, summary: "Second shooter", hours: Hours(tenths: 25),
                                           unitAmount: Money(dollars: 100))
        #expect(after.amount(of: after.lines[1]) == Money(dollars: 250))

        #expect(throws: InvoiceChargesRefusal.hoursCannotBeCleared) {
            try before.editingLine(Self.rush, summary: "Second shooter", hours: nil, unitAmount: Money(dollars: 100))
        }
    }

    @Test("a shoot's line takes its hours from the shoot's times, so new hours on it are refused")
    func aShootLineRefusesHours() throws {
        let before = try Self.booked()

        #expect(throws: InvoiceChargesRefusal.hoursComeFromTheShoot) {
            try before.editingLine(Self.photography, summary: "Photography", hours: Hours(whole: 4),
                                   unitAmount: Money(dollars: 250))
        }
        // Its words and its rate still change, with its hours left as they are, whether
        // the form hands back no hours or the hours it shows, which are the times'.
        for shown in [nil, Hours(whole: 3)] {
            let after = try before.editingLine(Self.photography, summary: "Photography, gala", hours: shown,
                                               unitAmount: Money(dollars: 275))
            #expect(after.lines[0].summary == "Photography, gala")
            #expect(after.lines[0].hours == before.lines[0].hours)
            #expect(after.amount(of: after.lines[0]) == Money(dollars: 825))
        }
        #expect(InvoiceChargesRefusal.hoursComeFromTheShoot.sentence.contains("start and end times"))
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

    /// THE PRINTED TERMS ARE THE DAYS BETWEEN THE TWO DATES (PRD 9), so the due date
    /// moves by exactly the days the invoice date moves and "within N days" reads the
    /// same after the move, later or earlier.
    @Test("moving the shoot moves the invoice date with it, and the due date by the same days",
          arguments: [("2026-11-19", "2026-12-03"), ("2026-12-03", "2026-12-17"), ("2026-11-05", "2026-11-19")])
    func theDatesMoveTogether(to: String, due: String) throws {
        let after = try Self.booked().movingShoot(Self.gala, to: try Self.day(to))

        #expect(after.shoots[0].when == .dayOnly(try Self.day(to)))
        #expect(after.invoiceDate?.dayKey == to)
        #expect(after.dueDate?.dayKey == due)
    }

    @Test("on receipt stays on receipt")
    func onReceiptStaysOnReceipt() throws {
        var before = try Self.booked()
        before.dueDate = before.invoiceDate

        let after = try before.movingShoot(Self.gala, to: try Self.day("2026-12-01"))

        #expect(after.dueDate?.dayKey == "2026-12-01")
    }

    /// A REDRAFT IS DATED THE DAY IT WAS MADE, not its shoot's day; moving its shoot
    /// dates it by the shoot like any booked draft, which is Dan's to revisit, and
    /// its terms still read the same.
    @Test("a redraft dated after its shoot is dated by the shoot once the shoot moves, its terms kept")
    func aRedraftIsDatedByItsShootOnceMoved() throws {
        var before = try Self.booked()
        before.shoots[0].when = .dayOnly(try Self.day("2026-11-03"))
        before.invoiceDate = try Self.day("2026-12-14")
        before.dueDate = try Self.day("2026-12-28")

        let after = try before.movingShoot(Self.gala, to: try Self.day("2026-11-04"))

        #expect(after.invoiceDate?.dayKey == "2026-11-04")
        #expect(after.dueDate?.dayKey == "2026-11-18")
    }

    @Test("no due date stays no due date, and a due date with no invoice date to count from is refused, never cleared")
    func aDueDateIsNeverCleared() throws {
        var undated = try Self.booked()
        undated.dueDate = nil
        #expect(try undated.movingShoot(Self.gala, to: try Self.day("2026-11-19")).dueDate == nil)

        var noInvoiceDate = try Self.booked()
        noInvoiceDate.invoiceDate = nil
        #expect(throws: InvoiceChargesRefusal.dueDateCannotBeWorkedOut) {
            try noInvoiceDate.movingShoot(Self.gala, to: try Self.day("2026-11-19"))
        }
    }

    /// Stored data from before the due date rule can already be due before it was
    /// written. There are no printed terms to keep, so the move refuses in its own
    /// words rather than leaving the write to refuse in the due date writer's.
    @Test("a due date already before the invoice date is refused by the move itself")
    func aDueDateAlreadyEarlierIsRefusedByTheMove() throws {
        var before = try Self.booked()
        before.dueDate = try Self.day("2026-11-05")

        #expect(throws: InvoiceChargesRefusal.dueDateCannotBeWorkedOut) {
            try before.movingShoot(Self.gala, to: try Self.day("2026-11-19"))
        }
    }

    // MARK: the printed terms

    @Test("the terms are the signed calendar days from the invoice date to the due date, across the clock change")
    func theTermsAreSignedCalendarDays() throws {
        // 1 November 2026 takes an hour back in New York, so seconds would come up short.
        #expect(InvoiceCharges.termDays(from: try Self.day("2026-10-25"), to: try Self.day("2026-11-08")) == 14)
        #expect(InvoiceCharges.termDays(from: try Self.day("2026-11-12"), to: try Self.day("2026-11-12")) == 0)
        #expect(InvoiceCharges.termDays(from: try Self.day("2026-11-12"), to: try Self.day("2026-11-05")) == -7)
        let unreadable = BusinessDate(storedInstant: Date(timeIntervalSince1970: 1_793_228_400), storedDayKey: "whenever")
        #expect(InvoiceCharges.termDays(from: unreadable, to: try Self.day("2026-11-26")) == nil)
        #expect(InvoiceCharges.termDays(from: try Self.day("2026-11-12"), to: unreadable) == nil)
    }

    @Test("on an invoice with two shoots the invoice is dated by the earlier one after the move")
    func twoShootsDateByTheEarlier() throws {
        var before = try Self.booked()
        before.shoots.append(InvoiceCharges.Shoot(id: Self.rehearsal, name: "Imaginary rehearsal",
                                                  when: .dayOnly(try Self.day("2026-11-10")), venue: nil,
                                                  bookingKey: "booking-2", shotFrom: nil, shotUntil: nil))
        before.invoiceDate = try Self.day("2026-11-10")
        before.dueDate = try Self.day("2026-11-24")

        let later = try before.movingShoot(Self.gala, to: try Self.day("2026-11-20"))
        #expect(later.invoiceDate?.dayKey == "2026-11-10", "the rehearsal is still the earlier shoot")
        #expect(later.dueDate?.dayKey == "2026-11-24", "the invoice date did not move, so neither does the due date")

        let earlier = try before.movingShoot(Self.gala, to: try Self.day("2026-11-05"))
        #expect(earlier.invoiceDate?.dayKey == "2026-11-05")
        #expect(earlier.dueDate?.dayKey == "2026-11-19")
    }

    /// 7pm to 10pm in New York: on 28 October 2026, before the clocks go back, and on
    /// 1 November 2026, the day they do.
    static let clockChangeMoves: [(startsAt: TimeInterval, endsAt: TimeInterval, days: Int)] = [
        (1_793_228_400, 1_793_239_200, 7),
        (1_793_228_400, 1_793_239_200, 4),
        (1_793_577_600, 1_793_588_400, 3),
        (1_793_577_600, 1_793_588_400, -4),
    ]

    @Test("a timed shoot keeps its clock times and its length when it moves across, onto or off the clock change",
          arguments: clockChangeMoves)
    func aTimedShootKeepsItsTimes(move: (startsAt: TimeInterval, endsAt: TimeInterval, days: Int)) throws {
        var before = try Self.booked()
        let starts = try #require(ShootWhen(startsAt: Date(timeIntervalSince1970: move.startsAt),
                                             endsAt: Date(timeIntervalSince1970: move.endsAt)))
        before.shoots[0].when = starts
        let startDay = starts.day

        let moved = try #require(BusinessCalendar.day(move.days, after: startDay))
        let after = try before.movingShoot(Self.gala, to: moved)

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
            try Self.booked().movingShoot(UUID(), to: try Self.day("2026-11-19"))
        }
    }

    // MARK: what a correction also changes (ovation#951)

    @Test("a flat line is added last, charged as its type and at its amount, and nothing else moves")
    func aFlatLineIsAdded() throws {
        let before = try Self.booked()
        let prints = UUID()
        let type = UUID()

        let after = try before.addingLine(prints, summary: " Gallery prints ", unitAmount: Money(dollars: 60),
                                          serviceTypeID: type)

        var expected = before
        expected.lines.append(InvoiceCharges.Line(id: prints, summary: "Gallery prints", hours: nil,
                                                  unitAmount: Money(dollars: 60), serviceTypeID: type,
                                                  shootID: nil))
        #expect(after == expected)
        #expect(after.lines.last?.isFlat == true)
        #expect(after.pricing.charged == before.pricing.charged + Money(dollars: 60))
    }

    @Test("a line with no words, or one already on the invoice, is not added")
    func aLineThatCannotBeAddedIsRefused() throws {
        #expect(throws: InvoiceChargesRefusal.summaryIsBlank) {
            try Self.booked().addingLine(UUID(), summary: "  ", unitAmount: .zero, serviceTypeID: nil)
        }
        #expect(throws: InvoiceChargesRefusal.namesARowTwice) {
            try Self.booked().addingLine(Self.rush, summary: "Rush turnaround", unitAmount: .zero,
                                         serviceTypeID: nil)
        }
    }

    @Test("a written line is charged as another type at another amount, keeping its place and its row")
    func aLineIsChargedAsAnotherType() throws {
        let before = try Self.booked()
        let type = UUID()

        let after = try before.chargingLine(Self.rush, as: "Album design", serviceTypeID: type,
                                            unitAmount: Money(dollars: 75))

        var expected = before
        expected.lines[1].summary = "Album design"
        expected.lines[1].serviceTypeID = type
        expected.lines[1].unitAmount = Money(dollars: 75)
        #expect(after == expected)
        #expect(throws: InvoiceChargesRefusal.noSuchLine) {
            try before.chargingLine(UUID(), as: "Album design", serviceTypeID: type, unitAmount: .zero)
        }
    }

    @Test("a shoot's start and end are each set alone, and its line is priced by the new times")
    func ashootsTimesAreSet() throws {
        let before = try Self.booked()
        let halfPastTen = try #require(ClockTime(hour: 22, minute: 30))
        let halfPastSix = try #require(ClockTime(hour: 18, minute: 30))

        let later = try before.settingEnd(halfPastTen, ofShoot: Self.gala)
        let earlier = try later.settingStart(halfPastSix, ofShoot: Self.gala)

        var expected = before
        expected.shoots[0].shotUntil = halfPastTen
        #expect(later == expected)
        expected.shoots[0].shotFrom = halfPastSix
        #expect(earlier == expected)
        #expect(earlier.pricing.charged == Money(dollars: 1_150), "four hours at 250, and the rush charge")
        #expect(throws: ShootTimesRefusal.noSuchShoot) {
            try before.settingEnd(halfPastTen, ofShoot: UUID())
        }
        #expect(throws: ShootTimesRefusal.noSuchShoot) {
            try before.settingStart(halfPastSix, ofShoot: UUID())
        }
    }

    @Test("the due date moves alone, and a day before the invoice date is refused")
    func theDueDateIsSet() throws {
        let before = try Self.booked()

        let after = try before.dueOn(try Self.day("2026-12-12"))

        var expected = before
        expected.dueDate = try Self.day("2026-12-12")
        #expect(after == expected)
        #expect(try before.dueOn(try Self.day("2026-11-12")).dueDate?.dayKey == "2026-11-12",
                "on receipt is the invoice date itself")
        #expect(throws: InvoiceDueDateRefusal.beforeTheInvoiceDate) {
            try before.dueOn(try Self.day("2026-11-11"))
        }
    }

    @Test("every refusal has its own sentence")
    func everyRefusalHasItsOwnSentence() {
        let sentences = InvoiceChargesRefusal.allCases.map(\.sentence)
        #expect(Set(sentences).count == sentences.count)
        #expect(sentences.allSatisfy { !$0.isEmpty && $0.hasSuffix(".") })
    }
}
