// The text styles every screen draws with, named by the role a text plays, in the
// three faces the settled designs in docs/design/settled/ set: Instrument Serif for
// headings, Archivo for words and IBM Plex Mono for figures. Each size, weight and
// line height is the design's own, quoted beside the rule it comes from.
import AppKit
import CoreText
import os
import SwiftUI

enum OvationType: CaseIterable {
    /// The title across the top of a screen and of the review sheet: `.toolbar h4`, `.rs-title`.
    case pageTitle
    /// The name heading an invoice or a client: `.invhd h5`, `.detail h5`, `.rs-invname`.
    case headName
    /// The title of a panel asking one thing: `.newpanel h6`.
    case panelTitle
    /// The one large sentence saying how a send ended: `.rs-obig`.
    case outcome

    /// A small capital label over a column or a section: `.dhead`, `.lhd`, `.mlabel`.
    case label
    /// The smallest words, a note under a line: `.arrival`, `.mnote`, `.heldback`.
    case note
    /// A field's name and a quiet line: `.duebad`, `.discedit .lab`.
    case small
    /// The count or state beside a title: `.toolbar .meta`, `.invstate`.
    case meta
    /// The secondary line of a row: `.card .ln`, `.derived`, `.clearline`.
    case detail
    /// A word that acts: `.act`, `.heldbtn`.
    case action
    case body
    case bodyStrong
    case row
    case item
    case prominentAction
    case base

    case railLabel
    case tiny
    case groupLabel
    case faultName
    case sentence
    case sentenceStrong
    case bodyMedium
    case railName
    case rowStrong
    case itemStrong
    case line
    case baseStrong
    case mark
    case step
    case largeWord
    case dateRefusal
    case lineBeneath
    case pdfRefusal
    case lastLooked
    case emptyChoices
    case signature
    case signatureName

    case figureNote
    case figureSmall
    case figureSmallStrong
    case figureDetail
    case figureDetailStrong
    case figure
    case figureStrong
    case figureRow
    case figureRowStrong
    case figureTotal
    case figureLarge

    enum Face: CaseIterable, Equatable {
        case display, text, figures

        var family: String {
            switch self {
            case .display: "Instrument Serif"
            case .text: "Archivo"
            case .figures: "IBM Plex Mono"
            }
        }

        /// The bundled files the face is drawn from.
        var files: [String] {
            switch self {
            case .display: ["InstrumentSerif-Regular.ttf"]
            case .text: ["Archivo-Variable.ttf"]
            case .figures: ["IBMPlexMono-Regular.ttf", "IBMPlexMono-Medium.ttf", "IBMPlexMono-SemiBold.ttf"]
            }
        }

        func postScriptName(weight: Int) -> String {
            switch self {
            case .display:
                return "InstrumentSerif-Regular"
            case .figures:
                switch weight {
                case 600...: return "IBMPlexMono-SemiBold"
                case 500: return "IBMPlexMono-Medium"
                default: return "IBMPlexMono-Regular"
                }
            case .text:
                switch weight {
                case 700...: return "ArchivoRoman-Bold"
                case 600: return "Archivo-SemiBold"
                case 500: return "ArchivoRoman-Medium"
                default: return "ArchivoRoman-Regular"
                }
            }
        }
    }

    var face: Face {
        switch self {
        case .pageTitle, .headName, .panelTitle, .outcome: .display
        case .figureNote, .figureSmall, .figureSmallStrong, .figureDetail, .figureDetailStrong, .figure,
             .figureStrong, .figureRow, .figureRowStrong, .figureTotal, .figureLarge: .figures
        default: .text
        }
    }

    var size: CGFloat {
        switch self {
        case .pageTitle: 29
        case .headName: 25
        case .panelTitle: 21
        case .outcome: 40
        case .railLabel: 10
        case .label: 10.5
        case .tiny, .groupLabel: 11
        case .note, .lastLooked, .figureNote: 11.5
        case .small, .dateRefusal, .meta, .figureSmall, .figureSmallStrong: 12
        case .detail, .lineBeneath, .pdfRefusal, .signature, .signatureName, .action, .faultName, .figureDetail,
             .figureDetailStrong: 12.5
        case .body, .bodyMedium, .bodyStrong, .railName, .sentence, .sentenceStrong, .emptyChoices, .figure,
             .figureStrong: 13
        case .row, .rowStrong, .figureRow, .figureRowStrong: 13.5
        case .item, .itemStrong: 14
        case .line, .prominentAction: 14.5
        case .base, .baseStrong: 15
        case .figureTotal: 15.5
        case .mark: 16
        case .step: 17
        case .largeWord, .figureLarge: 19
        }
    }

    var weight: Int {
        switch self {
        case .railLabel, .label, .groupLabel, .faultName, .railName: 700
        case .action, .signatureName, .bodyStrong, .sentenceStrong, .rowStrong, .itemStrong, .prominentAction, .baseStrong,
             .figureDetailStrong: 600
        case .meta, .bodyMedium, .largeWord, .figureSmallStrong, .figureStrong, .figureRowStrong, .figureTotal,
             .figureLarge: 500
        default: 400
        }
    }

    var lineHeight: CGFloat {
        switch self {
        case .pageTitle, .outcome, .mark, .step: 1
        case .headName: 1.1
        case .lineBeneath: 1.3
        case .dateRefusal: 1.35
        case .pdfRefusal, .lastLooked, .emptyChoices: 1.4
        case .sentence, .sentenceStrong: 1.45
        case .signature, .signatureName: 1.5
        default: 1.55
        }
    }

