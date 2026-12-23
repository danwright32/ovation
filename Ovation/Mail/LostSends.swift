import Foundation
import SwiftData

enum LostSend: Equatable, Sendable {
    case neverAnswered(SendAttempt)
    case markedUnsent(answer: UUID, destination: [String], startedAt: Date)

    var destination: [String] {
        switch self {
        case .neverAnswered(let attempt): return attempt.destination
        case .markedUnsent(_, let destination, _): return destination
        }
    }

    func wentToTheSameAddresses(as other: LostSend) -> Bool {
        ClientAddresses(fields: destination) == ClientAddresses(fields: other.destination)
    }

    var startedAt: Date {
        switch self {
        case .neverAnswered(let attempt): return attempt.startedAt
        case .markedUnsent(_, _, let startedAt): return startedAt
        }
    }
}

struct LostSendToCheck: Equatable, Sendable {
    let invoice: PersistentIdentifier
    let number: Int64
    let send: LostSend
    var recordedGmailIDs: RecordedGmailIDs
}

extension [Invoice] {
    var numbersCarriedOnce: Set<Int64> {
        let carried = Dictionary(grouping: filter { $0.closure == nil }.compactMap(\.number)) { $0 }
        return Set(carried.filter { $0.value.count == 1 }.keys)
    }
}

extension Invoice {
    var firstSendsNeverHeardBack: [LostSend] {
        guard closure == nil, !numberHeldByAReview else { return [] }
        switch sentStatus {
        case .sent: return []
        case .attempting(let attempt): return [.neverAnswered(attempt)]
        case .notSent, .couldNotDetermine:
            return unsentAnswers.filter { $0.send == .invoice }
                .sorted { ($0.startedAt, $0.id.uuidString) > ($1.startedAt, $1.id.uuidString) }
                .map { .markedUnsent(answer: $0.id, destination: $0.destination, startedAt: $0.startedAt) }
        }
    }

    var messageFoundInTheMailbox: SentMessage? {
        orderedSentMessages.last { $0.kind == .invoice && $0.establishedBy == .foundInTheMailbox }
    }

    fileprivate func pdfKept(for send: LostSend) -> DocumentReference? {
        switch send {
        case .neverAnswered(let attempt): return attempt.document
        case .markedUnsent(let answer, _, _): return unsentAnswers.first { $0.id == answer }?.document
        }
    }
}

extension InvoiceSender {

    enum FoundOutcome: Equatable, Sendable {
        case recorded
        case nothingToSettle
    }

    func settleFoundInTheMailbox(_ lost: LostSendToCheck, foundAt: Date, gmailMessageID: String,
                                 save: RecordSave? = nil) async throws -> FoundOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        return try modelContainer.saveUndoingOnFailure(using: save) { context in
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            guard let invoice = invoices.first(where: { $0.persistentModelID == lost.invoice }),
                  invoice.number == lost.number, invoices.numbersCarriedOnce.contains(lost.number),
                  invoice.firstSendsNeverHeardBack.first(where: {
                      $0.wentToTheSameAddresses(as: lost.send)
                          && SentFolderMatch.window(from: $0.startedAt).contains(foundAt)
                  }) == lost.send,
                  !(try SentMessages.recordedGmailIDs(in: context).isRecorded(gmailMessageID))
            else { return { .nothingToSettle } }
            let found = SentMessage(kind: .invoice, recipients: lost.send.destination, sentAt: foundAt, subject: nil,
                                    gmailThreadID: nil, messageID: nil, gmailMessageID: gmailMessageID,
                                    document: invoice.pdfKept(for: lost.send), figures: nil)
            found.establishedBy = .foundInTheMailbox
            context.insert(found)
            found.invoice = invoice
            invoice.recordSendState(.sent(route: .foundInTheMailbox, at: foundAt))
            return { .recorded }
        }
    }
}
