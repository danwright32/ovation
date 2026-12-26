import Foundation

enum DigitsKey: Equatable, Sendable {
    case digit(Int)
    case separator
    case named(Int)
    case restOfName
    case delete
    case up, down, left, right
    case next, previous
}

enum DigitsMove<Part: DigitsPart>: Equatable, Sendable {
    case to(Part)
    case out
}

enum DigitsFill: Equatable, Sendable {
    case asSoonAsItIsAValue
    case whenFull(startsAgain: Bool)
    case byName
}

protocol DigitsPart: RawRepresentable<Int>, CaseIterable, Hashable, Sendable where AllCases == [Self] {
    var spoken: String { get }
    var width: Int { get }
    var fill: DigitsFill { get }
    var goesRound: Bool { get }
}

extension DigitsPart {
    var next: Self? { Self(rawValue: rawValue + 1) }
    var previous: Self? { Self(rawValue: rawValue - 1) }
}

protocol DigitsValue: Equatable, Sendable {
    associatedtype Part: DigitsPart

    func number(in part: Part) -> Int?
    func written(_ part: Part) -> String
    func allowed(in part: Part) -> ClosedRange<Int>
    func with(_ part: Part, _ number: Int) -> Self?
    static func key(for character: Character) -> DigitsKey?
}

struct Digits<Value: DigitsValue>: Equatable {
    typealias Part = Value.Part
    typealias Key = DigitsKey

    struct Outcome: Equatable {
        var value: Value
        var moves: DigitsMove<Part>?
        var took = false
        var droppedDigits = false
        var emptiedDigits = false
    }

    private struct Typing: Equatable {
        let part: Part
        var digits: String
        let before: Value
    }

    private var typing: Typing?
    private var movedOnTo: Part?

    func shows(_ part: Part, of value: Value) -> String {
        if let typing, typing.part == part { return typing.digits }
        return value.written(part)
    }

    var isTyping: Bool { typing != nil }

    func isUnsettled(holding value: Value) -> Bool {
        guard let typing, let held = value.number(in: typing.part) else { return false }
        if case .whenFull = typing.part.fill { return true }
        return Int(typing.digits) != held
    }

    mutating func settle() {
        typing = nil
        movedOnTo = nil
    }

    mutating func keyboardMoved(to part: Part?) {
        if typing?.part != part { typing = nil }
        if movedOnTo != part { movedOnTo = nil }
    }

    mutating func press(_ key: Key, in part: Part, holding value: Value) -> Outcome {
        switch key {
        case .named, .restOfName:
            guard part.fill == .byName else { return Outcome(value: value, moves: .out) }
        case .digit:
            guard part.fill != .byName else { return Outcome(value: value, moves: .out) }
        default: break
        }
        if let typing, typing.part != part { settle() }
        let passesSeparator = movedOnTo == part && typing == nil
        movedOnTo = nil
        guard value.number(in: part) != nil else { return Outcome(value: value) }

        switch key {
        case .digit(let digit):
            return type(digit, in: part, holding: value)
        case .named(let number):
            guard let named = value.with(part, number) else { return Outcome(value: value) }
            return Outcome(value: named, took: true)
        case .restOfName:
            return Outcome(value: value)
        case .separator:
            if passesSeparator { return Outcome(value: value) }
            return leave(value, for: part.next.map(DigitsMove.to))
        case .delete:
            guard var typed = typing else { return Outcome(value: value, moves: part.previous.map(DigitsMove.to)) }
            typed.digits.removeLast()
            if typed.digits.isEmpty {
                typing = nil
                return Outcome(value: typed.before, emptiedDigits: true)
            }
            typing = typed
            return Outcome(value: value)
        case .up, .down:
            settle()
            guard let stepped = Self.stepping(value, part, by: key == .up ? 1 : -1) else {
                return Outcome(value: value)
            }
            return Outcome(value: stepped, took: true)
        case .left:
            return leave(value, for: part.previous.map(DigitsMove.to))
        case .right:
            return leave(value, for: part.next.map(DigitsMove.to))
        case .next:
            return leave(value, for: part.next.map(DigitsMove.to) ?? .out)
        case .previous:
            return leave(value, for: part.previous.map(DigitsMove.to) ?? .out)
        }
    }

    private mutating func leave(_ value: Value, for move: DigitsMove<Part>?) -> Outcome {
        let dropped = isUnsettled(holding: value)
        settle()
        return Outcome(value: value, moves: move, droppedDigits: dropped)
    }

    private mutating func type(_ digit: Int, in part: Part, holding value: Value) -> Outcome {
        var typed = typing ?? Typing(part: part, digits: "", before: value)
        typed.digits.append(String(digit))
        guard (0...9).contains(digit), let number = Int(typed.digits) else { return Outcome(value: value) }
        let allowed = typed.before.allowed(in: part)
        let isFull = typed.digits.count == part.width

        if case .whenFull(let startsAgain) = part.fill {
            guard isFull else {
                typing = typed
                return Outcome(value: value)
            }
            if !startsAgain, !allowed.contains(number) {
                typing = nil
                return Outcome(value: value)
            }
        }
        guard allowed.contains(number) else {
            guard isFull else {
                typing = typed
                return Outcome(value: value)
            }
            typing = nil
            return type(digit, in: part, holding: typed.before)
        }
        let taken = typed.before.with(part, number) ?? value
        if isFull || number * 10 > allowed.upperBound {
            typing = nil
            movedOnTo = part.next
            return Outcome(value: taken, moves: part.next.map(DigitsMove.to), took: true)
        }
        typing = typed
        return Outcome(value: taken, took: true)
    }

    private static func stepping(_ value: Value, _ part: Part, by step: Int) -> Value? {
        guard let held = value.number(in: part) else { return nil }
        let allowed = value.allowed(in: part)
        let number = held + step
        if number > allowed.upperBound {
            return value.with(part, part.goesRound ? allowed.lowerBound : allowed.upperBound)
        }
        if number < allowed.lowerBound {
            return value.with(part, part.goesRound ? allowed.upperBound : allowed.lowerBound)
        }
        return value.with(part, number)
    }
}
