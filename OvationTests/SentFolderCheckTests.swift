import Foundation
import SwiftData
import Testing

/// ovation#45. The re-check: every unsettled invoice read against the mailbox at launch
/// and hourly while the app is open, and one stuck could not determine for over a day
/// raised in the problems list, clearing itself once the invoice settles.
///
/// THE CLOCK AND THE SLEEP ARE INJECTED, so no case waits for real (L524).
@MainActor
struct SentFolderCheckTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    /// A message the mailbox sent to the address every invoice's client here has.
    private static let sentJSON = sent(to: "booker@client.example")

    private static func sent(to address: String) -> String {
        #"{"id":"m1","labelIds":["SENT"],"internalDate":"1794506400000","payload":{"headers":[{"name":"To","value":"\#(address)"}]}}"#
    }

    @discardableResult
    private static func add(_ status: SentStatus, number: Int64, to container: ModelContainer) throws
        -> PersistentIdentifier {
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@client.example")
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = number
        invoice.recordSendState(status)
        context.insert(invoice)
        try context.save()
        return invoice.persistentModelID
    }

    /// Closes one invoice in place, as canceling or deleting it leaves the row.
    private static func close(_ id: PersistentIdentifier, by closing: Closing, in container: ModelContainer) throws {
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        let day = try #require(BusinessCalendar.day(forKey: "2026-11-13"))
        switch closing {
        case .canceling: invoice.closure = .cancelled(on: day, reason: "the duplicate")
        case .deleting: invoice.closure = .deleted(on: day, reason: "the duplicate")
        }
        try context.save()
    }

    enum Closing: CaseIterable, Sendable { case canceling, deleting }

    private static func status(_ id: PersistentIdentifier, in container: ModelContainer) throws -> SentStatus {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }).sentStatus
    }

    /// `access` stands in for the whole answer about Gmail; without it a mailbox is
    /// readable and nil is no sign in. `probePassed` is whether the sent match probe has
    /// passed on this Mac; the cases about anything else take it as passed.
    private static func check(_ container: ModelContainer, mailbox: (any GmailMailboxReading)?,
                              access: SentFolderMailbox? = nil, recorder: (any SentFolderRecording)? = nil,
                              problems: ProblemsStore = ProblemsStore(journal: InMemoryProblemsJournal()),
                              now: @escaping () -> Date = { noon }, perPass: Int = 50,
                              probePassed: @escaping @MainActor () -> Bool = { true },
                              sleep: @escaping SentFolderCheck.Sleep = { _ in throw CancellationError() })
        -> SentFolderCheck {
        SentFolderCheck(recorder: recorder ?? SentFolderRecorder(modelContainer: container),
                        mailbox: { access ?? mailbox.map(SentFolderMailbox.readable) ?? .notSignedIn },
                        problems: problems, now: now, mayRecord: probePassed,
                        maySettleCorrections: probePassed,
                        invoicesPerPass: perPass, sleep: sleep)
    }

    private static func openProblems(_ problems: ProblemsStore) -> [Problem] {
        problems.open.filter { $0.kind == .sendCouldNotBeDetermined }
    }

    @Test("a pass marks a draft found sent in the mailbox as sent by that route")
    func apassMarksAFoundDraftSent() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON])

        await Self.check(container, mailbox: mailbox).pass()

        #expect(try Self.status(id, in: container)
            == .sent(route: .foundInTheMailbox, at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    /// ovation#1017, PRD 1g. The test email left in Gmail Sent under a number a real
    /// invoice later takes: found, really sent, and not the client's.
    @Test("a pass ignores a sent message not addressed to the invoice's client: a draft stays a draft, and one it could not determine becomes a draft again")
    func apassIgnoresAMessageToSomebodyElse() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let draft = try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sent(to: "dan.own@icloud.example")])

        await Self.check(container, mailbox: mailbox).pass()

        #expect(try Self.status(draft, in: container) == .notSent)
        #expect(await mailbox.messagesRead == ["m1"], "the message was never read, so nothing was judged")

        let other = try OvationSchema.container(inMemory: true)
        let unsure = try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: other)
        await Self.check(other, mailbox: mailbox).pass()
        #expect(try Self.status(unsure, in: other) == .notSent)
    }

    @Test("with no way to read Gmail, a pass reads nothing and writes nothing")
    func nomailboxWritesNothing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let draft = try Self.add(.notSent, number: 1_123, to: container)
        let unsure = try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_124, to: container)

        await Self.check(container, mailbox: nil).pass()

        #expect(try Self.status(draft, in: container) == .notSent)
        #expect(try Self.status(unsure, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    @Test("a Gmail that cannot be reached stops the pass, and nothing is written for any invoice")
    func anunreachableMailboxStopsThePass() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let first = try Self.add(.notSent, number: 1_123, to: container)
        let second = try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_124, to: container)
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries.count == 1)
        #expect(try Self.status(first, in: container) == .notSent)
        #expect(try Self.status(second, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    @Test("a Gmail error partway makes the draft could not determine")
    func anerrorPartwayIsCouldNotDetermine() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 503))

        await Self.check(container, mailbox: mailbox).pass()

        #expect(try Self.status(id, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    @Test("a number on two invoices is never searched for, and its draft becomes could not determine")
    func asharedNumberIsNotSearched() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let draft = try Self.add(.notSent, number: 1_123, to: container)
        try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON])

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries.isEmpty)
        #expect(try Self.status(draft, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    /// Dan, ovation#45: a canceled or deleted invoice stops counting as a carrier of its
    /// number, so closing the duplicate frees the other for the next pass.
    @Test("once the other invoice on a number is closed, the next pass reads Gmail for the one left",
          arguments: Closing.allCases)
    func closingTheDuplicateFreesTheNumber(closing: Closing) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let left = try Self.add(.notSent, number: 1_123, to: container)
        let duplicate = try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON])
        let check = Self.check(container, mailbox: mailbox)
        await check.pass()
        #expect(try Self.status(left, in: container) == .couldNotDetermine(checkedAt: Self.noon))
        #expect(await mailbox.queries.isEmpty)

        try Self.close(duplicate, by: closing, in: container)
        await check.pass()

        #expect(await mailbox.queries == [SentFolderMatch.query(for: 1_123)])
        #expect(try Self.status(left, in: container)
            == .sent(route: .foundInTheMailbox, at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    /// The steps the shared number sentence names, walked as Dan would: Mark unsent on
    /// the duplicate, cancel it, and the next pass reads Gmail for the other.
    @Test("following the shared number sentence back to back frees the number for the next pass")
    func followingTheSharedNumberSentenceEndsIt() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let left = try Self.add(.notSent, number: 1_123, to: container)
        let duplicate = try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON])
        let check = Self.check(container, mailbox: mailbox)
        await check.pass()
        #expect(try Self.status(duplicate, in: container) == .couldNotDetermine(checkedAt: Self.noon))

        try await SendSettler(modelContainer: container).markNotSent(duplicate)
        try await InvoiceCloser(modelContainer: container).cancel(
            duplicate, reason: "the duplicate", on: .stamping(Self.noon), now: Self.noon)
        await check.pass()

        #expect(try Self.status(left, in: container)
            == .sent(route: .foundInTheMailbox, at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    /// ovation#933. The sentence's steps work whenever the check runs: Ovation keeps
    /// that Dan marked the duplicate unsent, so a pass between his two steps leaves
    /// it a draft and cancel takes it.
    @Test("a pass between Mark unsent and cancel leaves the duplicate a draft, and cancel then takes it")
    func aPassBetweenTheStepsKeepsMarkUnsent() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let left = try Self.add(.notSent, number: 1_123, to: container)
        let duplicate = try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON])
        let check = Self.check(container, mailbox: mailbox)
        await check.pass()

        try await SendSettler(modelContainer: container).markNotSent(duplicate)
        await check.pass()

        #expect(try Self.status(duplicate, in: container) == .notSent)
        try await InvoiceCloser(modelContainer: container).cancel(
            duplicate, reason: "the duplicate", on: .stamping(Self.noon), now: Self.noon)
        await check.pass()
        #expect(try Self.status(left, in: container)
            == .sent(route: .foundInTheMailbox, at: Date(timeIntervalSince1970: 1_794_506_400)))
        #expect(!SentFolderCheck.sentence(number: 1_123, sharesItsNumber: true).contains("at once"))
    }

    @Test("a number on two invoices is decided from the store even with no way to read Gmail")
    func asharedNumberNeedsNoGmail() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let draft = try Self.add(.notSent, number: 1_123, to: container)
        try Self.add(.notSent, number: 1_123, to: container)
        let alone = try Self.add(.notSent, number: 1_124, to: container)

        await Self.check(container, mailbox: nil).pass()

        #expect(try Self.status(draft, in: container) == .couldNotDetermine(checkedAt: Self.noon))
        #expect(try Self.status(alone, in: container) == .notSent)
    }

    @Test("an invoice could not determine for over a day raises one problem naming it")
    func stuckOverADayRaisesAProblem() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.check(container, mailbox: nil, problems: problems,
                         now: { Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60) }).pass()

        let raised = Self.openProblems(problems)
        #expect(raised.map(\.subject) == ["1123"])
        #expect(raised.first?.sentence == SentFolderCheck.sentence(number: 1_123, sharesItsNumber: false))
        #expect(raised.first?.sentence.contains("checks Gmail every hour") == true)
    }

    /// A shared number is never read from Gmail, so telling Dan Gmail is checked hourly
    /// for it would be false.
    @Test("a stuck invoice on a number another invoice carries is told so, not that Gmail is checked")
    func astuckSharedNumberGetsItsOwnSentence() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:]), problems: problems,
                         now: { Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60) }).pass()

        let raised = Self.openProblems(problems)
        #expect(raised.map(\.subject) == ["1123"])
        #expect(raised.first?.sentence == SentFolderCheck.sentence(number: 1_123, sharesItsNumber: true))
        #expect(raised.first?.sentence.contains("Gmail every hour") == false)
        // Dan, ovation#45: the way out is to cancel the one that was not sent. Both
        // carry Ovation's unsettled state, which cancel refuses, so Mark unsent first.
        let sentence = SentFolderCheck.sentence(number: 1_123, sharesItsNumber: true)
        #expect(sentence.contains("the invoices numbered 1123"))
        #expect(sentence.contains("Mark unsent on the one that was not sent, then cancel it"))
    }

    @Test("a Gmail sign in that could not be set up raises one problem saying why, and reads nothing")
    func asignInThatCannotBeSetUpIsRaised() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let draft = try Self.add(.notSent, number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let check = Self.check(container, mailbox: nil,
                               access: .couldNotSetUp(reason: "the client file is unusable"), problems: problems)

        await check.pass()
        await check.pass()

        let raised = problems.open.filter { $0.kind == .gmailCouldNotBeSetUp }
        #expect(raised.count == 1)
        #expect(raised.first?.occurrences == 2)
        #expect(raised.first?.sentence.contains("the client file is unusable") == true)
        #expect(try Self.status(draft, in: container) == .notSent)
    }

    @Test("that problem clears itself once the sign in can be set up again")
    func asignInSetUpAgainClearsIt() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        await Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "broken"), problems: problems).pass()
        #expect(problems.open.contains { $0.kind == .gmailCouldNotBeSetUp })

        await Self.check(container, mailbox: nil, problems: problems).pass()

        #expect(!problems.open.contains { $0.kind == .gmailCouldNotBeSetUp })
    }

    @Test("an invoice could not determine for under a day raises nothing")
    func stuckUnderADayRaisesNothing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.check(container, mailbox: nil, problems: problems,
                         now: { Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter - 60) }).pass()

        #expect(Self.openProblems(problems).isEmpty)
    }

    @Test("the problem clears itself once the invoice settles")
    func theproblemClearsOnceSettled() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60)
        await Self.check(container, mailbox: nil, problems: problems, now: { later }).pass()
        #expect(Self.openProblems(problems).count == 1)

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:]), problems: problems,
                         now: { later }).pass()

        #expect(try Self.status(id, in: container) == .notSent)
        #expect(Self.openProblems(problems).isEmpty)
        #expect(problems.all.first { $0.kind == .sendCouldNotBeDetermined }?.resolutionReason != nil)
    }

    @Test("the next hour's pass updates a stuck invoice's read notice and leaves it read")
    func areadStuckNoticeIsUpdatedQuietly() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60)
        let anHourOn = later.addingTimeInterval(3_600)
        await Self.check(container, mailbox: nil, problems: problems, now: { later }).pass()
        let id = try #require(Self.openProblems(problems).first).id
        problems.acknowledge(id, now: later)

        await Self.check(container, mailbox: nil, problems: problems, now: { anHourOn }).pass()

        let after = try #require(Self.openProblems(problems).first)
        #expect(after.occurrences == 2)
        #expect(after.lastRaised == anHourOn)
        #expect(after.acknowledgedAt == later)
    }

    @Test("a day of hourly passes over a stuck invoice leaves the problems journal the same length")
    func hourlyPassesOverAStuckInvoiceDoNotGrowTheJournal() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let journal = InMemoryProblemsJournal()
        let problems = ProblemsStore(journal: journal)
        let later = Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60)
        await Self.check(container, mailbox: nil, problems: problems, now: { later }).pass()
        let written = journal.appended.count

        for hour in 1...23 {
            let moment = later.addingTimeInterval(TimeInterval(hour) * 3_600)
            await Self.check(container, mailbox: nil, problems: problems, now: { moment }).pass()
        }

        #expect(journal.appended.count == written)
        #expect(Self.openProblems(problems).first?.occurrences == 24)
    }

    @Test("a read could not set up Gmail notice takes the next pass's reason and stays read")
    func areadSetUpNoticeTakesTheNewReasonQuietly() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let anHourOn = Self.noon.addingTimeInterval(3_600)
        await Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "the first reason"),
                         problems: problems).pass()
        let id = try #require(problems.open.first { $0.kind == .gmailCouldNotBeSetUp }).id
        problems.acknowledge(id, now: Self.noon)

        await Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "the second reason"),
                         problems: problems, now: { anHourOn }).pass()

        let after = try #require(problems.open.first { $0.kind == .gmailCouldNotBeSetUp })
        #expect(after.sentence == SentFolderCheck.couldNotSetUpSentence(reason: "the second reason"))
        #expect(after.lastRaised == anHourOn)
        #expect(after.occurrences == 2)
        #expect(after.acknowledgedAt == Self.noon)
    }

    @Test("a read could not read the invoices notice takes the next pass's reason and stays read")
    func areadCouldNotReadNoticeTakesTheNewReasonQuietly() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let anHourOn = Self.noon.addingTimeInterval(3_600)
        let reads = ReadsThatFail(container, failing: [])
        await reads.fail([.numbers], saying: "the first reason")
        await Self.check(container, mailbox: nil, recorder: reads, problems: problems).pass()
        let id = try #require(problems.open.first { $0.kind == .sendCheckCouldNotReadInvoices }).id
        problems.acknowledge(id, now: Self.noon)

        await reads.fail([.numbers], saying: "the second reason")
        await Self.check(container, mailbox: nil, recorder: reads, problems: problems, now: { anHourOn }).pass()

        let after = try #require(problems.open.first { $0.kind == .sendCheckCouldNotReadInvoices })
        #expect(after.sentence == SentFolderCheck.couldNotReadSentence(reason: "the second reason"))
        #expect(after.lastRaised == anHourOn)
        #expect(after.occurrences == 2)
        #expect(after.acknowledgedAt == Self.noon)
    }

    @Test("the check runs at launch and then every hour, and never waits for real")
    func itRunsAtLaunchAndHourly() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let slept = SleepLog()

        await Self.check(container, mailbox: mailbox, sleep: { duration in
            try await slept.add(duration)
        }).run()

        #expect(await mailbox.queries.count == 2)
        #expect(await slept.durations == [SentFolderCheck.interval, SentFolderCheck.interval])
        #expect(SentFolderCheck.interval == .seconds(3_600))
    }

    /// `start()` is what the app calls at launch (scripts/check-launch-sequence-wired.sh
    /// holds that it does), so it is driven here rather than `run()`. The sleep reports
    /// that the first pass has finished, then waits on a stream that never yields, which
    /// ends when `stop()` cancels the loop: no clock is involved.
    @Test("starting the check runs a pass at once, before any hour has passed",
          .timeLimit(.minutes(1)))
    func startRunsAPassAtOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let (passesDone, signal) = AsyncStream.makeStream(of: Void.self)
        let (never, keptOpen) = AsyncStream.makeStream(of: Void.self)
        let check = Self.check(container, mailbox: mailbox, sleep: { _ in
            signal.yield()
            for await _ in never {}
            throw CancellationError()
        })

        check.start()
        var waiting = passesDone.makeAsyncIterator()
        _ = await waiting.next()
        check.stop()
        keptOpen.finish()

        #expect(await mailbox.queries == [SentFolderMatch.query(for: 1_123)])
    }

    @Test("a pass reads at most its bound of invoices, and the next pass takes up the rest")
    func apassIsBounded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        for number in [1_121, 1_122, 1_123] as [Int64] { try Self.add(.notSent, number: number, to: container) }
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let check = Self.check(container, mailbox: mailbox, perPass: 2)

        await check.pass()
        #expect(await mailbox.queries.count == 2)
        await check.pass()

        let searched = Set(await mailbox.queries)
        #expect(searched == Set([1_121, 1_122, 1_123].map { SentFolderMatch.query(for: $0) }))
    }

    @Test("until the sent match probe has passed, a pass reads Gmail but records nothing")
    func beforeTheProbePassesNothingIsRecorded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let found = try Self.add(.notSent, number: 1_123, to: container)
        let shared = try Self.add(.notSent, number: 1_130, to: container)
        try Self.add(.notSent, number: 1_130, to: container)
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON])

        await Self.check(container, mailbox: mailbox, probePassed: { false }).pass()

        #expect(await mailbox.queries == [SentFolderMatch.query(for: 1_123)])
        #expect(try Self.status(found, in: container) == .notSent)
        #expect(try Self.status(shared, in: container) == .notSent)
    }

    @Test("the pass the probe writes is read afresh, so the next pass after it records")
    func onceTheProbePassesTheNextPassRecords() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Self.add(.notSent, number: 1_123, to: container)
        let throwaway = try ThrowawayDefaults()
        let written = SentMatchProbePass(defaults: throwaway.defaults)
        let check = Self.check(container, mailbox: FakeMailbox(ids: ["m1"], messages: ["m1": Self.sentJSON]),
                               probePassed: { written.hasPassed })
        await check.pass()
        #expect(try Self.status(id, in: container) == .notSent)

        SentMatchProbePass(defaults: throwaway.defaults).record(at: Self.noon)
        await check.pass()

        #expect(try Self.status(id, in: container)
            == .sent(route: .foundInTheMailbox, at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("until the probe has passed, a stuck invoice says Ovation is waiting, and nothing else is raised")
    func beforeTheProbePassesOnlyTheWaitIsSaid() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_130, to: container)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_130, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "broken"), problems: problems,
                         now: { Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60) },
                         probePassed: { false }).pass()

        #expect(Set(problems.open.map(\.kind)) == [.sendWaitingOnGmailCheck])
        #expect(Set(problems.open.compactMap(\.subject)) == ["1123", "1130"])
        #expect(problems.open.allSatisfy { $0.sentence == SentFolderCheck.waitingSentence(number: Int64($0.subject ?? "") ?? 0) })
        #expect(SentFolderCheck.waitingSentence(number: 1_123).contains("waiting for its Gmail check to be confirmed"))
    }

    @Test("once the probe has passed, the waiting notice gives way to the ordinary one")
    func theWaitGivesWayOnceTheProbePasses() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let throwaway = try ThrowawayDefaults()
        let written = SentMatchProbePass(defaults: throwaway.defaults)
        let check = Self.check(container, mailbox: nil, problems: problems,
                               now: { Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60) },
                               probePassed: { written.hasPassed })
        await check.pass()
        #expect(problems.open.map(\.kind) == [.sendWaitingOnGmailCheck])

        written.record(at: Self.noon)
        await check.pass()

        #expect(problems.open.map(\.kind) == [.sendCouldNotBeDetermined])
        #expect(problems.open.first?.subject == "1123")
    }

    @Test("a pass whose invoice read fails raises one problem saying so, and keeps what it raised before",
          arguments: ReadsThatFail.Read.allCases)
    func afailedReadIsRaisedNotTakenForNothing(failing read: ReadsThatFail.Read) async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60)
        await Self.check(container, mailbox: nil, problems: problems, now: { later }).pass()
        #expect(Self.openProblems(problems).map(\.subject) == ["1123"])

        let reads = ReadsThatFail(container, failing: [read])
        let check = Self.check(container, mailbox: nil, recorder: reads, problems: problems, now: { later })
        await check.pass()
        await check.pass()

        let raised = problems.open.filter { $0.kind == .sendCheckCouldNotReadInvoices }
        #expect(raised.count == 1)
        #expect(raised.first?.occurrences == 2)
        #expect(raised.first?.sentence.contains("the store is locked") == true)
        #expect(Self.openProblems(problems).map(\.subject) == ["1123"])
    }

    @Test("that problem clears itself once a pass reads the invoices again")
    func areadThatWorksAgainClearsIt() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let reads = ReadsThatFail(container, failing: [.numbers])
        let check = Self.check(container, mailbox: nil, recorder: reads, problems: problems)
        await check.pass()
        #expect(problems.open.contains { $0.kind == .sendCheckCouldNotReadInvoices })

        await reads.fail([])
        await check.pass()

        #expect(!problems.open.contains { $0.kind == .sendCheckCouldNotReadInvoices })
    }
}

