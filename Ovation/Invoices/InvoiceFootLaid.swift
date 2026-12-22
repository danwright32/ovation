import SwiftUI

extension InvoiceScreenView {
    /// The settled designs' `.invfoot`: a one point rule, 14 points above and 15
    /// below a line as tall as the action word's 14.5 point type at 1.55.
    enum FootBand {
        static let rule: CGFloat = 1
        static let above: CGFloat = 14
        static let below: CGFloat = 15
        static let line: CGFloat = 14.5 * 1.55
        static let gap: CGFloat = 16
    }

    /// Where the foot's date and each sentence beside it were laid out, so a hosted
    /// test can hold the date to one line on the laid out screen (ovation#930).
    struct FootLaid: Equatable {
        var date: CGRect?
        var sentences: [CGRect] = []
    }

    struct FootLaidKey: PreferenceKey {
        static let defaultValue = FootLaid()
        static func reduce(value: inout FootLaid, nextValue: () -> FootLaid) {
            let next = nextValue()
            value.date = value.date ?? next.date
            value.sentences += next.sentences
        }
    }
}

extension View {
    /// Reports this view's frame as the foot's date, or as a sentence beside it.
    func reportsFootPlace(asDate: Bool) -> some View {
        background {
            GeometryReader { space in
                let frame = space.frame(in: .global)
                Color.clear.preference(key: InvoiceScreenView.FootLaidKey.self,
                                       value: asDate ? .init(date: frame) : .init(sentences: [frame]))
            }
        }
    }
}
