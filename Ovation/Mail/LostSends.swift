import Foundation
import SwiftData

enum LostSend: Equatable, Sendable {
    case neverAnswered(SendAttempt)
    case markedUnsent(answer: UUID, destination: [String], copied: [String], startedAt: Date)

    var destination: [String] {
        switch self {
        case .neverAnswered(let attempt): return attempt.destination
        case .markedUnsent(_, let destination, _, _): return destination
        }
    }

    var copied: [String] {
        switch self {
        case .neverAnswered(let attempt): return attempt.copied
        case .markedUnsent(_, _, let copied, _): return copied
        }
    }

    var everyoneItWentTo: [String] { destination + copied }

    var startedAt: Date {
        switch self {
        case .neverAnswered(let attempt): return attempt.startedAt
        case .markedUnsent(_, _, _, let startedAt): return startedAt
        }
    }
}

extension [Invoice] {
    var numbersSharedByOpenInvoices: Set<Int64> {
        let carried = Dictionary(grouping: filter { $0.closure == nil }.compactMap(\.number)) { $0 }
        return Set(carried.filter { $0.value.count > 1 }.keys)
    }
}

extension Invoice {
    var firstSendsNeverHeardBack: [LostSend] {
        guard closure == nil else { return [] }
        switch sentStatus {
        case .sent: return []
        case .attempting(let attempt): return [.neverAnswered(attempt)]
        case .notSent, .couldNotDetermine:
            return unsentAnswers.filter { $0.send == .invoice }
                .sorted { ($0.startedAt, $0.id.uuidString) > ($1.startedAt, $1.id.uuidString) }
                .map {
                    .markedUnsent(answer: $0.id, destination: $0.destination, copied: $0.copied, startedAt: $0.startedAt)
                }
        }
    }

    var firstSendMayHaveGone: Bool { !firstSendsNeverHeardBack.isEmpty }

    var messageFoundInTheMailbox: SentMessage? {
        orderedSentMessages.last { $0.kind == .invoice && $0.establishedBy == .foundInTheMailbox }
    }

    func holdsAFoundSend(begunAt begun: Date) -> Bool {
        orderedSentMessages.contains {
            $0.kind == .invoice && $0.establishedBy == .foundInTheMailbox
                && SentFolderMatch.window(from: begun).contains($0.sentAt)
        }
    }

    func chargesKept(for send: LostSend) -> SendCharges? {
        switch send {
        case .neverAnswered(let attempt): return chargesOfTheSend.flatMap { $0.startedAt == attempt.startedAt ? $0 : nil }
        case .markedUnsent: return answer(marking: send)?.charges
        }
    }

    fileprivate func send(_ lost: LostSendToCheck, whichWentAs mail: SentMailFound, weighedAgainst weighed: Set<UUID>,
                          among waiting: SendsWaitingOnGmail) throws -> LostSend? {
        if waiting.stillWaits(lost.mail, for: mail, weighedAgainst: weighed) { return lost.send }
        let sends = waiting.firstSendsOfOneInvoice(thatCouldBe: mail)
        guard sends.count > 1, sends.contains(where: {
            $0.mail.send == lost.mail.send && $0.mail.begunAt == lost.mail.begunAt
        }) else { return nil }
        let kept = sends.map { chargesKept(for: $0.send) }
        guard kept.allSatisfy({ $0?.charges == kept[0]?.charges && $0?.clientID == kept[0]?.clientID }) else {
            throw FirstSendRefusal.couldBeOneOf(
                sends.sorted { $0.mail.begunAt < $1.mail.begunAt }.map(\.mail.send))
        }
        return sends.max { ($0.mail.begunAt, $0.mail.send.uuidString) < ($1.mail.begunAt, $1.mail.send.uuidString) }?.send
    }

    fileprivate func record(_ send: LostSend, as mail: SentMailFound, now: Date, in context: ModelContext) throws {
        let answer = answer(marking: send)
        let found = SentMessage(kind: .invoice, recipients: send.destination, copied: send.copied, sentAt: mail.at,
                                subject: mail.subject, gmailThreadID: mail.threadID, messageID: mail.messageID,
                                gmailMessageID: mail.gmailMessageID, document: pdfKept(for: send),
                                figures: chargesKept(for: send)?.figures)
        found.establishedBy = .foundInTheMailbox
        if let answer {
            try settleAsSent(answer, by: .foundInTheMailbox, at: mail.at, now: now, in: context)
        } else {
            recordSendState(.sent(route: .foundInTheMailbox, at: mail.at))
            dropChargesOfTheSend(in: context)
        }
        context.insert(found)
        found.invoice = self
    }

    fileprivate func answer(marking send: LostSend) -> UnsentAnswer? {
        guard case .markedUnsent(let answer, _, _, _) = send else { return nil }
        return unsentAnswers.first { $0.id == answer }
    }

    fileprivate func pdfKept(for send: LostSend) -> DocumentReference? {
        switch send {
        case .neverAnswered(let attempt): return attempt.document
        case .markedUnsent: return answer(marking: send)?.document
        }
    }
}

extension InvoiceSender {

    enum FoundOutcome: Equatable, Sendable {
        case recorded
        case nothingToSettle
    }

    func settleFoundInTheMailbox(_ lost: LostSendToCheck, as mail: SentMailFound, weighedAgainst weighed: Set<UUID>,
                                 now: Date, save: RecordSave? = nil) async throws -> FoundOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        return try modelContainer.saveUndoingOnFailure(using: save) { context in
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == lost.invoice }),
                  let send = try invoice.send(lost, whichWentAs: mail, weighedAgainst: weighed,
                                              among: SendsWaitingOnGmail(in: context))
            else { return { .nothingToSettle } }
            try invoice.record(send, as: mail, now: now, in: context)
            return { .recorded }
        }
    }

    enum ToldOutcome: Equatable, Sendable {
        case recorded
        case alreadySent
        case notThatSend
    }

    func settle(_ told: UUID, on invoiceID: PersistentIdentifier, as mail: SentMailFound, now: Date,
                save: RecordSave? = nil) async throws -> ToldOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        return try modelContainer.saveUndoingOnFailure(using: save) { context in
            guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == invoiceID }) else { return { .notThatSend } }
            if invoice.sentStatus.wasSent { return { .alreadySent } }
            guard let send = try SendsWaitingOnGmail(in: context).firstSendsOfOneInvoice(thatCouldBe: mail)
                    .first(where: { $0.invoiceID == invoice.id && $0.mail.send == told })?.send
            else { return { .notThatSend } }
            try invoice.record(send, as: mail, now: now, in: context)
            return { .recorded }
        }
    }

    enum ResendSettled: Equatable, Sendable {
        case confirmed
        case nothingToSettle
    }

    func settleResend(_ resend: ResendToCheck, as mail: SentMailFound,
                      weighedAgainst weighed: Set<UUID>) async throws -> ResendSettled {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        return try modelContainer.saveUndoingOnFailure { context in
            guard try SendsWaitingOnGmail(in: context).stillWaits(resend.mail, for: mail, weighedAgainst: weighed),
                  let row = try SentMessages.row(resend.mail.send, in: context)
            else { return { .nothingToSettle } }
            row.confirm(at: mail.at, gmailThreadID: mail.threadID, messageID: mail.messageID,
                        gmailMessageID: mail.gmailMessageID, by: .foundInTheMailbox)
            return { .confirmed }
        }
    }
}