    var pitch: CGFloat { size * lineHeight }

    var line: CGFloat { pitch.rounded() }

    var strong: OvationType {
        switch self {
        case .detail: .action
        case .signature: .signatureName
        case .body: .bodyStrong
        case .sentence: .sentenceStrong
        case .row: .rowStrong
        case .item: .itemStrong
        case .base: .baseStrong
        case .figureDetail: .figureDetailStrong
        default: self
        }
    }

    func strong(if condition: Bool) -> OvationType { condition ? strong : self }

    var postScriptName: String { face.postScriptName(weight: weight) }

    var systemLine: CGFloat {
        let system = NSFont.systemFont(ofSize: size)
        return (system.ascender - system.descender + system.leading).rounded(.up)
    }

    var ownLine: CGFloat { faceLine.tall }

    var faceLine: FaceLine { FaceLine(resolved() ?? NSFont.systemFont(ofSize: size)) }

    var spaceWidth: CGFloat {
        let font = resolved() ?? NSFont.systemFont(ofSize: size)
        return (" " as NSString).size(withAttributes: [.font: font]).width
    }

    /// The style's font, or nil where its face is not registered in this process.
    func resolved() -> NSFont? {
        _ = OvationFonts.registration
        return NSFont(name: postScriptName, size: size)
    }

    /// The style as SwiftUI draws it.
    ///
    /// A name SwiftUI cannot find is drawn in the system face without a word, so
    /// the font is resolved here, where an absent face is seen and reported.
    var font: Font {
        if let resolved = resolved() { return Font(resolved as CTFont) }
        OvationFonts.reportMissing(postScriptName)
        return .system(size: size, weight: Font.Weight(css: weight),
                       design: face == .display ? .serif : face == .figures ? .monospaced : .default)
    }
}

/// The bundled faces, registered once for this process before any style is drawn.
enum OvationFonts {
    enum Refusal: Error, Equatable {
        /// A face file missing from the folder or not a font, by its file name.
        case fontUnreadable(String)
        /// The app has no resources folder to read any face from.
        case noResourceFolder
    }

    static let allFiles: [String] = OvationType.Face.allCases.flatMap(\.files)

    static let registration: Result<Void, Refusal> = {
        let result: Result<Void, Refusal>
        if let folder = Bundle(for: BundleMarker.self).resourceURL {
            do throws(Refusal) { try register(folder: folder); result = .success(()) }
            catch { result = .failure(error) }
        } else {
            result = .failure(.noResourceFolder)
        }
        if case .failure(let refusal) = result {
            log.fault("the bundled faces could not be registered: \(String(describing: refusal), privacy: .public)")
        }
        return result
    }()

    static func register(folder: URL) throws(Refusal) {
        for name in allFiles {
            let url = folder.appending(path: name)
            guard let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  !found.isEmpty
            else { throw Refusal.fontUnreadable(name) }
        }
        for name in allFiles {
            let url = folder.appending(path: name)
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
                if code != CTFontManagerError.alreadyRegistered.rawValue { throw Refusal.fontUnreadable(name) }
            }
        }
    }

    static func reportMissing(_ postScriptName: String) {
        log.fault("\(postScriptName, privacy: .public) is not registered, so its text is drawn in the system face")
    }

    private static let log = Logger(subsystem: "com.danwright.ovation", category: "type")

    private final class BundleMarker {}
}

extension FaceLine {
    init(_ font: NSFont) {
        self.init(size: font.pointSize, ascent: font.ascender.rounded(),
                  descent: (-font.descender).rounded(), leading: font.leading.rounded())
    }
}

extension Font.Weight {
    init(css: Int) {
        switch css {
        case 700...: self = .bold
        case 600: self = .semibold
        case 500: self = .medium
        default: self = .regular
        }
    }
}

extension OvationType {
    static let menuNote: OvationType = .tiny

    static func signatureLine(size: CGFloat) -> FaceLine {
        _ = OvationFonts.registration
        return FaceLine(NSFont(name: Face.text.postScriptName(weight: 400), size: size)
                        ?? NSFont.systemFont(ofSize: size))
    }

    static func signature(size: CGFloat, bold: Bool, italic: Bool) -> Font {
        _ = OvationFonts.registration
        let name = Face.text.postScriptName(weight: bold ? 600 : 400)
        guard let upright = NSFont(name: name, size: size) else {
            OvationFonts.reportMissing(name)
            let system = Font.system(size: size, weight: bold ? .semibold : .regular)
            return italic ? system.italic() : system
        }
        guard italic else { return Font(upright as CTFont) }
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.25, d: 1, tx: 0, ty: 0)
        return Font(CTFontCreateCopyWithAttributes(upright as CTFont, size, &slant, nil))
    }
}

extension View {
    func typeStyle(_ style: OvationType) -> some View {
        font(style.font).designLine(style)
    }

    func typeFace(_ style: OvationType) -> some View {
        typeStyle(style)
    }

    func typeFace(_ style: OvationType, linesApart: CGFloat) -> some View {
        font(style.font).systemLine(style, apart: linesApart)
    }

    func typeRoot() -> some View {
        font(OvationType.body.font)
    }
}
