import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct CopiedOnASendTests {

    typealias FakeGmail = InvoiceSenderTests.FakeGmail

    private nonisolated static let first = "bookkeeper@cedarhillyo.example"
    private nonisolated static let second = "treasurer@cedarhillyo.example"
    private nonisolated static let test = "second@elsewhere.example"

    private static let toClients = #""destination":"clients""#
    private static func toTest(_ address: String = test) -> String {
        #""destination":"test","testAddress":"\#(address)""#
    }

    enum Email: String, CaseIterable, Sendable {
        case firstSend, reminder, copy, correction

        var kind: InvoiceMailKind? {
            switch self {
            case .firstSend, .correction: return nil
            case .reminder: return .reminder
            case .copy: return .copy
            }
        }

        var recorded: SentMessageKind {
            switch self {
            case .firstSend: return .invoice
            case .reminder: return .reminder
            case .copy: return .copy
            case .correction: return .correction
            }
        }
    }

    @MainActor
    private struct Desk {
        let email: Email
        let container: ModelContainer
        let invoice: PersistentIdentifier
        let reviewer: InvoiceReviewer
        let gmail: FakeGmail
        let settings: URL
        let now: Date

        func open() async throws -> InvoiceReview {
            let opened = email == .correction ? await reviewer.openCorrection(invoice)
                : await reviewer.open(invoice, as: email.kind)
            let review = try opened.get()
            await review.signatureSettled()
            return review
        }

        func reread() throws -> Invoice { try LostSendFixture.reread(invoice, in: container) }

        func recorded() throws -> SentMessage {
            try #require(try reread().orderedSentMessages.last { $0.kind == email.recorded })
        }

        func said() throws -> [String] { InvoiceHistory(try reread(), readOn: .inTheFixturesYear).entries.compactMap(\.more) }
    }

    private static func desk(_ email: Email, destination: String = toClients) async throws -> Desk {
        let container: ModelContainer
        let invoice: PersistentIdentifier
        let now: Date
        switch email {
        case .firstSend:
            (container, invoice) = try OneSentMatchRuleTests.draft()
            now = LostSendFixture.begun
        case .reminder, .copy:
            (container, invoice) = try OneSentMatchRuleTests.sentInvoice()
            now = LostSendFixture.begun
        case .correction:
            let world = try CorrectionWorld()
            let sent = try world.sentInvoice()
            try await world.correctByRemovingTheRehearsal(sent)
            (container, invoice, now) = (world.container, sent.persistentModelID, CorrectionWorld.now)
        }
        let settings = URL.temporaryDirectory.appending(path: "ovation-copied-\(UUID().uuidString).json")
        try write(destination, to: settings)
        let gmail = FakeGmail()
        let reviewer = InvoiceReviewer(
            container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
            foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
            makeSender: { _, _ in .success(SendingRoute(sender: gmail, ready: { nil })) },
            loadSignature: SignatureFixtures.loads, documentsRoot: InvoiceSenderTests.sharedDocuments.root,
            clock: { now })
        return Desk(email: email, container: container, invoice: invoice, reviewer: reviewer, gmail: gmail,
                    settings: settings, now: now)
    }

    private static func write(_ destination: String, to settings: URL) throws {
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example",\#(destination)}"#.utf8).write(to: settings)
    }

    private static func copy(_ addresses: String..., on review: InvoiceReview) {
        for address in addresses { type(address, on: review); review.copyTo.finish(goingTo: review.goingTo) }
    }

    private static func type(_ address: String, on review: InvoiceReview) {
        review.copyTo.addSomeone()
        review.copyTo.type(address)
    }

    @Test("everyone copied is on the email, in what the sheet says went and in the invoice's History, in the same words",
          arguments: Email.allCases)
    func whoIsCopiedIsSentRecordedAndSaid(email: Email) async throws {
        let desk = try await Self.desk(email)
        let review = try await desk.open()
        #expect(review.copyTo.copied.isEmpty)
        Self.copy(Self.first, Self.second, on: review)

        await review.send()

        #expect(desk.gmail.sent.map(\.cc) == [[Self.first, Self.second]])
        #expect(desk.gmail.sent.map(\.to) == [review.goingTo])
        #expect(review.state == .sent(at: desk.now, to: review.goingTo, copied: [Self.first, Self.second]))
        let recorded = try desk.recorded()
        #expect(recorded.recipients == review.goingTo)
        #expect(recorded.copied == [Self.first, Self.second])
        let words = "to \(review.goingTo.joined(separator: ", ")), copied to \(Self.first), \(Self.second)"
        #expect(review.sentLine(time: "3:04 PM", to: review.goingTo, copied: recorded.copied).contains(words))
        #expect(try desk.said().contains(words))
    }

    @Test("Send pressed with an address still in its field sends to it as well", arguments: Email.allCases)
    func anAddressStillInItsFieldGoesToo(email: Email) async throws {
        let desk = try await Self.desk(email)
        let review = try await desk.open()
        Self.copy(Self.first, on: review)
        Self.type(Self.second, on: review)

        await review.send()

        #expect(desk.gmail.sent.map(\.cc) == [[Self.first, Self.second]])
        #expect(review.copyTo.copied == [Self.first, Self.second])
        #expect(try desk.recorded().copied == [Self.first, Self.second])
    }

    @Test("an address that cannot be read stops the send and says which one, until it is fixed or cleared",
          arguments: Email.allCases)
    func anUnreadableAddressStopsTheSend(email: Email) async throws {
        let desk = try await Self.desk(email)
        let review = try await desk.open()
        Self.type("treasurer@cedarhillyo", on: review)
        #expect(review.whySendIsWaiting == nil)

        await review.send()

        #expect(desk.gmail.sent.isEmpty)
        #expect(review.state == .ready)
        #expect(review.copyTo.typed == "treasurer@cedarhillyo")
        #expect(review.whySendIsWaiting
                    == "This is not an email address. Nothing is sent until it is fixed or cleared.")

        review.copyTo.type(Self.second)
        #expect(review.whySendIsWaiting == nil)
        await review.send()
        #expect(desk.gmail.sent.map(\.cc) == [[Self.second]])
    }

    @Test("while sends go to the test address nobody copied is on the email, the record, the sheet or History",
          arguments: Email.allCases)
    func atestSendReachesNobodyCopied(email: Email) async throws {
        let desk = try await Self.desk(email, destination: Self.toTest())
        let review = try await desk.open()
        Self.copy(Self.first, on: review)
        Self.type(Self.second, on: review)

        await review.send()

        #expect(desk.gmail.sent.map(\.to) == [[Self.test]])
        #expect(desk.gmail.sent.map(\.cc) == [[]])
        #expect(review.state == .sent(at: desk.now, to: [Self.test], copied: []))
        #expect(try desk.recorded().copied.isEmpty)
        #expect(try !desk.said().contains { $0.contains("copied") || $0.contains("cedarhillyo") })
    }

    @Test("a sheet opened for the test address never copies anybody once the settings name the clients",
          arguments: Email.allCases)
    func theSettingsChangingSendsNothing(email: Email) async throws {
        let desk = try await Self.desk(email, destination: Self.toTest("booker@client.example"))
        if email != .correction { try Self.leaveOneAddress(on: desk) }
        let review = try await desk.open()
        Self.copy(Self.first, on: review)
        try Self.write(Self.toClients, to: desk.settings)

        await review.send()

        #expect(desk.gmail.sent.isEmpty)
        #expect(review.state == .refused(InvoiceMail.recipientsChanged))
    }

    private static func leaveOneAddress(on desk: Desk) throws {
        let context = desk.container.mainContext
        try context.fetch(FetchDescriptor<Client>()).first?.setEmail("booker@client.example")
        try context.save()
    }

    @Test("a refused send keeps who was copied for Try again, and the next sheet opens with nobody",
          arguments: Email.allCases)
    func tryAgainKeepsWhoWasCopied(email: Email) async throws {
        let desk = try await Self.desk(email)
        desk.gmail.answer = .refuses(GmailSendError.api("the daily limit was reached"))
        let review = try await desk.open()
        Self.copy(Self.first, Self.second, on: review)

        await review.send()
        guard case .refused = review.state else { Issue.record("expected a refusal, got \(review.state)"); return }
        #expect(try await desk.open().copyTo.copied.isEmpty)
        review.tryAgain()
        #expect(review.copyTo.copied == [Self.first, Self.second])

        desk.gmail.answer = .accepts
        await review.send()
        #expect(desk.gmail.sent.last?.cc == [Self.first, Self.second])
        #expect(try desk.recorded().copied == [Self.first, Self.second])
    }

    private static func lost(_ email: Email) async throws -> (Desk, StandInGmail.Message) {
        let desk = try await Self.desk(email)
        desk.gmail.answer = .neverAnswers(URLError(.timedOut))
        let review = try await desk.open()
        copy(first, second, on: review)
        await review.send()
        guard case .couldNotTell = review.state else {
            Issue.record("expected could not tell, got \(review.state)")
            throw CancellationError()
        }
        let mail = try #require(desk.gmail.sent.first)
        return (desk, StandInGmail.Message(id: "lost", at: desk.now.addingTimeInterval(20), to: mail.to, cc: mail.cc,
                                           subject: mail.subject, messageID: "<lost@messages.example>",
                                           pdf: mail.attachments.first?.filename))
    }

    private static func look(at messages: [StandInGmail.Message], on desk: Desk) async {
        await OneSentMatchRuleTests.look(desk.container, StandInGmail(messages), at: desk.now.addingTimeInterval(7_200))
    }

    @Test("a send whose answer was lost is found in the Sent folder and recorded with who was copied",
          arguments: Email.allCases)
    func alostSendIsFoundWithWhoWasCopied(email: Email) async throws {
        let (desk, sent) = try await Self.lost(email)
        var withoutThem = sent
        withoutThem.cc = nil
        await Self.look(at: [withoutThem], on: desk)
        #expect(try !desk.reread().orderedSentMessages.contains { $0.gmailMessageID == "lost" })

        await Self.look(at: [sent], on: desk)

        let found = try desk.recorded()
        #expect(found.gmailMessageID == "lost")
        #expect(found.establishedBy == .foundInTheMailbox)
        #expect(found.copied == [Self.first, Self.second])
        #expect(try desk.said().contains { $0.contains("copied to \(Self.first), \(Self.second)") })
    }

    @Test("a first send marked unsent is still found with who was copied")
    func amarkedUnsentSendIsFoundWithWhoWasCopied() async throws {
        let (desk, sent) = try await Self.lost(.firstSend)
        try await SendSettler(modelContainer: desk.container).markNotSent(desk.invoice)
        #expect(try desk.reread().unsentAnswers.map(\.copied) == [[Self.first, Self.second]])

        await Self.look(at: [sent], on: desk)

        #expect(try desk.recorded().copied == [Self.first, Self.second])
    }

    @Test("a send Dan says is the one the client has is recorded with who was copied")
    func theSendDanNamesKeepsWhoWasCopied() async throws {
        let (desk, sent) = try await Self.lost(.firstSend)
        try await SendSettler(modelContainer: desk.container).markNotSent(desk.invoice)
        let answer = try #require(try desk.reread().unsentAnswers.first)
        let settler = WhichSendSettler(
            container: desk.container, mailbox: { .readable(StandInGmail([sent])) }, saySignedOut: {},
            firstSendsAreLookedFor: { true }, now: { desk.now.addingTimeInterval(7_200) },
            sleep: { try await Task.sleep(for: $0) })

        #expect(await settler.clientHas(answer.id, on: desk.invoice) == nil)

        let recorded = try desk.recorded()
        #expect(recorded.gmailMessageID == "lost")
        #expect(recorded.copied == [Self.first, Self.second])
    }

    @Test("a correction Dan says went out is recorded with who was copied")
    func acorrectionOnDansWordKeepsWhoWasCopied() async throws {
        let (desk, _) = try await Self.lost(.correction)

        #expect(await desk.reviewer.correctionWentOut(desk.invoice) == nil)

        let recorded = try desk.recorded()
        #expect(recorded.establishedBy == .danSaidSo)
        #expect(recorded.copied == [Self.first, Self.second])
    }

    @Test("the senders send nothing where who is copied is not who was approved", arguments: Email.allCases,
          [[], [first], [first, second, test]])
    func thesendersCheckWhoIsCopied(email: Email, approved: [String]) async throws {
        let desk = try await Self.desk(email)
        let review = try await desk.open()
        let page = try review.presenter.rendered()
        let settings = try SendingSettings.read(from: desk.settings, launch: .beforeAnyFixture, at: desk.now).get()
        let route = SendingRoute(sender: desk.gmail, ready: { nil })
        let asked = [Self.first, Self.second]
        let documents = InvoiceSenderTests.sharedDocuments.root
        let now = desk.now

        let outcome: InvoiceSendOutcome
        if let correcting = review.correcting {
            outcome = await CorrectionSender(modelContainer: desk.container).send(
                desk.invoice, render: page, charging: correcting.charges, correctedOn: correcting.correctedOn,
                message: review.message, settings: settings, footer: .fixed, launch: .beforeAnyFixture,
                approvedRecipients: review.goingTo, copying: asked, approvedCopied: approved, through: route,
                keepingIn: documents, clock: { now })
        } else if let kind = email.kind {
            outcome = await InvoiceSender(modelContainer: desk.container).resend(
                desk.invoice, as: kind, render: page, message: review.message, settings: settings, footer: .fixed,
                launch: .beforeAnyFixture, approvedRecipients: review.goingTo, copying: asked,
                approvedCopied: approved, kindHasPassed: true, through: route, keepingIn: documents, clock: { now })
        } else {
            outcome = await InvoiceSender(modelContainer: desk.container).send(
                desk.invoice, render: page, message: review.message, settings: settings, footer: .fixed,
                launch: .beforeAnyFixture, approvedRecipients: review.goingTo, copying: asked,
                approvedCopied: approved, foundNotRecorded: { _, _ in nil }, through: route, keepingIn: documents,
                clock: { now })
        }

        #expect(outcome == .refused(InvoiceMail.recipientsChanged))
        #expect(desk.gmail.sent.isEmpty)
    }

    @Test("an address the email already goes to is not copied as well, and the email still goes", arguments: Email.allCases)
    func anAddressUnderGoingToIsNotCopied(email: Email) async throws {
        let desk = try await Self.desk(email)
        let review = try await desk.open()
        let already = try #require(review.goingTo.first)

        Self.type(already.uppercased(), on: review)
        review.finishCopyingTo()
        #expect(review.copyTo.copied.isEmpty)
        #expect(review.copyTo.typed == nil)

        Self.type(already, on: review)
        await review.send()

        #expect(review.state == .sent(at: desk.now, to: review.goingTo, copied: []))
        #expect(desk.gmail.sent.map(\.cc) == [[]])
    }

    @Test("of two sends begun at the same moment, the answer found is the one that copied the same people",
          arguments: [[first], [second]])
    func ananswerIsTheOneThatCopiedTheSamePeople(copied: [String]) throws {
        let (container, id) = try OneSentMatchRuleTests.draft()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        func attempt(copying: [String]) -> SendAttempt {
            SendAttempt(destination: ["booker@client.example"], copied: copying, wasRedirected: false,
                        renderSHA256: "r", startedAt: LostSendFixture.begun, document: nil)
        }
        for people in [[Self.first], [Self.second]] {
            UnsentAnswer.record(.invoice, clearing: attempt(copying: people), on: invoice, in: context)
        }
        try context.save()

        #expect(invoice.unsentAnswers.count == 2)
        #expect(invoice.answer(clearing: attempt(copying: copied))?.copied == copied)
        #expect(invoice.answer(clearing: attempt(copying: [])) == nil)
    }

    @Test("the row says a copied person gets nothing while sends go to the test address, and only then")
    func therowSaysATestReachesNobodyCopied() async throws {
        let redirected = try await Self.desk(.firstSend, destination: Self.toTest()).open()
        #expect(redirected.whyNobodyCopiedGetsIt == nil)
        Self.type(Self.first, on: redirected)
        #expect(redirected.whyNobodyCopiedGetsIt == nil)
        redirected.copyTo.finish(goingTo: redirected.goingTo)
        #expect(redirected.whyNobodyCopiedGetsIt
                    == "Nobody copied here gets this email while sends go to your test address.")

        let real = try await Self.desk(.firstSend).open()
        Self.copy(Self.first, on: real)
        #expect(real.whyNobodyCopiedGetsIt == nil)
    }
}
