// Every window a hosted case puts up is closed however the case ends, and a case
// that leaves any other window open fails, by name. ovation#1043, ovation#1050.
//
// A WINDOW LEFT OPEN CHANGES THE CASES AFTER IT. Where the test app is the active
// one, as on the CI runner, AppKit hands key to a window left open, so a later
// case's click only activates its own window and is never answered: a case failed
// for what an earlier one left behind (ovation#1050). A `defer` written after a
// step that can throw is skipped when that step throws, so the close cannot be
// left to each case.
//
// SO THE WINDOW BELONGS TO THE CASE, NOT TO ITS CODE. `offscreen` is the one way a
// hosted case puts a window up: it places it where `RealClick` and `OffscreenShot`
// say a window must go, and hands it to the scope of the running case, which
// closes it once the case has ended, whether it passed, failed or threw. A case
// may close a window earlier; closing it again does nothing.
//
// AND ANY OTHER WINDOW LEFT OPEN FAILS THE CASE THAT LEFT IT. `.leavesNoWindow`,
// which every hosted suite carries, notes the windows open as a case starts, and
// once its own have been closed records an issue against the case for each
// window still open that was not open before, then orders it out, so the case
// after starts clean. A window made without `offscreen` is caught that way. Where
// another case was running beside this one the issue names both, because either
// could have opened it.
//
// AND A WINDOW STILL HELD ONCE THE CASE HAS ENDED FAILS IT, so closed windows do
// not pile up in memory for the rest of the run (ovation#1056). AppKit can go on
// holding a window after it is closed, and an autorelease pool round the close
// does not release it; `HostedWindow` says which holds it avoids. So once a case's
// windows are closed, the scope drops its own hold on them and waits, suspended
// so the run loop can run, for every `HostedWindow` the case made to be released,
// and records an issue against the case for each one still alive at the deadline,
// naming it.
//
// BUT A WINDOW MACOS HOLDS IS NAMED IN THE RUN'S OUTPUT, NOT FAILED. Once AppKit's
// own event loop has handed a window off every display its window moved event,
// AppKit holds it for good and nothing a case can do lets it go, and CI's runner
// holds it even when `HostedWindow.close` took the event off the queue unsent.
// `HostedWindow` notes the event, sent or taken, and a window still alive that
// had it is reported, not failed.
//
// TWO KINDS OF WINDOW ARE NOT A CASE'S, and are neither counted nor touched. The
// app's own scene windows: the test host launches the app, whose main window can
// first come up while a case is running, and ordering it out made the next look
// for it find nothing. And the one window the view inspection library keeps for
// the whole run and hosts every inspected view in, made by the first case that
// inspects a view and never closed, by design.
import AppKit
import PDFKit
import Testing
@testable import Ovation

enum HostedWindows {

    /// The windows one running case has put up, closed once it ends.
    @MainActor
    final class Scope {
        let test: String
        fileprivate(set) var windows: [NSWindow] = []
        /// Every `HostedWindow` made while this case ran, held weakly, so one still
        /// alive once the case has ended can be named.
        let made = NSHashTable<HostedWindow>.weakObjects()
        /// The other cases that were running at some moment while this one was.
        fileprivate var beside: Set<String> = []

        init(test: String) { self.test = test }

        func letGo() { windows = [] }
    }

    /// The running case's scope, set by `.leavesNoWindow` for the length of one case.
    @TaskLocal static var current: Scope?

    /// Puts `window` up for the running case: never released on close, placed far
    /// outside every display, ordered BACK, and closed when the case ends.
    ///
    /// NOT RELEASED ON CLOSE, and this is not tidiness. An NSWindow made in code
    /// releases itself when closed, which under ARC is a second release of an
    /// object the caller already owns. Measured 2026-09-17: every picture was
    /// written and the test process then died at teardown, which xcodebuild
    /// reports as "Restarting after unexpected exit" followed by a run of ZERO
    /// tests, and a suite that executed nothing reports as passing; only the exit
    /// code said anything was wrong.
    ///
    /// NEVER ORDERED FRONT, for the reason `OffscreenShot` gives: these run while
    /// Dan is working. A window never ordered in does not draw its layer backed
    /// views, so it is ordered back where no display reaches. It stays there only
    /// because it is a `HostedWindow`, which says why.
    @MainActor
    @discardableResult
    static func offscreen<Window: HostedWindow>(_ window: Window) -> Window {
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderBack(nil)
        guard let scope = current else {
            Issue.record("""
                a window was put up outside a case carrying .leavesNoWindow, so nothing closes it if the \
                case fails partway. Add .leavesNoWindow to the suite's traits.
                """)
            return window
        }
        scope.windows.append(window)
        return window
    }

