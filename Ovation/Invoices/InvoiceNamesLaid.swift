import SwiftUI

extension InvoiceScreenView {
    struct NamesLaid: Equatable {
        var head: CGRect?
        var lines: [CGRect] = []
    }

    enum NamePlace {
        case head, line
    }

    struct NamesLaidKey: PreferenceKey {
        static let defaultValue = NamesLaid()
        static func reduce(value: inout NamesLaid, nextValue: () -> NamesLaid) {
            let next = nextValue()
            value.head = value.head ?? next.head
            value.lines += next.lines
        }
    }
}

extension View {
    func reportsNamePlace(_ place: InvoiceScreenView.NamePlace) -> some View {
        background {
            GeometryReader { space in
                let frame = space.frame(in: .global)
                Color.clear.preference(key: InvoiceScreenView.NamesLaidKey.self,
                                       value: place == .head ? .init(head: frame) : .init(lines: [frame]))
            }
        }
    }
}