/// The real recorder, but its reads throw while they are set to fail: a store that
/// cannot be read, which the in memory store cannot be made to be.
actor ReadsThatFail: SentFolderRecording {
    enum Read: CaseIterable, Sendable { case numbers, stuck }
    struct Unreadable: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private let real: SentFolderRecorder
    private var failing: Set<Read>
    private var reason = "the store is locked"

    init(_ container: ModelContainer, failing: Set<Read>) {
        real = SentFolderRecorder(modelContainer: container)
        self.failing = failing
    }

    func fail(_ reads: Set<Read>) { failing = reads }

    func fail(_ reads: Set<Read>, saying reason: String) {
        failing = reads
        self.reason = reason
    }

    func numbersToCheck() async throws -> [InvoiceToCheck] {
        if failing.contains(.numbers) { throw Unreadable(reason: reason) }
        return try await real.numbersToCheck()
    }

    func stuck() async throws -> [StuckInvoice] {
        if failing.contains(.stuck) { throw Unreadable(reason: reason) }
        return try await real.stuck()
    }

    func record(_ verdict: SentFolderVerdict, number: Int64, now: Date) async throws -> Int {
        try await real.record(verdict, number: number, now: now)
    }

    func recordSharedNumber(_ number: Int64, now: Date) async throws -> Int {
        try await real.recordSharedNumber(number, now: now)
    }

    func correctionsToCheck() async throws -> [CorrectionToCheck] {
        try await real.correctionsToCheck()
    }

    func settleCorrection(_ lost: CorrectionToCheck, foundAt: Date, gmailMessageID: String?, now: Date) async throws
        -> CorrectionSender.FoundOutcome {
        try await real.settleCorrection(lost, foundAt: foundAt, gmailMessageID: gmailMessageID, now: now)
    }

    func resendsToCheck() async throws -> [ResendToCheck] { try await real.resendsToCheck() }

    func settleResend(_ resend: ResendToCheck, as verdict: ResendVerdict) async throws
        -> InvoiceSender.ResendSettled {
        try await real.settleResend(resend, as: verdict)
    }
}

