// The colours the first screens draw with, lifted from the settled design files
// rather than chosen here.
//
// THIS IS NOT A TOKEN SYSTEM AND MUST NOT GROW INTO ONE BY ACCIDENT. Whether
// Ovation shares the siblings' design token machinery or keeps its own is
// ovation#94, still open. This is the smallest thing that lets the first screen
// draw the agreed colours, with every value quoted from
// `docs/design/shell/palette.css`, so that when #94 is settled there is one
// place to replace rather than a colour literal at every call site (L585).
//
// LIGHT MODE ONLY, DELIBERATELY (PRD 43). Ovation does not follow the system
// appearance, and the absence of a dark half here is a recorded decision rather
// than an oversight: Dan's Mac is set to dark and he accepted a bright window in
// exchange for not carrying a second palette and a second set of contrast guards
// through every screen. Reversing it is a design round plus a second token set.
import AppKit
import SwiftUI

enum OvationPalette {
    // The page and its rules.
    static let background = Color(hex: 0xFBF4EF)
    static let chrome = Color(hex: 0xEFE8E3)
    static let rule = Color(hex: 0xE0D0C4)
    static let ruleSoft = Color(hex: 0xEEE2D8)
    /// The tint a selected row carries, `--selbg` in the design record. A selected
    /// row is marked by this ALONE and never a left bar (PRD 47), which is both
    /// the macOS convention and a practical necessity once the sidebar is dark.
    static let selection = Color(hex: 0xE4DCD6)
    /// A surface you are working on, `--sunk` in `docs/design/shell/palette.css`.
    /// The invoice's row being filled in and the design record's own fields are
    /// drawn on it. ovation#457.
    static let sunk = Color(hex: 0xF1EAE5)
    /// The accent, `--accent` in the same file, which the design puts on the one
    /// control a panel is for.
    ///
    /// IT IS THE SAME VALUE AS `rail` AND IT IS NOT THE SAME TOKEN. The rail is a
    /// dark SURFACE and this is an accent drawn ON the page, and they are equal
    /// today by the design's own choice rather than by anything that must stay
    /// true. A call site that wants an accent and reaches for `rail` is asserting
    /// a role the name denies, and the day the two diverge nothing would find it
    /// (L176, L213).
    static let accent = Color(hex: 0x3B2B21)
    /// Words drawn on the accent, `--on-ink` in the same file.
    static let onInk = Color(hex: 0xF8F7F5)
    /// A word that destroys something, `button.harm` in `docs/design/invoice.html`,
    /// which is the one value here that file states and `palette.css` does not.
    ///
    /// NEVER THE ACCENT. The accent is what a panel's ordinary confirm is drawn in,
    /// so a destructive word drawn in it reads as the thing to press. About 6:1 on
    /// the page, clear of the level text needs.
    static let harm = Color(hex: 0x8C4A3C)
    /// A sentence saying something Ovation needed did not arrive, `.sigheld` in
    /// `docs/design/settled/review-signature.html`. About 9:1 on the page.
    static let refusal = Color(hex: 0x7A2E20)
    static let refusalRule = Color(hex: 0xC08A7E)

    // Ink, in the four weights the design uses.
    static let ink = Color(hex: 0x1F1812)
    static let soft = Color(hex: 0x5F4D41)
    static let quiet = Color(hex: 0x766254)
    static let faint = Color(hex: 0x6E5F50)

    /// The shadow the history pane casts where it lies over the invoice at half
    /// screen (ovation#597): the design record's `rgba(31,24,18,.16)`, which is the
    /// ink at sixteen percent, so it is derived from `ink` rather than restated.
    static let coverShadow = ink.opacity(0.16)

    // THE REDIRECTED SEND (ovation#42). A send going to Dan's test address instead of
    // the client is a dangerous mode, and a band built from the ordinary palette reads
    // as chrome (L623), so it has a treatment found nowhere else: white on a deep red.
    // White on this red is about 9:1, well clear of text contrast.
    static let redirectBand = Color(hex: 0x7A1E1E)
    static let onRedirectBand = Color.white

