import Foundation
import SwiftData

@MainActor
struct WhichSendSettler {
    static let gmailAnswersWithin: Duration = .seconds(60)

    let container: ModelContainer
    let mailbox: SentFolderCheck.Mailbox
    let saySignedOut: @MainActor () -> Void
    let firstSendsAreLookedFor: @MainActor () -> Bool
    let now: () -> Date
    var sleep: SentFolderCheck.Sleep = { try await Task.sleep(for: $0) }

    enum Refusal: Error, Equatable {
        case cannotLookYet
        case recordedNearbyWithoutItsIDs
        case numberShared(Int64)
        case notSignedIn
        case couldNotSetUp(String)
        case doesNotReachGmail
        case unreachable
        case answeredWithAnError(Int?)
        case tookTooLong
        case notThere
        case noLongerWaiting
        case foundButNotThatSend
        case couldNotTell
        case severalCouldBeIt
        case alreadySent(Int64?)
        case notRecorded(String)

        static let nothingRecorded = "so nothing was recorded."

        var sentence: String {
            switch self {
            case .cannotLookYet:
                return InvoiceMail.cannotLookYet + " Nothing was recorded."
            case .recordedNearbyWithoutItsIDs:
                return "Ovation already recorded an email of this invoice from around then, without the details that "
                    + "would tell it apart from that send, \(Self.nothingRecorded) Check Gmail's Sent folder yourself."
            case .numberShared(let number):
                return "Another invoice also carries the number \(number), so Ovation cannot "
                    + "tell from Gmail which of them the email was for. Nothing was recorded. Cancel the other invoice first."
            case .notSignedIn:
                return "Ovation is not signed in to Gmail, \(Self.nothingRecorded) Sign in to Gmail, then say which one went."
            case .couldNotSetUp(let reason):
                return "Ovation could not set up its Gmail sign in (\(reason)), \(Self.nothingRecorded)"
            case .doesNotReachGmail:
                return "This build of Ovation does not reach Gmail, \(Self.nothingRecorded)"
            case .unreachable:
                return "Ovation could not reach Gmail, \(Self.nothingRecorded) Check that this Mac is online, then try again."
            case .answeredWithAnError(let status):
                return (status.map { "Gmail answered Ovation's look in its Sent folder with an error (\($0))" }
                    ?? "Ovation could not read Gmail's answer to its look in the Sent folder")
                    + ", \(Self.nothingRecorded) Try again in a few minutes."
            case .tookTooLong:
                return "Gmail did not answer within a minute, \(Self.nothingRecorded) Try again."
            case .notThere:
                return "Gmail's Sent folder shows no email that send could be, \(Self.nothingRecorded)"
            case .noLongerWaiting:
                return "Ovation is no longer waiting to hear about that send, \(Self.nothingRecorded)"
            case .foundButNotThatSend:
                return "Gmail shows the email, but Ovation can no longer tell that it is that send, \(Self.nothingRecorded)"
            case .couldNotTell:
                return "Ovation looked in Gmail's Sent folder and could not tell whether the email is there, "
                    + "\(Self.nothingRecorded) Check Gmail's Sent folder yourself."
            case .severalCouldBeIt:
                return "Gmail's Sent folder shows more than one email that send could be, \(Self.nothingRecorded) "
                    + "Check Gmail's Sent folder yourself."
            case .alreadySent(let number):
                return "\(number.map { "Invoice \($0)" } ?? "This invoice") was already recorded as sent, so nothing was changed."
            case .notRecorded(let reason):
                return "Ovation could not record it as sent (\(reason)), so nothing was changed."
            }
        }
    }

    func clientHas(_ send: UUID, on invoice: PersistentIdentifier) async -> String? {
        do {
            try await settle(send, on: invoice)
            return nil
        } catch let refusal as Refusal {
            return refusal.sentence
        } catch {
            return Refusal.notRecorded(FoundNotRecorded.reason(error)).sentence
        }
    }

    private func settle(_ told: UUID, on invoice: PersistentIdentifier) async throws {
        let sends = try sendsStillWaiting(on: invoice)
        guard sends.contains(where: { $0.mail.send == told }) else { throw Refusal.noLongerWaiting }
        guard firstSendsAreLookedFor() else { throw Refusal.cannotLookYet }
        let mail = try await email(of: told, among: sends.map(\.mail), in: try readable())
        switch try await InvoiceSender(modelContainer: container).settle(told, on: invoice, as: mail, now: now()) {
        case .recorded: return
        case .alreadySent: throw Refusal.alreadySent(sends.first?.mail.number)
        case .notThatSend: throw Refusal.foundButNotThatSend
        }
    }

    private func sendsStillWaiting(on id: PersistentIdentifier) throws -> [LostSendToCheck] {
        try container.reading { context in
            let sends = try SendsWaitingOnGmail.firstSends(in: context).filter { $0.invoice == id }
            guard sends.isEmpty else { return sends }
            let invoices = try context.fetch(FetchDescriptor<Invoice>())
            guard let invoice = invoices.first(where: { $0.persistentModelID == id }) else { return [] }
            if invoice.sentStatus.wasSent { throw Refusal.alreadySent(invoice.number) }
            if let number = invoice.number, invoices.numbersSharedByOpenInvoices.contains(number) {
                throw Refusal.numberShared(number)
            }
            return []
        }
    }

    private func readable() throws -> any GmailMailboxReading {
        switch mailbox() {
        case .readable(let mailbox): return mailbox
        case .notSignedIn:
            saySignedOut()
            throw Refusal.notSignedIn
        case .doesNotReachGmail: throw Refusal.doesNotReachGmail
        case .couldNotSetUp(let reason): throw Refusal.couldNotSetUp(reason)
        }
    }

    private func email(of told: UUID, among sends: [SentMailToFind],
                       in mailbox: any GmailMailboxReading) async throws -> SentMailFound {
        let readings = try await readings(of: sends, in: mailbox)
        let verdicts = zip(sends, SentFolderMatch.verdicts(for: readings))
        guard let verdict = verdicts.first(where: { $0.0.send == told })?.1 else { throw Refusal.notThere }
        switch verdict {
        case .found(let mail, _), .sharedWithAnotherSend(let mail): return mail
        case .notInSent: throw Refusal.notThere
        case .cannotTell(.severalCouldBeIt): throw Refusal.severalCouldBeIt
        case .cannotTell(let doubt): throw doubt.cameFromReadingGmail ? Refusal.couldNotTell : Refusal.recordedNearbyWithoutItsIDs
        case .gmailCouldNotBeRead(let status): throw Refusal.answeredWithAnError(status)
        case .mailboxUnreachable:
            _ = try readable()
            throw Refusal.unreachable
        }
    }

    private func readings(of sends: [SentMailToFind],
                          in mailbox: any GmailMailboxReading) async throws -> [(SentMailToFind, SentMailReading)] {
        try await withThrowingTaskGroup(of: [(SentMailToFind, SentMailReading)].self) { group in
            group.addTask {
                var readings: [(SentMailToFind, SentMailReading)] = []
                for send in sends { readings.append((send, await SentFolderMatch.read(send, from: mailbox))) }
                return readings
            }
            group.addTask { [sleep] in
                try await sleep(Self.gmailAnswersWithin)
                throw Refusal.tookTooLong
            }
            defer { group.cancelAll() }
            return try await group.next() ?? []
        }
    }
}
