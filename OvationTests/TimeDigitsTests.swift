import Foundation
import Testing

struct TimeDigitsTests {

    private struct Field {
        var entry: TimeEntry
        var part: TimeDigits.Part?
        var written: [String] = []

        init(_ recorded: String?, startingFrom: String = "19:00", in part: TimeDigits.Part = .hour) throws {
            entry = TimeEntry(recorded: try recorded.map(TimeDigitsTests.time),
                              startsFrom: try TimeDigitsTests.time(startingFrom))
            self.part = part
            move(to: part)
        }

        mutating func move(to next: TimeDigits.Part?) {
            part = next
            if let time = entry.keyboardMoved(to: next) { written.append(TimeDigitsTests.clock(time)) }
        }

        mutating func press(_ keys: DigitsKey...) {
            for key in keys {
                guard let part else { return }
                switch entry.press(key, in: part) {
                case .to(let next): move(to: next)
                case .out: if key == .next || key == .previous { move(to: nil) }
                case nil: break
                }
            }
        }

        mutating func type(_ line: String) throws {
            for character in line {
                if let digit = character.wholeNumberValue {
                    press(.digit(digit))
                } else {
                    press(try #require(ClockTime.key(for: character), "\(character) is no key of a time"))
                }
            }
        }

        var shown: String {
            "\(entry.shows(.hour)):\(entry.shows(.minute)) \(entry.shows(.half))"
        }
    }

    private static func time(_ text: String) throws -> ClockTime {
        try #require(ClockTime(text), "\(text) is not a time")
    }

    private static func clock(_ time: ClockTime) -> String {
        String(format: "%02d:%02d", time.minutesSinceMidnight / 60, time.minutesSinceMidnight % 60)
    }

    @Test("a time reads as the settled design draws it: the hour without a zero, two digits of minute, then AM or PM",
          arguments: [("19:00", "7:00 PM"), ("00:00", "12:00 AM"), ("12:00", "12:00 PM"), ("00:30", "12:30 AM"),
                      ("09:05", "9:05 AM"), ("23:59", "11:59 PM")])
    func readsAsDrawn(recorded: String, drawn: String) throws {
        #expect(try Field(recorded).shown == drawn)
    }

    @Test("a time typed in full is written once, when the field is left, however it is typed",
          arguments: [("9:30p", "21:30"), ("930p", "21:30"), ("09:30 PM", "21:30"), ("9.30 pm", "21:30"),
                      ("11:05a", "11:05"), ("12:00a", "00:00"), ("12:00p", "12:00"), ("1:00 AM", "01:00")])
    func typedInFull(line: String, comes: String) throws {
        var field = try Field("19:00")

        try field.type(line)
        #expect(field.written.isEmpty, "\(line) wrote \(field.written) before the field was left")
        field.move(to: nil)

        #expect(field.written == [comes])
    }

    @Test("every minute of the day can be typed, and is written as the time typed")
    func everyMinuteCanBeTyped() throws {
        var wrong: [String] = []
        for minute in 0..<(24 * 60) {
            let wanted = try #require(ClockTime(hour: minute / 60, minute: minute % 60))
            let hour = minute / 60 % 12 == 0 ? 12 : minute / 60 % 12
            let line = String(format: "%d:%02d%@", hour, minute % 60, minute < 12 * 60 ? "a" : "p")
            var field = try Field(nil)
            try field.type(line)
            field.move(to: nil)
            if field.written != [Self.clock(wanted)] { wrong.append("\(line) wrote \(field.written)") }
        }
        #expect(wrong.isEmpty, "\(wrong.count) of 1440 were not written as typed, the first \(wrong.first ?? "")")
    }

    @Test("any run of keys writes only times on the clock, and nothing while the keyboard is in the field")
    func anyRunOfKeysStaysOnTheClock() throws {
        let keys: [DigitsKey] = (0...9).map(DigitsKey.digit)
            + [.named(0), .named(1), .restOfName, .separator, .delete, .up, .down, .left, .right]
        var seed: UInt64 = 1_079
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        var written = 0
        for run in 0..<4_000 {
            var field = try Field(run.isMultiple(of: 2) ? "19:00" : nil,
                                  in: TimeDigits.Part.allCases[next(3)])
            for _ in 0..<(1 + next(9)) { field.press(keys[next(keys.count)]) }
            #expect(field.written.isEmpty, "run \(run) wrote \(field.written) with the keyboard still in the field")
            let onScreen = field.shown
            let half = field.entry.isHalfTyped
            field.move(to: nil)
            #expect(field.written.count <= 1)
            for time in field.written {
                written += 1
                #expect(!half, "run \(run) wrote \(time) from a time half typed as \(onScreen)")
                let after = try Field(time)
                #expect(after.shown == onScreen, "run \(run) wrote \(time) while the field read \(onScreen)")
            }
        }
        #expect(written > 1_000, "only \(written) of 4000 runs wrote anything, so little was held")
    }

