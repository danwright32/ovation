import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import Ovation

/// ovation#615. A row answers a click anywhere on it, not only on its words.
///
/// Dan, 2026-09-28: the rail's rows only responded with the pointer over the
/// words. A plain style button hit tests only what its label paints, and a row
/// whose background is clear paints nothing to the right of its title, so a click
/// there went nowhere and said nothing.
///
/// EVERY CASE PRESSES WHERE THE WORDS ARE NOT, through a real window (`RealClick`),
/// because a view tree `tap()` calls the action directly and passes whether the
/// click would have landed or not. And the harness is shown to tell the two apart
/// before any row is judged by it: a plain button's empty end must NOT answer, or
/// a green here would mean only that every click lands (L1, L159).
///
/// EVERY CASE HAS A TIME LIMIT. On the CI runner this branch's macOS job went
/// silent for its whole hour in the hosted suite, twice, and this is the only
/// suite that sends mouse events. A real click that is never answered waits with
/// no deadline (L110), and a suite that hangs says nothing about which case did.
/// One minute is the smallest limit Swift Testing allows, and every case here
/// takes well under a second.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct WholeRowTests {

    /// A value a binding can write into and a test can read back.
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
        var binding: Binding<Value> { Binding(get: { self.value }, set: { self.value = $0 }) }
    }

    /// A row the way the defect drew one: words at the leading edge, the rest of
    /// its width clear.
    private static func row(_ words: String) -> some View {
        Text(words)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The one row's words and its clear end, in a 240 by 40 window.
    private static let onTheWords = NSPoint(x: 14, y: 20)
    private static let atTheClearEnd = NSPoint(x: 234, y: 20)

    private static func hostRow(_ button: some View) -> NSWindow {
        RealClick.host(button, size: CGSize(width: 240, height: 40))
    }

    // MARK: the harness can see the defect

    @Test("a plain button's words answer a real click, so the harness delivers one")
    func aplainButtonsWordsAnswer() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))

        try RealClick.click(at: Self.onTheWords, in: window)

        #expect(pressed == 1, "a click on the words did nothing, so no case below can be believed. \(RealClick.said)")
    }

    @Test("and its clear end does not, which is the defect this suite exists to catch")
    func aplainButtonsClearEndDoesNotAnswer() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))

        try RealClick.click(at: Self.atTheClearEnd, in: window)

        #expect(pressed == 0, "the clear end answered, so this harness cannot see the defect. \(RealClick.said)")
        // The words in the same window answer, so the 0 above was a click that arrived.
        try RealClick.click(at: Self.onTheWords, in: window)
        #expect(pressed == 1, "the words did not answer either, so the clear end's 0 measured nothing. \(RealClick.said)")
    }

    /// BOTH HALVES OF A CLICK ARE DISPATCHED, NEVER LEFT BEHIND. The click is posted
    /// to the event queue and the application dispatches it (review of #644), so a
    /// half left on the queue would reach whatever the next click lands on.
    @Test("a click leaves neither half of itself on the event queue")
    func aclickLeavesNothingQueued() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))

        try RealClick.click(at: Self.onTheWords, in: window)
        try RealClick.click(at: Self.atTheClearEnd, in: window)

        #expect(pressed == 1, "the click on the words was not answered, so nothing here was dispatched. \(RealClick.said)")
        Self.expectNothingQueued()
    }

    /// A CLICK SAYS WHAT IT WAS MADE UNDER, since a press count of 0 on a runner
    /// nobody can watch cannot otherwise say why.
    @Test("a click records the facts at its press, and a case can print them")
    func aclickRecordsItsFacts() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        #expect(RealClick.record.isEmpty, "hosting a window did not start a new record")

        try RealClick.click(at: Self.onTheWords, in: window)

        let facts = try #require(RealClick.record.last, "the click recorded nothing")
        #expect(RealClick.record.count == 1)
        #expect(facts.inFlight == 1, "one click alone counted \(facts.inFlight) in flight")
        #expect(facts.pressForThisWindow, "the press was addressed to another window: \(facts)")
        #expect(facts.pressReachedWindow == true, "the press did not reach the window: \(facts)")
        #expect(facts.hit != "none", "the hit test found no view on the words: \(facts)")
        #expect(facts.sinceHosted > 0 && facts.sinceHosted < 60,
                "the time since hosting was not measured from the hosting: \(facts)")
        // Hosting has already waited for the window to be ready.
        #expect(facts.waitedToBeReady >= 0 && facts.waitedToBeReady < RealClick.readyDeadline,
                "the wait for the window to be ready was not measured: \(facts)")
        #expect(facts.pressReachedView == true, "the press did not reach the hosting view: \(facts)")
        #expect(RealClick.inFlight == 0, "a finished click is still counted in flight")
        #expect(RealClick.said.contains("clicks in flight 1") && RealClick.said.contains("of 1 clicks posted"),
                "what a case prints does not carry the facts: \(RealClick.said)")
        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
    }

    private static func expectNothingQueued() {
        let left = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: .distantPast,
                                   inMode: .default, dequeue: false)
        #expect(left == nil, "a \(left.map { "\($0.type)" } ?? "") was left on the queue")
    }

    /// The one row's window, for a case that needs a window AppKit treats differently.
    private static let rowFrame = NSRect(x: 0, y: 0, width: 240, height: 40)

    /// A PRESS ON A WINDOW THAT IS NOT KEY ONLY MAKES IT KEY, where the test app is
    /// the active one, and the button under it never hears it. So a click that
    /// cannot reach a key window is not posted at all, and says so by name: never
    /// a press count of 0, and never a silent pass for a case expecting 0.
    @Test("a click into a window that cannot be key is not posted, and is reported as not delivered")
    func aclickIntoAWindowThatCannotBeKeyIsNotDelivered() {
        var pressed = 0
        // No borderless window can be key.
        let window = RealClick.host(Button { pressed += 1 } label: { Self.row("Invoices") }.buttonStyle(.plain),
                                    size: Self.rowFrame.size,
                                    in: HostedWindow(contentRect: Self.rowFrame, styleMask: [.borderless],
                                                     backing: .buffered, defer: false))

        let error = #expect(throws: RealClick.NotDelivered.self) {
            try RealClick.click(at: Self.onTheWords, in: window, as: Self.anActiveApp)
        }

        let said = error.map { "\($0)" } ?? ""
        #expect(said.contains("was not delivered") && said.contains("was not key"),
                "the report does not say the window was not key: \(said)")
        #expect(said.contains("app active"), "the report does not say whether the app was active: \(said)")
        #expect(pressed == 0, "a click reported as not delivered was answered")
        Self.expectNothingQueued()
    }

    /// A window that says it can be key and never becomes it, so the wait runs to
    /// its deadline.
    private final class NeverKeyWindow: HostedWindow {
        override var canBecomeKey: Bool { true }
        override func makeKey() {}
        override func makeKeyAndOrderFront(_ sender: Any?) {}
    }

    @Test("a click into a window that never takes key waits out its deadline, and is reported as not delivered")
    func aclickIntoAWindowThatNeverTakesKeyIsNotDelivered() {
        var pressed = 0
        let window = RealClick.host(Button { pressed += 1 } label: { Self.row("Invoices") }.buttonStyle(.plain),
                                    size: Self.rowFrame.size,
                                    in: NeverKeyWindow(contentRect: Self.rowFrame, styleMask: [.titled],
                                                       backing: .buffered, defer: false))
        let briefly = RealClick.Conditions(screenLocked: false, appActive: true, keyWithin: 0.05)

        let error = #expect(throws: RealClick.NotDelivered.self) {
            try RealClick.click(at: Self.onTheWords, in: window, as: briefly)
        }

        let said = error.map { "\($0)" } ?? ""
        #expect(said.contains("was not key after waiting"), "the report does not say it waited: \(said)")
        #expect(pressed == 0, "a click reported as not delivered was answered")
        Self.expectNothingQueued()
    }

    /// What a click is made under where the key rule must hold.
    private static let anActiveApp = RealClick.Conditions(screenLocked: false, appActive: true)

    /// A window whose key status lands a run loop pass after it is asked for, the
    /// way AppKit hands key from one window of the app to another, and which
    /// records whether it was key when a press reached it.
    private final class LateKeyWindow: HostedWindow {
        var key = false
        var keyAtPress: Bool?
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { key }
        // On the run loop and never the main queue: a case runs inside a block on
        // the main queue, so a block queued behind it waits until the case ends.
        // AppKit is handed key for real before the window says it is key, or
        // another window stays AppKit's key window and a press here only makes
        // this one key (ovation#1050).
        override func makeKey() {
            RunLoop.main.perform {
                super.makeKey()
                self.key = true
            }
        }
        override func sendEvent(_ event: NSEvent) {
            if event.type == .leftMouseDown { keyAtPress = key }
            super.sendEvent(event)
        }
    }

    /// The case on the runner: the window lost key once it was hosted, as when the
    /// case before closes its own and AppKit hands key to another window. That
    /// other window is a real one here, made key after this one was hosted, so
    /// the click is answered only where the window takes key from AppKit for real
    /// (ovation#1050).
    @Test("a click into a window that lost key waits for its key to land before pressing")
    func aclickWaitsForKeyToLand() throws {
        var pressed = 0
        let late = LateKeyWindow(contentRect: Self.rowFrame, styleMask: [.titled], backing: .buffered, defer: false)
        _ = RealClick.host(Button { pressed += 1 } label: { Self.row("Invoices") }.buttonStyle(.plain),
                           size: Self.rowFrame.size, in: late)
        let other = Self.hostRow(Text("Elsewhere"))
        late.key = false
        if NSApp.isActive {
            #expect(NSApp.keyWindow === other, "the other window did not take key, so nothing here was taken from it")
        }

        try RealClick.click(at: Self.onTheWords, in: late, as: Self.anActiveApp)

        #expect(late.keyAtPress == true, "the press reached the window while it was not key")
        if NSApp.isActive {
            #expect(NSApp.keyWindow === late, "the window said it was key while AppKit's key window was another")
        }
        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
    }

    /// The same on real windows. Only where the test app is active does AppKit
    /// make one of its windows key, so only there can key be asked after.
    @Test("a click waits for its window to take key back from another window, and is answered")
    func aclickWaitsForItsWindowToBeKey() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        _ = Self.hostRow(Text("Elsewhere"))
        #expect(!window.isKeyWindow, "the other window did not take key, so nothing here was waited for")

        try RealClick.click(at: Self.onTheWords, in: window)

        if NSApp.isActive {
            #expect(window.isKeyWindow, "the click was posted to a window that was not key")
        }
        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
    }

    @Test("a click on a locked screen is not posted, and is reported as not measured")
    func aclickOnALockedScreenIsNotMeasured() {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))

        let error = #expect(throws: RealClick.NotDelivered.self) {
            try RealClick.click(at: Self.onTheWords, in: window, as: RealClick.Conditions(screenLocked: true, appActive: NSApp.isActive))
        }

        let said = error.map { "\($0)" } ?? ""
        #expect(said.contains("the screen is locked") && said.contains("not measured"),
                "the report does not say the screen was locked: \(said)")
        #expect(pressed == 0, "a click on a locked screen was answered")
        Self.expectNothingQueued()
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// What a click is made under where its window is ready only once `seconds`
    /// have passed from the first time the harness asks, however long the run
    /// loop is spun before then. The clock starts at that first question, so it
    /// starts inside the wait the harness measures, never before it.
    private static func ready(after seconds: TimeInterval) -> RealClick.Conditions {
        let start = Box<TimeInterval?>(nil)
        return RealClick.Conditions(screenLocked: false, appActive: NSApp.isActive, notReady: { _ in
            let from = start.value ?? now
            start.value = from
            return now - from >= seconds ? nil : "it was held back by the case"
        })
    }

    /// A WINDOW THAT IS NOT READY DROPS A PRESS (ovation#922). So hosting waits on
    /// the window being ready, never on a fixed time.
    @Test("hosting waits for its window to be ready, however long that takes")
    func hostingWaitsForTheWindowToBeReady() {
        let start = Self.now
        _ = RealClick.host(Text("Invoices"), size: Self.rowFrame.size, as: Self.ready(after: 0.3))

        #expect(Self.now - start >= 0.3, "hosting returned before its window was ready")
    }

    @Test("a click into a window that is not ready yet waits for it, and is answered")
    func aclickWaitsForItsWindowToBeReady() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        let start = Self.now

        try RealClick.click(at: Self.onTheWords, in: window, as: Self.ready(after: 0.2))

        #expect(Self.now - start >= 0.2, "the click was pressed before its window was ready")
        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
        let facts = try #require(RealClick.record.last, "the click recorded nothing")
        #expect(facts.waitedToBeReady >= 0.2, "the wait for the window to be ready was not recorded: \(facts)")
    }

    @Test("a click into a window that never becomes ready is not posted, and is reported as not delivered")
    func aclickIntoAWindowThatNeverBecomesReadyIsNotDelivered() {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        let never = RealClick.Conditions(screenLocked: false, appActive: NSApp.isActive, readyWithin: 0.05,
                                         notReady: { _ in "it was held back by the case" })

        let error = #expect(throws: RealClick.NotDelivered.self) {
            try RealClick.click(at: Self.onTheWords, in: window, as: never)
        }

        let said = error.map { "\($0)" } ?? ""
        #expect(said.contains("was not delivered") && said.contains("was not ready")
                    && said.contains("it was held back by the case"),
                "the report does not say what the window was not ready for: \(said)")
        #expect(pressed == 0, "a click reported as not delivered was answered")
        Self.expectNothingQueued()
    }

    /// A window that takes presses itself but keeps the first `dropping` of them
    /// from its views, the way the runner's key window kept the first press of a
    /// run from its hosting view (ovation#1069).
    private final class DroppingWindow: HostedWindow {
        var dropping: Int
        init(dropping: Int) {
            self.dropping = dropping
            super.init(contentRect: WholeRowTests.rowFrame, styleMask: [.titled, .closable],
                       backing: .buffered, defer: false)
        }
        override func sendEvent(_ event: NSEvent) {
            switch event.type {
            case .leftMouseDown where dropping > 0: return
            case .leftMouseUp where dropping > 0: dropping -= 1; return
            default: super.sendEvent(event)
            }
        }
    }

    @Test("a click into a window whose view drops its first presses waits until its view takes one, and is answered")
    func aclickWaitsForItsViewToTakePresses() throws {
        var pressed = 0
        let window = DroppingWindow(dropping: 2)
        _ = RealClick.host(Button { pressed += 1 } label: { Self.row("Invoices") }.buttonStyle(.plain),
                           size: Self.rowFrame.size, in: window)

        try RealClick.click(at: Self.onTheWords, in: window)

        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
        let facts = try #require(RealClick.record.last, "the click recorded nothing")
        // At least the two the window kept: a view just hosted can lose more of its own.
        #expect(facts.pressesLostBeforeReady >= 2,
                "the presses its view lost before it took one were not recorded: \(facts)")
        #expect(RealClick.said.contains("\(facts.pressesLostBeforeReady) presses lost before its view took one"),
                "what a case prints does not say presses were lost: \(RealClick.said)")
        Self.expectNothingQueued()
    }

    /// A sweep prints only its last click's facts, and the probe's losses sit on
    /// the first, so the tally a failing case prints carries them itself.
    @Test("what a case prints after a sweep names the presses its view lost before it took one")
    func aSweepsTallyNamesTheProbesLost() throws {
        let window = DroppingWindow(dropping: 2)
        _ = RealClick.host(Button {} label: { Self.row("Invoices") }.buttonStyle(.plain),
                           size: Self.rowFrame.size, in: window)

        try RealClick.sweep(x: 14, in: window) {}

        let lost = try #require(RealClick.record.first, "the sweep recorded nothing").pressesLostBeforeReady
        #expect(RealClick.record.count > 3, "the sweep made too few clicks to print only its last")
        #expect(lost >= 2, "the probe presses the window kept were not recorded")
        #expect(RealClick.said.contains("\(lost) probe presses lost before its view took one"),
                "what a case prints does not name the probe presses lost: \(RealClick.said)")
    }

    /// The probe presses a control of the harness's own, never one of the case's,
    /// even where the case's control covers the whole window.
    @Test("the presses that prove a view takes presses never reach the case's own controls")
    func theProbeNeverPressesTheCasesControl() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain))
        let probe = try #require((window.contentView as? RealClick.CountsPresses)?.probe,
                                 "the window does not hold the harness's hosting view")

        try RealClick.click(at: NSPoint(x: 120, y: 20), in: window)

        #expect(probe.answered >= 1, "no probe was answered, so nothing here was proved")
        #expect(pressed == 1, "a control covering the window was pressed \(pressed) times by one click")
    }

    @Test("a click into a window whose view never takes a press is not posted, and is reported as not delivered")
    func aclickIntoAWindowWhoseViewNeverTakesAPressIsNotDelivered() {
        var pressed = 0
        let window = DroppingWindow(dropping: .max)
        _ = RealClick.host(Button { pressed += 1 } label: { Self.row("Invoices") }.buttonStyle(.plain),
                           size: Self.rowFrame.size, in: window)
        let soon = RealClick.Conditions(screenLocked: false, appActive: NSApp.isActive, readyWithin: 0.1)

        let error = #expect(throws: RealClick.NotDelivered.self) {
            try RealClick.click(at: Self.onTheWords, in: window, as: soon)
        }

        let said = error.map { "\($0)" } ?? ""
        #expect(said.contains("was not delivered") && said.contains("its view never took a press"),
                "the report does not say the view took no press: \(said)")
        #expect(!said.contains("AppKit made no mouse event"),
                "the report names probe presses AppKit refused where it refused none: \(said)")
        #expect(pressed == 0, "a click reported as not delivered was answered")
        #expect(RealClick.record.isEmpty, "a click that was not posted was recorded as posted")
        Self.expectNothingQueued()
    }

    /// What a click is made under where AppKit makes no probe press for the first
    /// `refusing` asked for, counting in `refused` the ones it did not make and in
    /// `made` the ones it did.
    private static func probesRefused(first refusing: Int, readyWithin: TimeInterval = RealClick.readyDeadline,
                                      refused: Box<Int>, made: Box<Int>) -> RealClick.Conditions {
        RealClick.Conditions(screenLocked: false, appActive: NSApp.isActive, readyWithin: readyWithin,
                             probeEvent: { type, point, window in
            if type == .leftMouseDown {
                if refused.value < refusing {
                    refused.value += 1
                    return nil
                }
                made.value += 1
            }
            return RealClick.mouseEvent(type, at: point, in: window)
        })
    }

    @Test("a click whose probe presses AppKit never made says none was sent, and how many AppKit refused")
    func aclickWhoseProbesAppKitRefusedSaysNoneWasSent() {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        let refused = Box(0), made = Box(0)
        let never = Self.probesRefused(first: .max, readyWithin: 0.1, refused: refused, made: made)

        let error = #expect(throws: RealClick.NotDelivered.self) {
            try RealClick.click(at: Self.onTheWords, in: window, as: never)
        }

        let said = error.map { "\($0)" } ?? ""
        #expect(made.value == 0 && refused.value > 0, "the case's conditions did not refuse every probe press")
        // Anchored on the words before the count, so "10 probe presses" cannot pass for 0.
        #expect(said.contains("never took a press: 0 probe presses were sent to its probe control"),
                "the report counts presses AppKit never made as sent: \(said)")
        #expect(said.contains("\(refused.value) more were not sent, because AppKit made no mouse event for them"),
                "the report does not say how many probe presses AppKit refused to make: \(said)")
        #expect(pressed == 0, "a click reported as not delivered was answered")
        Self.expectNothingQueued()
    }

    @Test("the probe presses a click records as lost are only ones that were posted")
    func probePressesAppKitRefusedAreNotCountedAsLost() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        let refused = Box(0), made = Box(0)

        try RealClick.click(at: Self.onTheWords, in: window,
                            as: Self.probesRefused(first: 3, refused: refused, made: made))

        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
        #expect(refused.value == 3, "the case's conditions refused \(refused.value) probe presses, not 3")
        let facts = try #require(RealClick.record.last, "the click recorded nothing")
        #expect(facts.pressesLostBeforeReady == made.value - 1, """
            \(made.value) probe presses were posted and the last was answered, so \(made.value - 1) were lost, \
            but the click recorded \(facts.pressesLostBeforeReady): \(facts)
            """)
        Self.expectNothingQueued()
    }

    /// A PRESS SOON AFTER A WINDOW BECOMES KEY IS TAKEN AS THE CLICK THAT MADE IT
    /// KEY where the test app is active, and never reaches the button. A window
    /// becomes key only where the app is active, so the case says it became key.
    @Test("a click into a window that became key moments ago waits until it has been key long enough")
    func aclickWaitsForItsWindowToSettleAsKey() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(.plain))
        let start = Self.now
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)

        try RealClick.click(at: Self.onTheWords, in: window)

        #expect(Self.now - start >= RealClick.keySettle,
                "the click was pressed \(Self.now - start) s after its window became key")
        #expect(pressed == 1, "the click was not answered. \(RealClick.said)")
        let facts = try #require(RealClick.record.last, "the click recorded nothing")
        #expect(facts.sinceKey.map { $0 >= RealClick.keySettle } == true,
                "the time since the window became key was not recorded: \(facts)")
    }

    // MARK: the component

    @Test("a button styled WholeTarget answers on its clear end")
    func wholeTargetAnswersOnItsClearEnd() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Invoices") }
            .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 5))))

        try RealClick.click(at: Self.atTheClearEnd, in: window)

        #expect(pressed == 1, "the clear end did not answer. \(RealClick.said)")
    }

    /// WHAT THE ROW ALLOWS IS UNCHANGED (ovation#615): a disabled row takes a click
    /// anywhere on it and does nothing, as it did on its words before.
    @Test("and a disabled one still does nothing, wherever it is pressed")
    func aDisabledWholeTargetDoesNothing() throws {
        var pressed = 0
        let window = Self.hostRow(Button { pressed += 1 } label: { Self.row("Expenses") }
            .buttonStyle(WholeTarget()).disabled(true))

        try RealClick.click(at: Self.atTheClearEnd, in: window)
        try RealClick.click(at: Self.onTheWords, in: window)

        #expect(pressed == 0, "a disabled row answered. \(RealClick.said)")
    }

    /// A word that draws its own disabled color, as the design records' grayed
    /// words do, is not faded on top of it, and is still not pressable.
    @Test("a disabled WholeTarget that draws its own disabled color keeps it, and still does nothing")
    func anUnfadedDisabledWholeTarget() throws {
        var pressed = 0
        let word = Button { pressed += 1 } label: { Self.row("Delete it") }
            .buttonStyle(WholeTarget(fadesWhenDisabled: false))
            .foregroundStyle(Color.black)
            .disabled(true)
        let window = Self.hostRow(word)

        try RealClick.click(at: Self.atTheClearEnd, in: window)
        try RealClick.click(at: Self.onTheWords, in: window)

        #expect(pressed == 0, "a disabled row answered. \(RealClick.said)")
        #expect(try Self.darkest(word) < 0.2, "the disabled word was faded")
    }

    /// The control: the same word left to fade is drawn lighter, so the darkness
    /// above is the style's doing and not the picture's.
    @Test("a disabled WholeTarget left to fade is drawn lighter")
    func aFadedDisabledWholeTarget() throws {
        let word = Button {} label: { Self.row("Delete it") }
            .buttonStyle(WholeTarget())
            .foregroundStyle(Color.black)
            .disabled(true)
        #expect(try Self.darkest(word) > 0.3, "the disabled word was not faded")
    }

    /// The darkest any pixel of the row is drawn, 0 black and 1 white.
    private static func darkest(_ view: some View) throws -> CGFloat {
        let size = CGSize(width: 240, height: 40)
        let url = FileManager.default.temporaryDirectory
            .appending(path: "whole-target-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try OffscreenShot.capture(view.background(Color.white), size: size, scheme: .light, to: url)
        let bitmap = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        var darkest: CGFloat = 1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                darkest = min(darkest, max(color.redComponent, color.greenComponent, color.blueComponent))
            }
        }
        return darkest
    }

    // MARK: the rows in the app

    /// Where the rail's words start and where its rows end, from the rail's own
    /// width and inset, so a change to either moves these with it.
    private static let railWords = RailFoot.railInset + 16
    private static let railRowEnd = OvationWindow.railWidth - RailFoot.railInset - 4

    /// Every destination the rail's rows reach from clicks down one line.
    private static func railReached(atX x: CGFloat) throws -> Set<Destination> {
        let shell = ShellPresenter(selected: .roster, rosterHasWork: { true })
        let roster = RosterPresenter(clients: [Client(name: "Client 0", taxStatus: .neverRecorded)],
                                     write: { _, _ in })
        let view = ShellView(shell: shell, roster: roster,
                             problems: ProblemsStore(journal: InMemoryProblemsJournal()),
                             now: { Date(timeIntervalSince1970: 1_790_000_000) })
        let window = RealClick.host(view, size: CGSize(width: 1100, height: 720))
        var reached: Set<Destination> = []
        // The title bar, the card and the rows, and not the foot, whose words
        // are controls of their own.
        try RealClick.sweep(x: x, in: window, toTop: 360) { reached.insert(shell.selected) }
        return reached
    }

    /// The case Dan reported: a row that is not the current destination has a
    /// clear background, and it did not answer beside its title.
    @Test("the rail's rows answer a click at their far end")
    func theRailRowsAnswerAtTheirFarEnd() throws {
        let reached = try Self.railReached(atX: Self.railRowEnd)

        #expect(reached.isSuperset(of: [.invoices, .clients]), "reached only \(reached). \(RealClick.said)")
    }

    @Test("and on their words, so the line the far end is swept on is the rows' line")
    func theRailRowsAnswerOnTheirWords() throws {
        let reached = try Self.railReached(atX: Self.railWords)

        #expect(reached.isSuperset(of: [.invoices, .clients]), "reached only \(reached). \(RealClick.said)")
    }

    /// The names column's own scroll view: the one at the window's leading edge,
    /// as wide as the column.
    private static func namesScrollView(in window: NSWindow) -> NSScrollView? {
        func all(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all)
        }
        guard let content = window.contentView else { return nil }
        return all(content).first { scroll in
            let frame = scroll.convert(scroll.bounds, to: nil)
            return abs(frame.minX) < 1 && abs(frame.width - ClientsView.namesWidth) < 2
        }
    }

    /// A ROW'S FAR END IS WHERE ITS SCROLL BAR STARTS, wherever the Mac shows one
    /// (review of #644). On the CI runner, which has no trackpad, macOS shows legacy
    /// scroll bars that take the column's last points, and a sweep 8 points inside
    /// the column landed on the scroll bar's knob track: `NSScroller trackKnob:`
    /// took 234 of 250 releases and no name answered (run 37028281459). This Mac
    /// shows overlay scroll bars, which take no room, so the same line was on the
    /// rows here and the case passed. So the case runs under BOTH styles, set on the
    /// column's own scroll view, and sweeps inside the scroll bar the style draws,
    /// which makes the runner's condition reproducible on every Mac.
    @Test("a name on the Clients screen answers a click at the far end of its row, beside an overlay scroll bar")
    func aclientNameAnswersBesideAnOverlayScrollBar() throws {
        try Self.clientNamesAnswerAtTheirFarEnd(beside: .overlay)
    }

    /// The runner's own condition, reproduced on every Mac.
    @Test("and beside a legacy scroll bar, which takes the column's last points")
    func aclientNameAnswersBesideALegacyScrollBar() throws {
        try Self.clientNamesAnswerAtTheirFarEnd(beside: .legacy)
    }

    private static func clientNamesAnswerAtTheirFarEnd(beside style: NSScroller.Style) throws {
        let (clients, _) = try ClientsViewTests.population()
        let chosen = Box<UUID?>(try ClientsViewTests.id(of: "Harborlight Ballet", in: clients))
        let view = ClientsView(presenter: ClientsPresenter(clients: clients),
                               selected: chosen.binding)
        let window = RealClick.host(view, size: CGSize(width: 1100, height: 1000))
        let scroll = try #require(namesScrollView(in: window),
                                  "no scroll view at the names column, so the scroll bar it draws is unknown")
        scroll.scrollerStyle = style
        window.layoutIfNeeded()
        #expect(scroll.scrollerStyle == style, "the names column did not keep the scroll bar style it was given")

        let x = ClientsView.namesWidth
            - NSScroller.scrollerWidth(for: .regular, scrollerStyle: scroll.scrollerStyle) - 8

        // THE LINE IS ON THE ROWS, NEVER THE SCROLL BAR, checked before any click: a
        // sweep that lands on a scroll bar measures the scroll bar (L237).
        let content = try #require(window.contentView)
        let onTheScroller = stride(from: CGFloat(1), to: content.bounds.height, by: 4).filter { fromTop in
            content.hitTest(content.convert(NSPoint(x: x, y: content.bounds.height - fromTop), from: nil))
                is NSScroller
        }
        #expect(onTheScroller.isEmpty,
                "the sweep at x \(x) lands on the scroll bar at \(onTheScroller.count) points")

        var reached: Set<UUID> = []
        let sent = try RealClick.sweep(x: x, in: window, step: 4) {
            if let id = chosen.value { reached.insert(id) }
        }

        // Three of the 31 draw a held figure at that end, and a click on a figure
        // answered even before; the rest are the rows whose far end was dead. A
        // failure says how many releases something else took, which is how the
        // scroll bar was found, and what the clicks were given.
        #expect(reached.count >= 20, """
            only \(reached.count) names answered at the far end at x \(x); \
            \(sent.releasesTaken) of \(sent.clicks) releases were taken before the click \
            could deliver them, in a content area of \(content.bounds.size), window key \
            \(window.isKeyWindow), app active \(NSApp.isActive). \(RealClick.said)
            """)
    }

    /// The list is as wide as its widest entry or its minimum, and a short entry
    /// is a row of that list: a click to the right of its words is on it.
    @Test("a popup list's short entries answer a click at the list's far edge")
    func apopupsEntriesAnswerAtTheListsEdge() throws {
        var taken: Set<String> = []
        var asked = 0
        let list = PopupList(choices: [PopupList.Choice(id: "rush", says: "Rush")],
                             whenEmpty: .init(says: "There are no types yet."),
                             asks: "New type...", ask: { asked += 1 },
                             choose: { taken.insert($0.id) })
        let window = RealClick.host(list, size: CGSize(width: 186, height: 120))

        try RealClick.sweep(x: 180, in: window, step: 2) {}

        #expect(taken == ["rush"], "the choice did not answer at the list's edge. \(RealClick.said)")
        #expect(asked > 0, "the trailing entry did not answer at the list's edge. \(RealClick.said)")
    }

    @Test("and on their words, so the edge is swept across the entries")
    func apopupsEntriesAnswerOnTheirWords() throws {
        var taken: Set<String> = []
        var asked = 0
        let list = PopupList(choices: [PopupList.Choice(id: "rush", says: "Rush")],
                             whenEmpty: .init(says: "There are no types yet."),
                             asks: "New type...", ask: { asked += 1 },
                             choose: { taken.insert($0.id) })
        let window = RealClick.host(list, size: CGSize(width: 186, height: 120))

        try RealClick.sweep(x: 22, in: window, step: 2) {}

        #expect(taken == ["rush"], "the choice did not answer on its words. \(RealClick.said)")
        #expect(asked > 0, "the trailing entry did not answer on its words. \(RealClick.said)")
    }
}
