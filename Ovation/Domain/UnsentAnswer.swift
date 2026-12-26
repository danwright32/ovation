// ovation#955, schema version 19. Dan's answer that a send Ovation could not settle
// did not go: Mark unsent on an invoice's own send, It did not go out on a
// correction's. Kept with what that send was and the PDF it kept.
//
// THE PDF STAYS NAMED BECAUSE HE CAN BE WRONG. Gmail never answered, so the page may
// have reached the client, and the hourly look can still find it in the Sent folder.
// Until this record existed, clearing the send cleared the only record naming its
// PDF, and the launch tidy moved it to the Trash.
//
// ONE ROW PER ANSWER, never one field on the invoice, so a second answer on a later
// send keeps the first one's PDF named as well: each send he cleared may have gone.
// NOTHING ENDS ONE. A later send, a Gmail match and a could not determine all leave
// it, since none says the cleared send did not go; it goes only with its invoice.
//
// ON THE INVOICE, NOT THE CORRECTION, because a correction is deleted once its send
// is applied and its answer is about a page the client may hold all the same.
//
// THE REFERENCE IS FLATTENED INTO `ZRELATIVEPATH` AND `ZSHA256`, as a sent message's
// is, so the backup's reader finds this table by its columns and lists the PDF as
// referenced without being told this model exists.
import Foundation
import SwiftData

/// Which send an answer cleared. Its raw value is stored.
enum ClearedSend: String, Codable, Hashable, Sendable, CaseIterable {
    /// The send that would have issued the invoice.
    case invoice
    /// A corrected invoice's send.
    case correction
}

extension OvationSchemaV22 {
    @Model
    final class UnsentAnswer {
        var id: UUID = UUID()
        var send: ClearedSend = ClearedSend.invoice
        /// Every address the cleared send was addressed to.
        var destination: [String] = []
        var copied: [String] = []
        /// When the cleared send began, which is before Gmail was called.
        var startedAt: Date = Date.distantPast
        var invoice: Invoice?
        var document: DocumentReference?
        var foundAt: Date?

        @Relationship(deleteRule: .cascade, inverse: \SendCharges.answer)
        var charges: SendCharges?

        init(_ send: ClearedSend, clearing attempt: SendAttempt) {
            self.send = send
            destination = attempt.destination
            copied = attempt.copied
            startedAt = attempt.startedAt
            document = attempt.document
        }
    }
}

extension UnsentAnswer {
    var everyoneItWentTo: [String] { destination + copied }

    /// Records Dan's answer clearing `attempt` on `invoice`, in `context`, for the
    /// caller to save.
    static func record(_ send: ClearedSend, clearing attempt: SendAttempt, on invoice: Invoice,
                       in context: ModelContext) {
        let answer = UnsentAnswer(send, clearing: attempt)
        context.insert(answer)
        answer.invoice = invoice
        guard send == .invoice, let kept = invoice.chargesOfTheSend, kept.startedAt == attempt.startedAt else { return }
        invoice.chargesOfTheSend = nil
        answer.charges = kept
    }
}

typealias UnsentAnswer = OvationSchemaV22.UnsentAnswer
