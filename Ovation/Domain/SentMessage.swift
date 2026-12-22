// ovation#596, PRD 51d, schema version 7. One message Ovation sent about an
// invoice that went: the send that issued it, a reminder, a copy, or a correction.
//
// COUNTED ONLY ONCE THE MESSAGE IS KNOWN TO HAVE GONE, never on a guess (PRD 10c,
// ovation#45: sent is observed, never asserted). For the first send that means
// Gmail accepted it, and its row is written in the same save that records the
// invoice as sent, so the two cannot disagree. A correction can also be recorded
// from its message found in Gmail's Sent folder, or from Dan saying it went, and
// `establishedBy` says which, so no reader takes either for an acceptance Ovation
// saw.
//
// A REMINDER OR A COPY WRITES ITS ROW BEFORE GMAIL IS ASKED (ovation#1150), marked
// `unconfirmedSince`, because the row is what names its kept PDF: a send Gmail never
// answered may have reached the client, so its page must outlive the launch's tidy
// of unnamed PDFs. Gmail accepting it, or the hourly look finding it in the Sent
// folder, confirms the row; only Gmail refusing it removes it, and a look that
// finds nothing leaves it unconfirmed. UNTIL IT IS CONFIRMED NO READER COUNTS IT:
// every read goes through the doors at the foot of this file, which leave an
// unconfirmed row out, and `everySentMessageRow` is only for a reader whose safe
// answer counts a message that may have gone. `scripts/check-forbidden-constructs.sh` refuses a read
// of the relationship or a fetch of this model anywhere else in the app.
//
// THE GMAIL IDENTIFIERS ARE WHAT GMAIL REPORTED, never what Ovation asked for
// (L127). `gmailThreadID` is the thread Gmail says the message is in, and
// `messageID` is the Message-ID header Gmail stamped on it, read back off the sent
// message. Either is nil where Gmail's answer did not carry it readably, because a
// stand in would read as a real value and send a reply to a thread that does not
// exist (backstage#483, backstage#2647).
//
// GMAIL'S OWN ID FOR THE MESSAGE IS KEPT TOO (ovation#1165, schema version 19),
// `gmailMessageID`: the `id` Gmail's send answers with, or the one the Sent folder
// search returned for a message found there. It is what a message found in the
// Sent folder is matched to a row by first (`RecordedGmailIDs`), so one message is
// never taken for two sends and two sends close in time are never told apart by
// timing alone. Nil on every message from before version 19, and nothing fills it
// (Dan, 2026-12-21): those rows keep the timing rules (`holdsNoIdentity`).
//
// WHO IT WENT TO IS WHO IT WENT TO, the addresses on the message as it left, which
// can differ from the client's addresses today (L443). They are not re-derived
// from the client when the history is drawn.
//
// NO ROW EXISTS FOR A SEND MADE BEFORE VERSION 7, and none is invented: an invoice
// sent earlier has no record of who its first send went to or which thread it
// started, and the history says so rather than drawing one from the client (L192).
//
// WHAT THE CLIENT GOT IS KEPT WITH IT (ovation#949, schema version 11): the PDF it
// carried, stored in `DocumentStore` before Gmail was called, and the figures that
// page said. Both are nil on a message sent before version 11, and nothing fills
// them, because a PDF rendered now from the invoice as it stands is not the one the
// client holds.
//
// THE REFERENCE IS FLATTENED INTO `ZRELATIVEPATH` AND `ZSHA256`, the columns
// `StoreDocumentReferences` finds a referencing table by, so the backup checks
// every kept PDF without being told this model exists. The column names come from
// `DocumentReference`'s own labels, so renaming one of them renames a column.
// `StoreDocumentReferencesTests` reads one back off the raw store.
import Foundation
import SwiftData

/// Which message this was. Its raw value is stored, so a rename is a migration
/// (L1006), not a tidy-up.
enum SentMessageKind: String, Codable, Hashable, Sendable, CaseIterable {
    /// The send that issued the invoice.
    case invoice
    case reminder
    case copy
    /// A corrected invoice sent in place of the version the client held
    /// (ovation#46). `CorrectionSender` is what sends one.
    case correction
}

/// What a message's record rests on where it says: Gmail accepting it, the message
/// found in Gmail's Sent folder after a send Ovation never heard the answer to, or
/// Dan saying it went. Kept apart so no reader takes his answer for a send Ovation
/// saw. Its raw value is stored.
enum SendEvidence: String, Codable, Hashable, Sendable, CaseIterable {
    case gmailAccepted = "gmail-accepted"
    /// Seen in Gmail's Sent folder by the hourly look, for a correction
    /// (ovation#1002) or for a reminder or a copy (ovation#1150).
    case foundInTheMailbox = "found-in-the-mailbox"
    case danSaidSo = "dan-said-so"
}

