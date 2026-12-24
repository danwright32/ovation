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

    @Test("each body and figure style is the face, size and weight its design rule sets",
          arguments: [
            (OvationType.railLabel, OvationType.Face.text, 10.0, 700),
            (.tiny, .text, 11.0, 400),
            (.groupLabel, .text, 11.0, 700),
            (.faultName, .text, 12.5, 700),
            (.sentence, .text, 13.0, 400),
            (.sentenceStrong, .text, 13.0, 600),
            (.bodyMedium, .text, 13.0, 500),
            (.railName, .text, 13.0, 700),
            (.rowStrong, .text, 13.5, 600),
            (.itemStrong, .text, 14.0, 600),
            (.line, .text, 14.5, 400),
            (.baseStrong, .text, 15.0, 600),
            (.mark, .text, 16.0, 400),
            (.step, .text, 17.0, 400),
            (.largeWord, .text, 19.0, 500),
            (.dateRefusal, .text, 12.0, 400),
            (.lineBeneath, .text, 12.5, 400),
            (.pdfRefusal, .text, 12.5, 400),
            (.lastLooked, .text, 11.5, 400),
            (.emptyChoices, .text, 13.0, 400),
            (.signature, .text, 12.5, 400),
            (.signatureName, .text, 12.5, 600),
            (.figureDetailStrong, .figures, 12.5, 600),
            (.figureStrong, .figures, 13.0, 500),
            (.figureRowStrong, .figures, 13.5, 500),
            (.figureTotal, .figures, 15.5, 500),
          ])
    func bodyAndFigureStyles(_ style: OvationType, _ face: OvationType.Face, _ size: Double, _ weight: Int) {
        #expect(style.face == face)
        #expect(Double(style.size) == size)
        #expect(style.weight == weight)
    }

    @Test("a figure at weight 600 is drawn in the bundled SemiBold, and a lighter one is not")
    func semiBoldFigures() throws {
        #expect(try #require(OvationType.figureDetailStrong.resolved()).fontName == "IBMPlexMono-SemiBold")
        #expect(try #require(OvationType.figureStrong.resolved()).fontName == "IBMPlexMono-Medium")
        #expect(try #require(OvationType.figureDetail.resolved()).fontName == "IBMPlexMono-Regular")
    }

    @Test("a style's stronger companion is the same face and size at weight 600",
          arguments: [(OvationType.detail, OvationType.action), (.body, .bodyStrong), (.sentence, .sentenceStrong),
                      (.row, .rowStrong), (.item, .itemStrong), (.base, .baseStrong),
                      (.figureDetail, .figureDetailStrong), (.signature, .signatureName)])
    func strongCompanion(_ plain: OvationType, _ strong: OvationType) {
        #expect(plain.strong == strong)
        #expect(strong.weight == 600)
        #expect(strong.size == plain.size)
        #expect(strong.face == plain.face)
        #expect(strong.lineHeight == plain.lineHeight)
    }

    @Test("a style the designs draw no heavier word in is its own stronger companion",
          arguments: [OvationType.note, .small, .tiny])
    func noStrongerCompanion(_ style: OvationType) {
        #expect(style.strong == style)
    }

    static let drawnByTheSettledDesigns: [OvationType: CGFloat] = [
        .pageTitle: 1, .headName: 1.1, .panelTitle: 1.55,
        .label: 1.55, .note: 1.55, .small: 1.55, .meta: 1.55, .detail: 1.55, .action: 1.55,
        .body: 1.55, .bodyStrong: 1.55, .row: 1.55, .item: 1.55, .prominentAction: 1.55, .base: 1.55,
        .railLabel: 1.55, .tiny: 1.55, .faultName: 1.55, .sentence: 1.45, .sentenceStrong: 1.45,
        .rowStrong: 1.55, .itemStrong: 1.55, .line: 1.55, .baseStrong: 1.55, .mark: 1, .step: 1,
        .outcome: 1, .dateRefusal: 1.35, .lineBeneath: 1.3, .pdfRefusal: 1.4, .lastLooked: 1.4, .emptyChoices: 1.4,
        .signature: 1.5, .signatureName: 1.5,
        .figureNote: 1.55, .figureSmall: 1.55, .figureSmallStrong: 1.55, .figureDetail: 1.55,
        .figure: 1.55, .figureStrong: 1.55, .figureRow: 1.55, .figureRowStrong: 1.55, .figureTotal: 1.55,
    ]

    static let inNoSettledDesign: Set<OvationType> = [
        .groupLabel, .bodyMedium, .railName, .largeWord, .figureLarge, .figureDetailStrong,
    ]

    @Test("each style carries the line height the settled designs draw it at")
    func theDesignsLineHeights() {
        for (style, drawn) in Self.drawnByTheSettledDesigns {
            #expect(style.lineHeight == drawn, "\(style) is set on \(style.lineHeight), and the designs draw it on \(drawn)")
        }
    }

    @Test("a style in no settled design stands on the page's own line")
    func stylesInNoSettledDesign() {
        for style in Self.inNoSettledDesign {
            #expect(style.lineHeight == 1.55, "\(style) is set on \(style.lineHeight)")
        }
    }

    @Test("every style is either measured from a settled design or named as being in none")
    func everyStyleIsAccountedFor() {
        let measured = Set(Self.drawnByTheSettledDesigns.keys)
        #expect(measured.isDisjoint(with: Self.inNoSettledDesign))
        #expect(measured.union(Self.inNoSettledDesign) == Set(OvationType.allCases))
    }

    @Test("no two styles are the same face, size, weight and line height")
    func noTwoStylesAlike() {
        let drawn = OvationType.allCases.map { "\($0.face) \($0.size) \($0.weight) \($0.lineHeight)" }
        #expect(Set(drawn).count == drawn.count)
    }

    @Test("the line a style stands in for the system's is the system face's own at that size",
          arguments: [(OvationType.body, 16.0), (.small, 15.0), (.label, 13.0)])
    func systemLine(_ style: OvationType, _ tall: Double) {
        #expect(Double(style.systemLine) == tall)
    }

    @Test("a missing face file is refused by its file name", arguments: OvationFonts.allFiles)
    func aMissingFileIsRefused(_ missing: String) throws {
        let folder = try Self.folderWithout(missing)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: OvationFonts.Refusal.fontUnreadable(missing)) {
            try OvationFonts.register(folder: folder)
        }
    }

    @Test("a folder that is refused registers none of its faces, so deleting it leaves no face behind")
    func aRefusedFolderRegistersNothing() throws {
        let missing = try #require(OvationFonts.allFiles.last)
        let folder = try Self.folderWithout(missing)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: OvationFonts.Refusal.fontUnreadable(missing)) {
            try OvationFonts.register(folder: folder)
        }
        let present = OvationFonts.allFiles.filter { $0 != missing }
        #expect(present.count == OvationFonts.allFiles.count - 1)
        for name in present {
            var error: Unmanaged<CFError>?
            let wasRegistered = CTFontManagerUnregisterFontsForURL(folder.appending(path: name) as CFURL, .process, &error)
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
            #expect(!wasRegistered, "\(name) was registered from the refused folder")
            #expect(code == CTFontManagerError.notRegistered.rawValue, "\(name) was refused for another reason: \(String(describing: code))")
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
