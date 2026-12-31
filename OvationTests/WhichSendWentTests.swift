import Foundation
import SwiftData
import Testing

@MainActor
struct WhichSendWentTests {

    private static let begun = HeldAsSentTests.begun
    private static let day = HeldAsSentTests.day
    private static let foundAt = begun.addingTimeInterval(20)
    private static let pressedAt = begun.addingTimeInterval(7_300)
    private static let subject = "Invoice 1123, Side by Side concert and Side by Side matinee"

    private static func email(_ id: String = "m1", at moment: Date = foundAt, subject: String = subject) -> StandInGmail.Message {
        .init(id: id, thread: "thread-\(id)", at: moment, to: ["booker@client.example"], subject: subject,
              messageID: "<\(id)@messages.example>", pdf: InvoiceMail.filename(number: 1_123))
    }

    @MainActor
    private final class TwoSends {
        let world: HeldAsSentTests.World
        let problems: ProblemsStore
        let earlier: InvoiceCharges
        let later: InvoiceCharges
        let totals: [Money?]

        init(sentAgainAfter seconds: TimeInterval = 10, journal: InMemoryProblemsJournal = InMemoryProblemsJournal(),
             looked: Bool = true) async throws {
            world = try await HeldAsSentTests.World()
            problems = ProblemsStore(journal: journal)
            earlier = try world.invoice().charges
            let first = SentFigures(of: try world.invoice())?.total
            _ = try await InvoiceLineWriter(modelContainer: world.container)
                .addLine(ofType: world.prints, amount: Money(dollars: 80), to: world.id, on: WhichSendWentTests.day)
            later = try world.invoice().charges
            totals = [first, SentFigures(of: try world.invoice())?.total]
            try await world.sendAgainMarkedUnsent(at: WhichSendWentTests.begun.addingTimeInterval(seconds))
            if looked { await world.look(problems) }
        }

        func which() throws -> WhichSend {
            let invoice = try world.invoice()
            let found = try #require(problems.open.foundNotRecorded(.invoice, for: invoice.id))
            return try #require(WhichSend(invoice, found: found, readOn: WhichSendWentTests.day))
        }

        func settler(_ mailbox: SentFolderMailbox = .readable(StandInGmail([email()])), lookedFor: Bool = true,
                     signedOut: @escaping @MainActor () -> Void = {},
                     sleep: @escaping SentFolderCheck.Sleep = { try await Task.sleep(for: $0) }) -> WhichSendSettler {
            WhichSendSettler(container: world.container, mailbox: { mailbox }, saySignedOut: signedOut,
                             firstSendsAreLookedFor: { lookedFor },
                             now: { WhichSendWentTests.pressedAt }, sleep: sleep)
        }

        func nothingWasRecorded() throws -> Bool {
            let invoice = try world.invoice()
            return invoice.sentStatus == .notSent && invoice.everySentMessageRow.isEmpty && invoice.correction == nil
                && invoice.charges == later && invoice.unsentAnswers.allSatisfy { $0.foundAt == nil }
        }
    }

    @Test("the invoice offers the client's held money only once Dan has said which send went")
    func heldMoneyWaitsForTheAnswer() async throws {
        let two = try await TwoSends()
        let context = ModelContext(two.world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>())
            .first { client in client.invoices.contains { $0.persistentModelID == two.world.id } })
        context.insert(Payment(client: client, amount: Money(dollars: 50), method: .zelle, receivedOn: Self.day))
        try context.save()
        func offer() throws -> String? {
            let invoice = try two.world.invoice()
            let found = two.problems.open.foundNotRecorded(.invoice, for: invoice.id)
            return InvoiceScreenPresenter(
                invoice: invoice, footer: .fixed, launch: .beforeAnyFixture, today: Self.day, documentsRoot: nil,
                firstSendFacts: .init(numbersShared: [], foundNotRecorded: found, firstSendsAreLookedFor: true))
                .money.first { $0.offersHeld != nil }?.offersHeld?.word
        }

        #expect(try offer() == nil)

