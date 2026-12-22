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
        /// Between the actions where they are drawn with More, as the settled
        /// design's frames at the narrowest width draw them (ovation#1080).
        static let narrowGap: CGFloat = 12
        static let height: CGFloat = rule + above + line + below
    }

    /// Where the foot, its date, its More word and each warning above it were laid
    /// out, so a hosted test can hold the foot to one row on the laid out screen
    /// (ovation#930, ovation#1080).
    struct FootLaid: Equatable {
        var band: CGRect?
        var date: CGRect?
        var more: CGRect?
        var second: CGRect?
        var sentences: [CGRect] = []
        /// The Edit menu's words drawn in the row itself, none where they are behind More.
        var menuWords: [CGRect] = []
    }

    enum FootPlace {
        case band, date, more, second, sentence, menuWord
    }

    struct FootLaidKey: PreferenceKey {
        static let defaultValue = FootLaid()
        static func reduce(value: inout FootLaid, nextValue: () -> FootLaid) {
            let next = nextValue()
            value.band = value.band ?? next.band
            value.date = value.date ?? next.date
            value.more = value.more ?? next.more
            value.second = value.second ?? next.second
            value.sentences += next.sentences
            value.menuWords += next.menuWords
        }
    }
}

extension View {
    /// Reports this view's frame as one place in the invoice's foot.
    func reportsFootPlace(_ place: InvoiceScreenView.FootPlace) -> some View {
        background {
            GeometryReader { space in
                let frame = space.frame(in: .global)
                Color.clear.preference(key: InvoiceScreenView.FootLaidKey.self, value: {
                    switch place {
                    case .band: return .init(band: frame)
                    case .date: return .init(date: frame)
                    case .more: return .init(more: frame)
                    case .second: return .init(second: frame)
                    case .sentence: return .init(sentences: [frame])
                    case .menuWord: return .init(menuWords: [frame])
                    }
                }())
            }
        }
    }
}
