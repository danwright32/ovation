import Foundation
import SwiftData
import Testing

@MainActor
struct SentFolderCheckTests {

    private typealias Fixture = LostSendFixture

    private static func check(_ container: ModelContainer, mailbox: (any GmailMailboxReading)?,
                              access: SentFolderMailbox? = nil, recorder: (any SentFolderRecording)? = nil,
                              problems: ProblemsStore = ProblemsStore(journal: InMemoryProblemsJournal()),
                              now: @escaping () -> Date = { Fixture.anHourOn }, launchedAt: Date? = nil,
                              perPass: Int = 50,
                              hasPassed: @escaping @MainActor (SentMatchKind) -> Bool = { _ in true },
                              sleep: @escaping SentFolderCheck.Sleep = { _ in throw CancellationError() })
        -> SentFolderCheck {
        SentFolderCheck(recorder: recorder ?? SentFolderRecorder(modelContainer: container),
                        mailbox: { access ?? mailbox.map(SentFolderMailbox.readable) ?? .notSignedIn },
                        problems: problems, now: now, hasPassed: hasPassed, launchedAt: launchedAt,
                        sendsPerPass: perPass, sleep: sleep)
    }

    private static let found = SentStatus.sent(route: .foundInTheMailbox, at: Fixture.foundAt)
    private static let lost = SentStatus.attempting(Fixture.attempt())

