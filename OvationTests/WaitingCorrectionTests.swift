import Foundation
import SwiftData
import Testing

/// ovation#1003, PRD 11p and 11q. Every correction still waiting to settle is on its
/// invoice's band, on its row in the invoice list, and, once its send has gone
/// unconfirmed for an hour, in the problems list; all three clear once it settles.
@MainActor
struct WaitingCorrectionTests {

    /// A day the invoice is overdue on, so its row would otherwise read Remind with
    /// an age.
    private static let overdueDay = BusinessDate.stamping(CorrectionWorld.now.addingTimeInterval(13 * 86_400))

    /// Invoice 1042 with a correction taking the rehearsal off it, not sent.
    private static func corrected() async throws -> (world: CorrectionWorld, invoice: Invoice) {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        return (world, invoice)
    }

    /// Hands the correction to Gmail at `startedAt`, as the send writes it, and leaves
    /// Gmail's answer unknown.
    private static func unconfirmed(_ world: CorrectionWorld, since startedAt: Date,
                                    lookedFor: Bool = false) throws {
        let context = ModelContext(world.container)
        let correction = try #require(try context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        let invoice = try #require(correction.invoice)
        let figures = try #require(CorrectionSettlement(of: invoice)?.figures)
        correction.recordSendBegan(
            SendAttempt(destination: ["booker@client.example"], copied: [], wasRedirected: false,
                        renderSHA256: "abc123", startedAt: startedAt, document: nil),
            carrying: figures)
        if lookedFor { correction.recordSendState(.couldNotDetermine(checkedAt: startedAt.addingTimeInterval(60))) }
        try context.save()
    }

    private static func row(of invoice: Invoice, in world: CorrectionWorld) throws -> InvoiceListPresenter.Row {
        let read = try world.reread(invoice)
        let list = InvoiceListPresenter(invoices: [read], heldMoney: [:], today: overdueDay,
                                        sendsUnderWay: [], foundNotRecorded: [])
        return try #require(list.bands.flatMap(\.rows).first)
    }

    private static func band(of invoice: Invoice, in world: CorrectionWorld) throws -> String? {
        let context = ModelContext(world.container)
        let read = try #require(try context.fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == invoice.persistentModelID })
        return InvoiceScreenPresenter(
            invoice: read, footer: .fixed, launch: .beforeAnyFixture, today: overdueDay,
            serviceTypes: try context.fetch(FetchDescriptor<ServiceType>()), documentsRoot: nil
        ).correction?.band
    }

    private static func pass(over world: CorrectionWorld, problems: ProblemsStore, at now: Date) async {
        await UnconfirmedSends(read: UnconfirmedSends.reading(world.container, sentMatch: .allPassed),
                                     problems: problems, now: { now })
            .pass()
    }

    private static func unconfirmedProblems(_ problems: ProblemsStore) -> [Problem] {
        problems.open.filter { $0.kind == .sendUnconfirmed }
    }

    // MARK: the list's row

