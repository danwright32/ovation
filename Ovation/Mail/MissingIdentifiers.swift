import Foundation
import os
import SwiftData

struct MessageMissingAnIdentifier: Equatable, Sendable {
    let id: UUID
    let gmailMessageID: String
    let held: SentMailIdentity

    init?(_ message: SentMessage) {
        guard message.gmailThreadID == nil || message.messageID == nil,
              let gmailMessageID = message.gmailMessageID else { return nil }
        id = message.id
        self.gmailMessageID = gmailMessageID
        held = SentMailIdentity(threadID: message.gmailThreadID, messageID: message.messageID)
    }

    func whatGmailAdds(from gmail: any GmailMailboxReading) async throws -> SentMailIdentity? {
        let read = try SentFolderMatch.identity(in: await gmail.message(gmailMessageID))
        let adds = (held.threadID == nil && read.threadID != nil) || (held.messageID == nil && read.messageID != nil)
        return adds ? read : nil
    }
}

extension SentMessages {
    static func missingAnIdentifier(in context: ModelContext) throws -> [MessageMissingAnIdentifier] {
        try confirmed(in: context)
            .sorted { ($0.sentAt, $0.id.uuidString) > ($1.sentAt, $1.id.uuidString) }
            .compactMap(MessageMissingAnIdentifier.init)
    }
}

extension InvoiceSender {
    private static let log = Logger(subsystem: "com.danwright.ovation", category: "missing-identifiers")

    func fillBeforeReplying(_ missing: MessageMissingAnIdentifier, from gmail: any GmailMailboxReading) async {
        do {
            guard let identity = try await missing.whatGmailAdds(from: gmail) else { return }
            try await fill(missing, with: identity)
        } catch {
            Self.log.error("A reminder goes as its own email, because the message it answers could not be read or saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    func fill(_ missing: MessageMissingAnIdentifier, with identity: SentMailIdentity) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        try modelContainer.saveUndoingOnFailure { context in
            if let message = try SentMessages.confirmed(missing.id, in: context),
               message.gmailMessageID == missing.gmailMessageID {
                message.fillWhatIsMissing(from: identity)
            }
            return {}
        }
    }
}

@MainActor
final class MissingIdentifierReads {
    private static let log = Logger(subsystem: "com.danwright.ovation", category: "missing-identifiers")
    private static let gone = 404

    private let recorder: any SentFolderRecording
    private let mailbox: SentFolderCheck.Mailbox
    private let perPass: Int
    private var gmailHasNoMore: Set<UUID> = []
    private var triedThisRound: Set<UUID> = []

    init(recorder: any SentFolderRecording, mailbox: @escaping SentFolderCheck.Mailbox, perPass: Int) {
        self.recorder = recorder
        self.mailbox = mailbox
        self.perPass = perPass
    }

    func readOnce() async {
        let missing: [MessageMissingAnIdentifier]
        do { missing = try await recorder.messagesMissingAnIdentifier() } catch {
            return Self.log.error("Could not read which emails lack an identifier: \(error.localizedDescription, privacy: .public)")
        }
        let turn = nextTurn(of: missing.filter { !gmailHasNoMore.contains($0.id) })
        guard !turn.isEmpty, case .readable(let gmail) = mailbox() else { return }
        for message in turn where !Task.isCancelled {
            guard await read(message, from: gmail) else { return }
        }
    }

    private func nextTurn(of missing: [MessageMissingAnIdentifier]) -> ArraySlice<MessageMissingAnIdentifier> {
        var left = missing.filter { !triedThisRound.contains($0.id) }
        if left.isEmpty {
            triedThisRound = []
            left = missing
        }
        return left.prefix(perPass)
    }

    private func read(_ message: MessageMissingAnIdentifier, from gmail: any GmailMailboxReading) async -> Bool {
        do {
            let added = try await message.whatGmailAdds(from: gmail)
            triedThisRound.insert(message.id)
            guard let identity = added else {
                gmailHasNoMore.insert(message.id)
                return true
            }
            try await recorder.fill(message, with: identity)
        } catch GmailReadFailure.unreachable {
            return false
        } catch GmailReadFailure.answered(status: Self.gone) {
            gmailHasNoMore.insert(message.id)
        } catch {
            triedThisRound.insert(message.id)
            Self.log.error("An email's missing identifier could not be read or saved: \(error.localizedDescription, privacy: .public)")
        }
        return true
    }
}
