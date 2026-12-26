import PDFKit
import SwiftUI

struct ReviewSheet: View {

    @Bindable var presenter: ReviewSheetPresenter
    var review: InvoiceReview?
    var close: () -> Void

    @State private var page: InvoicePage
    @State private var failure: String?

    init(presenter: ReviewSheetPresenter, review: InvoiceReview? = nil,
         page: InvoicePage = InvoicePage(), close: @escaping () -> Void) {
        self.presenter = presenter
        self.review = review
        self._page = State(initialValue: page)
        self.close = close
    }

    static let size = CGSize(width: 800, height: 560)
    static let edge: CGFloat = 1
    static let pageColumn: CGFloat = 402
    static let railInset: CGFloat = 20
    static let fieldWidth = size.width - 2 * edge - pageColumn - 2 * railInset
    static let recipientsApart: CGFloat = 4

    static var smallestHeight: CGFloat {
        min(size.height, OvationWindow.minimumHeight - ShellView.titleBarHeight - 2 * FloatingSheet<EmptyView>.margin)
    }

    var body: some View {
        NoTallerThan(least: 0, most: Self.size.height) { sheet }
            .ovationAppearance()
            .onAppear(perform: showPage)
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            if let review, review.state != .ready {
                ReviewOutcome(review: review, close: close)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    stage
                    ScrollViewReader { fields in
                        FillsOrScrolls { rail }
                            .onChange(of: review?.message) { fields.scrollTo(ReviewMessageField.written) }
                    }
                }
                .frame(maxHeight: .infinity)
                bottom
            }
        }
        .padding(Self.edge)
        .overlay {
            RoundedRectangle(cornerRadius: FloatingSheet<EmptyView>.cornerRadius)
                .strokeBorder(OvationPalette.rule, lineWidth: Self.edge)
        }
        .frame(width: Self.size.width)
    }

    private var isReady: Bool { review.map { $0.state == .ready } ?? true }

    var fixedPart: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            bottom
        }
        .padding(Self.edge)
    }

    @ViewBuilder private var top: some View {
        header
        SheetRule()
        if let redirected = review?.destinationWarning {
            Text(redirected)
                .typeFace(.action)
                .foregroundStyle(OvationPalette.onRedirectBand)
                .modifier(SheetBand(ground: OvationPalette.redirectBand))
        }
        if let due = presenter.dueDateWarning, isReady {
            Text(due)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.onWarningBand)
                .modifier(SheetBand(ground: OvationPalette.warningBand))
            SheetRule(color: OvationPalette.warningBandRule)
        }
    }

    @ViewBuilder private var bottom: some View {
        SheetRule()
        foot
    }

    var foot: some View { ReviewFoot(review: review, cancel: close) }

    var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("Review and send")
                .typeStyle(.pageTitle)
                .foregroundStyle(OvationPalette.ink)
            Text(presenter.subtitle)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.quiet)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(OvationPalette.chrome)
    }

    private var stage: some View {
        VStack(alignment: .center, spacing: 10) {
            Button(action: openPage) {
                Text("Press the page to read it at full size")
                    .typeFace(.note)
                    .foregroundStyle(OvationPalette.quiet)
            }
            .buttonStyle(WholeTarget())

            if let failure {
                Text(failure)
                    .typeFace(.body)
                    .foregroundStyle(OvationPalette.soft)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else {
                ScrollView {
                    InvoicePaper(bytes: page.bytes, scale: .fitted, press: openPage)
                        .pointerStyle(.zoomIn)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 18)
                }
            }
        }
        .padding(.top, 18)
        .frame(width: Self.pageColumn - 1)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(OvationPalette.sunk)
        .padding(.trailing, 1)
        .background(OvationPalette.rule)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReviewField(label: "Going to") { recipients }
            if let review {
                CopyToRow(review: review)
                ReviewMessage(review: review)
            }
        }
        .padding(.horizontal, Self.railInset)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var recipients: some View {
        if let nowhere = presenter.noRecipientsSentence, review?.destinationWarning == nil {
            Text(nowhere)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.ink)
        } else {
            VStack(alignment: .leading, spacing: Self.recipientsApart) {
                ReviewAddresses(line: OvationType.figureDetail.line, apart: Self.recipientsApart) {
                    ForEach(review?.goingTo ?? presenter.recipients, id: \.self) { address in
                        Text(address)
                            .typeFace(.figureDetail)
                            .foregroundStyle(OvationPalette.ink)
                    }
                }
                if let passedOver = presenter.passedOver, review?.destinationWarning == nil {
                    Text("not \(passedOver), who booked it")
                        .typeFace(.note)
                        .foregroundStyle(OvationPalette.quiet)
                }
            }
        }
    }

    private func showPage() {
        do {
            try presenter.show(on: page)
            failure = nil
        } catch {
            failure = "This invoice could not be drawn, so there is nothing to review yet."
        }
    }

    private func openPage() {
        do {
            try presenter.openPage()
            failure = nil
        } catch {
            failure = "This invoice could not be drawn, so there is nothing to review yet."
        }
    }
}

struct SheetRule: View {
    var color = OvationPalette.rule

    var body: some View { Rectangle().fill(color).frame(height: 1) }
}

private struct SheetBand: ViewModifier {
    let ground: Color

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ground)
            .accessibilityAddTraits(.isStaticText)
    }
}

struct InvoicePaper: View {
    let bytes: Data?
    let scale: InvoicePageScale
    var press: (() -> Void)?

    var body: some View {
        InvoicePageView(bytes: bytes, scale: scale)
            .allowsHitTesting(false)
            .frame(width: scale.width, height: scale.height)
            .overlay {
                if let press {
                    Button(action: press) { Color.clear }
                        .buttonStyle(WholeTarget())
                        .accessibilityHidden(true)
                } else {
                    Color.clear.contentShape(Rectangle())
                }
            }
            .accessibilityLabel("The invoice that ships, as it will be sent")
            .background { PageShadow() }
            .overlay { Rectangle().strokeBorder(OvationPalette.rule, lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct PageShadow: View {
    var body: some View {
        Rectangle().fill(.white)
            .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.10), radius: 10, y: 8)
    }
}

@MainActor
@Observable
final class InvoicePage: InvoicePageSink {
    private(set) var bytes: Data?

    func display(_ bytes: Data) { self.bytes = bytes }
}

private struct InvoicePageView: NSViewRepresentable {
    let bytes: Data?
    let scale: InvoicePageScale

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = false
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = false
        view.backgroundColor = .clear
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if let bytes, view.document?.dataRepresentation() != bytes {
            view.document = PDFDocument(data: bytes)
        }
        view.scaleFactor = scale.factor
    }
}
