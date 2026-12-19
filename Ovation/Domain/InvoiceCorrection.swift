// A correction to a sent invoice, waiting to be sent (ovation#46).
//
// ITS OWN RECORD, NEVER AN INVOICE ROW. Every list, balance, export and held money
// figure reads invoices, and a correction is not one, so none of them can count it
// before Gmail has accepted its send. The invoice it corrects stays exactly what
// the client has.
//
// IT HOLDS WHAT THE INVOICE WOULD CHARGE as the value an invoice prices itself by,
// `InvoiceCharges`, so a correction's figures come from the same arithmetic. The
// value is stored as rows, the way an invoice's own shoots and lines are and in the
// same value types, so the schema fingerprint covers its shape.
//
// A COPIED ROW KEEPS THE ID OF THE INVOICE'S OWN ROW. A shoot or a line copied from
// the invoice carries that row's id, so the charges read back name the rows they
// came from; a line the correction adds has an id of its own.
//
// THE TAX STATUS IS THE FIRST SEND'S, copied when the correction is opened and
// never changed after, so a correction charges tax the way the invoice went out.
import Foundation
import SwiftData

extension OvationSchemaV13 {

    @Model
    final class InvoiceCorrection {
        var id: UUID = UUID()

        /// The sent invoice this corrects. The inverse of `Invoice.correction`.
        var invoice: Invoice?

        /// The day Edit and resend opened it.
        var openedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")

        var kind: InvoiceKind = InvoiceKind.photography
        var invoiceDate: BusinessDate?
        var dueDate: BusinessDate?
        var hourlyRate: Money = Money.zero
        var taxRate: TaxRate = TaxRate.newYorkCity
        private(set) var taxStatus: TaxStatus?
        var discount: Discount?
        var referralCredit: ReferralCredit?

        /// What became of this correction's own send. Anything but not sent means
        /// its send was begun, so the client may hold it.
        private(set) var sentStatus: SentStatus = SentStatus.notSent

        /// The figures the page of its own send said, written with the attempt and
        /// before Gmail is called, so a send settled later records what the client
        /// was told and not the invoice as it stands by then. Nil until a send
        /// begins (schema version 13).
        private(set) var figuresSent: SentFigures?

        /// The attempt its own send began with: who it was addressed to, the PDF
        /// kept and when. Kept beside `sentStatus` because a status that moves on
        /// to could not determine carries only a time, and settling the send still
        /// needs what went. Nil until a send begins, and again once it is back to
        /// not sent (schema version 13).
        private(set) var attemptBegun: SendAttempt?

        @Relationship(deleteRule: .cascade, inverse: \CorrectionShoot.correction)
        var shoots: [CorrectionShoot] = []

        @Relationship(deleteRule: .cascade, inverse: \CorrectionLine.correction)
        var lines: [CorrectionLine] = []

        init(openedOn: BusinessDate, chargedUnder taxStatus: TaxStatus? = nil) {
            self.taxStatus = taxStatus
            self.openedOn = openedOn
        }

        func recordSendState(_ status: SentStatus) {
            sentStatus = status
            // The figures and the attempt belong to one send, so a correction back
            // to not sent carries neither into its next one.
            if case .notSent = status {
                figuresSent = nil
                attemptBegun = nil
            }
        }

        /// Records that its send has begun and the figures its page said, together,
        /// so an attempt never stands with no record of what it carried.
        func recordSendBegan(_ attempt: SendAttempt, carrying figures: SentFigures) {
            sentStatus = .attempting(attempt)
            attemptBegun = attempt
            figuresSent = figures
        }

        /// What its own send carried, for as long as that send is begun and not put
        /// back to not sent, whatever the status has moved on to since.
        var sendAttempt: SendAttempt? {
            if case .attempting(let attempt) = sentStatus { return attempt }
            return attemptBegun
        }

        /// Whether its send was begun and Ovation cannot say it did not go out. While
        /// it may have, the client may hold this version, so it is neither changed
        /// nor discarded.
        var sendMayHaveGone: Bool {
            switch sentStatus {
            case .notSent: return false
            case .attempting, .couldNotDetermine, .sent: return true
            }
        }

        /// What the client would owe once this is sent: what it comes to less the
        /// money already on the invoice, never below nothing. Nothing is owed on it
        /// until then. A correction waiting on a shoot's times has no price, so
        /// neither is this.
        var owedOnceSent: InvoiceAmount {
            charges.pricing.total.less(invoice?.amountPaid ?? .zero).neverBelowZero
        }

        /// What this correction would charge, as one value.
        var charges: InvoiceCharges {
            InvoiceCharges(
                kind: kind, invoiceDate: invoiceDate, dueDate: dueDate, hourlyRate: hourlyRate,
                taxRate: taxRate, taxStatus: taxStatus, discount: discount,
                referralCredit: referralCredit,
                shoots: shoots.sorted { $0.sortIndex < $1.sortIndex }.map {
                    InvoiceCharges.Shoot(id: $0.id, name: $0.name, when: $0.when, venue: $0.venue,
                                         bookingKey: $0.bookingKey, shotFrom: $0.shotFrom,
                                         shotUntil: $0.shotUntil)
                },
                lines: lines.sorted { $0.sortIndex < $1.sortIndex }.map {
                    InvoiceCharges.Line(id: $0.id, summary: $0.summary, hours: $0.hours,
                                        unitAmount: $0.unitAmount, serviceTypeID: $0.serviceTypeID,
                                        shootID: $0.shootID)
                })
        }

