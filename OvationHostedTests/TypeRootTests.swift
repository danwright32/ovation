import AppKit
import SwiftUI
import Testing
@testable import Ovation

@MainActor
private enum PopoverReading {
    static var isTheBodyStyle: Bool?
}

private struct PopoverProbe: View {
    @Environment(\.font) private var font

    var body: some View {
        Text("probe")
            .onAppear { PopoverReading.isTheBodyStyle = font == OvationType.body.font }
    }
}

private struct WindowWithAPopover: View {
    @State private var isOpen = true

    var body: some View {
        Text("anchor")
            .popover(isPresented: $isOpen) { PopoverProbe().padding() }
            .frame(width: 300, height: 200)
            .typeRoot()
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TypeRootTests {

    private static let sentence = "Last night's backup did not finish, so the newest copy is two days old."

    private static func width(_ view: some View) -> CGFloat {
        NSHostingController(rootView: view.fixedSize())
            .sizeThatFits(in: CGSize(width: 2000, height: 2000)).width
    }

    private static func inTheBodyStyle(_ says: String) throws -> CGFloat {
        (says as NSString).size(withAttributes: [.font: try #require(OvationType.body.resolved())]).width
    }

    @Test("a text given no style is drawn in the list's body style under a window's root")
    func aBareTextUnderTheRoot() throws {
        let rooted = Self.width(Text(Self.sentence).typeRoot())
        let body = try Self.inTheBodyStyle(Self.sentence)
        let system = Self.width(Text(Self.sentence))
        #expect(abs(Double(rooted) - Double(body)) < 1, "under the root it is \(rooted) wide, and Archivo makes it \(body)")
        #expect(abs(Double(system) - Double(body)) > 5,
                "with no root it is \(system) wide, too near Archivo's \(body) for this sentence to tell the two fonts apart")
    }

    @Test("a screen drawn outside a window, as a test or a score draws it, gives a bare text the body style too")
    func aBareTextOnAScreen() throws {
        let onAScreen = Self.width(Text(Self.sentence).ovationAppearance())
        let body = try Self.inTheBodyStyle(Self.sentence)
        #expect(abs(Double(onAScreen) - Double(body)) < 1, "on a screen it is \(onAScreen) wide, and Archivo makes it \(body)")
    }

    @Test("the problems window's sentences, which carry no style, are drawn in the body style as the app roots them")
    func theProblemsWindowsSentences() throws {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        store.raise(kind: .foreignStore, subject: "first", sentence: Self.sentence,
                    now: Date(timeIntervalSinceReferenceDate: 10), ifOpenAndRead: .showAgain)
        let list = Self.width(ProblemsListView(problems: store.open).ovationAppearance())
        let body = try Self.inTheBodyStyle(Self.sentence)
        #expect(abs(Double(list) - Double(body)) < 1, "the list is \(list) wide, and its sentence in Archivo is \(body)")
    }

    @Test("a popover a window opens draws a bare text in the window's body style")
    func aPopoverInheritsTheRoot() {
        PopoverReading.isTheBodyStyle = nil
        let window = HostedWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: WindowWithAPopover())
        HostedWindows.offscreen(window)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let until = Date().addingTimeInterval(5)
        while PopoverReading.isTheBodyStyle == nil, Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        for other in NSApp.windows where other !== window && other.className.contains("Popover") {
            other.close()
        }
        #expect(PopoverReading.isTheBodyStyle == true,
                "the popover's text read \(String(describing: PopoverReading.isTheBodyStyle)): nil means it never opened, so nothing was measured")
    }

    @Test("the notes under a menu entry that cannot run are drawn in the list's menu note style")
    func theMenuNotes() throws {
        let entries = (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }
        let notes = entries.compactMap { entry -> NSFont? in
            guard let title = entry.attributedTitle, title.length > 0 else { return nil }
            return title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        }
        #expect(!notes.isEmpty,
                "no menu entry carries a font of its own, so no note was measured. This host opens no store and no invoice, which is when the notes are drawn.")
        let wanted = try #require(OvationType.menuNote.resolved())
        for font in notes {
            #expect(font.fontName == wanted.fontName && Double(font.pointSize) == Double(wanted.pointSize),
                    "a menu note is drawn in \(font.fontName) at \(font.pointSize), not \(wanted.fontName) at \(wanted.pointSize)")
        }
    }
}
