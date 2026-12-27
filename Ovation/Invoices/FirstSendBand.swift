import SwiftUI

extension InvoiceScreenPresenter {

    struct FirstSendFacts {
        var numbersShared: Set<Int64>
        var underWay: Set<UUID> = []
        var foundNotRecorded: FoundSend?
        var correctionFoundNotRecorded: FoundSend?
        var firstSendsAreLookedFor: Bool
    }

    enum FirstSend: Equatable {
        case underWay
        case lost(LostFirstSend)
        case foundNotRecorded(number: Int64?, at: Date)
        case couldBeOneOf(WhichSend)

        init?(_ invoice: Invoice, knowing facts: FirstSendFacts, readOn today: BusinessDate) {
            guard invoice.closure == nil, !invoice.sentStatus.wasSent else { return nil }
            if case .attempting = invoice.sentStatus, facts.underWay.contains(invoice.id) {
                self = .underWay
            } else if let found = facts.foundNotRecorded {
                self = WhichSend(invoice, found: found, readOn: today).map(Self.couldBeOneOf)
                    ?? .foundNotRecorded(number: invoice.number, at: found.at)
            } else if let lost = LostFirstSend(invoice, numbersShared: facts.numbersShared,
                                                 firstSendsAreLookedFor: facts.firstSendsAreLookedFor) {
                self = .lost(lost)
            } else {
                return nil
            }
        }

        func band(at now: Date) -> String? {
            switch self {
            case .underWay: return nil
            case .lost(let lost): return lost.band(at: now)
            case .foundNotRecorded(let number, let at):
                return FoundNotRecorded.band(number: number, foundAt: at, readOn: .stamping(now))
            case .couldBeOneOf(let which): return which.band(readOn: .stamping(now))
            }
        }

        var footAction: FootAction {
            switch self {
            case .lost: return .markUnsent
            case .couldBeOneOf: return .sayWhichSend
            case .underWay, .foundNotRecorded: return .none
            }
        }

        var which: WhichSend? {
            guard case .couldBeOneOf(let which) = self else { return nil }
            return which
        }
    }

    struct FoundWithoutItsCharges: Equatable {
        let says: String
        let pdf: InvoiceHistory.Entry?

        init?(_ invoice: Invoice, history: InvoiceHistory, readOn today: BusinessDate) {
            guard invoice.wasFoundWithoutItsCharges, case .sent(_, let at) = invoice.sentStatus else { return nil }
            let named = invoice.number.map { "Invoice \($0)" } ?? "This invoice"
            let day = BusinessCalendar.dayInASentence(at, readOn: today).map { " on \($0)" } ?? ""
            says = "\(named) was marked unsent, and Gmail now shows it did go out\(day). Ovation did not keep what "
                + "that email charged, so this page may differ from the PDF the client has."
            let went = invoice.orderedSentMessages.last { $0.kind == .invoice }?.document
            pdf = went.flatMap { document in history.entries.last { $0.pdf == .kept(document) } }
        }
    }
}

struct HeadBand<Content: View>: View {
    let id: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) { content }
            .padding(.horizontal, InvoiceScreenView.Column.sideMargin)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OvationPalette.sunk)
            .overlay(alignment: .bottom) { Divider().overlay(OvationPalette.rule) }
            .accessibilityIdentifier(id)
    }
}

struct BandWords: View {
    let words: String

    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words)
            .typeFace(.body)
            .foregroundStyle(OvationPalette.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct FirstSendBand: View {
    static let id = "invoice-first-send-band"

    let firstSend: InvoiceScreenPresenter.FirstSend
    let now: () -> Date

    var body: some View {
        EverySecond {
            if let words = firstSend.band(at: now()) {
                HeadBand(id: Self.id) { BandWords(words) }
            }
        }
    }
}

struct FoundWithoutItsChargesBand: View {
    static let id = "invoice-found-without-its-charges-band"
    static let word = "Open the PDF that went"

    let found: InvoiceScreenPresenter.FoundWithoutItsCharges
    let pdf: InvoiceHistory.PDFLine?
    let open: ((InvoiceHistory.Entry) -> Void)?

    var body: some View {
        HeadBand(id: Self.id) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                BandWords(found.says)
                if let entry = found.pdf, let pdf, let word = pdf.word {
                    ActionWord(word: pdf == .openPDF ? Self.word : word, style: .body,
                               press: open.map { open in { open(entry) } },
                               notYet: InvoiceScreenView.nothingOpensAFile, treatment: .heldBack)
                        .fixedSize()
                }
            }
            if let said = pdf?.said {
                Text(said)
                    .typeFace(pdf?.isARefusal == true ? .pdfRefusal : .detail)
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
