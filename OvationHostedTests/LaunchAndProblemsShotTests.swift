import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct LaunchAndProblemsShotTests {

    private static var outputDirectory: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"]
            ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    private static let window = CGSize(width: OvationWindow.minimumWidth, height: OvationWindow.minimumHeight)
    private static let at = Date(timeIntervalSinceReferenceDate: 10)

    private static func problemsWindow() -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        store.raise(kind: .foreignStore, subject: "first",
                    sentence: "The database belongs to another app.", now: at, ifOpenAndRead: .showAgain)
        store.raise(kind: .foreignStore, subject: "second",
                    sentence: "Last night's backup did not finish, so the newest copy is two days old.",
                    now: at, ifOpenAndRead: .showAgain)
        return RootView(presenter: LaunchPresenter(store: store), store: store, now: { at })
    }

    private static func launchScreen() -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        return RootView(presenter: LaunchPresenter(store: store), store: store, now: { at },
                        progress: LaunchProgress(now: { at }))
    }

    @Test("the window that lists problems and the launch screen are captured in light and in dark, or it says it captured nothing")
    func captureBothWindows() throws {
        #expect(throws: Never.self) { try Self.problemsWindow().inspect().find(text: "Problems") }
        #expect(throws: Never.self) { try Self.launchScreen().inspect().find(text: OvationBuild.displayName) }
        #expect(throws: Never.self) { try Self.launchScreen().inspect().find(text: "Starting") }

        guard let directory = Self.outputDirectory else {
            print("LAUNCH AND PROBLEMS SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var written: [String] = []
        for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            let problems = directory.appending(path: "problems-\(name).png")
            try OffscreenShot.capture(Self.problemsWindow(), size: Self.window, scheme: scheme, to: problems)
            let launch = directory.appending(path: "launch-\(name).png")
            try OffscreenShot.capture(Self.launchScreen(), size: Self.window, scheme: scheme, to: launch)
            written += [problems.lastPathComponent, launch.lastPathComponent]
        }
        for file in written {
            let size = try #require(try directory.appending(path: file).resourceValues(forKeys: [.fileSizeKey]).fileSize)
            #expect(size > 1_000, "\(file) is \(size) bytes, so it is a picture of nothing")
        }
        print("LAUNCH AND PROBLEMS SHOTS: wrote \(written.joined(separator: ", ")) into \(directory.path)")
    }
}