    @Test("a time half typed when the field is left goes back to the time on record, and nothing is written",
          arguments: ["0", "11:3", "9:0", ":4", ":7", "0:"])
    func halfTypedAndLeft(line: String) throws {
        var field = try Field("19:00")
        try field.type(line)

        field.move(to: nil)

        #expect(field.written.isEmpty, "\(line) was written as \(field.written)")
        #expect(field.shown == "7:00 PM")
    }

    @Test("a minute left half typed for another part puts the whole time back, so the hour typed before it is not written alone")
    func halfTypedAndMovedOn() throws {
        for key in [DigitsKey.next, .right, .left, .previous, .separator] {
            var field = try Field("19:00")
            try field.type("11:3")
            field.press(key)
            #expect(field.shown == "7:00 PM", "\(key) left the field reading \(field.shown)")
            field.move(to: nil)
            #expect(field.written.isEmpty, "\(key) wrote \(field.written)")
        }
        var clicked = try Field("19:00")
        try clicked.type("11:3")
        clicked.move(to: .hour)
        #expect(clicked.shown == "7:00 PM")
        try clicked.type("8:15")
        clicked.move(to: nil)
        #expect(clicked.written == ["20:15"], "a time typed after one put back was written as \(clicked.written)")
    }

    @Test("an hour that ends at one digit is that hour, as 1:30 is typed")
    func anHourOfOneDigit() throws {
        var field = try Field("19:00")
        try field.type("1")
        #expect(field.part == .hour, "a 1 could still become 10, 11 or 12")
        #expect(field.shown == "1:00 PM")
        try field.type(":30")
        #expect(field.part == .half)
        field.move(to: nil)
        #expect(field.written == ["13:30"])
    }

    @Test("an hour past 12 starts again from its second digit, and a minute past 59 does too")
    func impossibleDigits() throws {
        var hour = try Field("19:00")
        try hour.type("13")
        #expect(hour.shown == "3:00 PM")
        #expect(hour.part == .minute)

        var zeros = try Field("19:00")
        try zeros.type("00")
        #expect(zeros.shown == "0:00 PM")
        #expect(zeros.entry.isHalfTyped)
        try zeros.type("8")
        #expect(zeros.shown == "8:00 PM")

        var minute = try Field("19:00", in: .minute)
        try minute.type("75")
        #expect(minute.shown == "7:5 PM", "75 is no minute, so the 5 begins one")
        #expect(minute.part == .minute)
        try minute.type("9")
        #expect(minute.shown == "7:59 PM")
        #expect(minute.part == .half)
    }

    @Test("A and P set the half of the day and nothing else does, and either is no key of an hour or a minute")
    func theHalfOfTheDay() throws {
        var field = try Field("19:00", in: .half)
        field.press(.named(0))
        #expect(field.shown == "7:00 AM")
        field.press(.digit(5))
        #expect(field.shown == "7:00 AM")
        field.press(.up)
        #expect(field.shown == "7:00 PM")
        field.press(.up)
        #expect(field.shown == "7:00 AM")
        field.press(.down)
        #expect(field.shown == "7:00 PM")

        var hour = try Field("19:00")
        #expect(hour.entry.press(.named(0), in: .hour) == .out)
        #expect(hour.entry.press(.restOfName, in: .minute) == .out)
        #expect(hour.entry.press(.digit(5), in: .half) == .out, "a digit past the minute was swallowed in silence")
        #expect(hour.shown == "7:00 PM")
        try hour.type("9")
        #expect(hour.entry.press(.named(0), in: .minute) == .out)
        #expect(hour.shown == "9:00 PM")
    }

    @Test("the letters and marks of a time are keys, and no others are",
          arguments: [("a", .named(0)), ("P", .named(1)), ("m", .restOfName), (":", .separator),
                      (".", .separator), (" ", .separator)] as [(Character, DigitsKey)])
    func theKeysOfATime(character: Character, key: DigitsKey) {
        #expect(ClockTime.key(for: character) == key)
        #expect(ClockTime.key(for: "x") == nil)
        #expect(ClockTime.key(for: "/") == nil)
    }

