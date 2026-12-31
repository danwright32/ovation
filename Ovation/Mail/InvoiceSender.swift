// ovation#42, PRD 5.10, 10c. Ovation's own send of one invoice.
//
// EVERYTHING ANSWERABLE IS ANSWERED FIRST, THEN ONE WRITE, THEN GMAIL, THEN ONE WRITE.
//
// First the refusals, all of them, before anything is written: the invoice still a
// draft, numbered, the review gate asked again AT THE PRESS rather than trusted from
// when the sheet opened (L567), somebody to send to, a message, and a request under
// Gmail's size limit. A refusal placed after the write would leave the in-flight state
// behind on every ordinary refusal, for a person to clear (L667).
//
// Then Gmail is made ready, which is where a browser can ask Dan to sign in, so no
// refusal above ever opens one (L667).
//
// Then the PDF is kept in the documents folder (ovation#949), so the page the client
// gets is one Ovation holds; a PDF that cannot be kept refuses here, before anything
// is written and before Gmail.
//
// Then the attempt is written, BEFORE the call. An invoice left `notSent` across the
// call let a timeout hand its number back, and the next review issued that number to an
// invoice a client may already hold (ovation#460).
//
// Then Gmail, and the answer is recorded BY ITS CLASS rather than by its cause (L35):
//
//   accepted            sent, observed, at the moment Gmail answered
//   Gmail said no       back to a draft: an answer came, and it was that nothing went,
//                       so the PDF is taken back once that is saved (`SendPDF`)
//   no answer at all    left attempting: the message may have gone, so it can neither
//                       be sent again nor have its number handed back without a person
//                       (Dan, 2026-09-21: he may clear it, never assert it)
import BackstageGoogle
import Foundation
import SwiftData

