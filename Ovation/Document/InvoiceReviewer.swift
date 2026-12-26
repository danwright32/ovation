// ovation#42, PRD 10c. Opening the review of a real invoice, sending it, and closing it.
//
// ONE OBJECT, PASSED DOWN AS ONE VALUE. The invoice screen's writes each travel from
// OvationApp through RootView and ShellView as a closure named at every layer, and a
// layer that forgets one produces the same screen as a launch that cannot write
// (ovation#485). The review is one value instead, so it cannot arrive in part.
//
// REVIEW TAKES THE NUMBER, AND CLOSING UNSENT GIVES IT BACK (Dan, 2026-09-14). The
// render made at Review carries that number and the send attaches that same render.
// `InvoiceNumberAllocator.release` refuses an invoice whose send was accepted or is
// unsettled, so closing after either keeps the number: a client may already hold it.
// Since ovation#362 it also refuses any number a send was ever attempted with, which
// the send records by letting go of the review's hold before Gmail is called.
//
// THE PRESENTER AND SESSION ARE BUILT HERE, ONCE, never inside a sheet's content, which
// re-runs on every body evaluation and would re-render the PDF, and "the preview is the
// attachment" would quietly stop being true.
import BackstageGoogle
import Foundation
import Observation
import SwiftData

@MainActor
final class InvoiceReviewer {

    private let container: ModelContainer
    private let footer: () -> InvoiceFooter
    private let launch: () -> LaunchCutoff
    private let settingsFile: URL?
    private let makeSender: MakeSender
    private let loadSignature: SignatureLoad
    private let everySecond: SignatureTick
    private let clock: @Sendable () -> Date
    private let saveRecord: InvoiceSender.RecordSave?
    private let saveCorrection: CorrectionSender.SettleSave?
    private let documentsRoot: URL?
    private let foundNotRecorded: SendFound
    private let sentMatch: SentMatchPasses
    private let whyItCannotGo: WhyItCannotGo

    /// - Parameters:
    ///   - settingsFile: where the sending settings live, or nil in a build that must never
    ///     send (a Debug build, a disposable launch), which is its own answer at Send.
    ///   - makeSender: Gmail for these settings, signing with the signature the sheet
    ///     showed, or why it cannot be had. Asked only at the press, after everything
    ///     else has been answered.
    ///   - loadSignature: the signature Gmail holds, asked once as each review opens
    ///     and again when Dan presses Try again (PRD 52i to 52k).
    ///   - everySecond: what a review counts a slow ask by, which only a test replaces.
    ///   - launch: the launch day as Settings holds it, read again at the press, so a
    ///     day confirmed or changed while the sheet is open is the one the send is judged by.
    ///   - saveRecord: how a reminder's or a copy's record is saved, which only a test
    ///     replaces, to make that save fail (ovation#608).
    ///   - saveCorrection: how a correction's acceptance and apply are saved, which
    ///     only a test replaces, to make that save fail.
    ///   - documentsRoot: the folder every PDF sent is kept in before Gmail is asked, or nil in a
    ///     launch that may not touch anything real, which refuses at Send
    ///     (ovation#949). The app passes its live folder; a caller that leaves this out gets a
    ///     reviewer whose every send refuses.
    typealias WhyItCannotGo = @MainActor (Invoice, ModelContext, BusinessDate, SendFound) async throws -> String?
    typealias MakeSender = @MainActor (SendingSettings, MessageSignature) async -> Result<SendingRoute, SenderUnavailable>

    init(container: ModelContainer, footer: @escaping () -> InvoiceFooter,
         launch: @escaping () -> LaunchCutoff, foundNotRecorded: @escaping SendFound,
         sentMatch: SentMatchPasses, settingsFile: URL?,
         makeSender: @escaping MakeSender,
         loadSignature: @escaping SignatureLoad,
         everySecond: @escaping SignatureTick = InvoiceReview.everyRealSecond,
         documentsRoot: URL? = nil,
         clock: @escaping @Sendable () -> Date,
         whyItCannotGo: @escaping WhyItCannotGo = {
             try await $0.whyItCannotGo(in: $1, readOn: $2, foundNotRecorded: $3)
         },
         saveRecord: InvoiceSender.RecordSave? = nil,
         saveCorrection: CorrectionSender.SettleSave? = nil) {
        self.saveCorrection = saveCorrection
        self.container = container
        self.footer = footer
        self.launch = launch
        self.foundNotRecorded = foundNotRecorded
        self.sentMatch = sentMatch
        self.whyItCannotGo = whyItCannotGo
        self.settingsFile = settingsFile
        self.makeSender = makeSender
        self.loadSignature = loadSignature
        self.everySecond = everySecond
        self.documentsRoot = documentsRoot
        self.clock = clock
        self.saveRecord = saveRecord
    }