    @Test("a date keeps the marks it had, and takes no colon or letter",
          arguments: [("/", true), (".", true), ("-", true), (":", false), (" ", false), ("a", false), ("p", false)] as [(Character, Bool)])
    func theKeysOfADate(character: Character, isAMark: Bool) {
        #expect(BusinessDate.key(for: character) == (isAMark ? .separator : nil))
    }

    @Test("a time not given shows the start it is offered, and only typing or stepping it writes one")
    func notGiven() throws {
        var opened = try Field(nil, startingFrom: "19:00")
        #expect(opened.shown == "7:00 PM")
        opened.press(.right, .right, .left, .next)
        opened.move(to: nil)
        #expect(opened.written.isEmpty, "opening the field wrote \(opened.written)")

        var typed = try Field(nil, startingFrom: "19:00")
        try typed.type("7:00p")
        typed.move(to: nil)
        #expect(typed.written == ["19:00"], "the very time it starts from, typed, was not written")

        var undone = try Field(nil, startingFrom: "19:00")
        undone.press(.digit(1), .delete)
        #expect(undone.shown == "7:00 PM")
        undone.move(to: nil)
        #expect(undone.written.isEmpty, "a digit typed and taken back wrote \(undone.written)")
    }

    @Test("the time on record, typed again or stepped back to, is not written again")
    func theSameTimeIsNotWritten() throws {
        var typed = try Field("19:00")
        try typed.type("7:00p")
        typed.move(to: nil)
        #expect(typed.written.isEmpty)

        var stepped = try Field("19:00")
        stepped.press(.up, .down)
        stepped.move(to: nil)
        #expect(stepped.written.isEmpty)
    }

    @Test("the time on record read again shows while nothing is being typed, and leaves a time being typed alone")
    func readAgain() throws {
        var idle = try Field("19:00")
        idle.move(to: nil)
        idle.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
        #expect(idle.shown == "8:15 PM")

        var typing = try Field("19:00")
        try typing.type("9:4")
        typing.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
        #expect(typing.shown == "9:4 PM")
        try typing.type("5")
        typing.move(to: nil)
        #expect(typing.written == ["21:45"])
    }

    @Test("a time written goes on showing until the time on record is read again, whether it was saved or refused")
    func writtenThenReadAgain() throws {
        var field = try Field("19:00")
        try field.type("9:30")
        field.move(to: nil)
        #expect(field.shown == "9:30 PM")
        #expect(field.written == ["21:30"])

        var saved = field
        saved.entry.read(recorded: try Self.time("21:30"), startsFrom: try Self.time("19:00"))
        #expect(saved.shown == "9:30 PM")
        saved.move(to: .hour)
        saved.press(.up)
        saved.move(to: nil)
        #expect(saved.written == ["21:30", "22:30"])

        var refused = field
        refused.entry.read(recorded: try Self.time("19:00"), startsFrom: try Self.time("19:00"))
        #expect(refused.shown == "7:00 PM")
    }

    @Test("a time read again with the keyboard in the field and nothing typed is what the next key changes")
    func readAgainUnderTheKeyboard() throws {
        var field = try Field("19:00")
        field.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
        #expect(field.shown == "8:15 PM")
        field.press(.up)
        field.move(to: nil)
        #expect(field.written == ["21:15"])
    }

    @Test("Backspace takes back the digits of a part, then steps back a part")
    func backspace() throws {
        var field = try Field("19:00", in: .minute)
        try field.type("4")
        field.press(.delete)
        #expect(field.shown == "7:00 PM")
        #expect(field.part == .minute)
        field.press(.delete)
        #expect(field.part == .hour)
    }

    @Test("Backspace on a digit typed after a whole time gives that time back, the start it was offered included",
          arguments: [("700p", "19:00", "7:00 PM"), ("930p", "21:30", "9:30 PM")])
    func backspaceKeepsTheTimeTypedBefore(line: String, comes: String, drawn: String) throws {
        for part in [TimeDigits.Part.hour, .minute] {
            var field = try Field(nil, startingFrom: "19:00")
            try field.type(line)
            field.move(to: part)
            field.press(.digit(1), .delete)
            #expect(field.shown == drawn)

            field.move(to: nil)

            #expect(field.written == [comes], "Backspace in the \(part.spoken) lost the time typed")
        }
    }

    @Test("a digit typed and taken back over an end time not given writes nothing, the digit it already showed included",
          arguments: [("13:00", "1:00 PM"), ("01:00", "1:00 AM"), ("19:00", "7:00 PM")])
    func aDigitTakenBackWritesNothing(offered: String, drawn: String) throws {
        for part in [TimeDigits.Part.hour, .minute] {
            var field = try Field(nil, startingFrom: offered, in: part)
            field.press(.digit(1), .delete)
            #expect(field.shown == drawn)

            field.move(to: nil)

            #expect(field.written.isEmpty, "1 typed and taken back in the \(part.spoken) wrote \(field.written)")
        }
    }

