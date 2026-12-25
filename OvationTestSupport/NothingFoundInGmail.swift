import Foundation
import SwiftData
#if HOSTED_TESTS
@testable import Ovation
#endif

extension InvoiceCloser {
    func cancel(_ invoiceID: PersistentIdentifier, reason: String, money: CancelledInvoiceMoney? = nil,
                on day: BusinessDate, now: Date) async throws {
        try await cancel(invoiceID, reason: reason, money: money, on: day, now: now, foundNotRecorded: { _, _ in nil })
    }

    func cancelAndRedraft(_ invoiceID: PersistentIdentifier, reason: String, on day: BusinessDate,
                          now: Date) async throws -> PersistentIdentifier {
        try await cancelAndRedraft(invoiceID, reason: reason, on: day, now: now, foundNotRecorded: { _, _ in nil })
    }

    func delete(_ invoiceID: PersistentIdentifier, reason: String, money: CancelledInvoiceMoney?,
                on day: BusinessDate) async throws {
        try await delete(invoiceID, reason: reason, money: money, on: day, foundNotRecorded: { _, _ in nil })
    }
}

extension CancelInvoice {
    static func run(_ choice: Choice, on invoice: PersistentIdentifier, container: ModelContainer,
                    now: Date) async -> Outcome {
        await run(choice, on: invoice, container: container, now: now, foundNotRecorded: { _, _ in nil })
    }
}

extension SendSettler {
    func markNotSent(_ invoiceID: PersistentIdentifier) async throws {
        try await markNotSent(invoiceID, foundNotRecorded: { _, _ in nil })
    }
}

extension CorrectionSender {
    func itDidNotGoOut(_ invoiceID: PersistentIdentifier) async throws {
        try await itDidNotGoOut(invoiceID, foundNotRecorded: { _, _ in nil })
    }
}

extension DraftChargesWriter {
    static func run(_ change: DraftChange, on invoice: PersistentIdentifier, container: ModelContainer,
                    now: Date) async -> String? {
        await run(change, on: invoice, container: container, now: now, foundNotRecorded: { _, _ in nil })
    }

    func make(_ change: DraftChange, on invoiceID: PersistentIdentifier, day: BusinessDate) async throws {
        try await make(change, on: invoiceID, day: day, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceDiscountWriter {
    func setDiscount(_ discount: Discount?, on invoiceID: PersistentIdentifier) async throws {
        try await setDiscount(discount, on: invoiceID, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceReferralCreditWriter {
    func applyReferralCredit(on invoiceID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await applyReferralCredit(on: invoiceID, on: day, foundNotRecorded: { _, _ in nil })
    }

    func removeReferralCredit(on invoiceID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await removeReferralCredit(on: invoiceID, on: day, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceEditCommand.Open {
    init(_ invoice: Invoice) { self.init(invoice, gmailShowsItWentAt: nil) }
}

extension CancellationRefusal {
    static func refusing(_ invoice: Invoice, now: Date) -> CancellationRefusal? {
        refusing(invoice, now: now, gmailShowsItWentAt: nil)
    }
}

extension Invoice {
    var whyItIsNotADraftToDelete: DraftDeletionRefusal? { whyItIsNotADraftToDelete(gmailShowsItWentAt: nil) }
}
