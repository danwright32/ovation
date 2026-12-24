import Foundation
import SwiftData

struct CorrectionToCheck: Equatable, Sendable {
    let invoice: PersistentIdentifier
    let invoiceID: UUID
    let number: Int64
    let client: String?
    let attempt: SendAttempt
    var recordedGmailIDs: RecordedGmailIDs
}

protocol SentFolderRecording: Sendable {
    func lostSendsToCheck() async throws -> [LostSendToCheck]
    func recordLooks(_ sends: [LostSendToCheck], at moment: Date) async throws
    func settleSend(_ lost: LostSendToCheck, foundAt: Date, gmailMessageID: String, now: Date) async throws
        -> InvoiceSender.FoundOutcome
    func correctionsToCheck() async throws -> [CorrectionToCheck]
    func settleCorrection(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String?, now: Date) async throws
        -> CorrectionSender.FoundOutcome
    func resendsToCheck() async throws -> [ResendToCheck]
    func settleResend(_ resend: ResendToCheck, as verdict: ResendVerdict) async throws
        -> InvoiceSender.ResendSettled
}

@ModelActor
actor SentFolderRecorder: SentFolderRecording {

    func recordLooks(_ sends: [LostSendToCheck], at moment: Date) async throws {
        try await InvoiceSender(modelContainer: modelContainer).recordLooks(sends, at: moment)
    }

    func lostSendsToCheck() throws -> [LostSendToCheck] {
        try modelContainer.reading { context in
            let recorded = try SentMessages.recordedGmailIDs(in: context)
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            let shared = invoices.numbersSharedByOpenInvoices
            return invoices.flatMap { invoice -> [LostSendToCheck] in
                guard let number = invoice.number, !shared.contains(number) else { return [] }
                let client = invoice.client
                return invoice.firstSendsNeverHeardBack.map {
                    LostSendToCheck(invoice: invoice.persistentModelID, invoiceID: invoice.id, number: number,
                                    client: client?.name, send: $0,
                                    recordedGmailIDs: recorded)
                }
            }
        }
        .sorted { ($0.number, $1.send.startedAt) < ($1.number, $0.send.startedAt) }
    }

    func settleSend(_ lost: LostSendToCheck, foundAt: Date, gmailMessageID: String, now: Date) async throws
        -> InvoiceSender.FoundOutcome {
        try await InvoiceSender(modelContainer: modelContainer)
            .settleFoundInTheMailbox(lost, foundAt: foundAt, gmailMessageID: gmailMessageID, now: now)
    }

    func correctionsToCheck() throws -> [CorrectionToCheck] {
        try modelContainer.reading { context in
            let recorded = try SentMessages.recordedGmailIDs(in: context)
            let shared = try context.fetch(FetchDescriptor<Invoice>()).numbersSharedByOpenInvoices
            return try context.fetch(FetchDescriptor<InvoiceCorrection>()).compactMap { correction -> CorrectionToCheck? in
                switch correction.sentStatus {
                case .attempting, .couldNotDetermine: break
                case .notSent, .sent: return nil
                }
                guard let attempt = correction.sendAttempt, let invoice = correction.invoice,
                      let number = invoice.number, !shared.contains(number) else { return nil }
                let client = invoice.client
                return CorrectionToCheck(invoice: invoice.persistentModelID, invoiceID: invoice.id, number: number,
                                         client: client?.name, attempt: attempt,
                                         recordedGmailIDs: recorded)
            }
        }
        .sorted { $0.number < $1.number }
    }

    func settleCorrection(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String?, now: Date) async throws
        -> CorrectionSender.FoundOutcome {
        try await CorrectionSender(modelContainer: modelContainer)
            .settleFoundInTheMailbox(lost.invoice, attempt: lost.attempt, foundAt: foundAt,
                                     gmailMessageID: gmailMessageID, now: now)
    }

    func resendsToCheck() throws -> [ResendToCheck] {
        try modelContainer.reading { context in
            let recordedGmailIDs = try SentMessages.recordedGmailIDs(in: context)
            let shared = try context.fetch(FetchDescriptor<Invoice>()).numbersSharedByOpenInvoices
            return try SentMessages.awaitingGmail(in: context).compactMap { row -> ResendToCheck? in
                guard let kind = row.kind.lookedForAsAResend, let since = row.unconfirmedSince,
                      let subject = row.subject, let invoice = row.invoice, let number = invoice.number,
                      !shared.contains(number)
                else { return nil }
                let known = invoice.orderedSentMessages
                let client = invoice.client
                return ResendToCheck(
                    kind: kind, row: row.id, number: number, client: client?.name, recipients: row.recipients,
                    subject: subject,
                    since: since, threadAskedFor: row.threadAskedFor, recorded: Set(known.compactMap(\.messageID)),
                    unidentifiedNearby: known.contains { UnconfirmedResends.unidentified($0, near: since) },
                    recordedGmailIDs: recordedGmailIDs)
            }
        }
        .sorted { ($0.number, $0.since, $0.row.uuidString) < ($1.number, $1.since, $1.row.uuidString) }
    }

    func settleResend(_ resend: ResendToCheck, as verdict: ResendVerdict) async throws
        -> InvoiceSender.ResendSettled {
        try await InvoiceSender(modelContainer: modelContainer).settleResend(resend, as: verdict)
    }
}

private extension SentMessageKind {
    var lookedForAsAResend: SentMatchKind? {
        switch self {
        case .reminder: return .reminder
        case .copy: return .copy
        case .invoice, .correction: return nil
        }
    }
}