    @Test("a record read while digits are typed shows once they are taken back or put back, with the keyboard still in the field")
    func aRecordReadWhileTypingIsNotKeptBack() throws {
        var takenBack = try Field("19:00")
        takenBack.press(.digit(1))
        takenBack.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
        #expect(takenBack.shown == "1:00 PM")
        takenBack.press(.delete)
        #expect(takenBack.shown == "8:15 PM", "the digits were taken back and the field still reads the time before")

        for leaving in [DigitsKey.right, .separator] {
            var putBack = try Field("19:00", in: .minute)
            putBack.press(.digit(3))
            putBack.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
            putBack.press(leaving)
            #expect(putBack.shown == "8:15 PM", "\(leaving) put the digits back and the field still reads the time before")
        }

        var clicked = try Field("19:00", in: .minute)
        clicked.press(.digit(3))
        clicked.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
        clicked.move(to: .hour)
        #expect(clicked.shown == "8:15 PM")
        clicked.press(.up)
        clicked.move(to: nil)
        #expect(clicked.written == ["21:15"])
    }

    @Test("a record read while a whole time stands typed waits until the field is left")
    func aWholeTimeTypedOutlastsARecordRead() throws {
        var field = try Field("19:00")
        try field.type("9:30p")
        field.move(to: .hour)
        field.press(.digit(1))
        field.entry.read(recorded: try Self.time("20:15"), startsFrom: try Self.time("19:00"))
        field.press(.delete)
        #expect(field.shown == "9:30 PM")
        field.move(to: nil)
        #expect(field.written == ["21:30"])
    }

    // MARK: the design record's own cases

    private struct Cased {
        let hour: Int
        let minute: Int
        let isPM: Bool

        var drawn: String { String(format: "%d:%02d %@", hour, minute, isPM ? "PM" : "AM") }
    }

    private static func rows(of table: String, _ file: StaticString = #filePath) throws -> [String] {
        let url = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/design/rules/time-field.cases.js")
        let text = try String(contentsOf: url, encoding: .utf8)
        let open = try #require(text.range(of: "var \(table) = ["), "no \(table) in the design's cases")
        let close = try #require(text.range(of: "];", range: open.upperBound..<text.endIndex))
        return text[open.upperBound..<close.lowerBound].split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func cased(_ hour: Substring, _ minute: Substring, _ isPM: Substring) throws -> Cased {
        Cased(hour: try #require(Int(hour)), minute: try #require(Int(minute)), isPM: isPM == "true")
    }

    @Test("each minute the design record gives a time reads as that time")
    func theDesignsMinutes() throws {
        let rows = try Self.rows(of: "TIME_CASES_MINUTES")
        #expect(rows.count == 7)
        let shape = /\[\{h12:(\d+),\s*min:(\d+),\s*pm:(true|false)\},\s*(\d+),.*/
        for row in rows {
            let match = try #require(try shape.wholeMatch(in: row), "a case not read: \(row.prefix(30))")
            let minutes = try #require(Int(match.4))
            let time = try #require(ClockTime(hour: minutes / 60, minute: minutes % 60))
            #expect(try Field(Self.clock(time)).shown == Self.cased(match.1, match.2, match.3).drawn)
        }
    }

    @Test("each step the design record takes is the step the field takes, a part going round and never carrying into the next")
    func theDesignsSteps() throws {
        let rows = try Self.rows(of: "TIME_CASES_BUMP")
        #expect(rows.count == 6)
        let shape = /\[\{h12:(\d+),\s*min:(\d+),\s*pm:(true|false)\},\s*"(hour|min|mer)",\s*(-?1),\s*\{h12:(\d+),\s*min:(\d+),\s*pm:(true|false)\},.*/
        for row in rows {
            let match = try #require(try shape.wholeMatch(in: row), "a case not read: \(row.prefix(30))")
            let from = try Self.cased(match.1, match.2, match.3)
            let parts: [Substring: TimeDigits.Part] = ["hour": .hour, "min": .minute, "mer": .half]
            var field = try Field(nil, startingFrom: String(format: "%02d:%02d", from.hour % 12 + (from.isPM ? 12 : 0), from.minute),
                                  in: try #require(parts[match.4]))
            #expect(field.shown == from.drawn)
            field.press(match.5 == "1" ? .up : .down)
            #expect(field.shown == (try Self.cased(match.6, match.7, match.8)).drawn)
        }
    }
}
