// Plan 1.5, ovation#54. ONE calendar, pinned to America/New_York, and it is the
// only one anything in Ovation uses for a business date.
//
// NOT A PORT, though Downbeat reasons the same way: its handoff record is built
// with the EXPORT's calendar rather than the host's, precisely so the two apps
// agree about which day a late evening shoot fell on.
//
// WHY PINNED RATHER THAN THE HOST'S. The host timezone is a setting. A tax year
// boundary decided by it moves when Dan travels or when a machine is configured
// differently, and under the accrual basis (PRD 24) an invoice dated
// 2026-12-31 23:30 New York is income for 2026 while the same instant is
// 2027-01-01 in UTC. That is a filed return being wrong, in a way nothing in the
// app would ever report.
//
// `scripts/check-forbidden-constructs.sh` refuses `Calendar.current`,
// `TimeZone.current` and `Locale.current` anywhere in the app's sources, because
// the second calendar does not arrive as a decision. It arrives inside a
// convenience somebody adds later (L39, L27).
//
// EVERYTHING HERE IS PURE. It takes an instant and answers; it never asks what
// time it is now. A clock is a separate seam and belongs to whatever needs one.
import Foundation

enum BusinessCalendar {
    /// Where Dan's business is, and the only zone any business date is expressed
    /// in. Force unwrapped deliberately: a build whose Foundation does not know
    /// this identifier cannot compute a correct tax year, and failing at launch
    /// is better than answering in UTC (L42).
    static let timeZone: TimeZone = {
        guard let zone = TimeZone(identifier: "America/New_York") else {
            preconditionFailure("America/New_York is not available on this system")
        }
        return zone
    }()

    /// The day key format, and the only place it is written down. ISO ordered so
    /// that a string comparison and a date comparison agree, which is what lets
    /// the export group and sort on the stamped key (plan 1.6).
    static let dayKeyFormat = "yyyy-MM-dd"