@ModelActor
actor InvoiceSender {

    /// How a reminder's or a copy's record is saved once Gmail accepted it.
    ///
    /// A SEAM SO THAT SAVE CAN BE MADE TO FAIL (ovation#608). An in-memory store never
    /// refuses a save, so without it the path that says a reminder went but could not
    /// be recorded had a tested sentence and had never once run (L1, L151). Nil, the
    /// store's own save, for every caller but a test.
    typealias RecordSave = @Sendable (ModelContext) throws -> Void

    /// Whether the invoice a reminder or copy is about is still in the store once
    /// Gmail has accepted it (ovation#70). A SEAM FOR THE SAME REASON `RecordSave` is
    /// one: a fetch that throws is a different outcome from an invoice that is gone,
    /// and it had never once run (L11, L1). Every caller but a test takes
    /// `findingRecordTarget`.
    typealias RecordFind = @Sendable (ModelContext, PersistentIdentifier) throws -> Bool
    static let findingRecordTarget: RecordFind = { context, id in
        try context.fetch(FetchDescriptor<Invoice>()).contains { $0.persistentModelID == id }
    }

    /// `beforeSavingAttempt` runs inside the attempt write, after the invoice was
    /// read and before it is saved, for a suite that holds two sends there.
    /// Nothing in the app passes it.
    func send(_ invoiceID: PersistentIdentifier, render: RenderedInvoice, message: String,
              settings: SendingSettings, footer: InvoiceFooter, launch: LaunchCutoff,
              approvedRecipients: [String], copying: [String], approvedCopied: [String],
              foundNotRecorded: @escaping SendFound,
              through route: SendingRoute, keepingIn documentsRoot: URL?,
              clock: @Sendable () -> Date,
              beforeSavingAttempt: (@Sendable () async -> Void)? = nil) async -> InvoiceSendOutcome {
        let underWay = try? modelContainer.reading { try Self.invoice(invoiceID, in: $0)?.id }
        if let underWay { await SendsUnderWay.shared.began(underWay) }
        let outcome = await sendOnce(invoiceID, render: render, message: message, settings: settings, footer: footer,
                                     launch: launch, approvedRecipients: approvedRecipients,
                                     copying: copying, approvedCopied: approvedCopied,
                                     foundNotRecorded: foundNotRecorded, through: route, keepingIn: documentsRoot,
                                     clock: clock, beforeSavingAttempt: beforeSavingAttempt)
        if let underWay { await SendsUnderWay.shared.ended(underWay) }
        return outcome
    }

    private func sendOnce(_ invoiceID: PersistentIdentifier, render: RenderedInvoice, message: String,
              settings: SendingSettings, footer: InvoiceFooter, launch: LaunchCutoff,
              approvedRecipients: [String], copying: [String], approvedCopied: [String],
              foundNotRecorded: @escaping SendFound,
              through route: SendingRoute, keepingIn documentsRoot: URL?,
              clock: @Sendable () -> Date,
              beforeSavingAttempt: (@Sendable () async -> Void)?) async -> InvoiceSendOutcome {
        let sender = route.sender
        return await modelContainer.readingAcrossAwaits { reading -> InvoiceSendOutcome in
            guard let invoice = try? Self.invoice(invoiceID, in: reading) else {
                return .refused("That invoice is no longer there, so nothing was sent.")
            }

            // 1. THE REFUSALS, every one before anything is written.
            if let underway = Self.alreadyUnderway(invoice.sentStatus) { return .refused(underway) }
            do {
                if let went = try await invoice.whyItCannotGo(in: reading, readOn: .stamping(clock()),
                                                              foundNotRecorded: foundNotRecorded) {
                    return .refused(went)
                }
            } catch {
                return .refused("Ovation could not read its invoices (\(error.localizedDescription)), so nothing was sent.")
            }
            guard let number = invoice.number else {
                return .refused("This invoice has no number yet, so nothing was sent.")
            }
            if let waiting = ReviewGate.refusal(for: invoice, footer: footer, launch: launch) {
                return .refused(waiting)
            }
            // Bound first rather than read as `invoice.client?.member`: that form trips a
            // compiler fault that depends on how files are batched (ovation#497).
            let client = invoice.client
            let recipients = settings.destination.recipients(forClient: client?.recipientsForInvoices ?? [])
            guard !recipients.isEmpty else {
                return .refused("This client has no address to send to, so nothing was sent.")
            }
            // WHO IT GOES TO IS WHO THE SHEET SHOWED (L64): a settings file or a client
            // address changed since the sheet opened would send somewhere never approved.
            guard recipients == approvedRecipients else {
                return .refused(InvoiceMail.recipientsChanged)
            }
            // AND THE TAX STATUS IS THE ONE THE PAGE WAS RENDERED UNDER (review of
            // ovation#600, L567). The attempt below records the status the invoice is
            // charged under now; a correction on the client's page since the sheet
            // opened would record a status the attached page does not show.
            guard render.chargedUnder == invoice.taxStatusCharged else {
                return .refused(InvoiceMail.taxStatusChanged)
            }
            guard Self.stillSays(render, of: invoice, footer: footer) else { return .refused(InvoiceMail.invoiceChanged) }
            guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .refused(InvoiceMail.emptyMessage)
            }
            guard let attachment = MailAttachment(filename: InvoiceMail.filename(number: number),
                                                  mimeType: "application/pdf", data: render.bytes),
                  let mail = OutgoingMail(to: recipients, cc: settings.destination.copied(copying),
                                          subject: InvoiceMail.subject(number: number,
                                                                       shoots: invoice.shootNamesInOrder),
                                          body: message, attachments: [attachment])
            else {
                return .refused("The message could not be put together, so nothing was sent.")
            }
            guard mail.cc == approvedCopied else { return .refused(InvoiceMail.recipientsChanged) }
            do {
                let size = try sender.measure(mail)
                guard size.fits else {
                    return .refused("The invoice is too large for Gmail to send (\(size.encodedBytes) bytes of \(size.limitBytes)), so nothing was sent.")
                }
            } catch {
                return .refused("The message could not be measured for sending, so nothing was sent: \(error.localizedDescription)")
            }
            guard let documentsRoot else { return .refused(InvoiceMail.noDocumentsFolder) }

            // GMAIL IS MADE READY after every refusal that needs no write and before anything
            // is written, because making it ready is where a browser can ask Dan to sign in,
            // and an ordinary refusal must never open one. Keeping the PDF is a write,
            // so a disk that refuses it is found only after this. A failure here sends nothing.
            if let unavailable = await route.ready() {
                return .refused(unavailable.sentence)
            }

            // 2. THE PDF IS KEPT, then the attempt is written, both before the call. Kept
            // first, so an attempt never stands for a send whose PDF could not be kept,
            // and kept at all, so the PDF the client gets is the one Ovation holds
            // whatever happens to the record after Gmail answers (ovation#949). The
            // attempt names it, so a send Gmail never answers still points at the page
            // the client may hold. What becomes of it on a refusal is `SendPDF`'s rule.
            var pdf: SendPDF
            switch SendPDF.keep(render.bytes, in: documentsRoot, namedIn: modelContainer) {
            case .failure(let notKept): return .refused(notKept.sentence)
            case .success(let made): pdf = made
            }
            let kept = pdf.reference
            // RECORDED THROUGH THE INVOICE, so the attempt also records the tax status
            // the render was taken under (ovation#482, PRD 51j1): what went out is what
            // it says, whatever the client's page later corrects.
            let attempt = SendAttempt(destination: recipients, copied: mail.cc,
                                      wasRedirected: settings.destination.isRedirected,
                                      renderSHA256: render.sha256,
                                      startedAt: clock(), document: kept)
            // UNDER THE GATE EVERY WRITER OF AN INVOICE'S ROWS TAKES, so two senders
            // cannot both read the invoice as a draft before either saves its attempt.
            // A refusal here takes the PDF back under it too (`SendPDF`). Released
            // before Gmail is called.
            let gate = MoneyWriteGates.gate(for: modelContainer)
            let held = await gate.lock()
            let refusedBeforeGmail: String?
            do {
                try pdf.keepAgain(holding: held)
                try await modelContainer.saveUndoingOnFailureAcrossAwaits { context in
                    guard let written = try Self.invoice(invoiceID, in: context) else { throw RecordNotWritten.removed }
                    if let underway = Self.alreadyUnderway(written.sentStatus) {
                        throw RecordNotWritten.underway(underway)
                    }
                    if let went = try await written.whyItCannotGo(in: context, readOn: .stamping(attempt.startedAt),
                                                                  foundNotRecorded: foundNotRecorded) {
                        throw RecordNotWritten.wentBefore(went)
                    }
                    guard Self.stillSays(render, of: written, footer: footer) else {
                        throw RecordNotWritten.wentBefore(InvoiceMail.invoiceChanged)
                    }
                    written.keepChargesOfTheSend(attempt, figures: render.figures, in: context)
                    written.recordSendState(.attempting(attempt))
                    written.itWas = attempt.wasRedirected ? nil : ItWas.said(in: message)?.phrase
                    if let beforeSavingAttempt { await beforeSavingAttempt() }
                    return {}
                }
                refusedBeforeGmail = nil
            } catch let notKept as SendPDF.NotKept {
                // Nothing names the file this send wrote earlier, so it goes as any
                // refusal's does.
                refusedBeforeGmail = pdf.refused(notKept.sentence, holding: held)
            } catch RecordNotWritten.removed {
                refusedBeforeGmail = pdf.refused("That invoice is no longer there, so nothing was sent.", holding: held)
            } catch RecordNotWritten.wentBefore(let sentence) {
                refusedBeforeGmail = pdf.refused(sentence, holding: held)
            } catch RecordNotWritten.underway(let sentence) {
                // Left: the send under way kept the same page, so its attempt can name this file.
                refusedBeforeGmail = sentence
            } catch {
                refusedBeforeGmail = pdf.refused("The send could not be recorded before it started, so nothing was sent: \(error.localizedDescription)", holding: held)
            }
            gate.unlock()
            if let refusedBeforeGmail { return .refused(refusedBeforeGmail) }

            // 3. GMAIL, and the answer by its class.
            let receipt: SentReceipt
            do {
                receipt = try await sender.send(mail)
            } catch let refusal as GmailSendError {
                return await backToDraft(invoiceID, from: attempt, saying: Self.sentence(for: refusal), pdf: pdf)
            } catch let refusal as MailSenderError {
                return await backToDraft(invoiceID, from: attempt,
                                         saying: "\(refusal.localizedDescription) Nothing was sent, and this is still a draft.",
                                         pdf: pdf)
            } catch {
                // NO ANSWER. Left attempting, deliberately: the message may have gone.
                return .couldNotTell("Gmail did not answer (\(error.localizedDescription)), so Ovation cannot tell whether it went. It will not be sent again until that is settled.")
            }

            let sentAt = clock()
            return await accepted(invoiceID, attempt, at: sentAt, to: recipients,
                                  recording: Self.message(.invoice, to: recipients, copied: mail.cc, at: sentAt,
                                                  subject: mail.subject,
                                                  receipt: receipt, kept: kept, figures: render.figures))
        }
    }

    private static func stillSays(_ render: RenderedInvoice, of invoice: Invoice, footer: InvoiceFooter) -> Bool {
        (try? InvoiceDocument(invoice: invoice, footer: footer)).map(ReviewSession.fingerprint) == render.fingerprint
    }

    /// The record of one message Gmail accepted, with the identifiers AS GMAIL
    /// REPORTED THEM (L127): a degraded one is nil, never the empty stand in the
    /// receipt carries, because a thread id of "" would be replied onto. It names the
    /// PDF kept before the call and the figures that page said.
    static func message(_ kind: SentMessageKind, to recipients: [String], copied: [String], at sentAt: Date,
                                subject: String, receipt: SentReceipt,
                                kept: DocumentReference, figures: SentFigures) -> SentMessage {
        let reported = reported(receipt)
        return SentMessage(kind: kind, recipients: recipients, copied: copied, sentAt: sentAt, subject: subject,
                           gmailThreadID: reported.thread, messageID: reported.messageID,
                           gmailMessageID: reported.gmailMessageID, document: kept, figures: figures)
    }

    /// The thread, Message-ID and Gmail's own id for the message Gmail reported,
    /// each nil where it was degraded or empty.
    static func reported(_ receipt: SentReceipt) -> (thread: String?, messageID: String?, gmailMessageID: String?) {
        let thread = receipt.threadId.trimmingCharacters(in: .whitespacesAndNewlines)
        let messageID = receipt.messageID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let gmailMessageID = receipt.gmailMessageID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (receipt.threadIdDegraded || thread.isEmpty ? nil : thread,
                receipt.messageIDDegraded || (messageID ?? "").isEmpty ? nil : messageID,
                (gmailMessageID ?? "").isEmpty ? nil : gmailMessageID)
    }

    static func threading(_ kind: InvoiceMailKind,
                          onto issuing: SentMessage?) -> (threadId: String, inReplyTo: String, references: String?)? {
        switch kind {
        case .reminder: break
        case .copy: return nil
        }
        guard let issuing,
              let thread = issuing.gmailThreadID, let parent = issuing.messageID else { return nil }
        return (thread, parent, MailThreading.references(parentReferences: nil, parentMessageID: parent))
    }

    func resend(_ invoiceID: PersistentIdentifier, as kind: InvoiceMailKind, render: RenderedInvoice,
                message: String, settings: SendingSettings, footer: InvoiceFooter,
                launch: LaunchCutoff,
                approvedRecipients: [String], copying: [String], approvedCopied: [String],
                kindHasPassed: Bool,
                through route: SendingRoute,
                keepingIn documentsRoot: URL?,
                clock: @Sendable () -> Date,
                savePending: RecordSave? = nil,
                saveRecord: RecordSave? = nil,
                findTarget: RecordFind = InvoiceSender.findingRecordTarget) async -> InvoiceSendOutcome {
        let sender = route.sender
        return await modelContainer.readingAcrossAwaits { reading -> InvoiceSendOutcome in
            guard let invoice = try? Self.invoice(invoiceID, in: reading) else {
                return .refused("That invoice is no longer there, so nothing was sent.")
            }
            if let refusal = kind.refusal(for: invoice) { return .refused(refusal) }
            guard let number = invoice.number else {
                return .refused("This invoice has no number, so nothing was sent.")
            }
            if let waiting = ReviewGate.refusal(for: invoice, footer: footer, launch: launch) {
                return .refused(waiting)
            }
            let client = invoice.client
            let recipients = settings.destination.recipients(forClient: client?.recipientsForInvoices ?? [])
            guard !recipients.isEmpty else {
                return .refused("This client has no address to send to, so nothing was sent.")
            }
            guard recipients == approvedRecipients else {
                return .refused(InvoiceMail.recipientsChanged)
            }
            // THE PAGE IS THE ONE THE INVOICE WAS CHARGED UNDER, the first send's rule
            // (ovation#600): a page drawn under another status is a different bill.
            guard render.chargedUnder == invoice.taxStatusCharged else {
                return .refused(InvoiceMail.taxStatusChanged)
            }
            guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .refused(InvoiceMail.emptyMessage)
            }
            // A REMINDER REPLIES ONTO THE MESSAGE OF THE VERSION THE CLIENT HOLDS, where
            // Ovation recorded it (ovation#596, ovation#1003); a copy starts its own thread.
            let thread = Self.threading(kind, onto: invoice.messageOfTheVersionHeld)
            guard let attachment = MailAttachment(filename: InvoiceMail.filename(number: number),
                                                  mimeType: "application/pdf", data: render.bytes),
                  let mail = OutgoingMail(to: recipients, cc: settings.destination.copied(copying),
                                          subject: kind.subject(number: number,
                                                                shoots: invoice.shootNamesInOrder,
                                                                onto: invoice.messageOfTheVersionHeld),
                                          body: message, attachments: [attachment],
                                          inReplyTo: thread?.inReplyTo, references: thread?.references,
                                          threadId: thread?.threadId)
            else {
                return .refused("The message could not be put together, so nothing was sent.")
            }
            guard mail.cc == approvedCopied else { return .refused(InvoiceMail.recipientsChanged) }
            do {
                let size = try sender.measure(mail)
                guard size.fits else {
                    return .refused("The invoice is too large for Gmail to send (\(size.encodedBytes) bytes of \(size.limitBytes)), so nothing was sent.")
                }
            } catch {
                return .refused("The message could not be measured for sending, so nothing was sent: \(error.localizedDescription)")
            }
            guard let documentsRoot else { return .refused(InvoiceMail.noDocumentsFolder) }
            if let unavailable = await route.ready() {
                return .refused(unavailable.sentence)
            }
            var pdf: SendPDF
            switch SendPDF.keep(render.bytes, in: documentsRoot, namedIn: modelContainer) {
            case .failure(let notKept): return .refused(notKept.sentence)
            case .success(let made): pdf = made
            }
            let kept = pdf.reference
            let begunAt = clock()
            // UNDER THE GATE EVERY WRITER OF AN INVOICE'S ROWS TAKES (ovation#70), and
            // never held across Gmail.
            let gate = MoneyWriteGates.gate(for: modelContainer)
            let rowID: UUID
            do {
                let held = await gate.lock()
                defer { gate.unlock() }
                do {
                    try pdf.keepAgain(holding: held)
                } catch {
                    let sentence = (error as? SendPDF.NotKept)?.sentence ?? InvoiceMail.notKept(error)
                    return .refused(pdf.refused(sentence, holding: held))
                }
                // A ROW THAT CANNOT BE WRITTEN REFUSES THE SEND, before Gmail: a send
                // that went with nothing naming its PDF is the defect this row ends.
                do {
                    rowID = try modelContainer.saveUndoingOnFailure(using: savePending) { context in
                        guard let written = try Self.invoice(invoiceID, in: context) else {
                            throw RecordNotWritten.removed
                        }
                        let row = SentMessage.awaitingGmail(SentMessageKind(kind), to: recipients,
                                                            copied: mail.cc, since: begunAt,
                                                            subject: mail.subject, threadAskedFor: thread?.threadId,
                                                            document: kept, figures: render.figures)
                        context.insert(row)
                        row.invoice = written
                        return { [id = row.id] in id }
                    }
                } catch RecordNotWritten.removed {
                    return .refused(pdf.refused("That invoice is no longer there, so nothing was sent.",
                                                holding: held))
                } catch {
                    return .refused(pdf.refused(InvoiceMail.notBegun(kind.noun, error.localizedDescription),
                                                holding: held))
                }
            }
            // GMAIL SAID NO, so nothing went: the row is removed, and the PDF taken
            // back once that is saved, unless another record names it (`SendPDF`).
            let receipt: SentReceipt
            do {
                receipt = try await sender.send(mail)
            } catch let refusal as GmailSendError {
                return await withdraw(rowID, pdf: pdf, saying: Self.resentSentence(for: refusal), using: saveRecord)
            } catch let refusal as MailSenderError {
                return await withdraw(rowID, pdf: pdf, saying: "\(refusal.localizedDescription) Nothing was sent.",
                                      using: saveRecord)
            } catch {
                // NO ANSWER: the row stays unconfirmed, naming the PDF, for the hourly
                // look in Gmail's Sent folder to settle.
                return .couldNotTell("Gmail did not answer (\(error.localizedDescription)), so Ovation cannot tell whether the \(kind.noun) went. Look in Gmail's Sent folder before sending it again.")
            }
            let sentAt = clock()
            await gate.lock()
            defer { gate.unlock() }
            func isLookedFor() -> Bool {
                kindHasPassed
                    && (try? modelContainer.reading { try SendsWaitingOnGmail.looksFor(resend: rowID, in: $0) }) == true
            }
            // TWO OUTCOMES, NEVER ONE (L11): a read that failed says it failed and why,
            // and only a read that worked and found nothing says the invoice is gone.
            // The network call above is long enough for a QuickBooks import revert or a
            // test invoice delete to have removed the invoice and its rows.
            do {
                try modelContainer.saveUndoingOnFailure(using: saveRecord) { context in
                    let stillThere: Bool
                    do {
                        stillThere = try findTarget(context, invoiceID)
                    } catch {
                        throw RecordNotWritten.unreadable(error)
                    }
                    guard stillThere, try Self.invoice(invoiceID, in: context) != nil,
                          let row = try SentMessages.row(rowID, in: context) else {
                        throw RecordNotWritten.removed
                    }
                    let reported = Self.reported(receipt)
                    row.confirm(at: sentAt, gmailThreadID: reported.thread, messageID: reported.messageID,
                                gmailMessageID: reported.gmailMessageID, by: nil)
                    return {}
                }
            } catch RecordNotWritten.unreadable(let error) {
                return .sent(at: sentAt, to: recipients, copied: mail.cc,
                             notRecorded: InvoiceMail.notRecordedYet(
                                kind.noun, "Ovation could not read the invoice back: \(error.localizedDescription)",
                                isLookedFor: isLookedFor()))
            } catch RecordNotWritten.removed {
                return .sent(at: sentAt, to: recipients, copied: mail.cc,
                             notRecorded: InvoiceMail.notRecorded(kind.noun, "the invoice was removed while it was going"))
            } catch {
                return .sent(at: sentAt, to: recipients, copied: mail.cc,
                             notRecorded: InvoiceMail.notRecordedYet(kind.noun, error.localizedDescription,
                                                                     isLookedFor: isLookedFor()))
            }
            return .sent(at: sentAt, to: recipients, copied: mail.cc)
        }
    }

    /// Gmail refused a reminder or a copy: its row is removed and, once that is
    /// saved, its PDF taken back. Where the removal cannot be saved the row stays
    /// unconfirmed, naming the PDF, which is kept: no search removes it.
    private func withdraw(_ rowID: UUID, pdf: SendPDF, saying sentence: String,
                          using save: RecordSave?) async -> InvoiceSendOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        let held = await gate.lock()
        defer { gate.unlock() }
        let removal = pdf.refused(sentence, holding: held, onceSaved: {
            try modelContainer.saveUndoingOnFailure(using: save) { context in
                if let row = try SentMessages.row(rowID, in: context) { context.delete(row) }
                return {}
            }
        })
        switch removal {
        case .success(let said): return .refused(said)
        case .failure: return .refused(sentence + SendPDF.leftBehind)
        }
    }

    /// Gmail's refusals of a reminder or a copy, which say nothing about a draft: the
    /// invoice is sent and stays sent.
    private static func resentSentence(for refusal: GmailSendError) -> String {
        switch refusal {
        case .authExpired:
            return "Gmail access has expired, so connect Gmail again. Nothing was sent."
        case .tooLarge(let encoded, let limit):
            return "The invoice is too large for Gmail to send (\(encoded) bytes of \(limit)). Nothing was sent."
        case .api(let detail):
            return "Gmail refused it: \(detail). Nothing was sent."
        }
    }

    private func accepted(_ invoiceID: PersistentIdentifier, _ attempt: SendAttempt, at sentAt: Date, to recipients: [String],
                          recording message: SentMessage) async -> InvoiceSendOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }
        do {
            try modelContainer.saveUndoingOnFailure { context in
                guard let invoice = try Self.invoice(invoiceID, in: context) else { throw RecordNotWritten.removed }
                if let id = message.gmailMessageID,
                   let recorded = try SentMessages.everyRow(in: context).first(where: { $0.gmailMessageID == id }) {
                    recorded.fillWhatIsMissing(from: message)
                    return {}
                }
                let answer = invoice.answer(clearing: attempt)
                switch invoice.sentStatus {
                case .sent:
                    let mayBeRecorded = answer.map { $0.foundAt != nil } ?? invoice.holdsAFoundSend(begunAt: attempt.startedAt)
                    if message.gmailMessageID == nil, mayBeRecorded { return {} }
                case .notSent, .couldNotDetermine:
                    if let answer {
                        try invoice.settleAsSent(answer, by: .ovationSentIt, at: sentAt, now: sentAt, in: context)
                    } else {
                        invoice.recordSendState(.sent(route: .ovationSentIt, at: sentAt))
                    }
                case .attempting:
                    invoice.recordSendState(.sent(route: .ovationSentIt, at: sentAt))
                    invoice.dropChargesOfTheSend(in: context)
                }
                context.insert(message)
                message.invoice = invoice
                return {}
            }
            return .sent(at: sentAt, to: recipients, copied: attempt.copied)
        } catch {
            return Self.answerNotRecorded(error)
        }
    }

    private func backToDraft(_ invoiceID: PersistentIdentifier, from refused: SendAttempt, saying sentence: String,
                             pdf: SendPDF) async -> InvoiceSendOutcome {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        let held = await gate.lock()
        defer { gate.unlock() }
        switch pdf.refused(sentence, holding: held, onceSaved: {
            try modelContainer.saveUndoingOnFailure { context in
                guard let invoice = try Self.invoice(invoiceID, in: context) else { throw RecordNotWritten.removed }
                if invoice.sentStatus == .attempting(refused) {
                    invoice.recordSendState(.notSent)
                    invoice.dropChargesOfTheSend(in: context)
                }
                return {}
            }
        }) {
        case .success(let said): return .refused(said)
        case .failure(let error): return Self.answerNotRecorded(error)
        }
    }

    private static func answerNotRecorded(_ error: any Error) -> InvoiceSendOutcome {
        .couldNotTell("Gmail answered, and Ovation could not record the answer: \(error.localizedDescription). It will not be sent again until that is settled.")
    }

    /// Why a first send cannot start from this state, or nil from a draft.
    private static func alreadyUnderway(_ status: SentStatus) -> String? {
        switch status {
        case .notSent: return nil
        case .sent: return "This invoice has already been sent, so it was not sent again."
        case .attempting, .couldNotDetermine:
            return "A send for this invoice has not settled, so it was not sent again."
        }
    }

    /// FETCHED AND MATCHED, NEVER SUBSCRIPTED: the row may be gone since it was read.
    private static func invoice(_ id: PersistentIdentifier, in context: ModelContext) throws -> Invoice? {
        try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id }
    }

    private static func sentence(for refusal: GmailSendError) -> String {
        switch refusal {
        case .authExpired:
            return "Gmail access has expired, so connect Gmail again. Nothing was sent, and this is still a draft."
        case .tooLarge(let encoded, let limit):
            return "The invoice is too large for Gmail to send (\(encoded) bytes of \(limit)). Nothing was sent, and this is still a draft."
        case .api(let detail):
            return "Gmail refused it: \(detail). Nothing was sent, and this is still a draft."
        }
    }
}