extension OvationSchemaV19 {
    @Model
    final class SentMessage {
        var id: UUID = UUID()
        var kind: SentMessageKind = SentMessageKind.invoice
        /// The addresses the message went to, as it left.
        var recipients: [String] = []
        /// When Gmail accepted it, and the day that was. A message `establishedBy`
        /// `.danSaidSo` holds when its send began instead, because nothing says when
        /// Gmail accepted it.
        var sentAt: Date = Date.distantPast
        var sentOn: BusinessDate = BusinessDate(storedInstant: .distantPast, storedDayKey: "")
        /// The subject the message went under, exactly. A reminder is sent as "Re: "
        /// and the issuing send's subject AS RECORDED HERE, never re-composed from the
        /// invoice as it stands, because Gmail joins a reply to a thread only when the
        /// subjects match (Dan, 2026-09-28).
        var subject: String?
        /// The thread Gmail reported the message in, or nil where it did not say.
        var gmailThreadID: String?
        /// The Message-ID header Gmail stamped, or nil where it could not be read back.
        var messageID: String?
        var invoice: Invoice?
        /// The PDF the message carried, or nil for a message sent before version 11,
        /// which kept none.
        var document: DocumentReference?
        /// The figures that PDF said, or nil for a message sent before version 11.
        var figures: SentFigures?

        /// When the correction this message carried was written onto its invoice.
        /// Nil on every other kind of message, and on a correction whose message is
        /// recorded and whose charges are not on the invoice yet. The apply reads it
        /// before it writes, so a correction is applied once however often it is
        /// asked (schema version 13).
        var appliedAt: Date?
        /// What says this message went. Nil on every message from before version 13,
        /// each of which Gmail accepted.
        var establishedBy: SendEvidence?
        /// What the version this correction replaced had told the client, where no
        /// earlier message kept those figures: an invoice sent before version 11 or
        /// billed in QuickBooks. Nil where an earlier message holds them.
        var replacedFigures: SentFigures?

        /// When Ovation began a reminder or a copy Gmail has not yet been heard to
        /// take, or nil on a message known to have gone (schema version 18). While
        /// it is set, `sentAt` holds the same moment, because nothing says when the
        /// message left. The counting doors at the foot of this file leave the row
        /// out; only the record keepers' doors hand it out, and never as sent.
        var unconfirmedSince: Date?
        /// The thread a reminder waiting on Gmail was sent into, the only thread
        /// the hourly look accepts it from. Never written into `gmailThreadID`,
        /// which is what Gmail reported. Nil on a copy, on a reminder that started
        /// a thread of its own, and once the message is confirmed.
        var threadAskedFor: String?

        /// Gmail's own id for the message, not its Message-ID header, or nil on a
        /// message from before version 19, one still waiting on Gmail, and one
        /// whose acceptance carried none (schema version 19).
        var gmailMessageID: String?

        /// `document` and `figures` HAVE NO DEFAULT, so a sender cannot forget them
        /// and record a message that silently kept nothing.
        init(kind: SentMessageKind, recipients: [String], sentAt: Date, subject: String?,
             gmailThreadID: String?, messageID: String?, gmailMessageID: String? = nil,
             document: DocumentReference?, figures: SentFigures?) {
            self.kind = kind
            self.recipients = recipients
            self.sentAt = sentAt
            self.sentOn = .stamping(sentAt)
            self.subject = subject
            self.gmailThreadID = gmailThreadID
            self.messageID = messageID
            self.gmailMessageID = gmailMessageID
            self.document = document
            self.figures = figures
        }
    }
}

extension SentMessageKind {
    /// Whether this is the send that issued the invoice, the one a reminder replies
    /// onto and whose subject Gmail threads by. A correction replaces the client's
    /// copy but issues nothing: the invoice keeps its number and its first send.
    /// Every kind named with no default, so a new kind has to answer.
    var issuesTheInvoice: Bool {
        switch self {
        case .invoice: return true
        case .reminder, .copy, .correction: return false
        }
    }

    init(_ kind: InvoiceMailKind) {
        switch kind {
        case .reminder: self = .reminder
        case .copy: self = .copy
        }
    }
}

extension SentMessage {
    /// Whether this message carried a version of the invoice the client went on to
    /// hold: the send that issued it, or a correction whose charges were put on.
    var carriedAVersionHeld: Bool {
        kind.issuesTheInvoice || (kind == .correction && appliedAt != nil)
    }

