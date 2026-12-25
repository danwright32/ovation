import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct LaunchDayDigitsTests {

    @MainActor @Observable
    final class Choice {
        var day: LaunchDay
        init(_ day: LaunchDay) { self.day = day }
    }

    private struct Pane {
        let choice: Choice
        let setting: LaunchCutoffSetting
        let view: LaunchDaySettingsView
        let window: NSWindow
        let keys: DigitsKeys.KeyView
    }

    private static func pane(on dayKey: String, _ throwaway: ThrowawayDefaults) throws -> Pane {
        let choice = Choice(try #require(LaunchDay(dayKey: dayKey)))
        let setting = LaunchCutoffSetting(defaults: throwaway.defaults)
        let today = try #require(BusinessCalendar.day(forKey: "2026-10-08"))
        let view = LaunchDaySettingsView(
            cutoff: .notConfirmed, chosen: Binding(get: { choice.day }, set: { choice.day = $0 }), outcome: nil,
            confirm: { LaunchDaySettingsPane(setting: setting, today: today).confirm(choice.day) })
        let window = RealClick.host(view, size: CGSize(width: SettingsView.minimumWidth, height: 360))
        func keys(_ view: NSView) -> DigitsKeys.KeyView? {
            (view as? DigitsKeys.KeyView) ?? view.subviews.lazy.compactMap(keys).first
        }
        return Pane(choice: choice, setting: setting, view: view, window: window,
                    keys: try #require(window.contentView.flatMap(keys), "the pane draws no digits field"))
    }

    private static func type(_ line: String, in pane: Pane) {
        let codes: [Character: UInt16] = ["0": 29, "1": 18, "2": 19, "3": 20, "7": 26, "/": 44]
        for character in line {
            RealKey.press(keyCode: codes[character] ?? 0, characters: String(character), in: pane.window)
        }
    }

    private static func texts(_ pane: Pane) async throws -> [String] {
        final class Seen { var texts: [String] = [] }
        let seen = Seen()
        try await pane.view.inspection.inspect { view in
            seen.texts = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        return seen.texts
    }

    private static func pressConfirm(_ pane: Pane) async throws {
        try await pane.view.inspection.inspect { view in
            try view.find(button: "Confirm \(pane.choice.day.written)").tap()
        }
    }

    @Test("a launch day typed is chosen and named on the button, and is recorded only when Confirm is pressed")
    func typedThenConfirmed() async throws {
        let throwaway = try ThrowawayDefaults()
        let pane = try Self.pane(on: "2026-10-08", throwaway)
        pane.window.makeFirstResponder(pane.keys)

        Self.type("1/31/2027", in: pane)
        #expect(pane.choice.day.dayKey == "2027-01-31")
        #expect(pane.setting.cutoff == .notConfirmed, "typing a day recorded \(pane.setting.cutoff)")
        #expect(try await RealKey.eventually { try await Self.texts(pane).contains("Confirm 31 Jan 2027") })
        pane.window.makeFirstResponder(nil)
        #expect(pane.setting.cutoff == .notConfirmed, "leaving the field recorded \(pane.setting.cutoff)")

        try await Self.pressConfirm(pane)
        #expect(pane.setting.cutoff == .confirmed(pane.choice.day))
    }

    @Test("Confirm pressed on a year half typed records nothing and puts the field back, and the next press records the day shown")
    func aHalfTypedDayIsNotConfirmed() async throws {
        let throwaway = try ThrowawayDefaults()
        let pane = try Self.pane(on: "2026-10-08", throwaway)
        pane.window.makeFirstResponder(pane.keys)
        Self.type("10/3/202", in: pane)
        #expect(try await RealKey.eventually { try await Self.texts(pane).contains(" 202") })

        try await Self.pressConfirm(pane)
        #expect(pane.setting.cutoff == .notConfirmed, "10/3/202 was confirmed as \(pane.setting.cutoff)")
        #expect(try await RealKey.eventually { try await Self.texts(pane).contains("2026") })

        try await Self.pressConfirm(pane)
        #expect(pane.setting.cutoff.confirmed?.dayKey == "2026-10-03")
    }

    @Test("the field reads the business day that is chosen and gives back the business day typed, on the days New York's clocks change too",
          arguments: [("2026-03-07", "03/07/2026", "2026-03-08"), ("2026-10-31", "10/31/2026", "2026-10-01"),
                      ("2026-11-01", "11/01/2026", "2026-11-02"), ("2026-12-31", "12/31/2026", "2026-12-01")])
    func theBusinessDay(dayKey: String, drawn: String, stepped: String) async throws {
        let throwaway = try ThrowawayDefaults()
        let pane = try Self.pane(on: dayKey, throwaway)
        #expect(try await Self.texts(pane).joined().contains(drawn))

        pane.window.makeFirstResponder(pane.keys)
        RealKey.press(keyCode: 124, characters: "\u{F703}", in: pane.window)
        RealKey.press(keyCode: 126, characters: "\u{F700}", in: pane.window)

        #expect(pane.choice.day.dayKey == stepped)
    }
}
