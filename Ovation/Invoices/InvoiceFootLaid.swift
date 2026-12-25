import SwiftUI

extension InvoiceScreenView {
    enum FootBand {
        static let rule: CGFloat = 1
        static let above: CGFloat = 14
        static let below: CGFloat = 15
        static let line: CGFloat = OvationType.prominentAction.line
        static let gap: CGFloat = 16
        static let narrowGap: CGFloat = 12
        static let height: CGFloat = rule + above + line + below
    }

    struct FootLaid: Equatable {
        var band: CGRect?
        var date: CGRect?
        var more: CGRect?
        var second: CGRect?
        var sentences: [CGRect] = []
        var menuWords: [CGRect] = []
        var tip: CGRect?
    }

    enum FootPlace {
        case band, date, more, second, sentence, menuWord, tip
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
            value.tip = value.tip ?? next.tip
        }
    }
}

extension View {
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
                    case .tip: return .init(tip: frame)
                    }
                }())
            }
        }
    }
}
