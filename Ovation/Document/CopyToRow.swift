import SwiftUI

struct CopyToRow: View {
    static let below: CGFloat = 6
    static let aboveAddSomeone: CGFloat = 3
    static let line: CGFloat = 20
    static let ringWidth: CGFloat = 2
    static let ringOutset: CGFloat = 2

    let review: InvoiceReview
    @FocusState private var isTyping: Bool

    var body: some View {
        ReviewField(label: "Copy to") {
            VStack(alignment: .leading, spacing: 0) {
                if !review.copyTo.copied.isEmpty {
                    ReviewAddresses(line: Self.line, apart: Self.below) {
                        ForEach(review.copyTo.copied, id: \.self, content: listed)
                    }
                    .padding(.bottom, Self.below)
                }
                if review.copyTo.typed == nil {
                    Button("Add someone") { review.copyTo.addSomeone() }
                        .buttonStyle(WholeTarget(Rectangle()))
                        .typeFace(.detail)
                        .foregroundStyle(OvationPalette.soft)
                        .padding(.top, Self.aboveAddSomeone)
                        .padding(.bottom, 1)
                } else {
                    field
                }
                if review.copyTo.isWaiting {
                    said(CopyTo.notAnAddress, OvationPalette.refusal)
                }
                if let nobody = review.whyNobodyCopiedGetsIt {
                    said(nobody, OvationPalette.quiet)
                }
            }
        }
    }

    private func listed(_ address: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(address)
                .typeFace(.figureDetail)
                .foregroundStyle(OvationPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Remove") { review.copyTo.remove(address) }
                .buttonStyle(WholeTarget(Rectangle()))
                .typeFace(.note)
                .foregroundStyle(OvationPalette.faint)
                .accessibilityLabel("Remove \(address)")
        }
        .frame(minHeight: Self.line, alignment: .top)
    }

    private var field: some View {
        TextField("", text: Binding { review.copyTo.typed ?? "" } set: { review.copyTo.type($0) })
            .textFieldStyle(.plain)
            .typeFace(.figureDetail)
            .foregroundStyle(OvationPalette.ink)
            .padding(.horizontal, 9)
            .frame(height: 29)
            .background(RoundedRectangle(cornerRadius: 5).fill(OvationPalette.sunk))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(review.copyTo.isWaiting ? OvationPalette.refusalRule : OvationPalette.rule))
            .overlay {
                RoundedRectangle(cornerRadius: 5 + Self.ringOutset)
                    .stroke(OvationPalette.accent, lineWidth: Self.ringWidth)
                    .padding(-Self.ringOutset)
                    .opacity(isTyping ? 1 : 0)
            }
            .accessibilityLabel("Copy to")
            .focused($isTyping)
            .onAppear { isTyping = true }
            .onSubmit(review.finishCopyingTo)
            .onChange(of: isTyping) { was, now in
                if was && !now { review.finishCopyingTo() }
            }
    }

    private func said(_ sentence: String, _ color: Color) -> some View {
        Text(sentence)
            .typeFace(.detail)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

struct ReviewAddresses<Lines: View>: View {
    static func room(line: CGFloat, apart: CGFloat) -> CGFloat { 4 * (line + apart) + line / 2 }

    let line: CGFloat
    let apart: CGFloat
    @ViewBuilder let lines: Lines

    var body: some View {
        NoTallerThan(least: Self.room(line: line, apart: apart), most: Self.room(line: line, apart: apart)) {
            ScrollsWhenLong {
                VStack(alignment: .leading, spacing: apart) { lines }
            }
        }
    }
}
