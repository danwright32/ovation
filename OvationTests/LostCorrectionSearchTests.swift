import Foundation
import SwiftData
import Testing

@MainActor
struct LostCorrectionSearchTests {

    private typealias Fixture = CorrectionSenderTests

    /// When Gmail says the lost correction went: just after its send began.
    private static let foundAt = Fixture.later.addingTimeInterval(30)
    /// When the check runs and when it was started, two hours after the send began.
    private static let checkedAt = CorrectionWorld.now.addingTimeInterval(7_200)
    private static let query = query(for: 1_042)

    private static func query(for number: Int64) -> String {
        let begun = Int64(Fixture.later.timeIntervalSince1970)
        return #"in:sent filename:"Invoice \#(number).pdf" after:\#(begun - 600) before:\#(begun + 1_200)"#
    }

    private static func correction(_ id: String = "c1", at moment: Date = foundAt, to address: String = Fixture.recipients[0],
                                   labels: [String] = ["SENT"]) -> StandInGmail.Message {
        .init(id: id, labels: labels, at: moment, to: [address], subject: "Corrected invoice 1042, Side by Side concert",
              messageID: "<\(id)@messages.example>", pdf: "Invoice 1042.pdf")
    }

    private static func holdingTheCorrection() -> StandInGmail { StandInGmail([correction()]) }

    private static func check(_ world: CorrectionWorld, _ mailbox: StandInGmail?,
                              recorder: (any SentFolderRecording)? = nil,
                              problems: ProblemsStore = ProblemsStore(journal: InMemoryProblemsJournal()),
                              now: @escaping () -> Date = { checkedAt }, launchedAt: Date = checkedAt,
                              perPass: Int = 50,
                              hasPassed: @escaping @MainActor (SentMatchKind) -> Bool = { _ in true }) -> SentFolderCheck {
        SentFolderCheck(recorder: recorder ?? SentFolderRecorder(modelContainer: world.container),
                        mailbox: { mailbox.map { .readable($0) } ?? .notSignedIn },
                        problems: problems, now: now, hasPassed: hasPassed, launchedAt: launchedAt,
                        sendsPerPass: perPass, sleep: { _ in throw CancellationError() })
    }

    /// The lost correction is still waiting, unsettled, its charges not on the invoice.
    private static func expectStillWaiting(_ invoice: Invoice, in world: CorrectionWorld,
                                           charging before: InvoiceCharges) throws {
        let read = try world.reread(invoice)
        let correction = try #require(read.correction)
        guard case .unconfirmed = correction.waiting else {
            Issue.record("expected the correction still unconfirmed, got \(correction.sentStatus)")
            return
        }
        #expect(read.charges == before)
        #expect(try Fixture.corrections(on: invoice, in: world).isEmpty)
    }

    @Test("a correction Gmail shows went out, which could not be saved, is Send not recorded in place of Send unconfirmed, and nothing settled clears neither")
    func afoundCorrectionIsNotAlsoUnconfirmed() async throws {
        let (world, _, _) = try await Fixture.unsettled()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let recorder = RecorderThatCannotSave(world.container)
        func unconfirmedPass() async {
            await UnconfirmedSends(read: UnconfirmedSends.reading(world.container, sentMatch: .allPassed), problems: problems,
                                   now: { Self.checkedAt }).pass()
        }
        await unconfirmedPass()
        #expect(problems.open.map(\.shortName) == ["Send unconfirmed"])

        await Self.check(world, Self.holdingTheCorrection(), recorder: recorder, problems: problems).pass()
        #expect(problems.open.map(\.shortName) == ["Send not recorded"])
        await unconfirmedPass()
        #expect(problems.open.map(\.shortName) == ["Send not recorded"])

        await recorder.settleNothing()
        await Self.check(world, Self.holdingTheCorrection(), recorder: recorder, problems: problems).pass()
        #expect(problems.open.map(\.shortName) == ["Send not recorded"])
    }