    @Test("a sent invoice with a correction not sent reads Review in place of its age and Remind, and Review opens the invoice")
    func acorrectionNotSentReadsReview() async throws {
        let (world, invoice) = try await Self.corrected()

        let row = try Self.row(of: invoice, in: world)

        #expect(row.action == "Review")
        #expect(row.age == nil)
        #expect(InvoiceListPresenter.Action.review == CorrectionFootWords.review,
                "the row and the invoice's foot name the one step two ways")
        #expect(InvoiceListPresenter.Action.destination(of: row.action ?? "", onADraftFromScratch: false)
                    == .theInvoiceScreen)
    }

    @Test("a correction whose send is unconfirmed reads Did it go? in place of its age and Remind, and opens the invoice",
          arguments: [false, true])
    func anunconfirmedCorrectionReadsDidItGo(lookedFor: Bool) async throws {
        let (world, invoice) = try await Self.corrected()
        try Self.unconfirmed(world, since: CorrectionWorld.now, lookedFor: lookedFor)

        let row = try Self.row(of: invoice, in: world)

        #expect(row.action == "Did it go?")
        #expect(row.age == nil)
        #expect(InvoiceListPresenter.Action.destination(of: "Did it go?", onADraftFromScratch: false)
                    == .theInvoiceScreen)
        #expect(InvoiceListPresenter.cardLine(for: "Did it go?") == nil)
        #expect(InvoiceListPresenter.cardLine(for: "Review") == nil)
    }

    @Test("with no correction waiting the same invoice reads Remind with its age")
    func withoutACorrectionTheRowIsUsual() throws {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()

        let row = try Self.row(of: invoice, in: world)

        #expect(row.action == "Remind")
        #expect(row.age == "7d")
    }

    // MARK: the problems list

    @Test("an unconfirmed send is raised as Send unconfirmed only once an hour has passed since it was handed to Gmail")
    func anunconfirmedSendIsRaisedAfterAnHour() async throws {
        let (world, _) = try await Self.corrected()
        let handed = CorrectionWorld.now
        try Self.unconfirmed(world, since: handed, lookedFor: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.pass(over: world, problems: problems, at: handed.addingTimeInterval(3_599))
        #expect(Self.unconfirmedProblems(problems).isEmpty, "raised before the hour was up")

        await Self.pass(over: world, problems: problems, at: handed.addingTimeInterval(3_601))
        let raised = try #require(Self.unconfirmedProblems(problems).first)
        #expect(Self.unconfirmedProblems(problems).count == 1)
        #expect(raised.subject == "1042")
        #expect(raised.sentence == "Ovation handed the correction to invoice 1042, Cedar Hill Youth Orchestra, "
                    + "to Gmail over an hour ago and cannot confirm it went out. Open the invoice to say whether it did.")
        #expect(ProblemKind.sendUnconfirmed.shortName(subject: raised.subject) == "Send unconfirmed")
    }

    @Test("a notice Dan has read stays read through the next pass")
    func areadNoticeStaysRead() async throws {
        let (world, _) = try await Self.corrected()
        try Self.unconfirmed(world, since: CorrectionWorld.now)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = CorrectionWorld.now.addingTimeInterval(7_200)
        await Self.pass(over: world, problems: problems, at: later)
        let raised = try #require(Self.unconfirmedProblems(problems).first)
        _ = problems.acknowledge(raised.id, now: later)

        await Self.pass(over: world, problems: problems, at: later.addingTimeInterval(3_600))

        #expect(Self.unconfirmedProblems(problems).first?.acknowledgedAt != nil)
    }

    @Test("a correction not sent is never raised as unconfirmed")
    func onlyAnUnconfirmedSendIsRaised() async throws {
        let (world, _) = try await Self.corrected()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.pass(over: world, problems: problems, at: CorrectionWorld.now.addingTimeInterval(86_400))

        #expect(Self.unconfirmedProblems(problems).isEmpty)
    }

    @Test("the next look is due when the oldest unconfirmed send not yet an hour old turns one, and none is due with nothing waiting")
    func thenextLookIsWhenASendTurnsAnHourOld() {
        let now = CorrectionWorld.now
        let waiting = [
            UnconfirmedSends.Unconfirmed.correction(invoice: nil, number: 1, client: nil, since: now.addingTimeInterval(-7_200)),
            UnconfirmedSends.Unconfirmed.correction(invoice: nil, number: 2, client: nil, since: now.addingTimeInterval(-600)),
            UnconfirmedSends.Unconfirmed.correction(invoice: nil, number: 3, client: nil, since: now.addingTimeInterval(-1_800)),
        ]
        #expect(UnconfirmedSends.nextLook(after: now, among: waiting) == now.addingTimeInterval(1_800))
        #expect(UnconfirmedSends.nextLook(after: now, among: []) == nil)
        #expect(UnconfirmedSends.nextLook(after: now, among: [waiting[0]]) == nil)
    }

    @Test("a pass that cannot read the invoices says so under its own name, keeps what it raised, and the next pass that reads clears it")
    func anunreadablePassIsSaid() async throws {
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let now = CorrectionWorld.now
        _ = problems.raise(kind: .sendUnconfirmed, subject: "1042", sentence: "kept", now: now,
                           ifOpenAndRead: .showAgain)
        struct Unreadable: Error {}

        await UnconfirmedSends(read: { throw Unreadable() }, problems: problems, now: { now }).pass()

        #expect(problems.open.contains { $0.kind == .unconfirmedSendsUnchecked })
        #expect(Self.unconfirmedProblems(problems).map(\.subject) == ["1042"])

        await UnconfirmedSends(read: { [] }, problems: problems, now: { now }).pass()

        #expect(!problems.open.contains { $0.kind == .unconfirmedSendsUnchecked })
        #expect(Self.unconfirmedProblems(problems).isEmpty)
    }

    @Test("a read could not look notice takes the next pass's reason and stays read")
    func areadUncheckedNoticeTakesTheNewReasonQuietly() async throws {
        struct Unreadable: LocalizedError {
            let reason: String
            var errorDescription: String? { reason }
        }
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let now = CorrectionWorld.now
        let anHourOn = now.addingTimeInterval(3_600)
        await UnconfirmedSends(read: { throw Unreadable(reason: "the first reason") }, problems: problems,
                                     now: { now }).pass()
        let id = try #require(problems.open.first { $0.kind == .unconfirmedSendsUnchecked }).id
        _ = problems.acknowledge(id, now: now)

        await UnconfirmedSends(read: { throw Unreadable(reason: "the second reason") }, problems: problems,
                                     now: { anHourOn }).pass()

        let after = try #require(problems.open.first { $0.kind == .unconfirmedSendsUnchecked })
        #expect(after.sentence == UnconfirmedSends.uncheckedSentence(reason: "the second reason"))
        #expect(after.lastRaised == anHourOn)
        #expect(after.occurrences == 2)
        #expect(after.acknowledgedAt == now)
    }

    @Test("a read unconfirmed send notice takes what the next pass says of it and stays read")
    func areadUnconfirmedNoticeTakesTheNewSentenceQuietly() async throws {
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let handed = CorrectionWorld.now
        let later = handed.addingTimeInterval(7_200)
        let anHourOn = later.addingTimeInterval(3_600)
        let before = UnconfirmedSends.Unconfirmed.correction(invoice: nil, number: 1042, client: "Cedar Hill", since: handed)
        let renamed = UnconfirmedSends.Unconfirmed.correction(invoice: nil, number: 1042, client: "Cedar Hill Youth Orchestra",
                                                          since: handed)
        await UnconfirmedSends(read: { [before] }, problems: problems, now: { later }).pass()
        let id = try #require(Self.unconfirmedProblems(problems).first).id
        _ = problems.acknowledge(id, now: later)

        await UnconfirmedSends(read: { [renamed] }, problems: problems, now: { anHourOn }).pass()

        let after = try #require(Self.unconfirmedProblems(problems).first)
        #expect(after.sentence == renamed.sentence(at: anHourOn))
        #expect(after.lastRaised == anHourOn)
        #expect(after.occurrences == 2)
        #expect(after.acknowledgedAt == later)
    }

    // MARK: all three at once

    @Test("one unconfirmed correction is on the band, the list and the problems list, and all three clear once It went out settles it")
    func allThreeClearOnceItSettles() async throws {
        let (world, invoice) = try await Self.corrected()
        try Self.unconfirmed(world, since: CorrectionWorld.now, lookedFor: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = CorrectionWorld.now.addingTimeInterval(7_200)
        await Self.pass(over: world, problems: problems, at: later)

        #expect(try Self.band(of: invoice, in: world)?.contains("may have gone out") == true)
        #expect(try Self.row(of: invoice, in: world).action == "Did it go?")
        #expect(Self.unconfirmedProblems(problems).count == 1)

        try await CorrectionSender(modelContainer: world.container).itWentOut(invoice.persistentModelID, now: later)
        await Self.pass(over: world, problems: problems, at: later)

        #expect(try Self.band(of: invoice, in: world) == nil)
        #expect(try Self.row(of: invoice, in: world).action == "Remind")
        #expect(Self.unconfirmedProblems(problems).isEmpty)
    }

    @Test("It did not go out takes the send off the problems list, and the row and the band go back to the correction not sent")
    func itDidNotGoOutClearsTheUnconfirmedSend() async throws {
        let (world, invoice) = try await Self.corrected()
        try Self.unconfirmed(world, since: CorrectionWorld.now, lookedFor: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = CorrectionWorld.now.addingTimeInterval(7_200)
        await Self.pass(over: world, problems: problems, at: later)

        try await CorrectionSender(modelContainer: world.container).itDidNotGoOut(invoice.persistentModelID)
        await Self.pass(over: world, problems: problems, at: later)

        #expect(Self.unconfirmedProblems(problems).isEmpty)
        #expect(try Self.row(of: invoice, in: world).action == "Review")
        #expect(try Self.band(of: invoice, in: world)?.contains("not sent") == true)
    }

    @Test("a write that settles the send clears the problem by itself, with no pass asked for")
    func asettlingWriteClearsTheProblem() async throws {
        let (world, invoice) = try await Self.corrected()
        try Self.unconfirmed(world, since: CorrectionWorld.now, lookedFor: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let later = CorrectionWorld.now.addingTimeInterval(7_200)
        let watching = UnconfirmedSends(over: world.container, problems: problems, sentMatch: .allPassed, now: { later },
                                              sleep: { _ in try await Task.sleep(for: .seconds(86_400)) })
        defer { watching.stop() }
        try await Self.until { !Self.unconfirmedProblems(problems).isEmpty }

        try await CorrectionSender(modelContainer: world.container).itWentOut(invoice.persistentModelID, now: later)

        try await Self.until { Self.unconfirmedProblems(problems).isEmpty }
    }

    @Test("the watch looks again by itself once an unconfirmed send turns an hour old")
    func thewatchLooksAgainWhenASendTurnsAnHourOld() async throws {
        let (world, _) = try await Self.corrected()
        let handed = CorrectionWorld.now
        try Self.unconfirmed(world, since: handed, lookedFor: true)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let clock = ManualClock(handed.addingTimeInterval(600))
        let asked = SleepsAsked()
        let watching = UnconfirmedSends(over: world.container, problems: problems, sentMatch: .allPassed, now: { clock.now },
                                              sleep: { duration in
                                                  await asked.add(duration)
                                                  guard clock.now < handed.addingTimeInterval(3_600) else {
                                                      try await Task.sleep(for: .seconds(86_400))
                                                      return
                                                  }
                                                  clock.now = handed.addingTimeInterval(3_600)
                                              })
        defer { watching.stop() }

        try await Self.until { !Self.unconfirmedProblems(problems).isEmpty }
        #expect(await asked.first == .seconds(3_000), "the first wait is not until the send turns an hour old")
    }

    @MainActor
    private final class ManualClock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private actor SleepsAsked {
        private(set) var all: [Duration] = []
        func add(_ duration: Duration) { all.append(duration) }
        var first: Duration? { all.first }
    }

    /// Waits on the condition itself, never a fixed time, and fails after many turns.
    private static func until(_ done: @MainActor () -> Bool) async throws {
        for _ in 0..<2_000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("the condition never held")
    }
}
