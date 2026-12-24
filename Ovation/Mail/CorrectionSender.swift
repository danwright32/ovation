// ovation#952, PRD 11g and 11h. Sending the correction to a sent invoice, and
// settling a send Ovation never heard the answer to.
//
// THE INVOICE'S OWN SENT STATE IS NEVER TOUCHED. The first version reached the
// client and stays what was issued; what moves is the correction's own send state,
// on the correction.
//
// EVERY REFUSAL FIRST, THEN ONE WRITE, THEN GMAIL, THEN ONE WRITE, the first send's
// shape with one difference: the last write is also the apply. Everything that
// could refuse the apply is asked by `CorrectionGate` before the attempt is
// written, so once Gmail accepts, only the store failing can stop the correction
// becoming the invoice, and that is finished at the next launch.
//
//   accepted            the message and the apply in ONE save. Where that save
//                       fails, the acceptance is saved alone and the launch applies
//                       it; where that fails too it is left attempting, for Dan.
//   Gmail said no       the correction goes back to not sent, as it was, and its
//                       PDF is taken back once that is saved (`SendPDF`)
//   no answer at all    left attempting: the client may hold it, so it is neither
//                       changed nor sent again until Dan says which
//
// THE MONEY WRITE GATE IS TAKEN FOR EACH WRITE AND NEVER HELD ACROSS GMAIL. The
// apply moves money, so it runs under the gate every writer of money takes.
import BackstageGoogle
import Foundation
import SwiftData

/// Why one of Dan's two answers about an unsettled correction did nothing.
enum CorrectionSettleRefusal: Error, Equatable {
    case noSuchInvoice
    case noCorrectionWaiting
    /// The correction's send was never begun, so there is nothing to settle.
    case sendNotBegun
    /// Gmail accepted the correction, so it cannot be put back to unsent.
    case alreadyAccepted
    /// The send is unsettled and nothing says who it went to or which PDF went, so
    /// there is nothing to record a sent correction from.
    case nothingKeptOfTheSend

    var sentence: String {
        switch self {
        case .noSuchInvoice:
            return "That invoice is no longer in the store, so nothing was changed."
        case .noCorrectionWaiting:
            return CorrectionRefusal.noCorrectionWaiting.sentence
        case .sendNotBegun:
            return "This correction has not been sent, so there is nothing to settle. Nothing was changed."
        case .alreadyAccepted:
            return "Gmail accepted this correction, so it went out and is not put back to unsent. "
                + "Nothing was changed."
        case .nothingKeptOfTheSend:
            return "Ovation kept no record of who this correction was sent to or the PDF that went, so it "
                + "cannot count it as sent. Nothing was changed. Say It did not go out, then send it again."
        }
    }
}

