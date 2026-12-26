import AppKit
import Combine
import SwiftData

@MainActor
final class SavesBeforeQuitting {
    static let longest: TimeInterval = 5

    let leaving = PassthroughSubject<Void, Never>()
    var changes: ChangesBeingSaved?

    private let longest: TimeInterval
    private var savedAsTheWindowClosed: [PersistentIdentifier: Int]?
    private var asking: (saved: [PersistentIdentifier: Int], answer: @MainActor (Bool) -> Void)?
    private var limit: Timer?

    init(longest: TimeInterval = SavesBeforeQuitting.longest) {
        self.longest = longest
    }

    func theWindowIsClosing() {
        savedAsTheWindowClosed = changes?.savedOnEach
    }

    func asked(answer: @escaping @MainActor (Bool) -> Void) -> NSApplication.TerminateReply {
        guard let changes else { return .terminateNow }
        guard asking == nil else { return .terminateCancel }
        let saved = savedAsTheWindowClosed ?? changes.savedOnEach
        savedAsTheWindowClosed = nil
        DigitsKeys.leaveTheFieldBeingTypedIn()
        leaving.send()
        guard changes.areBeingSaved else {
            return changes.wereRefused(after: saved) ? .terminateCancel : .terminateNow
        }
        asking = (saved, answer)
        let limit = Timer(timeInterval: longest, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
        for mode in [RunLoop.Mode.common, .modalPanel] { RunLoop.main.add(limit, forMode: mode) }
        self.limit = limit
        Task {
            await changes.allSaved()
            settle()
        }
        return .terminateLater
    }

    private func settle() {
        guard let asking, let changes else { return }
        self.asking = nil
        limit?.invalidate()
        limit = nil
        asking.answer(!changes.wereRefused(after: asking.saved))
    }
}

@MainActor
final class QuittingOvation: NSObject, NSApplicationDelegate {
    let saves = SavesBeforeQuitting()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(aWindowIsClosing),
                                               name: NSWindow.willCloseNotification, object: nil)
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        let reply = saves.asked { quits in
            app.reply(toApplicationShouldTerminate: quits)
            if !quits { Self.showTheMainWindow(of: app) }
        }
        if reply == .terminateCancel { Self.showTheMainWindow(of: app) }
        return reply
    }

    @objc private func aWindowIsClosing(_ notification: Notification) {
        if Self.isTheMainWindow(notification.object as? NSWindow) { saves.theWindowIsClosing() }
    }

    private static func showTheMainWindow(of app: NSApplication) {
        app.windows.first(where: isTheMainWindow)?.makeKeyAndOrderFront(nil)
    }

    private static func isTheMainWindow(_ window: NSWindow?) -> Bool {
        window?.identifier?.rawValue == OvationBuild.mainWindowID
    }
}
