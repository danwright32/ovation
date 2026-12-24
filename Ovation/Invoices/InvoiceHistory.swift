// ovation#556, PRD 51d and 51o. What the system did to one invoice, one sentence a
// line, in the order it happened.
//
// EVERY ENTRY IS READ FROM THE STORE, never inferred. PRD 51d settled the wording as
// what the SYSTEM did (`Draft created`, `Sent`, `Payment recorded`, `Cleared`), kept
// against the same events said as what happened, and each entry here is a field the
// store actually holds: `Invoice.createdOn`, `SentStatus`, each allocation and its
// payment, a check's `clearedOn`, a release, a refund and the invoice's closure. A
// share cut because a draft's total fell is two rows the allocator writes with one
// stamped day, and is said once, as the money that moved to held money (ovation#96).
//
// EACH MESSAGE SENT IS LISTED FROM ITS OWN RECORD (ovation#596, schema version 7):
// the send that issued the invoice says who it went to, and every reminder and copy
// is an entry of its own, on the day Gmail accepted it, with who it went to as it
// left rather than the client's CURRENT addresses, which are a different fact that
// can have changed since (L443).
//
// EVERY MESSAGE'S ENTRY SAYS HOW ITS SEND IS KNOWN, beside who it went to, wherever
// Gmail was not seen to accept it: found in Gmail's Sent folder, or Dan's answer It
// went out (ovation#1110). Only an acceptance Ovation saw says nothing more.
//
// A CORRECTION'S ENTRY SAYS WHAT THE CLIENT HAD BEEN TOLD BEFORE IT, the total and
// what was still owed, read through `Invoice.figuresHeld(before:)` and nowhere else,
// so a second correction says what the first one said (ovation#1090).
//
// A FACT THAT WAS NEVER RECORDED IS SAID TO BE MISSING, not drawn from a neighbour
// (L192). Two can be missing and both are named in `unrecorded`: the day an invoice
// written before schema version 4 was created (ovation#553), and who an invoice
// sent before version 7 (or found in the mailbox) first went to, together with any
// reminder or copy sent before version 7, which wrote nothing. Such a `Sent` carries
// no address rather than the client's.
//
// EACH MESSAGE OVATION SENT CARRIES THE PDF IT KEPT (ovation#949, schema version 11),
// opened only once it verifies against the fingerprint taken as it was sent. A
// message from before version 11 kept none and says so, never a page rebuilt from
// today's figures. What stands under a send on screen, Open PDF or the sentence
// in its place, is decided here too (PRD 11j), and so is what a press comes to.
//
// IT HOLDS NO CONTEXT AND WRITES NOTHING, for the reason the presenter it feeds
// gives (PRD 51l).
import Foundation

struct InvoiceHistory: Equatable {

    /// One line of the pane: when, what the system did, and a quieter line beneath.
    struct Entry: Identifiable, Equatable {
        /// Stable across re-reads of the same record, so the payment just recorded
        /// can be found again after the screen is rebuilt (PRD 51o, L15).
        let id: String
        /// "26 Sep", or empty where the day cannot be read (L11).
        let when: String
        let what: String
        let more: String?
        /// What the client had been told before this correction, under who it went
        /// to; nil for every other entry (ovation#1090).
        let was: String?
        /// Whether this is a payment, the one kind Record marks (PRD 51o).
        let isPayment: Bool
        /// The PDF the message went out with, where this entry is a message Ovation
        /// sent; nil for every other entry (ovation#949).
        let pdf: KeptPDF?
    }

    /// The PDF a message went out with, as its entry knows it.
    enum KeptPDF: Equatable {
        /// Sent before version 11, when nothing was kept.
        case notKept
        case kept(DocumentReference)

        init(_ message: SentMessage?) {
            self.init(document: message?.document)
        }

        init(document: DocumentReference?) {
            if let document {
                self = .kept(document)
            } else {
                self = .notKept
            }
        }
    }

    /// What asking for an entry's PDF found: where the verified file is, or why it
    /// cannot be opened.
    enum PDFOpening: Equatable {
        case open(URL)
        case refused(String)
    }

