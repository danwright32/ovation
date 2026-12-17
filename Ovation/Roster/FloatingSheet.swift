// ovation#547, PRD 48a. Every sheet in Ovation, drawn by one component.
//
// A SHEET FLOATS, CENTRED, EVERY CORNER ROUNDED, and never hangs from the title
// bar (Dan, 2026-09-25: a hanging sheet "makes the top flat and it's ugly"). A
// macOS system sheet always hangs, so no sheet is presented as one: each is drawn
// over the window it belongs to, by this. The payment sheet was the first built to
// the rule (ovation#510) and drew its own dim, card and shadow; the review sheet,
// the due date's panel and the new service type's panel followed, and all four
// share this rather than a copy of the shape each. `EverySheetFloatsTests` refuses
// a system sheet anywhere in the app's code.
//
// THE DIM TAKES EVERY CLICK OUTSIDE THE CARD, so nothing under a sheet can be
// pressed while it is open, and closes the sheet only where the sheet asks
// (`outside`). A sheet decides that for itself: the payment sheet closes on a
// click away when nothing was changed; the others never, as the system sheets
// they replace never did.
//
// ESCAPE IS `escape`, or nothing when it is nil, which is how a send in flight is
// held open (ReviewSendState.holdsTheSheetOpen). It is taken as a key equivalent
// of the window, never as an exit command: an exit command reaches the sheet only
// while a view inside it holds focus, and a click on the button that opened it
// leaves none there (ovation#1011). It is an AppKit view rather than a hidden
// SwiftUI button, so the sheet's view tree holds only the buttons a person sees.
// `EverySheetFloatsTests` refuses a sheet written without an `escape:`.
import AppKit
import SwiftUI

struct FloatingSheet<Content: View>: View {

    /// What the card keeps clear of the title bar and of the window's foot. At the
    /// smallest window, `OvationWindow.minimumHeight` high with a 38 point title bar,
    /// the review sheet gives up height to keep it rather than touch either edge, as
    /// the design record draws.
    static var margin: CGFloat { 18 }
    /// Every corner, the payment sheet's and the design records' 10.
    static var cornerRadius: CGFloat { 10 }

    /// How far down the window the dim starts: the title bar's height where the
    /// sheet covers the whole window, whose title bar stays live, or 0 where it
    /// covers only the content below it.
    let below: CGFloat
    /// How dark the window behind goes. The design records draw an asking panel's
    /// veil at .14, the payment sheet's dim at .18 and the review sheet's at .26,
    /// the larger sheet over more of the window, all in the ink's warm brown. Named
    /// depths rather than a number, so a sheet picks one the records drew.
    enum Dim {
        case faint, light, deep

        var colour: Color {
            switch self {
            case .faint: OvationPalette.ink.opacity(0.14)
            case .light: OvationPalette.ink.opacity(0.18)
            case .deep: OvationPalette.ink.opacity(0.26)
            }
        }
    }

    /// What the dim covers and the card is placed in.
    enum Reach {
        /// The view the sheet is put over, as every sheet but the invoice's small
        /// panels.
        case container
        /// The whole window, title bar and rail included, as the design record
        /// draws the veil behind the invoice's small panels and places them on it.
        /// The window is found through `OvationWindow.coordinateSpace`; its right
        /// and bottom edges are taken to be the container's, which holds for every
        /// screen, since each runs to both.
        case window
    }

    /// Where the card sits in what the sheet reaches.
    enum Place: Equatable {
        /// Centered both ways, clear of the edges by `margin`.
        case centered
        /// Centered across, its top this far below the top of what it reaches.
        case top(CGFloat)

        var alignment: Alignment {
            switch self {
            case .centered: .center
            case .top: .top
            }
        }

