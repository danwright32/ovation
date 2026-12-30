import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct FoundAfterMarkUnsentTests {

    private static let begun = Date(timeIntervalSince1970: 1_794_531_600)
    private static let foundAt = begun.addingTimeInterval(20)
    private static let recipients = ["booker@client.example"]
    private static let settings = SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example",
                                                  destination: .clients)

    private struct NoAnswer: Error {}
    private struct DiskFull: Error {}

    @Test("a first send found after its draft was changed keeps what the page charged, and the change waits as a correction")
    func alaterChangeBecomesACorrection() async throws {
        let (container, id) = try await Self.markedUnsent()
        let sent = try Self.reread(id, in: container).charges
        try await Self.addALine("Rush delivery", in: container, to: id)
        let wanted = try Self.reread(id, in: container).charges

        #expect(try await Self.find(in: container) == .recorded)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Self.foundAt))
        #expect(invoice.charges == sent)
        #expect(invoice.correction?.charges == wanted)
        #expect(invoice.correction?.sentStatus == .notSent)
        #expect(wanted.lines.count == sent.lines.count + 1)
    }

    @Test("a first send found with nothing changed since leaves no correction")
    func nothingChangedLeavesNoCorrection() async throws {
        let (container, id) = try await Self.markedUnsent()

        #expect(try await Self.find(in: container) == .recorded)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.correction == nil)
        #expect(!invoice.wasFoundWithoutItsCharges)
    }

    @Test("the invoice's own message says the figures the page that went said")
    func theMessageCarriesTheFigures() async throws {
        let (container, id) = try await Self.markedUnsent()
        let figures = try #require(SentFigures(of: try Self.reread(id, in: container)))
        try await Self.addALine("Rush delivery", in: container, to: id)

        _ = try await Self.find(in: container)

        #expect(try Self.reread(id, in: container).orderedSentMessages.map(\.figures) == [figures])
    }

    @Test("a client whose tax status changed after Mark unsent leaves the found invoice taxed as its page was")
    func theTaxStatusIsThePages() async throws {
        let (container, id) = try await Self.markedUnsent()
        let client = try #require(try Self.reread(id, in: container).client).persistentModelID
        try await ClientTaxStatusWriter(modelContainer: container).setTaxStatus(.exempt, on: client)

        _ = try await Self.find(in: container)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.taxStatusCharged == .notExempt)
        #expect(invoice.correction == nil)
    }

    @Test("a send never answered and never marked unsent is found with its figures, and no correction")
    func aNeverAnsweredSendKeepsItsFigures() async throws {
        let (container, id) = try await Self.lost()
        let figures = try #require(SentFigures(of: try Self.reread(id, in: container)))

        #expect(try await Self.find(in: container) == .recorded)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.orderedSentMessages.map(\.figures) == [figures])
        #expect(invoice.correction == nil)
        #expect(!invoice.wasFoundWithoutItsCharges)
    }

    @Test("looking twice records one message and one correction")
    func findingTwiceChangesNothing() async throws {
        let (container, id) = try await Self.markedUnsent()
        try await Self.addALine("Rush delivery", in: container, to: id)
        let recorder = SentFolderRecorder(modelContainer: container)
        let lost = try #require(try await recorder.lostSendsToCheck().first)

        async let first = recorder.settleSend(lost, foundAt: Self.foundAt, gmailMessageID: "m1", now: Self.foundAt)
        async let second = SentFolderRecorder(modelContainer: container)
            .settleSend(lost, foundAt: Self.foundAt, gmailMessageID: "m1", now: Self.foundAt)
        let outcomes = try await [first, second]

        #expect(outcomes.filter { $0 == .recorded }.count == 1)
        #expect(outcomes.filter { $0 == .nothingToSettle }.count == 1)
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<SentMessage>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<InvoiceCorrection>()) == 1)
        #expect(try Self.reread(id, in: container).orderedSentMessages.count == 1)
    }

    @Test("a find whose save fails leaves the draft with every change, and the next look finishes it")
    func afailedSaveLosesNothing() async throws {
        let (container, id) = try await Self.markedUnsent()
        let sent = try Self.reread(id, in: container).charges
        try await Self.addALine("Rush delivery", in: container, to: id)
        let wanted = try Self.reread(id, in: container).charges
        let lost = try #require(try await SentFolderRecorder(modelContainer: container).lostSendsToCheck().first)

        await #expect(throws: DiskFull.self) {
            try await InvoiceSender(modelContainer: container)
                .settleFoundInTheMailbox(lost, as: lost.mail.asGmailHoldsIt(at: Self.foundAt), weighedAgainst: [], now: Self.foundAt,
                                         save: { _ in throw DiskFull() })
        }

        let draft = try Self.reread(id, in: container)
        #expect(draft.sentStatus == .notSent)
        #expect(draft.charges == wanted)
        #expect(draft.correction == nil)
        #expect(try await Self.find(in: container) == .recorded)
        #expect(try Self.reread(id, in: container).charges == sent)
        #expect(try Self.reread(id, in: container).correction?.charges == wanted)
    }

    @Test("a line taken off after Mark unsent is back on the found invoice, and off in the correction")
    func aremovedLineComesBack() async throws {
        let (container, id) = try Self.draft()
        try await Self.addALine("Gallery prints", in: container, to: id)
        _ = await Self.send(id, in: container, gmail: .init(.failure(NoAnswer()), meanwhile: {}))
        try await SendSettler(modelContainer: container).markNotSent(id)
        let sent = try Self.reread(id, in: container).charges
        let line = try #require(try Self.reread(id, in: container).orderedLineItems.last).persistentModelID
        try await InvoiceLineWriter(modelContainer: container).removeLine(line, on: .stamping(Self.begun))

        #expect(try await Self.find(in: container) == .recorded)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.charges == sent)
        #expect(sent.lines.map(\.summary).contains("Gallery prints"))
        #expect(invoice.correction?.charges.lines.map(\.summary) == sent.lines.map(\.summary).filter { $0 != "Gallery prints" })
    }

    @Test("Gmail's own late answer after Mark unsent keeps the page's charges and leaves the change waiting too")
    func alateAcceptanceKeepsTheChange() async throws {
        let (container, id) = try Self.draft()
        let sent = try Self.reread(id, in: container).charges
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(.success(Self.receipt("m1"))) {
            try await SendSettler(modelContainer: container).markNotSent(id)
            try await Self.addALine("Rush delivery", in: container, to: id)
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        let invoice = try Self.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .ovationSentIt, at: Self.begun))
        #expect(invoice.charges == sent)
        #expect(invoice.correction?.charges.lines.map(\.summary).contains("Rush delivery") == true)
        #expect(invoice.orderedSentMessages.count == 1)
    }

    @Test("a late answer naming no Gmail id, for a send marked unsent before another went, is still recorded")
    func anIDlessLateAnswerIsRecorded() async throws {
        let (container, id) = try Self.draft()
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(.success(Self.receipt(nil))) {
            try await SendSettler(modelContainer: container).markNotSent(id)
            _ = await Self.send(id, in: container, at: Self.begun.addingTimeInterval(60),
                                gmail: .init(.success(Self.receipt("m2")), meanwhile: {}))
        }

        _ = await Self.send(id, in: container, gmail: gmail)

        #expect(gmail.failure == nil)
        let ids = try Self.reread(id, in: container).orderedSentMessages.map(\.gmailMessageID)
        #expect(Set(ids) == [nil, "m2"])
        #expect(ids.count == 2)
    }

    @Test("a second send Gmail accepts naming no id, after the first one's late answer made the invoice sent, is still recorded")
    func anIDlessSecondSendIsRecorded() async throws {
        let (container, id) = try Self.draft()
        let (reached, gmailHasTheFirst) = AsyncStream.makeStream(of: Void.self)
        let (held, answerTheFirst) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            await Self.send(id, in: container, gmail: .init(.success(Self.receipt("m1"))) {
                gmailHasTheFirst.finish()
                for await _ in held {}
            })
        }
        Task { _ = await first.value; gmailHasTheFirst.finish() }
        for await _ in reached {}
        try await SendSettler(modelContainer: container).markNotSent(id)

        _ = await Self.send(id, in: container, at: Self.begun.addingTimeInterval(60),
                            gmail: .init(.success(Self.receipt(nil))) {
                                answerTheFirst.finish()
                                _ = await first.value
                            })

        let rows = try Self.reread(id, in: container).orderedSentMessages
        #expect(Set(rows.map(\.gmailMessageID)) == ["m1", nil])
        #expect(rows.count == 2)
    }

    @Test("a send that kept no charges is found as it stands, says so until a correction is sent, and has no correction")
    func asendWithNoChargesKeptSaysSo() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: container)
        try await LostSendFixture.markUnsent(id, in: container)

        _ = try await Self.find(in: container)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.wasFoundWithoutItsCharges)
        #expect(invoice.correction == nil)
        func said(on day: String) throws -> String? {
            InvoiceScreenPresenter(invoice: invoice, footer: .fixed, launch: .beforeAnyFixture,
                                   today: try #require(BusinessCalendar.day(forKey: day)), documentsRoot: nil)
                .foundWithoutItsCharges?.says
        }
        #expect(try said(on: "2026-12-31")?.contains("it did go out on 12 Nov. ") == true)
        #expect(try said(on: "2027-01-01")?.contains("it did go out on 12 Nov 2026. ") == true)

        let context = ModelContext(container)
        let writing = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let corrected = SentMessage(kind: .correction, recipients: Self.recipients, copied: [],
                                    sentAt: Self.foundAt.addingTimeInterval(60), subject: nil, gmailThreadID: nil,
                                    messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        corrected.appliedAt = Self.foundAt.addingTimeInterval(60)
        context.insert(corrected)
        corrected.invoice = writing
        #expect(!writing.wasFoundWithoutItsCharges)
    }

    @Test("a page rendered before its draft was changed is not sent, and the draft is left as it is, whenever it changed",
          arguments: [true, false])
    func anOutOfDatePageIsNotSent(changedBeforeThePress: Bool) async throws {
        let (container, id) = try Self.draft()
        let page = try Self.render(id, in: container)
        let asks = Asks()
        if changedBeforeThePress { try await Self.addALine("Rush delivery", in: container, to: id) }

        let outcome = await Self.send(id, in: container, render: page, ready: {
            asks.count += 1
            if !changedBeforeThePress { try? await Self.addALine("Rush delivery", in: container, to: id) }
        }, gmail: .init(.failure(NoAnswer())) { await asks.reachedGmail() })

        #expect(outcome == .refused(InvoiceMail.invoiceChanged))
        #expect(!asks.gmailWasReached)
        #expect(asks.count == (changedBeforeThePress ? 0 : 1))
        let left = try Self.reread(id, in: container)
        #expect(left.sentStatus == .notSent)
        #expect(left.chargesOfTheSend == nil)
        #expect(left.lineItems.contains { $0.summary == "Rush delivery" })
    }

    @Test("referral hours put on the draft after Mark unsent go back, because a correction holds none")
    func laterReferralHoursGoBack() async throws {
        let (container, id) = try await Self.markedUnsent()
        let context = ModelContext(container)
        let writing = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let client = try #require(writing.client)
        writing.referralCredit = ReferralCredit(hours: Hours(hundredths: 100), at: writing.hourlyRate, earnedFrom: nil)
        try ReferralLedger.recordSpend(Hours(hundredths: 100), by: client, onInvoice: writing.id,
                                       on: .stamping(Self.begun), in: context)
        try context.save()

        #expect(try await Self.find(in: container) == .recorded)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.referralCredit == nil)
        #expect(try await ReferralLedger(modelContainer: container).spendStanding(onInvoice: invoice.id) == .zero)
    }

    @Test("a discount and a referral credit taken off after Mark unsent are back on the found invoice, with the hours spent again")
    func whatCameOffTheFiguresComesBack() async throws {
        let (container, id) = try Self.draft()
        let context = ModelContext(container)
        let writing = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let client = try #require(writing.client)
        writing.discount = try #require(Discount(percentBasisPoints: 1_000))
        writing.referralCredit = ReferralCredit(hours: Hours(hundredths: 50), at: writing.hourlyRate, earnedFrom: nil)
        try ReferralLedger.recordSpend(Hours(hundredths: 50), by: client, onInvoice: writing.id,
                                       on: .stamping(Self.begun), in: context)
        try context.save()
        let sent = try Self.reread(id, in: container).charges
        _ = await Self.send(id, in: container, gmail: .init(.failure(NoAnswer()), meanwhile: {}))
        try await SendSettler(modelContainer: container).markNotSent(id)
        let ledger = ReferralLedger(modelContainer: container)
        try await InvoiceReferralCreditWriter(modelContainer: container).removeReferralCredit(on: id, on: .stamping(Self.begun))
        try await InvoiceDiscountWriter(modelContainer: container).setDiscount(nil, on: id)
        let invoiceID = try Self.reread(id, in: container).id
        #expect(try await ledger.spendStanding(onInvoice: invoiceID) == .zero)

        #expect(try await Self.find(in: container) == .recorded)

        let invoice = try Self.reread(id, in: container)
        #expect(invoice.charges == sent)
        #expect(invoice.discount?.percentBasisPoints == 1_000)
        #expect(invoice.referralCredit?.hours == Hours(hundredths: 50))
        #expect(try await ledger.spendStanding(onInvoice: invoiceID) == Hours(hundredths: -50))
        #expect(invoice.correction?.charges.discount == nil)
        #expect(invoice.correction?.charges.taxStatus == sent.taxStatus)
    }

    @Test("a draft put under another client after Mark unsent is not recorded as that client's invoice")
    func anotherClientIsNotRecorded() async throws {
        let (container, id) = try await Self.markedUnsent()
        let context = ModelContext(container)
        let other = Client(name: "Harbor Players", taxStatus: .notExempt)
        context.insert(other)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id }).client = other
        try context.save()

        await #expect(throws: FirstSendRefusal.wentToAnotherClient) { try await Self.find(in: container) }
        #expect(try Self.reread(id, in: container).sentStatus == .notSent)
    }

    @Test("a draft marked unsent that Gmail shows went out is not sent again while that cannot be recorded, whenever the check finds it",
          arguments: [0, 1])
    func aFoundDraftIsNotSentAgain(asksBeforeItIsFound: Int) async throws {
        let (container, id) = try await Self.markedUnsent()
        let asks = Asks()
        let gmail = LateGmailAnswerTests.GmailAnsweringLate(.success(Self.receipt("m2"))) { await asks.reachedGmail() }

        let outcome = await Self.send(id, in: container, at: Self.begun.addingTimeInterval(7_200), foundNotRecorded: { _, _ in
            asks.count += 1
            return asks.count > asksBeforeItIsFound ? FoundSend(at: Self.foundAt) : nil
        }, gmail: gmail)

        #expect(outcome == .refused(FoundNotRecorded.band(number: 1_123, foundAt: Self.foundAt,
                                                               readOn: .stamping(Self.begun))))
        #expect(!asks.gmailWasReached)
        #expect(try Self.reread(id, in: container).sentStatus == .notSent)
    }

    @MainActor
    private final class Asks {
        var count = 0
        var gmailWasReached = false
        func reachedGmail() { gmailWasReached = true }
    }

    private static func receipt(_ gmailMessageID: String?) -> SentReceipt {
        SentReceipt(threadId: "thread-1", messageID: "<first@messages.example>", gmailMessageID: gmailMessageID)
    }

    private static func find(in container: ModelContainer) async throws -> InvoiceSender.FoundOutcome {
        let recorder = SentFolderRecorder(modelContainer: container)
        let lost = try #require(try await recorder.lostSendsToCheck().first)
        return try await recorder.settleSend(lost, foundAt: foundAt, gmailMessageID: "m1", now: foundAt)
    }

    private static func lost() async throws -> (ModelContainer, PersistentIdentifier) {
        let (container, id) = try draft()
        _ = await send(id, in: container, gmail: .init(.failure(NoAnswer()), meanwhile: {}))
        guard case .attempting = try reread(id, in: container).sentStatus else {
            Issue.record("the send did not end without an answer")
            return (container, id)
        }
        return (container, id)
    }

    private static func markedUnsent() async throws -> (ModelContainer, PersistentIdentifier) {
        let (container, id) = try await lost()
        try await SendSettler(modelContainer: container).markNotSent(id)
        return (container, id)
    }

    private static func draft() throws -> (ModelContainer, PersistentIdentifier) {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        let invoice = try InvoiceFixtures.invoice("Ordinary", in: context)
        invoice.client?.setEmail(recipients[0])
        invoice.number = 1_123
        for shoot in invoice.shoots {
            shoot.shotFrom = ClockTime("19:00")
            shoot.shotUntil = ClockTime("20:00")
        }
        try context.save()
        return (container, invoice.persistentModelID)
    }

    private static func addALine(_ name: String, in container: ModelContainer, to id: PersistentIdentifier) async throws {
        let context = ModelContext(container)
        let type = ServiceType(name: name, role: .ordinary, defaultUnitAmount: nil)
        context.insert(type)
        try context.save()
        _ = try await InvoiceLineWriter(modelContainer: container)
            .addLine(ofType: type.persistentModelID, amount: Money(dollars: 80), to: id, on: .stamping(begun))
    }

    private static func reread(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Invoice {
        try LostSendFixture.reread(id, in: container)
    }

    private static func render(_ id: PersistentIdentifier, in container: ModelContainer) throws -> RenderedInvoice {
        let document = try InvoiceDocument(invoice: reread(id, in: container), footer: .fixed)
        let bytes = Data("%PDF-1.7 the one render".utf8)
        return RenderedInvoice(bytes: bytes, sha256: DocumentStore.hash(of: bytes),
                               fingerprint: ReviewSession.fingerprint(of: document),
                               chargedUnder: document.chargedUnder, figures: document.figures)
    }

    private static func send(_ id: PersistentIdentifier, in container: ModelContainer, at moment: Date = begun,
                             render page: RenderedInvoice? = nil,
                             foundNotRecorded: @escaping SendFound = { _, _ in nil },
                             ready: @escaping @MainActor () async -> Void = {},
                             gmail: LateGmailAnswerTests.GmailAnsweringLate) async -> InvoiceSendOutcome {
        guard let rendered = try? page ?? render(id, in: container) else {
            Issue.record("the page could not be made")
            return .refused("no page")
        }
        return await InvoiceSender(modelContainer: container).send(
            id, render: rendered, message: "Hello,\n\nThe invoice is attached.\n\nDan", settings: settings,
            footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: recipients,
            copying: [], approvedCopied: [], foundNotRecorded: foundNotRecorded,
            through: SendingRoute(sender: gmail, ready: {
                await ready()
                return nil
            }),
            keepingIn: InvoiceSenderTests.sharedDocuments.root, clock: { moment })
    }
}