        #expect(await two.settler().clientHas(try two.which().sends[1].id, on: two.world.id) == nil)
        await two.world.look(two.problems)
        #expect(try offer() == "Use it")
    }

    @Test("held money already on the invoice follows the total the answer leaves, and the client keeps the rest",
          arguments: [0, 1])
    func heldMoneyFollowsTheAnswer(place: Int) async throws {
        let two = try await TwoSends()
        let context = ModelContext(two.world.container)
        let client = try #require(try context.fetch(FetchDescriptor<Client>())
            .first { client in client.invoices.contains { $0.persistentModelID == two.world.id } })
        let received = Money(dollars: 5_000)
        context.insert(Payment(client: client, amount: received, method: .zelle, receivedOn: Self.day))
        try context.save()
        let allocator = PaymentAllocator(modelContainer: two.world.container)
        try await allocator.placeHeldMoney(on: Self.day)
        let sends = try two.which().sends
        let latest = try #require(sends[1].total)
        #expect(try two.world.invoice().client?.moneyHeld == received - latest)

        #expect(await two.settler().clientHas(sends[place].id, on: two.world.id) == nil)
        try await allocator.placeHeldMoney(on: Self.day)

        let invoice = try two.world.invoice()
        let answered = try #require(sends[place].total)
        #expect(invoice.sentStatus.wasSent)
        #expect(invoice.amountPaid == answered)
        #expect(invoice.client?.moneyHeld == received - answered)
    }

    @Test("the problem names the sends the email could be, and says so again after a relaunch")
    func theProblemNamesTheSends() async throws {
        let journal = InMemoryProblemsJournal()
        let two = try await TwoSends(journal: journal)
        let answers = try two.world.invoice().unsentAnswers.sorted { $0.startedAt < $1.startedAt }.map(\.id)

        let invoice = try two.world.invoice().id
        #expect(two.problems.open.foundNotRecorded(.invoice, for: invoice) == FoundSend(at: Self.foundAt, couldBe: answers))
        let relaunched = ProblemsStore(journal: journal)
        relaunched.load(now: Self.pressedAt)
        #expect(relaunched.open.foundNotRecorded(.invoice, for: invoice) == FoundSend(at: Self.foundAt, couldBe: answers))
    }

    @Test("a problem raised before it named the sends is replaced by the one that does, never kept beside it")
    func theOlderProblemGoes() async throws {
        let two = try await TwoSends(looked: false)
        let old = FoundNotRecorded(email: .invoice, id: try two.world.invoice().id, number: 1_123, client: nil, foundAt: Self.foundAt)
        _ = two.problems.raise(kind: .foundSendNotRecorded, subject: old.subject, sentence: "It could not be recorded.",
                               now: Self.pressedAt, ifOpenAndRead: .updateQuietly)

        await two.world.look(two.problems)

        #expect(two.problems.open.filter { $0.kind == .foundSendNotRecorded }.count == 1)
        #expect(try two.which().sends.count == 2)
    }

    @Test("saying the client has one send makes the invoice sent once, with that send's charges, PDF and email, and leaves what changed since as a correction",
          arguments: [0, 1])
    func theAnswerSettlesIt(place: Int) async throws {
        let two = try await TwoSends()
        let sends = try two.which().sends
        #expect(sends.map(\.total) == two.totals)
        #expect(Set(two.totals).count == 2)
        let answer = try #require(try two.world.invoice().unsentAnswers.first { $0.id == sends[place].id })
        let kept = try #require(answer.document)

        #expect(await two.settler().clientHas(sends[place].id, on: two.world.id) == nil)

        let invoice = try two.world.invoice()
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Self.foundAt))
        #expect(invoice.charges == (place == 0 ? two.earlier : two.later))
        #expect(invoice.correction?.charges == (place == 0 ? two.later : nil))
        let message = try #require(invoice.everySentMessageRow.first)
        #expect(invoice.everySentMessageRow.count == 1)
        #expect(message.document == kept)
        #expect(message.gmailMessageID == "m1")
        #expect(message.gmailThreadID == "thread-m1")
        #expect(message.messageID == "<m1@messages.example>")
        #expect(message.figures?.total == sends[place].total)
        #expect(invoice.unsentAnswers.filter { $0.foundAt != nil }.map(\.id) == [sends[place].id])

        await two.world.look(two.problems)
        #expect(two.problems.open.filter { $0.kind == .foundSendNotRecorded }.isEmpty)
        #expect(try two.world.invoice().everySentMessageRow.count == 1)
    }

    @Test("the invoice list asks Which went? as soon as the look finds the email, and stops once Dan has said")
    func theListAsksUntilHeSays() async throws {
        let two = try await TwoSends(looked: false)
        let source = InvoiceListSource(over: two.world.container, problems: two.problems, sendsUnderWay: SendsUnderWay(),
                                       sentMatch: .allPassed, now: { Self.pressedAt })
        defer { source.stop() }
        let id = two.world.id
        func word() -> String? { source.list?.bands.flatMap(\.rows).first { $0.invoiceID == id }?.action }
        func until(_ holds: () -> Bool) async throws {
            for _ in 0..<2_000 where !holds() { try await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(word() != "Which went?")

        await two.world.look(two.problems)
        try await until { word() == "Which went?" }
        #expect(word() == "Which went?")

        #expect(await two.settler().clientHas(try two.which().sends[1].id, on: id) == nil)
        await two.world.look(two.problems)
        try await until { word() != "Which went?" }
        #expect(source.list?.bands.flatMap(\.rows).contains { $0.invoiceID == id } == true)
        #expect(word() != "Which went?")
    }

    enum Stopped: String, CaseIterable, CustomTestStringConvertible {
        case signedOut, notSetUp, neverReachesGmail, offline, anError, tookTooLong, gone, notPassed, sharedNumber, twoLooksRead
        var testDescription: String { rawValue }

        var says: String {
            switch self {
            case .signedOut:
                return "Ovation is not signed in to Gmail, so nothing was recorded. Sign in to Gmail, then say which one went."
            case .notSetUp: return "Ovation could not set up its Gmail sign in (no keys), so nothing was recorded."
            case .neverReachesGmail: return "This build of Ovation does not reach Gmail, so nothing was recorded."
            case .offline:
                return "Ovation could not reach Gmail, so nothing was recorded. Check that this Mac is online, then try "
                    + "again."
            case .anError:
                return "Gmail answered Ovation's look in its Sent folder with an error (503), so nothing was recorded. "
                    + "Try again in a few minutes."
            case .tookTooLong: return "Gmail did not answer within a minute, so nothing was recorded. Try again."
            case .gone: return "Gmail's Sent folder shows no email that send could be, so nothing was recorded."
            case .notPassed:
                return "Ovation cannot look for it in Gmail's Sent folder yet. Check Gmail's Sent folder yourself. "
                    + "Nothing was recorded."
            case .sharedNumber:
                return "Another invoice also carries the number 1123, so Ovation cannot tell from Gmail which of them the "
                    + "email was for. Nothing was recorded. Cancel the other invoice first."
            case .twoLooksRead:
                return "Ovation looked in Gmail's Sent folder and could not tell whether the email is there, so nothing "
                    + "was recorded. Check Gmail's Sent folder yourself."
            }
        }
    }

    private actor NeverAnswers: GmailMailboxReading {
        func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
            try await Task.sleep(for: .seconds(3_600))
            return SentFolderSearchPage(messageIDs: [], hasMore: false)
        }
        func message(_ id: String) async throws -> Data { Data() }
    }

    private struct AnswersThen: GmailMailboxReading {
        let gmail: StandInGmail
        let then: @Sendable () throws -> Void
        func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
            try await gmail.search(query, maxResults: maxResults)
        }
        func message(_ id: String) async throws -> Data {
            let read = try await gmail.message(id)
            try then()
            return read
        }
    }

    @Test("an email Gmail shows that can no longer be tied to the send named records nothing, and says so")
    func theSendStoppedWaitingMeanwhile() async throws {
        let two = try await TwoSends()
        let told = try #require(try two.which().sends.first).id
        let container = two.world.container
        let mailbox = AnswersThen(gmail: StandInGmail([Self.email()])) {
            let context = ModelContext(container)
            for answer in try context.fetch(FetchDescriptor<UnsentAnswer>()) where answer.id == told { context.delete(answer) }
            try context.save()
        }

        #expect(await two.settler(.readable(mailbox)).clientHas(told, on: two.world.id)
                == "Gmail shows the email, but Ovation can no longer tell that it is that send, so nothing was recorded.")
        #expect(try two.nothingWasRecorded())
    }

    @Test("an answer given while signed out has the foot say so at once, with its Sign in")
    func signedOutIsSaidAtOnce() async throws {
        let two = try await TwoSends()
        let told = try #require(try two.which().sends.first).id
        var said = 0
        _ = await two.settler(.notSignedIn, signedOut: { said += 1 }).clientHas(told, on: two.world.id)
        #expect(said == 1)
    }

    @Test("a sign in that runs out while Ovation looks is said as signed out, never as this Mac being offline")
    func theSignInRunsOutDuringTheLook() async throws {
        let two = try await TwoSends()
        let told = try #require(try two.which().sends.first).id
        var readings: [SentFolderMailbox] = [.readable(FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable))]
        var said = 0
        let settler = WhichSendSettler(container: two.world.container,
                                       mailbox: { readings.isEmpty ? .notSignedIn : readings.removeFirst() },
                                       saySignedOut: { said += 1 }, firstSendsAreLookedFor: { true },
                                       now: { Self.pressedAt })

        #expect(await settler.clientHas(told, on: two.world.id) == Stopped.signedOut.says)
        #expect(said == 1)
        #expect(try two.nothingWasRecorded())
    }

    @Test("an answer Gmail cannot bear out records nothing and says why, and only signed out has the foot say so",
          arguments: Stopped.allCases)
    func aRefusalSaysWhy(stopped: Stopped) async throws {
        let two = try await TwoSends()
        let told = try #require(try two.which().sends.first).id
        var said = 0
        let count: @MainActor () -> Void = { said += 1 }
        let settler: WhichSendSettler
        switch stopped {
        case .signedOut: settler = two.settler(.notSignedIn, signedOut: count)
        case .notSetUp: settler = two.settler(.couldNotSetUp(reason: "no keys"), signedOut: count)
        case .neverReachesGmail: settler = two.settler(.doesNotReachGmail, signedOut: count)
        case .offline: settler = two.settler(.readable(FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)),
                                            signedOut: count)
        case .anError:
            settler = two.settler(.readable(FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 503))),
                                  signedOut: count)
        case .tookTooLong: settler = two.settler(.readable(NeverAnswers()), signedOut: count, sleep: { _ in })
        case .gone: settler = two.settler(.readable(StandInGmail([])), signedOut: count)
        case .notPassed: settler = two.settler(lookedFor: false, signedOut: count)
        case .sharedNumber:
            _ = try LostSendFixture.add(.notSent, to: two.world.container)
            settler = two.settler(signedOut: count)
        case .twoLooksRead: settler = two.settler(.readable(FakeMailbox(ids: [], hasMore: true, messages: [:])),
                                                 signedOut: count)
        }

        #expect(await settler.clientHas(told, on: two.world.id) == stopped.says)
        #expect(said == (stopped == .signedOut ? 1 : 0), "the foot was told signed out \(said) times")
        #expect(try two.nothingWasRecorded())
    }

    @Test("an email that names another shoot, or that went before the later send began, is no evidence for the send named")
    func noEvidenceNoRecord() async throws {
        let two = try await TwoSends(sentAgainAfter: 15)
        let sends = try two.which().sends
        let other = StandInGmail([Self.email(subject: "Invoice 1123, Somebody else's concert")])
        #expect(await two.settler(.readable(other)).clientHas(sends[1].id, on: two.world.id) == Stopped.gone.says)
        let tooEarly = StandInGmail([Self.email(at: Self.begun.addingTimeInterval(5))])
        #expect(await two.settler(.readable(tooEarly)).clientHas(sends[1].id, on: two.world.id) == Stopped.gone.says)
        #expect(try two.nothingWasRecorded())
    }

    @Test("two emails that could each be the send named record nothing, and the panel says there is more than one")
    func twoEmailsCouldBeIt() async throws {
        let two = try await TwoSends(sentAgainAfter: 15)
        let told = try #require(try two.which().sends.first).id
        let both = StandInGmail([Self.email(at: Self.begun.addingTimeInterval(5)),
                                 Self.email("m2", at: Self.begun.addingTimeInterval(6))])

        #expect(await two.settler(.readable(both)).clientHas(told, on: two.world.id)
                == "Gmail's Sent folder shows more than one email that send could be, so nothing was recorded. Check "
                    + "Gmail's Sent folder yourself.")
        #expect(try two.nothingWasRecorded())
    }

    @Test("a message recorded nearby without its ids is said as that, never as a look Ovation cannot make yet")
    func aMessageNearbyWithNoIDs() async throws {
        let two = try await TwoSends()
        let told = try #require(try two.which().sends.first).id
        let context = ModelContext(two.world.container)
        let nameless = SentMessage(kind: .invoice, recipients: ["booker@client.example"], copied: [], sentAt: Self.foundAt, subject: nil,
                                   gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        nameless.establishedBy = .gmailAccepted
        context.insert(nameless)
        nameless.invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        try context.save()

        #expect(await two.settler().clientHas(told, on: two.world.id)
                == "Ovation already recorded an email of this invoice from around then, without the details that would tell "
                    + "it apart from that send, so nothing was recorded. Check Gmail's Sent folder yourself.")
        #expect(try two.world.invoice().sentStatus == .notSent)
        #expect(try two.world.invoice().everySentMessageRow.count == 1)
    }

    @Test("a send that is not one of this invoice's records nothing")
    func aSendItNeverMade() async throws {
        let two = try await TwoSends()
        #expect(await two.settler().clientHas(UUID(), on: two.world.id)
                == "Ovation is no longer waiting to hear about that send, so nothing was recorded.")
        #expect(try two.nothingWasRecorded())
    }

    @Test("two answers at once settle one of them, and the other is told it was already recorded")
    func twoPressesSettleOnce() async throws {
        let two = try await TwoSends()
        let sends = try two.which().sends
        let settler = two.settler()

        async let first = settler.clientHas(sends[0].id, on: two.world.id)
        async let second = settler.clientHas(sends[1].id, on: two.world.id)
        let said = await [first, second]

        #expect(said.filter { $0 == nil }.count == 1)
        #expect(said.compactMap { $0 } == ["Invoice 1123 was already recorded as sent, so nothing was changed."])
        #expect(try two.world.invoice().everySentMessageRow.count == 1)
        #expect(try two.world.invoice().unsentAnswers.filter { $0.foundAt != nil }.count == 1)
    }

    @Test("an answer beside the hourly look settles once and leaves nothing raised")
    func theAnswerRacesTheHourlyLook() async throws {
        let two = try await TwoSends()
        let told = try #require(try two.which().sends.first).id
        async let looked: Void = two.world.look(two.problems)
        async let said = two.settler().clientHas(told, on: two.world.id)
        _ = await looked
        #expect(await said == nil)

        await two.world.look(two.problems)
        #expect(try two.world.invoice().everySentMessageRow.count == 1)
        #expect(try two.world.invoice().charges == two.earlier)
        #expect(two.problems.open.filter { $0.kind == .foundSendNotRecorded }.isEmpty)
    }

    @Test("an answer that cannot be recorded because a shoot is on another invoice says so and records nothing")
    func aShootOnAnotherInvoice() async throws {
        let two = try await TwoSends(looked: false)
        try await two.world.takeOff(.billOnItsOwn)
        let own = try #require(try two.world.invoices().first { $0.persistentModelID != two.world.id }).persistentModelID
        try two.world.numbered(own, 1_124, .sent)
        await two.world.look(two.problems)
        let told = try #require(try two.which().sends.first).id
        let before = try two.world.reading()

        #expect(await two.settler().clientHas(told, on: two.world.id)
                == "Ovation could not record it as sent (its shoot Side by Side matinee is now on invoice 1124, which was "
                + "sent, so recording this one would bill that shoot twice until it comes off that invoice), so nothing "
                + "was changed.")
        #expect(try two.world.reading() == before)
    }

    @Test("a wrong answer is put right by a correction, which leaves the invoice charging what the client really had",
          arguments: [0, 1])
    func aWrongAnswerIsCorrected(wrong: Int) async throws {
        let two = try await TwoSends()
        let right = wrong == 0 ? two.later : two.earlier
        #expect(await two.settler().clientHas(try two.which().sends[wrong].id, on: two.world.id) == nil)
        #expect(try two.world.invoice().charges != right)

        #expect(await CorrectInvoice.run(.open, on: two.world.id, container: two.world.container, now: Self.pressedAt) == nil)
        if wrong == 1 {
            let extra = try #require(two.later.lines.first { line in !two.earlier.lines.contains { $0.id == line.id } })
            #expect(await CorrectInvoice.run(.removeLine(extra.id), on: two.world.id, container: two.world.container,
                                             now: Self.pressedAt) == nil)
        }
        let settlement = try #require(CorrectionSettlement(of: try two.world.invoice()))
        let page = Data("%PDF-1.7 the corrected page".utf8)
        let sent = await CorrectionSender(modelContainer: two.world.container).send(
            two.world.id, render: RenderedInvoice(bytes: page, sha256: DocumentStore.hash(of: page), fingerprint: "f",
                                                  chargedUnder: settlement.charges.taxStatus, figures: settlement.figures),
            charging: settlement.charges, correctedOn: .stamping(Self.pressedAt), message: "A corrected invoice is attached.",
            settings: SendingSettings(fromName: "Dan Wright", fromEmail: "dan@studio.example", destination: .clients),
            footer: .fixed, launch: .beforeAnyFixture, approvedRecipients: ["booker@client.example"],
            copying: [], approvedCopied: [],
            through: SendingRoute(sender: InvoiceSenderTests.FakeGmail(), ready: { nil }),
            keepingIn: InvoiceSenderTests.sharedDocuments.root, clock: { [pressed = Self.pressedAt] in pressed })

        #expect(sent.isSent, "\(sent)")
        #expect(try two.world.invoice().charges == right)
        #expect(try two.world.invoice().correction == nil)
        #expect(try two.world.invoice().orderedSentMessages.map(\.kind) == [.invoice, .correction])
    }

    @Test("a send whose charges were not kept says so on its row, and answering it leaves the charges the invoice holds")
    func chargesNotKept() async throws {
        let two = try await TwoSends()
        let context = ModelContext(two.world.container)
        let first = try two.which().sends[0].id
        let answer = try #require(try context.fetch(FetchDescriptor<UnsentAnswer>()).first { $0.id == first })
        let kept = try #require(answer.charges)
        answer.charges = nil
        context.delete(kept)
        try context.save()

        let which = try two.which()
        #expect(which.sends[0].says == "The \(which.sends[0].name), total not kept")
        #expect(await two.settler().clientHas(first, on: two.world.id) == nil)
        #expect(try two.world.invoice().charges == two.later)
        #expect(try two.world.invoice().wasFoundWithoutItsCharges)
    }
}

