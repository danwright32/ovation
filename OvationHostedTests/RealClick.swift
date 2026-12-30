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
// A WINDOW THAT IS NOT READY DROPS A PRESS, so hosting waits for its window to
// be ready, and each click waits again, never for a fixed time (ovation#922).
// Ready is two things. The window has drawn: a press that reaches the hosting
// view before the first draw runs no action. And where it became key, it has
// been key for `keySettle`: where the test app is active, the first press soon
// after a window becomes key runs no action, while a second press straight
// after it does, and a press made later is answered. That second rule rests on
// the runner, the only place a window of the test app becomes key, so its
// length is an estimate. A dropped press is never answered later, so a case
// reads its answer once, as soon as `click` returns. A window not ready by the
// deadline is reported as not delivered, saying which of the two it lacked.
//
// AND ITS VIEW HAS TAKEN A PRESS, proved once per window before its first click
// (ovation#1069). On the runner a window drawn and key for longer than
// `keySettle` still kept the first press of a run from its hosting view: the
// window was handed the press and the hosting view never was. Drawing is not
// the signal: a control in a window just hosted answers no press for tens of
// milliseconds after it has drawn, however often pressed. SwiftUI decides
// which of its controls a press reaches before the hosting view's `mouseDown`
// runs, so a press stopped there still runs the control under it, and a probe
// cannot be sent at the caller's controls. So `host` lays a control of the harness's own over the content's
// top left two points, where no case clicks, and before a window's first click
// probe presses are sent there the way a click is, until that control answers
// one. A view whose probe control answers none by the deadline is reported as
// not delivered, and a click whose view lost probes first says how many, so the
// loss stays counted rather than absorbed.
//
// EVERY CLICK RECORDS WHAT IT WAS MADE UNDER, and a case that counts presses
// says it in its failure. A press can be posted, dequeued and sent and still
// count 0 on a runner that cannot be watched, so the failure has to carry the
// facts at the moment of the press: how many clicks were in flight, whether the app was
// active, which window was key and for how long, whether the press was this
// window's and reached the window and then the hosting view, and what the hit
// test found at the point. `said` is what a case prints.
//
// NEVER ORDERED FRONT, for the reason `OffscreenShot` gives: these run inside an
// ordinary test run while Dan is working. The window is ordered BACK, far outside
// every display, which is enough for it to lay out and take events, and it is
// closed when the case ends, however it ends (`HostedWindows`).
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

    /// How long a click waits for its window to be ready before it is reported as
    /// not delivered. Many times the longest a window has been seen to need.
    nonisolated static let readyDeadline: TimeInterval = 2

    /// How long a window must have been key before a press in it is taken as a
    /// press. An estimate: on the runner, presses a tenth of a second or less after
    /// a window became key were lost and presses a fifth of a second after were
    /// answered.
    nonisolated static let keySettle: TimeInterval = 0.3

    /// Why `window` cannot take a click yet, or nil once it can. A press made
    /// while the hosting view still needs display can be dropped, and one made
    /// after it has drawn is answered.
    static func notReady(_ window: NSWindow) -> String? {
        if window.contentView.map({ $0.needsDisplay }) ?? true {
            return "it had not drawn"
        }
        if let since = sinceKey(window), since < keySettle {
            return String(format: "it had been key for only %.2f s", since)
        }
        return nil
    }

    /// A window holding `view` at `size`, laid out and able to take events, closed
    /// when the case ends (`HostedWindows`).
    static func host(_ view: some View, size: CGSize, as conditions: Conditions = .current()) -> NSWindow {
        host(view, size: size, in: RecordingWindow(contentRect: NSRect(origin: .zero, size: size),
                                                   styleMask: [.titled, .closable],
                                                   backing: .buffered, defer: false),
             as: conditions)
    }

    /// A view that counts the presses handed to it, and the presses its probe
    /// control answered.
    @MainActor protocol CountsPresses: AnyObject {
        var pressesSeen: Int { get }
        var probe: ProbeTarget { get }
    }

    /// How many presses the harness's own probe control has answered.
    @MainActor final class ProbeTarget {
        fileprivate(set) var answered = 0
    }

    /// The side of the square the probe control covers, from the content's top
    /// left corner.
    nonisolated static let probeSide: CGFloat = 2

    /// The probe control: clear, out of the key view loop and hidden from
    /// assistive tools, so only a press at its corner finds it.
    private static func probeControl(_ target: ProbeTarget) -> some View {
        Button { target.answered += 1 } label: {
            Color.clear.frame(width: probeSide, height: probeSide).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHidden(true)
    }

    /// A window that notes the presses AppKit hands it, so a click's
    /// facts can say whether the press reached the window at all and whether the
    /// window was key when it did.
    final class RecordingWindow: HostedWindow {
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
    static func host(_ view: some View, size: CGSize, in window: HostedWindow,
                     as conditions: Conditions = .current()) -> NSWindow {
        _ = watchingKey
        becameKey[ObjectIdentifier(window)] = nil
        tookAPress.remove(ObjectIdentifier(window))
        record = []
        hostedAt = ProcessInfo.processInfo.systemUptime
        let probe = ProbeTarget()
        let hosting = RecordingHostingView(rootView: view.frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) { probeControl(probe) })
        hosting.probe = probe
        window.contentView = hosting
        HostedWindows.offscreen(window)
        // THE KEY WINDOW OF THE TEST APP, so a click in it is a click and never only
        // the first click that brings a window forward. This does not activate the
        // app or take the front window from anyone: on a Mac being worked on the
        // test app is not the active one, and its key window stays behind. Each
        // click makes it key again, since it can lose key before then.
        window.makeKey()
        window.layoutIfNeeded()
        // A window that never becomes ready is not refused here, so a case that
        // clicks nothing can still host; its first click waits again and refuses.
        _ = waitUntilReady(window, as: conditions)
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
    static func click(at point: NSPoint, in window: NSWindow, clickCount: Int = 1,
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
        let readyStarted = ProcessInfo.processInfo.systemUptime
        if let why = waitUntilReady(window, as: conditions) {
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) was not ready after waiting \
                \(String(format: "%.2f", conditions.readyWithin)) s, because \(why)
                """)
        }
        let lostBeforeReady = try waitUntilViewTakesPresses(window, as: conditions, at: at)
        let waitedToBeReady = ProcessInfo.processInfo.systemUptime - readyStarted
        guard let down = mouseEvent(.leftMouseDown, at: point, in: window, clickCount: clickCount),
              let up = mouseEvent(.leftMouseUp, at: point, in: window, clickCount: clickCount) else {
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
                          waitedToBeReady: waitedToBeReady,
                          sinceKey: sinceKey(window),
                          sincePrevious: previous.map { last in
                              String(format: "%.2f", press.timestamp - last.time)
                                  + " s after the click at \(last.at) in window \(last.window)"
                          } ?? "the first click of the run")
        previous = (press.timestamp, at, window.windowNumber)
        let recording = window as? RecordingWindow
        let pressesBefore = recording?.pressesSeen
        let view = window.contentView as? CountsPresses
        let viewPressesBefore = view?.pressesSeen
        NSApp.sendEvent(press)
        if let recording, let pressesBefore {
            facts.pressReachedWindow = recording.pressesSeen > pressesBefore
            facts.keyWhenWindowGotPress = recording.keyAtLastPress
        }
        if let view, let viewPressesBefore {
            facts.pressReachedView = view.pressesSeen > viewPressesBefore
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
        facts.pressesLostBeforeReady = lostBeforeReady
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
        /// Seconds this click waited for its window to be ready before it pressed.
        let waitedToBeReady: TimeInterval
        /// Seconds from its window last becoming key to this click, nil where it
        /// never became key.
        let sinceKey: TimeInterval?
        let sincePrevious: String
        /// Nil where the window does not record what it is handed.
        var pressReachedWindow: Bool?
        var keyWhenWindowGotPress: Bool?
        /// Whether the hosting view itself was handed the press, which the
        /// window can keep from it. Nil where the view does not record it.
        var pressReachedView: Bool?
        var releaseTaken = false
        /// Probe presses that went unanswered before the window's probe control
        /// answered one, counted only on a window's first click.
        var pressesLostBeforeReady = 0

        var description: String {
            func said(_ value: Bool?) -> String { value.map { "\($0)" } ?? "not recorded" }
            return """
                click at \(at) in \(window): clicks in flight \(inFlight), app active \(appActive), \
                window key \(windowKey), key window \(keyWindow), press addressed to this window \
                \(pressForThisWindow), press reached the window \(said(pressReachedWindow)), press reached \
                the hosting view \(said(pressReachedView)), window key when it got the press \
                \(said(keyWhenWindowGotPress)), hit view \(hit), release taken \(releaseTaken), \
                \(String(format: "%.2f", sinceHosted)) s after its window was hosted, \
                \(sinceKey.map { String(format: "%.2f s after it became key", $0) } ?? "its window never key"), \
                waited \(String(format: "%.2f", waitedToBeReady)) s for its window to be ready, \
                \(pressesLostBeforeReady > 0 ? "\(pressesLostBeforeReady) presses lost before its view took one, " : "")\
                \(sincePrevious)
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
            \(count { $0.pressReachedView == false }) whose press never reached the hosting view, \
            \(count { $0.releaseTaken }) whose release was taken, \
            \(record.map(\.pressesLostBeforeReady).reduce(0, +)) probe presses lost before its view took one; \
            hit views \(hits). Each: \(each)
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
        var readyWithin: TimeInterval = readyDeadline
        var notReady: @MainActor (NSWindow) -> String? = RealClick.notReady
        /// Makes each probe press and release, so a case can have AppKit make none.
        var probeEvent: @MainActor (NSEvent.EventType, NSPoint, NSWindow) -> NSEvent? = {
            RealClick.mouseEvent($0, at: $1, in: $2)
        }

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

    /// Spins the run loop until `window` is ready, up to the deadline, and says
    /// why it is not where it never became so. A window draws, and settles as key,
    /// on passes of the run loop, so neither happens while it is not spun, and a
    /// loaded runner can need more passes than a fixed time holds.
    private static func waitUntilReady(_ window: NSWindow, as conditions: Conditions) -> String? {
        let giveUp = Date().addingTimeInterval(conditions.readyWithin)
        while conditions.notReady(window) != nil && Date() < giveUp {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return conditions.notReady(window)
    }

    /// The windows whose probe control has answered a press since they were
    /// hosted.
    private static var tookAPress: Set<ObjectIdentifier> = []

    /// Sends probe presses at `window`'s probe control until it answers one, once
    /// per window, and returns how many it lost first. Throws where none is
    /// answered by the deadline.
    private static func waitUntilViewTakesPresses(_ window: NSWindow, as conditions: Conditions,
                                                  at: String) throws -> Int {
        let id = ObjectIdentifier(window)
        if tookAPress.contains(id) { return 0 }
        guard let content = window.contentView, let probe = (content as? CountsPresses)?.probe else {
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) does not hold the hosting view `host` \
                makes, so whether its view takes presses could not be proved
                """)
        }
        let fromTop = probeSide / 2
        let corner = content.convert(NSPoint(x: probeSide / 2,
                                             y: content.isFlipped ? fromTop : content.bounds.height - fromTop),
                                     to: nil)
        let before = probe.answered
        let giveUp = Date().addingTimeInterval(conditions.readyWithin)
        // Only a posted press can be lost, so presses AppKit refused to make are
        // counted apart and never as sent.
        var sent = 0
        var refused = 0
        repeat {
            if sendProbe(at: corner, in: window, as: conditions) {
                sent += 1
            } else {
                refused += 1
            }
            // A probe answered on a later pass of the run loop counts, so each is
            // given a moment before the next is sent.
            let next = Date().addingTimeInterval(0.01)
            while probe.answered == before && Date() < next {
                RunLoop.current.run(mode: .default, before: next)
            }
        } while probe.answered == before && Date() < giveUp
        guard probe.answered > before else {
            throw NotDelivered(description: """
                the click at \(at) was not delivered: \(name(window)) was not ready after waiting \
                \(String(format: "%.2f", conditions.readyWithin)) s, because its view never took a press: \
                \(sent) probe presses were sent to its probe control and none was answered; \
                \(refused > 0 ? "\(refused) more were not sent, because AppKit made no mouse event for them; " : "")\
                \(elsewhere())
                """)
        }
        tookAPress.insert(id)
        let lost = sent - 1
        if !saidFirstProbe {
            // The first window of a run is the one a cold runner lost a press in,
            // so what its probe met is printed on a passing run too.
            saidFirstProbe = true
            print("""
                RealClick: the run's first probed window, \(name(window)), took a press after losing \(lost), \
                \(String(format: "%.3f", ProcessInfo.processInfo.systemUptime - hostedAt)) s after it was hosted
                """)
        }
        return lost
    }

    private static var saidFirstProbe = false

    /// A press or release at `point` in `window`, as a real click makes it.
    static func mouseEvent(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow,
                           clickCount: Int = 1) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseDown ? 1 : 0)
    }

    /// One probe press and release at `point`, by the route a click takes.
    /// Returns whether they were posted. Neither is posted where AppKit made no
    /// event for the press or for the release.
    private static func sendProbe(at point: NSPoint, in window: NSWindow, as conditions: Conditions) -> Bool {
        guard let down = conditions.probeEvent(.leftMouseDown, point, window),
              let up = conditions.probeEvent(.leftMouseUp, point, window) else { return false }
        NSApp.postEvent(down, atStart: false)
        NSApp.postEvent(up, atStart: false)
        if let press = NSApp.nextEvent(matching: .leftMouseDown, until: .distantPast,
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(press)
        }
        if let release = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast,
                                         inMode: .default, dequeue: true) {
            NSApp.sendEvent(release)
        }
        return true
    }

    /// Seconds since `window` last became key, nil where it never did.
    static func sinceKey(_ window: NSWindow) -> TimeInterval? {
        becameKey[ObjectIdentifier(window)].map { ProcessInfo.processInfo.systemUptime - $0 }
    }

    /// When each window last became key, as AppKit announces it.
    private static var becameKey: [ObjectIdentifier: TimeInterval] = [:]

    /// Starts noting key changes once, before the first window is hosted, so a
    /// window's own first key change is seen.
    private static let watchingKey: Void = {
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil,
                                               queue: nil) { note in
            let at = ProcessInfo.processInfo.systemUptime
            guard let window = note.object as? NSWindow else { return }
            let id = ObjectIdentifier(window)
            MainActor.assumeIsolated { becameKey[id] = at }
        }
    }()

    /// A hosting view that notes the presses handed to it, so a click's facts can
    /// say whether the window passed the press on or kept it.
    final class RecordingHostingView<Content: View>: NSHostingView<Content>, CountsPresses {
        private(set) var pressesSeen = 0
        fileprivate(set) var probe = ProbeTarget()
        override func mouseDown(with event: NSEvent) {
            pressesSeen += 1
            super.mouseDown(with: event)
        }
    }
}

/// A real key press, delivered to a window as AppKit delivers one to its key window,
/// for the question a view tree cannot answer: which control a key reaches.
/// ovation#1011.
///
/// ViewInspector's `callOnExitCommand` calls an exit command directly, whether or not
/// a real Escape would ever reach it, so it cannot see a sheet that only closes while
/// a field inside it holds focus.
///
/// NOT THROUGH `NSApp.sendEvent`, which hands a key only to the application's key
/// window. While the Mac is being worked on, the test app is not the active one and
/// has no key window, so a press sent that way goes nowhere. So the press takes the
/// route the application gives a key in its key window, step by step: offered to
/// the window as a key equivalent, which is where a keyboard shortcut such as a
/// button's `.cancelAction` is found; then to the main menu's key equivalents; and
/// only if nothing took it, sent to the window, which hands it to the first
/// responder, where `onExitCommand` and a field's own Escape live. Never ordered
/// front or activated, for the reason `RealClick` gives.
@MainActor
enum RealKey {

    /// Where one press went.
    enum Outcome: Equatable {
        /// A key equivalent in the window took it, a keyboard shortcut among them.
        case keyEquivalent
        /// A main menu item took it.
        case menu
        /// Nothing took it as a key equivalent, so it went to the first responder.
        case firstResponder
        /// AppKit made no event, so nothing was pressed. Recorded as an issue against
        /// the case, by name.
        case notSent
    }

    /// Whether `holds` comes to be true, asked again until it does for at most three
    /// seconds, since what a press changes is drawn on a later pass.
    static func eventually(_ holds: () async throws -> Bool) async rethrows -> Bool {
        for _ in 0..<300 {
            if try await holds() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    @discardableResult
    static func escape(in window: NSWindow) -> Outcome {
        press(keyCode: 53, characters: "\u{1b}", in: window)
    }

    /// One press and release of the key `keyCode`, which types `characters`.
    @discardableResult
    static func press(keyCode: UInt16, characters: String, in window: NSWindow) -> Outcome {
        guard let down = event(.keyDown, keyCode, characters, in: window),
              let up = event(.keyUp, keyCode, characters, in: window) else {
            Issue.record("AppKit made no key event for key \(keyCode), so nothing was pressed")
            return .notSent
        }
        let outcome: Outcome
        if window.performKeyEquivalent(with: down) {
            outcome = .keyEquivalent
        } else if NSApp.mainMenu?.performKeyEquivalent(with: down) == true {
            outcome = .menu
        } else {
            window.sendEvent(down)
            outcome = .firstResponder
        }
        window.sendEvent(up)
        return outcome
    }

    static func type(_ text: String, in window: NSWindow) throws {
        for character in text.map(String.init) {
            window.sendEvent(try #require(event(.keyDown, 0, character, in: window)))
            window.sendEvent(try #require(event(.keyUp, 0, character, in: window)))
        }
    }

    static func hold(keyCode: UInt16, characters: String, times: Int, in window: NSWindow) throws {
        for _ in 0..<times {
            let made = try #require(event(.keyDown, keyCode, characters, isARepeat: true, in: window))
            NSApp.postEvent(made, atStart: true)
            let down = try #require(NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true))
            try #require(down.isARepeat && NSApp.currentEvent === down)
            if !window.performKeyEquivalent(with: down) { window.sendEvent(down) }
        }
        let up = try #require(event(.keyUp, keyCode, characters, in: window))
        NSApp.postEvent(up, atStart: true)
        window.sendEvent(try #require(NSApp.nextEvent(matching: .keyUp, until: nil, inMode: .default, dequeue: true)))
    }

    private static func event(_ type: NSEvent.EventType, _ keyCode: UInt16, _ characters: String,
                              isARepeat: Bool = false, in window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                         timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: isARepeat, keyCode: keyCode)
    }
}
