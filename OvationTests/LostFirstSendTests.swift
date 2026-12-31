import Foundation
import SwiftData
import Testing

@MainActor
struct LostFirstSendTests {

    private typealias Fixture = LostSendFixture

    private static let looked = Fixture.begun.addingTimeInterval(3_600)
    private static let looksAgain = " It looks again every hour and marks the invoice sent if the email is there."

    private static func problems() -> ProblemsStore { ProblemsStore(journal: InMemoryProblemsJournal()) }

    private static func lost(_ look: FirstSendLook, number: Int64? = 1_042,
                             startedAt: Date? = Fixture.begun) -> LostFirstSend {
        LostFirstSend(invoice: UUID(), number: number, client: "Cedar Hill Youth Orchestra", startedAt: startedAt,
                      look: look)
    }

    private static func check(_ container: ModelContainer, mailbox: (any GmailMailboxReading)?,
                              recorder: (any SentFolderRecording)? = nil, problems: ProblemsStore = problems(),
                              at now: Date = looked) -> SentFolderCheck {
        SentFolderCheck(recorder: recorder ?? SentFolderRecorder(modelContainer: container),
                        mailbox: { mailbox.map(SentFolderMailbox.readable) ?? .notSignedIn }, problems: problems,
                        now: { now }, hasPassed: { _ in true }, sleep: { _ in throw CancellationError() })
    }

    private static func read(_ id: PersistentIdentifier, in container: ModelContainer,
                             areLookedFor: Bool) throws -> LostFirstSend? {
        let context = ModelContext(container)
        let invoices = try context.fetch(FetchDescriptor<Invoice>())
        return try LostFirstSend(#require(invoices.first { $0.persistentModelID == id }),
                                 numbersShared: invoices.numbersSharedByOpenInvoices,
                                 firstSendsAreLookedFor: areLookedFor)
    }