    @Test("a lost correction found in Sent is applied once and recorded as found there, however many passes and launches find it")
    func afoundCorrectionIsAppliedOnce() async throws {
        let (world, invoice, sheet) = try await Fixture.unsettled()
        let mailbox = Self.holdingTheCorrection()
        let listedOnce = FirstListAgain(world.container)
        let hourly = Self.check(world, mailbox, recorder: listedOnce)

        await hourly.pass()
        // The same list again, read before the first settle: the same message is
        // found a second time.
        await hourly.pass()
        await Self.check(world, mailbox, now: { Self.checkedAt.addingTimeInterval(3_600) }).pass()

        #expect(await listedOnce.outcomes == [.applied, .nothingToSettle])
        #expect(await mailbox.queries == [Self.query, Self.query])
        let read = try world.reread(invoice)
        #expect(read.correction == nil)
        #expect(read.charges == sheet.charges)
        let messages = try Fixture.corrections(on: invoice, in: world)
        #expect(messages.count == 1)
        #expect(messages.first?.establishedBy == .foundInTheMailbox)
        #expect(messages.first?.appliedAt == Self.checkedAt)
        #expect(messages.first?.sentAt == Self.foundAt)
    }

    @Test("a search that matches nothing leaves the correction waiting")
    func asearchThatMatchesNothingLeavesItWaiting() async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        let before = try world.reread(invoice).charges
        let mailbox = StandInGmail([])

        await Self.check(world, mailbox).pass()