@ModelActor
actor CorrectionSender {

    /// What stands in for the store's own save of the write before the call or the
    /// write after Gmail's answer, so that either can be made to fail, which an in
    /// memory store never does. Nil, the store's own save, for every caller but a test.
    typealias SettleSave = @Sendable (ModelContext) throws -> Void

    /// Sends the correction waiting on one invoice.
    ///
    /// - Parameters:
    ///   - render: the corrected page the review sheet showed, which is attached.
    ///   - approved: what the correction charged when the sheet opened. A correction
    ///     charging anything else by the press is refused, as is a page whose
    ///     figures the money on the invoice no longer gives, so what Dan reviewed
    ///     is what goes and what is applied.
    ///   - correctedOn: the day printed under the page's title. A press on a later
    ///     day is refused, because the invoice would record another day than the
    ///     page says.
    func send(_ invoiceID: PersistentIdentifier, render: RenderedInvoice, charging approved: InvoiceCharges,
              correctedOn: BusinessDate,
              message: String, settings: SendingSettings, footer: InvoiceFooter, launch: LaunchCutoff,
              approvedRecipients: [String], through route: SendingRoute, keepingIn documentsRoot: URL?,
              clock: @Sendable () -> Date,
              saveBegun: SettleSave? = nil,
              saveSettled: SettleSave? = nil) async -> InvoiceSendOutcome {
        let sender = route.sender
        let asking = Asked(invoiceID: invoiceID, render: render, approved: approved,
                           correctedOn: correctedOn, message: message,
                           settings: settings, footer: footer, launch: launch,
                           approvedRecipients: approvedRecipients, documentsRoot: documentsRoot)

        // 1. THE REFUSALS, every one before anything is written and before Gmail is
        // made ready, which is where a browser can ask Dan to sign in.
        let asked = modelContainer.reading { prepare(asking, sender: sender, now: clock(), in: $0) }
        if case .failure(let refusal) = asked {
            return .refused(refusal.sentence)
        }
        if let unavailable = await route.ready() {
            return .refused(unavailable.sentence)
        }

        // 2. ASKED AGAIN UNDER THE GATE, then the PDF is kept and the attempt written
        // with the figures the page said, all before the call.
        let gate = MoneyWriteGates.gate(for: modelContainer)
        let held = await gate.lock()
        let began = begin(asking, sender: sender, now: clock(), save: saveBegun, holding: held)
        gate.unlock()
        let begun: Begun
        switch began {
        case .failure(let refusal): return .refused(refusal.sentence)
        case .success(let made): begun = made
        }

        // 3. GMAIL, and the answer by its class.
        let receipt: SentReceipt
        do {
            receipt = try await sender.send(begun.mail)
        } catch let refusal as GmailSendError {
            return await backToUnsent(invoiceID, saying: Self.sentence(for: refusal), pdf: begun.pdf)
        } catch let refusal as MailSenderError {
            return await backToUnsent(invoiceID, saying: "\(refusal.localizedDescription) " + Self.stillWaiting,
                                      pdf: begun.pdf)
        } catch {
            // NO ANSWER. Left attempting, deliberately: the correction may have gone.
            return .couldNotTell("Gmail did not answer (\(error.localizedDescription)), so Ovation cannot tell "
                + "whether the correction went. Look in Gmail's Sent folder, then say which on the invoice.")
        }

        // 4. THE ACCEPTANCE AND THE APPLY, in one save.
        let sentAt = clock()
        await gate.lock()
        defer { gate.unlock() }
        return settle(invoiceID, begun: begun, receipt: receipt, sentAt: sentAt, save: saveSettled)
    }

    // MARK: Dan's two answers (PRD 11h)

    /// It did not go out: the correction goes back to not sent, to be changed or
    /// sent again. The invoice stays sent, as the client has it. A second press
    /// finds it already back and changes nothing.
    func itDidNotGoOut(_ invoiceID: PersistentIdentifier) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try modelContainer.saveUndoingOnFailure { context in
            guard let invoice = invoice(invoiceID, in: context) else { throw CorrectionSettleRefusal.noSuchInvoice }
            guard let correction = invoice.correction else { throw CorrectionSettleRefusal.noCorrectionWaiting }
            switch correction.sentStatus {
            case .notSent: return {}
            case .sent: throw CorrectionSettleRefusal.alreadyAccepted
            case .attempting, .couldNotDetermine: break
            }
            // THE SEND HE CLEARED IS KEPT WITH THE ANSWER (ovation#955): going back
            // to not sent drops the attempt, and with it the only record naming its
            // PDF, which the client may hold if he is wrong.
            if let attempt = correction.sendAttempt {
                UnsentAnswer.record(.correction, clearing: attempt, on: invoice, in: context)
            }
            correction.recordSendState(.notSent)
            return {}
        }
    }

    /// It went out: the correction is recorded as sent ON DAN'S WORD, never as a
    /// send Ovation saw, and applied, in one save.
    ///
    /// THE MESSAGE IS THE ATTEMPT'S: who it was addressed to, the PDF kept before
    /// the call, the figures that page said and the moment the attempt began, since
    /// nothing observed when it arrived.
    ///
    /// A second press, after the first one applied it, changes nothing.
    func itWentOut(_ invoiceID: PersistentIdentifier, now: Date,
                   save: SettleSave? = nil) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try modelContainer.saveUndoingOnFailure(using: save) { context in
            guard let invoice = invoice(invoiceID, in: context) else { throw CorrectionSettleRefusal.noSuchInvoice }
            guard let correction = invoice.correction else {
                if invoice.correctedOn != nil { return {} }
                throw CorrectionSettleRefusal.noCorrectionWaiting
            }
            switch correction.sentStatus {
            case .notSent:
                throw CorrectionSettleRefusal.sendNotBegun
            case .sent:
                // Gmail's acceptance is already recorded; only its apply is left.
                for accepted in invoice.orderedSentMessages where accepted.kind == .correction {
                    try CorrectionApply.apply(accepted, to: invoice, at: now, in: context)
                }
            case .attempting, .couldNotDetermine:
                // The attempt outlives the status it began under: a look for the send
                // that could not reach Gmail leaves only a time in the status.
                guard let attempt = correction.sendAttempt else {
                    throw CorrectionSettleRefusal.nothingKeptOfTheSend
                }
                let said = Self.message(of: attempt, on: invoice, sentAt: attempt.startedAt, by: .danSaidSo,
                                        gmailMessageID: nil, in: context)
                try CorrectionApply.apply(said, to: invoice, at: now, in: context)
            }
            return {}
        }
    }

    /// The message a send Ovation never heard the answer to is recorded as, once
    /// something establishes that it went, inserted on `invoice`.
    ///
    /// THE MESSAGE IS THE ATTEMPT'S: who it was addressed to, the PDF kept before
    /// the call and the figures that page said, since Gmail's answer, which would
    /// have carried the rest, never arrived. THE DAY IS THE PAGE'S, the day the
    /// attempt began, whatever moment `sentAt` is.
    private static func message(of attempt: SendAttempt, on invoice: Invoice, sentAt: Date,
                                by evidence: SendEvidence, gmailMessageID: String?,
                                in context: ModelContext) -> SentMessage {
        let correction = invoice.correction
        let made = SentMessage(
            kind: .correction, recipients: attempt.destination, sentAt: sentAt,
            subject: invoice.number.map {
                InvoiceMail.correctedSubject(number: $0, shoots: correction?.charges.shoots.map(\.name) ?? [])
            },
            gmailThreadID: nil, messageID: nil, gmailMessageID: gmailMessageID,
            document: attempt.document, figures: correction?.figuresSent)
        made.establishedBy = evidence
        made.sentOn = .stamping(attempt.startedAt)
        context.insert(made)
        made.invoice = invoice
        return made
    }

    // MARK: found in Gmail's Sent folder (ovation#1002)

    /// What settling a correction found in Gmail's Sent folder came to.
    enum FoundOutcome: Equatable, Sendable {
        /// Recorded as found and its charges put on the invoice.
        case applied
        /// Recorded as found; its charges could not be put on the invoice, for the
        /// reason given, and the launch's pass or opening the invoice tries again.
        case foundNotApplied(String)
        /// Nothing was written: the correction is gone or applied, Dan has answered
        /// for it, or the send found is not the attempt that was searched for.
        case nothingToSettle
    }

    /// Settles a correction whose send Ovation never heard the answer to, once its
    /// own search found it in Gmail's Sent folder at `foundAt`.
    ///
    /// RECORDED AS FOUND, NEVER AS DAN'S ANSWER OR AS GMAIL ACCEPTING IT, and
    /// applied in the same save, so the second find, a launch or a press of It went
    /// out each find either all of it or none.
    ///
    /// ONLY THE ATTEMPT THAT WAS SEARCHED FOR. The correction must still be waiting
    /// on that same attempt, unanswered, and the message must have gone after it
    /// began: one Dan answered for in the meantime keeps his answer, and one sent
    /// again since is another send.
    ///
    /// WHERE THE APPLY CANNOT BE SAVED, WHAT WAS FOUND IS SAVED ALONE, as Gmail's
    /// acceptance is: the correction is then recorded as sent and its charges are
    /// put on by the launch or by opening the invoice.
    ///
    /// GMAIL'S ID FOR THE MESSAGE FOUND IS KEPT ON ITS ROW (ovation#1165), and a
    /// message a row already holds is that row's send, never this correction
    /// (`RecordedGmailIDs`), asked again here under the gate.
    func settleFoundInTheMailbox(_ invoiceID: PersistentIdentifier, attempt searched: SendAttempt,
                                 foundAt: Date, gmailMessageID: String?, now: Date,
                                 save: SettleSave? = nil) async throws -> FoundOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        /// What was found, written onto whatever the store holds now, or nil where
        /// nothing waits to be settled by it.
        func recordFound(in context: ModelContext) throws -> (Invoice, SentMessage)? {
            guard let invoice = invoice(invoiceID, in: context), let correction = invoice.correction else {
                return nil
            }
            switch correction.sentStatus {
            case .attempting, .couldNotDetermine: break
            case .notSent, .sent: return nil
            }
            guard let attempt = correction.sendAttempt, attempt == searched,
                  SentFolderMatch.window(from: attempt.startedAt).contains(foundAt),
                  let number = invoice.number,
                  !(try context.fetch(FetchDescriptor<Invoice>()).numbersSharedByOpenInvoices.contains(number)),
                  !(try SentMessages.recordedGmailIDs(in: context).isRecorded(gmailMessageID)) else {
                return nil
            }
            let found = Self.message(of: attempt, on: invoice, sentAt: foundAt, by: .foundInTheMailbox,
                                     gmailMessageID: gmailMessageID, in: context)
            correction.recordSendState(.sent(route: .foundInTheMailbox, at: foundAt))
            return (invoice, found)
        }

        let whyNotApplied: String
        do {
            return try modelContainer.saveUndoingOnFailure(using: save) { context -> () -> FoundOutcome in
                guard let (invoice, found) = try recordFound(in: context) else { return { .nothingToSettle } }
                try CorrectionApply.apply(found, to: invoice, at: now, in: context)
                return { .applied }
            }
        } catch {
            whyNotApplied = Self.sentence(for: error)
        }
        return try modelContainer.saveUndoingOnFailure(using: save) { context -> () -> FoundOutcome in
            guard try recordFound(in: context) != nil else { return { .nothingToSettle } }
            return { .foundNotApplied(whyNotApplied) }
        }
    }

    // MARK: the launch

    /// What one launch's pass over accepted corrections did.
    struct Finished: Equatable, Sendable {
        /// One correction that could not be applied.
        struct Failure: Equatable, Sendable {
            /// "invoice 1042", as a sentence names it.
            let invoice: String
            let reason: String
        }

        var applied = 0
        var failed: [Failure] = []
        /// Accepted corrections recorded with no invoice to put them on. Counted,
        /// never passed over: a pass that left one behind did not apply every
        /// accepted correction.
        var withNoInvoice = 0
    }

    /// Puts every correction Gmail accepted onto its invoice, where the save that
    /// should have done so failed or the app did not survive to make it.
    ///
    /// ONE SAVE EACH, so one that cannot be applied does not hold back the rest.
    func applyAccepted(at now: Date, save: SettleSave? = nil) async throws -> Finished {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        var finished = Finished()
        let waiting = try modelContainer.reading { context in
            try SentMessages.confirmed(in: context)
                .filter { $0.kind == .correction && $0.appliedAt == nil }
                .map(\.id)
        }
        for id in waiting {
            // Only the apply and its save count as a correction that could not be
            // applied; a read that fails before them fails the pass.
            var named: String?
            do {
                let outcome = try modelContainer.saveUndoingOnFailure(using: save) { context -> () -> ApplyOutcome in
                    // One gone since it was listed has nothing left to apply.
                    guard let message = try SentMessages.confirmed(id, in: context) else { return { .gone } }
                    guard let invoice = message.invoice else { return { .noInvoice } }
                    named = invoice.number.map { "invoice \($0)" } ?? "an invoice with no number"
                    try CorrectionApply.apply(message, to: invoice, at: now, in: context)
                    return { .applied }
                }
                switch outcome {
                case .gone: continue
                case .noInvoice: finished.withNoInvoice += 1
                case .applied: finished.applied += 1
                }
            } catch {
                guard let named else { throw error }
                finished.failed.append(.init(invoice: named, reason: Self.sentence(for: error)))
            }
        }
        return finished
    }

    private enum ApplyOutcome { case gone, noInvoice, applied }

    /// Puts on the charges of the corrections Gmail accepted on one invoice, as
    /// opening it and Try again do (ovation#1018, PRD 11m).
    ///
    /// SAFE TO RUN TWICE AT ONCE: it runs under the money write gate, and
    /// `CorrectionApply` reads `appliedAt` in the context it writes, so a second
    /// run, a press or the launch's pass, finds nothing left and saves nothing.
    /// Nothing left to apply is answered as applied, since the invoice is then
    /// drawn as sent.
    func applyAccepted(on invoiceID: PersistentIdentifier, at now: Date,
                       save: SettleSave? = nil) async -> AcceptedApplyOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        do {
            try modelContainer.saveUndoingOnFailure(using: save) { context in
                guard let invoice = invoice(invoiceID, in: context) else { return {} }
                for accepted in invoice.orderedSentMessages where accepted.kind == .correction && accepted.appliedAt == nil {
                    try CorrectionApply.apply(accepted, to: invoice, at: now, in: context)
                }
                return {}
            }
            return .applied
        } catch {
            return .failed(AcceptedApplyFailure(error), at: now)
        }
    }

    // MARK: the steps

    private struct Asked {
        let invoiceID: PersistentIdentifier
        let render: RenderedInvoice
        let approved: InvoiceCharges
        let correctedOn: BusinessDate
        let message: String
        let settings: SendingSettings
        let footer: InvoiceFooter
        let launch: LaunchCutoff
        let approvedRecipients: [String]
        let documentsRoot: URL?
    }

    private struct Prepared {
        let correction: InvoiceCorrection
        let recipients: [String]
        let mail: OutgoingMail
        let documentsRoot: URL
    }

    private struct Begun {
        let recipients: [String]
        let mail: OutgoingMail
        let pdf: SendPDF
        let figures: SentFigures
        /// When the attempt was written, on the day the page says it was corrected.
        let startedAt: Date
    }

    private struct Refused: Error {
        let sentence: String
        init(_ sentence: String) { self.sentence = sentence }
    }

    /// Everything that can refuse the send, answered from the store as `context`
    /// holds it, writing nothing.
    private func prepare(_ asked: Asked, sender: any MailSender, now: Date,
                         in context: ModelContext) -> Result<Prepared, Refused> {
        guard let invoice = invoice(asked.invoiceID, in: context) else {
            return .failure(Refused("That invoice is no longer there, so nothing was sent."))
        }
        let types: [UUID: ServiceType]
        do {
            types = Dictionary(try context.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        } catch {
            return .failure(Refused("Ovation could not read its service types (\(error.localizedDescription)), "
                + "so nothing was sent."))
        }
        if let waiting = CorrectionGate.refusal(for: invoice, footer: asked.footer, launch: asked.launch,
                                                now: now, serviceTypes: types) {
            return .failure(Refused(waiting))
        }
        guard let correction = invoice.correction, let number = invoice.number,
              let settlement = CorrectionSettlement(of: invoice) else {
            return .failure(Refused(CorrectionRefusal.noCorrectionWaiting.sentence))
        }
        // Bound first rather than read as `invoice.client?.member` (ovation#497).
        let client = invoice.client
        let recipients = asked.settings.destination.recipients(forClient: client?.recipientsForInvoices ?? [])
        guard !recipients.isEmpty else {
            return .failure(Refused("This client has no address to send to, so nothing was sent."))
        }
        // WHO IT GOES TO IS WHO THE SHEET SHOWED.
        guard recipients == asked.approvedRecipients else {
            return .failure(Refused(InvoiceMail.recipientsChanged))
        }
        // WHAT GOES IS WHAT THE SHEET SHOWED, AND WHAT IS APPLIED IS WHAT GOES. The
        // page was drawn when the sheet opened; a change to the correction since, or
        // to the money on the invoice, would apply figures the page does not say.
        guard correction.charges == asked.approved, asked.render.figures == settlement.figures,
              asked.render.chargedUnder == settlement.charges.taxStatus else {
            return .failure(Refused(InvoiceMail.correctionChanged))
        }
        guard BusinessDate.stamping(now).dayKey == asked.correctedOn.dayKey else {
            return .failure(Refused(InvoiceMail.correctionDayChanged))
        }
        guard !asked.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(Refused(InvoiceMail.emptyMessage))
        }
        guard let attachment = MailAttachment(filename: InvoiceMail.filename(number: number),
                                              mimeType: "application/pdf", data: asked.render.bytes),
              let mail = OutgoingMail(
                to: recipients,
                subject: InvoiceMail.correctedSubject(number: number,
                                                      shoots: settlement.charges.shoots.map(\.name)),
                body: asked.message, attachments: [attachment])
        else {
            return .failure(Refused("The message could not be put together, so nothing was sent."))
        }
        do {
            let size = try sender.measure(mail)
            guard size.fits else {
                return .failure(Refused("The invoice is too large for Gmail to send "
                    + "(\(size.encodedBytes) bytes of \(size.limitBytes)), so nothing was sent."))
            }
        } catch {
            return .failure(Refused("The message could not be measured for sending, so nothing was sent: "
                + error.localizedDescription))
        }
        guard let documentsRoot = asked.documentsRoot else {
            return .failure(Refused(InvoiceMail.noDocumentsFolder))
        }
        return .success(Prepared(correction: correction, recipients: recipients, mail: mail,
                                 documentsRoot: documentsRoot))
    }

    /// The write before the call: the PDF kept, then the attempt and the figures
    /// its page said. Its caller holds the gate.
    ///
    /// ONE MOMENT IS BOTH ASKED ABOUT AND WRITTEN: the day the press is checked
    /// against the page's is the day the attempt says it began.
    private func begin(_ asked: Asked, sender: any MailSender, now: Date,
                       save: SettleSave?, holding held: MoneyWriteGate.Held) -> Result<Begun, Refused> {
        let prepared: Prepared
        switch modelContainer.reading({ prepare(asked, sender: sender, now: now, in: $0) }) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let made): prepared = made
        }
        let pdf: SendPDF
        switch SendPDF.keep(asked.render.bytes, in: prepared.documentsRoot, namedIn: modelContainer) {
        case .failure(let notKept): return .failure(Refused(notKept.sentence))
        case .success(let made): pdf = made
        }
        let attempt = SendAttempt(destination: prepared.recipients,
                                  wasRedirected: asked.settings.destination.isRedirected,
                                  renderSHA256: asked.render.sha256, startedAt: now, document: pdf.reference)
        do {
            try modelContainer.saveUndoingOnFailure(using: save) { context in
                // ASKED AGAIN IN THE CONTEXT THE ATTEMPT IS WRITTEN INTO, so what is
                // written is what was just answered.
                switch prepare(asked, sender: sender, now: now, in: context) {
                case .failure(let refusal): throw refusal
                case .success(let writing):
                    writing.correction.recordSendBegan(attempt, carrying: asked.render.figures)
                }
                return {}
            }
        } catch {
            // THE PDF GOES WITH THE ATTEMPT THAT WAS TO NAME IT. The file is kept
            // first so that no saved attempt ever names a PDF that is not on disk,
            // which leaves this one failure holding a file nothing names.
            let said = (error as? Refused)?.sentence
                ?? "The send could not be recorded before it started, so nothing was sent: \(error.localizedDescription)"
            return .failure(Refused(pdf.refused(said, holding: held)))
        }
        return .success(Begun(recipients: prepared.recipients, mail: prepared.mail, pdf: pdf,
                              figures: asked.render.figures, startedAt: now))
    }

    /// Gmail said no, so nothing went: the correction is not sent, as it was, and the
    /// PDF its attempt named is taken back once that is saved (`SendPDF`).
    private func backToUnsent(_ invoiceID: PersistentIdentifier, saying sentence: String,
                              pdf: SendPDF) async -> InvoiceSendOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        let held = await gate.lock()
        defer { gate.unlock() }
        let notSent = pdf.refused(sentence, holding: held, onceSaved: {
            try modelContainer.saveUndoingOnFailure { context in
                invoice(invoiceID, in: context)?.correction?.recordSendState(.notSent)
                return {}
            }
        })
        switch notSent {
        case .success(let said): return .refused(said)
        case .failure(let error):
            return .couldNotTell("\(sentence) Ovation could not record that (\(error.localizedDescription)), "
                + "so the invoice still says it may have gone out. Answer It did not go out there.")
        }
    }

    private static func alreadyRecorded(_ begun: Begun, as gmailMessageID: String?, on invoice: Invoice,
                                        in context: ModelContext) throws -> SentMessage? {
        if let gmailMessageID,
           let same = try SentMessages.everyRow(in: context).first(where: { $0.gmailMessageID == gmailMessageID }) {
            return same
        }
        return invoice.everySentMessageRow.first {
            $0.kind == .correction && $0.document == begun.pdf.reference
                && SentFolderMatch.window(from: begun.startedAt).contains($0.sentAt)
                && (gmailMessageID == nil || $0.gmailMessageID == nil)
        }
    }

    /// Gmail accepted it. Its caller holds the gate.
    ///
    /// EACH TRY IS ITS OWN UNDOING SAVE, dropped where it fails. The apply deletes
    /// the correction, so an acceptance saved afterwards beside a failed apply would
    /// take the correction with it and leave nothing to apply.
    private func settle(_ invoiceID: PersistentIdentifier, begun: Begun, receipt: SentReceipt, sentAt: Date,
                        save: SettleSave?) -> InvoiceSendOutcome {
        func recordAcceptance(in context: ModelContext) throws -> (Invoice, SentMessage)? {
            guard let invoice = invoice(invoiceID, in: context) else { return nil }
            let accepted = InvoiceSender.message(.correction, to: begun.recipients, at: sentAt,
                                                 subject: begun.mail.subject, receipt: receipt,
                                                 kept: begun.pdf.reference, figures: begun.figures)
            if let recorded = try Self.alreadyRecorded(begun, as: accepted.gmailMessageID, on: invoice, in: context) {
                recorded.fillWhatIsMissing(from: accepted)
                return (invoice, recorded)
            }
            guard let correction = invoice.correction else { return nil }
            accepted.establishedBy = .gmailAccepted
            accepted.sentOn = .stamping(begun.startedAt)
            context.insert(accepted)
            accepted.invoice = invoice
            correction.recordSendState(.sent(route: .ovationSentIt, at: sentAt))
            return (invoice, accepted)
        }
        let removed = InvoiceMail.notRecorded("correction", "the invoice or its correction was removed while it was going")

        let whyNotApplied: String
        do {
            try modelContainer.saveUndoingOnFailure(using: save) { context in
                guard let (invoice, accepted) = try recordAcceptance(in: context) else { throw AcceptanceGone() }
                try CorrectionApply.apply(accepted, to: invoice, at: sentAt, in: context)
                return {}
            }
            return .sent(at: sentAt, to: begun.recipients)
        } catch is AcceptanceGone {
            return .sent(at: sentAt, to: begun.recipients, notRecorded: removed)
        } catch {
            whyNotApplied = Self.sentence(for: error)
        }
        // THE ACCEPTANCE ALONE, so what Gmail said is not lost with the apply that
        // failed. The correction stays, recorded as sent, and the launch applies it.
        do {
            try modelContainer.saveUndoingOnFailure(using: save) { context in
                guard try recordAcceptance(in: context) != nil else { throw AcceptanceGone() }
                return {}
            }
            return .sent(at: sentAt, to: begun.recipients, notRecorded: InvoiceMail.correctionNotApplied(whyNotApplied))
        } catch is AcceptanceGone {
            return .sent(at: sentAt, to: begun.recipients, notRecorded: removed)
        } catch {
            return .couldNotTell("Gmail accepted the correction, and Ovation could not record that "
                + "(\(error.localizedDescription)). Answer It went out on the invoice to count it.")
        }
    }

    /// The invoice or its correction was removed while the correction was going.
    private struct AcceptanceGone: Error {}

    // FETCHED AND MATCHED, NEVER SUBSCRIPTED: a subscript on a removed row traps.
    private func invoice(_ id: PersistentIdentifier, in context: ModelContext) -> Invoice? {
        try? context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id }
    }

    /// Why a correction was not recorded or applied, in the refusing rule's own
    /// sentence where a rule refused it.
    static func sentence(for error: any Error) -> String {
        switch error {
        case let refusal as CorrectionSettleRefusal: return refusal.sentence
        case let refusal as CorrectedWriteRefusal: return refusal.sentence
        case let refusal as CorrectionRefusal: return refusal.sentence
        default: return "Ovation's store would not save it (\(error.localizedDescription))."
        }
    }

    private static let stillWaiting = "Nothing was sent, and the correction is still waiting to be sent."

    private static func sentence(for refusal: GmailSendError) -> String {
        switch refusal {
        case .authExpired:
            return "Gmail access has expired, so connect Gmail again. " + stillWaiting
        case .tooLarge(let encoded, let limit):
            return "The invoice is too large for Gmail to send (\(encoded) bytes of \(limit)). " + stillWaiting
        case .api(let detail):
            return "Gmail refused it: \(detail). " + stillWaiting
        }
    }
}