    /// A reminder or a copy about to be handed to Gmail, written before it is
    /// (ovation#1150), naming the PDF it carries. `since` is when the send began.
    static func awaitingGmail(_ kind: SentMessageKind, to recipients: [String], since: Date,
                              subject: String, threadAskedFor: String?,
                              document: DocumentReference, figures: SentFigures) -> SentMessage {
        let row = SentMessage(kind: kind, recipients: recipients, sentAt: since, subject: subject,
                              gmailThreadID: nil, messageID: nil, document: document, figures: figures)
        row.unconfirmedSince = since
        row.threadAskedFor = threadAskedFor
        return row
    }

    /// Whether this message is known to have gone.
    var isConfirmed: Bool { unconfirmedSince == nil }

    /// Whether nothing on this row can tell it from a message found in the Sent
    /// folder: it keeps neither Gmail's id nor a Message-ID, as a message recorded
    /// before version 19 whose Message-ID Gmail did not report. Only such a row is
    /// still matched by the timing rules (`UnconfirmedResends.unidentified`).
    var holdsNoIdentity: Bool { gmailMessageID == nil && messageID == nil }

    /// Records that this message went, at `sentAt`, under the identifiers Gmail
    /// reported, on the evidence given: nil for Gmail accepting it, as every
    /// reminder and copy has always been recorded, or `.foundInTheMailbox`.
    func confirm(at sentAt: Date, gmailThreadID: String?, messageID: String?, gmailMessageID: String?,
                 by evidence: SendEvidence?) {
        self.sentAt = sentAt
        sentOn = .stamping(sentAt)
        self.gmailThreadID = gmailThreadID
        self.messageID = messageID
        self.gmailMessageID = gmailMessageID
        establishedBy = evidence
        unconfirmedSince = nil
        threadAskedFor = nil
    }
}

// THE DOORS. Every read of an invoice's messages in the app goes through one of
// these, and the scan in scripts/check-forbidden-constructs.sh refuses any other.

extension Invoice {

    /// The messages known to have gone, in the order they went, never the store's
    /// order (L343). What every question about what the client received reads.
    var orderedSentMessages: [SentMessage] {
        sentMessages.filter(\.isConfirmed)
            .sorted { ($0.sentAt, $0.id.uuidString) < ($1.sentAt, $1.id.uuidString) }
    }

    /// Every row, a reminder or copy still waiting on Gmail included. Only for a
    /// reader whose safe answer counts a message that may have gone, such as one
    /// deciding which PDFs to keep; never for one that counts what was sent.
    var everySentMessageRow: [SentMessage] {
        sentMessages.sorted { ($0.sentAt, $0.id.uuidString) < ($1.sentAt, $1.id.uuidString) }
    }
}

/// The same doors for a read of the whole store.
enum SentMessages {

    /// Every message known to have gone.
    static func confirmed(in context: ModelContext) throws -> [SentMessage] {
        try context.fetch(FetchDescriptor<SentMessage>()).filter(\.isConfirmed)
    }

    /// The message known to have gone with this id, or nil.
    static func confirmed(_ id: UUID, in context: ModelContext) throws -> SentMessage? {
        try context.fetch(FetchDescriptor<SentMessage>(predicate: #Predicate { $0.id == id }))
            .first(where: \.isConfirmed)
    }

    /// Every reminder or copy still waiting on Gmail.
    static func awaitingGmail(in context: ModelContext) throws -> [SentMessage] {
        try context.fetch(FetchDescriptor<SentMessage>()).filter { !$0.isConfirmed }
    }

    /// The row with this id, confirmed or not, for its own writer.
    static func row(_ id: UUID, in context: ModelContext) throws -> SentMessage? {
        try context.fetch(FetchDescriptor<SentMessage>(predicate: #Predicate { $0.id == id })).first
    }

    /// Every row, for a record keeper, as `Invoice.everySentMessageRow` says.
    static func everyRow(in context: ModelContext) throws -> [SentMessage] {
        try context.fetch(FetchDescriptor<SentMessage>())
    }

    /// Gmail's id of every message any row in the store holds, which no message
    /// found in the Sent folder is taken for another send by (ovation#1165).
    static func recordedGmailIDs(in context: ModelContext) throws -> RecordedGmailIDs {
        RecordedGmailIDs(try everyRow(in: context).map(\.gmailMessageID))
    }
}

// The typealias pointing the bare name at the version in force, as every domain
// file carries.
typealias SentMessage = OvationSchemaV19.SentMessage
