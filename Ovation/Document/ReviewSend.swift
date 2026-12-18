// ovation#42. The half of the review sheet that sends: the subject, the message, the
// Send, and what the sheet becomes once Send is pressed.
//
// DRAWN FROM THE SETTLED RECORD, `docs/design/review-send.html`: the subject is
// "Invoice N, shoot", the message is editable in place and an empty one greys Send with
// the one sentence it is waiting on (Dan, 2026-09-09), and on Send the sheet BECOMES the
// outcome. Working, sent and not sent are visibly different, and working counts the
// seconds so it can never look stalled (PRD 33). There is no spinner anywhere.
//
// IT DECIDES NOTHING. Every sentence comes from `InvoiceReview` and the sender behind it.
import SwiftUI

struct ReviewMessage: View {
    @Bindable var review: InvoiceReview
    /// True where the sheet is measuring the part of itself that has to fit its
    /// size: a signature is then drawn no taller than the least room it is ever
    /// given, because past that it scrolls in its own place (ovation#393).
    var signatureAtItsSmallest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReviewFieldLabel(text: "Subject")
            Text(review.subject).font(.system(size: 13))

            ReviewMessageField(review: review, signatureAtItsSmallest: signatureAtItsSmallest)

            if let waiting = review.whyMessageIsWaiting {
                Text(waiting)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.soft)
            }

            HStack {
                Spacer()
                // GREYED, NEVER ABSENT, with its reason on the sheet (L109): the empty
                // message's above, the signature's in the signature's own place. The
                // same reason is what hovering over it says.
                Button("Send") { Task { await review.send() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(review.whySendIsWaiting != nil)
                    .help(review.whySendIsWaiting ?? "")
            }
        }
        .padding(.top, 12)
    }

    /// The least the message is given to be written in, whatever is under it:
    /// five lines and a little.
    static let smallestMessage: CGFloat = 86
}

/// The Message field: its label, and the one box that holds the message and the
/// signature under it. It is the part the signature's settled design draws, so it
/// stands alone where that design is scored.
struct ReviewMessageField: View {
    @Bindable var review: InvoiceReview
    var signatureAtItsSmallest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReviewFieldLabel(text: "Message")
            // THE DESIGN SYSTEM'S OWN EDITING CONTROL, the same bordered box the
            // Settings pane uses, never the platform's bare default (L607). ONE BOX
            // HOLDS THE MESSAGE AND THE SIGNATURE UNDER IT (PRD 52i), because that is
            // the order the client reads them in; only the message is edited.
            VStack(alignment: .leading, spacing: 0) {
                TextEditor(text: $review.message)
                    .font(.system(size: 13))
                    .frame(minHeight: ReviewMessage.smallestMessage)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Message")
                // THE SIGNATURE TAKES ITS ROOM FIRST, and the message everything
                // else, never less than its smallest: offered second, a signature
                // would be squeezed into a scroll while the message stood half empty.
                ReviewSignaturePlace(review: review, atItsSmallest: signatureAtItsSmallest)
                    .layoutPriority(1)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(OvationPalette.background))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(OvationPalette.rule))
        }
    }
}

private struct ReviewFieldLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

/// What the sheet becomes once Send is pressed.
struct ReviewOutcome: View {
    let review: InvoiceReview
    let close: () -> Void
    @State private var askingToSettle = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch review.state {
            case .ready:
                EmptyView()
            case .working(let since):
                big("Sending")
                // THE SECONDS COUNT, so a send in progress can never be mistaken for one
                // that stalled (PRD 33).
                TimelineView(.periodic(from: since, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(since)))
                    Text("Sending through Gmail, \(seconds)s")
                        .font(.system(size: 13))
                        .foregroundStyle(OvationPalette.soft)
                }
            case .sent(let at, let to, let notRecorded):
                // A REMINDER OR A COPY NAMES NO INVOICE NUMBER, because it issues
                // nothing (ovation#548); it is kept in the invoice's history instead
                // (ovation#596), and where that record failed, this says so.
                let time = at.formatted(date: .omitted, time: .shortened)
                big(review.sentHeading)
                Text(review.sentLine(time: time, to: to))
                    .font(.system(size: 13))
                if let notRecorded {
                    Text(notRecorded)
                        .font(.system(size: 13))
                        .foregroundStyle(OvationPalette.soft)
                }
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            case .refused(let sentence):
                big("Not sent")
                Text(sentence).font(.system(size: 13))
                HStack(spacing: 12) {
                    Button("Try again") { review.tryAgain() }
                        .keyboardShortcut(.defaultAction)
                    Button("Close", action: close)
                }
            case .couldNotTell(let sentence):
                big("Could not tell whether it went")
                Text(sentence).font(.system(size: 13))
                // ovation#471. The one thing Dan may say about it: that it did not go.
                // Only about the FIRST send, which issued the invoice (ovation#548).
                HStack(spacing: 12) {
                    if review.offersMarkUnsent {
                        Button("Mark unsent") { askingToSettle = true }
                    }
                    Button("Close", action: close)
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
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func big(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .regular, design: .serif))
            .foregroundStyle(OvationPalette.ink)
    }
}
