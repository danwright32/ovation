// A real click, delivered through a window, for the question a view tree cannot
// answer. ovation#615.
//
// WHERE A CLICK LANDS IS DECIDED BY HIT TESTING, AND NOTHING ELSE SEES IT.
// ViewInspector's `tap()` calls a button's action directly, so it reports a row as
// pressable whether a click on its empty half does anything or not; that is how
// the rail's rows shipped answering only on their words (Dan, 2026-09-28). Only a
// mouse event sent through a window goes through the hit test, so that is what
// this does.
//
// THE PLACE IS FOUND BY SWEEPING, never by asking the accessibility tree. SwiftUI
// builds that tree only while something assistive is reading it, so in a test run
// it is empty (measured 2026-09-30: every lookup saw no buttons at all). A click
// is sent at every few points down a line a row's words cannot reach, and what
// each one did is collected, so the case asserts WHICH rows answered there and
// a layout change moves nothing it depends on (L237).
//
// A CLICK IS ANSWERED BEFORE `click` RETURNS. Measured 2026-09-30 in a bare
// AppKit host: the action had run by the time the release was delivered, both
// for the plain style on its words and for `WholeTarget` on its clear end, and
// a plain button's clear end did nothing, which is the defect reproduced. How
// the release reaches a control that tracks the press is in `click`.
//
// A CLICK IS POSTED ONLY TO THE KEY WINDOW, and one that cannot be is never posted
// (ovation#922). Where the test app is the active one, as on the CI runner, a
// press on a window that is not key only makes it key and the button under it
// never hears it, so a case counted 0 presses and failed, or passed if it
// expected 0. Closing a case's window hands key back to another window of the
// app, so each click makes its window key, waits on AppKit saying it is, and
// asks again as the press is sent. A click that still cannot reach a key window,
// or one made while the screen is locked, throws `NotDelivered` naming why. Where
// the test app is not active, as on a Mac being worked on, none of its windows is
// ever key and a click lands all the same, so the rule holds only where it is.
//
// A WINDOW THAT HAS NOT DRAWN DROPS A PRESS, so hosting waits for the first
// draw, and each click waits again for its window to draw, never for a fixed
// time (ovation#922). On the runner, presses that reached the hosting view of a
// key window a tenth of a second after hosting ran no action, and a press made
// here before a fresh window's first draw is lost the same way, while not one
// made after it has been. A lost press is never answered later: spinning the run
// loop or freeing the main actor for a second after it ran nothing, so a case
// reads its answer once, as soon as `click` returns. A window that has not drawn
// by the deadline is reported as not delivered.
//
// EVERY CLICK RECORDS WHAT IT WAS MADE UNDER, and a case that counts presses
// says it in its failure. A press can be posted, dequeued and sent and still
// count 0 on a runner that cannot be watched, so the failure has to carry the
// facts at the moment of the press: how many clicks were in flight, whether the app was
// active, which window was key, whether the press was this window's and reached
// it, and what the hit test found at the point. `said` is what a case prints.
//
// NEVER ORDERED FRONT, for the reason `OffscreenShot` gives: these run inside an
// ordinary test run while Dan is working. The window is ordered BACK, far outside
// every display, which is enough for it to lay out and take events.
import AppKit
import SwiftUI
import Testing
@testable import Ovation

@MainActor
enum RealClick {

    /// What became of one click that was posted.
    enum Outcome: Equatable {
        /// Both halves were dispatched here.
        case delivered
        /// Something else, a loop tracking the press, took the release first.
        case releaseTaken
    }

    /// A click that was never posted, and why. Thrown rather than returned, so a
    /// case cannot read a click that never arrived as a press count of 0, and the
    /// compiler makes every caller handle it: a case that lets it escape records it
    /// as an issue in these words and stops before its own expectations.
    struct NotDelivered: Error, CustomStringConvertible {
        let description: String
    }

    /// How long a click waits for its window to become key before it is reported
    /// as not delivered. Well past the run loop pass in which AppKit hands key back
    /// to another window of the app.
    nonisolated static let keyDeadline: TimeInterval = 2

    /// How long a click waits for its window to draw before it is reported as not
    /// delivered. Many times the tenth of a second a fresh window was given to draw
    /// in before its first click when the runner lost them.
    nonisolated static let drawDeadline: TimeInterval = 2

    /// Whether `window`'s content has drawn since it last changed. Measured with
    /// no wait after hosting: of 91 clicks made while the hosting view still
    /// needed display, 35 were never answered, and of 159 made once it did not,
    /// every one was.
    static func hasDrawn(_ window: NSWindow) -> Bool {
        window.contentView.map { !$0.needsDisplay } ?? false
    }

