import AppKit
import Foundation
import Testing

/// Every text style resolves to the bundled face its role names, and a face file
/// that is missing is refused by name rather than drawn in the system face.
@Suite struct OvationTypeTests {

    @Test("every style resolves to its own instance of the face its role names", arguments: OvationType.allCases)
    func everyStyleResolves(_ style: OvationType) throws {
        let font = try #require(style.resolved(), "\(style) found no font named \(style.postScriptName)")
        #expect(font.fontName == style.postScriptName)
        #expect(font.familyName == style.face.family)
        #expect(font.pointSize == style.size)
    }

    @Test("headings are Instrument Serif, figures IBM Plex Mono and every other style Archivo")
    func facesByRole() {
        let display = OvationType.allCases.filter { $0.face == .display }
        #expect(Set(display) == [.pageTitle, .headName, .panelTitle, .outcome])
        #expect(OvationType.allCases.filter { $0.face == .figures }.allSatisfy { "\($0)".hasPrefix("figure") })
        #expect(Set(OvationType.allCases.map(\.face)) == Set(OvationType.Face.allCases))
    }

    @Test("an Archivo style is drawn at the weight its design sets, not the variable face's default",
          arguments: [(OvationType.body, 400), (.meta, 500), (.action, 600), (.label, 700)])
    func archivoWeight(_ style: OvationType, _ weight: Int) throws {
        let font = try #require(style.resolved())
        let wght = 0x7767_6874
        let weightAxis = try #require(
            (CTFontCopyVariationAxes(font) as? [[String: Any]] ?? []).first {
                ($0[kCTFontVariationAxisIdentifierKey as String] as? NSNumber)?.intValue == wght
            },
            "\(style) has no weight axis, so its weight cannot be read")
        let axisDefault = try #require(
            (weightAxis[kCTFontVariationAxisDefaultValueKey as String] as? NSNumber)?.intValue,
            "\(style)'s weight axis states no default")
        let set = (CTFontCopyVariation(font) as? [NSNumber: NSNumber])?[NSNumber(value: wght)]?.intValue
        let drawn = set ?? axisDefault
        #expect(drawn == weight, "\(style) is drawn at weight \(drawn)")
    }

    /// The control: a name no registered face carries finds nothing, so the
    /// resolution above is what tells a bundled face from the system fallback.
    @Test("a face that is not registered resolves to nothing rather than to a system face")
    func anUnregisteredFaceResolvesToNothing() {
        #expect(NSFont(name: "InstrumentSerif-Absent", size: 29) == nil)
    }

    @Test("a missing face file is refused by its file name", arguments: OvationFonts.allFiles)
    func aMissingFileIsRefused(_ missing: String) throws {
        let folder = try Self.folderWithout(missing)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: OvationFonts.Refusal.fontUnreadable(missing)) {
            try OvationFonts.register(folder: folder)
        }
    }

    @Test("the bundled faces registered for this process")
    func registered() throws {
        try OvationFonts.registration.get()
    }

    private static func folderWithout(_ missing: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ovation-type-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bundled = try #require(Bundle(for: Marker.self).resourceURL)
        for name in OvationFonts.allFiles where name != missing {
            try FileManager.default.copyItem(at: bundled.appending(path: name), to: folder.appending(path: name))
        }
        return folder
    }

    private final class Marker {}
}
