// ovation#1165. WHAT VERSION 19 HELD, frozen, so version 20 has something to migrate
// FROM.
//
// THIS FILE IS HISTORY AND IS NEVER EDITED TO MATCH THE APP, for the reason
// `OvationSchemaV1Shape.swift` sets out in full: adding a field the app grew, or
// deleting one it dropped, makes this version describe the current one and leaves
// the stage between them with nothing to carry. The only legitimate change is a
// correction where it fails to describe what was actually on disk.
//
// `SchemaFingerprintTests` pins what version 19 writes, and this copy passes that
// pin, which is the proof it describes the stores version 19 wrote rather than a
// guess at them.
//
// WHY ALL OF THEM, for the reason version 1's copy records: SwiftData keys an
// entity by its CLASS NAME, so a version that reuses another version's type for
// anything it is related to dies casting the model, and every one of Ovation's
// models sits in one relationship graph.
//
// THE DIFFERENCE FROM VERSION 18 is `UnsentAnswer` and `Invoice.unsentAnswers`
// (ovation#955). The difference from version 20 is the absence of
// `SentMessage.gmailMessageID` (ovation#1165).
//
// THE VALUE TYPES ARE NOT FROZEN WITH IT, the same stated limitation every older
// copy carries: `Money`, `BusinessDate`, `ClockTime`, `TaxStatus`, `SentStatus`,
// `SentFigures`, `SendAttempt`, `SendEvidence`, `DocumentReference`,
// `SentMessageKind`, `ClearedSend` and the vocabularies are shared by every version, so a change
// to one of THEM changes what this file describes, and the fingerprint pin is what
// would say so.
//
// NOTHING HERE HAS BEHAVIOR, for the reason version 1's copy gives.
import Foundation
import SwiftData

extension OvationSchemaV19 {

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
        var startedAt: Date = Date.distantPast
        var invoice: Invoice?
        var document: DocumentReference?

        init() {}
    }
}