/// Gmail for one send, in two steps. Building it opens nothing, so the sender can
/// measure the message while the refusals are asked; `ready` is the step that may open
/// a browser, and the send calls it only once every refusal has been answered.
struct SendingRoute: Sendable {
    let sender: any MailSender
    /// Nil once Gmail is ready to send, or why it cannot be.
    let ready: @Sendable @MainActor () async -> SenderUnavailable?
}

/// How one press of Send ended. Three answers, because they need three different things
/// from Dan (L11): nothing, nothing but a retry, and a decision only he can make.
enum InvoiceSendOutcome: Equatable, Sendable {
    /// It went. `notRecorded` says why the history does not show it, now or for good,
    /// where a message went and its record could not be saved (ovation#596).
    case sent(at: Date, to: [String], copied: [String], notRecorded: String? = nil)
    /// Nothing was sent, and the invoice is still a draft.
    case refused(String)
    /// It may have gone. The invoice is left attempting.
    case couldNotTell(String)
}

/// ovation#548. The two ways a SENT invoice goes out again: `Remind` beside Record a
/// payment, and `Send a copy` beside Paid in full (the design record's `footFor`).
///
/// NOT A THIRD CASE BESIDE THE FIRST SEND, deliberately. The first send issues the
/// invoice and writes its sent state; these write nothing, so a review carrying no
/// kind is the first send and one carrying a kind never touches that state.
enum InvoiceMailKind: Equatable, Hashable, Sendable, CaseIterable {
    case reminder
    case copy

