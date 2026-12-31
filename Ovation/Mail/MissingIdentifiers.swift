import Foundation
import os
import SwiftData

struct MessageMissingAnIdentifier: Equatable, Sendable {
    let id: UUID
    let gmailMessageID: String
    let held: SentMailIdentity

    func gains(from read: SentMailIdentity) -> Bool {
        (held.threadID == nil && read.threadID != nil) || (held.messageID == nil && read.messageID != nil)
    }
}

extension SentMessages {
    static func missingAnIdentifier(in context: ModelContext) throws -> [MessageMissingAnIdentifier] {
        try confirmed(in: context)
            .filter { $0.gmailThreadID == nil || $0.messageID == nil }
            .sorted { ($0.sentAt, $0.id.uuidString) > ($1.sentAt, $1.id.uuidString) }
            .compactMap { message in
                message.gmailMessageID.map {
                    MessageMissingAnIdentifier(id: message.id, gmailMessageID: $0,
                                               held: SentMailIdentity(threadID: message.gmailThreadID,
                                                                      messageID: message.messageID))
                }
            }
    }
}

extension InvoiceSender {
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
            let identity = try SentFolderMatch.identity(in: await gmail.message(message.gmailMessageID))
            triedThisRound.insert(message.id)
            guard message.gains(from: identity) else {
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