    /// The review of this invoice, numbered, rendered once, or why it cannot be opened.
    ///
    /// ovation#548. `kind` is nil for the first send, which issues the invoice, and
    /// names a reminder or a copy of an invoice already sent. Either way it is THIS
    /// sheet and THIS route to Gmail, so what goes to whom is shown before it goes
    /// whichever word opened it (L64, L263). A reminder or a copy takes no number, since
    /// a sent invoice has one, and is refused here if the invoice cannot be sent again.
    func open(_ invoiceID: PersistentIdentifier,
              as kind: InvoiceMailKind? = nil) async -> Result<InvoiceReview, ReviewOpenRefusal> {
        guard let invoice = Self.invoice(invoiceID, in: container.mainContext) else {
            return .failure(.noSuchInvoice)
        }
        if let kind, let refusal = kind.refusal(for: invoice) {
            return .failure(.cannotSendAgain(refusal))
        }
        if kind == nil {
            do {
                if let went = try await whyItCannotGo(invoice, container.mainContext, .stamping(clock()), foundNotRecorded) {
                    return .failure(.foundInGmail(went))
                }
            } catch {
                return .failure(.couldNotReadInvoices(error.localizedDescription))
            }
        }
        var taken: Int64?
        if kind == nil, invoice.number == nil {
            do {
                taken = try await InvoiceNumberAllocator(modelContainer: container).allocate(to: invoiceID)
            } catch {
                return .failure(.couldNotNumber(String(describing: error)))
            }
        } else if kind == nil, invoice.numberHeldByAReview, let left = invoice.number {
            // A NUMBER AN EARLIER REVIEW LEFT, still held because nothing was ever sent
            // with it and the launch could not give it back (ovation#362). This review
            // takes it up as its own, so closing unsent hands it back through the same
            // refusals, rather than the invoice being stuck with a number no review
            // will ever return.
            taken = left
        }
        // READ AGAIN AFTER THE ALLOCATOR'S WRITE, from the context the page is built in,
        // so the page carries the number that was just taken rather than none.
        guard let numbered = Self.invoice(invoiceID, in: container.mainContext) else {
            return .failure(.noSuchInvoice)
        }
        do {
            let footer = footer()
            let document = try InvoiceDocument(invoice: numbered, footer: footer)
            let session = ReviewSession(document: document, resources: try InvoicePDFResources.bundled())
            guard let client = numbered.client else {
                if let taken { try? await InvoiceNumberAllocator(modelContainer: container).release(taken, from: invoiceID) }
                return .failure(.couldNotRender("it has no client"))
            }
            let presenter = ReviewSheetPresenter(session: session, document: document, client: client,
                                                 dueDate: numbered.dueDate, now: clock)
            let settings = settingsFile.map { SendingSettings.read(from: $0) }
            let number = numbered.number ?? 0
            let shoots = numbered.shootNamesInOrder
            let signedBy = (try? settings?.get())?.fromName
            let subject: String
            let message: String
            switch kind {
            case nil:
                subject = InvoiceMail.subject(number: number, shoots: shoots)
                message = InvoiceMail.message(on: document, paidInFull: numbered.isPaidInFull,
                                              shoots: shoots, signedBy: signedBy)
            case .reminder:
                subject = InvoiceMailKind.reminder.subject(number: number, shoots: shoots,
                                                           onto: numbered.messageOfTheVersionHeld)
                message = InvoiceMail.reminderMessage(amountDue: document.amountDue,
                                                      dueLine: document.dueLine,
                                                      shoots: shoots, signedBy: signedBy)
            case .copy:
                subject = InvoiceMailKind.copy.subject(number: number, shoots: shoots,
                                                       onto: numbered.messageOfTheVersionHeld)
                message = InvoiceMail.copyMessage(amountDue: document.amountDue, dueLine: document.dueLine,
                                                  paidInFull: numbered.isPaidInFull, shoots: shoots, signedBy: signedBy)
            }
            return .success(InvoiceReview(
                invoiceID: invoiceID, number: number, numberTakenHere: taken, presenter: presenter,
                subject: subject,
                message: message,
                destinationWarning: (try? settings?.get())?.destination.warning,
                // WHO IT GOES TO, from the same settings the send reads (L64, L455): the
                // test address when redirected, the client's recipients otherwise, and the
                // client's where no settings can be read, since Send refuses then anyway.
                goingTo: (try? settings?.get())?.destination.recipients(forClient: presenter.recipients)
                    ?? presenter.recipients,
                // HELD STRONGLY, deliberately: the reviewer never holds a review, so this
                // makes no cycle, and a weak reference let a review outlive the reviewer
                // that made it and turned Send into a silent no-op.
                send: { review in await self.send(review, footer: footer) },
                settle: { review in await self.markNotSent(review.invoiceID) },
                loadSignature: loadSignature,
                clock: clock, everySecond: everySecond,
                kind: kind))
        } catch {
            if let taken { try? await InvoiceNumberAllocator(modelContainer: container).release(taken, from: invoiceID) }
            return .failure(.couldNotRender(String(describing: error)))
        }
    }