        #expect(await mailbox.queries == [Self.query])
        try Self.expectStillWaiting(invoice, in: world, charging: before)
    }

    @Test("a search that matches only a message that is not the correction leaves it waiting",
          arguments: ["an earlier correction", "a correction sent later", "a draft", "a message to somebody else", "the first send"])
    func amessageThatIsNotTheCorrectionLeavesItWaiting(shape: String) async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        let before = try world.reread(invoice).charges
        let other: StandInGmail.Message
        switch shape {
        case "an earlier correction": other = Self.correction(at: CorrectionWorld.firstSentAt)
        case "a correction sent later": other = Self.correction(at: Fixture.later.addingTimeInterval(601))
        case "a draft": other = Self.correction(labels: ["DRAFT"])
        case "a message to somebody else": other = Self.correction(to: "dan.own@icloud.example")
        default:
            other = .init(id: "i1", at: Self.foundAt, to: Fixture.recipients, subject: "Invoice 1042, Side by Side concert",
                          pdf: "Invoice 1042.pdf")
        }
        let mailbox = StandInGmail([other], troubles: [.returning(other.id, whenSearchedFor: "Invoice 1042.pdf")])

        await Self.check(world, mailbox).pass()

        try Self.expectStillWaiting(invoice, in: world, charging: before)
    }

    @Test("a Gmail that cannot be reached settles nothing")
    func anunreachableGmailSettlesNothing() async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        let before = try world.reread(invoice).charges

        await Self.check(world, StandInGmail([], troubles: [.searching(for: "in:sent", .unreachable)])).pass()

        try Self.expectStillWaiting(invoice, in: world, charging: before)
    }

    @Test("until the sent match probe has passed for corrections, the check does not look for a lost correction")
    func beforeTheCorrectionsPassNothingIsSearched() async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        let before = try world.reread(invoice).charges
        let mailbox = Self.holdingTheCorrection()
        let throwaway = try ThrowawayDefaults()
        let pass = SentMatchProbePass(defaults: throwaway.defaults)
        pass.record(.firstSend, met: SentMatchKind.firstSend.requiredMarks, at: Self.checkedAt)
        let check = Self.check(world, mailbox, hasPassed: { pass.hasPassed($0) })

        await check.pass()

        #expect(await mailbox.queries.isEmpty, "the first send pass alone let the correction be searched")
        try Self.expectStillWaiting(invoice, in: world, charging: before)

        pass.record(.correction, met: SentMatchKind.correction.requiredMarks, at: Self.checkedAt)
        await check.pass()

        #expect(try world.reread(invoice).correction == nil)
    }

    @Test("a send begun since the check started is looked for only once it cannot still be under way")
    func asendBegunThisSessionWaitsUntilItCannotBeUnderWay() async throws {
        let (world, invoice, sheet) = try await Fixture.unsettled()
        let before = try world.reread(invoice).charges
        let mailbox = Self.holdingTheCorrection()
        let clock = HandClock(Fixture.later.addingTimeInterval(SentFolderMatch.sendUnderWayAtMost - 1))
        let check = Self.check(world, mailbox, now: { clock.now }, launchedAt: Fixture.later.addingTimeInterval(-60))

        await check.pass()

        #expect(await mailbox.queries.isEmpty)
        try Self.expectStillWaiting(invoice, in: world, charging: before)

        clock.now = Fixture.later.addingTimeInterval(SentFolderMatch.sendUnderWayAtMost)
        await check.pass()

        #expect(try world.reread(invoice).charges == sheet.charges)
    }

    @Test("a send begun before this launch is looked for at once, however recent")
    func asendLostBeforeTheLaunchIsSearchedAtOnce() async throws {
        let (world, invoice, sheet) = try await Fixture.unsettled()
        let launch = Fixture.later.addingTimeInterval(60)

        await Self.check(world, Self.holdingTheCorrection(), now: { launch }, launchedAt: launch).pass()

        #expect(try world.reread(invoice).charges == sheet.charges)
    }

    @Test("a correction Dan answered for is not looked for, and stays recorded as his answer")
    func acorrectionDanAnsweredIsNotSearched() async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        try await CorrectionSender(modelContainer: world.container)
            .itWentOut(invoice.persistentModelID, now: CorrectionWorld.now.addingTimeInterval(600))
        let mailbox = Self.holdingTheCorrection()

        await Self.check(world, mailbox).pass()

        #expect(await mailbox.queries.isEmpty)
        #expect(try Fixture.corrections(on: invoice, in: world).map(\.establishedBy) == [.danSaidSo])
    }

    @Test("a lost correction whose number another open invoice carries is neither listed nor settled")
    func asharedNumberSettlesNoCorrection() async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        let before = try world.reread(invoice).charges
        let recorder = SentFolderRecorder(modelContainer: world.container)
        let lost = try #require(try await recorder.correctionsToCheck().first)
        _ = try LostSendFixture.add(.notSent, number: 1_042, to: world.container)

        #expect(try await recorder.correctionsToCheck().isEmpty)
        #expect(try await recorder.settleCorrection(lost, foundAt: Self.foundAt, gmailMessageID: "c1", now: Self.checkedAt) == .nothingToSettle)
        try Self.expectStillWaiting(invoice, in: world, charging: before)
    }

    @Test("a pass that cannot read the lost corrections still settles a lost first send")
    func afailedCorrectionsReadStopsNoFirstSend() async throws {
        let (world, _, _) = try await Fixture.unsettled()
        let first = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: world.container)
        let mailbox = StandInGmail([.init(id: "m1", at: LostSendFixture.foundAt, to: LostSendFixture.recipients,
                                          subject: "Invoice 1123", pdf: "Invoice 1123.pdf")])

        await Self.check(world, mailbox, recorder: Listing(world.container, corrections: nil),
                         launchedAt: .distantFuture).pass()

        #expect(try LostSendFixture.reread(first, in: world.container).sentStatus.wasSent)
    }

    @Test("a pass that cannot read the lost first sends still settles a lost correction, and says only the first sends went unlooked for")
    func afailedFirstSendsReadStopsNoCorrection() async throws {
        let (world, invoice, sheet) = try await Fixture.unsettled()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.check(world, Self.holdingTheCorrection(),
                         recorder: ReadsThatFail(world.container, failing: [.firstSends]), problems: problems).pass()

        #expect(try world.reread(invoice).charges == sheet.charges)
        #expect(problems.open.map(\.sentence) == ["Ovation could not read which invoices it lost touch with Gmail while "
            + "sending (the store is locked), so the hourly check did not look for those. It tries again every hour."])
    }

    @Test("a correction found that cannot be saved is raised as Send not recorded, and clears once it is")
    func afoundCorrectionThatCannotBeSaved() async throws {
        let (world, invoice, sheet) = try await Fixture.unsettled()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let recorder = RecorderThatCannotSave(world.container)

        await Self.check(world, Self.holdingTheCorrection(), recorder: recorder, problems: problems).pass()
        #expect(problems.open.map(\.shortName) == ["Send not recorded"])
        #expect(problems.open.first?.sentence.contains("the correction to invoice 1042, ") == true)

        await recorder.mend()
        await Self.check(world, Self.holdingTheCorrection(), recorder: recorder, problems: problems).pass()
        #expect(problems.open.isEmpty)
        #expect(try world.reread(invoice).charges == sheet.charges)
    }

    @Test("while a correction Gmail shows went out is not recorded, the screen says so and It did not go out is refused, and It went out is not")
    func afoundCorrectionIsNotPutBackToUnsent() async throws {
        let (world, invoice, sheet) = try await Fixture.unsettled()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        await Self.check(world, Self.holdingTheCorrection(), recorder: RecorderThatCannotSave(world.container),
                         problems: problems).pass()
        let day = try #require(BusinessCalendar.dayInASentence(Self.foundAt, readOn: .inTheFixturesYear))
        let said = "Gmail's Sent folder shows the correction to invoice 1042 went out on \(day), but Ovation could not "
            + "record it as sent. It tries again every hour."
        let source = InvoiceListSource(over: world.container, problems: problems, now: { Self.checkedAt })
        defer { source.stop() }
        let id = invoice.persistentModelID

        let correcting = try #require(source.screen(for: id, footer: .fixed, launch: .beforeAnyFixture,
                                                    documentsRoot: nil)?.correction)
        #expect(correcting.band == said)
        #expect(!correcting.mayStillBeUnsent)
        guard case .unsettled = correcting.foot else {
            Issue.record("It went out is not offered: \(correcting.foot)")
            return
        }

        let sender = CorrectionSender(modelContainer: world.container)
        await #expect(throws: GmailShowsItWent(sentence: said)) {
            try await sender.itDidNotGoOut(id, on: .stamping(Self.checkedAt), foundNotRecorded: problems.sendFound)
        }
        guard case .unconfirmed = try #require(try world.reread(invoice).correction).waiting else {
            Issue.record("the correction was put back to unsent")
            return
        }

        _ = try await sender.itWentOut(id, now: Self.checkedAt)
        #expect(try world.reread(invoice).charges == sheet.charges)
    }

    @Test("a pass looks for at most its bound of lost corrections, and the next pass takes up the rest")
    func apassIsBounded() async throws {
        let (world, invoice, _) = try await Fixture.unsettled()
        let listed = [1_201, 1_202, 1_203].map {
            CorrectionToCheck(
                invoice: invoice.persistentModelID, invoiceID: invoice.id, client: nil,
                mail: SentMailToFind(kind: .correction, send: UUID(), number: $0, subject: .asSent("Corrected"),
                                     recipients: Set(Fixture.recipients), begunAt: Fixture.later, threadAskedFor: nil,
                                     messageIDsRecorded: [], unidentifiedNearby: false, recordedGmailIDs: .none))
        }
        let mailbox = StandInGmail([])
        let check = Self.check(world, mailbox, recorder: Listing(world.container, corrections: listed), perPass: 2)

        await check.pass()
        #expect(await mailbox.queries.count == 2)
        await check.pass()

        #expect(Set(await mailbox.queries) == Set([1_201, 1_202, 1_203].map(Self.query(for:))))
    }

    @Test("a pass that cannot read the lost corrections raises it, rather than taking it for none")
    func afailedCorrectionsReadIsRaised() async throws {
        let (world, _, _) = try await Fixture.unsettled()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await Self.check(world, StandInGmail([]), recorder: Listing(world.container, corrections: nil),
                         problems: problems).pass()

        let raised = problems.open.filter { $0.kind == .sendCheckCouldNotReadInvoices }
        #expect(raised.count == 1)
        #expect(raised.first?.sentence.contains("the store is locked") == true)
    }
}

