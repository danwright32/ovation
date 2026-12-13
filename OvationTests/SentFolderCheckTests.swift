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
    private static let sentJSON = #"{"id":"m1","labelIds":["SENT"],"internalDate":"1794506400000"}"#

    @discardableResult
    private static func add(_ status: SentStatus, number: Int64, to container: ModelContainer) throws
        -> PersistentIdentifier {
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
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

    private static func status(_ id: PersistentIdentifier, in container: ModelContainer) throws -> SentStatus {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }).sentStatus
    }

    private static func check(_ container: ModelContainer, mailbox: (any GmailMailboxReading)?,
                              problems: ProblemsStore = ProblemsStore(journal: InMemoryProblemsJournal()),
                              now: @escaping () -> Date = { noon }, perPass: Int = 50,
                              sleep: @escaping SentFolderCheck.Sleep = { _ in throw CancellationError() })
        -> SentFolderCheck {
        SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container), mailbox: { mailbox },
                        problems: problems, now: now, invoicesPerPass: perPass, sleep: sleep)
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
        #expect(raised.first?.sentence.contains("invoice 1123") == true)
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

    @Test("an open problem is not raised again every hour, so a notice Dan has read stays read")
    func anopenProblemIsNotRaisedAgain() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_123, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = Self.noon.addingTimeInterval(SentFolderCheck.stuckAfter + 60)
        let check = Self.check(container, mailbox: nil, problems: problems, now: { later })
        await check.pass()
        let id = try #require(Self.openProblems(problems).first).id
        problems.acknowledge(id, now: later)

        await check.pass()

        let after = try #require(Self.openProblems(problems).first)
        #expect(after.occurrences == 1)
        #expect(after.acknowledgedAt == later)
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
    /// that the first pass has finished and then waits until `stop()` cancels it.
    @Test("starting the check runs a pass at once, before any hour has passed",
          .timeLimit(.minutes(1)))
    func startRunsAPassAtOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        try Self.add(.notSent, number: 1_123, to: container)
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let (passesDone, signal) = AsyncStream.makeStream(of: Void.self)
        let check = Self.check(container, mailbox: mailbox, sleep: { _ in
            signal.yield()
            try await Task.sleep(for: .seconds(3_600))
        })

        check.start()
        var waiting = passesDone.makeAsyncIterator()
        _ = await waiting.next()
        check.stop()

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

        #expect(OvationGmail.mailbox(connection: { connection }) == nil)
        #expect(connection.connects == 0)
    }

    @Test("a build that does not reach Gmail, or one whose sign in cannot be set up, gives no mailbox")
    func nosignInIsNoMailbox() {
        struct Broken: Error {}
        #expect(OvationGmail.mailbox(connection: { nil }) == nil)
        #expect(OvationGmail.mailbox(connection: { throw Broken() }) == nil)
    }

    @Test("a connected sign in gives a mailbox")
    func connectedIsAMailbox() {
        let connection = FakeConnection(connected: true, connectFails: false)

        #expect(OvationGmail.mailbox(connection: { connection }) != nil)
        #expect(connection.connects == 0)
    }
}