        /// Puts `charges` on this correction, in place, for the caller to save: a row
        /// already here keeps its row, a new one is added and one left out is removed.
        ///
        /// A VALUE THIS CANNOT HOLD IS REFUSED BEFORE ANYTHING IS WRITTEN, whoever
        /// calls it: one naming a row twice, a line priced by a shoot the value does
        /// not carry, a due date before the invoice date, and a tax status other than
        /// the one the correction was opened with.
        func hold(_ charges: InvoiceCharges, in context: ModelContext) throws {
            try put(charges, in: context, asAChange: true)
        }

        /// Puts what the invoice was sent charging on this correction, as it was
        /// sent, for the caller to save.
        ///
        /// THE RULES FOR A CHANGE ARE NOT ASKED OF WHAT WAS SENT. An imported
        /// invoice's due date is whatever its file gave, which can be before the
        /// invoice date, and refusing the copy for that would leave the invoice
        /// with no way to be corrected, under a sentence about a change nobody
        /// made. Every change after the copy goes through `hold`.
        func holdAsSent(_ charges: InvoiceCharges, in context: ModelContext) throws {
            try put(charges, in: context, asAChange: false)
        }

        private func put(_ charges: InvoiceCharges, in context: ModelContext, asAChange: Bool) throws {
            guard Set(charges.lines.map(\.id)).count == charges.lines.count,
                  Set(charges.shoots.map(\.id)).count == charges.shoots.count
            else { throw InvoiceChargesRefusal.namesARowTwice }
            let carried = Set(charges.shoots.map(\.id))
            guard charges.taxStatus == taxStatus else { throw InvoiceChargesRefusal.notWrittenHere }
            if asAChange {
                guard charges.lines.allSatisfy({ $0.shootID.map(carried.contains) ?? true })
                else { throw InvoiceChargesRefusal.notWrittenHere }
                if InvoiceCharges.isDue(charges.dueDate, before: charges.invoiceDate) {
                    throw InvoiceDueDateRefusal.beforeTheInvoiceDate
                }
            }

            kind = charges.kind
            invoiceDate = charges.invoiceDate
            dueDate = charges.dueDate
            hourlyRate = charges.hourlyRate
            taxRate = charges.taxRate
            discount = charges.discount
            referralCredit = charges.referralCredit

            let shootRows = Dictionary(shoots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (position, shoot) in charges.shoots.enumerated() {
                let row = shootRows[shoot.id] ?? {
                    let made = CorrectionShoot(id: shoot.id)
                    shoots.append(made)
                    return made
                }()
                row.name = shoot.name
                row.when = shoot.when
                row.venue = shoot.venue
                row.bookingKey = shoot.bookingKey
                row.shotFrom = shoot.shotFrom
                row.shotUntil = shoot.shotUntil
                row.sortIndex = position
            }
            for row in shoots where !carried.contains(row.id) {
                shoots.removeAll { $0.id == row.id }
                context.delete(row)
            }

            let lineRows = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let kept = Set(charges.lines.map(\.id))
            for (position, line) in charges.lines.enumerated() {
                let row = lineRows[line.id] ?? {
                    let made = CorrectionLine(id: line.id)
                    lines.append(made)
                    return made
                }()
                row.summary = line.summary
                row.hours = line.hours
                row.unitAmount = line.unitAmount
                row.serviceTypeID = line.serviceTypeID
                row.shootID = line.shootID
                row.sortIndex = position
            }
            for row in lines where !kept.contains(row.id) {
                lines.removeAll { $0.id == row.id }
                context.delete(row)
            }
        }
    }

    /// One shoot as a correction would charge it. `id` is the charged shoot's, which
    /// for a shoot copied from the invoice is that shoot's own.
    @Model
    final class CorrectionShoot {
        var id: UUID = UUID()
        var name: String = ""
        var when: ShootWhen?
        var venue: String?
        var bookingKey: String?
        var shotFrom: ClockTime?
        var shotUntil: ClockTime?
        var sortIndex: Int = 0
        var correction: InvoiceCorrection?

        init(id: UUID) {
            self.id = id
        }
    }

    /// One line as a correction would charge it. `id` is the charged line's, which
    /// for a line copied from the invoice is that line's own. The service type and
    /// the shoot are named by id, as `InvoiceCharges.Line` names them, so a
    /// correction holds no link into the invoice's own rows.
    @Model
    final class CorrectionLine {
        var id: UUID = UUID()
        var summary: String = ""
        var hours: Hours?
        var unitAmount: Money = Money.zero
        var serviceTypeID: UUID?
        var shootID: UUID?
        var sortIndex: Int = 0
        var correction: InvoiceCorrection?

        init(id: UUID) {
            self.id = id
        }
    }
}

typealias InvoiceCorrection = OvationSchemaV13.InvoiceCorrection
typealias CorrectionShoot = OvationSchemaV13.CorrectionShoot
typealias CorrectionLine = OvationSchemaV13.CorrectionLine

extension InvoiceCorrection {

    /// Where a correction is on its way to settling, the one answer the invoice's
    /// band, its row in the invoice list and the problems list each read, so no two
    /// of them can name one correction's state two ways (ovation#1003).
    enum Waiting: Equatable {
        /// Not handed to Gmail, or put back after it did not go out.
        case notSent
        /// Handed to Gmail at `since`, and Gmail's answer is not known.
        case unconfirmed(since: Date)
        /// Gmail accepted it at `at`, and its charges are not on the invoice yet.
        case accepted(at: Date)
    }

    var waiting: Waiting {
        switch sentStatus {
        case .notSent: return .notSent
        case .attempting(let attempt): return .unconfirmed(since: attempt.startedAt)
        // The attempt is kept beside the state; a state with none kept is dated
        // by the look that could not settle it, the one moment recorded.
        case .couldNotDetermine(let checkedAt): return .unconfirmed(since: attemptBegun?.startedAt ?? checkedAt)
        case .sent(_, let at): return .accepted(at: at)
        }
    }
}