struct WhichSendNamesTests {

    private static func at(_ said: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        return try #require(formatter.date(from: said))
    }

    private static func names(_ times: [String], readOn: String = "2026-08-31T12:00:00-04:00") throws -> [String] {
        WhichSend.names(ofSendsBegunAt: try times.map(at), readOn: .stamping(try at(readOn)))
    }

    @Test("a send is named by its time, by its second where two share a minute, by its day where they went on different days, and never alike")
    func names() throws {
        #expect(try Self.names(["2026-08-30T19:02:10-04:00", "2026-08-30T19:09:00-04:00"]) == ["7:02\u{a0}PM send", "7:09\u{a0}PM send"])
        #expect(try Self.names(["2026-08-30T19:02:10-04:00", "2026-08-30T19:02:40-04:00", "2026-08-30T19:09:00-04:00"])
                == ["7:02:10\u{a0}PM send", "7:02:40\u{a0}PM send", "7:09\u{a0}PM send"])
        #expect(try Self.names(["2026-08-30T23:58:00-04:00", "2026-08-31T00:03:00-04:00"])
                == ["11:58\u{a0}PM send on 30 Aug", "12:03\u{a0}AM send on 31 Aug"])
        #expect(try Self.names(["2026-12-31T23:58:00-05:00", "2027-01-01T00:03:00-05:00"], readOn: "2027-01-02T12:00:00-05:00")
                == ["11:58\u{a0}PM send on 31 Dec 2026", "12:03\u{a0}AM send on 1 Jan"])
        #expect(try Self.names(["2026-08-30T19:02:10-04:00", "2026-08-30T19:02:10-04:00"])
                == ["1st 7:02:10\u{a0}PM send", "2nd 7:02:10\u{a0}PM send"])
    }
}

