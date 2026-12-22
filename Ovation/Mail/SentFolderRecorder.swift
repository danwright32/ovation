// ovation#45, PRD 5.10a. What a reading of the mailbox writes onto an invoice.
//
// SENT ONLY FROM A MESSAGE THE MAILBOX REALLY SENT, by the route that says so, at
// the moment Gmail recorded. Dan cannot assert it, and this adds no way to.
//
// THE REST, AS DAN DECIDED ON ovation#45:
//
//   Gmail could not be read at all   nothing is written
//   could not determine              a draft becomes could not determine
//   no sent message, read cleanly    could not determine becomes a draft again
//
// A SEND STILL UNDER WAY IS NEVER OVERWRITTEN, whatever the reading says, a sent
// message included (Dan, ovation#45). Ovation's own send settles it, so its record of
// where the message went survives, and it is not read at all.
//
// A SHARED NUMBER IS A REFUSAL, NEVER A PICK (L521), and as ovation#45 decided, it
// writes could not determine on every unsettled draft on it, except a draft Dan
// marked unsent while his answers stand (below). It is DECIDED FROM THE
// STORE, before Gmail is asked and whether or not Gmail can be read
// (`recordSharedNumber`): no message could say which of two invoices went, so the
// mailbox has nothing to add. The table above is about what a reading of Gmail
// writes, and a reading of a shared number is never taken. ONLY AN OPEN INVOICE
// CARRIES ITS NUMBER (Dan, ovation#45): a canceled or deleted one is never sent again,
// so closing the duplicate frees the number and the next pass reads Gmail for the
// invoice left on it.
//
// DAN'S MARK UNSENT IS LEFT AS HE GAVE IT (Dan, ovation#933). Neither the shared
// number rule nor a reading that could not tell makes a draft he marked unsent
// could not determine again, so the sentence's two steps, Mark unsent and then
// cancel, work whenever a pass lands between them. A sent message the mailbox shows
// still marks it sent, since he can be wrong about whether it went, and is recorded
// as a sent message naming the PDF the send he cleared kept (ovation#955). And where he has
// marked EVERY invoice on a shared number unsent, the rule still holds them all:
// nothing then accounts for the number, and each draft could be sent with it.
//
// A REMINDER OR COPY GMAIL NEVER ANSWERED IS SETTLED BY THE INVOICE SENDER
// (ovation#1150), the one writer of its row; this lists them and hands it what the
// look found (`UnconfirmedResends`).
//
// A LOST CORRECTION IS SETTLED BY THE CORRECTION SENDER (ovation#1002), the one
// writer of a correction's send and its apply, under the money write gate the
// apply needs. This lists the corrections to look for and hands it what was found.
//
// ASSUME IT RUNS TWICE, and beside Ovation's own send. Each write reads the invoice
// afresh in a context of its own and acts only on the state it finds then, so a
// second reading of the same finding, or one landing after the send settled, writes
// nothing. A SCREEN NEVER WRITES, AN ACTOR DOES (PRD 51l), as every invoice writer.
import Foundation
import SwiftData

/// One number the mailbox should be read for.
struct InvoiceToCheck: Equatable, Sendable {
    let number: Int64
    /// More than one invoice carries it, so no reading can say which one went.
    let sharesItsNumber: Bool
    /// The addresses of the client of the one invoice carrying the number: a
    /// message in Gmail counts for it only where it was addressed to one of them
    /// (ovation#1017, PRD 1g). None where the invoice has no client, and then no
    /// message can count. None on a shared number, which is never read.
    let client: ClientAddresses
    /// Gmail's id of every message a row in the store holds, none of which is this
    /// invoice's unsettled send (ovation#1165).
    var recordedGmailIDs: RecordedGmailIDs
}

/// An invoice whose send could not be determined, and since when.
struct StuckInvoice: Equatable, Sendable {
    let number: Int64
    let since: Date
    /// Another invoice carries the number too, so Gmail is never read for it.
    let sharesItsNumber: Bool
}

