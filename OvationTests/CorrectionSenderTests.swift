import BackstageGoogle
import Foundation
import SwiftData
import Testing

/// ovation#952. Sending a correction: every refusal first, the attempt and its
/// figures written before Gmail, and the acceptance and the apply in one save.
///
/// GMAIL IS A STAND IN in every case, recording what it was handed, so nothing in
/// this suite can reach a real mailbox.
@MainActor
struct CorrectionSenderTests {

    private typealias FakeGmail = InvoiceSenderTests.FakeGmail
    typealias Readiness = InvoiceSenderTests.Readiness

    static let later = CorrectionWorld.now.addingTimeInterval(4)
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)
    static let recipients = ["booker@client.example"]
    private static let bookkeeper = ["bookkeeper@client.example"]

    /// A save that fails its first `failures` calls, which an in memory store
    /// never does by itself. It also records, for every context it is handed,
    /// whether that context would save by itself.
    private final class FailingSave: @unchecked Sendable {
        struct Failed: Error {}
        private var left: Int
        private(set) var autosaveSeen: [Bool] = []
        init(failures: Int) { left = failures }
        var save: CorrectionSender.SettleSave {
            { context in
                self.autosaveSeen.append(context.autosaveEnabled)
                if self.left > 0 {
                    self.left -= 1
                    throw Failed()
                }
                try context.save()
            }
        }
    }

    /// What the review sheet would hold for the correction as the store has it: a
    /// stand in page carrying the settlement's own figures, and what it charged.
    static func reviewed(_ invoice: Invoice, in world: CorrectionWorld)
    throws -> (render: RenderedInvoice, charges: InvoiceCharges) {
        let read = try world.reread(invoice)
        let settlement = try #require(CorrectionSettlement(of: read))
        let bytes = Data("%PDF-1.7 the corrected page".utf8)
        return (RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes), fingerprint: "f",
                                chargedUnder: settlement.charges.taxStatus, figures: settlement.figures),
                settlement.charges)
    }

    static func send(_ invoice: Invoice, in world: CorrectionWorld, gmail: any MailSender,
                     reviewed given: (render: RenderedInvoice, charges: InvoiceCharges)? = nil,
                     message: String = "Hello,\n\nA corrected invoice is attached.\n\nDan",
                     approved: [String] = recipients, copying: [String] = [], readiness: Readiness = .init(),
                     correctedOn: BusinessDate = .stamping(later),
                     documents: URL? = InvoiceSenderTests.sharedDocuments.root,
                     clock: (@Sendable () -> Date)? = nil,
                     begun: CorrectionSender.SettleSave? = nil,
                     save: CorrectionSender.SettleSave? = nil)
    async throws -> InvoiceSendOutcome {
        let sheet = try given ?? reviewed(invoice, in: world)
        let answeredAt = later
        return await CorrectionSender(modelContainer: world.container).send(
            invoice.persistentModelID, render: sheet.render, charging: sheet.charges, correctedOn: correctedOn,
            message: message,
            settings: settings, footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: approved,
            copying: copying, approvedCopied: copying, through: readiness.route(gmail), keepingIn: documents,
            clock: clock ?? { answeredAt },
            saveBegun: begun, saveSettled: save)
    }

    static func corrections(on invoice: Invoice, in world: CorrectionWorld) throws -> [SentMessage] {
        try world.reread(invoice).orderedSentMessages.filter { $0.kind == .correction }
    }

    static func held(in world: CorrectionWorld) throws -> Money {
        try #require(try ModelContext(world.container).fetch(FetchDescriptor<Payment>()).first).unallocated
    }

    // MARK: it goes, and it becomes the invoice

    @Test("an accepted correction becomes the invoice in the save that records it")
    func anacceptedCorrectionIsApplied() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 700), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let gmail = FakeGmail()

        let outcome = try await Self.send(invoice, in: world, gmail: gmail)

        #expect(outcome == .sent(at: Self.later, to: Self.recipients, copied: []))
        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        #expect(read.correction == nil)
        #expect(read.sentStatus == .sent(route: .ovationSentIt, at: CorrectionWorld.firstSentAt),
                "the first send's record moved")
        #expect(SentFigures(of: read) == sheet.render.figures, "the invoice does not say what the page said")
        let message = try #require(try Self.corrections(on: invoice, in: world).first)
        #expect(message.establishedBy == .gmailAccepted)
        #expect(message.appliedAt == Self.later)
        #expect(message.sentAt == Self.later)
        #expect(message.recipients == Self.recipients)
        #expect(message.figures == sheet.render.figures)
        #expect(message.document?.sha256 == sheet.render.sha256)
        #expect(message.subject == "Corrected invoice 1042, Side by Side concert")
        #expect(try Self.held(in: world) == Money(cents: 9_030))

        let mail = try #require(gmail.sent.first)
        #expect(gmail.sent.count == 1)
        #expect(mail.to == Self.recipients)
        #expect(mail.subject == "Corrected invoice 1042, Side by Side concert")
        #expect(mail.attachments.map(\.filename) == ["Invoice 1042.pdf"])
        #expect(mail.attachments.first?.data == sheet.render.bytes)

        // A launch after that save finds nothing left to apply, and moves no money.
        let finished = try await CorrectionSender(modelContainer: world.container).applyAccepted(at: Self.later)
        #expect(finished == .init())
        #expect(try Self.held(in: world) == Money(cents: 9_030))
    }

    // MARK: it does not go

    @Test("a correction Gmail refuses goes back to not sent, and the invoice is as the client has it")
    func arefusedCorrectionIsStillWaiting() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let before = try world.reread(invoice).charges
        let gmail = FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("quota"))

        let outcome = try await Self.send(invoice, in: world, gmail: gmail)

        guard case .refused(let sentence) = outcome else {
            Issue.record("expected a refusal, got \(outcome)")
            return
        }
        #expect(sentence.contains("quota"))
        #expect(sentence.contains("still waiting to be sent"))
        let read = try world.reread(invoice)
        let correction = try #require(read.correction)
        #expect(correction.sentStatus == .notSent)
        #expect(correction.figuresSent == nil)
        #expect(read.charges == before)
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)
    }

    @Test("a correction Gmail never answers is left unsettled with what it carried, and is not sent again")
    func anunansweredCorrectionStaysUnsettled() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let before = try world.reread(invoice).charges
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))

        let outcome = try await Self.send(invoice, in: world, gmail: gmail)

        guard case .couldNotTell = outcome else {
            Issue.record("expected could not tell, got \(outcome)")
            return
        }
        let read = try world.reread(invoice)
        let correction = try #require(read.correction)
        guard case .attempting(let attempt) = correction.sentStatus else {
            Issue.record("expected an attempt, got \(correction.sentStatus)")
            return
        }
        #expect(attempt.destination == Self.recipients)
        #expect(attempt.document?.sha256 == sheet.render.sha256)
        #expect(correction.figuresSent == sheet.render.figures)
        #expect(read.charges == before)
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)

        let readiness = Readiness()
        let again = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet, readiness: readiness)
        #expect(again == .refused(CorrectionGate.sendHasBegun))
        #expect(gmail.sent.count == 1)
        #expect(readiness.calls == 0)
    }

    @Test("an attempt that cannot be saved takes back the PDF kept for it, sends nothing, and can be sent again")
    func anUnsavedAttemptLeavesNoPDF() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let documents = InvoiceSenderTests.ScratchDocuments()
        let gmail = FakeGmail()

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, documents: documents.root,
                                          begun: FailingSave(failures: 1).save)

        guard case .refused(let said) = outcome else {
            Issue.record("expected a refusal, got \(outcome)")
            return
        }
        #expect(said.hasPrefix("The send could not be recorded before it started, so nothing was sent: "))
        #expect(gmail.sent.isEmpty)
        #expect(try documents.store.allFiles().isEmpty, "the PDF outlived the attempt that was to name it")
        let correction = try #require(try world.reread(invoice).correction)
        #expect(correction.sentStatus == .notSent)
        #expect(correction.sendAttempt == nil)

        let again = try await Self.send(invoice, in: world, gmail: gmail, documents: documents.root)
        #expect(again == .sent(at: Self.later, to: Self.recipients, copied: []))
        #expect(try documents.store.allFiles().count == 1)
    }

    @Test("a PDF already kept before the send is left where the attempt cannot be saved")
    func anUnsavedAttemptLeavesAPDFThatWasAlreadyThere() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let documents = InvoiceSenderTests.ScratchDocuments()
        let sheet = try Self.reviewed(invoice, in: world)
        // The same bytes kept earlier, which another record may name.
        let already = try documents.store.store(sheet.render.bytes, extension: "pdf")

        let outcome = try await Self.send(invoice, in: world, gmail: FakeGmail(), reviewed: sheet,
                                          documents: documents.root, begun: FailingSave(failures: 1).save)

        guard case .refused = outcome else {
            Issue.record("expected a refusal, got \(outcome)")
            return
        }
        #expect(documents.store.verify(already) == .verified)
    }

    @Test("a correction Gmail accepts after midnight keeps the day its page says, and the moment it was accepted")
    func anAcceptanceAfterMidnightKeepsThePagesDay() async throws {
        // Ten seconds either side of one midnight in New York.
        let before = Date(timeIntervalSince1970: 1_780_027_190)
        let after = before.addingTimeInterval(20)
        let printedFor = BusinessDate.stamping(before)
        try #require(printedFor.dayKey != BusinessDate.stamping(after).dayKey, "both moments fall on one day")
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let gmail = FakeGmail()

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, correctedOn: printedFor,
                                          clock: { gmail.sent.isEmpty ? before : after })

        #expect(outcome == .sent(at: after, to: Self.recipients, copied: []))
        let read = try world.reread(invoice)
        #expect(read.correctedOn?.dayKey == printedFor.dayKey, "the invoice says another day than its page")
        let message = try #require(try Self.corrections(on: invoice, in: world).first)
        #expect(message.sentAt == after, "the moment Gmail accepted it was lost")
    }

    // MARK: every refusal first

    @Test("a refusal comes before anything is written and before Gmail is made ready",
          arguments: ["the correction changed", "a payment arrived", "the recipients changed",
                      "the message is empty", "no documents folder", "the day changed", "the gate refuses"])
    func everyRefusalComesFirst(reason: String) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 200), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let gmail = FakeGmail()
        let readiness = Readiness()
        var message = "Hello"
        var approved = Self.recipients
        var documents: URL? = InvoiceSenderTests.sharedDocuments.root
        var correctedOn = BusinessDate.stamping(Self.later)
        let expected: String

        switch reason {
        case "the correction changed":
            try await world.corrector().change(invoice.persistentModelID) { charges in
                let line = try #require(charges.lines.last)
                return try charges.editingLine(line.id, summary: line.summary, hours: nil,
                                               unitAmount: Money(dollars: 75))
            }
            expected = InvoiceMail.correctionChanged
        case "a payment arrived":
            // The page said 200.00 was paid and 409.70 owed, which a payment since
            // makes untrue.
            try await world.pay(Money(dollars: 100), onto: invoice, on: "2026-05-27")
            expected = InvoiceMail.correctionChanged
        case "the recipients changed":
            approved = ["someone@else.example"]
            expected = InvoiceMail.recipientsChanged
        case "the message is empty":
            message = "  \n"
            expected = InvoiceMail.emptyMessage
        case "no documents folder":
            documents = nil
            expected = InvoiceMail.noDocumentsFolder
        case "the day changed":
            // The page says the day before the press.
            correctedOn = .stamping(Self.later.addingTimeInterval(-86_400))
            expected = InvoiceMail.correctionDayChanged
        default:
            let context = ModelContext(world.container)
            let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
            correction.discount = Discount(dollars: Money(dollars: 10_000))
            try context.save()
            expected = ReviewGate.sentence(for: .discountExceedsSubtotal)
        }

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet, message: message,
                                          approved: approved, readiness: readiness, correctedOn: correctedOn,
                                          documents: documents)

        #expect(outcome == .refused(expected))
        #expect(readiness.calls == 0)
        #expect(gmail.sent.isEmpty)
        let correction = try #require(try world.reread(invoice).correction)
        #expect(correction.sentStatus == .notSent)
        #expect(correction.figuresSent == nil)
    }

    @Test("Gmail that is not ready refuses with nothing written")
    func anunreadyGmailRefuses() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let readiness = Readiness()
        readiness.fails = "Connect Gmail first."
        let gmail = FakeGmail()

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, readiness: readiness)

        #expect(outcome == .refused("Connect Gmail first."))
        #expect(gmail.sent.isEmpty)
        #expect(try #require(try world.reread(invoice).correction).sentStatus == .notSent)
    }

    // MARK: the save after Gmail accepted fails

    @Test("an acceptance whose apply could not be saved is recorded alone, and the next launch applies it once")
    func afailedApplyIsFinishedAtLaunch() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.pay(Money(dollars: 700), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let before = try world.reread(invoice).charges
        let gmail = FakeGmail()

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, copying: Self.bookkeeper,
                                          save: FailingSave(failures: 1).save)

        guard case .sent(at: Self.later, to: Self.recipients, copied: Self.bookkeeper, notRecorded: let why?) = outcome else {
            Issue.record("expected sent with a note, got \(outcome)")
            return
        }
        #expect(why.contains("the next time it opens"))
        let waiting = try world.reread(invoice)
        #expect(waiting.charges == before, "half an apply was saved")
        #expect(try #require(waiting.correction).sentStatus == .sent(route: .ovationSentIt, at: Self.later))
        let accepted = try #require(try Self.corrections(on: invoice, in: world).first)
        #expect(accepted.appliedAt == nil)
        #expect(accepted.establishedBy == .gmailAccepted)
        #expect(try Self.held(in: world) == .zero)
        #expect(waiting.correctedOn == nil)

        let launch = CorrectionWorld.now.addingTimeInterval(3_600)
        let sender = CorrectionSender(modelContainer: world.container)
        #expect(try await sender.applyAccepted(at: launch) == .init(applied: 1))
        #expect(try await sender.applyAccepted(at: launch) == .init(), "the second launch applied it again")

        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        #expect(read.correction == nil)
        #expect(try Self.corrections(on: invoice, in: world).map(\.appliedAt) == [launch])
        #expect(try Self.held(in: world) == Money(cents: 9_030))
        #expect(SentFigures(of: read) == sheet.render.figures)
    }

    @Test("an acceptance that could not be recorded at all is left for Dan to answer")
    func anunrecordedAcceptanceIsLeftForDan() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let gmail = FakeGmail()

        let outcome = try await Self.send(invoice, in: world, gmail: gmail,
                                          save: FailingSave(failures: 2).save)

        guard case .couldNotTell(let sentence) = outcome else {
            Issue.record("expected could not tell, got \(outcome)")
            return
        }
        #expect(sentence.contains("It went out"))
        let correction = try #require(try world.reread(invoice).correction)
        guard case .attempting = correction.sentStatus else {
            Issue.record("expected the attempt to stand, got \(correction.sentStatus)")
            return
        }
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)
    }

    @Test("a launch reports a correction it could not apply, and applies the others")
    func alaunchReportsWhatItCouldNotApply() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        _ = try await Self.send(invoice, in: world, gmail: FakeGmail(), save: FailingSave(failures: 1).save)

        let finished = try await CorrectionSender(modelContainer: world.container)
            .applyAccepted(at: CorrectionWorld.now, save: FailingSave(failures: 1).save)

        #expect(finished.applied == 0)
        #expect(finished.failed.count == 1)
        #expect(finished.failed.first?.invoice == "invoice 1042")
        #expect(try #require(try Self.corrections(on: invoice, in: world).first).appliedAt == nil)
    }

    @Test("a launch says so where an accepted correction is recorded with no invoice, and never clears it as applied")
    func alaunchSaysACorrectionHasNoInvoice() async throws {
        let world = try CorrectionWorld()
        let context = ModelContext(world.container)
        let stray = SentMessage(kind: .correction, recipients: Self.recipients, copied: [], sentAt: CorrectionWorld.now,
                                subject: "Corrected invoice 1042", gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                document: nil, figures: nil)
        stray.establishedBy = .gmailAccepted
        context.insert(stray)
        try context.save()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await AcceptedCorrections.apply(over: world.container, problems: problems, now: CorrectionWorld.now)
        await AcceptedCorrections.apply(over: world.container, problems: problems,
                                        now: CorrectionWorld.now.addingTimeInterval(86_400))

        let said = try #require(problems.open.first { $0.kind == .acceptedCorrectionNotApplied })
        #expect(said.sentence == "A correction that went out is recorded with no invoice, so Ovation cannot put "
            + "its charges anywhere. Nothing on screen can repair that.")
    }

    // MARK: a try that fails leaves nothing behind to save itself

    @Test("every context the sender hands a save has autosave off, whichever try it is for")
    func noContextOfTheSendersSavesByItself() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)

        // The attempt, the acceptance with the apply (failed), then the acceptance alone.
        let begun = FailingSave(failures: 0)
        let settled = FailingSave(failures: 1)
        _ = try await Self.send(invoice, in: world, gmail: FakeGmail(), begun: begun.save, save: settled.save)
        #expect(begun.autosaveSeen == [false])
        #expect(settled.autosaveSeen == [false, false])

        // The launch's apply, failed, then It went out finishing it.
        let sender = CorrectionSender(modelContainer: world.container)
        let atLaunch = FailingSave(failures: 1)
        _ = try await sender.applyAccepted(at: CorrectionWorld.now, save: atLaunch.save)
        #expect(atLaunch.autosaveSeen == [false])
        let answered = FailingSave(failures: 0)
        try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now, save: answered.save)
        #expect(answered.autosaveSeen == [false])
    }

    // MARK: Dan's two answers

    /// A correction whose send Gmail never answered.
    static func unsettled(paying dollars: Int64 = 700, to addresses: [String] = recipients) async throws
    -> (world: CorrectionWorld, invoice: Invoice, sheet: (render: RenderedInvoice, charges: InvoiceCharges)) {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        invoice.client?.setEmail(addresses.joined(separator: ", "))
        try invoice.modelContext?.save()
        try await world.pay(Money(dollars: dollars), onto: invoice)
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try reviewed(invoice, in: world)
        let gmail = FakeGmail()
        gmail.answer = .neverAnswers(URLError(.timedOut))
        _ = try await send(invoice, in: world, gmail: gmail, approved: addresses)
        return (world, invoice, sheet)
    }

    @Test("It did not go out puts only the correction back to unsent, and the invoice stays sent")
    func itDidNotGoOutUndoesOnlyTheCorrection() async throws {
        let (world, invoice, _) = try await Self.unsettled()
        let before = try world.reread(invoice).charges
        let sender = CorrectionSender(modelContainer: world.container)

        try await sender.itDidNotGoOut(invoice.persistentModelID)
        try await sender.itDidNotGoOut(invoice.persistentModelID)

        let read = try world.reread(invoice)
        #expect(read.sentStatus == .sent(route: .ovationSentIt, at: CorrectionWorld.firstSentAt))
        #expect(read.charges == before)
        #expect(read.number == 1_042)
        let correction = try #require(read.correction)
        #expect(correction.sentStatus == .notSent)
        #expect(correction.figuresSent == nil)
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)
        #expect(try Self.held(in: world) == .zero)

        // Back to unsent, it can be changed and sent again.
        try await world.corrector().change(invoice.persistentModelID) { $0 }
        let outcome = try await Self.send(invoice, in: world, gmail: FakeGmail())
        #expect(outcome == .sent(at: Self.later, to: Self.recipients, copied: []))
    }

    @Test("It went out records the correction on Dan's word, with what the attempt carried, and applies it once")
    func itWentOutAppliesOnDansWord() async throws {
        let (world, invoice, sheet) = try await Self.unsettled()
        let answered = CorrectionWorld.now.addingTimeInterval(7_200)
        let sender = CorrectionSender(modelContainer: world.container)

        try await sender.itWentOut(invoice.persistentModelID, now: answered)
        try await sender.itWentOut(invoice.persistentModelID, now: answered.addingTimeInterval(60))

        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        #expect(read.correction == nil)
        let messages = try Self.corrections(on: invoice, in: world)
        #expect(messages.count == 1, "a second press recorded a second message")
        let message = try #require(messages.first)
        #expect(message.establishedBy == .danSaidSo)
        #expect(message.appliedAt == answered)
        #expect(message.sentAt == Self.later, "it is dated by the attempt, the one moment recorded")
        #expect(message.recipients == Self.recipients)
        #expect(message.figures == sheet.render.figures)
        #expect(message.document?.sha256 == sheet.render.sha256)
        #expect(message.gmailThreadID == nil)
        #expect(message.messageID == nil)
        #expect(try Self.held(in: world) == Money(cents: 9_030))
    }

    /// Records what a later look for the send writes when it cannot reach Gmail.
    private static func markGmailUnreached(in world: CorrectionWorld) throws {
        let context = ModelContext(world.container)
        let waiting = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        waiting.recordSendState(.couldNotDetermine(checkedAt: CorrectionWorld.now.addingTimeInterval(3_600)))
        try context.save()
    }

    @Test("It went out still records what the attempt carried once the state says only that Gmail could not be reached")
    func itWentOutWorksWhereGmailCouldNotBeReached() async throws {
        let (world, invoice, sheet) = try await Self.unsettled()
        try Self.markGmailUnreached(in: world)
        let answered = CorrectionWorld.now.addingTimeInterval(7_200)

        try await CorrectionSender(modelContainer: world.container)
            .itWentOut(invoice.persistentModelID, now: answered)

        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        #expect(read.correction == nil)
        let message = try #require(try Self.corrections(on: invoice, in: world).first)
        #expect(message.establishedBy == .danSaidSo)
        #expect(message.appliedAt == answered)
        #expect(message.sentAt == Self.later)
        #expect(message.recipients == Self.recipients)
        #expect(message.figures == sheet.render.figures)
        #expect(message.document?.sha256 == sheet.render.sha256)
        #expect(try Self.held(in: world) == Money(cents: 9_030))
    }

    // MARK: found in Gmail's Sent folder (ovation#1002)

    private static func lost(in container: ModelContainer) async throws -> CorrectionToCheck {
        try #require(try await SentFolderRecorder(modelContainer: container).correctionsToCheck().first)
    }

    @Test("a correction found in Sent is recorded as found there, at Gmail's moment, and applied once however often it is found")
    func afoundCorrectionIsAppliedOnce() async throws {
        let (world, invoice, sheet) = try await Self.unsettled()
        let lost = try await Self.lost(in: world.container)
        let found = Self.later.addingTimeInterval(30)
        let settled = CorrectionWorld.now.addingTimeInterval(3_600)
        let sender = CorrectionSender(modelContainer: world.container)

        let first = try await sender.settleFoundInTheMailbox(lost,
                                                             foundAt: found, now: settled)
        let again = try await sender.settleFoundInTheMailbox(lost,
                                                             foundAt: found, now: settled.addingTimeInterval(3_600))

        #expect(first == .applied)
        #expect(again == .nothingToSettle)
        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        #expect(read.correction == nil)
        let messages = try Self.corrections(on: invoice, in: world)
        #expect(messages.count == 1, "a second find recorded a second message")
        let message = try #require(messages.first)
        #expect(message.establishedBy == .foundInTheMailbox)
        #expect(message.appliedAt == settled)
        #expect(message.sentAt == found, "dated by Gmail, the moment observed")
        #expect(message.sentOn.dayKey == BusinessDate.stamping(Self.later).dayKey, "the day is the page's")
        #expect(message.recipients == Self.recipients)
        #expect(message.figures == sheet.render.figures)
        #expect(message.document?.sha256 == sheet.render.sha256)
        #expect(try Self.held(in: world) == Money(cents: 9_030))
    }

    enum SettledFirst: CaseIterable, Sendable { case foundAndApplied, foundNotApplied, danSaidSo }

    @Test("Gmail's own acceptance of a correction, arriving after it was already settled, adds no second message and completes the one there",
          arguments: SettledFirst.allCases, ["c1", nil])
    func alateAcceptanceAddsNoSecondCorrection(settled: SettledFirst, gmailMessageID: String?) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let id = invoice.persistentModelID
        let container = world.container
        let found = Self.later.addingTimeInterval(20)
        let receipt = SentReceipt(threadId: "thread-1", messageID: "<c1@messages.example>", gmailMessageID: gmailMessageID)
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(.success(receipt)) {
            let sender = CorrectionSender(modelContainer: container)
            let save = FailingSave(failures: settled == .foundNotApplied ? 1 : 0).save
            guard settled != .danSaidSo else {
                try await sender.itWentOut(id, now: found)
                return
            }
            let lost = try await Self.lost(in: container)
            _ = try await sender.settleFoundInTheMailbox(lost, foundAt: found, gmailMessageID: "c1",
                                                         now: found, save: save)
        }

        let outcome = try await Self.send(invoice, in: world, gmail: gmail)

        #expect(gmail.failure == nil)
        #expect(outcome == .sent(at: Self.later, to: Self.recipients, copied: []))
        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        #expect(read.correction == nil)
        let messages = try Self.corrections(on: invoice, in: world)
        #expect(messages.count == 1)
        #expect(messages.first?.establishedBy == (settled == .danSaidSo ? .danSaidSo : .foundInTheMailbox))
        #expect(messages.first?.gmailMessageID == (settled == .danSaidSo ? gmailMessageID : "c1"))
        #expect(messages.first?.messageID == "<c1@messages.example>")
    }

    @Test("a second correction Gmail accepts, after the first one's late answer put its charges on, is recorded as its own email and applied once",
          arguments: ["c2", nil])
    func asecondCorrectionIsRecorded(gmailMessageID: String?) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let id = invoice.persistentModelID
        let sender = CorrectionSender(modelContainer: world.container)
        func receipt(_ gmailMessageID: String?) -> SentReceipt {
            SentReceipt(threadId: "thread-1", messageID: nil, gmailMessageID: gmailMessageID)
        }
        let (reached, gmailHasTheFirst) = AsyncStream.makeStream(of: Void.self)
        let (held, answerTheFirst) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await Self.send(invoice, in: world, gmail: LateGmailAnswerTests.GmailAnsweringLate(.success(receipt("c1"))) {
                gmailHasTheFirst.finish()
                for await _ in held {}
            }, reviewed: sheet)
        }
        Task { _ = try? await first.value; gmailHasTheFirst.finish() }
        for await _ in reached {}
        try await sender.itDidNotGoOut(id)
        let secondGmail = LateGmailAnswerTests.GmailAnsweringLate(.success(receipt(gmailMessageID))) {
            answerTheFirst.finish()
            _ = try await first.value
        }

        let outcome = try await Self.send(invoice, in: world, gmail: secondGmail, reviewed: sheet)

        #expect(secondGmail.failure == nil)
        #expect(outcome == .sent(at: Self.later, to: Self.recipients, copied: []))
        let messages = try Self.corrections(on: invoice, in: world)
        let recorded: Set<String?> = Set(messages.map(\.gmailMessageID))
        let answered: Set<String?> = ["c1", gmailMessageID]
        #expect(messages.count == 2)
        #expect(recorded == answered)
        #expect(messages.allSatisfy { $0.appliedAt != nil && $0.establishedBy == .gmailAccepted })
        let read = try world.reread(invoice)
        #expect(read.correction == nil)
        #expect(read.charges == sheet.charges)
    }

    private final class Hand: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    enum WaitingNow: String, CaseIterable, CustomTestStringConvertible {
        case notSent, onItsWay, acceptedNotApplied
        var testDescription: String { rawValue }
    }

    @Test("a late acceptance puts the charges its own email carried on the invoice, and leaves another version waiting",
          arguments: WaitingNow.allCases)
    func alateAcceptanceLeavesAnotherVersionWaiting(now waiting: WaitingNow) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let id = invoice.persistentModelID
        let container = world.container
        let another = Self.later.addingTimeInterval(1_200)
        let answered = Self.later.addingTimeInterval(2_400)
        let hand = Hand(Self.later)
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(
            .success(SentReceipt(threadId: "thread-1", messageID: nil, gmailMessageID: "c1"))) {
            hand.now = answered
            try await CorrectionSender(modelContainer: container).itDidNotGoOut(id)
            try await InvoiceCorrector(modelContainer: container).change(id) { charges in
                var changed = charges
                changed.lines[changed.lines.count - 1].summary = "Gallery prints, framed"
                return changed
            }
            guard waiting != .notSent else { return }
            let context = ModelContext(container)
            let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
            let correction = try #require(read.correction)
            correction.recordSendBegan(
                SendAttempt(destination: ["booker@client.example"], copied: [], wasRedirected: false, renderSHA256: "second",
                            startedAt: another, document: nil),
                carrying: try #require(CorrectionSettlement(of: read)?.figures))
            if waiting == .acceptedNotApplied {
                correction.recordSendState(.sent(route: .ovationSentIt, at: another))
                let accepted = SentMessage(kind: .correction, recipients: ["booker@client.example"], copied: [], sentAt: another,
                                           subject: nil, gmailThreadID: nil, messageID: nil, gmailMessageID: "c2",
                                           document: nil, figures: nil)
                accepted.establishedBy = .gmailAccepted
                context.insert(accepted)
                accepted.invoice = read
            }
            try context.save()
        }

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet, clock: { hand.now })

        #expect(gmail.failure == nil)
        #expect(outcome == .sent(at: answered, to: Self.recipients, copied: []))
        let read = try world.reread(invoice)
        #expect(read.charges == sheet.charges)
        let correction = try #require(read.correction)
        #expect(correction.charges.lines.last?.summary == "Gallery prints, framed")
        #expect(correction.sendAttempt?.startedAt == (waiting == .notSent ? nil : another))
        let late = try #require(try Self.corrections(on: invoice, in: world).first { $0.gmailMessageID == "c1" })
        #expect(late.appliedAt != nil)
        #expect(late.sentAt == Self.later)
        #expect(late.figures == sheet.render.figures)
        #expect(SentFigures(of: read) == sheet.render.figures)

        let finished = try await CorrectionSender(modelContainer: container).applyAccepted(at: another)
        #expect(finished.failed.isEmpty)
        #expect(finished.applied == (waiting == .acceptedNotApplied ? 1 : 0))
        let after = try world.reread(invoice)
        #expect((after.correction == nil) == (waiting == .acceptedNotApplied))
        #expect(after.charges.lines.last?.summary
                    == (waiting == .acceptedNotApplied ? "Gallery prints, framed" : "Gallery prints"))
    }

    @Test("a late acceptance of a version older than the one the client holds is recorded and never put on the invoice, whatever waits now",
          arguments: [false, true])
    func alateAnswerAboutAnOlderVersionChangesNothing(whatWaitsIsTheOldVersionAgain: Bool) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let id = invoice.persistentModelID
        let container = world.container
        let secondWent = Self.later.addingTimeInterval(1_200)
        let answered = Self.later.addingTimeInterval(2_400)
        let hand = Hand(Self.later)
        let corrector = InvoiceCorrector(modelContainer: container)
        @Sendable func naming(_ name: String) async throws {
            _ = try await corrector.change(id) { charges in
                var changed = charges
                changed.lines[changed.lines.count - 1].summary = name
                return changed
            }
        }
        let old = try #require(sheet.charges.lines.last).summary
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(
            .success(SentReceipt(threadId: "thread-1", messageID: nil, gmailMessageID: "c1"))) {
            try await CorrectionSender(modelContainer: container).itDidNotGoOut(id)
            try await naming("Gallery prints, framed")
            let context = ModelContext(container)
            let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
            let correction = try #require(read.correction)
            correction.recordSendBegan(
                SendAttempt(destination: ["booker@client.example"], copied: [], wasRedirected: false, renderSHA256: "second",
                            startedAt: secondWent, document: nil),
                carrying: try #require(CorrectionSettlement(of: read)?.figures))
            correction.recordSendState(.sent(route: .ovationSentIt, at: secondWent))
            let accepted = SentMessage(kind: .correction, recipients: ["booker@client.example"], copied: [], sentAt: secondWent,
                                       subject: nil, gmailThreadID: nil, messageID: nil, gmailMessageID: "c2",
                                       document: nil, figures: nil)
            accepted.establishedBy = .gmailAccepted
            context.insert(accepted)
            accepted.invoice = read
            try context.save()
            let applied = try await CorrectionSender(modelContainer: container).applyAccepted(at: secondWent)
            #expect(applied.applied == 1)
            _ = try await corrector.open(id, on: .stamping(secondWent))
            try await naming(whatWaitsIsTheOldVersionAgain ? old : "Gallery prints, matted")
            hand.now = answered
        }

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet, clock: { hand.now })

        #expect(gmail.failure == nil)
        #expect(outcome == .sent(at: answered, to: Self.recipients, copied: []))
        let read = try world.reread(invoice)
        #expect(read.charges.lines.last?.summary == "Gallery prints, framed")
        let correction = try #require(read.correction)
        #expect(correction.sentStatus == .notSent)
        #expect(correction.charges.lines.last?.summary == (whatWaitsIsTheOldVersionAgain ? old : "Gallery prints, matted"))
        let late = try #require(try Self.corrections(on: invoice, in: world).first { $0.gmailMessageID == "c1" })
        #expect(late.appliedAt != nil)
        #expect(late.sentAt == Self.later)
        #expect(read.messageOfTheVersionHeld?.gmailMessageID == "c2")
        #expect(try await CorrectionSender(modelContainer: container).applyAccepted(at: answered).applied == 0)
        #expect(try world.reread(invoice).charges == read.charges)
    }

    @Test("a late acceptance whose charges cannot go on beside another version is said to be not recorded, and nothing is applied later",
          arguments: [1, 2])
    func alateAcceptanceThatCannotBeWrittenIsSaid(failures: Int) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        let before = try world.reread(invoice).charges
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let id = invoice.persistentModelID
        let container = world.container
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(
            .success(SentReceipt(threadId: "thread-1", messageID: nil, gmailMessageID: "c1"))) {
            try await CorrectionSender(modelContainer: container).itDidNotGoOut(id)
            try await InvoiceCorrector(modelContainer: container).change(id) { charges in
                var changed = charges
                changed.lines[changed.lines.count - 1].summary = "Gallery prints, framed"
                return changed
            }
        }

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet, copying: Self.bookkeeper,
                                          save: FailingSave(failures: failures).save)

        guard case .sent(_, _, copied: Self.bookkeeper, let notRecorded?) = outcome else {
            Issue.record("nothing said it was not recorded: \(outcome)")
            return
        }
        #expect(notRecorded.contains("Ovation could not add this correction to the invoice's history"))
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)
        _ = try await CorrectionSender(modelContainer: container).applyAccepted(at: Self.later)
        #expect(try world.reread(invoice).charges == before)
    }

    enum Removed: CaseIterable, Sendable { case whileItWent, betweenTheTwoSaves }

    @Test("a correction whose invoice was removed while it went says so, and names who was copied",
          arguments: Removed.allCases)
    func aremovedInvoiceIsSaid(when: Removed) async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let container = world.container
        let remove: @Sendable () -> Void = {
            let context = ModelContext(container)
            try? context.fetch(FetchDescriptor<Invoice>()).forEach { context.delete($0) }
            try? context.save()
        }
        let gmail = FakeGmail()
        if when == .whileItWent { gmail.whileSending = remove }
        let failing = FailingSave(failures: when == .betweenTheTwoSaves ? 1 : 0)
        let removingFirst: CorrectionSender.SettleSave = { context in
            if when == .betweenTheTwoSaves, failing.autosaveSeen.isEmpty { remove() }
            try failing.save(context)
        }

        let outcome = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet, copying: Self.bookkeeper,
                                          save: removingFirst)

        #expect(outcome == .sent(
            at: Self.later, to: Self.recipients, copied: Self.bookkeeper,
            notRecorded: InvoiceMail.notRecorded("correction", "the invoice or its correction was removed while it was going")))
        #expect(failing.autosaveSeen.count == (when == .whileItWent ? 0 : 1))
        #expect(gmail.sent.map(\.cc) == [Self.bookkeeper])
    }

    @Test("a correction Dan said went out stays recorded as his answer, and a later find records nothing")
    func dansAnswerStaysHis() async throws {
        let (world, invoice, _) = try await Self.unsettled()
        let lost = try await Self.lost(in: world.container)
        let sender = CorrectionSender(modelContainer: world.container)
        try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now.addingTimeInterval(600))

        let outcome = try await sender.settleFoundInTheMailbox(lost,
                                                               foundAt: Self.later.addingTimeInterval(30),
                                                               now: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(outcome == .nothingToSettle)
        let messages = try Self.corrections(on: invoice, in: world)
        #expect(messages.map(\.establishedBy) == [.danSaidSo])
    }

    @Test("a correction Dan said did not go out stays unsent, whatever Sent shows")
    func dansNoStands() async throws {
        let (world, invoice, _) = try await Self.unsettled()
        let lost = try await Self.lost(in: world.container)
        let before = try world.reread(invoice).charges
        let sender = CorrectionSender(modelContainer: world.container)
        try await sender.itDidNotGoOut(invoice.persistentModelID)

        let outcome = try await sender.settleFoundInTheMailbox(lost,
                                                               foundAt: Self.later.addingTimeInterval(30),
                                                               now: CorrectionWorld.now.addingTimeInterval(3_600))

        #expect(outcome == .nothingToSettle)
        let read = try world.reread(invoice)
        #expect(read.correction?.sentStatus == .notSent)
        #expect(read.charges == before)
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)
    }

    @Test("a message from before the send began, or a find for another attempt, settles nothing")
    func afindThatIsNotThisSendSettlesNothing() async throws {
        let (world, invoice, _) = try await Self.unsettled()
        let lost = try await Self.lost(in: world.container)
        let before = try world.reread(invoice).charges
        try await CorrectionSender(modelContainer: world.container).itDidNotGoOut(invoice.persistentModelID)
        let context = ModelContext(world.container)
        let again = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        again.recordSendState(.attempting(SendAttempt(destination: Self.recipients, copied: [], wasRedirected: false,
                                                      renderSHA256: "other", startedAt: Self.later.addingTimeInterval(1),
                                                      document: nil)))
        try context.save()
        let another = try await Self.lost(in: world.container)
        let sender = CorrectionSender(modelContainer: world.container)
        let settled = CorrectionWorld.now.addingTimeInterval(3_600)

        let earlier = try await sender.settleFoundInTheMailbox(another,
                                                               foundAt: another.mail.begunAt.addingTimeInterval(-2),
                                                               now: settled)
        let other = try await sender.settleFoundInTheMailbox(lost,
                                                             foundAt: Self.later.addingTimeInterval(30), now: settled)

        #expect(earlier == .nothingToSettle)
        #expect(other == .nothingToSettle)
        #expect(try world.reread(invoice).charges == before)
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)
    }

    @Test("a find whose apply cannot be saved is still recorded as found, and the launch's pass applies it")
    func afindWhoseApplyFailsIsKept() async throws {
        let (world, invoice, sheet) = try await Self.unsettled()
        let lost = try await Self.lost(in: world.container)
        let found = Self.later.addingTimeInterval(30)
        let failing = FailingSave(failures: 1)

        let outcome = try await CorrectionSender(modelContainer: world.container)
            .settleFoundInTheMailbox(lost, foundAt: found,
                                     now: CorrectionWorld.now.addingTimeInterval(3_600), save: failing.save)

        guard case .foundNotApplied = outcome else {
            Issue.record("expected found and not applied, got \(outcome)")
            return
        }
        let waiting = try #require(try world.reread(invoice).correction)
        #expect(waiting.sentStatus == .sent(route: .foundInTheMailbox, at: found))
        let message = try #require(try Self.corrections(on: invoice, in: world).first)
        #expect(message.establishedBy == .foundInTheMailbox)
        #expect(message.appliedAt == nil)

        let launch = CorrectionWorld.now.addingTimeInterval(7_200)
        let finished = try await CorrectionSender(modelContainer: world.container).applyAccepted(at: launch)
        #expect(finished.applied == 1)
        #expect(try world.reread(invoice).charges == sheet.charges)
        #expect(try Self.corrections(on: invoice, in: world).map(\.appliedAt) == [launch])
    }

    @Test("It did not go out from that state leaves nothing of the send on the correction")
    func itDidNotGoOutClearsTheKeptAttempt() async throws {
        let (world, invoice, _) = try await Self.unsettled()
        try Self.markGmailUnreached(in: world)
        #expect(try #require(try world.reread(invoice).correction).sendAttempt?.destination == Self.recipients)

        try await CorrectionSender(modelContainer: world.container).itDidNotGoOut(invoice.persistentModelID)

        let correction = try #require(try world.reread(invoice).correction)
        #expect(correction.sentStatus == .notSent)
        #expect(correction.sendAttempt == nil)
        #expect(correction.figuresSent == nil)
    }

    @Test("It went out says why where an unsettled send kept nothing of what went, and It did not go out still works")
    func itWentOutNeedsWhatTheSendCarried() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        // A state no send writes: unsettled, with no attempt behind it.
        try Self.markGmailUnreached(in: world)
        let sender = CorrectionSender(modelContainer: world.container)

        await #expect(throws: CorrectionSettleRefusal.nothingKeptOfTheSend) {
            try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        }
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)

        try await sender.itDidNotGoOut(invoice.persistentModelID)
        #expect(try #require(try world.reread(invoice).correction).sentStatus == .notSent)
    }

    @Test("It went out with a failed save changes nothing, and can be pressed again")
    func afailedAnswerChangesNothing() async throws {
        let (world, invoice, sheet) = try await Self.unsettled()
        let before = try world.reread(invoice).charges
        let sender = CorrectionSender(modelContainer: world.container)

        await #expect(throws: (any Error).self) {
            try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now,
                                       save: FailingSave(failures: 1).save)
        }
        #expect(try world.reread(invoice).charges == before)
        #expect(try Self.corrections(on: invoice, in: world).isEmpty)

        try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        #expect(try world.reread(invoice).charges == sheet.charges)
    }

    @Test("It did not go out with a failed save leaves the correction as it was, and It went out still applies it")
    func afailedDidNotGoOutLeavesNothingBehind() async throws {
        let (world, invoice, sheet) = try await Self.unsettled()
        let waiting = try #require(try world.reread(invoice).correction).sentStatus
        let sender = CorrectionSender(modelContainer: world.container)

        SaveStandIns.set({ _ in throw FailingSave.Failed() }, for: world.container)
        await #expect(throws: FailingSave.Failed.self) {
            try await sender.itDidNotGoOut(invoice.persistentModelID)
        }
        SaveStandIns.set(nil, for: world.container)
        #expect(try #require(try world.reread(invoice).correction).sentStatus == waiting)

        try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        #expect(try world.reread(invoice).charges == sheet.charges)
        #expect(try Self.corrections(on: invoice, in: world).count == 1)
    }

    @Test("a Gmail refusal that cannot be recorded says so, leaves the attempt standing, and It went out still works")
    func afailedRefusalSaveLeavesTheAttempt() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let sheet = try Self.reviewed(invoice, in: world)
        let gmail = FakeGmail()
        gmail.answer = .refuses(GmailSendError.api("quota"))

        SaveStandIns.set({ _ in throw FailingSave.Failed() }, for: world.container)
        let outcome = try await Self.send(invoice, in: world, gmail: gmail, reviewed: sheet,
                                          begun: { try $0.save() })
        SaveStandIns.set(nil, for: world.container)

        guard case .notSentNotRecorded(let sentence) = outcome else {
            Issue.record("expected the refusal to be unrecorded, got \(outcome)")
            return
        }
        #expect(sentence.contains("could not record that"))
        guard case .attempting = try #require(try world.reread(invoice).correction).sentStatus else {
            Issue.record("expected the attempt to stand")
            return
        }

        try await CorrectionSender(modelContainer: world.container)
            .itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        #expect(try world.reread(invoice).charges == sheet.charges)
    }

    @Test("neither answer settles a correction that was never sent, or one Gmail accepted")
    func theAnswersNeedAnUnsettledSend() async throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        let sender = CorrectionSender(modelContainer: world.container)
        await #expect(throws: CorrectionSettleRefusal.noCorrectionWaiting) {
            try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        }
        await #expect(throws: CorrectionSettleRefusal.noCorrectionWaiting) {
            try await sender.itDidNotGoOut(invoice.persistentModelID)
        }

        try await world.correctByRemovingTheRehearsal(invoice)
        await #expect(throws: CorrectionSettleRefusal.sendNotBegun) {
            try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        }

        _ = try await Self.send(invoice, in: world, gmail: FakeGmail(), save: FailingSave(failures: 1).save)
        await #expect(throws: CorrectionSettleRefusal.alreadyAccepted) {
            try await sender.itDidNotGoOut(invoice.persistentModelID)
        }
        // Gmail's acceptance stands; It went out only finishes its apply.
        try await sender.itWentOut(invoice.persistentModelID, now: CorrectionWorld.now)
        let messages = try Self.corrections(on: invoice, in: world)
        #expect(messages.map(\.establishedBy) == [.gmailAccepted])
        #expect(messages.first?.appliedAt == CorrectionWorld.now)
    }
}