    /// How long a case's closed windows are given to be released. A window nothing
    /// holds goes within a pass of the run loop, and the wait ends once every window
    /// left is one macOS holds, so only a window the case still holds waits all of it.
    static let releaseDeadline: Duration = .seconds(2)

    /// Runs one case under its own scope, then closes what it put up and fails it
    /// for any other window it left open and for any window it made still held,
    /// except one AppKit queued its window moved event, which macOS holds itself
    /// and which is reported through `report` instead.
    @MainActor
    static func run(_ test: String, releaseDeadline: Duration = HostedWindows.releaseDeadline,
                    baseline: () async -> WindowHoldBaseline = WindowHoldBaseline.ofThisRun,
                    report: (String) -> Void = { print($0) },
                    at location: SourceLocation = #_sourceLocation,
                    _ body: () async throws -> Void) async throws {
        let scope = Scope(test: test)
        // A scope run inside another case's, as the guard's own suite does, is that
        // case's part and not a case beside it.
        for other in live where other !== current {
            other.beside.insert(test)
            scope.beside.insert(other.test)
        }
        live.append(scope)
        let before = Set(openWindows().map(ObjectIdentifier.init))
        var failure: (any Error)?
        do {
            try await $current.withValue(scope) { try await body() }
        } catch {
            failure = error
        }
        settle(scope, before: before, at: location)
        await release(scope, within: releaseDeadline, report: report, at: location)
        await judgeHolds(scope, baseline: baseline, report: report)
        if let failure { throw failure }
    }

    @MainActor
    static func alongside<Value>(_ name: String, _ body: @MainActor (Scope) async -> Value) async -> Value {
        let scope = Scope(test: name)
        live.append(scope)
        defer { live.removeAll { $0 === scope } }
        return await $current.withValue(scope) { await body(scope) }
    }

    /// The app's own main window, which the test host launches, waited for on the
    /// condition rather than the clock (L290), with a deadline so a window that
    /// never comes fails rather than hangs (L110).
    @MainActor
    static func appMainWindow() -> NSWindow? {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let window = NSApp.windows.first(where: {
                $0.identifier?.rawValue == OvationBuild.mainWindowID && $0.isVisible
            }) {
                return window
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return nil
    }

    /// The windows on screen or ordered back off it, which is every window a case
    /// can leave behind to take key.
    @MainActor
    static func openWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && !isInspectionWindow($0) && !isAppSceneWindow($0) }
    }

    /// A window SwiftUI made for one of the app's scenes, such as its main window.
    /// SwiftUI gives such a window its scene's identifier; no window a case makes
    /// in code carries one.
    @MainActor
    static func isAppSceneWindow(_ window: NSWindow) -> Bool {
        window.identifier != nil && String(reflecting: type(of: window)).hasPrefix("SwiftUI.")
    }

    /// The cases running now, so a window one of them put up is never laid at
    /// another's door.
    @MainActor
    private static var live: [Scope] = []

    @MainActor
    private static func settle(_ scope: Scope, before: Set<ObjectIdentifier>, at location: SourceLocation) {
        for window in scope.windows { window.close() }
        live.removeAll { $0 === scope }
        let othersOwn = Set(live.flatMap(\.windows).map(ObjectIdentifier.init))
        let left = openWindows().filter {
            !before.contains(ObjectIdentifier($0)) && !othersOwn.contains(ObjectIdentifier($0))
        }
        for window in left {
            let who = scope.beside.isEmpty
                ? "\(scope.test) left"
                : "\(scope.test), or a case running beside it (\(scope.beside.sorted().joined(separator: ", "))), left"
            Issue.record("""
                \(who) a window open: \(describe(window)). Put it up with HostedWindows.offscreen, which closes it \
                however the case ends.
                """, sourceLocation: location)
            // Ordered out, never closed: a window this case did not make may be
            // released when closed, and closing it under its owner crashed the
            // test process a few cases later.
            window.orderOut(nil)
        }
    }

    /// Lets go of the case's windows, waits for every window it made to be
    /// released, and fails the case for each one still alive at the deadline, but
    /// names through `report` each one macOS holds.
    @MainActor
    private static func release(_ scope: Scope, within deadline: Duration, report: (String) -> Void,
                                at location: SourceLocation) async {
        scope.letGo()
        // Read inside a pool, so the array the table hands back holds nothing
        // past the look.
        func alive() -> [HostedWindow] { autoreleasepool { scope.made.allObjects } }
        let clock = ContinuousClock()
        let start = clock.now
        let end = start.advanced(by: deadline)
        while !alive().allSatisfy(\.hadWindowMovedEvent) && clock.now < end {
            // A cancelled case cannot suspend, and its time limit has already
            // failed it, so what it still holds is not weighed.
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
        }
        let elapsed = (clock.now - start).components
        let waited = String(format: "%.1f seconds", Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
        for window in alive() {
            if window.hadWindowMovedEvent {
                report("""
                    Held by macOS, not failed: \(scope.test) made a window still alive \(waited) after it ended: \
                    \(describe(window)). AppKit queued it its window moved event while it was up off every display, \
                    and can hold every window it has done that to (ovation#1056). \(window.appKitEventsSaid)
                    """)
                continue
            }
            Issue.record("""
                \(scope.test) still holds a window it made, \(waited) after it ended: \(describe(window)). \
                Something the case keeps (a static, a closure, a task still running) refers to it, so it stays \
                in memory for the rest of the run. \(window.appKitEventsSaid)
                """, sourceLocation: location)
        }
    }

    @MainActor
    private static func judgeHolds(_ scope: Scope, baseline: () async -> WindowHoldBaseline,
                                   report: (String) -> Void) async {
        guard !WindowHoldBaseline.counts(in: scope.made).isEmpty else { return }
        let baseline = await baseline()
        WindowHoldBaseline.letGoOfContent(in: scope.made)
        func read() -> [WindowHoldBaseline.Hold] {
            Array(WindowHoldBaseline.counts(in: scope.made).values)
        }
        let end = ContinuousClock.now.advanced(by: releaseDeadline)
        while read().contains(where: baseline.isAbove) && ContinuousClock.now < end {
            do { try await Task.sleep(for: .milliseconds(10)) } catch {
                report(WindowHoldBaseline.notJudged(scope.test, because: "the case was canceled before its count settled"))
                return
            }
        }
        read().compactMap { baseline.said(of: scope.test, $0) }.forEach(report)
    }

    /// The window the view inspection library keeps for the whole run. Its content
    /// controller's type is private to the library, so its full name carries an
    /// unnamed context between the module and the type.
    @MainActor
    static func isInspectionWindow(_ window: NSWindow) -> Bool {
        guard let controller = window.contentViewController else { return false }
        let name = String(reflecting: type(of: controller))
        return name.hasPrefix("ViewInspector.") && name.hasSuffix(".RootViewController")
    }

    @MainActor
    private static func describe(_ window: NSWindow) -> String {
        // Only the class, never its generic arguments: a hosting view's type spells
        // out the whole view tree it hosts.
        func named(_ value: Any) -> String { String(String(describing: type(of: value)).prefix { $0 != "<" }) }
        let title = window.title.isEmpty ? "" : " \"\(window.title)\""
        let content = window.contentView.map(named) ?? "no content"
        return "\(named(window)) \(window.windowNumber)\(title) holding \(content), at \(NSStringFromRect(window.frame))"
    }
}