/// A correction whose send Ovation never heard the answer to, to be looked for in
/// Gmail's Sent folder (ovation#1002).
struct CorrectionToCheck: Equatable, Sendable {
    let invoice: PersistentIdentifier
    let number: Int64
    /// The attempt its send began: who it went to and when, which bound the
    /// search, and which the settle must still find on the correction.
    let attempt: SendAttempt
    /// Gmail's id of every message a row in the store holds, none of which is this
    /// correction (ovation#1165).
    var recordedGmailIDs: RecordedGmailIDs
}

/// What `SentFolderCheck` reads and writes the store through, so a test can stand in a
/// store whose reads fail.
protocol SentFolderRecording: Sendable {
    func numbersToCheck() async throws -> [InvoiceToCheck]
    func record(_ verdict: SentFolderVerdict, number: Int64, now: Date) async throws -> Int
    func recordSharedNumber(_ number: Int64, now: Date) async throws -> Int
    func stuck() async throws -> [StuckInvoice]
    func correctionsToCheck() async throws -> [CorrectionToCheck]
    func settleCorrection(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String?, now: Date) async throws
        -> CorrectionSender.FoundOutcome
    func resendsToCheck() async throws -> [ResendToCheck]
    func settleResend(_ resend: ResendToCheck, as verdict: ResendVerdict) async throws
        -> InvoiceSender.ResendSettled
}