    @Test("before any look the band and Read say Ovation has not looked yet")
    func notYetLooked() {
        let said = " It has not looked in Gmail's Sent folder yet. It tries every hour and marks the invoice sent if "
            + "the email is there."
        #expect(Self.lost(.notYet).band(at: Self.looked)
            == "Invoice 1042 may have gone out on 12 Nov; Ovation lost touch with Gmail before learning whether it went."
                + said + " If it never went out, mark it unsent.")
        #expect(Self.lost(.notYet).read(at: Self.looked)
            == "Ovation began sending invoice 1042, Cedar Hill Youth Orchestra, over an hour ago and lost touch with "
                + "Gmail before learning whether it went out." + said
                + " If it never went out, open the invoice and mark it unsent.")
    }

    private static let cannotLookFor = " Ovation cannot look for it in Gmail's Sent folder yet. Check Gmail's Sent folder yourself."

    @Test("while no look can run for the send, both say Ovation cannot look yet and send Dan to the folder")
    func cannotLook() {
        #expect(Self.lost(.cannotLook).band(at: Self.looked)
            == "Invoice 1042 may have gone out on 12 Nov; Ovation lost touch with Gmail before learning whether it went."
                + Self.cannotLookFor + " If it never went out, mark it unsent.")
        #expect(Self.lost(.cannotLook).read(at: Self.looked)
            == "Ovation began sending invoice 1042, Cedar Hill Youth Orchestra, over an hour ago and lost touch with "
                + "Gmail before learning whether it went out." + Self.cannotLookFor
                + " If it never went out, open the invoice and mark it unsent.")
        #expect(Self.lost(.cannotLook).nextChangeOfWords(after: Self.looked) == nil)
    }

    @Test("without a pass from the probe no look is promised, whatever an earlier look showed or the number says, and with one the words go back")
    func withoutAPassNoLookIsPromised() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        #expect(try Self.read(id, in: container, areLookedFor: false)?.look == .cannotLook)
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .notYet)

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:])).pass()
        #expect(try Self.read(id, in: container, areLookedFor: false)?.look == .cannotLook)
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: Self.looked))

        _ = try Fixture.add(.sent(route: .ovationSentIt, at: Fixture.begun), to: container)
        #expect(try Self.read(id, in: container, areLookedFor: false)?.look == .cannotLook)
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .numberShared)
    }

    @Test("Send unconfirmed says Ovation cannot look until the hourly check reads a pass from the probe, and goes back by itself then")
    func theProblemFollowsThePass() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        let throwaway = try ThrowawayDefaults()
        let probePass = SentMatchProbePass(defaults: throwaway.defaults)
        let sentMatch = SentMatchPasses(probePass)
        let watching = UnconfirmedSends(over: container, problems: problems, sentMatch: sentMatch, now: { Self.looked },
                                        sleep: { _ in try await Task.sleep(for: .seconds(86_400)) })
        defer { watching.stop() }
        let check = SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container),
                                    mailbox: { .doesNotReachGmail }, problems: problems, now: { Self.looked },
                                    hasPassed: { sentMatch.hasPassed($0) },
                                    sleep: { _ in throw CancellationError() })
        func said(_ words: String) async throws -> Bool {
            for _ in 0..<2_000 {
                if problems.open.first?.sentence.contains(words) == true { return true }
                try await Task.sleep(for: .milliseconds(5))
            }
            return false
        }
        await check.pass()
        #expect(try await said(Self.cannotLookFor))

        probePass.record(.firstSend, met: SentMatchKind.firstSend.requiredMarks, at: Self.looked)
        await check.pass()

        #expect(try await said(" It has not looked in Gmail's Sent folder yet. It tries every hour"))
        #expect(problems.open.map(\.shortName) == ["Send unconfirmed"])
    }

    @Test("after a look that found nothing both say when it was, on the day it was")
    func lookedAndDidNotFind() {
        let lost = Self.lost(.foundNothing(at: Self.looked))
        let time = BusinessCalendar.timeOfDay(for: Self.looked)
        for said in [lost.band(at: Self.looked.addingTimeInterval(60)), lost.read(at: Self.looked.addingTimeInterval(60))] {
            #expect(said.contains(" It last looked in Gmail's Sent folder at \(time) today and did not find it."
                + Self.looksAgain))
        }
    }

    @Test("a look before midnight reads yesterday after it, while it is still under two hours old")
    func alookBeforeMidnight() throws {
        let midnight = try #require(BusinessCalendar.startOfDay(forDayKey: "2026-11-13"))
        let lost = Self.lost(.foundNothing(at: midnight.addingTimeInterval(-1_200)))

        #expect(lost.band(at: midnight.addingTimeInterval(-60)).contains("at 11:40\u{a0}PM today and"))
        #expect(lost.band(at: midnight.addingTimeInterval(60)).contains("at 11:40\u{a0}PM yesterday and"))
        #expect(lost.nextChangeOfWords(after: midnight.addingTimeInterval(-60)) == midnight)
    }

    @Test("a look more than two hours old gives its day and says Ovation has not been able to look since, and its words change again when the year does")
    func anOldLook() throws {
        let lost = Self.lost(.foundNothing(at: Self.looked))
        let stale = Self.looked.addingTimeInterval(FirstSendLook.currentFor + 1)

        #expect(!lost.band(at: stale.addingTimeInterval(-1)).contains("since"))
        #expect(lost.band(at: stale).contains(" It last looked in Gmail's Sent folder on 12 Nov and did not find it, "
            + "and has not been able to look since. It tries again every hour and marks the invoice sent if the email "
            + "is there."))
        #expect(lost.nextChangeOfWords(after: Self.looked) == stale)
        let newYear = try #require(BusinessCalendar.startOfDay(forDayKey: "2027-01-01"))
        #expect(lost.nextChangeOfWords(after: stale) == newYear)
        #expect(lost.nextChangeOfWords(after: newYear) == nil)
    }

    @Test("after a look that could not tell, both say so, on the day it was, and send Dan to the folder; an old one says Ovation has not been able to look since")
    func lookedAndCouldNotTell() throws {
        let checkIt = " Check Gmail's Sent folder yourself. If it never went out, "
        let lost = Self.lost(.couldNotTell(at: Self.looked))
        let time = BusinessCalendar.timeOfDay(for: Self.looked)
        let soon = Self.looked.addingTimeInterval(60)
        let said = " It last looked in Gmail's Sent folder at \(time) today and could not tell whether the email is "
            + "there. It looks again every hour." + checkIt
        #expect(lost.band(at: soon)
            == "Invoice 1042 may have gone out on 12 Nov; Ovation lost touch with Gmail before learning whether it went."
                + said + "mark it unsent.")
        #expect(lost.read(at: soon)
            == "Ovation began sending invoice 1042, Cedar Hill Youth Orchestra, over an hour ago and lost touch with "
                + "Gmail before learning whether it went out." + said + "open the invoice and mark it unsent.")

        let midnight = try #require(BusinessCalendar.startOfDay(forDayKey: "2026-11-13"))
        let late = Self.lost(.couldNotTell(at: midnight.addingTimeInterval(-1_200)))
        #expect(late.band(at: midnight.addingTimeInterval(60)).contains("at 11:40\u{a0}PM yesterday and could not tell"))
        #expect(late.nextChangeOfWords(after: midnight.addingTimeInterval(-60)) == midnight)

        let stale = Self.looked.addingTimeInterval(FirstSendLook.currentFor + 1)
        #expect(!lost.band(at: stale.addingTimeInterval(-1)).contains("since"))
        #expect(lost.band(at: stale).contains(" It last looked in Gmail's Sent folder on 12 Nov and could not tell "
            + "whether the email is there, and has not been able to look since. It tries again every hour." + checkIt))
        #expect(lost.nextChangeOfWords(after: Self.looked) == stale)
    }

    @Test("a look that could not tell records that it could not, a later look replaces it, and a failed read leaves it standing")
    func alookThatCouldNotTellIsRecorded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let two = Fixture.mailbox(["m1": Fixture.message("m1"), "m2": Fixture.message("m2")])
        let nothing = FakeMailbox(ids: [], messages: [:])
        let later = Self.looked.addingTimeInterval(3_600)

        await Self.check(container, mailbox: nothing).pass()
        await Self.check(container, mailbox: two, at: later).pass()
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .couldNotTell(at: later))

        for failure in [GmailReadFailure.unreachable, .answered(status: 503), .unreadable] {
            await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:], searchFailure: failure),
                             at: later.addingTimeInterval(60)).pass()
            #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .couldNotTell(at: later))
        }

        let last = later.addingTimeInterval(3_600)
        await Self.check(container, mailbox: nothing, at: last).pass()
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: last))

        await Self.check(container, mailbox: two, at: last).pass()
        try await Fixture.markUnsent(id, in: container)
        #expect(try !Fixture.reread(id, in: container).lastLookCouldNotTell)
        await Self.check(container, mailbox: two, at: last).pass()
        #expect(try Fixture.reread(id, in: container).lastLookedForTheSendAt == nil)
    }

    @Test("a send Gmail shows, which another send could still be, is a look that could not tell")
    func arefusedSettleIsALook() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let recorder = RecorderThatCannotSave(container)
        await recorder.settleNothing()

        await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]), recorder: recorder).pass()

        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .couldNotTell(at: Self.looked))
    }

    @Test("a look Gmail answered with an error, or with nothing Ovation could read, is said with why, and clears once Gmail is read or nothing is left to look for",
          arguments: [(GmailReadFailure.answered(status: 503), "Gmail answered Ovation's look in its Sent folder with an error (503)", true),
                      (.unreadable, "Ovation could not read Gmail's answer to its look in the Sent folder", false)])
    func alookGmailWouldNotAnswerIsSaid(failure: GmailReadFailure, begins: String, readLater: Bool) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        func pass(_ mailbox: FakeMailbox) async { await Self.check(container, mailbox: mailbox, problems: problems).pass() }
        let failing = FakeMailbox(ids: [], messages: [:], searchFailure: failure)

        await pass(failing)
        #expect(problems.open.map(\.shortName) == ["Gmail not read"])
        #expect(problems.open.map(\.sentence) == [begins + ", so an email it lost touch with may have gone out without "
            + "Ovation knowing. It tries again every hour."])

        await pass(FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable))
        #expect(problems.open.map(\.shortName) == ["Gmail not read"])

        if readLater {
            await pass(FakeMailbox(ids: [], messages: [:]))
        } else {
            try Fixture.cancel(id, in: container)
            await pass(failing)
        }
        #expect(problems.open.isEmpty)
    }

    enum StillUnread: String, CaseIterable, CustomTestStringConvertible {
        case theInvoicesCouldNotBeRead, everySendIsUnderWay, aMessageNearbyHasNoID, gmailNotSignedIn, notSignedInAndNoID
        var testDescription: String { rawValue }
        var noLookCanRun: Bool { self == .aMessageNearbyHasNoID || self == .notSignedInAndNoID }
        var stands: String { self == .gmailNotSignedIn ? "Gmail signed out" : "Gmail not read" }
    }

    @Test("Gmail not read stays while a pass gets no answer from Gmail and something is left to look for, or gives way to Gmail signed out",
          arguments: StillUnread.allCases)
    func gmailNotReadWaitsForAnAnswer(still: StillUnread) async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:], searchFailure: .unreadable),
                         problems: problems).pass()
        #expect(problems.open.map(\.shortName) == ["Gmail not read"])
        let answering = FakeMailbox(ids: [], messages: [:])

        switch still {
        case .theInvoicesCouldNotBeRead:
            await Self.check(container, mailbox: answering, recorder: ReadsThatFail(container, failing: [.firstSends]),
                             problems: problems).pass()
        case .everySendIsUnderWay:
            await SentFolderCheck(recorder: SentFolderRecorder(modelContainer: container),
                                  mailbox: { .readable(answering) }, problems: problems,
                                  now: { Fixture.begun.addingTimeInterval(60) }, hasPassed: { _ in true },
                                  launchedAt: Fixture.begun.addingTimeInterval(-60),
                                  sleep: { _ in throw CancellationError() }).pass()
        case .aMessageNearbyHasNoID, .notSignedInAndNoID:
            let context = ModelContext(container)
            let nameless = SentMessage(kind: .invoice, recipients: Fixture.recipients, copied: [], sentAt: Fixture.foundAt,
                                       subject: nil, gmailThreadID: nil, messageID: nil, gmailMessageID: nil,
                                       document: nil, figures: nil)
            nameless.establishedBy = .gmailAccepted
            context.insert(nameless)
            nameless.invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            try context.save()
            await Self.check(container, mailbox: still == .notSignedInAndNoID ? nil : answering, problems: problems).pass()
        case .gmailNotSignedIn:
            await Self.check(container, mailbox: nil, problems: problems).pass()
        }

        #expect(await answering.queries.isEmpty)
        #expect(problems.open.map(\.shortName).filter { $0.hasPrefix("Gmail") } == [still.stands])

        guard !still.noLookCanRun else { return }
        await Self.check(container, mailbox: answering, problems: problems).pass()
        #expect(!problems.open.contains { $0.shortName == "Gmail not read" })
    }

    @Test("a send whose Send not recorded clears because Gmail no longer shows it is Send unconfirmed again at once")
    func aclearedFindIsUnconfirmedAtOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]),
                         recorder: RecorderThatCannotSave(container), problems: problems).pass()
        let found = try #require(problems.open.first { $0.kind == .foundSendNotRecorded })
        let (slept, asleep) = AsyncStream.makeStream(of: Void.self)
        let watching = UnconfirmedSends(over: container, problems: problems, sentMatch: .allPassed, now: { Self.looked }, sleep: { _ in
            asleep.yield()
            try await Task.sleep(for: .seconds(86_400))
        })
        defer { watching.stop() }
        var sleeps = slept.makeAsyncIterator()
        _ = await sleeps.next()
        #expect(problems.open.map(\.shortName) == ["Send not recorded"])

        _ = problems.resolve(found.id, because: "Gmail no longer shows it", now: Self.looked)
        for _ in 0..<2_000 where problems.open.isEmpty { try await Task.sleep(for: .milliseconds(5)) }

        #expect(problems.open.map(\.shortName) == ["Send unconfirmed"])
    }

    @Test("while a message of the invoice near the send has no id to tell it apart, no look is promised, and once it has one the words go back")
    func amessageWithNoIDNearbyStopsTheLook() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:])).pass()
        let context = ModelContext(container)
        let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let nameless = SentMessage(kind: .invoice, recipients: Fixture.recipients, copied: [], sentAt: Fixture.foundAt, subject: nil,
                                   gmailThreadID: nil, messageID: nil, gmailMessageID: nil, document: nil, figures: nil)
        nameless.establishedBy = .gmailAccepted
        context.insert(nameless)
        nameless.invoice = invoice
        try context.save()
        let mailbox = Fixture.mailbox(["m1": Fixture.message()])

        await Self.check(container, mailbox: mailbox).pass()

        #expect(await mailbox.queries.isEmpty)
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .cannotLook)

        nameless.gmailMessageID = "gm-told-apart"
        try context.save()
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: Self.looked))
    }

    @Test("a number another open invoice carries is said, with what makes Ovation look, and canceling the other one changes the words")
    func anumberCarriedTwice() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let other = try Fixture.add(.sent(route: .ovationSentIt, at: Fixture.begun), to: container)

        let said = " Another invoice also carries the number 1123, so Ovation cannot tell from Gmail which of them an "
            + "email was for, and is not looking for this one. It will look once the other invoice is canceled. If "
            + "this one never went out, "
        let lost = try #require(try Self.read(id, in: container, areLookedFor: true))
        #expect(lost.look == .numberShared)
        #expect(lost.band(at: Self.looked).hasSuffix(said + "mark it unsent."))
        #expect(lost.read(at: Self.looked).hasSuffix(said + "open the invoice and mark it unsent."))

        try Fixture.cancel(other, in: container)
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .notYet)
    }

    @Test("a send still under way is not lost, nor is a draft, a sent invoice or a canceled one")
    func whatIsNotLost() throws {
        let container = try OvationSchema.container(inMemory: true)
        let context = ModelContext(container)
        for status in [SentStatus.notSent, .sent(route: .ovationSentIt, at: Fixture.begun)] {
            _ = try Fixture.add(status, number: nil, to: container)
        }
        _ = try Fixture.add(.attempting(Fixture.attempt()), number: 1_125, to: container, canceled: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), number: 1_126, to: container)
        let invoices = try context.fetch(FetchDescriptor<Invoice>())
        let sending = try #require(invoices.first { $0.persistentModelID == id })

        #expect(invoices.compactMap { LostFirstSend($0, numbersShared: [], firstSendsAreLookedFor: true) }.map(\.number) == [1_126])
        #expect(LostFirstSend(sending, numbersShared: [], underWay: [sending.id], firstSendsAreLookedFor: true) == nil)
    }

    @Test("an invoice stored as could not determine, with no send on record, claims no look")
    func aninvoiceWithNoSendOnRecord() {
        #expect(Self.lost(.never, startedAt: nil).band(at: Self.looked)
            == "Invoice 1042 may have gone out; Ovation lost touch with Gmail before learning whether it went. "
                + "If it never went out, mark it unsent.")
    }

    @Test("a look that finds nothing records when it looked, and one Gmail refused leaves the earlier time standing")
    func alookIsRecorded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let later = Self.looked.addingTimeInterval(3_600)

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:])).pass()
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: Self.looked))

        for failure in [GmailReadFailure.unreachable, .answered(status: 503), .unreadable] {
            await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:], searchFailure: failure),
                             at: later).pass()
            #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: Self.looked))
        }
        await Self.check(container, mailbox: nil, at: later).pass()
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: Self.looked))

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:]), at: later).pass()
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .foundNothing(at: later))
    }

    @Test("a look is recorded only on the send it was for: marked unsent, or sent again since, it says nothing")
    func alookBelongsToItsSend() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let recorder = SentFolderRecorder(modelContainer: container)
        let listed = try await recorder.lostSendsToCheck()
        try await recorder.recordLooks(foundNothing: listed, couldNotTell: [], at: Self.looked)
        #expect(try Fixture.reread(id, in: container).lastLookedForTheSendAt == Self.looked)

        try await Fixture.markUnsent(id, in: container)
        #expect(try Fixture.reread(id, in: container).lastLookedForTheSendAt == nil)
        try await recorder.recordLooks(foundNothing: listed, couldNotTell: [], at: Self.looked)
        #expect(try Fixture.reread(id, in: container).lastLookedForTheSendAt == nil)

        try Fixture.sendAgain(id, .attempting(Fixture.attempt(from: Fixture.anHourOn)), in: container)
        try await recorder.recordLooks(foundNothing: listed, couldNotTell: [], at: Self.looked)
        #expect(try Self.read(id, in: container, areLookedFor: true)?.look == .notYet)
    }

    @Test("a look whose time cannot be saved is said, and clears itself once one is")
    func alookThatCannotBeSavedIsSaid() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        let recorder = RecorderThatCannotSave(container)
        let mailbox = FakeMailbox(ids: [], messages: [:])

        await Self.check(container, mailbox: mailbox, recorder: recorder, problems: problems).pass()

        #expect(problems.open.map(\.shortName) == ["Look not saved"])
        #expect(problems.open.map(\.sentence) == ["Ovation looked in Gmail's Sent folder and could not save when it "
            + "looked (the disk is full), so an invoice may say it has not looked when it has. It tries again every "
            + "hour."])
        await recorder.mend()
        await Self.check(container, mailbox: mailbox, recorder: recorder, problems: problems).pass()
        #expect(problems.open.isEmpty)
    }

    @Test("a first send lost for under an hour raises nothing; over an hour it is Send unconfirmed, with the band's own words, until it settles",
          arguments: [true, false])
    func theProblemsLineComesAndGoes(found: Bool) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        func pass(at now: Date) async {
            await UnconfirmedSends(read: UnconfirmedSends.reading(container, sentMatch: .allPassed), problems: problems, now: { now }).pass()
        }

        await pass(at: Fixture.begun.addingTimeInterval(3_599))
        #expect(problems.open.isEmpty)

        await pass(at: Self.looked)
        #expect(problems.open.map(\.shortName) == ["Send unconfirmed"])
        #expect(problems.open.map(\.sentence) == [try #require(try Self.read(id, in: container, areLookedFor: true)).read(at: Self.looked)])

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:])).pass()
        await pass(at: Self.looked)
        #expect(problems.open.first?.sentence.contains(" today and did not find it.") == true)

        if found {
            await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()])).pass()
        } else {
            try await Fixture.markUnsent(id, in: container)
        }
        await pass(at: Self.looked)
        #expect(problems.open.isEmpty)
    }

    @Test("a send that ends without an answer is Send unconfirmed as soon as it ends, not at the next look")
    func asendThatEndsIsLookedAtThen() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let invoice = try Fixture.reread(id, in: container).id
        let problems = Self.problems()
        let (slept, asleep) = AsyncStream.makeStream(of: Void.self)
        SendsUnderWay.shared.began(invoice)
        let watching = UnconfirmedSends(over: container, problems: problems, sentMatch: .allPassed, now: { Self.looked }, sleep: { _ in
            asleep.yield()
            try await Task.sleep(for: .seconds(86_400))
        })
        defer { watching.stop() }
        var sleeps = slept.makeAsyncIterator()
        _ = await sleeps.next()
        #expect(problems.open.isEmpty)

        SendsUnderWay.shared.ended(invoice)
        for _ in 0..<2_000 where problems.open.isEmpty { try await Task.sleep(for: .milliseconds(5)) }

        #expect(problems.open.map(\.shortName) == ["Send unconfirmed"])
    }

    @Test("two lost first sends are a problem each, sharing one line in the foot")
    func twoLostSends() async throws {
        let container = try OvationSchema.container(inMemory: true)
        for number in [1_123, 1_124] as [Int64] { _ = try Fixture.add(.attempting(Fixture.attempt()), number: number, to: container) }
        let problems = Self.problems()
        await UnconfirmedSends(read: UnconfirmedSends.reading(container, sentMatch: .allPassed), problems: problems, now: { Self.looked }).pass()
        #expect(problems.open.count == 2)
        #expect(ProblemKind.sharingOneLine.contains(.sendUnconfirmed))
    }

    @Test("a send found that cannot be saved is Send not recorded, once, in place of Send unconfirmed, and clears when it is saved")
    func afoundSendThatCannotBeSaved() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let invoice = try Fixture.reread(id, in: container)
        let problems = Self.problems()
        await UnconfirmedSends(read: UnconfirmedSends.reading(container, sentMatch: .allPassed), problems: problems, now: { Self.looked }).pass()
        let recorder = RecorderThatCannotSave(container)
        let mailbox = Fixture.mailbox(["m1": Fixture.message()])

        for _ in 1...2 { await Self.check(container, mailbox: mailbox, recorder: recorder, problems: problems).pass() }
        await UnconfirmedSends(read: UnconfirmedSends.reading(container, sentMatch: .allPassed), problems: problems, now: { Self.looked }).pass()

        #expect(problems.open.map(\.shortName) == ["Send not recorded"])
        #expect(problems.open.map(\.sentence) == ["Gmail's Sent folder shows invoice 1123, Cedar Hill Youth Orchestra, "
            + "went out on 12 Nov, but Ovation could not record it as sent (the disk is full). It tries again every hour."])
        #expect(problems.open.foundNotRecorded(.invoice, for: invoice.id)?.at == Fixture.foundAt)
        #expect(problems.open.foundNotRecorded(.invoice, for: UUID()) == nil)
        #expect(FoundNotRecorded.band(number: 1_123, foundAt: Fixture.foundAt, readOn: .stamping(Self.looked)) == "Gmail's Sent folder shows invoice "
            + "1123 went out on 12 Nov, but Ovation could not record it as sent. It tries again every hour.")

        await recorder.mend()
        await Self.check(container, mailbox: mailbox, recorder: recorder, problems: problems).pass()
        #expect(problems.open.isEmpty)
        #expect(try Fixture.reread(id, in: container).sentStatus.wasSent)
    }

    @Test("Send not recorded clears when the email is no longer found, or the send is no longer looked for, and stays while Gmail cannot be read")
    func sendNotRecordedClears() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let problems = Self.problems()
        let recorder = RecorderThatCannotSave(container)
        func find() async {
            await Self.check(container, mailbox: Fixture.mailbox(["m1": Fixture.message()]), recorder: recorder,
                             problems: problems).pass()
        }
        func stands() -> Bool { problems.open.contains { $0.kind == .foundSendNotRecorded } }

        await find()
        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable),
                         recorder: recorder, problems: problems).pass()
        await Self.check(container, mailbox: nil, recorder: recorder, problems: problems).pass()
        #expect(stands())

        await Self.check(container, mailbox: FakeMailbox(ids: [], messages: [:]), recorder: recorder,
                         problems: problems).pass()
        #expect(!stands())

        await find()
        #expect(stands())
        try Fixture.cancel(id, in: container)
        await Self.check(container, mailbox: nil, recorder: recorder, problems: problems).pass()
        #expect(!stands())
    }

    @Test("every kind of email Ovation finds and cannot save says which it was", arguments: [
        (FoundNotRecorded.Email.invoice, "invoice 1042, Cedar Hill,"),
        (.correction, "the correction to invoice 1042, Cedar Hill,"),
        (.reminder, "a reminder of invoice 1042, Cedar Hill,"), (.copy, "a copy of invoice 1042, Cedar Hill,"),
    ])
    func everyKindSaysWhich(email: FoundNotRecorded.Email, named: String) {
        let found = FoundNotRecorded(email: email, id: UUID(), number: 1_042, client: "Cedar Hill",
                                     foundAt: Fixture.foundAt)
        #expect(found.sentence == "Gmail's Sent folder shows \(named) went out on 12 Nov, but Ovation could not record "
            + "it as sent (the disk is full). It tries again every hour.")
        #expect(FoundNotRecorded.named(by: found.subject)
            == .init(email: email, id: found.id, found: FoundSend(at: Fixture.foundAt)))
    }

    @Test("a sentence that dates a send adds the year once the business year it went in is over, and not before")
    func anOldSendIsDatedWithItsYear() throws {
        let newYear = try #require(BusinessCalendar.startOfDay(forDayKey: "2027-01-01"))
        let (lastMinute, firstMinute) = (newYear.addingTimeInterval(-60), newYear.addingTimeInterval(60))
        let found = FoundNotRecorded(email: .reminder, id: UUID(), number: 1_042, client: nil, foundAt: Fixture.foundAt)
        let stale = Self.lost(.foundNothing(at: Fixture.begun))
        func said(at now: Date) -> [String] {
            let today = BusinessDate.stamping(now)
            return [
                FoundNotRecorded.band(number: 1_042, foundAt: Fixture.foundAt, readOn: today),
                FoundNotRecorded.band(correctionTo: 1_042, foundAt: Fixture.foundAt, readOn: today),
                found.sentence(because: TheDiskIsFull(), readOn: today),
                InvoiceMail.shootAlreadyWent("Spring gala", on: 1_042, found: FoundSend(at: Fixture.foundAt), readOn: today),
                stale.band(at: now),
                stale.read(at: now),
            ]
        }

        for sentence in said(at: lastMinute) {
            #expect(sentence.contains(" on 12 Nov") && !sentence.contains("2026"), "\(sentence)")
        }
        for sentence in said(at: firstMinute) { #expect(sentence.contains(" on 12 Nov 2026"), "\(sentence)") }
        #expect(stale.band(at: firstMinute).components(separatedBy: " on 12 Nov 2026").count == 3)
        #expect(FoundNotRecorded.band(number: 1_042, foundAt: lastMinute, readOn: .stamping(firstMinute))
            .contains(" on 31 Dec 2026,"))
        #expect(FoundNotRecorded.band(number: 1_042, foundAt: firstMinute, readOn: .stamping(firstMinute))
            .contains(" on 1 Jan,"))
    }

    @Test("a subject that names no found email is not read as one", arguments: [nil, "", "1042", "invoice/x/1", "invoice/1/2/3"])
    func othersubjectsAreNotRead(subject: String?) {
        #expect(FoundNotRecorded.named(by: subject) == nil)
    }
}