/// The sleeps a loop asked for; the second one ends it.
actor SleepLog {
    private(set) var durations: [Duration] = []
    func add(_ duration: Duration) throws {
        durations.append(duration)
        if durations.count >= 2 { throw CancellationError() }
    }
}

/// ovation#45. Gmail for the re-check, built from a sign in that is already there.
@MainActor
struct SentFolderMailboxTests {

    @Test("a sign in not connected for every approved scope gives no mailbox, and never opens a browser")
    func notConnectedIsNoMailbox() {
        let connection = FakeConnection(connected: false, connectFails: false)

        #expect(OvationGmail.mailbox(connection: { connection }).isNotSignedIn)
        #expect(connection.connects == 0)
    }

    @Test("a build that does not reach Gmail gives no mailbox and no failure")
    func nosignInIsNoMailbox() {
        #expect(OvationGmail.mailbox(connection: { nil }).isNotSignedIn)
    }

    @Test("a sign in that cannot be set up is a failure naming why, never the same as no sign in")
    func asignInThatCannotBeSetUpSaysWhy() {
        struct Broken: LocalizedError { var errorDescription: String? { "the client file is unusable" } }
        guard case .couldNotSetUp(let reason) = OvationGmail.mailbox(connection: { throw Broken() }) else {
            Issue.record("a sign in that could not be built was not reported as a failure")
            return
        }
        #expect(reason.contains("the client file is unusable"))
    }

    @Test("a connected sign in gives a mailbox")
    func connectedIsAMailbox() {
        let connection = FakeConnection(connected: true, connectFails: false)

        guard case .readable = OvationGmail.mailbox(connection: { connection }) else {
            Issue.record("a connected sign in gave no mailbox")
            return
        }
        #expect(connection.connects == 0)
    }
}

private extension SentFolderMailbox {
    var isNotSignedIn: Bool {
        if case .notSignedIn = self { return true }
        return false
    }
}
