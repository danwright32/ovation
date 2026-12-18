// PRD 51u. One month as a date panel's calendar draws it.
//
// Every day on the page is a business day, found through `BusinessCalendar`, so
// the calendar and the invoice it dates cannot disagree about which day an
// instant fell on.
import Foundation

struct CalendarMonth: Equatable, Hashable, Sendable {
    /// The years a date on an invoice may fall in.
    static let years = 2000...2100

    let year: Int
    /// 1 for January.
    let month: Int

    init?(year: Int, month: Int) {
        guard Self.years.contains(year), (1...12).contains(month) else { return nil }
        self.init(within: year, month)
    }

    private init(within year: Int, _ month: Int) {
        self.year = year
        self.month = month
    }

    /// The first month a date may fall in, for a calendar handed a day in none.
    static let earliest = CalendarMonth(within: years.lowerBound, 1)

    /// The month a day is in, read from the day's stamped key.
    init?(holding day: BusinessDate) {
        let parts = day.dayKey.split(separator: "-", omittingEmptySubsequences: false)
        guard BusinessCalendar.startOfDay(forDayKey: day.dayKey) != nil, parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]) else { return nil }
        self.init(year: year, month: month)
    }

    /// "August 2026".
    var title: String { "\(Self.names[month - 1]) \(year)" }

    private static let names = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// The month after this one, or nil past the last year a date may fall in.
    var next: CalendarMonth? {
        month == 12 ? CalendarMonth(year: year + 1, month: 1) : CalendarMonth(year: year, month: month + 1)
    }

    var previous: CalendarMonth? {
        month == 1 ? CalendarMonth(year: year - 1, month: 12) : CalendarMonth(year: year, month: month - 1)
    }

    /// How many days the month has.
    var length: Int {
        // Only the last December a date may fall in has no month after it.
        guard let next else { return 31 }
        guard let after = BusinessCalendar.day(forKey: String(format: "%04d-%02d-01", next.year, next.month)),
              let last = BusinessCalendar.day(-1, after: after),
              let number = Int(last.dayKey.suffix(2)) else { return 28 }
        return number
    }

    /// A day of this month by its number, the last day where the month has fewer.
    func day(_ number: Int) -> BusinessDate? {
        BusinessCalendar.day(forKey: String(format: "%04d-%02d-%02d", year, month, min(max(number, 1), length)))
    }

    /// One day on the page.
    struct Day: Identifiable, Equatable, Sendable {
        var id: String { date.dayKey }
        let date: BusinessDate
        /// The day of its own month.
        let number: Int
        /// False for the days of the months either side that fill the first and
        /// last weeks.
        let isInMonth: Bool
    }

    /// Six weeks from the Sunday on or before the 1st. Always six, so the page
    /// is one height whichever month it shows.
    var page: [Day] {
        guard let first = BusinessCalendar.day(forKey: String(format: "%04d-%02d-01", year, month)),
              let lead = BusinessCalendar.daysAfterSunday(first) else { return [] }
        return (0..<42).compactMap { place in
            guard let date = BusinessCalendar.day(place - lead, after: first),
                  let number = Int(date.dayKey.suffix(2)) else { return nil }
            return Day(date: date, number: number, isInMonth: CalendarMonth(holding: date) == self)
        }
    }
}