extension InvoiceMail {
    /// "Corrected invoice 1123, Autumn Evensong" (PRD 11g): the first send's subject
    /// with the correction said in front, in a thread of its own.
    static func correctedSubject(number: Int64, shoots: [String]) -> String {
        SentSubject.corrected(number, shoots: shoots)
    }

    /// Said when the correction, or the money on its invoice, changed after the
    /// review sheet drew its page.
    static let correctionChanged = "This correction, or the money on its invoice, changed after this was "
        + "opened, so nothing was sent. Close it and review it again."

    /// Said when Send is pressed on a later day than the one printed on the page.
    static let correctionDayChanged = "The day changed after this was opened, and the page says the day it "
        + "was corrected, so nothing was sent. Close it and review it again."

    /// Said beneath a correction that went where its charges could not be put on
    /// the invoice in the same save.
    static func correctionNotApplied(_ reason: String) -> String {
        "It went, and Ovation could not yet put its charges on the invoice. \(reason) "
            + "Ovation finishes that the next time it opens."
    }

    /// What the sheet says once Gmail accepted a correction. It claims the send and
    /// nothing about the invoice, since the line beneath it says where the charges
    /// could not be put on the invoice yet.
    static func correctionSentLine(time: String, to recipients: [String], number: Int64) -> String {
        "Corrected invoice \(String(number)) sent at \(time) to \(recipients.joined(separator: ", "))."
    }