    var lookedForAs: SentMatchKind {
        switch self {
        case .reminder: return .reminder
        case .copy: return .copy
        }
    }

    /// The design record's own word for the foot.
    var footWord: String {
        switch self {
        case .reminder: return "Remind"
        case .copy: return "Send a copy"
        }
    }

    /// What it is called inside a sentence.
    var noun: String {
        switch self {
        case .reminder: return "reminder"
        case .copy: return "copy"
        }
    }

    func subject(number: Int64, shoots: [String], onto issuing: SentMessage?) -> String {
        switch self {
        case .reminder:
            if let sent = issuing?.subject, !sent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return SentSubject.reply(to: sent)
            }
            return SentSubject.reminder(InvoiceMail.subject(number: number, shoots: shoots))
        case .copy:
            return SentSubject.copy(InvoiceMail.subject(number: number, shoots: shoots))
        }
    }

    /// What the sheet says once Gmail accepted. It names no invoice number, which the
    /// first send's line does ("recorded against invoice N"), because a reminder
    /// issues nothing; it is recorded in the invoice's history instead (ovation#596).
    func sentLine(time: String, to recipients: [String], copied: [String]) -> String {
        let heading = self == .reminder ? "Reminder" : "Copy"
        return "\(heading) sent at \(time) \(InvoiceMail.whoItWentTo(recipients, copied: copied))."
    }

    /// What the sheet's outcome is headed once Gmail accepted.
    var sentHeading: String {
        switch self {
        case .reminder: return "Reminder sent"
        case .copy: return "Copy sent"
        }
    }

    static let reminderPaidInFull = "This invoice is paid in full, so there is nothing to remind anyone about. Nothing was sent."
    /// Owing nothing is not being paid in full: a comp and a total below zero owe nothing too.
    static let reminderOwesNothing = "Nothing is owed on this invoice, so there is nothing to remind anyone about. Nothing was sent."

    /// Why this invoice cannot be sent again as this kind, or nil when it can.
    ///
    /// ASKED AT OPENING AND AGAIN AT THE PRESS (L567): the invoice can be paid or
    /// cancelled between the two.
    ///
    /// CANCELLED AND DELETED ARE TWO CAUSES, SO TWO SENTENCES (ovation#601, L11). How
    /// it closed is asked before whether it was sent, because a deleted invoice was a
    /// draft and would otherwise be refused as never sent; a cancelled one was sent, so
    /// the order changes nothing for it.
    func refusal(for invoice: Invoice) -> String? {
        switch invoice.closure {
        case .cancelled: return "This invoice was canceled, so no \(noun) was sent."
        case .deleted: return "This invoice was deleted, so no \(noun) was sent."
        case nil: break
        }
        guard invoice.sentStatus.wasSent else {
            return "This invoice has not been sent, so there is no \(noun) to send. Nothing was sent."
        }
        // An invoice with no price owes an amount nobody knows, which is not
        // nothing; its page refuses to be drawn.
        if self == .reminder, case .priced(let due) = invoice.amountDue, due <= .zero {
            return invoice.isPaidInFull ? Self.reminderPaidInFull : Self.reminderOwesNothing
        }
        return nil
    }
}

