import Foundation
import SwiftData

extension OvationSchemaV22 {

    @Model final class Client {
        var id: UUID = UUID()
        var name: String = ""
        var taxStatus: TaxStatus = TaxStatus.neverRecorded
        var email: String = ""
        var contractEmail: String?
        var pastAddresses: [String]?
        var sharedAddressAcknowledgedFor: String?
        var sharedAddressAcknowledgedOn: BusinessDate?
        var downbeatClientID: UUID?
        var paymentTermDays: Int?
        var pastAddressesFoundFromSends: [String]?
        var sendsStillToReadForPastAddresses: Bool = true
        var pastAddressesRemovedWhileSendsUnread: [String]?

        @Relationship(deleteRule: .nullify, inverse: \Invoice.client)
        var invoices: [Invoice] = []
        @Relationship(deleteRule: .nullify, inverse: \Payment.client)
        var payments: [Payment] = []
        @Relationship(deleteRule: .nullify, inverse: \ReferralLedgerEntry.client)
        var referralEntries: [ReferralLedgerEntry] = []

        init() {}
    }

    @Model final class Invoice {
        var id: UUID = UUID()
        var number: Int64?
        var numberHeldByAReview: Bool = false
        var kind: InvoiceKind = InvoiceKind.photography
        var client: Client?
        var invoiceDate: BusinessDate?
        var dueDate: BusinessDate?
        var hourlyRate: Money = Money.zero
        var taxRate: TaxRate = TaxRate.newYorkCity
        var discount: Discount?
        var referralCredit: ReferralCredit?
        var sentStatus: SentStatus = SentStatus.notSent
        var notSentIsDansAnswer: Bool = false
        var taxStatusWhenSent: TaxStatus?
        var closure: InvoiceClosure?
        var bookingKey: String?
        var createdOn: BusinessDate?
        var heldMoneyRemovedOn: BusinessDate?
        var importKey: String?
        var importBatchID: UUID?
        var importedFingerprint: String?

        @Relationship(deleteRule: .cascade, inverse: \Shoot.invoice)
        var shoots: [Shoot] = []
        @Relationship(deleteRule: .cascade, inverse: \LineItem.invoice)
        var lineItems: [LineItem] = []
        @Relationship(deleteRule: .nullify, inverse: \PaymentAllocation.invoice)
        var allocations: [PaymentAllocation] = []
        @Relationship(deleteRule: .cascade, inverse: \Refund.invoice)
        var refunds: [Refund] = []
        @Relationship(deleteRule: .cascade, inverse: \SentMessage.invoice)
        var sentMessages: [SentMessage] = []
        @Relationship(deleteRule: .nullify, inverse: \Invoice.replaces)
        var replacedBy: Invoice?
        var replaces: Invoice?
        @Relationship(deleteRule: .cascade, inverse: \InvoiceCorrection.invoice)
        var correction: InvoiceCorrection?
        @Relationship(deleteRule: .cascade, inverse: \UnsentAnswer.invoice)
        var unsentAnswers: [UnsentAnswer] = []
        @Relationship(deleteRule: .cascade, inverse: \SendCharges.invoice)
        var chargesOfTheSend: SendCharges?
        var lastLookedForTheSendAt: Date?
        var lastLookCouldNotTell: Bool = false

        init() {}
    }

    @Model final class Shoot {
        var id: UUID = UUID()
        var name: String = ""
        var when: ShootWhen?
        var venue: String?
        var bookingKey: String?
        var sortIndex: Int = 0
        var invoice: Invoice?
        var shotFrom: ClockTime?
        var shotUntil: ClockTime?
        var bookedStartsAt: Date?
        var bookedEndsAt: Date?

        init() {}
    }

    @Model final class LineItem {
        var id: UUID = UUID()
        var sortIndex: Int = 0
        var summary: String = ""
        var hours: Hours?
        var unitAmount: Money = Money.zero
        var serviceType: ServiceType?
        var shoot: Shoot?
        var invoice: Invoice?

        init() {}
    }

    @Model final class ServiceType {
        var id: UUID = UUID()
        var name: String = ""
        var role: ServiceRole = ServiceRole.ordinary
        var defaultUnitAmount: Money?
        var retiredOn: BusinessDate?

        init() {}
    }

    @Model final class Payment {
        var id: UUID = UUID()
        var client: Client?
        var amount: Money = Money.zero
        var receivedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var method: PaymentMethod = PaymentMethod.zelle
        var clearedOn: BusinessDate?
        var reference: String?
        var importKey: String?
        var importBatchID: UUID?
        var importedFingerprint: String?

        @Relationship(deleteRule: .cascade, inverse: \PaymentAllocation.payment)
        var allocations: [PaymentAllocation] = []
        @Relationship(deleteRule: .nullify, inverse: \Refund.payment)
        var refunds: [Refund] = []

        init() {}
    }

    @Model final class PaymentAllocation {
        var id: UUID = UUID()
        var payment: Payment?
        var invoice: Invoice?
        var amount: Money = Money.zero
        var allocatedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var releasedOn: BusinessDate?
        var source: AllocationSource?
        var importBatchID: UUID?

        init() {}
    }