    /// The review of the correction waiting on a sent invoice, its corrected page
    /// rendered once, or why it cannot be sent (ovation#952, PRD 11g).
    ///
    /// EVERY RULE THE SEND AND THE APPLY HOLD IT TO IS ASKED HERE FIRST, so a
    /// correction that cannot go is told so before a sheet opens over it. It takes
    /// no number: a sent invoice has one, and the correction goes out under it.
    func openCorrection(_ invoiceID: PersistentIdentifier) async -> Result<InvoiceReview, ReviewOpenRefusal> {
        let context = container.mainContext
        guard let invoice = Self.invoice(invoiceID, in: context) else { return .failure(.noSuchInvoice) }
        let footer = footer()
        let now = clock()
        let types: [UUID: ServiceType]
        do {
            types = Dictionary(try context.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        } catch {
            return .failure(.couldNotRender("its service types could not be read"))
        }
        if let refusal = CorrectionGate.refusal(for: invoice, footer: footer, launch: launch(), now: now,
                                                serviceTypes: types) {
            return .failure(.correctionCannotGo(refusal))
        }
        // Bound first rather than read as `invoice.client?.member` (ovation#497).
        let billed = invoice.client
        guard let correction = invoice.correction, let settlement = CorrectionSettlement(of: invoice),
              let client = billed, let number = invoice.number else {
            return .failure(.correctionCannotGo(CorrectionRefusal.noCorrectionWaiting.sentence))
        }
        do {
            // THE HOURS THE APPLY GIVES BACK, by the rule it gives them back by, where
            // the corrected charges no longer hold the whole credit (ovation#1019).
            let fitting = settlement.charges.referralCredit
            let back = try invoice.referralHoursGivenBack(cuttingTo: fitting, in: context)
            let creditBack = back > .zero
                ? (now: fitting.map { PDFText.hoursFigure($0.hours) }, back: PDFText.hoursFigure(back)) : nil
            let correctedOn = BusinessDate.stamping(now)
            let document = try InvoiceDocument(correcting: invoice, settlement: settlement,
                                               correctedOn: correctedOn, footer: footer)
            let session = ReviewSession(document: document, resources: try InvoicePDFResources.bundled())
            let presenter = ReviewSheetPresenter(
                session: session, document: document, client: client,
                dueDate: settlement.charges.dueDate, isCorrection: true,
                now: clock)
            let settings = settingsFile.map { SendingSettings.read(from: $0) }
            let shoots = settlement.charges.shoots.map(\.name)
            return .success(InvoiceReview(
                invoiceID: invoiceID, number: number, numberTakenHere: nil, presenter: presenter,
                subject: InvoiceMail.correctedSubject(number: number, shoots: shoots),
                message: InvoiceMail.correctionMessage(
                    replacing: invoice.versionHeldSentOn.flatMap(PDFText.date),
                    total: PDFText.money(settlement.prices.total),
                    amountDue: document.amountDue, dueLine: document.dueLine,
                    paidInFull: settlement.isPaidInFull, alreadyPaid: settlement.paid > .zero,
                    comesToNothing: settlement.prices.total == .zero,
                    held: settlement.held > .zero ? PDFText.money(settlement.held) : nil,
                    creditBack: creditBack, shoots: shoots, signedBy: (try? settings?.get())?.fromName),
                destinationWarning: (try? settings?.get())?.destination.warning,
                goingTo: (try? settings?.get())?.destination.recipients(forClient: presenter.recipients)
                    ?? presenter.recipients,
                send: { review in await self.send(review, footer: footer) },
                // A correction's unsettled send is answered on the invoice, where
                // both answers are, never from the sheet.
                settle: { _ in nil },
                loadSignature: loadSignature,
                clock: clock, everySecond: everySecond,
                // The correction's own charges, which the send compares with what is
                // waiting; the page draws the settlement's, credit trimmed.
                correcting: .init(charges: correction.charges, correctedOn: correctedOn)))
        } catch {
            return .failure(.couldNotRender(String(describing: error)))
        }
    }

    /// Dan saying a correction Gmail never answered did not go out (PRD 11h): the
    /// correction goes back to unsent and the invoice stays sent. Nil when done.
    func correctionDidNotGoOut(_ invoiceID: PersistentIdentifier) async -> String? {
        do {
            try await CorrectionSender(modelContainer: container)
                .itDidNotGoOut(invoiceID, on: .stamping(clock()), foundNotRecorded: foundNotRecorded)
            return nil
        } catch {
            return Self.notSettled(error)
        }
    }

    /// Dan saying a correction Gmail never answered did go out (PRD 11h): it is
    /// recorded on his word and becomes the invoice. Nil when done.
    func correctionWentOut(_ invoiceID: PersistentIdentifier) async -> String? {
        do {
            try await CorrectionSender(modelContainer: container)
                .itWentOut(invoiceID, now: clock(), save: saveCorrection)
            return nil
        } catch {
            return Self.notSettled(error)
        }
    }

    private static func notSettled(_ error: any Error) -> String {
        if let refusal = error as? CorrectionSettleRefusal { return refusal.sentence }
        if let went = error as? GmailShowsItWent { return went.sentence }
        return "\(CorrectionSender.sentence(for: error)) The correction is still unsettled, and nothing was changed."
    }

    /// Puts an unsettled send back to a draft that keeps its number, or says why not
    /// (ovation#471). Nil when it was done.
    func markNotSent(_ invoiceID: PersistentIdentifier) async -> String? {
        do {
            try await SendSettler(modelContainer: container)
                .markNotSent(invoiceID, on: .stamping(clock()), foundNotRecorded: foundNotRecorded)
            return nil
        } catch let refusal as SendSettleRefusal {
            return refusal.sentence
        } catch let went as GmailShowsItWent {
            return went.sentence
        } catch {
            return "The invoice could not be changed, so it is still unsettled: \(error.localizedDescription)"
        }
    }

    /// Closes a review. A number taken HERE is handed back only while nothing has been sent
    /// or is in flight, which the allocator itself refuses otherwise.
    func close(_ review: InvoiceReview) async {
        review.stopLoadingSignature()
        guard let taken = review.numberTakenHere else { return }
        try? await InvoiceNumberAllocator(modelContainer: container).release(taken, from: review.invoiceID)
    }

    /// Said when the invoice settings changed between opening the review and pressing Send.
    static let footerChanged = "The invoice settings changed after this was opened, so nothing was sent. Close it and review it again."

    private func send(_ review: InvoiceReview, footer opened: InvoiceFooter) async {
        // NOTHING GOES WITHOUT THE SIGNATURE THE SHEET SHOWED (PRD 52k), and what goes
        // is that value, never one read again here: Dan approved the one on screen.
        guard case .loaded(let signature) = review.signature else {
            review.state = .refused(InvoiceMail.signatureDidNotLoad)
            return
        }
        // THE FOOTER IS ASKED AGAIN AT THE PRESS (L567). The page was drawn with the one
        // read at the open, so any change since, complete or not, means what would go
        // out is not what the settings now say; the gate below then judges that footer.
        let footer = self.footer()
        guard footer == opened else {
            review.state = .refused(Self.footerChanged)
            return
        }
        // THE SETTINGS ARE READ AGAIN AT THE PRESS, never trusted from the open (L567).
        guard let settingsFile else {
            review.state = .refused("This build of Ovation does not send, so nothing was sent.")
            return
        }
        let settings: SendingSettings
        switch SendingSettings.read(from: settingsFile) {
        case .success(let read): settings = read
        case .failure(let refusal):
            review.state = .refused(refusal.sentence)
            return
        }
        let render: RenderedInvoice
        do {
            render = try review.presenter.rendered()
        } catch {
            review.state = .refused("This invoice could not be drawn, so nothing was sent.")
            return
        }
        review.state = .working(since: clock())
        // BUILT, NOT CONNECTED: the send makes it ready only after its own refusals.
        let route: SendingRoute
        switch await makeSender(settings, signature.message) {
        case .success(let made): route = made
        case .failure(let unavailable):
            review.state = .refused(unavailable.sentence)
            return
        }
        // ONE PRESS, ONE ROUTE: the first send and a reminder or a copy differ only in
        // which of the sender's two entries is asked, never in how Gmail is reached.
        let sender = InvoiceSender(modelContainer: container)
        // THE LAUNCH DAY IS READ AT THE PRESS, like the settings above.
        let launch = self.launch()
        let outcome: InvoiceSendOutcome
        if let correcting = review.correcting {
            outcome = await CorrectionSender(modelContainer: container).send(
                review.invoiceID, render: render, charging: correcting.charges,
                correctedOn: correcting.correctedOn, message: review.message, settings: settings,
                footer: footer, launch: launch, approvedRecipients: review.goingTo,
                copying: review.copyTo.copied, approvedCopied: review.approvedCopied, through: route,
                keepingIn: documentsRoot, clock: clock, saveSettled: saveCorrection)
        } else if let kind = review.kind {
            outcome = await sender.resend(
                review.invoiceID, as: kind, render: render, message: review.message, settings: settings,
                footer: footer, launch: launch, approvedRecipients: review.goingTo,
                copying: review.copyTo.copied, approvedCopied: review.approvedCopied,
                kindHasPassed: sentMatch.hasPassed(kind.lookedForAs), through: route,
                keepingIn: documentsRoot, clock: clock, saveRecord: saveRecord)
        } else {
            outcome = await sender.send(
                review.invoiceID, render: render, message: review.message, settings: settings,
                footer: footer, launch: launch, approvedRecipients: review.goingTo,
                copying: review.copyTo.copied, approvedCopied: review.approvedCopied,
                foundNotRecorded: foundNotRecorded, through: route, keepingIn: documentsRoot, clock: clock)
        }
        switch outcome {
        case .sent(let at, let to, let copied, let notRecorded):
            review.state = .sent(at: at, to: to, copied: copied, notRecorded: notRecorded)
        case .refused(let sentence): review.state = .refused(sentence)
        case .couldNotTell(let sentence): review.state = .couldNotTell(sentence)
        }
    }

    private static func invoice(_ id: PersistentIdentifier, in context: ModelContext) -> Invoice? {
        try? context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id }
    }
}