    /// The message a correction's sheet starts from, which Dan edits in place. Built
    /// from the corrected page's own wording of the figures, so the message and the
    /// attachment cannot state two different ones.
    ///
    /// - Parameters:
    ///   - replacing: the day the version the client holds went out, as written, or
    ///     nil where Ovation does not know it.
    ///   - total: what the corrected invoice comes to.
    ///   - amountDue: the page's own figure: what is still owed, or the total where
    ///     it is paid in full.
    ///   - dueLine: the page's own line beside it, "by June 3, 2026" or
    ///     "paid May 25, 2026", or empty where the page draws none.
    ///   - alreadyPaid: whether money already on the invoice counts toward it.
    ///   - comesToNothing: whether the corrected invoice comes to $0.00. With no
    ///     money counted toward it, nothing is due, so the message gives no due
    ///     date.
    ///   - held: the payment beyond the corrected total, which is held for the
    ///     client, or nil where there is none.
    ///   - creditBack: where the corrected charges no longer hold the whole referral
    ///     credit and hours go back to the client's bank, the hours the credit is
    ///     now, nil where none of it stays, and the hours going back, each as a
    ///     figure (ovation#1019). Nil where no hours go back.
    static func correctionMessage(replacing: String?, total: String, amountDue: String, dueLine: String,
                                  paidInFull: Bool, alreadyPaid: Bool, comesToNothing: Bool, held: String?,
                                  creditBack: (now: String?, back: String)? = nil,
                                  shoots: [String], signedBy: String?) -> String {
        let named = shoots.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let what = named.isEmpty ? "A corrected invoice" : "A corrected invoice for " + named.joined(separator: " and ")
        let replaces = replacing.map { "It replaces the one sent on \($0)." } ?? "It replaces the one you have."
        let figure: String
        if paidInFull {
            figure = "It now comes to \(total) and was \(dueLine)."
        } else if alreadyPaid {
            figure = "It now comes to \(total), and \(amountDue) is still outstanding, due \(dueLine)."
        } else if comesToNothing {
            // The page draws no due date here either (PRD 11t).
            figure = "It now comes to \(total), so nothing is due."
        } else {
            figure = "It now comes to \(total) and is due \(dueLine)."
        }
        let kept = held.map { " The \($0) paid beyond that is being held for you." } ?? ""
        let credit = creditBack.map { credit in
            credit.now.map { " The referral credit on it is now \($0) hours, and the other \(credit.back) hours "
                + "are back in your referral balance." }
                ?? " The referral credit no longer applies to it, and its \(credit.back) hours are back in "
                + "your referral balance."
        } ?? ""
        return "Hello,\n\n\(what) is attached. \(replaces) \(figure)\(kept)\(credit)\n\nThank you"
            + (signedBy?.split(separator: " ").first.map { ",\n\($0)" } ?? "")
    }
}