    /// Where a kept PDF is copied to be opened: outside the documents folder, so
    /// nothing that opens it is ever pointed at the file the client got.
    static let openedCopies = URL.temporaryDirectory.appending(path: "Ovation opened PDFs", directoryHint: .isDirectory)
    static let couldNotCopy = "Ovation could not make a copy of this PDF to open, so it was not opened."
    static let noPDFKept = "No PDF kept, sent before this version"
    static let noDocumentsFolder = "This copy of Ovation has no documents folder, so the PDF cannot be opened."

    /// Why a kept PDF that did not verify is not opened, one sentence for each
    /// verdict, or nil where it verified. Every verdict named with no default, so a
    /// new one has to be given its own sentence.
    static func refusal(for verdict: DocumentVerdict) -> String? {
        switch verdict {
        case .verified: return nil
        case .absent: return "The PDF kept for this message is missing from Ovation's documents folder."
        case .unreadable: return "The PDF kept for this message is there but could not be read."
        case .mismatch:
            return "The PDF kept for this message has changed since it was sent, so it is not the one the client got."
        case .noHashRecorded:
            return "This message's record names a PDF but no fingerprint for it, so Ovation cannot tell it is the one that was sent."
        case .pathRefused:
            return "This message's record points outside Ovation's documents folder, so the PDF was not opened."
        }
    }

    /// What stands on a send's own line under who it went to (PRD 11j): Open PDF, or
    /// the sentence that takes its place where there is nothing to open.
    enum PDFLine: Equatable {
        /// The control. The kept PDF verified when the screen was read.
        case openPDF
        /// Pressed, and not yet answered.
        case opening
        /// Sent before version 11, when nothing was kept.
        case notKept
        /// Why the kept PDF is not opened, in the sentence of its verdict, as the
        /// screen was read. No control stands with it: there is nothing to press
        /// until the file is put right and the invoice read again.
        case refused(String)
        /// What a press came to, where it opened nothing. The control stands under
        /// the sentence as Try again, because the file verified when the screen was
        /// read and what stopped the press can pass: a copy that could not be
        /// written, a Mac that could not open it, a disk put back.
        case couldNotOpen(String)

        /// What is said under the entry, or nil where only the control stands.
        var said: String? {
            switch self {
            case .openPDF: return nil
            case .opening: return InvoiceHistory.opening
            case .notKept: return InvoiceHistory.noPDFKept
            case .refused(let sentence), .couldNotOpen(let sentence): return sentence
            }
        }

        /// Whether what is said is a kept PDF that cannot be opened, which is a
        /// fault, where a send from before PDFs were kept is only a fact.
        var isARefusal: Bool {
            switch self {
            case .refused, .couldNotOpen: return true
            case .openPDF, .opening, .notKept: return false
            }
        }

        /// The word of the control under the entry, or nil where none stands.
        var word: String? {
            switch self {
            case .openPDF: return InvoiceHistory.openPDFWord
            case .couldNotOpen: return InvoiceHistory.tryAgainWord
            case .opening, .notKept, .refused: return nil
            }
        }
    }

    static let openPDFWord = "Open PDF"
    static let tryAgainWord = "Try again"
    static let opening = "Opening"