    @Test("a send Gmail shows went out, which one pass could not save and the next had nothing to settle, stays Send not recorded")
    func nothingSettledClearsNothing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(Self.lost, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let recorder = RecorderThatCannotSave(container)
        let check = Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]), recorder: recorder,
                               problems: problems)
        await check.pass()
        let said = problems.open.map(\.sentence)
        #expect(problems.open.map(\.kind) == [.foundSendNotRecorded])

        await recorder.settleNothing()
        await check.pass()

        #expect(problems.open.map(\.sentence) == said)
    }

    @Test("a send Gmail shows went out stays Send not recorded once another invoice carries its number, so a draft marked unsent is not sent again")
    func aSharedNumberKeepsTheProblem() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        try await Fixture.markUnsent(id, in: container)
        let invoice = try Fixture.reread(id, in: container).id
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let check = Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]),
                               recorder: RecorderThatCannotSave(container), problems: problems)
        await check.pass()
        #expect(problems.open.foundNotRecorded(.invoice, for: invoice)?.at == Fixture.foundAt)

        _ = try Fixture.add(.sent(route: .ovationSentIt, at: Fixture.begun), to: container)
        await check.pass()
        #expect(problems.open.foundNotRecorded(.invoice, for: invoice)?.at == Fixture.foundAt)

        try Fixture.cancel(id, in: container)
        await check.pass()
        #expect(problems.open.isEmpty)
    }

    enum NoLongerLooking: CaseIterable, Sendable { case found, canceled, numberShared, markedUnsent }

    @Test("Look not saved clears once no lost send is left to look for, and never says a look was saved", arguments: NoLongerLooking.allCases)
    func aLookNotSavedClears(once: NoLongerLooking) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let recorder = RecorderThatCannotSave(container)
        await Self.check(container, mailbox: Fixture.mailbox([:]), recorder: recorder, problems: problems).pass()
        let raised = try #require(problems.open.first { $0.kind == .lookNotRecorded })

        switch once {
        case .found:
            await recorder.mend()
            await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]), recorder: recorder,
                             problems: problems).pass()
        case .canceled: try Fixture.cancel(id, in: container)
        case .numberShared: _ = try Fixture.add(.sent(route: .ovationSentIt, at: Fixture.begun), to: container)
        case .markedUnsent: try await Fixture.markUnsent(id, in: container)
        }
        await Self.check(container, mailbox: Fixture.mailbox([:]), recorder: recorder, problems: problems).pass()

        #expect(problems.open.isEmpty)
        #expect(problems.all.first { $0.id == raised.id }?.resolutionReason == "no lost send is left to look for")
    }

    @Test("a look for a draft marked unsent saves no time, so it does not clear Look not saved for a send still lost")
    func aLookThatSavesNothingClearsNothing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(Self.lost, to: container)
        let unsent = try Fixture.add(Self.lost, number: 1_124, to: container)
        try await Fixture.markUnsent(unsent, in: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let mailbox = Fixture.mailbox([:])
        let recorder = RecorderThatCannotSave(container)
        let check = Self.check(container, mailbox: mailbox, recorder: recorder, problems: problems, perPass: 1)

        await check.pass()
        #expect(problems.open.map(\.kind) == [.lookNotRecorded])
        await recorder.mend()
        await check.pass()

        #expect(await mailbox.queries == [Self.query(for: 1_123), Self.query(for: 1_124)])
        #expect(problems.open.map(\.kind) == [.lookNotRecorded])
    }

    private static func query(for number: Int64) -> String {
        #"in:sent filename:"Invoice \#(number).pdf" after:1794531000 before:1794532800"#
    }

    @Test("a lost first send Gmail shows as sent becomes sent, with its message, on the next pass")
    func aLostSendIsSettled() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let mailbox = Fixture.mailbox(["m1": Fixture.message()])

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries == [Self.query(for: 1_123)])
        let invoice = try Fixture.reread(id, in: container)
        #expect(invoice.sentStatus == Self.found)
        #expect(invoice.orderedSentMessages.map(\.gmailMessageID) == ["m1"])
    }

    enum NotIt: CaseIterable, Sendable {
        case nothing, draft, toSomebodyElse, toOnlyOneOfThem, toTheClientsAddressNow, before, afterTenMinutes

        @MainActor var messages: [String: String] {
            switch self {
            case .nothing: return [:]
            case .draft: return ["m1": Fixture.message(label: "DRAFT")]
            case .toSomebodyElse: return ["m1": Fixture.message(to: "dan.own@icloud.example")]
            case .toOnlyOneOfThem: return ["m1": Fixture.message(to: Fixture.recipients[0])]
            case .toTheClientsAddressNow: return ["m1": Fixture.message(to: "current@client.example")]
            case .before: return ["m1": Fixture.message(at: Fixture.begun.addingTimeInterval(-1))]
            case .afterTenMinutes: return ["m1": Fixture.message(at: Fixture.begun.addingTimeInterval(601))]
            }
        }
    }

    @Test("a clean reading that finds no message this send could be leaves it lost, for Dan", arguments: NotIt.allCases)
    func aSendNotFoundIsLeftForDan(mail: NotIt) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let mailbox = Fixture.mailbox(mail.messages)

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries.count == 1)
        #expect(try Fixture.reread(id, in: container).sentStatus == Self.lost)
        #expect(try Fixture.reread(id, in: container).everySentMessageRow.isEmpty)
    }

    @Test("a reading Gmail could not answer leaves the send lost",
          arguments: [GmailReadFailure.unreachable, .answered(status: 503), .unreadable])
    func aFailedReadingLeavesItLost(failure: GmailReadFailure) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:], searchFailure: failure)).pass()

        #expect(try Fixture.reread(id, in: container).sentStatus == Self.lost)
    }

    @Test("ordinary drafts and invoices stored as could not determine are neither read for nor changed")
    func ordinaryInvoicesAreLeftAlone() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let draft = try Fixture.add(.notSent, number: 1_123, to: container)
        let shared = try Fixture.add(.notSent, number: 1_123, to: container)
        let undetermined = try Fixture.add(.couldNotDetermine(checkedAt: Fixture.begun), number: 1_124, to: container)
        let mailbox = Fixture.mailbox(["m1": Fixture.message()])

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries.isEmpty)
        #expect(try Fixture.reread(draft, in: container).sentStatus == .notSent)
        #expect(try Fixture.reread(shared, in: container).sentStatus == .notSent)
        #expect(try Fixture.reread(undetermined, in: container).sentStatus
            == .couldNotDetermine(checkedAt: Fixture.begun))
    }

    @Test("a send Gmail dates to the whole second it began in is found, though it began partway through that second")
    func aSendAcceptedInTheSecondItBeganIsFound() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt(from: Fixture.begun.addingTimeInterval(0.75))), to: container)

        await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message(at: Fixture.begun)])).pass()

        #expect(try Fixture.reread(id, in: container).sentStatus
            == .sent(route: .foundInTheMailbox, at: Fixture.begun))
    }

    @Test("a send begun in this session is not looked for until ten minutes have passed")
    func aSendInFlightIsNotLookedFor() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let mailbox = Fixture.mailbox(["m1": Fixture.message()])
        let clock = HandClock(Fixture.begun.addingTimeInterval(599))
        let check = Self.check(container, mailbox: mailbox, now: { clock.now },
                               launchedAt: Fixture.begun.addingTimeInterval(-60))

        await check.pass()
        #expect(await mailbox.queries.isEmpty)
        #expect(try Fixture.reread(id, in: container).sentStatus == Self.lost)

        clock.now = Fixture.begun.addingTimeInterval(600)
        await check.pass()
        #expect(try Fixture.reread(id, in: container).sentStatus == Self.found)
    }

    @Test("a send begun before this launch is looked for at once")
    func aSendFromAnEarlierLaunchIsLookedForAtOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let soon = Fixture.begun.addingTimeInterval(60)

        await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]), now: { soon },
                         launchedAt: soon).pass()

        #expect(try Fixture.reread(id, in: container).sentStatus == Self.found)
    }

    @Test("with no way to read Gmail, a pass changes nothing")
    func noMailboxWritesNothing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)

        await Self.check(container, mailbox: nil).pass()

        #expect(try Fixture.reread(id, in: container).sentStatus == Self.lost)
    }

    @Test("a Gmail that cannot be reached stops the pass")
    func anUnreachableMailboxStopsThePass() async throws {
        let container = try OvationSchema.container(inMemory: true)
        for number in [1_123, 1_124] as [Int64] { _ = try Fixture.add(Self.lost, number: number, to: container) }
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries.count == 1)
    }

    @Test("until the probe has passed for first sends, a pass neither reads Gmail for one nor changes it")
    func beforeTheProbePassesNothingIsRead() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let mailbox = Fixture.mailbox(["m1": Fixture.message()])

        for passed in [[], [SentMatchKind.correction, .reminder, .copy]] {
            await Self.check(container, mailbox: mailbox, hasPassed: { passed.contains($0) }).pass()
        }

        #expect(await mailbox.queries.isEmpty)
        #expect(try Fixture.reread(id, in: container).sentStatus == Self.lost)
    }

    @Test("a pass the probe records is read afresh, so the next look settles the send")
    func onceTheProbePassesTheNextPassSettles() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let throwaway = try ThrowawayDefaults()
        let read = SentMatchProbePass(defaults: throwaway.defaults)
        let check = Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]),
                               hasPassed: { read.hasPassed($0) })
        await check.pass()
        #expect(try Fixture.reread(id, in: container).sentStatus == Self.lost)

        SentMatchProbePass(defaults: throwaway.defaults)
            .record(.firstSend, met: SentMatchKind.firstSend.requiredMarks, at: Fixture.anHourOn)
        await check.pass()

        #expect(try Fixture.reread(id, in: container).sentStatus == Self.found)
    }

    @Test("a pass looks for at most its bound of sends, and the next takes up the rest")
    func aPassIsBounded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let numbers: [Int64] = [1_121, 1_122, 1_123]
        for number in numbers { _ = try Fixture.add(Self.lost, number: number, to: container) }
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let check = Self.check(container, mailbox: mailbox, perPass: 2)

        await check.pass()
        #expect(await mailbox.queries.count == 2)
        await check.pass()

        #expect(Set(await mailbox.queries) == Set(numbers.map(Self.query(for:))))
    }

    @Test("a notice from before the check stopped judging ordinary invoices resolves itself, whether or not the probe has passed",
          arguments: [true, false])
    func aNoticeNoLongerRaisedResolvesItself(passed: Bool) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        for kind in [ProblemKind("invoice-sent.could-not-determine"), ProblemKind("invoice-sent.waiting-on-gmail-check")] {
            _ = problems.raise(kind: kind, subject: "1123", sentence: "An old notice.", now: Fixture.begun,
                               ifOpenAndRead: .updateQuietly)
        }
        #expect(problems.open.count == 2)

        await Self.check(container, mailbox: nil, problems: problems, hasPassed: { _ in passed }).pass()

        #expect(problems.open.isEmpty)
    }

    @Test("a Gmail sign in that could not be set up raises one problem saying why, and it clears itself")
    func aBrokenSignInIsRaised() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let check = Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "the client file is unusable"),
                               problems: problems)
        await check.pass()
        await check.pass()

        #expect(problems.open.map(\.kind) == [.gmailCouldNotBeSetUp])
        #expect(problems.open.map(\.occurrences) == [2])
        #expect(problems.open.map(\.sentence) == ["Ovation could not set up its Gmail sign in "
            + "(the client file is unusable), so it cannot look in Gmail for a send it lost touch with. "
            + "It tries again every hour."])

        await Self.check(container, mailbox: nil, problems: problems).pass()
        #expect(problems.open.isEmpty)
    }

    @Test("a read could not set up Gmail notice takes the next pass's reason and stays read")
    func aReadSetUpNoticeIsUpdatedQuietly() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        await Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "the first reason"),
                         problems: problems).pass()
        problems.acknowledge(try #require(problems.open.first).id, now: Fixture.anHourOn)
        let later = Fixture.anHourOn.addingTimeInterval(3_600)

        await Self.check(container, mailbox: nil, access: .couldNotSetUp(reason: "the second reason"),
                         problems: problems, now: { later }).pass()

        let after = try #require(problems.open.first)
        #expect(after.sentence == SentFolderCheck.couldNotSetUpSentence(reason: "the second reason"))
        #expect(after.lastRaised == later)
        #expect(after.acknowledgedAt == Fixture.anHourOn)
    }

    @Test("invoices that could not be read raise one problem saying why, whether or not the probe has passed, stop no other kind from being settled, and clear it themselves",
          arguments: ReadsThatFail.Read.allCases, [true, false])
    func aFailedReadIsRaised(failing read: ReadsThatFail.Read, passed: Bool) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let reads = ReadsThatFail(container, failing: [read])
        let check = Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]), recorder: reads,
                               problems: problems, hasPassed: { _ in passed })
        await check.pass()
        await check.pass()

        #expect(problems.open.map(\.sentence) == ["Ovation could not read which \(read.emails) it lost touch with "
            + "Gmail while sending (the store is locked), so the hourly check did not look for those. It tries again "
            + "every hour."])
        #expect(problems.open.map(\.occurrences) == [2])
        #expect(try Fixture.reread(id, in: container).sentStatus == (passed && read != .firstSends ? Self.found : Self.lost))

        await reads.fail([])
        await check.pass()
        #expect(problems.open.isEmpty)
    }

    @Test("the check runs at launch and then every hour, and never waits for real")
    func itRunsAtLaunchAndHourly() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(Self.lost, to: container)
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let slept = SleepLog()

        await Self.check(container, mailbox: mailbox, sleep: { try await slept.add($0) }).run()

        #expect(await mailbox.queries.count == 2)
        #expect(await slept.durations == [.seconds(3_600), .seconds(3_600)])
    }

    @Test("starting the check runs a pass at once, before any hour has passed", .timeLimit(.minutes(1)))
    func startRunsAPassAtOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(Self.lost, to: container)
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

        #expect(await mailbox.queries == [Self.query(for: 1_123)])
    }
}

