import AppKit
import SwiftUI
@testable import Ovation

struct WindowHoldBaseline: Sendable {

    enum Route: String, CaseIterable, Sendable {
        case sentBeforeClose = "sent before it closed"
        case sentAfterClose = "sent after it closed"
        case takenUnsent = "taken off the queue unsent"
    }

    enum Reading: Equatable, Sendable {
        case steady(Int, controls: Int)
        case unsteady([Int])
        case unread
    }

    struct Hold: Sendable {
        let count: Int
        let route: Route
        let wasKey: Bool
    }

    enum Judgment: Equatable, Sendable {
        case macOSAlone
        case above(Int)
        case notJudged(String)
    }

    static let fewestControls = 2

    let readings: [Route: Reading]
    let keyReadings: [Route: Reading]

    init(counts: [Route: [Int]], key: [Route: [Int]] = [:]) {
        readings = Self.read(counts)
        keyReadings = Self.read(key)
    }

    private static func read(_ counts: [Route: [Int]]) -> [Route: Reading] {
        Dictionary(uniqueKeysWithValues: Route.allCases.map { route in
            let read = (counts[route] ?? []).sorted()
            guard read.count >= Self.fewestControls, let least = read.first, least > 0 else { return (route, .unread) }
            return (route, least == read.last ? .steady(least, controls: read.count) : .unsteady(read))
        })
    }

    func reading(_ route: Route) -> Reading { readings[route] ?? .unread }

    func keyReading(_ route: Route) -> Reading { keyReadings[route] ?? .unread }

    var said: String {
        "Window hold baseline, window moved event \(Self.said(reading)). For a window that was key: \(Self.said(keyReading))."
    }

    private static func said(_ reading: (Route) -> Reading) -> String {
        Route.allCases.map { route in
            switch reading(route) {
            case .steady(let count, let controls): "\(route.rawValue): \(count) (\(controls) controls agree)"
            case .unsteady(let counts): "\(route.rawValue): unsteady (\(counts.map(String.init).joined(separator: ", ")))"
            case .unread: "\(route.rawValue): not measured"
            }
        }.joined(separator: "; ")
    }

    func judgment(of hold: Hold) -> Judgment {
        switch reading(hold.route) {
        case .steady(let baseline, _):
            if hold.wasKey, let why = whyKeyIsNotJudged(hold.route, against: baseline) { return .notJudged(why) }
            return hold.count > baseline ? .above(baseline) : .macOSAlone
        case .unsteady:
            return .notJudged("the baseline for a window moved event \(hold.route.rawValue) is unsteady")
        case .unread:
            return .notJudged("the baseline for a window moved event \(hold.route.rawValue) was not measured")
        }
    }

    private func whyKeyIsNotJudged(_ route: Route, against baseline: Int) -> String? {
        switch keyReading(route) {
        case .steady(baseline, _):
            nil
        case .steady:
            "it was key, and here macOS holds a window that was key a different number of times, so one hold more could not be told apart"
        case .unsteady:
            "it was key, and the baseline for a window that was key is unsteady"
        case .unread:
            "it was key, and the baseline for a window that was key was not measured"
        }
    }

    func said(of test: String, _ hold: Hold) -> String? {
        switch judgment(of: hold) {
        case .macOSAlone:
            nil
        case .above(let baseline):
            """
            Window held above the baseline, not failed: \(test) made a window still counted \(hold.count), \
            where macOS alone counts \(baseline) (window moved event \(hold.route.rawValue)).
            """
        case .notJudged(let reason):
            Self.notJudged(test, because: reason)
        }
    }

    func isAbove(_ hold: Hold) -> Bool {
        if case .above = judgment(of: hold) { true } else { false }
    }

    static func notJudged(_ test: String, because reason: String) -> String {
        "Window hold not judged: \(test) made a window macOS may hold, and \(reason)."
    }
}

extension WindowHoldBaseline {

    @MainActor
    static func ofThisRun() async -> WindowHoldBaseline { await measuredOnce.value }

    @MainActor
    private static let measuredOnce = Task.detached { await measuredAndSaid() }

    @MainActor
    private static func measuredAndSaid() async -> WindowHoldBaseline {
        let baseline = await measured()
        print(baseline.said)
        return baseline
    }

    @MainActor
    static func counts(in windows: NSHashTable<HostedWindow>) -> [ObjectIdentifier: Hold] {
        autoreleasepool {
            var read: [ObjectIdentifier: Hold] = [:]
            for window in windows.allObjects {
                guard let route = window.windowMovedRoute else { continue }
                read[ObjectIdentifier(window)] = Hold(count: CFGetRetainCount(window), route: route, wasKey: window.wasKey)
            }
            return read
        }
    }