    /// What a screen reader says for one send's control, since every send's
    /// carries the same words: which send it opens, and that it is a second try
    /// where it is one.
    static func spokenOpenPDF(_ entry: Entry, again: Bool = false) -> String {
        [again ? "Try again to open the PDF" : openPDFWord, entry.what, entry.when]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// What pressing Open PDF has come to on the invoice on screen since it was
    /// last read from the store.
    struct PDFPresses: Equatable {
        private(set) var opening: Set<String> = []
        private(set) var refused: [String: String] = [:]

        /// Takes a press on one entry's Open PDF, or on the Try again a refused
        /// press left, whose sentence it takes down. False where that PDF is
        /// already being opened, so a second press in that time opens nothing twice.
        mutating func press(_ id: String) -> Bool {
            guard !opening.contains(id) else { return false }
            opening.insert(id)
            refused[id] = nil
            return true
        }

        /// Which opening of the invoice this tracker belongs to. A press
        /// outlives the screen it was made on, so its answer names the
        /// opening it was pressed on, and an answer for an earlier opening
        /// changes nothing here. It is no part of what is held, so equality
        /// leaves it out.
        let openedAs = UUID()

        static func == (lhs: PDFPresses, rhs: PDFPresses) -> Bool {
            lhs.opening == rhs.opening && lhs.refused == rhs.refused
                && lhs.pressedBeforeTheReading == rhs.pressedBeforeTheReading
        }

        /// What the press came to: nil where the PDF opened, or the sentence said
        /// above Try again.
        mutating func finish(_ id: String, pressedOn: UUID, refusal: String?) {
            guard pressedOn == openedAs else { return }
            finish(id, refusal: refusal)
        }

        mutating func finish(_ id: String, refusal: String?) {
            opening.remove(id)
            if pressedBeforeTheReading.remove(id) != nil { return }
            refused[id] = refusal
        }

        /// The invoice was read again, and a kept PDF a press was refused over is
        /// verified again with it, so what stands at rest is newer than anything a
        /// press was told.
        ///
        /// A PRESS STILL OPENING goes on showing it is opening and keeps a second
        /// press out, but what it comes to was decided against the earlier reading,
        /// so its refusal is not said over this one.
        mutating func readAgain() {
            refused = [:]
            pressedBeforeTheReading = opening
        }

        private var pressedBeforeTheReading: Set<String> = []

        /// What stands under the entry now, given what stood there when the screen
        /// was read. A sentence at rest stands whatever was pressed, because there
        /// was no control to press.
        func line(for id: String, atRest: PDFLine?) -> PDFLine? {
            guard atRest == .openPDF else { return atRest }
            if opening.contains(id) { return .opening }
            if let sentence = refused[id] { return .couldNotOpen(sentence) }
            return .openPDF
        }
    }

    let entries: [Entry]
    /// What this invoice's history cannot say because it was never recorded, each
    /// one sentence, said beneath the entries rather than guessed at.
    let unrecorded: [String]

    static let creationNotRecorded = "The day this invoice was created was not recorded."
    /// Said of a send seen only in Gmail's Sent folder, on the invoice's own Sent row
    /// and on any message's row alike.
    static let foundInGmailsSentFolder = "found in Gmail's Sent folder"
    static let firstSendNotRecorded = "Who this invoice first went to was not recorded, and neither was any reminder or copy sent before Ovation began recording them."

    init(_ invoice: Invoice) {
        var found: [Sortable] = []

        if let created = invoice.createdOn {
            // FROM A BOOKING where any of its shoots carries one, which is the
            // shoot's own key rather than the invoice's, since `Shoot.bookingKey` is
            // that key's home (ovation#461).
            let fromBooking = invoice.shoots.contains { $0.bookingKey != nil }
            // A REDRAFT SAYS WHAT IT REPLACES before where its booking came from: its
            // shoots carry the cancelled invoice's booking keys, but the draft was made
            // by Cancel and redraft, not from the booking (ovation#47).
            let more: String?
            if let replaced = invoice.replaces {
                if case .deleted = replaced.closure {
                    more = "to replace a deleted draft"
                } else {
                    more = replaced.number.map { "to replace invoice \($0)" } ?? "to replace a canceled invoice"
                }
            } else {
                more = fromBooking ? "from a Downbeat booking" : nil
            }
            found.append(Sortable(day: created, rank: 0, id: "created", what: "Draft created",
                                  more: more))
        }

        let issuing = invoice.issuingMessage
        switch invoice.sentStatus {
        case .sent(let route, let at):
            let more: String?
            // ONLY A SEND OVATION MADE HAS A PDF TO KEEP: one found in the mailbox or
            // billed in QuickBooks went out from somewhere else.
            let pdf: KeptPDF?
            switch route {
            case .foundInTheMailbox: more = Self.foundInGmailsSentFolder; pdf = nil
            case .billedInQuickBooks: more = "billed in QuickBooks"; pdf = nil
            case .ovationSentIt:
                more = issuing.map { Self.goneTo($0) } ?? nil
                pdf = KeptPDF(issuing)
            }
            found.append(Sortable(day: .stamping(at), rank: 1, id: "sent", what: "Sent", more: more, pdf: pdf))
        case .attempting(let attempt):
            found.append(Sortable(day: .stamping(attempt.startedAt), rank: 1, id: "sent",
                                  what: "Send started", more: "Gmail has not said whether it went",
                                  pdf: KeptPDF(document: attempt.document)))
        // THE MAILBOX MATCH LOOKING IS NOT A SEND, and a draft has nothing to say.
        case .notSent, .couldNotDetermine:
            break
        }

        // EVERY REMINDER, COPY AND CORRECTION, each from its own record. The send
        // that issued the invoice is the `Sent` above, whose day is the sent state's.
        // Every kind is named with no default, so a new kind cannot be drawn as
        // another kind's entry.
        for message in invoice.orderedSentMessages {
            let what: String
            switch message.kind {
            case .invoice: continue
            case .reminder: what = "Reminder sent"
            case .copy: what = "Copy sent"
            case .correction: what = "Corrected invoice sent"
            }
            found.append(Sortable(day: message.sentOn, rank: 1, id: "message-\(message.id.uuidString)",
                                  what: what, more: Self.goneTo(message), pdf: KeptPDF(message),
                                  was: invoice.figuresHeld(before: message).map(Self.wasTold)))
        }

        // A SHARE CUT BECAUSE THE TOTAL FELL (ovation#96) is a release and, where some
        // of it still fits, the allocation `PaymentAllocator` wrote in its place in the
        // same write: same payment, same source, smaller, stamped with the very day the
        // other was released. The pair is one move, said once as the amount that left,
        // and the replacement adds no line of its own, or one payment would read as
        // recorded twice.
        var replacement: [UUID: PaymentAllocation] = [:]
        for released in invoice.allocations {
            guard let day = released.releasedOn, let payment = released.payment else { continue }
            let candidates = invoice.allocations.filter {
                $0.id != released.id && $0.payment?.id == payment.id && $0.allocatedOn == day
                    && $0.isHeldMoney == released.isHeldMoney && $0.amount < released.amount
            }
            // THE LARGEST, because a share cut twice at one moment leaves a chain of
            // shrinking replacements and each link replaces the one just above it.
            if let next = candidates.max(by: { $0.amount < $1.amount }) {
                replacement[released.id] = next
            }
        }
        let replacements = Set(replacement.values.map(\.id))

        var clearedPayments: Set<String> = []
        for allocation in invoice.allocations {
            let figure = "$" + PDFText.amount(allocation.amount)
            let key = allocation.id.uuidString
            if replacements.contains(allocation.id) {
                // Said by the release it replaces.
            } else if allocation.isHeldMoney {
                found.append(Sortable(day: allocation.allocatedOn, rank: 2, id: "held-\(key)",
                                      what: "Held money applied", more: figure))
            } else if let payment = allocation.payment {
                // ON THE DAY THE MONEY ARRIVED, which is the day the invoice's own
                // payment line says ("Paid 26 Sep by Zelle", PRD 51n), so the pane and
                // the line cannot name two different days for one payment.
                found.append(Sortable(day: payment.receivedOn, rank: 2, id: "payment-\(key)",
                                      what: "Payment recorded",
                                      more: figure + " by " + payment.method.inASentence,
                                      isPayment: true))
                // ONE CLEARED ENTRY PER CHECK, however many of its allocations are on
                // this invoice, because clearing belongs to the payment (PRD 5.15).
                let paymentKey = payment.id.uuidString
                if let cleared = payment.clearedOn, !clearedPayments.contains(paymentKey) {
                    clearedPayments.insert(paymentKey)
                    found.append(Sortable(day: cleared, rank: 3, id: "cleared-\(paymentKey)",
                                          what: "Cleared", more: nil))
                }
            }
            if let released = allocation.releasedOn {
                found.append(Self.release(of: allocation, on: released, in: invoice,
                                          replacedBy: replacement[allocation.id]))
            }
        }

        for refund in invoice.refunds {
            found.append(Sortable(day: refund.refundedOn, rank: 5, id: "refund-\(refund.id.uuidString)",
                                  what: "Refund recorded", more: "$" + PDFText.amount(refund.amount)))
        }

        switch invoice.closure {
        case .cancelled(let on, _):
            // THE DRAFT IS NAMED BY ITS NUMBER ONCE IT HAS ONE. Until review gives it
            // one there is no number to name, and a placeholder would read as one.
            let replacement = invoice.replacedBy.map { draft in
                draft.number.map { "replaced by invoice \($0)" } ?? "replaced by a new draft"
            }
            found.append(Sortable(day: on, rank: 6, id: "closed", what: "Canceled", more: replacement))
        case .deleted(let on, _):
            found.append(Sortable(day: on, rank: 6, id: "closed", what: "Deleted", more: nil))
        case nil:
            break
        }

        // IN A DECLARED ORDER, never whatever the store returned (L343): by day, then
        // by the order events of one day happen in, then by identity so two payments
        // on one day always come out the same way.
        entries = found
            .sorted { ($0.day.dayKey, $0.rank, $0.day.instant, $0.id)
                    < ($1.day.dayKey, $1.rank, $1.day.instant, $1.id) }
            .map { Entry(id: $0.id, when: BusinessCalendar.dayAndMonth($0.day) ?? "",
                         what: $0.what, more: $0.more, was: $0.was, isPayment: $0.isPayment, pdf: $0.pdf) }

        var missing: [String] = []
        if invoice.createdOn == nil { missing.append(Self.creationNotRecorded) }
        if invoice.sentStatus.wasSent, issuing == nil { missing.append(Self.firstSendNotRecorded) }
        unrecorded = missing
    }

    /// The line for one released allocation, saying where the money went.
    ///
    /// CUT BECAUSE THE TOTAL FELL, or a recorded payment taken off a draft that is
    /// still open, which only that pass does: the money moved to the client's held
    /// money. Released by the cancellation or deletion that closed the invoice, on
    /// that day: released, as before. Held money taken off whole is `Remove`, or the
    /// pass taking it all, and both put it back in the client's held money.
    private static func release(of allocation: PaymentAllocation, on day: BusinessDate,
                                in invoice: Invoice,
                                replacedBy next: PaymentAllocation?) -> Sortable {
        let id = "released-" + allocation.id.uuidString
        if let next {
            return Sortable(day: day, rank: 4, id: id, what: "Moved to held money",
                            more: "$" + PDFText.amount(allocation.amount - next.amount))
        }
        let figure = "$" + PDFText.amount(allocation.amount)
        if allocation.isHeldMoney {
            return Sortable(day: day, rank: 4, id: id, what: "Held money removed", more: figure)
        }
        if let closure = invoice.closure, closure.closedOn == day {
            return Sortable(day: day, rank: 4, id: id, what: "Payment released", more: figure)
        }
        return Sortable(day: day, rank: 4, id: id, what: "Moved to held money", more: figure)
    }

    /// "to a@b.example, c@d.example", then how the send is known where Gmail was not
    /// seen to accept it, or nil where neither has anything to say.
    private static func goneTo(_ message: SentMessage) -> String? {
        let to = message.recipients.isEmpty ? nil : "to " + message.recipients.joined(separator: ", ")
        let parts = [to, howKnown(message.establishedBy)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// "Was $555.26 total, nothing owed", or "Was $555.26 total, $136.10 owed": the
    /// total and what was still owed on the page a correction replaced, and none of
    /// its other figures. The owed figure is what says whether the correction asks
    /// the client for more money; the settled design leaves out tax and paid.
    static func wasTold(_ figures: SentFigures) -> String {
        let owed = figures.owed == .zero ? nothingOwed : "$" + PDFText.amount(figures.owed) + " owed"
        return "Was $" + PDFText.amount(figures.total) + " total, " + owed
    }

    static let nothingOwed = "nothing owed"

    /// Said of Dan's own answer It went out, about a send Gmail never answered.
    static let youSaidItWentOut = "you said it went out"

    /// What a message's row says of how its send is known. Every case is named with no
    /// default, so a new kind of evidence has to say something here. Nil, a message
    /// from before evidence was recorded, was one Gmail accepted.
    private static func howKnown(_ evidence: SendEvidence?) -> String? {
        switch evidence {
        case nil, .gmailAccepted?: return nil
        case .foundInTheMailbox?: return foundInGmailsSentFolder
        case .danSaidSo?: return youSaidItWentOut
        }
    }

    /// The payments in `after` that were not in `before`: what Record just wrote.
    ///
    /// BY IDENTITY, NEVER BY POSITION OR BY BEING LAST, because two payments on one
    /// day sort by identity and the new one is not necessarily at the end (L237).
    static func newlyRecorded(before: [Entry], after: [Entry]) -> Set<String> {
        let known = Set(before.map(\.id))
        return Set(after.filter { $0.isPayment && !known.contains($0.id) }.map(\.id))
    }

    private struct Sortable {
        let day: BusinessDate
        let rank: Int
        let id: String
        let what: String
        let more: String?
        var isPayment = false
        var pdf: KeptPDF? = nil
        var was: String? = nil
    }
}

extension InvoiceHistory.Entry {
    /// A read only copy of this entry's PDF once it verifies, or why it cannot be
    /// opened; nil for an entry that is not a message Ovation sent.
    ///
    /// VERIFIED FIRST, every time, so what opens is the exact page the client got:
    /// a file that went missing or changed since is named as that, never shown as
    /// the one that was sent.
    ///
    /// THE KEPT FILE ITSELF IS NEVER HANDED OUT. Whatever opens a PDF can save into
    /// it, and the kept one would then fail to verify for good, so the copy is
    /// written from the very bytes that were just verified, into a folder of its
    /// own.
    func openPDF(in documentsRoot: URL?,
                 copyingInto opened: URL = InvoiceHistory.openedCopies) -> InvoiceHistory.PDFOpening? {
        switch keptPDF(in: documentsRoot) {
        case nil: return nil
        case .notKept?: return .refused(InvoiceHistory.noPDFKept)
        case .refused(let sentence)?: return .refused(sentence)
        case .verified(let bytes)?:
            let copy = opened.appending(path: DocumentStore.hash(of: bytes) + ".pdf", directoryHint: .notDirectory)
            do {
                try FileManager.default.createDirectory(at: opened, withIntermediateDirectories: true)
                // Atomic, so an earlier read only copy is replaced rather than
                // written into.
                try bytes.write(to: copy, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
            } catch {
                return .refused(InvoiceHistory.couldNotCopy)
            }
            return .open(copy)
        }
    }

    /// What stands under this entry when the screen is read, or nil for an entry
    /// that is not a message Ovation sent: Open PDF only where the kept PDF
    /// verifies now, so the control is never drawn over a file a press would
    /// refuse. Nothing is copied here; only a press makes the copy.
    func pdfLine(in documentsRoot: URL?) -> InvoiceHistory.PDFLine? {
        switch keptPDF(in: documentsRoot) {
        case nil: return nil
        case .notKept?: return .notKept
        case .refused(let sentence)?: return .refused(sentence)
        case .verified?: return .openPDF
        }
    }

    /// A press on Open PDF: the kept PDF is verified again, because it can have
    /// changed since the screen was read, and a read only copy is handed to `open`.
    /// Nil where it opened, or the sentence that takes the control's place.
    @MainActor
    func openPDF(in documentsRoot: URL?, copyingInto opened: URL = InvoiceHistory.openedCopies,
                 handingTo open: (URL) async -> String?) async -> String? {
        switch openPDF(in: documentsRoot, copyingInto: opened) {
        case nil: return nil
        case .refused(let sentence)?: return sentence
        case .open(let copy)?: return await open(copy)
        }
    }

    /// What reading this entry's kept PDF found.
    private enum KeptRead {
        case notKept
        case refused(String)
        case verified(Data)
    }

    /// ONE READING FOR THE LINE AT REST AND FOR A PRESS, so the two cannot give
    /// different sentences for one file.
    private func keptPDF(in documentsRoot: URL?) -> KeptRead? {
        switch pdf {
        case nil: return nil
        case .notKept?: return .notKept
        case .kept(let reference)?:
            guard let documentsRoot else { return .refused(InvoiceHistory.noDocumentsFolder) }
            let found = DocumentStore(root: documentsRoot).verifiedBytes(reference)
            if let refusal = InvoiceHistory.refusal(for: found.verdict) { return .refused(refusal) }
            guard let bytes = found.bytes else { return .refused(InvoiceHistory.couldNotCopy) }
            return .verified(bytes)
        }
    }
}

extension InvoiceHistory {
    /// What each kept PDF came to when it was last read and hashed (ovation#949).
    ///
    /// AN INVOICE IS READ AGAIN AFTER EVERY WRITE, and verifying a kept PDF reads
    /// the whole file and hashes it. So the line a file came to is kept for as
    /// long as the file looks untouched: the fingerprint its record names, and the
    /// file's size, the instant it last changed and its number on the disk, which
    /// one look at its folder gives without opening it.
    ///
    /// ONLY THE LINE AT REST IS REMEMBERED, because that look cannot see a file
    /// rewritten to the same size with its date put back. A press reads and hashes
    /// the file every time, and what a refused press found is forgotten here, so
    /// the next reading of the invoice verifies that file again.
    @MainActor
    final class KeptPDFVerdicts {
        /// What a kept PDF looked like, from outside, when its line was read.
        private struct Look: Equatable {
            let fingerprint: String
            let size: Int
            let changed: Date
            let number: Int

            init?(at file: URL, fingerprint: String) {
                // Through a link, since that is the file a read would open.
                guard let found = try? FileManager.default
                    .attributesOfItem(atPath: file.resolvingSymlinksInPath().path),
                      let size = found[.size] as? Int,
                      let changed = found[.modificationDate] as? Date,
                      let number = found[.systemFileNumber] as? Int
                else { return nil }
                self.fingerprint = fingerprint
                self.size = size
                self.changed = changed
                self.number = number
            }
        }

        private var remembered: [String: (look: Look, line: PDFLine)] = [:]
        /// How many times a kept PDF was verified from the file itself for a line
        /// at rest, which is the work a remembered line saves.
        private(set) var verifications = 0

        /// What stands under one entry at rest: remembered where its kept PDF looks
        /// as it did when last verified, and verified now where it does not.
        func line(for entry: Entry, in documentsRoot: URL?) -> PDFLine? {
            guard case .kept(let reference)? = entry.pdf, let documentsRoot,
                  let file = DocumentStore(root: documentsRoot).url(for: reference),
                  let look = Look(at: file, fingerprint: reference.sha256)
            else {
                // Nothing there to look at, and so nothing to read and hash either.
                return entry.pdfLine(in: documentsRoot)
            }
            if let known = remembered[file.path], known.look == look { return known.line }
            verifications += 1
            let line = entry.pdfLine(in: documentsRoot)
            remembered[file.path] = line.map { (look, $0) }
            return line
        }

        /// The line under each send, by its entry's id, for one reading of the invoice.
        func lines(for history: InvoiceHistory, in documentsRoot: URL?) -> [String: PDFLine] {
            history.entries.reduce(into: [:]) { lines, entry in
                lines[entry.id] = line(for: entry, in: documentsRoot)
            }
        }

        /// A press on one entry's control: the kept PDF is read and hashed whatever
        /// is remembered of it. Nil where it opened, or the sentence to say.
        func press(_ entry: Entry, in documentsRoot: URL?,
                   copyingInto opened: URL = InvoiceHistory.openedCopies,
                   handingTo open: (URL) async -> String?) async -> String? {
            let refusal = await entry.openPDF(in: documentsRoot, copyingInto: opened, handingTo: open)
            if refusal != nil { forget(entry, in: documentsRoot) }
            return refusal
        }

        private func forget(_ entry: Entry, in documentsRoot: URL?) {
            guard case .kept(let reference)? = entry.pdf, let documentsRoot,
                  let file = DocumentStore(root: documentsRoot).url(for: reference) else { return }
            remembered[file.path] = nil
        }
    }
}