actor RecorderThatCannotSave: SentFolderRecording {
    struct Full: LocalizedError { var errorDescription: String? { "the disk is full" } }

    private let real: SentFolderRecorder
    private var isFull = true
    private let beforeRefusing: @Sendable () async throws -> Void
    private(set) var refusals = 0

    init(_ container: ModelContainer, beforeRefusing: @escaping @Sendable () async throws -> Void = {}) {
        real = SentFolderRecorder(modelContainer: container)
        self.beforeRefusing = beforeRefusing
    }

    func mend() { isFull = false }

    private var settlesNothing = false
    func settleNothing() {
        isFull = false
        settlesNothing = true
    }

    private func refuse() async throws {
        guard isFull else { return }
        try await beforeRefusing()
        refusals += 1
        throw Full()
    }

    func everySendWaiting() async throws -> Set<WaitingSend> { try await real.everySendWaiting() }
    func lostSendsToCheck() async throws -> [LostSendToCheck] { try await real.lostSendsToCheck() }
    func correctionsToCheck() async throws -> [CorrectionToCheck] { try await real.correctionsToCheck() }
    func resendsToCheck() async throws -> [ResendToCheck] { try await real.resendsToCheck() }
    func messagesMissingAnIdentifier() async throws -> [MessageMissingAnIdentifier] {
        try await real.messagesMissingAnIdentifier()
    }

    func fill(_ missing: MessageMissingAnIdentifier, with identity: SentMailIdentity) async throws {
        try await refuse()
        try await real.fill(missing, with: identity)
    }

    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws {
        try await refuse()
        try await real.recordLooks(foundNothing: foundNothing, couldNotTell: couldNotTell, at: moment)
    }

    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        try await refuse()
        if settlesNothing { return .nothingToSettle }
        return try await real.settleSend(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome {
        try await refuse()
        if settlesNothing { return .nothingToSettle }
        return try await real.settleCorrection(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func settleResend(_ resend: ResendToCheck, as found: SentMailFound,
                      weighedAgainst: Set<UUID>) async throws -> InvoiceSender.ResendSettled {
        try await refuse()
        if settlesNothing { return .nothingToSettle }
        return try await real.settleResend(resend, as: found, weighedAgainst: weighedAgainst)
    }
}