    /// `en_US_POSIX` because a fixed format read under the host's locale is not
    /// fixed: a locale with its own calendar or numbering system renders and
    /// parses different text for the same instant.
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = dayKeyFormat
        // Not lenient, so "2026-13-01" is refused rather than rolled forward
        // into January of the following year.
        //
        // MEASURED, NOT ASSUMED, and the measurement is not what was expected.
        // This and the re-render in `startOfDay(forDayKey:)` below are each
        // INDEPENDENTLY SUFFICIENT on this Foundation version: switching either
        // one off on 2026-09-06 left every malformed key still refused and the
        // whole suite green, and only removing BOTH made the refusals fail.
        //
        // Both are kept anyway. Leniency is a hint rather than a contract, and a
        // fixed format parser accepting a PREFIX of a longer string is documented
        // historical behaviour, so which of the two is load bearing can change
        // under a Foundation upgrade with nothing saying so. What the tests
        // assert is the OUTCOME, that a malformed key is refused, never the
        // mechanism, so either may be removed without going red. That is exactly
        // why this note exists rather than a comment claiming one of them is the
        // protection (L346).
        formatter.isLenient = false
        return formatter
    }()

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    /// Which business day an instant fell on, as `yyyy-MM-dd`.
    static func dayKey(for instant: Date) -> String {
        formatter.string(from: instant)
    }

    /// The business clock time of an instant, as `HH.mm` on a 24 hour clock. A
    /// dot rather than a colon, because Finder shows a colon in a file name as a
    /// slash.
    static func clockTime(for instant: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        return String(format: "%02d.%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func clock(at instant: Date) -> ClockTime {
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        return ClockTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0) ?? .midnight
    }

    static let spaceThatNeverWraps = "\u{a0}"
    private static let timeOfDayFormatter = timeFormatter("h:mm\(spaceThatNeverWraps)a")
    private static let timeOfDayToTheSecondFormatter = timeFormatter("h:mm:ss\(spaceThatNeverWraps)a")

    private static func timeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    static func timeOfDay(for instant: Date) -> String {
        timeOfDayFormatter.string(from: instant)
    }

    static func timeOfDayToTheSecond(for instant: Date) -> String {
        timeOfDayToTheSecondFormatter.string(from: instant)
    }

    /// One business day, from the key that names it, or nil where the key is not
    /// a calendar day.
    ///
    /// REFUSED RATHER THAN MADE PLAUSIBLE, the same rule `shortDate` follows: a
    /// malformed key must not become a date somewhere near the one intended
    /// (L50).
    static func day(forKey key: String) -> BusinessDate? {
        guard let start = startOfDay(forDayKey: key) else { return nil }
        return BusinessDate(storedInstant: start, storedDayKey: key)
    }

    /// The day a given number of days after another one.
    ///
    /// IT IS DAYS, NOT SECONDS, and the difference only shows across a clock
    /// change, which is exactly when a due date matters least to notice and most
    /// to be right. Adding fourteen times 86,400 seconds to 25 October in New
    /// York lands on 7 November rather than the 8th, because 1 November takes an
    /// hour back and the sum is an hour short of fourteen days. One time zone,
    /// one calendar, one day helper (L39).
    static func day(_ days: Int, after day: BusinessDate) -> BusinessDate? {
        guard let start = startOfDay(forDayKey: day.dayKey),
              let moved = calendar.date(byAdding: .day, value: days, to: start)
        else { return nil }
        return BusinessDate(storedInstant: moved, storedDayKey: dayKey(for: moved))
    }

    /// An instant moved by whole calendar days, keeping its clock time in New York.
    /// Seconds would put it an hour off whenever the move lands on, leaves or
    /// crosses part of a clock change day, which is 23 or 25 hours long.
    static func instant(_ instant: Date, movedBy days: Int) -> Date? {
        calendar.date(byAdding: .day, value: days, to: instant)
    }

    /// How many days after a Sunday a business day falls, 0 for a Sunday, or nil
    /// where its key is not a calendar day.
    static func daysAfterSunday(_ day: BusinessDate) -> Int? {
        guard let start = startOfDay(forDayKey: day.dayKey) else { return nil }
        return calendar.component(.weekday, from: start) - 1
    }

    /// "7:00 to 9:00 PM", the business clock times of two instants on a twelve
    /// hour clock. The half of the day is written once where both share it.
    static func clockSpan(from start: Date, to end: Date) -> String {
        let from = twelveHour(start), until = twelveHour(end)
        let wholeEnd = until.time + spaceThatNeverWraps + until.half
        return from.half == until.half
            ? "\(from.time) to \(wholeEnd)"
            : "\(from.time + spaceThatNeverWraps + from.half) to \(wholeEnd)"
    }

    private static func twelveHour(_ instant: Date) -> (time: String, half: String) {
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        let hour = parts.hour ?? 0
        return (String(format: "%d:%02d", hour % 12 == 0 ? 12 : hour % 12, parts.minute ?? 0),
                hour < 12 ? "AM" : "PM")
    }

    /// Which business day an instant fell on, as an ORDERED NUMBER.
    ///
    /// The same fact as `dayKey`, spelled so it can be compared and rotated on.
    /// It exists because `BackupService.reverifyOneArchive` needs to pick one
    /// archive per day and was dividing seconds by 86,400 in UTC, which is a
    /// SECOND notion of "day" in a product that has one on purpose (L39,
    /// ovation#248). That boundary was not the one the backup trigger, the
    /// staleness rule and the archive names all use: late evening in New York is
    /// already tomorrow in UTC.
    ///
    /// Counted from the same reference date as `Date` itself, so the number is
    /// stable across launches and its differences are days.
    /// "12 Sep 2026", the short form the screens use, from the business day the
    /// date was stamped with.
    ///
    /// IT LIVES HERE, with the one time zone and the one calendar (L39). The long
    /// form on the PDF is PDFText.date: they are two forms of one fact for two
    /// surfaces, and a third spelling invented at a call site is how a date comes
    /// to read differently on two screens. Nil for a key that is not a calendar
    /// day, so a malformed date is refused rather than drawn as something
    /// plausible (L50).
    static func shortDate(_ day: BusinessDate) -> String? {
        let parts = day.dayKey.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(dayOfMonth)
        else { return nil }
        return "\(dayOfMonth) \(shortMonthNames[month - 1]) \(year)"
    }

    static func dayInASentence(_ moment: Date, readOn today: BusinessDate) -> String? {
        dayInASentence(.stamping(moment), readOn: today)
    }

    static func dayInASentence(_ day: BusinessDate, readOn today: BusinessDate) -> String? {
        year(forDayKey: day.dayKey) == year(forDayKey: today.dayKey) ? dayAndMonth(day) : shortDate(day)
    }

    // Both wait on Dan: https://github.com/danwright32/ovation/issues/911
    enum YearLeftOff {
        case depositOnTheClientsScreen
        case brokenBackupInTheRail
    }

    static func dayWithItsYearLeftOff(_ day: BusinessDate, for place: YearLeftOff) -> String? {
        dayAndMonth(day)
    }

    private static func dayAndMonth(_ day: BusinessDate) -> String? {
        shortDate(day).map { $0.split(separator: " ").prefix(2).joined(separator: " ") }
    }

    static func startOfNextYear(ifStillIn moment: Date, at now: Date) -> Date? {
        guard year(for: moment) == year(for: now) else { return nil }
        return startOfDay(forDayKey: "\(year(for: now) + 1)-01-01")
    }

    private static let shortMonthNames = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    static func dayNumber(for instant: Date) -> Int {
        let reference = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        let start = calendar.startOfDay(for: instant)
        if let days = calendar.dateComponents([.day], from: reference, to: start).day {
            return days
        }
        // NO SILENT ZERO. `.day` is typed optional and is populated for any two
        // real dates, so this is unreachable in practice, and a `?? 0` here would
        // collapse the rotation onto the first archive FOR EVER if it ever were
        // reached: a failure landing on a plausible value that compares fine
        // against everything (L50).
        //
        // The fallback counts whole days between the same two START OF DAY
        // instants, so it is still the business day rather than a second notion
        // of one, and it cannot be constant.
        return Int((start.timeIntervalSinceReferenceDate
                        - reference.timeIntervalSinceReferenceDate) / 86_400)
    }

    /// Which business year an instant fell in.
    static func year(for instant: Date) -> Int {
        calendar.component(.year, from: instant)
    }

    /// The first instant of a day key, or nil when the key is not one.
    ///
    /// A key read back from the store is input, not a fact, so it is parsed and
    /// refused rather than being fed to a comparison (L50). Round tripped through
    /// the formatter, so a key that parses as a PREFIX of something longer
    /// ("2026-12-31T00:00:00Z") cannot come back as the 31st.
    ///
    /// See the note beside `isLenient` above: this refusal and that one are each
    /// independently sufficient today, and neither is proven necessary.
    static func startOfDay(forDayKey key: String) -> Date? {
        guard let parsed = formatter.date(from: key), formatter.string(from: parsed) == key else {
            return nil
        }
        return calendar.startOfDay(for: parsed)
    }

    /// Whole business days between two instants, counted by calendar day rather
    /// than by dividing an interval, so a day that is 23 or 25 hours long across
    /// a clock change still counts as one (ovation#64). Never negative: a caller
    /// asking how long ago something was gets 0 for the future rather than a
    /// number that reads as a very stale value.
    ///
    /// One date helper decides what a day is, here, rather than each caller
    /// dividing by 86,400 slightly differently (L39).
    static func wholeDays(from: Date, to: Date) -> Int {
        guard to > from else { return 0 }
        let start = calendar.startOfDay(for: from)
        let end = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    /// The year a day key belongs to, or nil when the key is not one. Derived
    /// through `startOfDay` rather than by taking the first four characters, so
    /// there is one definition of what a valid key is (L41).
    static func year(forDayKey key: String) -> Int? {
        guard let start = startOfDay(forDayKey: key) else { return nil }
        return year(for: start)
    }
}
