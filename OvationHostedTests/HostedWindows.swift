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
// TWO KINDS OF WINDOW ARE NOT A CASE'S, and are neither counted nor touched. The
// app's own scene windows: the test host launches the app, whose main window can
// first come up while a case is running, and ordering it out made the next look
// for it find nothing. And the one window the view inspection library keeps for
// the whole run and hosts every inspected view in, made by the first case that
// inspects a view and never closed, by design.
import AppKit
import Testing
@testable import Ovation

enum HostedWindows {

    /// The windows one running case has put up, closed once it ends.
    @MainActor
    final class Scope {
        let test: String
        fileprivate(set) var windows: [NSWindow] = []
        /// The other cases that were running at some moment while this one was.
        fileprivate var beside: Set<String> = []

        init(test: String) { self.test = test }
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

    /// Runs one case under its own scope, then closes what it put up and fails it
    /// for any other window it left open.
    @MainActor
    static func run(_ test: String, at location: SourceLocation = #_sourceLocation,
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
        do {
            try await $current.withValue(scope) { try await body() }
        } catch {
            settle(scope, before: before, at: location)
            throw error
        }
        settle(scope, before: before, at: location)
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
class HostedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Closes every window a case put up however it ends, and fails a case that leaves
/// any other window open. Carried by every hosted suite.
struct LeavesNoWindow: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        test.isSuite || testCase == nil ? nil : self
    }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        let name = test.displayName.map { "\"\($0)\"" } ?? test.name
        try await HostedWindows.run("the case \(name)", at: test.sourceLocation, function)
    }
}

extension Trait where Self == LeavesNoWindow {
    /// Closes every window a case put up however it ends, and fails a case that
    /// leaves any other window open.
    static var leavesNoWindow: Self { LeavesNoWindow() }
}
