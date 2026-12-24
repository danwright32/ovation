import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
final class TimesHandedOver {
    var start: [String] = []
    var end: [String] = []
    var pressed = 0
    var parts: [String: [TimeDigits.Part: CGRect]] = [:]

    static func clock(_ time: ClockTime) -> String {
        String(format: "%02d:%02d", time.minutesSinceMidnight / 60, time.minutesSinceMidnight % 60)
    }

    func startField(_ time: String?) throws -> TimeDigitsField {
        TimeDigitsField(spoken: "Start time for Autumn Evensong", time: time.flatMap { ClockTime($0) },
                        startsFrom: try #require(ClockTime("19:00")), reading: nil) { self.start.append(Self.clock($0)) }
    }

    func endField(_ time: String?) throws -> TimeDigitsField {
        TimeDigitsField(spoken: "End time for Autumn Evensong", time: time.flatMap { ClockTime($0) },
                        startsFrom: try #require(ClockTime("19:00")), reading: nil) { self.end.append(Self.clock($0)) }
    }

    func line(_ start: TimeDigitsField, _ end: TimeDigitsField) -> some View {
        HStack(spacing: 20) {
            start.onPreferenceChange(TimeDigitsField.PartsKey.self) { parts in
                MainActor.assumeIsolated { self.parts["start"] = parts }
            }
            end.onPreferenceChange(TimeDigitsField.PartsKey.self) { parts in
                MainActor.assumeIsolated { self.parts["end"] = parts }
            }
            Button("Review") { self.pressed += 1 }.buttonStyle(.plain)
        }
        .frame(width: 420, height: 120)
    }

    static let size = CGSize(width: 420, height: 120)
}

@MainActor @Observable
private final class Screen { var isOpen = true }

@MainActor @Observable
private final class Record {
    final class Reading {
        let time: ClockTime?
        init(_ time: ClockTime?) { self.time = time }
    }

    var reading = Reading(ClockTime("19:00"))
    var asked: [String] = []
    @ObservationIgnored var lastShown: Reading?

    func readAgain(_ time: ClockTime?) async -> Bool {
        let now = Reading(time)
        reading = now
        return await RealKey.eventually { lastShown === now }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TimeDigitsFieldTests {

    static func read(_ field: TimeDigitsField) async throws -> String {
        final class Seen { var text = "" }
        let seen = Seen()
        try await field.inspection.inspect { view in
            seen.text = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }.joined()
        }
        return seen.text
    }

    private static func field(_ field: TimeDigitsField, comesToRead wanted: String) async throws -> String {
        var last = ""
        _ = try await RealKey.eventually {
            last = try await read(field)
            return last == wanted
        }
        return last
    }

    private static func keyViews(in window: NSWindow) -> [DigitsKeys.KeyView] {
        func all(_ view: NSView) -> [DigitsKeys.KeyView] {
            (view as? DigitsKeys.KeyView).map { [$0] } ?? view.subviews.flatMap(all)
        }
        return (window.contentView.map(all) ?? [])
            .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    private static func type(_ line: String, in window: NSWindow) {
        let codes: [Character: UInt16] = ["0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "9": 25,
                                          ":": 41, "a": 0, "p": 35, "m": 46]
        for character in line {
            #expect(RealKey.press(keyCode: codes[character] ?? 0, characters: String(character), in: window)
                    == .firstResponder, "\(character) did not reach the field")
        }
    }

    @Test("each part of a time is announced by name with what it reads, in a field named for the shoot")
    func eachPartIsAnnounced() throws {
        let field = try TimesHandedOver().startField("19:00")

        let view = try field.inspect()
        let parts = try TimeDigits.Part.allCases.map { part in
            let drawn = try view.find(viewWithAccessibilityIdentifier: DigitsField<TimeDigits.Part>.partID(part))
            return "\(try drawn.accessibilityLabel().string()) \(try drawn.accessibilityValue().string())"
        }

        #expect(parts == ["Hour 7", "Minute 00", "AM or PM PM"])
        #expect(throws: Never.self) { try view.find(viewWithAccessibilityLabel: "Start time for Autumn Evensong") }
    }

    @Test("a screen reader stepping a part hands the new time over at once, since the keyboard is not there to leave")
    func aScreenReaderStepsAPart() async throws {
        let heard = TimesHandedOver()
        let field = try heard.startField("19:00")
        ViewHosting.host(view: field)
        defer { ViewHosting.expel() }

        try await field.inspection.inspect { view in
            try view.find(DigitsField<TimeDigits.Part>.self).actualView().adjust(.half, .up)
        }

        #expect(heard.start == ["07:00"])
    }

    @Test("a time typed is handed over once, by the Tab that leaves the field, and the next field takes the keyboard at its hour")
    func tabHandsTheTimeOver() async throws {
        let heard = TimesHandedOver()
        let start = try heard.startField("19:00"), end = try heard.endField("20:30")
        let window = RealClick.host(heard.line(start, end), size: TimesHandedOver.size)
        let views = Self.keyViews(in: window)
        try #require(views.count == 2)
        window.makeFirstResponder(views[0])

        Self.type("9:30pm", in: window)
        #expect(try await Self.field(start, comesToRead: " 9:30PM") == " 9:30PM")
        #expect(heard.start.isEmpty, "\(heard.start) was handed over with the keyboard still in the field")

        RealKey.press(keyCode: 48, characters: "\t", in: window)
        #expect(heard.start == ["21:30"])
        #expect(window.firstResponder === views[1], "Tab past AM or PM left the keyboard with \(String(describing: window.firstResponder))")

        Self.type("11:00", in: window)
        #expect(try await Self.field(end, comesToRead: "11:00PM") == "11:00PM")
        #expect(heard.end.isEmpty)
        window.makeFirstResponder(nil)
        #expect(heard.end == ["23:00"])
    }

    @Test("a time left half typed is put back and hands nothing over")
    func halfTypedHandsNothingOver() async throws {
        let heard = TimesHandedOver()
        let start = try heard.startField("19:00"), end = try heard.endField("20:30")
        let window = RealClick.host(heard.line(start, end), size: TimesHandedOver.size)
        let views = Self.keyViews(in: window)
        try #require(views.count == 2)
        window.makeFirstResponder(views[0])

        Self.type("11:3", in: window)
        #expect(try await Self.field(start, comesToRead: "11: 3PM") == "11: 3PM")
        window.makeFirstResponder(nil)

        #expect(try await Self.field(start, comesToRead: " 7:00PM") == " 7:00PM")
        #expect(heard.start.isEmpty)
    }

    @Test("Return hands the time over and leaves the keyboard where it was")
    func returnHandsTheTimeOver() async throws {
        let heard = TimesHandedOver()
        let start = try heard.startField("19:00"), end = try heard.endField("20:30")
        let window = RealClick.host(heard.line(start, end), size: TimesHandedOver.size)
        let views = Self.keyViews(in: window)
        try #require(views.count == 2)
        window.makeFirstResponder(views[0])

        Self.type("9:45", in: window)
        RealKey.press(keyCode: 36, characters: "\r", in: window)

        #expect(heard.start == ["21:45"])
        #expect(window.firstResponder === views[0])
    }

    @Test("a press outside the field leaves it, and one inside it does not")
    func aPressOutsideLeaves() throws {
        let heard = TimesHandedOver()
        let window = RealClick.host(heard.line(try heard.startField("19:00"), try heard.endField("20:30")),
                                    size: TimesHandedOver.size)
        let views = Self.keyViews(in: window)
        try #require(views.count == 2)
        window.makeFirstResponder(views[0])
        Self.type("9:15", in: window)
        func press(at point: NSPoint) throws {
            views[0].leaveOnAClickElsewhere(try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }

        let frame = views[0].convert(views[0].bounds, to: nil)
        try press(at: NSPoint(x: frame.maxX - 3, y: frame.midY))
        #expect(heard.start.isEmpty, "a press on the field's own arrows left it")
        #expect(window.firstResponder === views[0])

        try press(at: NSPoint(x: frame.maxX + 6, y: frame.midY))
        #expect(heard.start == ["21:15"])
        #expect(window.firstResponder !== views[0])
    }

    @Test("a screen closed with a time typed in full hands it over")
    func closingTheScreenHandsTheTimeOver() async throws {
        let heard = TimesHandedOver()
        struct Shown<Line: View>: View {
            let screen: Screen
            let line: Line
            var body: some View { if screen.isOpen { line } else { Color.clear } }
        }
        let screen = Screen()
        let line = heard.line(try heard.startField("19:00"), try heard.endField("20:30"))
        let window = RealClick.host(Shown(screen: screen, line: line), size: TimesHandedOver.size)
        let views = Self.keyViews(in: window)
        try #require(views.count == 2)
        window.makeFirstResponder(views[0])
        Self.type("9:15", in: window)

        screen.isOpen = false

        #expect(await RealKey.eventually { heard.start == ["21:15"] }, "closing handed over \(heard.start)")
    }

    @Test("a time not given shows the start it is offered, and reaching the field and leaving it hands nothing over")
    func notGivenHandsNothingOver() async throws {
        let heard = TimesHandedOver()
        let end = try heard.endField(nil)
        let window = RealClick.host(heard.line(try heard.startField("19:00"), end), size: TimesHandedOver.size)
        let views = Self.keyViews(in: window)
        try #require(views.count == 2)

        #expect(try await Self.read(end) == " 7:00PM")
        window.makeFirstResponder(views[1])
        RealKey.press(keyCode: 124, characters: "\u{F703}", in: window)
        window.makeFirstResponder(nil)
        #expect(heard.end.isEmpty)

        window.makeFirstResponder(views[1])
        Self.type("9:00", in: window)
        window.makeFirstResponder(nil)
        #expect(heard.end == ["21:00"])
    }

    private struct Kept: View {
        let record: Record
        var body: some View {
            TimeDigitsField(spoken: "Start time", time: record.reading.time, startsFrom: ClockTime("19:00")!,
                            reading: record.reading) { record.asked.append(TimesHandedOver.clock($0)) }
                .onChange(of: ObjectIdentifier(record.reading)) { record.lastShown = record.reading }
        }
    }

    @Test("a time handed over and saved is the time on record, so leaving the field again hands nothing over and a step starts from it")
    func aSavedTimeIsOnRecord() async throws {
        let record = Record()
        let window = RealClick.host(Kept(record: record), size: TimesHandedOver.size)
        let view = try #require(Self.keyViews(in: window).first)
        window.makeFirstResponder(view)
        Self.type("9:30", in: window)
        RealKey.press(keyCode: 36, characters: "\r", in: window)
        #expect(record.asked == ["21:30"])

        #expect(await record.readAgain(ClockTime("21:30")))
        window.makeFirstResponder(nil)
        #expect(record.asked == ["21:30"], "a time already saved was handed over again")

        window.makeFirstResponder(view)
        RealKey.press(keyCode: 126, characters: "\u{F700}", in: window)
        window.makeFirstResponder(nil)
        #expect(record.asked == ["21:30", "22:30"])
    }

    @Test("a time that was refused gives way to the time on record when the invoice is read again, and until then stays")
    func aRefusedTimeGivesWay() async throws {
        let record = Record()
        let window = RealClick.host(Kept(record: record), size: TimesHandedOver.size)
        let view = try #require(Self.keyViews(in: window).first)
        func stepUp() {
            window.makeFirstResponder(view)
            RealKey.press(keyCode: 126, characters: "\u{F700}", in: window)
            window.makeFirstResponder(nil)
        }
        window.makeFirstResponder(view)
        Self.type("9:30", in: window)
        window.makeFirstResponder(nil)
        stepUp()
        #expect(record.asked == ["21:30", "22:30"])

        #expect(await record.readAgain(ClockTime("19:00")))
        stepUp()

        #expect(record.asked == ["21:30", "22:30", "20:00"])
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TimeDigitsFieldClickTests {

    private static func click(_ frame: CGRect, along x: CGFloat, in window: NSWindow, down: CGFloat = 0) throws {
        try RealClick.click(at: NSPoint(x: x, y: window.frame.height - frame.midY - down), in: window)
    }

    @Test("a click on a part puts the keyboard there, and a click on another control hands the time over and presses that control")
    func aClickElsewhereHandsTheTimeOver() async throws {
        let heard = TimesHandedOver()
        let start = try heard.startField("19:00")
        let window = RealClick.host(heard.line(start, try heard.endField("20:30")), size: TimesHandedOver.size)
        let minute = try #require(heard.parts["start"]?[.minute])
        try Self.click(minute, along: minute.midX, in: window)
        RealKey.press(keyCode: 21, characters: "4", in: window)
        RealKey.press(keyCode: 23, characters: "5", in: window)
        #expect(heard.start.isEmpty)

        let half = try #require(heard.parts["end"]?[.half])
        try Self.click(half, along: half.maxX + 24 + 20 + 12, in: window)

        #expect(heard.start == ["19:45"], "\(RealClick.said)")
        #expect(heard.pressed == 1, "the control clicked was pressed \(heard.pressed) times. \(RealClick.said)")
    }

    @Test("the arrows step the hour until the keyboard is in another part, and hand nothing over until the field is left")
    func theArrowsStep() async throws {
        let heard = TimesHandedOver()
        let start = try heard.startField("19:00")
        let window = RealClick.host(heard.line(start, try heard.endField("20:30")), size: TimesHandedOver.size)
        let half = try #require(heard.parts["start"]?[.half])
        let arrows = half.maxX + 8 + 1 + 7

        try Self.click(half, along: arrows, in: window, down: -7)
        try Self.click(half, along: arrows, in: window, down: -7)
        #expect(heard.start.isEmpty, "\(heard.start) was handed over by an arrow")
        try Self.click(half, along: half.midX, in: window)
        try Self.click(half, along: arrows, in: window, down: 7)
        window.makeFirstResponder(nil)

        #expect(heard.start == ["09:00"], "\(RealClick.said)")
    }
}