actor ReadsThatFail: SentFolderRecording {
    enum Read: CaseIterable, Sendable {
        case firstSends, corrections, resends

        var emails: String {
            switch self {
            case .firstSends: return "invoices"
            case .corrections: return "corrections"
            case .resends: return "reminders and copies"
            }
        }
    }
    struct Unreadable: LocalizedError {
        var errorDescription: String? { "the store is locked" }
    }

    private let real: SentFolderRecorder
    private var failing: Set<Read>

    init(_ container: ModelContainer, failing: Set<Read>) {
        real = SentFolderRecorder(modelContainer: container)
        self.failing = failing
    }

    func fail(_ reads: Set<Read>) { failing = reads }

    private func refuse(_ read: Read) throws { if failing.contains(read) { throw Unreadable() } }

    func everySendWaiting() async throws -> Set<WaitingSend> { try await real.everySendWaiting() }
    func lostSendsToCheck() async throws -> [LostSendToCheck] {
        try refuse(.firstSends)
        return try await real.lostSendsToCheck()
    }

    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws {
        try await real.recordLooks(foundNothing: foundNothing, couldNotTell: couldNotTell, at: moment)
    }

    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        try await real.settleSend(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func correctionsToCheck() async throws -> [CorrectionToCheck] {
        try refuse(.corrections)
        return try await real.correctionsToCheck()
    }

    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome {
        try await real.settleCorrection(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func messagesMissingAnIdentifier() async throws -> [MessageMissingAnIdentifier] {
        try await real.messagesMissingAnIdentifier()
    }

    func fill(_ missing: MessageMissingAnIdentifier, with identity: SentMailIdentity) async throws {
        try await real.fill(missing, with: identity)
    }

    func resendsToCheck() async throws -> [ResendToCheck] {
        try refuse(.resends)
        return try await real.resendsToCheck()
    }

    func settleResend(_ resend: ResendToCheck, as found: SentMailFound,
                      weighedAgainst: Set<UUID>) async throws -> InvoiceSender.ResendSettled {
        try await real.settleResend(resend, as: found, weighedAgainst: weighedAgainst)
    }
}

actor SleepLog {
    private(set) var durations: [Duration] = []
    func add(_ duration: Duration) throws {
        durations.append(duration)
        if durations.count >= 2 { throw CancellationError() }
    }
}

@MainActor
struct SentFolderMailboxTests {

    @Test("a sign in not connected for every approved scope gives no mailbox, and never opens a browser")
    func notConnectedIsNoMailbox() {
        let connection = FakeConnection(connected: false, connectFails: false)

        #expect(OvationGmail.mailbox(connection: { connection }).isNotSignedIn)
        #expect(connection.connects == 0)
    }

    @Test("a build that does not reach Gmail is its own answer, never a missing sign in")
    func nosignInIsNoMailbox() {
        guard case .doesNotReachGmail = OvationGmail.mailbox(connection: { nil }) else {
            Issue.record("a build that does not reach Gmail was read as something else")
            return
        }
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