/// Why the charges of a correction Gmail accepted could not be put on its invoice,
/// read once from what the save threw (ovation#1018, PRD 11m), so Dan can tell
/// whether pressing Try again can help.
///
/// ONLY WHAT WAS MEASURED IS NAMED. A save on a full disk was measured throwing
/// SQLite's error 13 (looked for under any error wrapping it too); a store made read only after it
/// opened still saved, and one locked by another connection waited rather than
/// failing. So anything else is said as the store not being written, never guessed at.
enum AcceptedApplyFailure: Equatable, Sendable {
    case noRoomOnDisk
    /// One of Ovation's own rules refused the apply, which pressing again cannot change.
    case refusedByARule
    case storeNotWritten

    init(_ error: any Error) {
        switch error {
        case is CorrectionSettleRefusal, is CorrectedWriteRefusal, is CorrectionRefusal:
            self = .refusedByARule
            return
        default:
            break
        }
        var next: NSError? = error as NSError
        while let reading = next {
            if reading.domain == "NSSQLiteErrorDomain" && reading.code == Self.sqliteFull
                || reading.userInfo["NSSQLiteErrorDomain"] as? Int == Self.sqliteFull {
                self = .noRoomOnDisk
                return
            }
            next = reading.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self = .storeNotWritten
    }

    private static let sqliteFull = 13

    /// What follows "Ovation could not put its charges on the invoice:".
    var why: String {
        switch self {
        case .noRoomOnDisk: return "there was no room left on the disk"
        case .refusedByARule: return "Ovation's own checks refused them"
        case .storeNotWritten: return "the store could not be written"
        }
    }
}

/// What one try at putting an accepted correction's charges on came to.
enum AcceptedApplyOutcome: Equatable, Sendable {
    case applied
    case failed(AcceptedApplyFailure, at: Date)
}

/// Where the invoice on screen is with putting an accepted correction's charges on.
enum AcceptedApplyState: Equatable {
    case trying
    case failed(AcceptedApplyFailure, at: Date)
}

extension ProblemKind {
    /// A correction Gmail accepted could not be put on its invoice at launch.
    static let acceptedCorrectionNotApplied = ProblemKind("corrections.accepted-not-applied")
    /// The launch pass failed before it could read which accepted corrections are
    /// still to be put on their invoices, so it says nothing about any of them.
    static let acceptedCorrectionsNotChecked = ProblemKind("corrections.accepted-not-checked")
}

/// The launch's one call into finishing the corrections Gmail accepted and the
/// last run did not get onto their invoices (ovation#952).
///
/// AWAITED BEFORE ANY SCREEN HAS THE STORE, and before held money is placed, so no
/// screen draws an invoice between its correction going and being applied, and the
/// money a lower total gives back is the client's before anything places it.
///
/// ONE THAT CANNOT BE APPLIED IS SAID IN THE PROBLEMS LIST, and the next launch
/// whose pass leaves none resolves it.
@MainActor
enum AcceptedCorrections {

