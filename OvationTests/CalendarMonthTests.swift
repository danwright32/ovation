import Foundation
import Testing

/// PRD 51u. The month a date panel's calendar draws, and the two conversions
/// its date field makes between a business day and the instant a control shows.
struct CalendarMonthTests {

    private static func day(_ key: String) throws -> BusinessDate {
        try #require(BusinessCalendar.day(forKey: key))
    }

    /// A calendar of the test's own, so the page is not checked against the
    /// helper that built it.
    private static var newYork: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BusinessCalendar.timeZone
        return calendar
    }

    @Test("August 2026 is drawn as six weeks from Sunday 26 July to Saturday 5 September, its own 31 days marked as its own")
    func augustIsSixWeeks() throws {
        let month = try #require(CalendarMonth(year: 2026, month: 8))

        let page = month.page

        #expect(page.count == 42)
        #expect(page.first?.date.dayKey == "2026-07-26")
        #expect(page.last?.date.dayKey == "2026-09-05")
        #expect(page.prefix(7).map(\.number) == [26, 27, 28, 29, 30, 31, 1])
        #expect(page.filter(\.isInMonth).map(\.date.dayKey)
                    == (1...31).map { String(format: "2026-08-%02d", $0) })
        #expect(month.title == "August 2026")
    }

    @Test("every month of three years starts its page on a Sunday, runs 42 days with none skipped or repeated, and holds the whole month")
    func everyPageIsWholeWeeks() throws {
        var checked = 0
        for year in 2026...2028 {
            for number in 1...12 {
                let month = try #require(CalendarMonth(year: year, month: number))
                let page = month.page
                try #require(page.count == 42, "\(month.title) drew \(page.count) days")
                let first = try #require(BusinessCalendar.noon(of: page[0].date))
                #expect(Self.newYork.component(.weekday, from: first) == 1, "\(month.title) starts on \(page[0].id)")
                for (before, after) in zip(page, page.dropFirst()) {
                    #expect(BusinessCalendar.day(1, after: before.date)?.dayKey == after.date.dayKey,
                            "\(after.id) does not follow \(before.id)")
                }
                let own = page.filter(\.isInMonth)
                let length = try #require(Self.newYork.range(of: .day, in: .month, for: first.addingTimeInterval(14 * 86_400)))
                #expect(own.map(\.number) == Array(1...length.count), "\(month.title) holds \(own.map(\.number))")
                checked += 1
            }
        }
        #expect(checked == 36)
    }

    @Test("the month after December is January of the next year, and the month before January is December of the last")
    func monthsStepAcrossAYear() throws {
        let december = try #require(CalendarMonth(year: 2026, month: 12))
        let january = try #require(CalendarMonth(year: 2027, month: 1))

        #expect(december.next == january)
        #expect(january.previous == december)
        #expect(try #require(CalendarMonth(year: 2026, month: 8)).next == CalendarMonth(year: 2026, month: 9))
    }

    @Test("no month is offered outside the years a date may fall in")
    func theYearsHaveAnEnd() throws {
        #expect(CalendarMonth(year: 1999, month: 12) == nil)
        #expect(CalendarMonth(year: 2101, month: 1) == nil)
        #expect(CalendarMonth(year: 2026, month: 13) == nil)
        #expect(try #require(CalendarMonth(year: 2100, month: 12)).next == nil)
        #expect(try #require(CalendarMonth(year: 2000, month: 1)).previous == nil)
    }

    @Test("the month holding a day is read from the day's own key, and a key that is not a day holds none")
    func theMonthHoldingADay() throws {
        #expect(CalendarMonth(holding: try Self.day("2026-08-29")) == CalendarMonth(year: 2026, month: 8))
        #expect(CalendarMonth(holding: BusinessDate(storedInstant: .now, storedDayKey: "not a day")) == nil)
    }

    /// The date field is handed noon of the day and its answer is read back as a
    /// day, so the pair is walked across a whole year, both clock changes included.
    @Test("noon of every day of a year is on that day, at twelve by the business clock")
    func noonIsOnItsOwnDay() throws {
        var day = try Self.day("2026-01-01")
        var checked = 0
        while day.dayKey < "2027-01-01" {
            let noon = try #require(BusinessCalendar.noon(of: day))
            #expect(BusinessCalendar.dayKey(for: noon) == day.dayKey)
            #expect(BusinessCalendar.clockTime(for: noon) == "12.00", "\(day.dayKey) gave \(BusinessCalendar.clockTime(for: noon))")
            checked += 1
            day = try #require(BusinessCalendar.day(1, after: day))
        }
        #expect(checked == 365)
        #expect(BusinessCalendar.noon(of: BusinessDate(storedInstant: .now, storedDayKey: "2026-02-30")) == nil)
    }

    @Test("a day falls the number of days after Sunday its weekday says")
    func daysAfterSunday() throws {
        // 29 Aug 2026 was a Saturday and 30 Aug a Sunday.
        #expect(BusinessCalendar.daysAfterSunday(try Self.day("2026-08-29")) == 6)
        #expect(BusinessCalendar.daysAfterSunday(try Self.day("2026-08-30")) == 0)
        #expect(BusinessCalendar.daysAfterSunday(BusinessDate(storedInstant: .now, storedDayKey: "nothing")) == nil)
    }

    @Test("two times are written on a twelve hour clock, the half of the day once where both share it", arguments: [
        ("2026-08-29T23:00:00Z", "2026-08-30T01:00:00Z", "7:00 to 9:00 PM"),
        ("2026-08-29T15:00:00Z", "2026-08-29T17:30:00Z", "11:00 AM to 1:30 PM"),
        ("2026-08-29T04:00:00Z", "2026-08-29T04:45:00Z", "12:00 to 12:45 AM"),
        ("2026-08-29T16:00:00Z", "2026-08-29T17:00:00Z", "12:00 to 1:00 PM"),
        ("2026-12-05T23:30:00Z", "2026-12-06T05:15:00Z", "6:30 PM to 12:15 AM"),
    ])
    func clockSpans(from: String, to: String, says: String) throws {
        let read = ISO8601DateFormatter()
        let start = try #require(read.date(from: from))
        let end = try #require(read.date(from: to))

        #expect(BusinessCalendar.clockSpan(from: start, to: end) == says)
    }
}
