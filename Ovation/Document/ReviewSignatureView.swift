// ovation#1012, PRD 52i to 52k. The signature's place in the review sheet's message
// box: the signature as Gmail formats it, its lines as bars while Gmail is asked, or
// the one sentence saying it did not load.
//
// DRAWN FROM THE SETTLED DESIGN, `docs/design/settled/review-signature.html`: under
// a dashed rule, inside the box, read only.
//
// NOTHING HERE ASKS THE NETWORK FOR ANYTHING OR RUNS ANYTHING. A `ReviewSignature`
// is markup already read into lines and the pictures that already arrived with it,
// and this draws them with the app's own text and image views.
import SwiftUI

struct ReviewSignaturePlace: View {
    let review: InvoiceReview
    /// True where the sheet is measuring the part of itself that has to fit.
    var atItsSmallest = false

    /// The widths of the bars drawn while the signature is asked for (PRD 52j).
    static let barWidths: [CGFloat] = [70, 110, 150, 170]

    /// How tall a signature is drawn before it scrolls in its own box. A signature
    /// is as long as Gmail holds it, and the sheet's Send must stay on the sheet.
    static let tallest: CGFloat = 132

    /// How tall the line under the bars is, once a load has run long.
    static let stillLoadingLine: CGFloat = 15

    /// The least room a signature is given, in the smallest window with every band
    /// drawn: what the bars and their still loading line take while it loads, so
    /// the sheet needs no more room for a signature that arrived than for one
    /// still being asked for, however long the asking runs.
    static let smallest: CGFloat = 87

    /// How much of a scrolled signature's foot fades while lines wait below.
    static let fade: CGFloat = 22

    /// Whether lines wait below what a scrolled signature shows. Within a point
    /// counts as the end: a scroll comes to rest a fraction short of it.
    static func continuesBelow(top: CGFloat, shown: CGFloat, whole: CGFloat) -> Bool {
        top + shown < whole - 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DashedRule()
            switch review.signature {
            case .loading: bars
            case .loaded(let signature): drawn(signature)
            case .didNotLoad: refusal
            }
        }
        // The design's eleven inside the box's one point border, which here is
        // drawn over the box and takes no room of its own.
        .padding(.horizontal, 12)
    }

    private func drawn(_ signature: ReviewSignature) -> some View {
        NoTallerThan(most: atItsSmallest ? Self.smallest : Self.tallest) {
            ViewThatFits(in: .vertical) {
                SignatureDrawing(signature: signature)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SignatureScroll {
                    SignatureDrawing(signature: signature)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Signature")
    }

    private var bars: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Self.barWidths, id: \.self) { width in
                RoundedRectangle(cornerRadius: 3)
                    .fill(OvationPalette.selection)
                    .frame(width: width, height: 10)
            }
            if let stillLoading = review.signatureStillLoading {
                Text(stillLoading)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(OvationPalette.soft)
                    .frame(height: Self.stillLoadingLine)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(review.signatureStillLoading ?? InvoiceMail.waitingOnSignature)
    }

    private var refusal: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(InvoiceMail.signatureDidNotLoad)
                .foregroundStyle(OvationPalette.refusal)
            // Underlined and heavier at rest, so it reads as something to press
            // before the pointer reaches it.
            Button { review.tryLoadingSignatureAgain() } label: {
                Text("Try again")
                    .fontWeight(.semibold)
                    .underline()
                    .foregroundStyle(OvationPalette.accent)
            }
            .buttonStyle(WholeTarget())
        }
        .font(.system(size: SignatureDrawing.unsized))
        .frame(minHeight: SignatureDrawing.unsized * SignatureDrawing.lineHeight)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }
}

/// Offers what it holds no more than `most` in height, and is exactly as tall as
/// that then is. A frame with a greatest height is not this: it takes all the
/// height it is offered up to its greatest, so a short signature would stand in
/// the middle of room it does not need.
private struct NoTallerThan: Layout {
    let most: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = ProposedViewSize(width: proposal.width, height: min(proposal.height ?? most, most))
        return subviews.first?.sizeThatFits(offered) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A signature longer than its place, scrolled inside it. Its foot fades while
/// lines wait below, because a place that ends on a whole line reads as the whole
/// signature, and the fade goes once the last line is shown.
struct SignatureScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var moreBelow = true

    var body: some View {
        ScrollView { content }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                ReviewSignaturePlace.continuesBelow(
                    top: geometry.contentOffset.y,
                    shown: geometry.containerSize.height,
                    whole: geometry.contentSize.height)
            } action: { _, more in
                moreBelow = more
            }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: moreBelow ? ReviewSignaturePlace.fade : 0)
                }
            }
    }
}

