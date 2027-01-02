import Foundation

typealias TimeDigits = Digits<ClockTime>

extension ClockTime: DigitsValue {

    enum Part: Int, CaseIterable, DigitsPart {
        case hour, minute, half

        var spoken: String {
            switch self {
            case .hour: return "Hour"
            case .minute: return "Minute"
            case .half: return "AM or PM"
            }
        }

        var width: Int { 2 }

        var fill: DigitsFill {
            switch self {
            case .hour: return .asSoonAsItIsAValue
            case .minute: return .whenFull(startsAgain: true)
            case .half: return .byName
            }
        }

        var goesRound: Bool { true }
    }

    func number(in part: Part) -> Int? {
        let hour = minutesSinceMidnight / 60
        switch part {
        case .hour: return hour % 12 == 0 ? 12 : hour % 12
        case .minute: return minutesSinceMidnight % 60
        case .half: return hour / 12
        }
    }

    func written(_ part: Part) -> String {
        guard let number = number(in: part) else { return "" }
        switch part {
        case .hour: return String(number)
        case .minute: return String(format: "%02d", number)
        case .half: return number == 0 ? "AM" : "PM"
        }
    }

    var said: String { "\(written(.hour)):\(written(.minute))" + BusinessCalendar.spaceThatNeverWraps + written(.half) }

    func allowed(in part: Part) -> ClosedRange<Int> {
        switch part {
        case .hour: return 1...12
        case .minute: return 0...59
        case .half: return 0...1
        }
    }

    func with(_ part: Part, _ number: Int) -> ClockTime? {
        guard allowed(in: part).contains(number), let hour = self.number(in: .hour),
              let half = self.number(in: .half) else { return nil }
        let twelve = (part == .hour ? number : hour) % 12
        return ClockTime(hour: twelve + 12 * (part == .half ? number : half),
                         minute: part == .minute ? number : minutesSinceMidnight % 60)
    }

    static func key(for character: Character) -> DigitsKey? {
        switch character {
        case "a", "A": return .named(0)
        case "p", "P": return .named(1)
        case "m", "M": return .restOfName
        case ":", ".", " ", "\u{a0}": return .separator
        default: return nil
        }
    }
}

struct TimeEntry: Equatable {
    private var recorded: Recorded
    private var readSince: Recorded?
    private var handedOver: ClockTime?
    private var changed: ClockTime?
    private var changedBeforeDigits: ClockTime?
    private var digits = TimeDigits()

    private struct Recorded: Equatable {
        let time: ClockTime?
        let startsFrom: ClockTime
    }

    init(recorded: ClockTime?, startsFrom: ClockTime) {
        self.recorded = Recorded(time: recorded, startsFrom: startsFrom)
    }

    var isHalfTyped: Bool { digits.isUnsettled(holding: holds) }

    func shows(_ part: TimeDigits.Part) -> String { digits.shows(part, of: holds) }

    mutating func press(_ key: DigitsKey, in part: TimeDigits.Part) -> DigitsMove<TimeDigits.Part>? {
        putBackHalfTyped(leavingFor: part)
        if !digits.isTyping { changedBeforeDigits = changed }
        let outcome = digits.press(key, in: part, holding: holds)
        if outcome.droppedDigits {
            changed = nil
        } else if outcome.took {
            changed = outcome.value
        } else if outcome.emptiedDigits {
            changed = changedBeforeDigits
        }
        takeWhatWasRead()
        return outcome.moves
    }

    mutating func keyboardMoved(to part: TimeDigits.Part?) -> ClockTime? {
        putBackHalfTyped(leavingFor: part)
        guard part == nil else { return nil }
        let typed = changed
        changed = nil
        if let read = readSince { take(read) }
        guard let typed, typed != handedOver ?? recorded.time else { return nil }
        handedOver = typed
        return typed
    }

    mutating func read(recorded: ClockTime?, startsFrom: ClockTime) {
        let read = Recorded(time: recorded, startsFrom: startsFrom)
        if changed == nil, !isHalfTyped {
            take(read)
        } else {
            readSince = read
        }
    }

    private var atRest: ClockTime { handedOver ?? recorded.time ?? recorded.startsFrom }
    private var holds: ClockTime { changed ?? atRest }

    private mutating func take(_ read: Recorded) {
        recorded = read
        readSince = nil
        handedOver = nil
    }

    private mutating func putBackHalfTyped(leavingFor part: TimeDigits.Part?) {
        let wasHalfTyped = isHalfTyped
        digits.keyboardMoved(to: part)
        if wasHalfTyped, !isHalfTyped {
            changed = nil
            takeWhatWasRead()
        }
    }

    private mutating func takeWhatWasRead() {
        if let read = readSince, changed == nil, !isHalfTyped { take(read) }
    }
}