/// The real recorder, but every pass is handed the lost corrections the first pass
/// read, so a later pass finds a correction an earlier one already settled.
actor FirstListAgain: SentFolderRecording {
    private let real: SentFolderRecorder
    private var first: [CorrectionToCheck]?
    private(set) var outcomes: [CorrectionSender.FoundOutcome] = []

    init(_ container: ModelContainer) { real = SentFolderRecorder(modelContainer: container) }

    func correctionsToCheck() async throws -> [CorrectionToCheck] {
        if let first { return first }
        let read = try await real.correctionsToCheck()
        first = read
        return read
    }

    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome {
        let outcome = try await real.settleCorrection(lost, as: found, weighedAgainst: weighedAgainst, now: now)
        outcomes.append(outcome)
        return outcome
    }

    func everySendWaiting() async throws -> Set<WaitingSend> { try await real.everySendWaiting() }
    func lostSendsToCheck() async throws -> [LostSendToCheck] { try await real.lostSendsToCheck() }
    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws {
        try await real.recordLooks(foundNothing: foundNothing, couldNotTell: couldNotTell, at: moment)
    }

    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        try await real.settleSend(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }
    func resendsToCheck() async throws -> [ResendToCheck] { try await real.resendsToCheck() }
    func messagesMissingAnIdentifier() async throws -> [MessageMissingAnIdentifier] {
        try await real.messagesMissingAnIdentifier()
    }
    func fill(_ missing: MessageMissingAnIdentifier, with identity: SentMailIdentity) async throws {
        try await real.fill(missing, with: identity)
    }
    func settleResend(_ resend: ResendToCheck, as found: SentMailFound,
                      weighedAgainst: Set<UUID>) async throws -> InvoiceSender.ResendSettled {
        try await real.settleResend(resend, as: found, weighedAgainst: weighedAgainst)
    }
}

