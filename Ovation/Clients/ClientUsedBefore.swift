// ovation#1055, PRD 38d and 38e. A client's addresses used before, as its page
// lists them under Invoices go to (docs/design/settled/client-past-addresses.html).
//
// A LINE EACH, AT REST: the address, then what went to it (Your own address first
// where it is Dan's sending address), then Remove. REMOVE ASKS FIRST, IN ITS LINE
// (D3): the line becomes the question with Remove and Keep, and only that second
// Remove writes. The question is the presenter's, derived from the sends it changes.
//
// Its own view so the design score draws the fact the Clients screen draws. It
// holds no state: what is being asked and what is saving are the page's.
import SwiftUI

/// One labeled fact of a client's page: the label in its column, the value after it.
struct ClientFact<Value: View>: View {
    let label: String
    let value: Value

    init(label: String, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(OvationPalette.faint)
                .frame(width: 128, alignment: .leading)
            value
            Spacer(minLength: 0)
        }
        .font(.system(size: 13.5))
    }
}

struct ClientUsedBefore: View {
    let lines: [ClientsPresenter.PastAddress]
    /// The address whose Remove was pressed, whose line asks.
    var removing: String?
    /// The address whose removal is being written, whose line says Saving.
    var saving: String?
    /// The first Remove, or nil where nothing can write or another write is in
    /// flight; then Remove is drawn with nothing to press.
    var pressRemove: ((String) -> Void)?
    /// The second Remove, or nil where it cannot be pressed.
    var confirm: (() -> Void)?
    var keep: () -> Void = {}
    /// Where each part of a line at rest was drawn, in the fact's own space. Nil in
    /// the app; a test reads it to prove which part gives way when a line is short.
    var placed: ((PastAddressPart, CGRect) -> Void)?

    private static var space: String { "used before" }

    /// The line box each line stands centered in: the settled design's 20.92 point
    /// line at 13.5 points, and its 20.1 for the question's 13, on whole points.
    private static let lineHeight: CGFloat = 21
    private static let askingHeight: CGFloat = 20

    var body: some View {
        ClientFact(label: "Used before") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines) { line in
                    if removing == line.address && saving != line.address {
                        asking(line)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            address(line)
                                .modifier(ReportsPlacement(key: .address(line.address), in: Self.space, to: placed))
                            if saving == line.address {
                                ClientsView.savingWord
                            } else {
                                // THE ADDRESS GIVES WAY, in its middle: the system face
                                // draws a found line wider than the settled 428 point
                                // column, and only the address stays readable cut short.
                                // Remove outranks the count, so a column too narrow for
                                // both still keeps the control whole.
                                Text(line.said)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(OvationPalette.faint)
                                    .lineLimit(1)
                                    .modifier(ReportsPlacement(key: .said(line.address), in: Self.space, to: placed))
                                    .layoutPriority(1)
                                ActionWord(word: "Remove", size: 12.5,
                                           press: pressRemove.map { press in { press(line.address) } },
                                           spoken: "Remove \(line.address)")
                                    .modifier(ReportsPlacement(key: .remove(line.address), in: Self.space, to: placed))
                                    .layoutPriority(2)
                            }
                        }
                        .frame(minHeight: Self.lineHeight)
                    }
                }
            }
        }
        .coordinateSpace(name: Self.space)
    }

    private func address(_ line: ClientsPresenter.PastAddress) -> some View {
        Text(line.address)
            .foregroundStyle(OvationPalette.soft)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    /// The line asking, which wraps as the design's does: on one line where the
    /// address, the question and its two words fit, else the question and its words
    /// under the address.
    private func asking(_ line: ClientsPresenter.PastAddress) -> some View {
        let question = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(line.asking)
                .font(.system(size: 13))
                .foregroundStyle(OvationPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                ActionWord(word: "Remove", size: 12.5, press: confirm, spoken: "Remove \(line.address)")
                ActionWord(word: "Keep", size: 12.5, press: keep)
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                address(line)
                question
            }
            .frame(minHeight: Self.lineHeight)
            VStack(alignment: .leading, spacing: 2) {
                address(line).frame(minHeight: Self.lineHeight)
                question.frame(minHeight: Self.askingHeight)
            }
        }
    }
}


/// One part of a past address's line at rest whose placement a test can ask about,
/// keyed by the line's address.
enum PastAddressPart: Hashable {
    case address(String)
    case said(String)
    case remove(String)
}