    /// A window holding `view` at `size`, laid out and able to take events. The
    /// caller closes it.
    static func host(_ view: some View, size: CGSize, as conditions: Conditions = .current()) -> NSWindow {
        host(view, size: size, in: RecordingWindow(contentRect: NSRect(origin: .zero, size: size),
                                                   styleMask: [.titled, .closable],
                                                   backing: .buffered, defer: false),
             as: conditions)
    }

    /// A window that notes the presses AppKit hands it, so a click's
    /// facts can say whether the press reached the window at all and whether the
    /// window was key when it did.
    final class RecordingWindow: NSWindow {
        fileprivate var pressesSeen = 0
        fileprivate var keyAtLastPress: Bool?
        override func sendEvent(_ event: NSEvent) {
            switch event.type {
            case .leftMouseDown: pressesSeen += 1; keyAtLastPress = isKeyWindow
            default: break
            }
            super.sendEvent(event)
        }
    }

    /// The same, in a window the caller made.
    static func host(_ view: some View, size: CGSize, in window: NSWindow,
                     as conditions: Conditions = .current()) -> NSWindow {
        // NOT RELEASED ON CLOSE: see `OffscreenShot`, where a second release at
        // teardown killed the test process and read as a pass.
        window.isReleasedWhenClosed = false
        record = []
        hostedAt = ProcessInfo.processInfo.systemUptime
        window.contentView = NSHostingView(rootView: view.frame(width: size.width,
                                                                height: size.height))
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderBack(nil)
        // THE KEY WINDOW OF THE TEST APP, so a click in it is a click and never only
        // the first click that brings a window forward. This does not activate the
        // app or take the front window from anyone: on a Mac being worked on the
        // test app is not the active one, and its key window stays behind. Each
        // click makes it key again, since it can lose key before then.
        window.makeKey()
        window.layoutIfNeeded()
        // A window that never draws is not refused here, so a case that clicks
        // nothing can still host; its first click waits again and refuses.
        _ = waitUntilDrawn(window, as: conditions)
        return window
    }

    /// A click at every `step` points down the vertical line at `x`, between
    /// `fromTop` and `toTop` points below the top of the window's content, calling
    /// `after` once each click has been answered. Returns how many clicks it sent
    /// and how many of their releases something else took off the queue (see
    /// `click`), so a case that fails can say which of the two happened. A click
    /// that could not be delivered ends the sweep with `NotDelivered`.
    @discardableResult
    static func sweep(x: CGFloat, in window: NSWindow, fromTop: CGFloat = 0, toTop: CGFloat? = nil,
                      step: CGFloat = 3, after: () -> Void) throws -> (clicks: Int, releasesTaken: Int) {
        let height = window.contentView?.bounds.height ?? 0
        let bottom = min(toTop ?? height, height)
        var clicks = 0
        var taken = 0
        for fromTheTop in stride(from: fromTop + 1, to: bottom, by: step) {
            switch try click(at: NSPoint(x: x, y: height - fromTheTop), in: window) {
            case .delivered: clicks += 1
            case .releaseTaken: clicks += 1; taken += 1
            }
            after()
        }
        return (clicks, taken)
    }