@ModelActor
actor SentFolderRecorder: SentFolderRecording {

    /// Every number carried by an invoice whose send is unsettled, once each, lowest first.
    func numbersToCheck() throws -> [InvoiceToCheck] {
        let (invoices, recorded) = try modelContainer.reading {
            (try $0.fetch(FetchDescriptor<Invoice>()), try SentMessages.recordedGmailIDs(in: $0))
        }
        let carriers = Dictionary(grouping: invoices.filter(Self.carriesItsNumber), by: { $0.number! })
        return carriers.keys.sorted().compactMap { number in
            let onIt = carriers[number] ?? []
            guard onIt.contains(where: Self.isUnsettled) else { return nil }
            let nobody = ClientAddresses(fields: [])
            // Bound first rather than read as `invoice.client?.member`: that form trips
            // a compiler fault that depends on how files are batched (ovation#497).
            let client = onIt.count == 1 ? onIt[0].client : nil
            return InvoiceToCheck(number: number, sharesItsNumber: onIt.count > 1,
                                  client: client?.ownAddresses ?? nobody, recordedGmailIDs: recorded)
        }
    }

    /// Writes what a reading for `number` establishes. Returns how many invoices changed.
    ///
    /// A number found shared at the moment of writing takes the shared number rule,
    /// unless Gmail could not be read at all, which writes nothing here.
    func record(_ verdict: SentFolderVerdict, number: Int64, now: Date) throws -> Int {
        guard verdict != .mailboxUnreachable else { return 0 }
        return try modelContainer.saveUndoingOnFailure { context in
            // A MESSAGE A ROW HAS COME TO HOLD since the reading is that row's send
            // (`RecordedGmailIDs`), asked again here under the store's own state.
            if case .sentByUser(let found, _) = verdict,
               try SentMessages.recordedGmailIDs(in: context).isRecorded(found) {
                return { 0 }
            }
            let onIt = try Self.carriers(of: number, in: context)
            let answersStand = Self.dansAnswersStand(on: onIt)
            var changed = 0
            for invoice in onIt where Self.isUnsettled(invoice) {
                let next = onIt.count > 1 ? Self.unsure(invoice, answersStand: answersStand, now: now)
                    : Self.next(invoice, given: verdict, now: now)
                guard let next, next != invoice.sentStatus else { continue }
                if case .sent(.foundInTheMailbox, let at) = next, case .sentByUser(let found, _) = verdict {
                    Self.recordFound(invoice, at: at, gmailMessageID: found, in: context)
                }
                invoice.recordSendState(next)
                changed += 1
            }
            return { [changed] in changed }
        }
    }

    /// A message found going on an invoice whose send Dan marked unsent is recorded
    /// naming the PDF that send kept (ovation#955), in the same save as the sent
    /// state. The latest send he cleared that began by the moment Gmail recorded is
    /// the one that can be it; a message from before any began names no PDF, and
    /// the answers keep theirs named.
    ///
    /// NO SUBJECT, THREAD OR MESSAGE-ID, because none was read: a reminder then
    /// keeps its own subject and starts its own thread, as one on an invoice found
    /// in the mailbox always has. Gmail's own id for the message found is kept
    /// (ovation#1165), so no resend can be matched to it. No figures, since nothing
    /// kept what that page said.
    private static func recordFound(_ invoice: Invoice, at: Date, gmailMessageID: String,
                                    in context: ModelContext) {
        guard let cleared = invoice.unsentAnswers
            .filter({ $0.send == .invoice && $0.startedAt <= at && $0.document != nil })
            .max(by: { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) })
        else { return }
        let found = SentMessage(kind: .invoice, recipients: cleared.destination, sentAt: at, subject: nil,
                                gmailThreadID: nil, messageID: nil, gmailMessageID: gmailMessageID,
                                document: cleared.document, figures: nil)
        found.establishedBy = .foundInTheMailbox
        context.insert(found)
        found.invoice = invoice
    }

    /// Writes the shared number rule for `number`, decided from the store before Gmail
    /// is asked: every unsettled draft on it becomes could not determine, except one
    /// Dan marked unsent while `dansAnswersStand` holds. Returns how many invoices
    /// changed.
    func recordSharedNumber(_ number: Int64, now: Date) throws -> Int {
        try modelContainer.saveUndoingOnFailure { context in
            let onIt = try Self.carriers(of: number, in: context)
            guard onIt.count > 1 else { return { 0 } }
            let answersStand = Self.dansAnswersStand(on: onIt)
            var changed = 0
            for invoice in onIt where Self.isUnsettled(invoice) {
                guard let next = Self.unsure(invoice, answersStand: answersStand, now: now) else { continue }
                invoice.recordSendState(next)
                changed += 1
            }
            return { [changed] in changed }
        }
    }

    /// Every unsettled invoice whose send could not be determined, lowest number first.
    /// Judged by `isUnsettled`, the rule that decides what is read, so an invoice that
    /// is never read again (a closed one) is never stuck for ever.
    func stuck() throws -> [StuckInvoice] {
        let invoices = try modelContainer.reading { try $0.fetch(FetchDescriptor<Invoice>()) }
        let carriers = Dictionary(grouping: invoices.filter(Self.carriesItsNumber).compactMap(\.number),
                                  by: { $0 }).mapValues(\.count)
        return invoices
            .compactMap { invoice -> StuckInvoice? in
                guard Self.isUnsettled(invoice), case .couldNotDetermine(let since) = invoice.sentStatus,
                      let number = invoice.number
                else { return nil }
                return StuckInvoice(number: number, since: since, sharesItsNumber: (carriers[number] ?? 0) > 1)
            }
            .sorted { $0.number < $1.number }
    }

    /// Every correction whose send was begun and never settled, with what that send
    /// carried, lowest invoice number first. One Dan answered for, or Gmail's
    /// acceptance settled, is not listed.
    func correctionsToCheck() throws -> [CorrectionToCheck] {
        try modelContainer.reading { context in
            let recorded = try SentMessages.recordedGmailIDs(in: context)
            return try context.fetch(FetchDescriptor<InvoiceCorrection>()).compactMap { correction -> CorrectionToCheck? in
                switch correction.sentStatus {
                case .attempting, .couldNotDetermine: break
                case .notSent, .sent: return nil
                }
                guard let attempt = correction.sendAttempt, let invoice = correction.invoice,
                      let number = invoice.number else { return nil }
                return CorrectionToCheck(invoice: invoice.persistentModelID, number: number, attempt: attempt,
                                         recordedGmailIDs: recorded)
            }
        }
        .sorted { $0.number < $1.number }
    }

    /// Settles `lost`, found in Gmail's Sent folder at `foundAt` as the message Gmail
    /// calls `gmailMessageID`.
    func settleCorrection(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String?, now: Date) async throws
        -> CorrectionSender.FoundOutcome {
        try await CorrectionSender(modelContainer: modelContainer)
            .settleFoundInTheMailbox(lost.invoice, attempt: lost.attempt, foundAt: foundAt,
                                     gmailMessageID: gmailMessageID, now: now)
    }

    /// Every reminder or copy still waiting on Gmail on a numbered invoice, lowest
    /// number first, then oldest first (ovation#1150).
    func resendsToCheck() throws -> [ResendToCheck] {
        try modelContainer.reading { context in
            let recordedGmailIDs = try SentMessages.recordedGmailIDs(in: context)
            return try SentMessages.awaitingGmail(in: context).compactMap { row -> ResendToCheck? in
                guard let since = row.unconfirmedSince, let subject = row.subject,
                      let invoice = row.invoice, let number = invoice.number else { return nil }
                let known = invoice.orderedSentMessages
                return ResendToCheck(
                    row: row.id, number: number, recipients: row.recipients, subject: subject, since: since,
                    threadAskedFor: row.threadAskedFor, recorded: Set(known.compactMap(\.messageID)),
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

    /// Open and numbered: the invoices a number is shared between.
    private static func carriesItsNumber(_ invoice: Invoice) -> Bool {
        invoice.closure == nil && invoice.number != nil
    }

    private static func carriers(of number: Int64, in context: ModelContext) throws -> [Invoice] {
        try context.fetch(FetchDescriptor<Invoice>()).filter { carriesItsNumber($0) && $0.number == number }
    }

    /// Open, numbered, and not established as sent: a draft no review is holding, or
    /// one that could not be determined. Never a send under way.
    private static func isUnsettled(_ invoice: Invoice) -> Bool {
        guard carriesItsNumber(invoice) else { return false }
        switch invoice.sentStatus {
        // A REVIEW HOLDING THE NUMBER owns the draft until it sends or lets go.
        case .notSent: return !invoice.numberHeldByAReview
        case .couldNotDetermine: return true
        case .attempting, .sent: return false
        }
    }

    /// What a reading writes on the only open invoice carrying its number.
    private static func next(_ invoice: Invoice, given verdict: SentFolderVerdict,
                             now: Date) -> SentStatus? {
        switch verdict {
        case .sentByUser(_, let at): return .sent(route: .foundInTheMailbox, at: at)
        case .couldNotDetermine: return unsure(invoice, answersStand: true, now: now)
        case .noSentMessage:
            if case .couldNotDetermine = invoice.sentStatus { return .notSent }
            return nil
        case .mailboxUnreachable: return nil
        }
    }

    /// Whether Dan's Mark unsent answers on a number stand: always on an invoice alone
    /// on it, and on a shared one only while something on it is not his answer (see
    /// the header). `onIt` is every open invoice carrying the number.
    ///
    /// DECIDED ONCE, BEFORE ANY WRITE, because writing could not determine on one
    /// invoice ends its answer, and a rule asked again afterward would see a carrier
    /// that no longer looks answered and keep the next one.
    private static func dansAnswersStand(on onIt: [Invoice]) -> Bool {
        onIt.count == 1 || onIt.contains { !$0.notSentIsDansAnswer }
    }

    /// Could not determine, for a draft only, and never for one Dan marked unsent
    /// while his answers on its number stand. One already unsure keeps the moment it
    /// became so, which is what "stuck over a day" is measured from.
    private static func unsure(_ invoice: Invoice, answersStand: Bool, now: Date) -> SentStatus? {
        guard case .notSent = invoice.sentStatus else { return nil }
        if invoice.notSentIsDansAnswer, answersStand { return nil }
        return .couldNotDetermine(checkedAt: now)
    }
}
