import Foundation
import SwiftData

enum FirstSendRefusal: LocalizedError, Equatable {
    case wentToAnotherClient

    var errorDescription: String? {
        switch self {
        case .wentToAnotherClient: return "the draft is now under another client"
        }
    }
}

extension Invoice {

    func keepChargesOfTheSend(_ attempt: SendAttempt, figures: SentFigures, in context: ModelContext) {
        dropChargesOfTheSend(in: context)
        let kept = SendCharges(startedAt: attempt.startedAt, clientID: client?.id, charging: charges, figures: figures)
        context.insert(kept)
        chargesOfTheSend = kept
    }

    func dropChargesOfTheSend(in context: ModelContext) {
        guard let kept = chargesOfTheSend else { return }
        chargesOfTheSend = nil
        context.delete(kept)
    }

    func answer(clearing attempt: SendAttempt) -> UnsentAnswer? {
        unsentAnswers.first {
            $0.send == .invoice && $0.startedAt == attempt.startedAt && $0.destination == attempt.destination
        }
    }

    var wasFoundWithoutItsCharges: Bool {
        guard case .sent = sentStatus, messageOfTheVersionHeld?.kind != .correction else { return false }
        return unsentAnswers.contains { $0.send == .invoice && $0.foundAt != nil && $0.charges == nil }
    }

    func settleAsSent(_ answer: UnsentAnswer, by route: SentRoute, at sentAt: Date, now: Date,
                      in context: ModelContext) throws {
        let wanted = charges
        if let kept = answer.charges, client?.id != kept.clientID { throw FirstSendRefusal.wentToAnotherClient }
        answer.foundAt = sentAt
        recordSendState(.sent(route: route, at: sentAt))
        guard let kept = answer.charges?.charges else { return }

        let day = BusinessDate.stamping(now)
        let settlement = CorrectionSettlement(charging: kept, against: sharesThatCanGoBack)
        try putBackReferralCredit(kept.referralCredit, on: day, in: context)
        let types = Dictionary(try context.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        try writeCorrected(kept, serviceTypes: types, in: context, on: day)
        if let settlement { giveBack(settlement.moneyBack, on: day, in: context) }

        var later = wanted
        later.taxStatus = taxStatusCharged
        later.referralCredit = referralCredit
        guard correction == nil, later != charges else { return }
        let waiting = InvoiceCorrection(openedOn: day, chargedUnder: later.taxStatus)
        context.insert(waiting)
        try waiting.holdAsSent(later, in: context)
        correction = waiting
    }

    private func putBackReferralCredit(_ went: ReferralCredit?, on day: BusinessDate, in context: ModelContext) throws {
        guard went != referralCredit else { return }
        let standing = Hours(hundredths: -(try ReferralLedger.spendStanding(onInvoice: id, in: context)).hundredths)
        if standing > .zero {
            try ReferralLedger.recordReturn(standing, onInvoice: id, on: day,
                                            note: "Returned: the invoice went out before this credit was put on it",
                                            in: context)
        }
        if let went, let client {
            try ReferralLedger.recordSpend(went.hours, by: client, onInvoice: id, on: day, in: context)
        }
        referralCredit = went
    }
}