/// One open review: what the sheet shows, and where the send has got to.
@MainActor
@Observable
final class InvoiceReview: Identifiable {
    let invoiceID: PersistentIdentifier
    /// Nil for the first send, which issues the invoice; a reminder or a copy of one
    /// already sent otherwise (ovation#548), which writes nothing to the invoice.
    let kind: InvoiceMailKind?
    /// Set where this is the review of a correction to a sent invoice
    /// (ovation#952): what the correction charged and the day its page says, as
    /// the sheet showed them, which the send holds the store to at the press.
    let correcting: Correcting?

    struct Correcting: Equatable {
        let charges: InvoiceCharges
        let correctedOn: BusinessDate
    }

    /// The invoice's number, which the outcome names.
    let number: Int64
    /// The number this review took, which closing hands back while nothing went. Nil
    /// where the invoice already had one, and cleared once Dan settles an unsettled send
    /// here, because a settled send keeps its number whatever happens next (ovation#471).
    private(set) var numberTakenHere: Int64?
    let presenter: ReviewSheetPresenter
    let subject: String
    var message: String
    /// What the sheet says when the send will not reach the client, or nil.
    let destinationWarning: String?
    /// Where the message will actually go, which the sheet lists (L64).
    let goingTo: [String]
    var copyTo = CopyTo()
    private(set) var approvedCopied: [String] = []
    var state: ReviewSendState = .ready
    /// The signature every email carries under its message (PRD 52i), and where the
    /// asking of Gmail for it has got to.
    private(set) var signature: ReviewSignatureState = .loading
    /// The whole seconds the signature has been asked for, counted while it loads.
    private(set) var signatureWaited = 0
    private let loadSignature: SignatureLoad
    private let clock: @Sendable () -> Date
    private let everySecond: SignatureTick
    private var signatureAsk: Task<Void, Never>?
    private var signatureCount: Task<Void, Never>?
    private var waitingToSend = false
    private let performSend: @MainActor (InvoiceReview) async -> Void
    private let performSettle: @MainActor (InvoiceReview) async -> String?

