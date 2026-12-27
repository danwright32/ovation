import Foundation
import SwiftData

enum FirstSendRefusal: LocalizedError, Equatable {
    case wentToAnotherClient
    case shootIsOnAnother(shoot: String, invoice: Int64?, wasSent: Bool)
    case couldBeOneOf([UUID])

    var errorDescription: String? {
        switch self {
        case .wentToAnotherClient: return "the draft is now under another client"
        case .shootIsOnAnother(let shoot, let invoice, let wasSent):
            return "its shoot \(shoot) is now on \(invoice.map { "invoice \($0)" } ?? "another invoice"), which "
                + (wasSent ? "was sent" : "may have gone out") + ", so recording this one would bill that shoot twice until it comes off that invoice"
        case .couldBeOneOf(let sends):
            return "\(sends.count) sends of it began within ten minutes of each other, so Ovation cannot tell which one this was"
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
            $0.send == .invoice && $0.startedAt == attempt.startedAt
                && $0.destination == attempt.destination && $0.copied == attempt.copied
        }
    }

    var wasFoundWithoutItsCharges: Bool {
        guard case .sent = sentStatus, messageOfTheVersionHeld?.kind != .correction else { return false }
        return unsentAnswers.contains { $0.send == .invoice && $0.foundAt != nil && $0.charges == nil }
    }

    func settleAsSent(_ answer: UnsentAnswer, by route: SentRoute, at sentAt: Date, now: Date,
                      in context: ModelContext) throws {
        if let kept = answer.charges, client?.id != kept.clientID { throw FirstSendRefusal.wentToAnotherClient }
        let day = BusinessDate.stamping(now)
        let wanted = try answer.charges.map { try takeBackShoots(billedAs: $0.charges, on: day, in: context) }
        answer.foundAt = sentAt
        recordSendState(.sent(route: route, at: sentAt))
        guard let kept = answer.charges?.charges, let wanted else { return }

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

    private func takeBackShoots(billedAs kept: InvoiceCharges, on day: BusinessDate,
                                in context: ModelContext) throws -> InvoiceCharges {
        let gone = kept.shoots.filter { went in !shoots.contains { $0.id == went.id } }
        guard !gone.isEmpty else { return charges }
        let others = try context.fetch(FetchDescriptor<Invoice>()).filter { $0.id != id }
        var asTheyWent: Set<UUID> = []
        for went in gone {
            let holders = others.filter { other in other.shoots.contains { $0.isBilled(as: went) } }
            if let billed = holders.first(where: { $0.closure == nil && !$0.mayGiveUpAShoot }) {
                throw FirstSendRefusal.shootIsOnAnother(shoot: went.name, invoice: billed.number,
                                                        wasSent: billed.sentStatus.wasSent)
            }
            for closed in holders where closed.closure != nil { closed.renameItsCopy(of: went) }
            guard let holder = holders.first(where: { $0.closure == nil }),
                  let row = holder.orderedShoots.first(where: { $0.isBilled(as: went) }) else { continue }
            let lines = holder.orderedLineItems.filter { $0.shoot?.id == row.id }
            holder.shoots.removeAll { $0.id == row.id }
            holder.lineItems.removeAll { line in lines.contains { $0.id == line.id } }
            if row.id != went.id {
                if row.shotFrom == nil, row.shotUntil == nil { asTheyWent.insert(went.id) }
                row.id = went.id
                for (line, billed) in zip(lines, kept.lines.filter { $0.shootID == went.id }) { line.id = billed.id }
            }
            add(row)
            for line in lines { add(line) }
            try holder.keepReferralCreditWithinCharges(in: context, on: day)
            if holder.shoots.isEmpty, holder.lineItems.isEmpty, holder.number == nil, holder.amountPaid == .zero {
                holder.closure = .deleted(on: day, reason: "Its shoot went out on "
                    + (number.map { "invoice \($0)" } ?? "another invoice"))
            }
        }
        var wanted = charges
        wanted.shoots = Self.inOrder(wanted.shoots, of: kept.shoots, by: \.id, keeping: { asTheyWent.contains($0.id) })
        wanted.lines = Self.inOrder(wanted.lines, of: kept.lines, by: \.id,
                                    keeping: { $0.shootID.map(asTheyWent.contains) == true })
        return wanted
    }

    private static func inOrder<Item>(_ items: [Item], of kept: [Item], by id: (Item) -> UUID,
                                      keeping asItWent: (Item) -> Bool) -> [Item] {
        let places = Dictionary(kept.enumerated().map { (id($1), $0) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated()
            .sorted { (places[id($0.element)] ?? .max, $0.offset) < (places[id($1.element)] ?? .max, $1.offset) }
            .map { item in places[id(item.element)].flatMap { asItWent(item.element) ? kept[$0] : nil } ?? item.element }
    }

    private var mayGiveUpAShoot: Bool { sentStatus == .notSent && !firstSendMayHaveGone }

    private func renameItsCopy(of went: InvoiceCharges.Shoot) {
        for row in shoots where row.id == went.id {
            for line in lineItems where line.shoot?.id == row.id { line.id = UUID() }
            row.id = UUID()
        }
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