    /// One press and release of the left button at `point`, in window coordinates.
    ///
    /// BOTH HALVES GO ON THE EVENT QUEUE AND THE APPLICATION DISPATCHES THEM, the
    /// way a real click arrives. Measured on the CI runner, where the test app is
    /// the active one (review of #644): a release sent only after the press hung the
    /// Clients names for the job's hour (run 36801613438, L110), and a press handed
    /// straight to the window with its release queued behind it left the scroll
    /// view's tracking loop taking 234 of 250 releases while not one name answered
    /// (run 36884439109). So the press is dispatched by `NSApp.sendEvent`, which
    /// does what the application does with a click in one of its windows before
    /// the window sees it, and the release waits on the queue where a loop
    /// tracking the press finds it. Handing the press to the view under it does not
    /// work at all: SwiftUI takes clicks only through the window (measured, 0 of 20).
    ///
    /// Returns whether the release was taken by something else, a loop tracking the
    /// press, before it could be dispatched here; a case that fails says how many,
    /// because that count is what a regression would need to be diagnosed. Taken
    /// on the runner it was the names column's scroll bar (`NSScroller trackKnob:`,
    /// run 37028281459), which a sweep now keeps clear of.
    @discardableResult
    static func click(at point: NSPoint, in window: NSWindow,
                      as conditions: Conditions = .current()) throws -> Outcome {
        inFlight += 1
        defer { inFlight -= 1 }
        let at = "(\(Int(point.x)), \(Int(point.y)))"
        if conditions.screenLocked {
            throw NotDelivered(description: """
                the click at \(at) was not delivered, so it is not measured: the screen is locked, \
                and a locked screen takes no real click
                """)
        }
        try waitUntilKey(window, as: conditions, at: at)
        let drawStarted = ProcessInfo.processInfo.systemUptime
        guard waitUntilDrawn(window, as: conditions) else {
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) had not drawn after waiting \
                \(String(format: "%.2f", conditions.drawWithin)) s for it, and a window that has not \
                drawn drops a press
                """)
        }
        let waitedToDraw = ProcessInfo.processInfo.systemUptime - drawStarted
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else {
            throw NotDelivered(description: "the click at \(at) was not delivered: AppKit made no mouse event for it")
        }
        NSApp.postEvent(down, atStart: false)
        NSApp.postEvent(up, atStart: false)
        guard let press = NSApp.nextEvent(matching: .leftMouseDown, until: .distantPast,
                                          inMode: .default, dequeue: true) else {
            drainRelease()
            throw NotDelivered(description: "the click at \(at) was not delivered: the press posted for it never reached the queue")
        }
        // Taking the press off the queue can run the work that hands key to
        // another window, so key is asked again at the last moment.
        guard !conditions.needsKey || window.isKeyWindow else {
            drainRelease()
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) was not key as it was pressed; \
                \(elsewhere())
                """)
        }
        var facts = Facts(at: at, inFlight: inFlight, appActive: NSApp.isActive,
                          window: name(window), windowKey: window.isKeyWindow,
                          keyWindow: NSApp.keyWindow.map(name) ?? "none",
                          pressForThisWindow: press.windowNumber == window.windowNumber,
                          hit: hitView(at: point, in: window),
                          sinceHosted: press.timestamp - hostedAt,
                          waitedToDraw: waitedToDraw,
                          sincePrevious: previous.map { last in
                              String(format: "%.2f", press.timestamp - last.time)
                                  + " s after the click at \(last.at) in window \(last.window)"
                          } ?? "the first click of the run")
        previous = (press.timestamp, at, window.windowNumber)
        let recording = window as? RecordingWindow
        let pressesBefore = recording?.pressesSeen
        NSApp.sendEvent(press)
        if let recording, let pressesBefore {
            facts.pressReachedWindow = recording.pressesSeen > pressesBefore
            facts.keyWhenWindowGotPress = recording.keyAtLastPress
        }
        let outcome: Outcome
        if let release = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast,
                                         inMode: .default, dequeue: true) {
            NSApp.sendEvent(release)
            outcome = .delivered
        } else {
            outcome = .releaseTaken
        }
        facts.releaseTaken = outcome == .releaseTaken
        record.append(facts)
        return outcome
    }

    /// The facts at the moment one posted click was pressed.
    struct Facts: CustomStringConvertible {
        let at: String
        let inFlight: Int
        let appActive: Bool
        let window: String
        let windowKey: Bool
        let keyWindow: String
        let pressForThisWindow: Bool
        let hit: String
        /// Seconds from hosting the last window to this press, so a click lost
        /// because its window's views were not ready yet can be told apart.
        let sinceHosted: TimeInterval
        /// Seconds this click waited for its window to draw before it pressed.
        let waitedToDraw: TimeInterval
        let sincePrevious: String
        /// Nil where the window does not record what it is handed.
        var pressReachedWindow: Bool?
        var keyWhenWindowGotPress: Bool?
        var releaseTaken = false

        var description: String {
            func said(_ value: Bool?) -> String { value.map { "\($0)" } ?? "not recorded" }
            return """
                click at \(at) in \(window): clicks in flight \(inFlight), app active \(appActive), \
                window key \(windowKey), key window \(keyWindow), press addressed to this window \
                \(pressForThisWindow), press reached the window \(said(pressReachedWindow)), window key \
                when it got the press \(said(keyWhenWindowGotPress)), hit view \(hit), release taken \
                \(releaseTaken), \(String(format: "%.2f", sinceHosted)) s after its window was hosted, \
                waited \(String(format: "%.2f", waitedToDraw)) s for its window to draw, \(sincePrevious)
                """
        }
    }

    /// How many clicks are between entering and leaving `click`. More than one
    /// means one click ran inside another's spin of the run loop.
    private(set) static var inFlight = 0

    /// Every click posted since the last window was hosted.
    private(set) static var record: [Facts] = []

    private static var previous: (time: TimeInterval, at: String, window: Int)?
    private static var hostedAt: TimeInterval = 0

    /// What the clicks since the last window was hosted were made under: a
    /// tally of every fact that could keep a press from counting, then each
    /// click's own facts, or only the last one's after a sweep. A case that
    /// counts presses prints it in its failure.
    static var said: String {
        guard let last = record.last else { return "no click was posted since the window was hosted" }
        let each = record.count <= 3 ? record.map { "\($0)" }.joined(separator: "; ") : "last, \(last)"
        func count(_ test: (Facts) -> Bool) -> Int { record.filter(test).count }
        let hits = Set(record.map(\.hit)).sorted().joined(separator: ", ")
        return """
            of \(record.count) clicks posted: \(count { $0.inFlight > 1 }) with another click in flight, \
            \(count { !$0.appActive }) with the app not active, \(count { !$0.windowKey }) with the window \
            not key, \(count { !$0.pressForThisWindow }) with the press addressed elsewhere, \
            \(count { $0.pressReachedWindow == false }) whose press never reached the window, \
            \(count { $0.releaseTaken }) whose release was taken; hit views \(hits). Each: \(each)
            """
    }

    /// The class of the view the window's hit test finds at `point`, in window
    /// coordinates, which is the view AppKit hands the press to.
    private static func hitView(at point: NSPoint, in window: NSWindow) -> String {
        guard let content = window.contentView else { return "none, the window has no content" }
        let inFrame = content.superview?.convert(point, from: nil) ?? point
        // Only the class, never its generic arguments: a hosting view's type
        // spells out the whole view tree it hosts.
        return content.hitTest(inFrame).map { view in
            String(String(describing: type(of: view)).prefix { $0 != "<" })
        } ?? "none"
    }

    /// Whether this Mac's screen is locked, from the login session's own record,
    /// which the test runner does not read: the runner asks `ioreg`, so a click is
    /// refused here even when the runner could not tell. A session that cannot be
    /// read is taken as unlocked, and the click then answers for itself.
    static func screenIsLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true
    }

    /// What a click is made under. A case that must exercise the key rule on a Mac
    /// where the test app is not active says the app is, since activating it would
    /// take the front from whoever is working on the Mac.
    @MainActor
    struct Conditions {
        var screenLocked: Bool
        var appActive: Bool
        var keyWithin: TimeInterval = keyDeadline
        var drawWithin: TimeInterval = drawDeadline
        var hasDrawn: @MainActor (NSWindow) -> Bool = RealClick.hasDrawn

        static func current() -> Conditions {
            Conditions(screenLocked: screenIsLocked(), appActive: NSApp.isActive)
        }

        /// WHETHER THE WINDOW MUST BE KEY, which is only where the app is active.
        /// Measured on a Mac where the test app is not active: no window of it is
        /// ever key, `makeKey` changes nothing, and a click on a window that is not
        /// key is answered all the same. Asked live as well, since the app can
        /// become active while a case runs.
        var needsKey: Bool { appActive || NSApp.isActive }
    }

    /// Makes `window` key and waits, up to the deadline, for AppKit to say it is.
    /// Each pass of the run loop is where a key change still pending lands, the
    /// one that hands key back to another window of the app above all.
    private static func waitUntilKey(_ window: NSWindow, as conditions: Conditions, at: String) throws {
        RunLoop.current.run(mode: .default, before: .distantPast)
        guard conditions.needsKey, !window.isKeyWindow else { return }
        guard window.canBecomeKey else {
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) was not key and cannot become key; \
                \(elsewhere())
                """)
        }
        window.makeKey()
        let giveUp = Date().addingTimeInterval(conditions.keyWithin)
        while !window.isKeyWindow && Date() < giveUp {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        guard window.isKeyWindow else {
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) was not key after waiting \
                \(String(format: "%.2f", conditions.keyWithin)) s for it; \(elsewhere())
                """)
        }
    }

    private static func name(_ window: NSWindow) -> String {
        window.title.isEmpty ? "window \(window.windowNumber)" : "window \(window.windowNumber) \"\(window.title)\""
    }

    /// Which window was key instead, and whether the app was active.
    private static func elsewhere() -> String {
        "the key window was \(NSApp.keyWindow.map(name) ?? "none"), app active: \(NSApp.isActive)"
    }

    /// Takes a posted release off the queue once its press will not be sent, so
    /// nothing is left for the next click to land on.
    private static func drainRelease() {
        _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
    }

    /// Spins the run loop until `window` has drawn, up to the deadline, and says
    /// whether it did. A window draws on a pass of the run loop, so nothing draws
    /// while it is not spun, and a loaded runner can need more passes than a fixed
    /// time holds.
    private static func waitUntilDrawn(_ window: NSWindow, as conditions: Conditions) -> Bool {
        let giveUp = Date().addingTimeInterval(conditions.drawWithin)
        while !conditions.hasDrawn(window) && Date() < giveUp {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return conditions.hasDrawn(window)
    }
}