    @MainActor
    static func letGoOfContent(in windows: NSHashTable<HostedWindow>) {
        autoreleasepool {
            for window in windows.allObjects where window.windowMovedRoute != nil { window.contentView = nil }
        }
    }

    @MainActor
    private static func measured() async -> WindowHoldBaseline {
        var counts: [Route: [Int]] = [:]
        var key: [Route: [Int]] = [:]
        for route in Route.allCases {
            let plain = await controls(sentOn: route, putUp: plainControls)
            let clicked = await controls(sentOn: route, putUp: clickControls)
            for hold in plain + clicked {
                if hold.wasKey {
                    key[hold.route, default: []].append(hold.count)
                } else {
                    counts[hold.route, default: []].append(hold.count)
                }
            }
        }
        return WindowHoldBaseline(counts: counts, key: key)
    }

    @MainActor
    private static func allMoved(_ windows: [HostedWindow]) -> Bool {
        windows.allSatisfy { $0.windowMovedRoute != nil }
    }

    @MainActor
    private static func wait(_ limit: Duration, until done: @MainActor () -> Bool) async {
        let end = ContinuousClock.now.advanced(by: limit)
        while !done() && ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @MainActor
    private static func plainControls(sentOn route: Route) async -> [HostedWindow] {
        let kept = autoreleasepool { [control(NSView()), control(shown()), control(shown())] }
        await bring(kept, to: route)
        return kept
    }

    @MainActor
    private static func clickControls(sentOn route: Route) async -> [HostedWindow] {
        var kept: [HostedWindow] = []
        for _ in 0..<3 {
            let window = autoreleasepool { clickControl(readyFirst: route != .sentAfterClose) }
            await bring([window], to: route)
            kept.append(window)
        }
        return kept
    }

    @MainActor
    private static func clickControl(readyFirst: Bool) -> HostedWindow {
        let size = CGSize(width: 160, height: 60)
        let window = RealClick.RecordingWindow(contentRect: NSRect(origin: .zero, size: size),
                                               styleMask: [.titled, .closable], backing: .buffered, defer: false)
        var conditions = RealClick.Conditions.current()
        if !readyFirst { conditions.notReady = { _ in nil } }
        _ = RealClick.host(Button("Press") {}, size: size, in: window, as: conditions)
        return window
    }

    @MainActor
    private static func bring(_ kept: [HostedWindow], to route: Route) async {
        switch route {
        case .sentBeforeClose:
            await wait(.seconds(3)) { allMoved(kept) }
        case .sentAfterClose:
            autoreleasepool { kept.forEach { $0.close() } }
            await wait(.seconds(3)) { allMoved(kept) }
        case .takenUnsent:
            takeTheirEvents(kept)
        }
        autoreleasepool { kept.forEach { $0.close() } }
    }

    @MainActor
    private static func takeTheirEvents(_ kept: [HostedWindow]) {
        autoreleasepool {
            let end = Date().addingTimeInterval(1)
            repeat {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                kept.forEach { $0.close() }
            } while !allMoved(kept) && Date() < end
        }
    }

    @MainActor
    private static func controls(sentOn route: Route,
                                 putUp: @MainActor (Route) async -> [HostedWindow]) async -> [Hold] {
        await HostedWindows.alongside("the window hold baseline") { scope in
            let kept = await putUp(route)
            scope.letGo()
            letGoOfContent(in: scope.made)
            var last: [ObjectIdentifier: Int] = [:]
            var since = ContinuousClock.now
            func settled() -> Bool { ContinuousClock.now - since >= .milliseconds(300) }
            await wait(.seconds(3)) {
                let now = Self.counts(in: scope.made).mapValues(\.count)
                if now != last { last = now; since = .now }
                return settled()
            }
            guard settled() else { return [] }
            let ownHold = 1
            return withExtendedLifetime(kept) {
                Self.counts(in: scope.made).values.map {
                    Hold(count: $0.count - ownHold, route: $0.route, wasKey: $0.wasKey)
                }
            }
        }
    }

    @MainActor
    private static func shown() -> NSView {
        NSHostingView(rootView: VStack {
            TextField("Field", text: .constant("text"))
            Button("Press") {}
        })
    }

    @MainActor
    private static func control(_ content: NSView) -> HostedWindow {
        let window = HostedWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 60), styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
        window.contentView = content
        return HostedWindows.offscreen(window)
    }
}