/// One dashed line across whatever width it is given.
struct DashedRule: View {
    var body: some View {
        Line()
            .stroke(OvationPalette.rule, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

/// A signature drawn as Gmail formats it, at the size the sheet draws it.
struct SignatureDrawing: View {
    let signature: ReviewSignature

    /// The size the sheet draws text nobody sized, which Gmail draws at
    /// `SignatureMarkup.unsizedText`. Every size and picture is scaled by the same
    /// amount, so the signature keeps its proportions.
    static let unsized: CGFloat = 12.5
    static let scale = unsized / SignatureMarkup.unsizedText
    /// A line's height against its text size, as Gmail sets its messages.
    static let lineHeight: CGFloat = 1.5

    /// Words Gmail colored keep their color. Words nobody colored take the
    /// sheet's own: its accent on a link, its ink where they are bold, as the
    /// settled design draws the name, and its quiet ink otherwise.
    static func color(of style: SignatureMarkup.Style) -> Color {
        if let color = style.color { return Color(hex: color.hex) }
        if style.isLink { return OvationPalette.accent }
        return style.bold ? OvationPalette.ink : OvationPalette.soft
    }

    var body: some View {
        SignatureBlocks(blocks: signature.drawn.blocks, pictures: signature.pictures)
    }
}

private struct SignatureBlocks: View {
    let blocks: [SignatureMarkup.Block]
    let pictures: [String: SignaturePicture]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .line(let pieces):
                    SignatureLine(pieces: pieces, pictures: pictures)
                case .table(let rows):
                    Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                            GridRow {
                                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                                    // Erased, since a cell holds blocks of its own and
                                    // a view cannot name itself in its own type.
                                    AnyView(SignatureBlocks(blocks: cell, pictures: pictures))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One line: its words as one run of text that wraps, and its pictures standing on
/// the line the words sit on.
private struct SignatureLine: View {
    let pieces: [SignatureMarkup.Piece]
    let pictures: [String: SignaturePicture]

    private enum Part {
        case words(AttributedString)
        case picture(SignatureMarkup.Picture, SignaturePicture)
    }

    var body: some View {
        let parts = self.parts
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case .words(let words):
                    Text(words).lineSpacing(3)
                case .picture(let asked, let held):
                    let size = Self.size(of: asked, holding: held)
                    // AT THE SIZE ASKED FOR, AND SMALLER ONLY WHERE THE BOX IS NARROWER
                    // than the picture: it takes its room before the words beside
                    // it do, so words never squeeze it.
                    Image(decorative: held.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(size, contentMode: .fit)
                        .frame(idealWidth: size.width, idealHeight: size.height)
                        .frame(maxWidth: size.width, maxHeight: size.height)
                        .layoutPriority(1)
                }
            }
        }
        .frame(minHeight: tallestText * SignatureDrawing.lineHeight)
        // A picture stands on the line its words would sit on, so the line keeps
        // the room under it that letters reaching below the line are given.
        .padding(.bottom, holdsOnlyPictures ? SignatureDrawing.unsized * 0.4 : 0)
    }

    private var holdsOnlyPictures: Bool {
        !pieces.isEmpty && pieces.allSatisfy { if case .picture = $0 { true } else { false } }
    }

    /// The largest text on the line, or unsized text's on a line with no words,
    /// which is what a blank line is as tall as.
    private var tallestText: CGFloat {
        if holdsOnlyPictures { return 0 }
        let sizes = pieces.compactMap { piece -> CGFloat? in
            if case .words(_, let style) = piece { return Self.points(style) }
            return nil
        }
        return sizes.max() ?? SignatureDrawing.unsized
    }

    /// Neighboring words joined into one run, so they wrap as one.
    private var parts: [Part] {
        var parts: [Part] = []
        for piece in pieces {
            switch piece {
            case .words(let text, let style):
                let run = Self.run(text, style)
                if case .words(let earlier)? = parts.last {
                    parts[parts.count - 1] = .words(earlier + run)
                } else {
                    parts.append(.words(run))
                }
            case .picture(let asked):
                // A signature that exists holds every picture it names.
                if let held = pictures[asked.source] { parts.append(.picture(asked, held)) }
            }
        }
        return parts
    }

    private static func points(_ style: SignatureMarkup.Style) -> CGFloat {
        (style.size ?? SignatureMarkup.unsizedText) * SignatureDrawing.scale
    }

    private static func run(_ text: String, _ style: SignatureMarkup.Style) -> AttributedString {
        var run = AttributedString(text)
        var font = Font.system(size: points(style), weight: style.bold ? .semibold : .regular)
        if style.italic { font = font.italic() }
        run.font = font
        run.foregroundColor = SignatureDrawing.color(of: style)
        if style.underlined { run.underlineStyle = .single }
        if style.struck { run.strikethroughStyle = .single }
        return run
    }

    /// The size the markup asks for, or the picture's own where it names none, a
    /// missing side taken from the picture's shape.
    private static func size(of asked: SignatureMarkup.Picture, holding held: SignaturePicture) -> CGSize {
        let natural = CGSize(width: held.image.width, height: held.image.height)
        let shape = natural.height > 0 ? natural.width / natural.height : 1
        let size: CGSize
        switch (asked.width, asked.height) {
        case (let width?, let height?): size = CGSize(width: width, height: height)
        case (let width?, nil): size = CGSize(width: width, height: width / shape)
        case (nil, let height?): size = CGSize(width: height * shape, height: height)
        case (nil, nil): size = natural
        }
        return CGSize(width: size.width * SignatureDrawing.scale, height: size.height * SignatureDrawing.scale)
    }
}
