import Foundation

typealias DateDigits = Digits<BusinessDate>

extension BusinessDate: DigitsValue {

    enum Part: Int, CaseIterable, DigitsPart {
        case month, day, year

        var spoken: String {
            switch self {
            case .month: return "Month"
            case .day: return "Day"
            case .year: return "Year"
            }
        }

        var width: Int { self == .year ? 4 : 2 }
        var fill: DigitsFill { self == .year ? .whenFull(startsAgain: false) : .asSoonAsItIsAValue }
        var goesRound: Bool { self != .year }
    }

    func number(in part: Part) -> Int? {
        guard let held else { return nil }
        switch part {
        case .month: return held.month
        case .day: return held.day
        case .year: return held.year
        }
    }

    func written(_ part: Part) -> String {
        guard let number = number(in: part) else { return "" }
        return String(format: part == .year ? "%04d" : "%02d", number)
    }

    func allowed(in part: Part) -> ClosedRange<Int> {
        switch part {
        case .month: return 1...12
        case .day:
            return 1...(held.flatMap { CalendarMonth(year: $0.year, month: $0.month) }?.length ?? 28)
        case .year: return CalendarMonth.years
        }
    }

    func with(_ part: Part, _ number: Int) -> BusinessDate? {
        guard let held else { return nil }
        let month = CalendarMonth(year: part == .year ? number : held.year, month: part == .month ? number : held.month)
        return month?.day(part == .day ? number : held.day)
    }

    static func key(for character: Character) -> DigitsKey? {
        "/.-".contains(character) ? .separator : nil
    }

    private var held: (year: Int, month: Int, day: Int)? {
        let parts = dayKey.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2] else { return nil }
        return (year, month, day)
    }
}
