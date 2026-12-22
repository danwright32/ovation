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
    /// A sentence in a panel: `.askpanel p`, `.actsecond`.
    case body
    /// The words a sentence leans on: `.aword`, `.sheet h5`.
    case bodyStrong
    /// A row's own words: `.fact`, `.disc`, `.dsub`.
    case row
    /// An item in a list to pick from: `.item`, `.drow`.
    case item
    /// The one action a screen is for: `.invact`, `.payform .pdo`.
    case prominentAction
    /// Text set at the screen's own size: `.screen`, `.row`.
    case base

    /// A figure in the smallest line: `.hev .hwhen`, `.nheld`.
    case figureNote
    /// A figure in a field or a count: `.field`, `.passhead .n`.
    case figureSmall
    /// A held or aged figure, set heavier: `.age`, `.railheld b`.
    case figureSmallStrong
    /// A date or number in a row: `.invwhen`, `.row .when`, `.calday`.
    case figureDetail
    /// A figure being entered: `.dval`, `.payform .pval`.
    case figure
    /// An amount on a line of the invoice: `.lrow .fig`, `.lamt`.
    case figureRow
    /// The large figure a money panel turns on: `.mval`.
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
            case .figures: ["IBMPlexMono-Regular.ttf", "IBMPlexMono-Medium.ttf"]
            }
        }
    }

    var face: Face {
        switch self {
        case .pageTitle, .headName, .panelTitle, .outcome: .display
        case .figureNote, .figureSmall, .figureSmallStrong, .figureDetail, .figure, .figureRow,
             .figureLarge: .figures
        default: .text
        }
    }

    var size: CGFloat {
        switch self {
        case .pageTitle: 29
        case .headName: 25
        case .panelTitle: 21
        case .outcome: 40
        case .label: 10.5
        case .note, .figureNote: 11.5
        case .small, .meta, .figureSmall, .figureSmallStrong: 12
        case .detail, .action, .figureDetail: 12.5
        case .body, .bodyStrong, .figure: 13
        case .row, .figureRow: 13.5
        case .item: 14
        case .prominentAction: 14.5
        case .base: 15
        case .figureLarge: 19
        }
    }

    /// The CSS weight the design sets.
    var weight: Int {
        switch self {
        case .label: 700
        case .action, .bodyStrong, .prominentAction: 600
        case .meta, .figureSmallStrong, .figureLarge: 500
        default: 400
        }
    }

    /// The design's line height as a multiple of the size; text inside `.screen`
    /// inherits its 1.55.
    var lineHeight: CGFloat {
        switch self {
        case .pageTitle, .outcome: 1
        case .headName: 1.1
        default: 1.55
        }
    }

    /// The instance of the face this style is drawn in.
    var postScriptName: String {
        switch face {
        case .display:
            return "InstrumentSerif-Regular"
        case .figures:
            return weight >= 500 ? "IBMPlexMono-Medium" : "IBMPlexMono-Regular"
        case .text:
            switch weight {
            case 700: return "ArchivoRoman-Bold"
            case 600: return "Archivo-SemiBold"
            case 500: return "ArchivoRoman-Medium"
            default: return "ArchivoRoman-Regular"
            }
        }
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

    /// Registers every face file in a folder holding them flat, as Xcode copies them
    /// into Contents/Resources, and refuses the first one that cannot be read.
    static func register(folder: URL) throws(Refusal) {
        for name in allFiles {
            let url = folder.appending(path: name)
            guard let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  !found.isEmpty
            else { throw Refusal.fontUnreadable(name) }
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

extension View {
    /// Draws text in a style, at the line height its design gives it.
    func typeStyle(_ style: OvationType) -> some View {
        font(style.font).designLine(style)
    }
}