/// The message's own words and names, in one place, so the sheet shows what the send uses.
enum InvoiceMail {
    /// "Invoice 1123, Autumn Evensong", the design record's subject (review-send.html).
    static func subject(number: Int64, shoots: [String]) -> String {
        SentSubject.invoice(number, shoots: shoots)
    }

    static func filename(number: Int64) -> String { SentFolderMatch.attachmentName(for: number) }

    /// Said when the send would go to anyone other than who the review sheet showed.
    static let recipientsChanged = "Who this would go to changed after it was opened, so nothing was sent. Close it and review it again."

    /// Said when the client's sales tax status changed after the page was rendered, so
    /// the attached page no longer says what the invoice would record (ovation#600).
    static let taxStatusChanged = "This client's sales tax status changed after this was opened, so nothing was sent. Close it and review it again."

    static let invoiceChanged = "This invoice changed after this was opened, so nothing was sent. Close it and review it again."

    static func shootAlreadyWent(_ shoot: String, on invoice: Int64?, found: FoundSend,
                                 readOn today: BusinessDate) -> String {
        let day = BusinessCalendar.dayInASentence(found.at, readOn: today).map { " on \($0)" } ?? ""
        let whatHoldsIt = found.couldBe.isEmpty ? "Ovation could not record that send and tries again every hour."
            : WhichSend.open(invoice.map { "invoice \($0)" } ?? "that invoice")
        return "This draft's shoot \(shoot) was billed on \(invoice.map { "invoice \($0)" } ?? "another invoice"), which "
            + "Gmail's Sent folder shows went out\(day), so this draft can't be sent yet. " + whatHoldsIt
    }

