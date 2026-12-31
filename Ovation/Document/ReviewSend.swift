import SwiftUI

struct ReviewMessage: View {
    @Bindable var review: InvoiceReview

    static let smallestMessage: CGFloat = 86
    static let tallestMessage = 10.5 * OvationType.body.line
    static let inset: CGFloat = 7

    static func height(of message: String, acrossEditor editor: CGFloat) -> CGFloat {
        let editorsOwnInset: CGFloat = 5
        let width = editor - 2 * editorsOwnInset
        let font = OvationType.body.drawnFont
        func tall(_ words: String) -> CGFloat {
            (words as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading],
                                             attributes: [.font: font]).height
        }
        return (tall(message + " ") / tall(" ")).rounded() * OvationType.body.pitch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReviewField(label: "Subject") {
                Text(review.subject)
                    .typeFace(.row)
                    .foregroundStyle(OvationPalette.ink)
            }
            ReviewMessageField(review: review)
                .padding(.vertical, ReviewField<EmptyView>.room)
        }
    }
}

struct ReviewMessageField: View {
    static let written = "the written message"

    @Bindable var review: InvoiceReview
    @State private var editor = CGSize(width: ReviewSheet.fieldWidth - 2 * ReviewMessage.inset, height: 0)

    private var written: CGFloat { ReviewMessage.height(of: review.message, acrossEditor: editor.width) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReviewFieldLabel(text: "Message")
            VStack(alignment: .leading, spacing: 0) {
                TextEditor(text: $review.message)
                    .typeFace(.body)
                    .foregroundStyle(OvationPalette.soft)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(written <= editor.height + 0.5)
                    .accessibilityLabel("Message")
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { editor = $0 }
                    .frame(minHeight: min(max(written, ReviewMessage.smallestMessage), ReviewMessage.tallestMessage))
                    .padding(.horizontal, ReviewMessage.inset)
                    .padding(.top, 10)
                    .padding(.bottom, 9)
                    .id(Self.written)
                ReviewSignaturePlace(review: review)
                    .layoutPriority(1)
            }
            .background(RoundedRectangle(cornerRadius: 5).fill(OvationPalette.background))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(OvationPalette.rule))
            if let waiting = review.whyMessageIsWaiting {
                Text(waiting)
                    .typeFace(.detail)
                    .foregroundStyle(OvationPalette.refusal)
                    .padding(.top, 8)
            }
        }
    }
}

struct ReviewField<Content: View>: View {
    static var room: CGFloat { 11 }

    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReviewFieldLabel(text: label)
            content
        }
        .padding(.vertical, Self.room)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { SheetRule(color: OvationPalette.ruleSoft) }
    }
}

struct ReviewFieldLabel: View {
    static let below: CGFloat = 5

    let text: String

    var body: some View {
        Text(text)
            .typeFace(.label)
            .textCase(.uppercase)
            .kerning(1.26)
            .foregroundStyle(OvationPalette.faint)
            .padding(.bottom, Self.below)
    }
}

struct ReviewOutcome: View {
    static let sentenceWidth: CGFloat = 356
    static let apart: CGFloat = 10

    let review: InvoiceReview
    let close: () -> Void
    @State private var askingToSettle = false

    var body: some View {
        VStack(alignment: .center, spacing: Self.apart) {
            switch review.state {
            case .ready:
                EmptyView()
            case .working:
                big("Sending")
                EverySecond {
                    said("Sending through Gmail, \(review.secondsSending ?? 0)s")
                }
            case .sent(let at, let to, let copied, let notRecorded):
                let time = at.formatted(date: .omitted, time: .shortened)
                big(review.sentHeading)
                said(review.sentLine(time: time, to: to, copied: copied), notRecorded)
                ways {
                    Button("Done", action: close)
                        .buttonStyle(QuietButton())
                        .keyboardShortcut(.defaultAction)
                }
            case .refused(let sentence):
                big("Not sent", OvationPalette.refusal)
                said(sentence)
                ways {
                    Button("Close", action: close)
                        .buttonStyle(QuietButton())
                    Button("Try again") { review.tryAgain() }
                        .buttonStyle(FilledButton())
                        .keyboardShortcut(.defaultAction)
                }
            case .notSentNotRecorded(let sentence):
                unsettled("Not sent", sentence)
            case .couldNotTell(let sentence):
                unsettled("Could not tell whether it went", sentence)
            }
        }
        .padding(.vertical, 54)
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
    }

    private func big(_ text: String, _ color: Color = OvationPalette.ink) -> some View {
        Text(text)
            .typeStyle(.outcome)
            .foregroundStyle(color)
    }

    @ViewBuilder
    private func unsettled(_ heading: String, _ sentence: String) -> some View {
        big(heading, OvationPalette.refusal)
        said(sentence)
        ways {
            if review.offersMarkUnsent {
                Button("Mark unsent") { askingToSettle = true }
                    .buttonStyle(QuietButton())
            }
            Button("Close", action: close)
                .buttonStyle(QuietButton())
        }
        .confirmationDialog("Mark unsent?", isPresented: $askingToSettle) {
            Button("Mark unsent", role: .destructive) {
                Task { await review.markNotSent() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(SendSettler.confirmation(number: review.number))
        }
    }

    private func said(_ first: String, _ second: String? = nil) -> some View {
        let sentences = VStack(alignment: .center, spacing: Self.apart) {
            sentence(first)
            if let second { sentence(second) }
        }
        return ViewThatFits(in: .vertical) {
            sentences
            SignatureScroll { sentences.frame(maxWidth: .infinity) }
        }
    }

    private func sentence(_ text: String) -> some View {
        Text(text)
            .typeFace(.outcomeSentence)
            .foregroundStyle(OvationPalette.soft)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Self.sentenceWidth)
    }

    private func ways(@ViewBuilder _ buttons: () -> some View) -> some View {
        HStack(spacing: 12) { buttons() }
            .padding(.top, 8)
    }
}
