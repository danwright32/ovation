import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#1043, ovation#1050. A window a case put up is closed however the case
/// ends, and a window a case leaves open any other way fails that case by name.
///
/// Each case runs a planted case through `HostedWindows.run`, the same scope
/// `.leavesNoWindow` gives every hosted case, so what the guard records is caught
/// here as a known issue rather than failing this suite, and a guard that records
/// nothing fails it.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct HostedWindowsTests {

    private struct Planted: Error {}

    private static func window() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 40), styleMask: [.titled],
                 backing: .buffered, defer: false)
    }

    @Test("a window a case put up is closed once the case ends")
    func aWindowPutUpIsClosed() async throws {
        var hosted: NSWindow?
        try await HostedWindows.run("the planted case") {
            hosted = HostedWindows.offscreen(Self.window())
            #expect(hosted?.isVisible == true, "the window was never put up, so its closing proves nothing")
        }
        #expect(hosted?.isVisible == false, "the window was still open after its case ended")
    }

    @Test("a window a case put up is closed when the case throws before closing it")
    func aWindowPutUpIsClosedWhenTheCaseThrows() async throws {
        var hosted: NSWindow?
        await #expect(throws: Planted.self) {
            try await HostedWindows.run("the planted case") {
                hosted = HostedWindows.offscreen(Self.window())
                throw Planted()
            }
        }
        #expect(hosted != nil, "the planted case put nothing up")
        #expect(hosted?.isVisible == false, "a case that threw left its window open")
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
