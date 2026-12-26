import SwiftUI

enum InvoicePanelDesign: CaseIterable {
    case newType
    case asking
    case sends
    case date
    case deleting
    case deletingWithMoney
    case payment

    var width: CGFloat {
        switch self {
        case .newType: 344
        case .asking, .deleting: 380
        case .deletingWithMoney: 420
        case .date, .sends: 520
        case .payment: 360
        }
    }

    var top: CGFloat? {
        switch self {
        case .newType, .asking, .sends: 210
        case .date: 56
        case .deleting, .deletingWithMoney: 64
        case .payment: nil
        }
    }

    var isOutlined: Bool { self != .payment }

    var padding: EdgeInsets {
        isOutlined ? EdgeInsets(top: 17, leading: 19, bottom: 15, trailing: 19)
                   : EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20)
    }
}

struct InvoicePanel<Content: View>: View {

    let design: InvoicePanelDesign
    var outside: (() -> Void)?
    let escape: (() -> Void)?
    let content: () -> Content

    init(_ design: InvoicePanelDesign, outside: (() -> Void)? = nil, escape: (() -> Void)?,
         @ViewBuilder content: @escaping () -> Content) {
        self.design = design
        self.outside = outside
        self.escape = escape
        self.content = content
    }

    var body: some View {
        floating(card)
    }

    private var card: some View {
        content()
            .padding(design.padding)
            .frame(width: design.width, alignment: .leading)
            .overlay {
                if design.isOutlined {
                    RoundedRectangle(cornerRadius: FloatingSheet<Content>.cornerRadius)
                        .strokeBorder(OvationPalette.rule, lineWidth: 1)
                }
            }
    }

    private func floating<Card: View>(_ card: Card) -> some View {
        FloatingSheet<Card>(below: 0, dim: design.isOutlined ? .faint : .light, reach: .window,
                            place: design.top.map(FloatingSheet<Card>.Place.top) ?? .centered,
                            lift: design.isOutlined ? .panel : .sheet, outside: outside, escape: escape) {
            card
        }
    }
}

struct PanelButton: View {

    let word: String
    let look: AskingPanelContent.Look
    var type: OvationType = .row
    var isOff = false
    let press: () -> Void

    init(_ word: String, _ look: AskingPanelContent.Look, type: OvationType = .row, isOff: Bool = false,
         press: @escaping () -> Void) {
        self.word = word
        self.look = look
        self.type = type
        self.isOff = isOff
        self.press = press
    }

    var body: some View {
        Button(action: press) {
            Text(word)
                .typeStyle(look == .quiet || isOff ? type : type.strong)
        }
        .buttonStyle(WholeTarget(fadesWhenDisabled: false))
        .foregroundStyle(isOff ? OvationPalette.faint : AskingPanel.color(of: look))
        .disabled(isOff)
    }
}