    /// STORED, NOT THE REVIEW'S ADDRESS (ovation#685, L1019): an address is handed
    /// to the next object once this one is freed, so anything keyed on it, a
    /// sheet presented by item included, would take a new review for the old one.
    nonisolated let id = UUID()

    init(invoiceID: PersistentIdentifier, number: Int64, numberTakenHere: Int64?, presenter: ReviewSheetPresenter,
         subject: String, message: String, destinationWarning: String?, goingTo: [String],
         send: @escaping @MainActor (InvoiceReview) async -> Void,
         settle: @escaping @MainActor (InvoiceReview) async -> String?,
         loadSignature: @escaping SignatureLoad,
         clock: @escaping @Sendable () -> Date, everySecond: @escaping SignatureTick,
         kind: InvoiceMailKind? = nil, correcting: Correcting? = nil) {
        self.invoiceID = invoiceID
        self.kind = kind
        self.correcting = correcting
        self.number = number
        self.numberTakenHere = numberTakenHere
        self.presenter = presenter
        self.subject = subject
        self.message = message
        self.destinationWarning = destinationWarning
        self.goingTo = goingTo
        self.performSend = send
        self.performSettle = settle
        self.loadSignature = loadSignature
        self.clock = clock
        self.everySecond = everySecond
        // Opening a sheet never opens a browser, so this ask may not sign in.
        askForSignature(mayAskToSignIn: false)
    }