@MainActor
struct WhichSendWordsTests {

    private static let begun = HeldAsSentTests.begun

    private static func which(_ totals: [Int?], number: Int64? = 1_123) throws -> WhichSend {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: HeldAsSentTests.day,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = number
        context.insert(invoice)
        for (index, total) in totals.enumerated() {
            let attempt = LostSendFixture.attempt(from: begun.addingTimeInterval(TimeInterval(index) * 60))
            if let total {
                let figures = SentFigures(total: Money(dollars: Int64(total)), tax: .zero, discount: .zero, paid: .zero,
                                          owed: Money(dollars: Int64(total)), chargedUnder: .notExempt, taxRate: .newYorkCity)
                invoice.keepChargesOfTheSend(attempt, figures: figures, in: context)
            }
            UnsentAnswer.record(.invoice, clearing: attempt, on: invoice, in: context)
        }
        try context.save()
        let ids = invoice.unsentAnswers.sorted { $0.startedAt < $1.startedAt }.map(\.id)
        return try #require(WhichSend(invoice, found: FoundSend(at: begun, couldBe: ids), readOn: HeldAsSentTests.day))
    }

    @Test("the band counts the sends in words, and names the total only where the totals tell the sends apart")
    func theBand() throws {
        func band(_ totals: [Int?]) throws -> String { try Self.which(totals).band(readOn: HeldAsSentTests.day) }
        let shows = "Gmail's Sent folder shows invoice 1123 went out on 12 Nov. "
        #expect(try band([600, 700]) == shows + "You marked two sends of it unsent, and Ovation cannot tell which one "
            + "went. The PDF on the email in Gmail shows which total the client has.")
        #expect(try band([600, 700, 800]) == shows + "You marked three sends of it unsent, and Ovation cannot tell which "
            + "one went. The PDF on the email in Gmail shows which total the client has.")
        #expect(try band([600, 600]) == shows + "You marked two sends of it unsent, and Ovation cannot tell which one "
            + "went. The PDF on the email in Gmail shows what the client was charged.")
        #expect(try band([600, nil]) == band([600, 600]))
        #expect(try band([600, 700, nil]) == shows + "You marked three sends of it unsent, and Ovation cannot tell which "
            + "one went. The PDF on the email in Gmail shows what the client was charged.")
    }

    @Test("choosing a send asks first, Cancel there goes back to the sends, and only the second press settles")
    func onlyTheSecondPressSettles() throws {
        let which = try Self.which([600, 700])
        var asking = WhichSendAsking(which)
        #expect(asking.panel(at: Self.begun).title == "Which one does the client have?")
        let effect1 = asking.press(.say, at: Self.begun)
        #expect(effect1 == .nothing)
        let effect2 = asking.press(.choose(which.sends[1].id), at: Self.begun)
        #expect(effect2 == .nothing)
        let asked = asking.panel(at: Self.begun)
        #expect(asked.title == "The client has the \(which.sends[1].name)?")
        #expect(asked.says == "Invoice 1123 becomes sent, for 700.00. If that is the wrong one, only a correction sent to "
            + "the client can change it.")
        #expect(asked.actions.map(\.word) == ["Cancel", "The client has this one"])
        let effect3 = asking.press(.back, at: Self.begun)
        #expect(effect3 == .nothing)
        #expect(asking.step == .choosing)
        _ = asking.press(.choose(which.sends[1].id), at: Self.begun)
        let effect4 = asking.press(.say, at: Self.begun)
        #expect(effect4 == .settle(which.sends[1].id))
        let effect5 = asking.press(.say, at: Self.begun)
        #expect(effect5 == .nothing)
        #expect(asking.wayOut == nil)
        #expect(asking.panel(at: Self.begun.addingTimeInterval(4)).says == "Looking in Gmail's Sent folder, 4s")
        let closes = asking.finished(refusal: "It could not be read.")
        #expect(!closes)
        #expect(asking.panel(at: Self.begun).says == "It could not be read.")
        let effect6 = asking.press(.close, at: Self.begun)
        #expect(effect6 == .close)
    }

    @Test("a send whose total was not kept is asked about without a figure")
    func noTotal() throws {
        let which = try Self.which([nil, 700])
        #expect(which.sends[0].says == "The \(which.sends[0].name), total not kept")
        #expect(WhichSendAsking(which).consequence(of: which.sends[0]) == "Invoice 1123 becomes sent, with the charges it "
            + "holds now, because what that send charged was not kept. If that is the wrong one, only a correction sent to "
            + "the client can change it.")
    }
}
