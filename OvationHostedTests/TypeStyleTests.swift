import AppKit
import SwiftUI
import Testing
@testable import Ovation

/// The text styles inside the running app: each heading draws in the bundled face
/// at the line height its design gives it, and the system fallback SwiftUI would
/// take in silence is told apart from the face.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct TypeStyleTests {

    private static func size(_ view: some View) -> CGSize {
        NSHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 2000, height: 2000))
    }

    @Test("the app carries every face the styles name", arguments: OvationType.allCases)
    func everyStyleResolvesInTheApp(_ style: OvationType) throws {
        let font = try #require(style.resolved(), "the app found no font named \(style.postScriptName)")
        #expect(font.familyName == style.face.family)
    }

    @Test("a heading's line is the design's multiple of its size tall",
          arguments: [OvationType.pageTitle, .headName, .panelTitle, .outcome])
    func headingLineHeight(_ style: OvationType) {
        let height = Self.size(Text("Invoices").typeStyle(style)).height
        #expect(abs(height - style.size * style.lineHeight) <= 0.5,
                "\(style) is \(height) tall, not \(style.size * style.lineHeight)")
    }

    /// The control: SwiftUI draws a name it cannot find in a fallback face without
    /// a word, so only resolving the name, as every style does, sees it.
    @Test("a font name SwiftUI cannot find is drawn in another face without a word")
    func theSilentFallback() {
        let missing = Self.size(Text("Invoices").font(.custom("InstrumentSerif-Absent", fixedSize: 29))).width
        let bundled = Self.size(Text("Invoices").font(OvationType.pageTitle.font)).width
        #expect(missing > 0, "the missing name drew nothing")
        #expect(abs(missing - bundled) > 2, "the fallback is as wide as the bundled heading: \(missing)")
        #expect(NSFont(name: "InstrumentSerif-Absent", size: 29) == nil)
    }
}
