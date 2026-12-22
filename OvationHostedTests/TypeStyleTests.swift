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

    @Test("a signature's words are drawn in the text face, and its italic and bold runs differ from plain")
    func signatureRuns() {
        func width(bold: Bool, italic: Bool) -> CGFloat {
            var words = AttributedString("Warm regards, Avery")
            words.font = OvationType.signature(size: 12.5, bold: bold, italic: italic)
            return Self.size(Text(words)).width
        }
        var system = AttributedString("Warm regards, Avery")
        system.font = .system(size: 12.5)
        var listed = AttributedString("Warm regards, Avery")
        listed.font = OvationType.detail.font
        let plain = width(bold: false, italic: false)
        #expect(plain == Self.size(Text(listed)).width)
        #expect(abs(plain - Self.size(Text(system)).width) > 1, "the signature is as wide as the system font draws it")
        #expect(width(bold: true, italic: false) > plain + 1)
    }

    @Test("a signature's italic run is drawn slanted, and the same run twice draws the same")
    func italicSignatureRun() throws {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-type-style-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let size = CGSize(width: 200, height: 40)
        func picture(italic: Bool, _ name: String) throws -> Data {
            var words = AttributedString("Warm regards, Avery")
            words.font = OvationType.signature(size: 14, bold: false, italic: italic)
            let file = folder.appending(path: name)
            try OffscreenShot.capture(
                ZStack {
                    OvationPalette.chrome
                    Text(words).foregroundStyle(OvationPalette.ink)
                }
                .frame(width: size.width, height: size.height),
                size: size, scheme: .light, to: file)
            return try Data(contentsOf: file)
        }

        let upright = try picture(italic: false, "upright.png")
        let slanted = try picture(italic: true, "slanted.png")
        #expect(upright != slanted, "the italic run is drawn exactly as the upright one is")
        #expect(try picture(italic: true, "slanted-again.png") == slanted)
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