    static func whoItWentTo(_ recipients: [String], copied: [String]) -> String {
        [("to", recipients), ("copied to", copied)].filter { !$0.1.isEmpty }
            .map { "\($0) \($1.joined(separator: ", "))" }.joined(separator: ", ")
    }

    static func sentLine(time: String, to recipients: [String], copied: [String], number: Int64) -> String {
        "Sent at \(time) \(whoItWentTo(recipients, copied: copied)), and recorded against invoice \(String(number))."
    }

    static let cannotLookYet = "Ovation cannot look for it in Gmail's Sent folder yet. Check Gmail's Sent folder yourself."

    static func notRecordedYet(_ noun: String, _ reason: String, isLookedFor: Bool) -> String {
        "Ovation could not add this \(noun) to the invoice's history yet (\(reason)). "
            + (isLookedFor ? "It will add it if its hourly look in Gmail's Sent folder finds it." : cannotLookYet)
    }

    /// Said beneath a message that went when there is nothing left to record it
    /// against, so the history's silence about it is explained rather than believed.
    static func notRecorded(_ noun: String, _ reason: String) -> String {
        "Ovation could not add this \(noun) to the invoice's history (\(reason)), so the history will not show it."
    }

    /// Said when the record a reminder or a copy writes before Gmail is asked could
    /// not be saved, so nothing went (ovation#1150).
    static func notBegun(_ noun: String, _ reason: String) -> String {
        "Ovation could not record that this \(noun) was going (\(reason)), so nothing was sent."
    }