    static func couldNotApply(_ failed: [CorrectionSender.Finished.Failure]) -> String {
        let names = failed.map(\.invoice)
        let which = names.isEmpty ? "an invoice" : names.joined(separator: " and ")
        return "A correction to \(which) went out, and Ovation could not put its charges on the invoice. "
            + "Ovation will try again next launch."
    }

    /// What is said of accepted corrections recorded with no invoice. Trying again
    /// cannot help these, so the sentence does not promise it.
    static func recordedWithNoInvoice(_ count: Int) -> String {
        count == 1
            ? "A correction that went out is recorded with no invoice, so Ovation cannot put its charges "
                + "anywhere. Nothing on screen can repair that."
            : "\(count) corrections that went out are recorded with no invoice, so Ovation cannot put their "
                + "charges anywhere. Nothing on screen can repair that."
    }

    /// Everything one pass left unapplied, as the problems list says it, or nil
    /// where it left nothing.
    static func leftUnapplied(_ finished: CorrectionSender.Finished) -> String? {
        var said: [String] = []
        if !finished.failed.isEmpty { said.append(couldNotApply(finished.failed)) }
        if finished.withNoInvoice > 0 { said.append(recordedWithNoInvoice(finished.withNoInvoice)) }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    /// What is said when the pass failed before it could read which corrections are
    /// still to be put on: nothing is known about any of them, so none is named.
    static func couldNotCheck(reason: String) -> String {
        "Ovation could not check at launch whether a correction that went out still needs its charges put on "
            + "its invoice (\(reason)). It will check again at the next launch."
    }

    /// One pass with its work supplied, which is how the suite makes one fail.
    ///
    /// A PASS THAT THREW IS NOT A CORRECTION THAT FAILED: it is raised under its own
    /// kind, anything an earlier pass said stays as it was, and the next pass that
    /// returns has read them all, so it clears the could not check problem whatever
    /// it found. One already open takes the new reason quietly, so a notice Dan has
    /// read stays read and still says why the latest launch could not check.
    static func apply(pass: () async throws -> CorrectionSender.Finished,
                      problems: ProblemsStore, now: Date) async {
        let id = Problem.identity(kind: .acceptedCorrectionNotApplied, subject: nil)
        let unchecked = Problem.identity(kind: .acceptedCorrectionsNotChecked, subject: nil)
        do {
            let finished = try await pass()
            if problems.open.contains(where: { $0.id == unchecked }) {
                _ = problems.resolve(unchecked, because: "a later launch could check the corrections that went out",
                                     now: now)
            }
            if let left = leftUnapplied(finished) {
                _ = problems.raise(kind: .acceptedCorrectionNotApplied, subject: nil, sentence: left, now: now,
                                   ifOpenAndRead: .showAgain)
                return
            }
            if problems.open.contains(where: { $0.id == id }) {
                _ = problems.resolve(id, because: "a later launch applied every accepted correction", now: now)
            }
        } catch {
            _ = problems.raise(kind: .acceptedCorrectionsNotChecked, subject: nil,
                               sentence: couldNotCheck(reason: error.localizedDescription), now: now,
                               ifOpenAndRead: .updateQuietly)
        }
    }

    /// Over the store that has just opened.
    static func apply(over container: ModelContainer, problems: ProblemsStore, now: Date) async {
        await apply(pass: { try await CorrectionSender(modelContainer: container).applyAccepted(at: now) },
                    problems: problems, now: now)
    }

    /// One invoice's, as opening it and Try again do (ovation#1018). One that
    /// succeeds resolves the problem a launch raised once the store holds no
    /// accepted correction left unapplied, so the list does not go on saying it.
    static func apply(_ invoice: PersistentIdentifier, over container: ModelContainer,
                      problems: ProblemsStore, now: Date,
                      save: CorrectionSender.SettleSave? = nil) async -> AcceptedApplyOutcome {
        let outcome = await CorrectionSender(modelContainer: container)
            .applyAccepted(on: invoice, at: now, save: save)
        guard outcome == .applied else { return outcome }
        let id = Problem.identity(kind: .acceptedCorrectionNotApplied, subject: nil)
        guard problems.open.contains(where: { $0.id == id }) else { return outcome }
        // A read that fails leaves the problem standing: it cannot be said that none is left.
        let left = try? container.reading { context in
            try SentMessages.confirmed(in: context)
                .contains { $0.kind == .correction && $0.appliedAt == nil }
        }
        if left == false {
            _ = problems.resolve(id, because: "every accepted correction's charges were put on its invoice", now: now)
        }
        return outcome
    }
}