    static let warningBand = Color(hex: 0xFBF3E6)
    static let warningBandRule = Color(hex: 0xE0CBA6)
    static let onWarningBand = Color(hex: 0x4A3A22)

    // The espresso rail (PRD 44).
    static let rail = Color(hex: 0x3B2B21)
    static let railItem = Color(hex: 0xBCB7B4)
    static let railOnBackground = Color(hex: 0x5A4D45)
    static let railOnText = Color(hex: 0xF3F2F2)
    static let railCardBackground = Color(hex: 0x4D3E35)
    static let railCardBorder = Color(hex: 0x62554D)
    static let railCardHeading = Color(hex: 0xD4D0CE)
    static let railCardLine = Color(hex: 0xDCD9D7)
    static let railStatusBorder = Color(hex: 0x5A4D45)
    static let railFault = Color(hex: 0xF3F2F2)
    static let railDim = Color(hex: 0xC4BFBC)
    /// Read at the foot of the rail, `--rail-read` (ovation#99).
    static let railRead = Color(hex: 0xE2BC82)
}

extension Color {
    /// The design files are written in hex, so the values above are quoted
    /// rather than converted, which is one fewer place for one to be mistyped.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1)
    }
}

// MARK: the appearance the palette assumes

extension View {

    /// PRD 43, ovation#474. Ovation does not follow the system appearance, and
    /// this is what makes that true rather than merely recorded.
    ///
    /// EVERY COLOUR IN THIS PRODUCT COMES FROM `OvationPalette`, which has no dark
    /// half by decision, so a screen was the same in both appearances for as long
    /// as nothing on it painted its OWN background. A native control does: the
    /// `DatePicker` added for the shoot's times renders black with white text in
    /// dark while the page around it stays cream, and on the Mac Dan actually uses
    /// that is the one control he has to type into (L231, L607).
    ///
    /// SO IT IS SET, NOT ASSUMED, and it is set on the SCREEN rather than on the
    /// control, because the next native control will be somewhere else and the
    /// rule is about the surface. `AppearanceParityTests` renders every screen
    /// that has a picture in both appearances and refuses a difference.
    ///
    /// THE ENVIRONMENT IS HALF OF IT, AND THE WINDOW IS THE OTHER (ovation#475).
    /// The environment reaches what SwiftUI colours. It does not reach the window's
    /// own background or any standard system colour, which AppKit resolves from the
    /// WINDOW's appearance. The Settings window is made by macOS, so with only the
    /// environment set it painted a black page under text the environment had made
    /// near black. So the window a screen lands in is pinned to light as well, from
    /// the screen, which means a window added later needs nothing of its own.
    ///
    /// AND A WINDOW SWIFTUI MAKES IS ASKED IN SWIFTUI'S OWN TERMS (ovation#593).
    /// The main window is the `Window` scene's, and SwiftUI sets that window's
    /// appearance from the preferred colour scheme of what it holds. The AppKit pin
    /// alone did not hold there: measured in the test host with the pin at the
    /// window's root, the window and its title bar still resolved dark, which is
    /// the dark title bar Dan saw. So the preference is stated as well, and the
    /// pin stays for the windows macOS makes (Settings, ovation#475).
    func ovationAppearance() -> some View {
        environment(\.colorScheme, .light)
            .preferredColorScheme(.light)
            .background(LightWindowPin())
            .typeRoot()
    }
}

/// Pins the window it is placed in to the light appearance, the moment it lands.
///
/// IT DRAWS NOTHING and takes no room: it exists only to learn which window the
/// screen is in, which SwiftUI does not say and an AppKit view is told.
private struct LightWindowPin: NSViewRepresentable {

    func makeNSView(context: Context) -> PinningView { PinningView() }
    func updateNSView(_ nsView: PinningView, context: Context) { nsView.pin() }

    final class PinningView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            pin()
        }

        func pin() {
            let light = NSAppearance(named: .aqua)
            // COMPARED BY NAME before it is set, because setting a window's
            // appearance redraws the whole window, and this runs on every update.
            guard let window, window.appearance?.name != light?.name else { return }
            window.appearance = light
        }
    }
}
