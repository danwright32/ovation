import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1043, ovation#1050, ovation#1056. A window a case put up is closed and
/// released however the case ends, a window a case leaves open any other way fails
/// that case by name, and so does a window it made that is still held once it ends,
/// unless AppKit queued that window its window moved event, when it is reported in
/// the run's output instead.
///
/// Each case runs a planted case through `HostedWindows.run`, the same scope
/// `.leavesNoWindow` gives every hosted case, so what the guard records is caught
/// here as a known issue rather than failing this suite, and a guard that records
/// nothing fails it.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct HostedWindowsTests {

    private struct Planted: Error {}

    private static func window() -> HostedWindow {
        HostedWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 40), styleMask: [.titled],
                 backing: .buffered, defer: false)
    }

    /// A window that says when it is closed, so a case can learn it was closed
    /// without holding it, which the guard would fail.
    private final class NotingWindow: HostedWindow {
        var onClose: () -> Void = {}
        override func close() {
            onClose()
            super.close()
        }
    }

    /// A window that says when AppKit's own event loop hands it an event, so a case
    /// can wait for that without holding the window.
    private final class WatchedWindow: HostedWindow {
        var onEvent: (NSEvent) -> Void = { _ in }
        override func sendEvent(_ event: NSEvent) {
            onEvent(event)
            super.sendEvent(event)
        }
    }

    private static func notingWindow(_ onClose: @escaping () -> Void) -> NotingWindow {
        let window = NotingWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 40), styleMask: [.titled],
                                  backing: .buffered, defer: false)
        window.onClose = onClose
        return window
    }

    @Test("a window a case put up is closed and released once the case ends")
    func aWindowPutUpIsClosed() async throws {
        var closed = false
        weak var hosted: NSWindow?
        try await HostedWindows.run("the planted case") {
            hosted = HostedWindows.offscreen(Self.notingWindow { closed = true })
            #expect(hosted?.isVisible == true, "the window was never put up, so its closing proves nothing")
        }
        #expect(closed, "the window was still open after its case ended")
        #expect(hosted == nil, "the window was still in memory after its case ended")
    }

    @Test("a window a case put up is closed and released when the case throws before closing it")
    func aWindowPutUpIsClosedWhenTheCaseThrows() async throws {
        var putUp = false
        var closed = false
        weak var hosted: NSWindow?
        await #expect(throws: Planted.self) {
            try await HostedWindows.run("the planted case") {
                hosted = HostedWindows.offscreen(Self.notingWindow { closed = true })
                putUp = hosted != nil
                throw Planted()
            }
        }
        #expect(putUp, "the planted case put nothing up")
        #expect(closed, "a case that threw left its window open")
        #expect(hosted == nil, "a case that threw left its window in memory")
    }

    @Test("a window a case leaves open fails that case, by name, and is taken off screen")
    func aWindowLeftOpenFailsTheCase() async throws {
        let left = Self.window()
        left.isReleasedWhenClosed = false
        left.title = "Planted"
        try await withKnownIssue("the planted case left a window open") {
            try await HostedWindows.run("the planted case") {
                left.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
                left.orderBack(nil)
            }
        } matching: { issue in
            let said = String(describing: issue)
            // Suites run in parallel, so the guard may name a case running beside this
            // one: "the planted case, or a case running beside it (...), left a window open".
            return said.contains("the planted case")
                && said.contains("left a window open")
                && said.contains("\"Planted\"")
        }
        #expect(!left.isVisible, "the guard named the window and left it on screen for the next case")
        left.close()
    }

    @Test("a window a case still holds once it has ended fails that case, by name")
    func aWindowStillHeldFailsTheCase() async throws {
        var kept: HostedWindow?
        try await withKnownIssue("the planted case kept its window after it ended") {
            // No wait: the window is held on purpose, so it is never released.
            try await HostedWindows.run("the planted case", releaseDeadline: .zero) {
                let window = HostedWindows.offscreen(Self.window())
                window.title = "Kept"
                kept = window
            }
        } matching: { issue in
            let said = String(describing: issue)
            return said.contains("the planted case")
                && said.contains("still holds a window")
                && said.contains("\"Kept\"")
                && said.contains("AppKit sent it no event of its own kind, and closing it took none off the queue")
        }
        #expect(kept?.isVisible == false, "the window the case kept was left open as well as held")
        kept = nil
    }

    @Test("a window macOS still holds after its window moved event is named in the run's output, without failing the case")
    func aWindowMacOSHoldsIsReportedNotFailed() async throws {
        var said: [String] = []
        var moved = false
        try await HostedWindows.run("the planted case", releaseDeadline: .zero, report: { said.append($0) }) {
            let window = WatchedWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 40), styleMask: [.titled],
                                       backing: .buffered, defer: false)
            window.onEvent = { event in
                if event.type == .appKitDefined && event.subtype == .windowMoved { moved = true }
            }
            _ = HostedWindows.offscreen(window)
            window.title = "Moved"
            // Waits for AppKit's own loop to hand the window its window moved event,
            // which is what leaves macOS holding it.
            let end = ContinuousClock.now.advanced(by: .seconds(5))
            while !moved && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            try #require(moved, "AppKit never handed the window off every display its window moved event")
        }
        let reports = said.filter { $0.hasPrefix("Held by macOS, not failed: ") }
        #expect(reports.count == 1, "expected one report of the window macOS holds, got \(said)")
        let line = reports.first ?? ""
        #expect(line.contains("the planted case") && line.contains("\"Moved\""),
                "the report names neither the case nor the window: \(line)")
        #expect(line.contains("Of AppKit's own kind of event, in order: ") && line.contains("window moved sent to it"),
                "the report does not name the events AppKit sent the window: \(line)")
    }

    @Test("a case whose only window left is one macOS holds ends once that is so, not at the release deadline")
    func aWindowMacOSHoldsDoesNotWaitOutTheDeadline() async throws {
        var said: [String] = []
        var moved = false
        let deadline: Duration = .seconds(30)
        let baseline = await WindowHoldBaseline.ofThisRun()
        var ended = ContinuousClock.now
        try await HostedWindows.run("the planted case", releaseDeadline: deadline, baseline: { baseline },
                                    report: { said.append($0) }) {
            let window = WatchedWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 40), styleMask: [.titled],
                                       backing: .buffered, defer: false)
            window.onEvent = { event in
                if event.type == .appKitDefined && event.subtype == .windowMoved { moved = true }
            }
            _ = HostedWindows.offscreen(window)
            let end = ContinuousClock.now.advanced(by: .seconds(5))
            while !moved && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            try #require(moved, "AppKit never handed the window off every display its window moved event")
            ended = ContinuousClock.now
        }
        let waited = ContinuousClock.now - ended
        let reports = said.filter { $0.hasPrefix("Held by macOS, not failed: ") }
        #expect(reports.count == 1, "expected one report of the window macOS holds, got \(said)")
        #expect(waited < deadline / 2, "the case waited \(waited) for a window macOS holds, which is never released")
    }

    @Test("a window whose window moved event its close took off the queue unsent, and which is still alive, is named as one macOS holds, without failing the case")
    func aWindowWhoseMovedEventWasTakenOffIsReportedNotFailed() async throws {
        var said: [String] = []
        var stillAlive: HostedWindow?
        try await HostedWindows.run("the planted case", releaseDeadline: .zero, report: { said.append($0) }) {
            let window = HostedWindows.offscreen(Self.window())
            window.title = "Taken"
            stillAlive = window
            let moved = try #require(NSEvent.otherEvent(
                with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                subtype: NSEvent.EventSubtype.windowMoved.rawValue, data1: 0, data2: 0))
            NSApp.postEvent(moved, atStart: false)
        }
        let reports = said.filter { $0.hasPrefix("Held by macOS, not failed: ") }
        #expect(reports.count == 1, "expected one report of the window macOS holds, got \(said)")
        let line = reports.first ?? ""
        #expect(line.hasPrefix("Held by macOS, not failed: the planted case") && line.contains("\"Taken\""),
                "the report names neither the case nor the window: \(line)")
        #expect(line.contains("in order: closed, then window moved taken off the queue unsent"),
                "the report does not say the window moved event was taken off after the close: \(line)")
        #expect(stillAlive?.isVisible == false, "the window was left open as well as alive")
        stillAlive = nil
    }

    @Test("a window showing a PDF page is released without PDFKit drawing the page through a value that is not a number")
    func aPageWindowIsReleasedCleanly() async throws {
        let picture = FileManager.default.temporaryDirectory.appending(path: "hosted-windows-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: picture) }
        let said = try await StandardError.during {
            for samples in [[ReviewSample.ordinary, .ordinary, .pastDue, .dueSoon, .genuineOverride, .nowhereToSend],
                            [.ordinary]] {
                try await HostedWindows.run("the planted case") {
                    for (index, sample) in samples.enumerated() {
                        let presenter = try ReviewSampleWorld.presenter(for: sample)
                        let page = InvoicePage()
                        try presenter.show(on: page)
                        if index == 1 { try presenter.openPage() }
                        let shot = try OffscreenShot.capture(
                            ReviewOverWindow(presenter: presenter, page: page, close: {}),
                            size: index == 1 ? CGSize(width: 1680, height: 1050) : CGSize(width: 1352, height: 878),
                            scheme: .light, to: picture)
                        try #require(!shot.substitutedPages.isEmpty || sample == .nowhereToSend,
                                     "the sheet showed no page, so its release proves nothing")
                    }
                }
            }
        }
        #expect(!said.contains("invalid numeric value"), "CoreGraphics was handed a value that is not a number: \(said)")
    }

    private final class Keeper { var window: NSWindow? }

    private static func expectNamedOnce(_ test: String, in said: [String]) {
        let above = said.filter { $0.hasPrefix("Window held above the baseline, not failed: \(test) ") }
        #expect(above.count == 1, "expected one line naming the kept window, got \(said)")
        let numbers = (above.first ?? "").split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        #expect(numbers.count == 2 && numbers.first == numbers.last.map { $0 + 1 },
                "the line does not give a count one above its baseline: \(above)")
    }

    private enum Verdict: Equatable { case judged, excused(String), wrong(String) }

    private struct PlantedWindow {
        let route: WindowHoldBaseline.Route
        let wasKey: Bool
        var released = false
    }

    private static func verdict(_ said: [String], _ baseline: WindowHoldBaseline, _ route: WindowHoldBaseline.Route,
                                wasKey: Bool = false, released: Bool = false) -> Verdict {
        let notJudged = said.contains { $0.hasPrefix("Window hold not judged: ") }
        let named = said.contains { $0.hasPrefix("Window held above the baseline") }
        let held = said.contains { $0.hasPrefix("Held by macOS, not failed: ") }
        var steady = false
        if case .steady = baseline.reading(route) { steady = true }
        if released, route == .takenUnsent, !notJudged, !named, !(held && steady) {
            return .excused("macOS released the window it let go of, so there was nothing to judge")
        }
        let its = "the baseline for a window moved event \(route.rawValue)"
        let why: String
        switch (baseline.reading(route), baseline.keyReading(route)) {
        case (.unsteady, _): why = "\(its) is unsteady"
        case (.unread, _): why = "\(its) was not measured"
        case (.steady(let alone, _), .steady(let key, _)) where wasKey && key != alone:
            why = "it was key, and a window that was key counts \(key) here where any other counts \(alone)"
        case (.steady, .unsteady) where wasKey: why = "it was key, and the baseline for a window that was key is unsteady"
        case (.steady, .unread) where wasKey: why = "it was key, and the baseline for a window that was key was not measured"
        case (.steady, _): return notJudged ? .wrong("not judged, though \(its) is steady") : .judged
        }
        return notJudged ? .excused(why) : .wrong("passed over, though \(why)")
    }

    private static func wasJudged(_ test: String, _ said: [String], _ planted: PlantedWindow) async -> Bool {
        switch verdict(said, await WindowHoldBaseline.ofThisRun(), planted.route,
                       wasKey: planted.wasKey, released: planted.released) {
        case .judged:
            return true
        case .excused(let why):
            print("NOT MEASURED: whether \(test) is judged rightly, because \(why).")
            return false
        case .wrong(let why):
            Issue.record("\(test) was \(why): \(said)")
            return false
        }
    }

    private static func expectHeldByMacOS(_ test: String, in said: [String]) {
        #expect(said.contains { $0.hasPrefix("Held by macOS, not failed: \(test) ") },
                "macOS did not hold the window \(test) let go of, so nothing was judged: \(said)")
    }

    private static func putUpUntilItsEventIsTaken(_ window: HostedWindow) throws {
        let end = Date().addingTimeInterval(2)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            window.close()
        } while !window.hadWindowMovedEvent && Date() < end
        try #require(window.windowMovedRoute == .takenUnsent, "the window did not have its event taken off the queue")
    }

    @discardableResult
    private static func plantedCameraCase(keepingIn keeper: Keeper?, baseline: WindowHoldBaseline,
                                          saying say: @escaping (String) -> Void) async throws -> PlantedWindow {
        weak var hosted: HostedWindow?
        var wasKey = false
        try await HostedWindows.run("the planted camera case", baseline: { baseline }, report: say) {
            try autoreleasepool {
                let window = HostedWindows.offscreen(Self.window())
                window.contentView = NSHostingView(rootView: Text("Page"))
                hosted = window
                keeper?.window = window
                try putUpUntilItsEventIsTaken(window)
                wasKey = window.wasKey
            }
        }
        return PlantedWindow(route: .takenUnsent, wasKey: wasKey, released: hosted == nil)
    }

    private static func plantedClickCase(keepingIn keeper: Keeper?, saying say: @escaping (String) -> Void)
        async throws -> PlantedWindow {
        var planted: PlantedWindow?
        try await HostedWindows.run("the planted click case", report: say) {
            weak var hosted: HostedWindow?
            autoreleasepool {
                let window = RealClick.host(Button("Press") {}, size: CGSize(width: 160, height: 60))
                hosted = window as? HostedWindow
                keeper?.window = window
            }
            let end = ContinuousClock.now.advanced(by: .seconds(5))
            while hosted?.hadWindowMovedEvent == false && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(hosted?.hadWindowMovedEvent == true, "AppKit never handed the window its window moved event")
            planted = hosted.flatMap { window in
                window.windowMovedRoute.map { PlantedWindow(route: $0, wasKey: window.wasKey) }
            }
        }
        return try #require(planted)
    }

    @Test("a click case that keeps a window macOS holds too is named with its count and the baseline, without failing")
    func aClickCaseKeepingItsWindowIsNamed() async throws {
        var said: [String] = []
        let keeper = Keeper()
        let planted = try await Self.plantedClickCase(keepingIn: keeper) { said.append($0) }
        guard await Self.wasJudged("the planted click case", said, planted) else { return }
        Self.expectNamedOnce("the planted click case", in: said)
        #expect(keeper.window?.isVisible == false, "the kept window was left open")
        keeper.window = nil
    }

    @Test("a click case that lets its window go is not named above the baseline")
    func aClickCaseLettingItsWindowGoIsNotNamed() async throws {
        var said: [String] = []
        let planted = try await Self.plantedClickCase(keepingIn: nil) { said.append($0) }
        Self.expectHeldByMacOS("the planted click case", in: said)
        guard await Self.wasJudged("the planted click case", said, planted) else { return }
        #expect(!said.contains { $0.contains("above the baseline") }, "a window only macOS holds was named: \(said)")
    }

    @Test("a camera case whose window had its event taken off the queue is named when it keeps the window, and not when it lets go")
    func aCameraCaseIsJudgedByItsOwnBaseline() async throws {
        let baseline = await WindowHoldBaseline.ofThisRun()
        var kept: [String] = []
        var letGo: [String] = []
        let keeper = Keeper()
        var keptWindow = try await Self.plantedCameraCase(keepingIn: keeper, baseline: baseline) { kept.append($0) }
        keptWindow.released = false
        let letGoOf = try await Self.plantedCameraCase(keepingIn: nil, baseline: baseline) { letGo.append($0) }
        keeper.window = nil
        if !letGoOf.released { Self.expectHeldByMacOS("the planted camera case", in: letGo) }
        if await Self.wasJudged("the planted camera case", letGo, letGoOf) {
            #expect(!letGo.contains { $0.contains("above the baseline") }, "a window the case let go of was named: \(letGo)")
        }
        guard await Self.wasJudged("the planted camera case", kept, keptWindow) else { return }
        Self.expectNamedOnce("the planted camera case", in: kept)
    }

    @Test("a case that closes its window before the window moved event comes is named when it keeps the window, and not when it lets go")
    func aCaseClosingItsWindowEarlyIsJudgedByItsOwnBaseline() async throws {
        for keeping in [true, false] {
            var said: [String] = []
            let keeper = Keeper()
            var planted: PlantedWindow?
            try await HostedWindows.run("the planted early case", report: { said.append($0) }) {
                weak var hosted: HostedWindow?
                autoreleasepool {
                    let window = HostedWindows.offscreen(Self.window())
                    window.contentView = NSHostingView(rootView: Text("Page"))
                    hosted = window
                    if keeping { keeper.window = window }
                    window.close()
                }
                let end = ContinuousClock.now.advanced(by: .seconds(5))
                while hosted?.windowMovedRoute == nil && ContinuousClock.now < end {
                    try await Task.sleep(for: .milliseconds(10))
                }
                planted = hosted.flatMap { window in
                    window.windowMovedRoute.map { PlantedWindow(route: $0, wasKey: window.wasKey) }
                }
            }
            keeper.window = nil
            let taken = try #require(planted, "AppKit never queued the closed window its window moved event")
            if !keeping { Self.expectHeldByMacOS("the planted early case", in: said) }
            guard await Self.wasJudged("the planted early case", said, taken) else { continue }
            if keeping {
                Self.expectNamedOnce("the planted early case", in: said)
            } else {
                #expect(!said.contains { $0.contains("above the baseline") }, "a window the case let go of was named: \(said)")
            }
        }
    }

    @Test("a window whose baseline is unsteady or was not measured is said as not judged, never passed over", arguments: [
        ([5, 5, 6], "is unsteady"), ([5], "was not measured"), ([0, 0], "was not measured"), ([], "was not measured"),
    ])
    func aWindowWithNoSteadyBaselineIsNotJudged(counts: [Int], why: String) async throws {
        var said: [String] = []
        let keeper = Keeper()
        let baseline = WindowHoldBaseline(counts: [.takenUnsent: counts])
        try await Self.plantedCameraCase(keepingIn: keeper, baseline: baseline) { said.append($0) }
        keeper.window = nil
        let unjudged = said.filter { $0.hasPrefix("Window hold not judged: the planted camera case ") && $0.contains(why) }
        #expect(unjudged.count == 1, "controls that read \(counts) should say the baseline \(why), got \(said)")
    }

    @Test("a planted case is excused from its checks only by its own window's baseline, never by another's")
    func onlyItsOwnBaselineExcusesACase() {
        let line = WindowHoldBaseline.notJudged("the planted case", because: "planted")
        let own = WindowHoldBaseline(counts: [.takenUnsent: [5, 5], .sentAfterClose: [3, 4], .sentBeforeClose: [6, 6]])
        #expect(Self.verdict([line], own, .takenUnsent)
                == .wrong("not judged, though the baseline for a window moved event taken off the queue unsent is steady"))
        #expect(Self.verdict([], own, .takenUnsent) == .judged)
        #expect(Self.verdict([line], own, .sentAfterClose)
                == .excused("the baseline for a window moved event sent after it closed is unsteady"))
        #expect(Self.verdict([], own, .sentAfterClose)
                == .wrong("passed over, though the baseline for a window moved event sent after it closed is unsteady"))
        #expect(Self.verdict([line], WindowHoldBaseline(counts: [:]), .sentAfterClose)
                == .excused("the baseline for a window moved event sent after it closed was not measured"))
    }

    @Test("a planted window that was key is excused only where the key controls do not read as the others do")
    func onlyADifferentKeyBaselineExcusesAKeyWindow() {
        let line = WindowHoldBaseline.notJudged("the planted case", because: "planted")
        let same = WindowHoldBaseline(counts: Self.onThisMac, key: Self.onThisMac)
        let more = WindowHoldBaseline(counts: Self.onTheRunner, key: [.sentBeforeClose: [41, 41, 41]])
        let steady = Verdict.wrong("not judged, though the baseline for a window moved event sent before it closed is steady")
        #expect(Self.verdict([], same, .sentBeforeClose, wasKey: true) == .judged)
        #expect(Self.verdict([line], same, .sentBeforeClose, wasKey: true) == steady)
        #expect(Self.verdict([line], more, .sentBeforeClose, wasKey: false) == steady)
        let why = "it was key, and a window that was key counts 41 here where any other counts 8"
        #expect(Self.verdict([line], more, .sentBeforeClose, wasKey: true) == .excused(why))
        #expect(Self.verdict([], more, .sentBeforeClose, wasKey: true) == .wrong("passed over, though \(why)"))
        #expect(Self.verdict([line], more, .takenUnsent, wasKey: true)
                == .excused("it was key, and the baseline for a window that was key was not measured"))
    }

    private static let onThisMac: [WindowHoldBaseline.Route: [Int]] = [
        .sentBeforeClose: [9, 9, 9], .sentAfterClose: [7, 7, 7], .takenUnsent: [6, 6, 6],
    ]

    private static let onTheRunner: [WindowHoldBaseline.Route: [Int]] = [
        .sentBeforeClose: [8, 8, 8], .sentAfterClose: [6, 6, 6], .takenUnsent: [5, 5, 5],
    ]

    private static func expectJudged(_ baseline: WindowHoldBaseline, _ route: WindowHoldBaseline.Route, wasKey: Bool,
                                     above alone: Int) {
        for count in [alone, alone + 1, 41] {
            let said = baseline.judgment(of: .init(count: count, route: route, wasKey: wasKey))
            #expect(said == (count > alone ? .above(alone) : .macOSAlone), "\(route), key \(wasKey), counted \(count): \(said)")
        }
    }

    private static func expectNotJudgedForKey(_ baseline: WindowHoldBaseline, _ route: WindowHoldBaseline.Route,
                                              above alone: Int) {
        for count in [alone, alone + 1, 29, 30, 41, 42, 58] {
            let said = baseline.judgment(of: .init(count: count, route: route, wasKey: true))
            guard case .notJudged(let why) = said else {
                Issue.record("a window that was key and counted \(count), \(route), was judged \(said)")
                continue
            }
            #expect(why.hasPrefix("it was key, "), "the reason does not say the window was key: \(why)")
        }
    }

    @Test("on GitHub's machine a window that was key is not judged, whatever it counts, and any other window is", arguments: [
        [WindowHoldBaseline.Route.sentBeforeClose: [41, 41, 41], .sentAfterClose: [38, 38, 38], .takenUnsent: [37, 37, 37]],
        [.sentBeforeClose: [29, 41, 41], .sentAfterClose: [26, 38, 38], .takenUnsent: [25, 37, 37]],
        [:],
    ])
    func onTheRunnerAKeyWindowIsNotJudged(key: [WindowHoldBaseline.Route: [Int]]) {
        let baseline = WindowHoldBaseline(counts: Self.onTheRunner, key: key)
        for (route, alone) in [(WindowHoldBaseline.Route.sentBeforeClose, 8), (.sentAfterClose, 6), (.takenUnsent, 5)] {
            Self.expectJudged(baseline, route, wasKey: false, above: alone)
            Self.expectNotJudgedForKey(baseline, route, above: alone)
        }
    }

    @Test("on this Mac a window that was key is judged where the key controls read the same as the others, and not where there were none")
    func onThisMacAKeyWindowIsJudgedWhereKeyAddsNothing() {
        let same = WindowHoldBaseline(counts: Self.onThisMac, key: Self.onThisMac)
        let none = WindowHoldBaseline(counts: Self.onThisMac)
        for (route, alone) in [(WindowHoldBaseline.Route.sentBeforeClose, 9), (.sentAfterClose, 7), (.takenUnsent, 6)] {
            Self.expectJudged(same, route, wasKey: true, above: alone)
            Self.expectJudged(none, route, wasKey: false, above: alone)
            Self.expectNotJudgedForKey(none, route, above: alone)
        }
    }

    @Test("a window that was key is said as not judged, with the reason, on a machine where key adds holds")
    func aWindowThatWasKeyIsSaidAsNotJudged() async throws {
        var said: [String] = []
        let baseline = WindowHoldBaseline(counts: Self.onTheRunner, key: [.takenUnsent: [37, 37, 37]])
        try await HostedWindows.run("the planted key case", baseline: { baseline }, report: { said.append($0) }) {
            try autoreleasepool {
                let window = HostedWindows.offscreen(Self.window())
                window.contentView = NSHostingView(rootView: Text("Page"))
                window.becomeKey()
                try Self.putUpUntilItsEventIsTaken(window)
            }
        }
        guard said.contains(where: { $0.hasPrefix("Held by macOS, not failed: the planted key case ") }) else {
            print("NOT MEASURED: whether the planted key case is said as not judged, because macOS released its window.")
            return
        }
        #expect(said.filter { $0.hasPrefix("Window hold not judged: the planted key case made a window macOS may hold, and it was key, ") }
            .count == 1, "a window that was key was not said as not judged: \(said)")
        #expect(!said.contains { $0.contains("above the baseline") }, "a window that was key was named: \(said)")
    }

    @Test("a window macOS released after its event was taken off the queue leaves nothing to judge, and fails nothing")
    func aReleasedWindowLeavesNothingToJudge() {
        let held = "Held by macOS, not failed: the planted case made a window"
        let line = WindowHoldBaseline.notJudged("the planted case", because: "planted")
        let none = WindowHoldBaseline(counts: [.takenUnsent: [0, 0, 0]])
        let steady = WindowHoldBaseline(counts: [.takenUnsent: [5, 5, 5]])
        let nothing = Verdict.excused("macOS released the window it let go of, so there was nothing to judge")
        #expect(Self.verdict([], none, .takenUnsent, released: true) == nothing)
        #expect(Self.verdict([], steady, .takenUnsent, released: true) == nothing)
        #expect(Self.verdict([held], none, .takenUnsent, released: true) == nothing)
        #expect(Self.verdict([held], steady, .takenUnsent, released: true) == .judged)
        #expect(Self.verdict([held, line], none, .takenUnsent, released: true)
                == .excused("the baseline for a window moved event taken off the queue unsent was not measured"))
        #expect(Self.verdict([held], none, .takenUnsent)
                == .wrong("passed over, though the baseline for a window moved event taken off the queue unsent was not measured"))
        #expect(Self.verdict([], none, .sentAfterClose, released: true)
                == .wrong("passed over, though the baseline for a window moved event sent after it closed was not measured"))
    }

    @Test("the baseline line gives each reading with how many controls agreed, and says an unsteady or missing one as such")
    func theBaselineLineSaysHowManyControlsAgreed() {
        let baseline = WindowHoldBaseline(counts: [.sentBeforeClose: [5, 5, 5], .sentAfterClose: [4, 3, 3]],
                                          key: [.sentBeforeClose: [29, 29, 41], .takenUnsent: [25, 25]])
        #expect(baseline.said == """
            Window hold baseline, window moved event sent before it closed: 5 (3 controls agree); \
            sent after it closed: unsteady (3, 3, 4); taken off the queue unsent: not measured. \
            For a window that was key: sent before it closed: unsteady (29, 29, 41); \
            sent after it closed: not measured; taken off the queue unsent: 25 (2 controls agree).
            """)
    }

    /// The window shapes the hosted cases put up: the plain titled one, the camera's,
    /// the main window's own style, and the click harness's, which is made key.
    private static func shapes() -> [(name: String, window: HostedWindow, key: Bool)] {
        let rect = NSRect(x: 0, y: 0, width: 120, height: 72)
        func made(_ style: NSWindow.StyleMask) -> HostedWindow {
            HostedWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
        }
        return [
            ("titled", made([.titled]), false),
            ("titled, closable", made([.titled, .closable]), false),
            ("main window style", made([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]), false),
            ("made key, as a click's window is", made([.titled, .closable]), true),
        ]
    }

    /// ovation#1051. Read after the window has been ordered, made key where a click's
    /// window is, laid out, drawn and given a pass of the run loop, because AppKit
    /// pulls a titled window back onto a display as it is ordered in and moved.
    @Test("a window put up for a case lies outside every display")
    func aWindowPutUpLiesOutsideEveryDisplay() throws {
        let screens = NSScreen.screens.map(\.frame)
        try #require(!screens.isEmpty, "this Mac reports no display, so a window off every display is not measured")
        for shape in Self.shapes() {
            let window = HostedWindows.offscreen(shape.window)
            if shape.key { window.makeKey() }
            window.layoutIfNeeded()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            #expect(window.isVisible, "the \(shape.name) window was never put up, so where it lies proves nothing")
            let on = screens.filter { $0.intersects(window.frame) }
            #expect(on.isEmpty, """
                the \(shape.name) window lies at \(NSStringFromRect(window.frame)), on the display at \
                \(on.map(NSStringFromRect).joined(separator: ", "))
                """)
            // The window server's own record of where the window is, so the frame
            // AppKit reports is not the only witness to where it was put (L58).
            let served = try #require(Self.serverBounds(of: window),
                                      "the window server has no record of the \(shape.name) window")
            let shown = Self.displayBounds().filter { $0.intersects(served) }
            #expect(shown.isEmpty, """
                the window server shows the \(shape.name) window at \(NSStringFromRect(served)), on the display at \
                \(shown.map(NSStringFromRect).joined(separator: ", "))
                """)
            window.close()
        }
    }

    /// Where the window server has `window`, in its own top left origin space.
    private static func serverBounds(of window: NSWindow) -> CGRect? {
        let found = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber))
            as? [[String: Any]]
        guard let bounds = found?.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }

    /// Every active display's bounds, in the window server's space.
    private static func displayBounds() -> [CGRect] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &displays, &count)
        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }

    @Test("a window open before a case started is not that case's")
    func aWindowOpenBeforeIsNotTheCases() async throws {
        let earlier = HostedWindows.offscreen(Self.window())
        try await HostedWindows.run("the planted case") {}
        #expect(earlier.isVisible, "the guard closed a window the case never opened")
    }

    /// The test host launches the app, and its main window can first come up while
    /// a case is running. It is the app's, not the case's: the case is not failed
    /// for it, and it is left where it is, or the next look for it finds nothing.
    @Test("the app's main window coming up during a case is not that case's, and stays up")
    func theAppsMainWindowIsNotTheCases() async throws {
        let main = try #require(HostedWindows.appMainWindow(),
                                "the app's main window never appeared in the test host")
        main.orderOut(nil)
        defer { if !main.isVisible { main.orderBack(nil) } }
        try await HostedWindows.run("the planted case") { main.orderBack(nil) }
        #expect(main.isVisible, "the guard took the app's main window off screen")
    }

    /// The inspection library makes its window the first time any case inspects a
    /// view and keeps it for the run, so the case that happens to be first must not
    /// be failed for it. Its controller's type is private to the library, which a
    /// match on the plain type name missed.
    @Test("the window the view inspection library keeps is recognized, so no case is failed for it")
    func theInspectionWindowIsRecognized() {
        ViewHosting.host(view: Text("inspected"))
        defer { ViewHosting.expel() }
        #expect(NSApp.windows.contains(where: HostedWindows.isInspectionWindow),
                "no window was recognized as the inspection library's")
    }
}

@MainActor
private enum StandardError {
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var saved: Int32

        init(saved: Int32) { self.saved = saved }

        func append(_ more: Data) {
            lock.withLock {
                data.append(more)
                guard saved >= 0 else { return }
                _ = more.withUnsafeBytes { write(saved, $0.baseAddress, more.count) }
            }
        }

        func finish() -> String {
            lock.withLock {
                if saved >= 0 { close(saved) }
                saved = -1
                return String(decoding: data, as: UTF8.self)
            }
        }
    }

    static func during(_ body: () async throws -> Void) async throws -> String {
        let pipe = Pipe()
        let saved = dup(STDERR_FILENO)
        let collected = Collected(saved: dup(saved))
        fflush(stderr)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        pipe.fileHandleForReading.readabilityHandler = { collected.append($0.availableData) }
        var failure: (any Error)?
        do { try await body() } catch { failure = error }
        fflush(stderr)
        dup2(saved, STDERR_FILENO)
        close(saved)
        try? pipe.fileHandleForWriting.close()
        pipe.fileHandleForReading.readabilityHandler = nil
        collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
        let text = collected.finish()
        if let failure { throw failure }
        return text
    }
}