    var secondsSending: Int? {
        guard case .working(let since) = state else { return nil }
        return max(0, Int(clock().timeIntervalSince(since)))
    }

    /// What the sheet says under the box while the message is empty, or nil.
    var whyMessageIsWaiting: String? {
        message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? InvoiceMail.emptyMessage : nil
    }

    /// The one thing Send is waiting on, or nil when it may be pressed.
    var whySendIsWaiting: String? {
        if let whyMessageIsWaiting { return whyMessageIsWaiting }
        if copyTo.isWaiting { return CopyTo.notAnAddress }
        switch signature {
        case .loading: return InvoiceMail.waitingOnSignature
        case .didNotLoad: return InvoiceMail.signatureDidNotLoad
        case .loaded: return nil
        }
    }

    var whyNobodyCopiedGetsIt: String? {
        destinationWarning == nil || copyTo.copied.isEmpty ? nil : InvoiceMail.nobodyCopiedOnATest
    }

    func finishCopyingTo() { copyTo.finish(goingTo: goingTo) }

    /// What the sheet says under the signature's bars once the asking has gone on
    /// long enough to look stalled, or nil (PRD 52j).
    var signatureStillLoading: String? {
        signature == .loading ? InvoiceMail.stillLoadingSignature(seconds: signatureWaited) : nil
    }

    /// The tick a running app counts a slow ask by.
    static let everyRealSecond: SignatureTick = { try await Task.sleep(for: .seconds(1)) }

    func send() async {
        if case .working = state { return }
        // SEND WAITS ON THE SIGNATURE (PRD 52j), one press at a time: a second
        // press arriving during the wait is the first one again, never a second send.
        guard !waitingToSend else { return }
        finishCopyingTo()
        guard !copyTo.isWaiting else { return }
        approvedCopied = destinationWarning == nil ? copyTo.copied : []
        waitingToSend = true
        await signatureSettled()
        waitingToSend = false
        await performSend(self)
    }