/// The real recorder, listing the lost corrections it is given, or failing to read
/// them where it is given none.
actor Listing: SentFolderRecording {
    struct Unreadable: LocalizedError { var errorDescription: String? { "the store is locked" } }

    private let real: SentFolderRecorder
    private let corrections: [CorrectionToCheck]?

    init(_ container: ModelContainer, corrections: [CorrectionToCheck]?) {
        real = SentFolderRecorder(modelContainer: container)
        self.corrections = corrections
    }

    func correctionsToCheck() async throws -> [CorrectionToCheck] {
        guard let corrections else { throw Unreadable() }
        return corrections
    }

    func settleCorrection(_ lost: CorrectionToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                          now: Date) async throws -> CorrectionSender.FoundOutcome {
        try await real.settleCorrection(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }

    func everySendWaiting() async throws -> Set<WaitingSend> { try await real.everySendWaiting() }
    func lostSendsToCheck() async throws -> [LostSendToCheck] { try await real.lostSendsToCheck() }
    func recordLooks(foundNothing: [LostSendToCheck], couldNotTell: [LostSendToCheck], at moment: Date) async throws {
        try await real.recordLooks(foundNothing: foundNothing, couldNotTell: couldNotTell, at: moment)
    }

    func settleSend(_ lost: LostSendToCheck, as found: SentMailFound, weighedAgainst: Set<UUID>,
                    now: Date) async throws -> InvoiceSender.FoundOutcome {
        try await real.settleSend(lost, as: found, weighedAgainst: weighedAgainst, now: now)
    }
    func resendsToCheck() async throws -> [ResendToCheck] { try await real.resendsToCheck() }
    func messagesMissingAnIdentifier() async throws -> [MessageMissingAnIdentifier] {
        try await real.messagesMissingAnIdentifier()
    }
    func fill(_ missing: MessageMissingAnIdentifier, with identity: SentMailIdentity) async throws {
        try await real.fill(missing, with: identity)
    }
    func settleResend(_ resend: ResendToCheck, as found: SentMailFound,
                      weighedAgainst: Set<UUID>) async throws -> InvoiceSender.ResendSettled {
        try await real.settleResend(resend, as: found, weighedAgainst: weighedAgainst)
    }
}

@MainActor
final class HandClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