        var insets: EdgeInsets {
            switch self {
            case .centered:
                EdgeInsets(top: FloatingSheet.margin, leading: FloatingSheet.margin,
                           bottom: FloatingSheet.margin, trailing: FloatingSheet.margin)
            case .top(let top):
                EdgeInsets(top: top, leading: FloatingSheet.margin, bottom: FloatingSheet.margin,
                           trailing: FloatingSheet.margin)
            }
        }
    }

    /// The shadow the card casts. The payment sheet's is the design record's
    /// `0 14px 34px rgba(0,0,0,.28)`; the invoice's small panels cast its `.newpanel`
    /// pair, `0 2px 4px rgba(0,0,0,.12), 0 26px 56px rgba(0,0,0,.30)`. A CSS blur is
    /// twice the radius SwiftUI is given for the same spread.
    enum Lift {
        case sheet, panel

        struct Shadow {
            let opacity: CGFloat
            let radius: CGFloat
            let y: CGFloat
        }

        var shadows: [Shadow] {
            switch self {
            case .sheet: [Shadow(opacity: 0.28, radius: 17, y: 14)]
            case .panel: [Shadow(opacity: 0.30, radius: 28, y: 26), Shadow(opacity: 0.12, radius: 2, y: 2)]
            }
        }
    }

    var dim: Dim
    var reach: Reach
    var place: Place
    var lift: Lift
    var outside: (() -> Void)?
    var escape: (() -> Void)?
    let content: () -> Content

    init(below: CGFloat, dim: Dim = .light, reach: Reach = .container, place: Place = .centered,
         lift: Lift = .sheet, outside: (() -> Void)? = nil, escape: (() -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.below = below
        self.dim = dim
        self.reach = reach
        self.place = place
        self.lift = lift
        self.outside = outside
        self.escape = escape
        self.content = content
    }

    var body: some View {
        switch reach {
        case .container:
            sheet
        case .window:
            GeometryReader { space in
                let frame = space.frame(in: .named(OvationWindow.coordinateSpace))
                sheet
                    .frame(width: frame.maxX, height: frame.maxY)
                    .offset(x: -frame.minX, y: -frame.minY)
            }
        }
    }

    private var sheet: some View {
        ZStack(alignment: place.alignment) {
            dim.colour
                .contentShape(Rectangle())
                .onTapGesture { outside?() }
                .accessibilityHidden(true)
                .padding(.top, below)
            card
                .accessibilityAddTraits(.isModal)
                .padding(place.insets)
                .padding(.top, below)
        }
        .background { FloatingSheetEscapeKey(escape: escape) }
    }

    /// THE SHADOW IS CAST BY THE CARD'S OUTLINE, a shape of its own behind it, and
    /// never by the card's content: SwiftUI's renderer gives every word and pill on
    /// the card a shadow of its own when the content casts it, smudging the card.
    private var card: some View {
        content()
            .background(OvationPalette.background)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
            .background {
                ZStack {
                    ForEach(Array(lift.shadows.enumerated()), id: \.offset) { _, shadow in
                        RoundedRectangle(cornerRadius: Self.cornerRadius)
                            .fill(OvationPalette.background)
                            .shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
                    }
                }
            }
    }
}

/// Takes an unmodified Escape for its sheet wherever focus is in the window, as a
/// key equivalent, which the window offers every view before the focused one sees
/// the key. With no escape it takes nothing, so the key closes nothing.
private struct FloatingSheetEscapeKey: NSViewRepresentable {
    let escape: (() -> Void)?

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.escape = escape
    }

    final class KeyView: NSView {
        /// Escape's key code on every Mac keyboard layout.
        private static let escapeKey: UInt16 = 53

        var escape: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard event.type == .keyDown, event.keyCode == Self.escapeKey, modifiers.isEmpty,
                  let escape else { return false }
            escape()
            return true
        }
    }
}

extension View {
    /// Names this view's space as the window's, for a sheet that reaches the window.
    func ovationWindowSpace() -> some View {
        coordinateSpace(name: OvationWindow.coordinateSpace)
    }
}