/// The window a hosted case puts up, which AppKit leaves where it is put.
///
/// APPKIT PULLS A TITLED WINDOW BACK ONTO A DISPLAY, through `constrainFrameRect`,
/// as it is ordered in and again whenever it is moved (ovation#1051). Measured
/// 2026-12-18 on a plain NSWindow: one placed at (-30000, -30000) and then ordered
/// back lay at the display's corner, {{0, 94}, {120, 104}}, and one ordered back
/// first and moved there after lay across the display's left edge, {{-80, 22},
/// {120, 104}}, by AppKit's frame and by the window server's. So this window
/// declines the constraint, and lies wherever it is put, which
/// `HostedWindowsTests` reads from both after it has been asked to become key,
/// laid out and drawn. Its style is the caller's: the camera and the click harness need a
/// titled window, and a borderless one cannot become key.
///
/// Each one is noted, weakly, by the case it is made in, so the case is failed if
/// it is still held once the case has ended, unless AppKit queued it its window
/// moved event, when it is reported instead.
class HostedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    var pixelsToAPoint: CGFloat?

    override var backingScaleFactor: CGFloat { pixelsToAPoint ?? super.backingScaleFactor }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // The animation AppKit plays as a window closes holds the window until it
        // ends, and in the test host a window held past its close is held for good
        // (see `close`).
        animationBehavior = .none
        HostedWindows.current?.made.add(self)
    }

    /// Whether AppKit queued this window its window moved event, whether its event
    /// loop then sent it or `close` took it off the queue unsent: either way macOS
    /// may hold the window for good (see `close`).
    private(set) var hadWindowMovedEvent = false

    private(set) var wasKey = false

    override func becomeKey() {
        wasKey = true
        super.becomeKey()
    }

    /// What became of each event of AppKit's own kind for this window, and when it
    /// was closed, in the order it happened, so a window still held says whether
    /// its events were sent to it or taken off the queue unsent, before or after
    /// its close.
    private enum Step {
        case sent(NSEvent.EventSubtype)
        case closed
        case taken(NSEvent.EventSubtype)
        case putBack(NSEvent.EventSubtype)

        var said: String {
            switch self {
            case .sent(let subtype): "\(HostedWindow.name(of: subtype)) sent to it"
            case .closed: "closed"
            case .taken(let subtype): "\(HostedWindow.name(of: subtype)) taken off the queue unsent"
            case .putBack(let subtype): "\(HostedWindow.name(of: subtype)) with its window number but not naming it put back on the queue"
            }
        }
    }

    private var steps: [Step] = []

    var windowMovedRoute: WindowHoldBaseline.Route? {
        var closed = false
        var route: WindowHoldBaseline.Route?
        for step in steps {
            switch step {
            case .closed: closed = true
            case .sent(.windowMoved): return closed ? .sentAfterClose : .sentBeforeClose
            case .taken(.windowMoved): route = .takenUnsent
            default: break
            }
        }
        return route
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .appKitDefined {
            if event.subtype == .windowMoved { hadWindowMovedEvent = true }
            steps.append(.sent(event.subtype))
        }
        super.sendEvent(event)
    }

    /// The sentence a held window's message ends with, naming its `steps`.
    var appKitEventsSaid: String {
        let events = steps.filter { if case .closed = $0 { false } else { true } }
        guard !events.isEmpty else {
            return "AppKit sent it no event of its own kind, and closing it took none off the queue."
        }
        return "Of AppKit's own kind of event, in order: \(steps.map(\.said).joined(separator: ", then "))."
    }

    private static func name(of subtype: NSEvent.EventSubtype) -> String {
        switch subtype {
        case .windowExposed: "window exposed"
        case .applicationActivated: "application activated"
        case .applicationDeactivated: "application deactivated"
        case .windowMoved: "window moved"
        case .screenChanged: "screen changed"
        default: "subtype \(subtype.rawValue)"
        }
    }

    /// Lets go of every PDF page it shows, closes the window, then takes off the
    /// app's queue the events AppKit queued for it, putting every other one back in
    /// the order it came.
    ///
    /// THE PAGES FIRST, because a page view released with its window still showing
    /// its document had PDFKit's tile pool draw the page through a transform that is
    /// not a number, which the push gate refuses (measured 2026-12-22).
    ///
    /// A WINDOW OFF EVERY DISPLAY GETS A WINDOW MOVED EVENT about a tenth of a
    /// second after it is placed there, and once the test host's own event loop has
    /// dispatched that event the window is never released. Taken off the queue
    /// first, it was released on Dan's Mac, but CI's runner held it all the same
    /// (run on d4af4fd), so a window whose event was taken is counted as one macOS
    /// may hold. Only AppKit's own kind of event is taken, so the presses and
    /// releases `RealClick` posts and takes itself stay queued.
    override func close() {
        if let content = contentView { Self.letGoOfPages(in: content) }
        super.close()
        if let last = steps.last, case .closed = last {} else { steps.append(.closed) }
        var others: [NSEvent] = []
        while let event = NSApp.nextEvent(matching: .appKitDefined, until: .distantPast, inMode: .default,
                                          dequeue: true) {
            if event.window === self {
                if event.subtype == .windowMoved { hadWindowMovedEvent = true }
                steps.append(.taken(event.subtype))
                continue
            }
            if event.windowNumber == windowNumber { steps.append(.putBack(event.subtype)) }
            others.append(event)
        }
        for event in others { NSApp.postEvent(event, atStart: false) }
    }

    private static func letGoOfPages(in view: NSView) {
        if let pages = view as? PDFView { pages.document = nil }
        view.subviews.forEach(letGoOfPages(in:))
    }
}

/// Closes every window a case put up however it ends, and fails a case that leaves
/// any other window open or any `HostedWindow` it made still held once released,
/// apart from one AppKit queued its window moved event, which is reported. Carried
/// by every hosted suite.
struct LeavesNoWindow: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        test.isSuite || testCase == nil ? nil : self
    }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        let name = test.displayName.map { "\"\($0)\"" } ?? test.name
        _ = await WindowHoldBaseline.ofThisRun()
        try await HostedWindows.run("the case \(name)", at: test.sourceLocation, function)
    }
}

extension Trait where Self == LeavesNoWindow {
    /// Closes every window a case put up however it ends, and fails a case that
    /// leaves any other window open or any `HostedWindow` it made still held, apart
    /// from one AppKit queued its window moved event, which is reported.
    static var leavesNoWindow: Self { LeavesNoWindow() }
}