    /// Asks Gmail for the signature again after it did not load (PRD 52k). Dan
    /// pressed this, so this ask may open a browser to sign in.
    func tryLoadingSignatureAgain() {
        guard signature == .didNotLoad else { return }
        askForSignature(mayAskToSignIn: true)
    }

    /// Returns once no ask for the signature is in flight.
    func signatureSettled() async {
        await signatureAsk?.value
    }

    /// Stops an ask still in flight, for a sheet that closed before Gmail answered.
    func stopLoadingSignature() {
        signatureAsk?.cancel()
        signatureCount?.cancel()
    }

    private func askForSignature(mayAskToSignIn: Bool) {
        signatureAsk?.cancel()
        signatureCount?.cancel()
        signature = .loading
        signatureWaited = 0
        let load = loadSignature
        // THE SECONDS ARE READ OFF THE CLOCK, never added up from the ticks: a tick
        // only says when to look, so a late one cannot make the count run slow.
        let asked = clock()
        let count = Task { [weak self, clock, everySecond] in
            while !Task.isCancelled {
                do { try await everySecond() } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.signatureWaited = max(0, Int(clock().timeIntervalSince(asked)))
            }
        }
        signatureCount = count
        signatureAsk = Task { [weak self] in
            let result = await load(mayAskToSignIn)
            count.cancel()
            // A stopped ask answers nothing: its sheet is gone.
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let loaded): self.signature = .loaded(loaded)
            case .failure: self.signature = .didNotLoad
            }
        }
    }

    /// Back to the sheet after a refusal, for another try. Only a refusal: an accepted or
    /// unsettled send is never offered again from here, because sending it again is how a
    /// client gets the invoice twice.
    func tryAgain() {
        if case .refused = state { state = .ready }
    }

    /// Whether Mark unsent is offered once Gmail never answered. Only on the FIRST
    /// send: it says the invoice was not issued, and a reminder or a copy that may not
    /// have gone says nothing about whether the invoice was (ovation#548).
    /// Never for a correction, whose invoice stays sent whatever became of it
    /// (Dan, 2026-12-15); its two answers are on the invoice.
    var offersMarkUnsent: Bool {
        guard kind == nil, correcting == nil, case .couldNotTell = state else { return false }
        return true
    }

    /// What the sheet's outcome is headed once Gmail accepted.
    var sentHeading: String {
        correcting == nil ? (kind?.sentHeading ?? "Sent") : "Corrected invoice sent"
    }

    /// What the sheet says beneath that heading. A reminder or a copy names no
    /// invoice number, because it issues nothing (ovation#548).
    func sentLine(time: String, to recipients: [String], copied: [String] = []) -> String {
        if correcting != nil {
            return InvoiceMail.correctionSentLine(time: time, to: recipients, copied: copied, number: number)
        }
        return kind.map { $0.sentLine(time: time, to: recipients, copied: copied) }
            ?? InvoiceMail.sentLine(time: time, to: recipients, copied: copied, number: number)
    }

    func markNotSent() async {
        guard offersMarkUnsent else { return }
        // LET GO OF THE NUMBER BEFORE THE WRITE, not after it. A Close landing while
        // the settle saves would otherwise find the invoice a draft again and this
        // review still claiming the number, and hand it back (L157). A refused settle
        // loses nothing by it: the invoice is still sent or unsettled, and the
        // allocator refuses to release either.
        numberTakenHere = nil
        if let refusal = await performSettle(self) {
            state = .couldNotTell(refusal)
            return
        }
        state = .ready
    }
}

/// Where the asking of Gmail for the signature has got to (PRD 52i to 52k). Why it
/// did not load is not kept: the sheet says one sentence for every cause, and the
/// load writes the cause to the log.
enum ReviewSignatureState: Equatable {
    case loading
    case loaded(ReviewSignature)
    case didNotLoad
}

/// Where the send has got to. Working, sent, refused and unsettled are visibly different
/// states, and working carries when it started so the sheet can count the seconds and it
/// can never look stalled (PRD 33, the design record's sending states).
enum ReviewSendState: Equatable {
    case ready
    case working(since: Date)
    /// `notRecorded` is why the history will not show a reminder or a copy that went.
    case sent(at: Date, to: [String], copied: [String] = [], notRecorded: String? = nil)
    case refused(String)
    case couldNotTell(String)
}

