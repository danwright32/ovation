import Foundation
import SwiftData

struct WaitingEmail: Hashable, Sendable {
    let email: FoundNotRecorded.Email
    let id: UUID
}

struct WaitingSend: Hashable, Sendable {
    let email: WaitingEmail
    let begunAt: Date

    func isTheOne(in found: FoundNotRecorded.Named) -> Bool {
        email == WaitingEmail(email: found.email, id: found.id)
            && SentFolderMatch.window(from: begunAt).contains(found.foundAt)
    }
}

protocol SendLookedFor: Sendable {
    var client: String? { get }
    var mail: SentMailToFind { get }
    var namedInProblemsAs: WaitingEmail { get }
}

extension SendLookedFor {
    var waiting: WaitingSend { WaitingSend(email: namedInProblemsAs, begunAt: mail.begunAt) }
}

struct LostSendToCheck: SendLookedFor, Equatable {
    let invoice: PersistentIdentifier
    let invoiceID: UUID
    let client: String?
    let send: LostSend
    var mail: SentMailToFind

    var namedInProblemsAs: WaitingEmail { WaitingEmail(email: .invoice, id: invoiceID) }

    var wasNeverAnswered: Bool {
        guard case .neverAnswered = send else { return false }
        return true
    }
}

struct CorrectionToCheck: SendLookedFor, Equatable {
    let invoice: PersistentIdentifier
    let invoiceID: UUID
    let client: String?
    var mail: SentMailToFind

    var namedInProblemsAs: WaitingEmail { WaitingEmail(email: .correction, id: invoiceID) }
}

struct ResendToCheck: SendLookedFor, Equatable {
    let client: String?
    var mail: SentMailToFind

    var namedInProblemsAs: WaitingEmail {
        WaitingEmail(email: mail.kind == .copy ? .copy : .reminder, id: mail.send)
    }
}

struct SendsWaitingOnGmail {
    let firstSends: [LostSendToCheck]
    let corrections: [CorrectionToCheck]
    let resends: [ResendToCheck]

    init(in context: ModelContext) throws {
        firstSends = try Self.firstSends(in: context)
        corrections = try Self.corrections(in: context)
        resends = try Self.resends(in: context)
    }

    func stillWaits(_ mail: SentMailToFind, for found: SentMailFound, weighedAgainst weighed: Set<UUID>) -> Bool {
        let waiting = firstSends.map(\.mail) + corrections.map(\.mail) + resends.map(\.mail)
        guard let send = waiting.first(where: { $0.send == mail.send && $0.begunAt == mail.begunAt }),
              !send.unidentifiedNearby, send.isIt(found) else { return false }
        return !waiting.contains { $0.send != send.send && !weighed.contains($0.send) && $0.couldBeIt(found) }
    }

    func firstSendsOfOneInvoice(thatCouldBe found: SentMailFound) -> [LostSendToCheck] {
        let sends = firstSends.filter { $0.mail.couldBeIt(found) }
        let others = corrections.map(\.mail) + resends.map(\.mail)
        guard Set(sends.map(\.invoiceID)).count == 1, !sends.contains(where: \.mail.unidentifiedNearby),
              !others.contains(where: { $0.couldBeIt(found) }) else { return [] }
        return sends
    }

    static func everySendWaiting(in context: ModelContext) throws -> Set<WaitingSend> {
        Set(try firstSends(in: context, sharingANumberToo: true).map(\.waiting)
            + corrections(in: context, sharingANumberToo: true).map(\.waiting)
            + resends(in: context, sharingANumberToo: true).map(\.waiting))
    }

    static func firstSends(in context: ModelContext, sharingANumberToo: Bool = false) throws -> [LostSendToCheck] {
        let recorded = try SentMessages.recordedGmailIDs(in: context)
        let invoices = try context.fetch(FetchDescriptor<Invoice>())
        let shared = sharingANumberToo ? [] : invoices.numbersSharedByOpenInvoices
        return invoices.flatMap { invoice -> [LostSendToCheck] in
            guard let number = invoice.number, !shared.contains(number) else { return [] }
            let client = invoice.client
            return invoice.firstSendsNeverHeardBack.map { send in
                LostSendToCheck(
                    invoice: invoice.persistentModelID, invoiceID: invoice.id, client: client?.name, send: send,
                    mail: invoice.mail(.firstSend, as: invoice.identity(of: send), number: number,
                                       subject: invoice.subject(of: send), to: send.everyoneItWentTo,
                                       begunAt: send.startedAt, recorded: recorded))
            }
        }
        .sorted { ($0.mail.number, $1.mail.begunAt) < ($1.mail.number, $0.mail.begunAt) }
    }

