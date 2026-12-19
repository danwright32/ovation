// PRD 51u. What typing does to the date a date field holds.
//
// The field is three parts of digits, a month, a day and a year, and the date it
// holds is always a calendar day: a key either changes that date to another day
// or changes nothing. What is kept here is only the typing still in progress in
// one part; the date itself is the panel's.
import Foundation

struct DateDigits: Equatable {

    enum Part: Int, CaseIterable, Sendable {
        case month, day, year

        /// What a screen reader calls the part.
        var spoken: String {
            switch self {
            case .month: return "Month"
            case .day: return "Day"
            case .year: return "Year"
            }
        }

        /// How many digits fill the part.
        var width: Int { self == .year ? 4 : 2 }

        var next: Part? { Part(rawValue: rawValue + 1) }
        var previous: Part? { Part(rawValue: rawValue - 1) }
    }

    enum Key: Equatable, Sendable {
        case digit(Int)
        /// A slash, a period or a hyphen: the end of the part being typed.
        case separator
        case delete
        case up, down, left, right
        /// Tab, and Shift Tab.
        case next, previous
    }

    /// Where the keyboard goes after a key.
    enum Moves: Equatable, Sendable {
        case to(Part)
        /// The key is not the field's: Tab past either end.
        case out
    }

    struct Outcome: Equatable {
        var date: BusinessDate
        var moves: Moves?
    }

    /// The digits typed into one part and not finished, and the date as it stood
    /// before the first of them, which Backspace goes back to.
    private struct Typing: Equatable {
        let part: Part
        var digits: String
        let before: BusinessDate
    }

    private var typing: Typing?
    /// The part the field moved on to by itself when the one before it was full.
    /// A separator typed there straight away is the one that ends the full part,
    /// so 01/31/2027 and 01312027 are the same typing.
    private var movedOnTo: Part?

    /// What a part reads: the digits being typed into it, or the date's own.
    func shows(_ part: Part, of date: BusinessDate) -> String {
        if let typing, typing.part == part { return typing.digits }
        guard let held = Held(date) else { return "" }
        return String(format: part == .year ? "%04d" : "%02d", held[part])
    }

    /// Whether the field shows digits that are not the date it holds, so what is
    /// on screen is not yet what Save would hand over.
    func isUnsettled(holding date: BusinessDate) -> Bool {
        guard let typing, let held = Held(date) else { return false }
        return Int(typing.digits) != held[typing.part]
    }

    /// Ends the typing in progress. Digits the date took stay taken, and the rest
    /// are dropped.
    mutating func settle() {
        typing = nil
        movedOnTo = nil
    }

    /// The keyboard is now in `part`, or in none. Typing in any other part ends,
    /// and a move the field did not make by itself passes no separator.
    mutating func keyboardMoved(to part: Part?) {
        if typing?.part != part { typing = nil }
        if movedOnTo != part { movedOnTo = nil }
    }

    /// One key pressed with the keyboard in `part`.
    mutating func press(_ key: Key, in part: Part, holding date: BusinessDate) -> Outcome {
        if let typing, typing.part != part { settle() }
        let passesSeparator = movedOnTo == part && typing == nil
        movedOnTo = nil
        guard let held = Held(date) else { return Outcome(date: date, moves: nil) }

        switch key {
        case .digit(let digit):
            return type(digit, in: part, holding: date)
        case .separator:
            if passesSeparator { return Outcome(date: date, moves: nil) }
            settle()
            return Outcome(date: date, moves: part.next.map(Moves.to))
        case .delete:
            guard var typed = typing else { return Outcome(date: date, moves: part.previous.map(Moves.to)) }
            typed.digits.removeLast()
            if typed.digits.isEmpty {
                typing = nil
                return Outcome(date: typed.before, moves: nil)
            }
            typing = typed
            return Outcome(date: date, moves: nil)
        case .up, .down:
            settle()
            return Outcome(date: held.stepping(part, by: key == .up ? 1 : -1) ?? date, moves: nil)
        case .left:
            settle()
            return Outcome(date: date, moves: part.previous.map(Moves.to))
        case .right:
            settle()
            return Outcome(date: date, moves: part.next.map(Moves.to))
        case .next:
            settle()
            return Outcome(date: date, moves: part.next.map(Moves.to) ?? .out)
        case .previous:
            settle()
            return Outcome(date: date, moves: part.previous.map(Moves.to) ?? .out)
        }
    }

    private mutating func type(_ digit: Int, in part: Part, holding date: BusinessDate) -> Outcome {
        guard (0...9).contains(digit) else { return Outcome(date: date, moves: nil) }
        var typed = typing ?? Typing(part: part, digits: "", before: date)
        typed.digits.append(String(digit))
        guard let held = Held(typed.before), let value = Int(typed.digits) else {
            return Outcome(date: date, moves: nil)
        }
        let allowed = held.allowed(in: part)
        let isFull = typed.digits.count == part.width

        if part == .year {
            // A year has no shorter spelling, so nothing is taken before the fourth digit.
            guard isFull else {
                typing = typed
                return Outcome(date: date, moves: nil)
            }
            typing = nil
            return Outcome(date: allowed.contains(value) ? held.with(part, value) ?? date : date, moves: nil)
        }

        if !allowed.contains(value) {
            if isFull {
                // Two digits the part cannot hold: the second one starts again.
                typing = nil
                return type(digit, in: part, holding: typed.before)
            }
            // A zero, which only the digit after it makes a value.
            typing = typed
            return Outcome(date: date, moves: nil)
        }
        let taken = held.with(part, value) ?? date
        if isFull || value * 10 > allowed.upperBound {
            typing = nil
            movedOnTo = part.next
            return Outcome(date: taken, moves: part.next.map(Moves.to))
        }
        typing = typed
        return Outcome(date: taken, moves: nil)
    }

    /// A date as the three numbers the field's parts hold.
    private struct Held {
        let year: Int
        let month: Int
        let day: Int

        init?(_ date: BusinessDate) {
            let parts = date.dayKey.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2] else { return nil }
            self.year = year
            self.month = month
            self.day = day
        }

        subscript(part: Part) -> Int {
            switch part {
            case .month: return month
            case .day: return day
            case .year: return year
            }
        }

        /// The values a part may hold beside the other two as they stand.
        func allowed(in part: Part) -> ClosedRange<Int> {
            switch part {
            case .month: return 1...12
            case .day: return 1...(CalendarMonth(year: year, month: month)?.length ?? 28)
            case .year: return CalendarMonth.years
            }
        }

        /// The date with one part changed, its day brought back to the last day of
        /// a month that is shorter.
        func with(_ part: Part, _ value: Int) -> BusinessDate? {
            let month = CalendarMonth(year: part == .year ? value : year, month: part == .month ? value : self.month)
            return month?.day(part == .day ? value : day)
        }

        /// One step up or down in a part: the month and the day go round, and the
        /// year stops at either end.
        func stepping(_ part: Part, by step: Int) -> BusinessDate? {
            let allowed = allowed(in: part)
            var value = self[part] + step
            if part == .year {
                value = min(max(value, allowed.lowerBound), allowed.upperBound)
            } else if value > allowed.upperBound {
                value = allowed.lowerBound
            } else if value < allowed.lowerBound {
                value = allowed.upperBound
            }
            return with(part, value)
        }
    }
}
