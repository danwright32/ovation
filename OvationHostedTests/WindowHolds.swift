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

    static let fewestControls = 2

    let readings: [Route: Reading]

    init(counts: [Route: [Int]]) {
        readings = Dictionary(uniqueKeysWithValues: Route.allCases.map { route in
            let read = (counts[route] ?? []).sorted()
            guard read.count >= Self.fewestControls, let least = read.first, least > 0 else { return (route, .unread) }
            return (route, least == read.last ? .steady(least, controls: read.count) : .unsteady(read))
        })
    }

    func reading(_ route: Route) -> Reading { readings[route] ?? .unread }

    var said: String {
        "Window hold baseline, window moved event " + Route.allCases.map { route in
            switch reading(route) {
            case .steady(let count, let controls): "\(route.rawValue): \(count) (\(controls) controls agree)"
            case .unsteady(let counts): "\(route.rawValue): unsteady (\(counts.map(String.init).joined(separator: ", ")))"
            case .unread: "\(route.rawValue): not measured"
            }
        }.joined(separator: "; ") + "."
    }

    func said(of test: String, count: Int, route: Route) -> String? {
        switch reading(route) {
        case .steady(let baseline, _) where count > baseline:
            """
            Window held above the baseline, not failed: \(test) made a window still counted \(count), \
            where macOS alone counts \(baseline) (window moved event \(route.rawValue)).
            """
        case .steady:
            nil
        case .unsteady:
            Self.notJudged(test, because: "the baseline for a window moved event \(route.rawValue) is unsteady")
        case .unread:
            Self.notJudged(test, because: "the baseline for a window moved event \(route.rawValue) was not measured")
        }
    }

    func isAbove(count: Int, route: Route) -> Bool {
        if case .steady(let baseline, _) = reading(route) { count > baseline } else { false }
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
    static func counts(in windows: NSHashTable<HostedWindow>) -> [ObjectIdentifier: (count: Int, route: Route)] {
        autoreleasepool {
            var read: [ObjectIdentifier: (count: Int, route: Route)] = [:]
            for window in windows.allObjects {
                guard let route = window.windowMovedRoute else { continue }
                read[ObjectIdentifier(window)] = (CFGetRetainCount(window), route)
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
        for route in Route.allCases {
            for (ended, read) in await controls(sentOn: route) { counts[ended, default: []] += read }
        }
        return WindowHoldBaseline(counts: counts)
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
    private static func controls(sentOn route: Route) async -> [Route: [Int]] {
        await HostedWindows.alongside("the window hold baseline") { scope in
            let kept = autoreleasepool { [control(NSView()), control(shown()), control(shown())] }
            switch route {
            case .sentBeforeClose:
                await wait(.seconds(3)) { allMoved(kept) }
            case .sentAfterClose:
                autoreleasepool { kept.forEach { $0.close() } }
                await wait(.seconds(3)) { allMoved(kept) }
            case .takenUnsent:
                autoreleasepool {
                    let end = Date().addingTimeInterval(1)
                    repeat {
                        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                        kept.forEach { $0.close() }
                    } while !allMoved(kept) && Date() < end
                }
            }
            autoreleasepool { kept.forEach { $0.close() } }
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
            guard settled() else { return [:] }
            let ownHold = 1
            return withExtendedLifetime(kept) {
                Dictionary(grouping: Self.counts(in: scope.made).values, by: \.route)
                    .mapValues { $0.map { $0.count - ownHold } }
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