enum ReviewOpenRefusal: Error, Equatable {
    case noSuchInvoice
    case couldNotNumber(String)
    case couldNotRender(String)
    /// ovation#548. A reminder or a copy asked of an invoice that cannot be sent again.
    case cannotSendAgain(String)
    /// ovation#952. The correction waiting on the invoice cannot be sent, in the
    /// refusing rule's own sentence, which the screen says under the question.
    case correctionCannotGo(String)
    case foundInGmail(String)
    case couldNotReadInvoices(String)

    var sentence: String {
        switch self {
        case .cannotSendAgain(let sentence), .correctionCannotGo(let sentence), .foundInGmail(let sentence):
            return sentence
        case .noSuchInvoice: return "That invoice is no longer there."
        case .couldNotNumber(let detail): return "This invoice could not be given a number, so it cannot be reviewed: \(detail)"
        case .couldNotReadInvoices(let detail):
            return "Ovation could not read its invoices (\(detail)), so there is nothing to review."
        case .couldNotRender(let detail): return "This invoice could not be drawn, so there is nothing to review: \(detail)"
        }
    }
}

/// Why Gmail cannot be had for a send, said at the press.
struct SenderUnavailable: Error, Equatable {
    let sentence: String
}

extension InvoiceMail {
    static let nobodyCopiedOnATest = "Nobody copied here gets this email while sends go to your test address."

    static func message(on page: InvoiceDocument, paidInFull: Bool, shoots: [String],
                        signedBy: String?) -> String {
        let named = shoots.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let what = named.isEmpty ? "The invoice" : "The invoice for " + named.joined(separator: " and ")
        let figure: String
        if paidInFull {
            figure = "It comes to \(page.amountDue) and was \(page.dueLine)."
        } else if page.figures.paid > .zero && page.figures.owed > .zero {
            figure = "It comes to \(PDFText.money(page.figures.total)), and \(page.amountDue) "
                + "is still outstanding, due \(page.dueLine)."
        } else {
            figure = "It comes to \(page.amountDue)" + (page.dueLine.isEmpty ? "." : " and is due \(page.dueLine).")
        }
        return "Hello,\n\n\(what) is attached. \(figure)\n\nThank you" + signOff(signedBy)
    }

    /// ovation#548. The reminder the sheet starts from, which Dan edits in place and
    /// which owes its cold read like every outbound sentence (PRD 41a). Built from the
    /// page's own wording of what is outstanding and when it was due, so the message
    /// and the attachment cannot state two different figures.
    static func reminderMessage(amountDue: String, dueLine: String, shoots: [String],
                                signedBy: String?) -> String {
        let named = shoots.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let what = named.isEmpty ? "the invoice" : "the invoice for " + named.joined(separator: " and ")
        let due = dueLine.isEmpty ? "" : ", and was due \(dueLine)"
        return "Hello,\n\nA reminder about \(what), attached again here. "
            + "\(amountDue) is still outstanding\(due).\n\nThank you" + signOff(signedBy)
    }

    /// ovation#548. The copy the sheet starts from. A paid invoice says it was paid,
    /// in the page's own words; anything else says what it comes to and when it is
    /// due, which is the first send's sentence.
    static func copyMessage(amountDue: String, dueLine: String, paidInFull: Bool, shoots: [String],
                            signedBy: String?) -> String {
        let named = shoots.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let what = named.isEmpty ? "the invoice" : "the invoice for " + named.joined(separator: " and ")
        let figure: String
        if dueLine.isEmpty {
            figure = paidInFull ? "It came to \(amountDue)." : "It comes to \(amountDue)."
        } else {
            figure = paidInFull ? "It came to \(amountDue) and was \(dueLine)."
                                : "It comes to \(amountDue) and is due \(dueLine)."
        }
        return "Hello,\n\nA copy of \(what) is attached. \(figure)\n\nThank you" + signOff(signedBy)
    }

    /// ",\nDan", from the first word of the sending name, or nothing where there is none.
    /// The message's own closing words, which Dan can edit: the signature Gmail holds
    /// goes under the whole message and is not this (PRD 52i).
    private static func signOff(_ signedBy: String?) -> String {
        signedBy?.split(separator: " ").first.map { ",\n\($0)" } ?? ""
    }
}