    static func corrections(in context: ModelContext,
                            sharingANumberToo: Bool = false) throws -> [CorrectionToCheck] {
        let recorded = try SentMessages.recordedGmailIDs(in: context)
        let shared = sharingANumberToo ? []
            : try context.fetch(FetchDescriptor<Invoice>()).numbersSharedByOpenInvoices
        return try context.fetch(FetchDescriptor<InvoiceCorrection>()).compactMap { correction -> CorrectionToCheck? in
            switch correction.sentStatus {
            case .attempting, .couldNotDetermine: break
            case .notSent, .sent: return nil
            }
            guard let attempt = correction.sendAttempt, let invoice = correction.invoice,
                  let number = invoice.number, !shared.contains(number) else { return nil }
            let client = invoice.client
            return CorrectionToCheck(
                invoice: invoice.persistentModelID, invoiceID: invoice.id, client: client?.name,
                mail: invoice.mail(.correction, as: correction.id, number: number,
                                   subject: .asSent(correction.subject(number: number)), to: attempt.everyoneItWentTo,
                                   begunAt: attempt.startedAt, recorded: recorded))
        }
        .sorted { $0.mail.number < $1.mail.number }
    }

    static func resends(in context: ModelContext, sharingANumberToo: Bool = false) throws -> [ResendToCheck] {
        let recorded = try SentMessages.recordedGmailIDs(in: context)
        let shared = sharingANumberToo ? []
            : try context.fetch(FetchDescriptor<Invoice>()).numbersSharedByOpenInvoices
        return try SentMessages.awaitingGmail(in: context).compactMap { row -> ResendToCheck? in
            guard let kind = row.kind.lookedForAsAResend, let begunAt = row.unconfirmedSince,
                  let subject = row.subject, let invoice = row.invoice, let number = invoice.number,
                  !shared.contains(number) else { return nil }
            let client = invoice.client
            return ResendToCheck(
                client: client?.name,
                mail: invoice.mail(kind, as: row.id, number: number, subject: .asSent(subject),
                                   to: row.everyoneItWentTo, begunAt: begunAt, into: row.threadAskedFor, recorded: recorded))
        }
        .sorted {
            ($0.mail.number, $0.mail.begunAt, $0.mail.send.uuidString)
                < ($1.mail.number, $1.mail.begunAt, $1.mail.send.uuidString)
        }
    }
}

extension SendsWaitingOnGmail {
    static func looksFor(resend row: UUID, in context: ModelContext) throws -> Bool {
        try resends(in: context).contains { $0.mail.send == row && !$0.mail.unidentifiedNearby }
    }
}

extension InvoiceCorrection {
    func subject(number: Int64) -> String {
        InvoiceMail.correctedSubject(number: number, shoots: charges.shoots.map(\.name))
    }
}

extension Invoice {
    func holdsAnUnidentifiedMessage(near send: LostSend, number: Int64) -> Bool {
        holdsAnUnidentifiedMessage(near: send.startedAt, thatCouldBe: subject(of: send), number: number)
    }
}

private extension Invoice {
    func holdsAnUnidentifiedMessage(near begunAt: Date, thatCouldBe subject: SentMailToFind.Subject,
                                    number: Int64) -> Bool {
        let near = 2 * SentFolderMatch.sendUnderWayAtMost
        return orderedSentMessages.contains {
            $0.holdsNoIdentity && abs($0.sentAt.timeIntervalSince(begunAt)) <= near
                && ($0.subject.map { subject.couldBeIt($0, invoice: number) } ?? true)
        }
    }

    func mail(_ kind: SentMatchKind, as send: UUID, number: Int64, subject: SentMailToFind.Subject,
              to recipients: [String], begunAt: Date, into thread: String? = nil,
              recorded: RecordedGmailIDs) -> SentMailToFind {
        SentMailToFind(
            kind: kind, send: send, number: number, subject: subject,
            recipients: ClientAddresses(fields: recipients).own, begunAt: begunAt, threadAskedFor: thread,
            messageIDsRecorded: Set(orderedSentMessages.compactMap(\.messageID)),
            unidentifiedNearby: holdsAnUnidentifiedMessage(near: begunAt, thatCouldBe: subject, number: number),
            recordedGmailIDs: recorded)
    }

    func identity(of send: LostSend) -> UUID {
        switch send {
        case .neverAnswered: return id
        case .markedUnsent(let answer, _, _, _): return answer
        }
    }

    func subject(of send: LostSend) -> SentMailToFind.Subject {
        guard let kept = chargesKept(for: send) else { return .notKept(shootsNow: shootNamesInOrder) }
        return .naming(shootsKept: kept.charges.shoots.map(\.name))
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