    @Model final class Refund {
        var id: UUID = UUID()
        var invoice: Invoice?
        var payment: Payment?
        var amount: Money = Money.zero
        var refundedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var method: PaymentMethod?
        var note: String?

        init() {}
    }

    @Model final class Expense {
        var id: UUID = UUID()
        var amount: Money = Money.zero
        var incurredOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var vendor: String?
        var category: ExpenseCategory?
        var assetJudgement: AssetJudgement = AssetJudgement.notDecided
        var bothAreRealAcknowledgedOn: BusinessDate?
        var receipt: ReceiptEvidence = ReceiptEvidence.noneRecorded
        var note: String?
        var gmailMessageKey: String?
        var attachmentPartIndex: Int?
        var gmailAttachmentID: String?
        var importKey: String?

        init() {}
    }

    @Model final class ReferralLedgerEntry {
        var id: UUID = UUID()
        var client: Client?
        var hours: Hours = Hours.zero
        var occurredOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var earnedFromBookingKey: String?
        var spentOnInvoiceID: UUID?
        var note: String?

        init() {}
    }

    @Model final class SentMessage {
        var id: UUID = UUID()
        var kind: SentMessageKind = SentMessageKind.invoice
        var recipients: [String] = []
        var copied: [String] = []
        var sentAt: Date = Date.distantPast
        var sentOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var subject: String?
        var gmailThreadID: String?
        var messageID: String?
        var invoice: Invoice?
        var document: DocumentReference?
        var figures: SentFigures?
        var appliedAt: Date?
        var establishedBy: SendEvidence?
        var replacedFigures: SentFigures?
        var unconfirmedSince: Date?
        var threadAskedFor: String?
        var gmailMessageID: String?

        init() {}
    }

    @Model final class InvoiceCorrection {
        var id: UUID = UUID()
        var invoice: Invoice?
        var openedOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        var kind: InvoiceKind = InvoiceKind.photography
        var invoiceDate: BusinessDate?
        var dueDate: BusinessDate?
        var hourlyRate: Money = Money.zero
        var taxRate: TaxRate = TaxRate.newYorkCity
        var taxStatus: TaxStatus?
        var discount: Discount?
        var referralCredit: ReferralCredit?
        var sentStatus: SentStatus = SentStatus.notSent
        var figuresSent: SentFigures?
        var attemptBegun: SendAttempt?

        @Relationship(deleteRule: .cascade, inverse: \CorrectionShoot.correction)
        var shoots: [CorrectionShoot] = []
        @Relationship(deleteRule: .cascade, inverse: \CorrectionLine.correction)
        var lines: [CorrectionLine] = []

        init() {}
    }

    @Model final class CorrectionShoot {
        var id: UUID = UUID()
        var name: String = ""
        var when: ShootWhen?
        var venue: String?
        var bookingKey: String?
        var shotFrom: ClockTime?
        var shotUntil: ClockTime?
        var sortIndex: Int = 0
        var correction: InvoiceCorrection?

        init() {}
    }

    @Model final class CorrectionLine {
        var id: UUID = UUID()
        var summary: String = ""
        var hours: Hours?
        var unitAmount: Money = Money.zero
        var serviceTypeID: UUID?
        var shootID: UUID?
        var sortIndex: Int = 0
        var correction: InvoiceCorrection?

        init() {}
    }

    @Model final class UnsentAnswer {
        var id: UUID = UUID()
        var send: ClearedSend = ClearedSend.invoice
        var destination: [String] = []
        var copied: [String] = []
        var startedAt: Date = Date.distantPast
        var invoice: Invoice?
        var document: DocumentReference?
        var foundAt: Date?

        @Relationship(deleteRule: .cascade, inverse: \SendCharges.answer)
        var charges: SendCharges?

        init() {}
    }

    @Model final class SendCharges {
        var id: UUID = UUID()
        var startedAt: Date = Date.distantPast
        var clientID: UUID?
        var kind: InvoiceKind = InvoiceKind.photography
        var invoiceDate: BusinessDate?
        var dueDate: BusinessDate?
        var hourlyRate: Money = Money.zero
        var taxRate: TaxRate = TaxRate.newYorkCity
        var taxStatus: TaxStatus?
        var discount: Discount?
        var referralCredit: ReferralCredit?
        var figures: SentFigures?
        var invoice: Invoice?
        var answer: UnsentAnswer?

        @Relationship(deleteRule: .cascade, inverse: \SendChargesShoot.send)
        var shoots: [SendChargesShoot] = []
        @Relationship(deleteRule: .cascade, inverse: \SendChargesLine.send)
        var lines: [SendChargesLine] = []

        init() {}
    }

    @Model final class SendChargesShoot {
        var id: UUID = UUID()
        var name: String = ""
        var when: ShootWhen?
        var venue: String?
        var bookingKey: String?
        var shotFrom: ClockTime?
        var shotUntil: ClockTime?
        var sortIndex: Int = 0
        var send: SendCharges?

        init() {}
    }

    @Model final class SendChargesLine {
        var id: UUID = UUID()
        var summary: String = ""
        var hours: Hours?
        var unitAmount: Money = Money.zero
        var serviceTypeID: UUID?
        var shootID: UUID?
        var sortIndex: Int = 0
        var send: SendCharges?

        init() {}
    }
}