    /// The design record's one sentence for an empty message (Dan, 2026-09-09).
    static let emptyMessage = "The message is empty. Nothing is sent without one."

    /// What the sheet says in the signature's place, and why Send is greyed, when the
    /// signature Gmail holds could not be had (PRD 52k). It names only what failed,
    /// because the Try again drawn beside it is the remedy.
    static let signatureDidNotLoad = "Your signature didn't load from Gmail."

    static func signatureIsDamaged(_ octalEscape: String) -> String {
        "Your signature in Gmail is damaged: it shows \(octalEscape) where a character should be. "
            + "Write it again in Gmail's settings."
    }

    /// Why Send is greyed while the signature is being asked of Gmail (PRD 52j).
    static let waitingOnSignature = "Waiting on your signature."

    /// What the sheet says under the signature's bars once Gmail has been asked
    /// for long enough that still bars could be a stall, or nil before that
    /// (PRD 52j). It counts, as the sending sentence does, so it is seen to move.
    static func stillLoadingSignature(seconds: Int) -> String? {
        seconds >= 2 ? "Still loading your signature, \(seconds)s" : nil
    }

    /// Said where this run has no documents folder, a disposable launch, so the PDF
    /// the client would get could not be kept (ovation#949).
    static let noDocumentsFolder = "This copy of Ovation has nowhere to keep the PDF it sends, so nothing was sent."

    /// Said where the PDF could not be written into the documents folder, before
    /// Gmail was asked, so nothing went (ovation#949). The reason is the store's own.
    static func notKept(_ error: Error) -> String {
        let reason: String
        switch error {
        case DocumentStoreError.couldNotWrite(_, let why): reason = why
        case DocumentStoreError.pathRefused(let path): reason = "the place it would go, \(path), is outside the documents folder"
        case DocumentStoreError.rootUnavailable(let path): reason = "the documents folder at \(path) is not there"
        default: reason = error.localizedDescription
        }
        return "Ovation could not keep a copy of this PDF (\(reason)), so nothing was sent."
    }
}

/// Why the record of a send was not written, where that is not the save failing.
private enum RecordNotWritten: LocalizedError {
    /// The invoice could not be read back.
    case unreadable(Error)
    /// The invoice is no longer in the store.
    case removed
    /// Another send of the invoice started first; the sentence says which state it left.
    case underway(String)
    case wentBefore(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let error): return error.localizedDescription
        case .removed: return "the invoice was removed while it was going"
        case .underway(let sentence), .wentBefore(let sentence): return sentence
        }
    }
}
