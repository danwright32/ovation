import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SignedOutOfGmailTests {

    private typealias Fixture = LostSendFixture

    private static let lost = SentStatus.attempting(Fixture.attempt())
    private static let sentence = "Ovation is not signed in to Gmail, so it cannot look in the Sent folder for an email "
        + "it lost touch with while sending. Sign in and it looks straight away."

    private static let notReached = "You are signed in to Gmail, but Ovation could not reach it to look for the email it "
        + "lost touch with. It tries again every hour."
    private static let looking = "You are signed in to Gmail. Ovation is looking in the Sent folder for the email it lost "
        + "touch with while sending."

    @MainActor
    private final class World {
        let container: ModelContainer
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let connection: HeldConnection
        var access: SentFolderMailbox
        var passed = Set(SentMatchKind.allCases)
        var moment = Fixture.anHourOn
        private(set) var check: SentFolderCheck!

        init(signedInReads mailbox: any GmailMailboxReading = FakeMailbox(ids: [], messages: [:]),
             access: SentFolderMailbox = .notSignedIn, waiting: Bool = true,
             recorder: (any SentFolderRecording)? = nil, connection: HeldConnection = HeldConnection(),
             launchedAt: Date? = nil) throws {
            container = try OvationSchema.container(inMemory: true)
            if waiting { _ = try Fixture.add(SignedOutOfGmailTests.lost, to: container) }
            self.access = access
            self.connection = connection
            connection.whenSignedIn = { [weak self] in self?.access = .readable(mailbox) }
            check = SentFolderCheck(recorder: recorder ?? SentFolderRecorder(modelContainer: container),
                                    mailbox: { [weak self] in self?.access ?? .doesNotReachGmail },
                                    problems: problems, now: { [weak self] in self?.moment ?? Fixture.anHourOn },
                                    hasPassed: { [weak self] in self?.passed.contains($0) == true },
                                    launchedAt: launchedAt, signingInWith: { connection }, sleep: { _ in throw CancellationError() })
        }

        var entry: Problem? { problems.open.first { $0.kind == .signedOutOfGmail } }
        var notReached: Problem? { problems.open.first { $0.kind == .gmailNotReached } }
    }

    private static func until(_ done: @MainActor () async -> Bool) async throws {
        for _ in 0..<1_000 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("what the test waited for never happened")
    }

    @Test("signed out with a lost email raises one entry saying what to do, and passes after it raise no second")
    func signedOutIsSaid() async throws {
        let world = try World()

        await world.check.pass()
        await world.check.pass()

        #expect(world.problems.open.map(\.kind) == [.signedOutOfGmail])
        #expect(world.entry?.sentence == Self.sentence)
        #expect(world.entry?.shortName == "Gmail signed out")
    }

    @Test("an email of any kind the search is proven for raises the entry, and none of a kind it is not",
          arguments: SentMatchKind.allCases, [true, false])
    func onlyAKindLookedForIsWaiting(kind: SentMatchKind, passed: Bool) async throws {
        let world = try World(waiting: false, recorder: OneWaiting(kind))
        world.passed = passed ? [kind] : Set(SentMatchKind.allCases).subtracting([kind])

        await world.check.pass()

        #expect((world.entry != nil) == passed)
    }

    @Test("signed out with only an email no look can run for says nothing, and an entry about it goes",
          arguments: SentMatchKind.allCases)
    func anEmailNoLookCanRunForIsNotWaiting(kind: SentMatchKind) async throws {
        let recorder = try OneWaiting(kind)
        let world = try World(waiting: false, recorder: recorder)
        await world.check.pass()
        try #require(world.entry != nil)

        await recorder.leaveOnlyWhatCannotBeToldApart()
        await world.check.pass()
        #expect(world.problems.open.isEmpty)

        await world.check.pass()
        #expect(world.problems.open.isEmpty)
    }

    @Test("signed out while a send is still under way says nothing until a look would search for it",
          arguments: SentMatchKind.allCases)
    func aSendUnderWayIsNotWaiting(kind: SentMatchKind) async throws {
        let world = try World(waiting: false, recorder: OneWaiting(kind), launchedAt: Fixture.begun.addingTimeInterval(-60))
        world.moment = Fixture.begun.addingTimeInterval(599)
        await world.check.pass()
        #expect(world.problems.open.isEmpty)

        world.moment = Fixture.begun.addingTimeInterval(600)
        await world.check.pass()
        #expect(world.problems.open.map(\.kind) == [.signedOutOfGmail])
    }

    @Test("signed out after Gmail answered a look with an error, only being signed out is said")
    func signedOutTakesTheErrorsPlace() async throws {
        let failing = FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 500))
        let world = try World(access: .readable(failing))
        await world.check.pass()
        try #require(world.problems.open.map(\.kind) == [.gmailCouldNotBeRead])

        world.access = .notSignedIn
        await world.check.pass()

        #expect(world.problems.open.map(\.kind) == [.signedOutOfGmail])
    }

    @Test("signed out with no email waiting says nothing")
    func nothingWaitingSaysNothing() async throws {
        let world = try World(waiting: false)

        await world.check.pass()

        #expect(world.problems.open.isEmpty)
    }

    @Test("a build that does not reach Gmail says nothing about signing in")
    func aBuildThatDoesNotReachGmailSaysNothing() async throws {
        let world = try World(access: .doesNotReachGmail)

        await world.check.pass()

        #expect(world.problems.open.isEmpty)
    }

    @Test("reading the entry keeps it open, and the next look leaves it read")
    func readingItLeavesItStanding() async throws {
        let world = try World()
        await world.check.pass()
        world.problems.acknowledge(try #require(world.entry).id, now: Fixture.anHourOn)

        world.moment = Fixture.anHourOn.addingTimeInterval(3_600)
        await world.check.pass()

        #expect(world.entry?.acknowledgedAt == Fixture.anHourOn)
        #expect(world.entry?.lastRaised == world.moment)
    }

    @Test("the entry goes once Ovation is signed in and a look has run, whatever Gmail answered",
          arguments: zip([nil, GmailReadFailure.answered(status: 500), .unreachable],
                         [[], [ProblemKind.gmailCouldNotBeRead], [.gmailNotReached]]))
    func aLookThatRanClearsIt(failure: GmailReadFailure?, said: [ProblemKind]) async throws {
        let world = try World()
        await world.check.pass()
        try #require(world.entry != nil)

        world.access = .readable(FakeMailbox(ids: [], messages: [:], searchFailure: failure))
        await world.check.pass()

        #expect(world.entry == nil)
        #expect(world.problems.open.map(\.kind) == said)
    }

    @Test("a look that followed a sign in and could not reach Gmail says so in place of being signed out",
          arguments: [true, false])
    func aLookAfterSigningInThatMissedGmailSaysSo(pressedHere: Bool) async throws {
        let offline = FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)
        let world = try World(signedInReads: offline)
        await world.check.pass()
        try #require(world.entry != nil)
        world.connection.finish()

        if pressedHere {
            await world.check.signIn.press()
        } else {
            world.access = .readable(offline)
            await world.check.lookIfSignedInSince()
        }

        #expect(world.problems.open.map(\.kind) == [.gmailNotReached])
        #expect(world.notReached?.sentence == Self.notReached)
        #expect(world.notReached?.shortName == "Gmail not reached")
        #expect(world.check.signIn.state == .idle)
    }

    @Test("an hourly look that cannot reach Gmail, with nobody having signed in, says nothing")
    func anOrdinaryLookThatMissedGmailSaysNothing() async throws {
        let world = try World(access: .readable(FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)))

        await world.check.pass()
        await world.check.pass()

        #expect(world.problems.open.isEmpty)
    }

    private static func notReachedWorld() async throws -> World {
        let world = try World(signedInReads: FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable))
        await world.check.pass()
        world.connection.finish()
        await world.check.signIn.press()
        try #require(world.problems.open.map(\.kind) == [.gmailNotReached])
        return world
    }

    @Test("Gmail not reached stands, still read, while later looks miss Gmail too, and goes once one reads the folder")
    func notReachedGoesOnceTheFolderIsRead() async throws {
        let world = try await Self.notReachedWorld()
        world.problems.acknowledge(try #require(world.notReached).id, now: Fixture.anHourOn)

        await world.check.pass()
        #expect(world.notReached?.occurrences == 1)
        #expect(world.notReached?.acknowledgedAt == Fixture.anHourOn)

        world.access = .readable(FakeMailbox(ids: [], messages: [:]))
        await world.check.pass()
        #expect(world.problems.open.isEmpty)
    }

    @Test("Gmail not reached gives way to the error Gmail answered a later look with")
    func anErrorTakesTheNotReachedEntrysPlace() async throws {
        let world = try await Self.notReachedWorld()

        world.access = .readable(FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 500)))
        await world.check.pass()

        #expect(world.problems.open.map(\.kind) == [.gmailCouldNotBeRead])
    }

    @Test("Gmail not reached goes once no email is waiting, at the next look or at the write that settled it",
          arguments: [true, false])
    func notReachedGoesWithTheEmail(atALook: Bool) async throws {
        let world = try await Self.notReachedWorld()
        let id = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).first).persistentModelID

        await world.check.lookIfSignedInSince()
        #expect(world.notReached?.occurrences == 1)

        try Fixture.cancel(id, in: world.container)
        if atALook { await world.check.pass() } else { await world.check.lookIfSignedInSince() }
        #expect(world.problems.open.isEmpty)
    }

    @Test("signed out again, or with no sign in to be had, Gmail not reached never stands beside what replaced it",
          arguments: [true, false])
    func notReachedNeverStandsBesideSignedOut(signedOut: Bool) async throws {
        let world = try await Self.notReachedWorld()

        world.access = signedOut ? .notSignedIn : .couldNotSetUp(reason: "the client file is unusable")
        await world.check.pass()

        #expect(world.problems.open.map(\.kind) == [signedOut ? .signedOutOfGmail : .gmailCouldNotBeSetUp])
    }

    @Test("two waiting emails are one entry, one look, and one word that Gmail was not reached")
    func twoWaitingEmailsAreOneEntry() async throws {
        let world = try World(signedInReads: FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable))
        _ = try Fixture.add(Self.lost, number: 1_124, to: world.container)
        await world.check.pass()
        #expect(world.problems.open.map(\.kind) == [.signedOutOfGmail])

        world.connection.finish()
        await world.check.signIn.press()
        #expect(world.problems.open.map(\.kind) == [.gmailNotReached])

        let mailbox = FakeMailbox(ids: [], messages: [:])
        world.access = .readable(mailbox)
        await world.check.pass()
        #expect(await mailbox.queries.count == 2)
        #expect(world.problems.open.isEmpty)
    }

    @Test("the entry stands while the look after signing in is still running")
    func itStandsUntilTheLookHasRun() async throws {
        let mailbox = HeldMailbox()
        let world = try World()
        await world.check.pass()

        world.access = .readable(mailbox)
        let looking = Task { await world.check.pass() }
        try await Self.until { await mailbox.searches == 1 }
        #expect(world.entry != nil)

        await mailbox.open()
        await looking.value
        #expect(world.entry == nil)
    }

    @Test("access that turns out to be revoked while looking raises the entry in the same pass")
    func accessLostWhileLookingIsSaid() async throws {
        let world = try World()
        world.access = .readable(AccessRevoked { world.access = .notSignedIn })

        await world.check.pass()

        #expect(world.entry?.sentence == Self.sentence)
    }

    @Test("the next pass clears the entry once no email is waiting, or the search is proven for none",
          arguments: [true, false])
    func nothingLeftClearsIt(canceled: Bool) async throws {
        let world = try World()
        await world.check.pass()
        try #require(world.entry != nil)

        if canceled {
            let id = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).first)
                .persistentModelID
            try Fixture.cancel(id, in: world.container)
        } else {
            world.passed = []
        }
        await world.check.pass()

        #expect(world.entry == nil)
    }

    @Test("a write that leaves no email waiting clears the entry at once, and one that leaves it raises nothing again")
    func aWriteClearsItAtOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(Self.lost, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let connection = HeldConnection()
        let check = SentFolderCheck(over: container, problems: problems, now: { Fixture.anHourOn },
                                    sentMatch: SentMatchPasses(read: { _ in true }), signingInWith: { connection })
        defer { check.stop() }
        await check.pass()
        try #require(problems.open.map(\.kind) == [.signedOutOfGmail])

        await check.lookIfSignedInSince()
        #expect(problems.open.map(\.occurrences) == [1])

        try Fixture.cancel(id, in: container)
        try await Self.until { problems.open.isEmpty }
        #expect(connection.connects == 0)
    }

    @Test("a sign in made anywhere else is followed by a look at once, and only while the entry is open",
          arguments: [true, false])
    func signingInElsewhereLooksAtOnce(entryIsOpen: Bool) async throws {
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let world = try World()
        if entryIsOpen { await world.check.pass() }

        world.access = .readable(mailbox)
        await world.check.lookIfSignedInSince()

        #expect(await mailbox.queries.count == (entryIsOpen ? 1 : 0))
        #expect(world.entry == nil)
    }

    @Test("a sign in that cannot be set up takes the entry's place")
    func couldNotSetUpTakesItsPlace() async throws {
        let world = try World()
        await world.check.pass()
        try #require(world.entry != nil)

        world.access = .couldNotSetUp(reason: "the client file is unusable")
        await world.check.pass()

        #expect(world.problems.open.map(\.kind) == [.gmailCouldNotBeSetUp])
    }

    @Test("a sign in that cannot be set up takes the place of the error Gmail last answered with")
    func couldNotSetUpTakesTheErrorsPlace() async throws {
        let failing = FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 500))
        let world = try World(access: .readable(failing))
        await world.check.pass()
        try #require(world.problems.open.map(\.kind) == [.gmailCouldNotBeRead])

        world.access = .couldNotSetUp(reason: "the client file is unusable")
        await world.check.pass()

        #expect(world.problems.open.map(\.kind) == [.gmailCouldNotBeSetUp])
    }

    @Test("reads that fail neither raise the entry nor clear it, since what is waiting is not known",
          arguments: [true, false])
    func afailedReadDecidesNothing(open: Bool) async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(Self.lost, to: container)
        let reads = ReadsThatFail(container, failing: open ? [] : [.firstSends])
        let world = try World(waiting: false, recorder: reads)
        await world.check.pass()
        try #require((world.entry != nil) == open)

        await reads.fail([.firstSends])
        await world.check.pass()

        #expect((world.entry != nil) == open)
    }

    @Test("the background check never opens a browser, however often it runs signed out")
    func theBackgroundNeverSignsIn() async throws {
        let connection = HeldConnection()
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(Self.lost, to: container)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let check = SentFolderCheck(over: container, problems: problems, now: { Fixture.anHourOn },
                                    sentMatch: SentMatchPasses(read: { _ in true }), signingInWith: { connection })
        defer { check.stop() }

        check.start()
        try await Self.until { !problems.open.isEmpty }
        await check.pass()
        await check.lookIfSignedInSince()

        #expect(problems.open.map(\.kind) == [.signedOutOfGmail])
        #expect(check.signIn.state == .idle)
        #expect(connection.connects == 0)
    }

    @Test("one press signs in, looks at once, records the lost email and clears the entry")
    func onePressSignsInAndLooks() async throws {
        let world = try World(signedInReads: Fixture.mailbox(["m1": Fixture.message()]))
        await world.check.pass()
        try #require(world.entry != nil)
        world.connection.finish()

        await world.check.signIn.press()

        #expect(world.connection.connects == 1)
        #expect(world.check.signIn.state == .idle)
        #expect(world.problems.open.isEmpty)
        let invoice = try #require(try ModelContext(world.container).fetch(FetchDescriptor<Invoice>()).first)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Fixture.foundAt))
    }

    @Test("a press while Google's page is up opens no second one, and the wait keeps the time it began")
    func onePressAtATime() async throws {
        let world = try World()
        await world.check.pass()
        let first = Task { await world.check.signIn.press() }
        try await Self.until { world.connection.connects == 1 }
        #expect(world.check.signIn.state == .waitingOnGoogle(since: Fixture.anHourOn))

        world.moment = Fixture.anHourOn.addingTimeInterval(30)
        await world.check.signIn.press()
        #expect(world.check.signIn.state == .waitingOnGoogle(since: Fixture.anHourOn))
        world.connection.finish()
        await first.value

        #expect(world.connection.connects == 1)
        #expect(world.check.signIn.state == .idle)
    }

    @Test("a look already running when sign in ends is followed by another")
    func aLookUnderWayIsFollowedByAnother() async throws {
        let mailbox = HeldMailbox()
        let world = try World(signedInReads: mailbox, access: .readable(mailbox))
        world.connection.finish()
        let underWay = Task { await world.check.pass() }
        try await Self.until { await mailbox.searches == 1 }

        let press = Task { await world.check.signIn.press() }
        try await Self.until { world.check.signIn.state == .looking(since: Fixture.anHourOn) }
        #expect(await mailbox.searches == 1)
        await mailbox.open()
        await underWay.value
        await press.value

        #expect(await mailbox.searches == 2)
        #expect(world.check.signIn.state == .idle)
    }

    @Test("a sign in that did not finish says why, looks for nothing, keeps the entry, and can be pressed again")
    func aSignInThatDidNotFinishSaysWhy() async throws {
        let mailbox = FakeMailbox(ids: [], messages: [:])
        let world = try World(signedInReads: mailbox)
        await world.check.pass()
        world.connection.finish(throwing: NotFinished())

        await world.check.signIn.press()

        #expect(world.check.signIn.state == .didNotFinish(why: "Google did not grant access."))
        #expect(world.check.signIn.state.sentence
            == "Signing in to Gmail did not finish. Google did not grant access.")
        #expect(world.entry != nil)
        #expect(await mailbox.queries.isEmpty)

        world.connection.finish()
        await world.check.signIn.press()
        #expect(world.connection.connects == 2)
        #expect(await mailbox.queries.count == 1)
        #expect(world.entry == nil)
    }

    @Test("a reason a sign in did not finish is not shown on an entry raised after that one went")
    func anOldReasonIsNotKept() async throws {
        let world = try World()
        await world.check.pass()
        world.connection.finish(throwing: NotFinished())
        await world.check.signIn.press()
        await world.check.pass()
        #expect(world.check.signIn.state == .didNotFinish(why: "Google did not grant access."))

        world.access = .readable(FakeMailbox(ids: [], messages: [:]))
        await world.check.pass()
        world.access = .notSignedIn
        await world.check.pass()

        #expect(world.entry != nil)
        #expect(world.check.signIn.state == .idle)
    }

    @Test("a press once Ovation is signed in already opens no browser and looks")
    func alreadySignedInOnlyLooks() async throws {
        var looks = 0
        let connection = HeldConnection()
        connection.isConnected = true
        let signIn = SignInToLook(connection: { connection }, now: { Fixture.anHourOn }) { looks += 1 }

        await signIn.press()

        #expect(connection.connects == 0)
        #expect(looks == 1)
        #expect(signIn.state == .idle)
    }

    @Test("a press that cannot reach a sign in says which cause it met", arguments: [true, false])
    func aPressWithNoSignInSaysWhy(isBroken: Bool) async throws {
        var looks = 0
        let signIn = SignInToLook(connection: { if isBroken { throw NotFinished() } else { return nil } },
                                  now: { Fixture.anHourOn }) { looks += 1 }

        await signIn.press()

        #expect(signIn.state == .didNotFinish(why: isBroken
            ? "Google did not grant access." : "This build of Ovation does not reach Gmail."))
        #expect(looks == 0)
    }

    private static let start = Fixture.begun
    private static let later = Fixture.anHourOn
    private static let states: [SigningIn] = [
        .idle, .waitingOnGoogle(since: start), .looking(since: start), .didNotFinish(why: "no answer"),
    ]
    private static let moves: [(SigningIn, SigningIn.Event, SigningIn)] = [
        (.idle, .pressed(at: later), .waitingOnGoogle(since: later)),
        (.didNotFinish(why: "no answer"), .pressed(at: later), .waitingOnGoogle(since: later)),
        (.waitingOnGoogle(since: start), .signedIn(at: later), .looking(since: later)),
        (.waitingOnGoogle(since: start), .failed(why: "refused"), .didNotFinish(why: "refused")),
        (.looking(since: start), .lookEnded, .idle),
        (.didNotFinish(why: "no answer"), .entryRaisedAfresh, .idle),
    ]

    @Test("each state moves only on the events that belong to it")
    func theStateMovesOnlyWhereItShould() {
        let events: [SigningIn.Event] = [
            .pressed(at: Self.later), .signedIn(at: Self.later), .failed(why: "refused"), .lookEnded, .entryRaisedAfresh,
        ]
        for state in Self.states {
            for event in events {
                let expected = Self.moves.first { $0.0 == state && $0.1 == event }?.2 ?? state
                #expect(state.after(event) == expected, "\(state) after \(event)")
            }
        }
    }

    @Test("only a look and a sign in that did not finish replace the entry's sentence")
    func whatEachStateSays() {
        #expect(Self.states.map(\.sentence) == [
            nil, nil, Self.looking, "Signing in to Gmail did not finish. no answer",
        ])
    }

    @Test("only a wait and a look count, from the moment each began, and never below nothing")
    func whatEachStateCounts() {
        let at = Self.start.addingTimeInterval(12.9)
        #expect(Self.states.map { $0.waitWords(at: at) } == [
            nil, "Waiting on Google in your browser, 12s", "Looking, 12s", nil,
        ])
        #expect(SigningIn.looking(since: Self.start).waitWords(at: Self.start.addingTimeInterval(-3)) == "Looking, 0s")
    }

    private static let reasons: [(any Error, String)] = [
        (GmailAuthManager.AuthError.exchangeFailed("Timed out waiting for Google. Close any old browser tabs and try again."),
         "Timed out waiting for Google. Close any old browser tabs and try again."),
        (GmailAuthManager.AuthError.exchangeFailed("no code in redirect"), "No code in redirect."),
        (GmailAuthManager.AuthError.exchangeFailed("Google did not return a refresh token. Revoke prior access and retry."),
         "Google did not return a refresh token. Revoke prior access and retry."),
        (GmailAuthManager.AuthError.exchangeFailed("""
            {
              "error": "invalid_client",
              "error_description": "The provided client secret is invalid."
            }
            """), "The provided client secret is invalid."),
        (GmailAuthManager.AuthError.exchangeFailed(#"{"error": "invalid_grant"}"#), "Google answered invalid_grant."),
        (GmailAuthManager.AuthError.consentRefused("access_denied"), "Google did not grant access: access_denied."),
        (GmailAuthManager.AuthError.clientConfigUnusable("it is not JSON."),
         "The Gmail client configuration file is there but can't be used: it is not JSON."),
        (GmailAuthManager.AuthError.alreadyConnecting,
         "A Gmail sign-in is already in progress. Finish it in the browser."),
        (GmailAuthManager.AuthError.scopesNotGranted(["gmail.send"]),
         "Google granted less than was asked for. Not granted: gmail.send."),
        (GmailAuthManager.AuthError.listenerUnreachable,
         "Couldn't start the Gmail sign-in on this Mac, so the browser was not opened."),
        (GmailAuthManager.AuthError.tokenSaveFailed,
         "Couldn't save the Gmail credentials to disk. Check available storage and try again."),
        (NotFinished(), "Google did not grant access."),
    ]

    @Test("each reason a sign in did not finish stands as a sentence of its own, with one full stop")
    func eachReasonIsASentence() {
        for (error, said) in Self.reasons {
            #expect(SigningIn.reason(for: error) == said)
        }
    }

    private nonisolated static let madeUpTokens = #"{"access_token": "made up words", "unexpected": {"refresh_token": "more made up words"}}"#

    @Test("no part of an answer that is not a refusal or the package's own sentence is said on screen or aloud", arguments: [
        .exchangeFailed(madeUpTokens),
        .exchangeFailed("<!DOCTYPE html><html><body><h1>Sorry, made up page</h1></body></html>"),
        .exchangeFailed(""),
        .exchangeFailed("unknown"),
        .exchangeFailed("A sentence nobody has read."),
        .exchangeFailed("No code in redirect: made up words"),
        .exchangeFailed(#"{"error": "Made up words 123"}"#),
        .exchangeFailed(#"{"error": {"message": "made up words"}}"#),
        .refreshFailed(madeUpTokens),
        .consentRefused(madeUpTokens),
        .consentRefused(""),
    ] as [GmailAuthManager.AuthError])
    func anAnswerIsNeverShown(error: GmailAuthManager.AuthError) async {
        let signIn = SignInToLook(connection: { throw error }, now: { Self.start }, look: {})
        await signIn.press()

        let said = "Signing in to Gmail did not finish. Google's answer could not be read."
        #expect(signIn.state.sentence == said)
        #expect(RailFoot.announcement(from: .waitingOnGoogle(since: Self.start), to: signIn.state, among: []) == said)
    }

    @Test("a refusal says Google's words for it and nothing else its answer held")
    func aRefusalSaysOnlyItsOwnWords() {
        let answer = #"{"error": "invalid_grant", "error_description": "Bad Request", "access_token": "made up words"}"#
        #expect(SigningIn.reason(for: GmailAuthManager.AuthError.exchangeFailed(answer)) == "Bad Request.")
        #expect(SigningIn.reason(for: GmailAuthManager.AuthError.refreshFailed(answer)) == "Bad Request.")
    }
}

private struct NotFinished: LocalizedError {
    var errorDescription: String? { "Google did not grant access." }
}

@MainActor
private final class HeldConnection: GmailSignIn {
    var isConnected = false
    var whenSignedIn: () -> Void = {}
    private(set) var connects = 0
    private var answer: Result<Void, any Error>?
    private var waiting: CheckedContinuation<Void, any Error>?

    func finish(throwing error: (any Error)? = nil) {
        let result: Result<Void, any Error> = error.map { .failure($0) } ?? .success(())
        answer = result
        waiting?.resume(with: result)
        waiting = nil
    }

    func connectNow() async throws {
        connects += 1
        if let answer { try answer.get() } else { try await withCheckedThrowingContinuation { waiting = $0 } }
        isConnected = true
        whenSignedIn()
    }

    func validAccessToken() async throws -> String { "token" }
    func signalAuthExpired() throws { isConnected = false }
}

private actor HeldMailbox: GmailMailboxReading {
    private(set) var searches = 0
    private var isOpen = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        held.forEach { $0.resume() }
        held = []
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        searches += 1
        if !isOpen { await withCheckedContinuation { held.append($0) } }
        return SentFolderSearchPage(messageIDs: [], hasMore: false)
    }

    func message(_ id: String) async throws -> Data { throw GmailReadFailure.unreadable }
}

private struct AccessRevoked: GmailMailboxReading {
    let revoked: @MainActor @Sendable () -> Void

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        await revoked()
        throw GmailReadFailure.unreachable
    }

    func message(_ id: String) async throws -> Data { throw GmailReadFailure.unreachable }
}

private actor OneWaiting: SentFolderRecording {
    private let kind: SentMatchKind
    private let container: ModelContainer
    private var cannotBeToldApart = false

    func leaveOnlyWhatCannotBeToldApart() { cannotBeToldApart = true }

    init(_ kind: SentMatchKind) throws {
        self.kind = kind
        container = try OvationSchema.container(inMemory: true)
    }

    @MainActor
    private static func lost(in container: ModelContainer) throws -> [LostSendToCheck] {
        let context = ModelContext(container)
        if try context.fetchCount(FetchDescriptor<Invoice>()) == 0 {
            _ = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: container)
        }
        return try SendsWaitingOnGmail.firstSends(in: ModelContext(container))
    }

    private func mail(_ send: LostSendToCheck) -> SentMailToFind {
        SentMailToFind(kind: kind, send: send.mail.send, number: send.mail.number, subject: send.mail.subject,
                       recipients: send.mail.recipients, begunAt: send.mail.begunAt, threadAskedFor: nil,
                       messageIDsRecorded: [], unidentifiedNearby: cannotBeToldApart, recordedGmailIDs: .none)
    }

    func everySendWaiting() async throws -> Set<WaitingSend> { [] }

    func lostSendsToCheck() async throws -> [LostSendToCheck] {
        guard kind == .firstSend else { return [] }
        return try await Self.lost(in: container).map {
            LostSendToCheck(invoice: $0.invoice, invoiceID: $0.invoiceID, client: $0.client, send: $0.send, mail: mail($0))
        }
    }

    func correctionsToCheck() async throws -> [CorrectionToCheck] {
        guard kind == .correction else { return [] }
        return try await Self.lost(in: container).map {
            CorrectionToCheck(invoice: $0.invoice, invoiceID: $0.invoiceID, client: $0.client, mail: mail($0))
        }
    }

    func resendsToCheck() async throws -> [ResendToCheck] {
        guard kind == .reminder || kind == .copy else { return [] }
        return try await Self.lost(in: container).map { ResendToCheck(client: $0.client, mail: mail($0)) }
    }

    func messagesMissingAnIdentifier() async throws -> [MessageMissingAnIdentifier] { [] }
    func fill(_ missing: MessageMissingAnIdentifier, with identity: SentMailIdentity) async throws {}

    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws {}

    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                    now: Date) async throws -> InvoiceSender.FoundOutcome { .nothingToSettle }

    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome { .nothingToSettle }

    func settleResend(_ resend: ResendToCheck, as found: SentMailFound,
                      weighedAgainst: Set<UUID>) async throws -> InvoiceSender.ResendSettled { .nothingToSettle }
}
