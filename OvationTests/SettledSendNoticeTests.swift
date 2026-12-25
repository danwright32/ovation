import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct SettledSendNoticeTests {

    @MainActor
    private final class Noticed {
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        private let throwaway: ThrowawayDefaults
        private var check: SentFolderCheck?

        init() throws { throwaway = try ThrowawayDefaults() }

        func start(over container: ModelContainer) {
            check = SentFolderCheck(over: container, problems: problems, now: { CorrectionSenderTests.later },
                                    sentMatch: SentMatchPasses(SentMatchProbePass(defaults: throwaway.defaults)))
        }

        func pass() async { await check?.pass() }

        func stop() { check?.stop() }

        func raise(for send: any SendLookedFor, foundAfter seconds: TimeInterval = 20) {
            raise(FoundNotRecorded(email: send.namedInProblemsAs.email, id: send.namedInProblemsAs.id,
                                   number: send.mail.number, client: send.client,
                                   foundAt: send.mail.begunAt.addingTimeInterval(seconds)))
        }

        func raise(_ found: FoundNotRecorded) {
            _ = problems.raise(kind: .foundSendNotRecorded, subject: found.subject, sentence: "It went out.",
                               now: CorrectionSenderTests.later, ifOpenAndRead: .updateQuietly)
        }

        var standing: [FoundNotRecorded.Named] { problems.open.foundNotRecorded }

        func waitUntil(_ done: () -> Bool) async throws {
            for _ in 0..<1_000 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        }
    }

    private static func waiting(in container: ModelContainer) throws -> any SendLookedFor {
        let sends = try SendsWaitingOnGmail(in: ModelContext(container))
        return try #require((sends.firstSends + sends.corrections + sends.resends as [any SendLookedFor]).first)
    }

    enum Route: String, CaseIterable, CustomTestStringConvertible {
        case firstSendAnsweredLate, firstSendCanceled
        case correctionAnsweredLate, correctionDanSaysWentOut
        case reminderAnsweredLate, copyAnsweredLate
        var testDescription: String { rawValue }
    }

    @Test("Send not recorded goes as soon as its send is settled, whatever settled it and with no hourly look",
          arguments: Route.allCases)
    func asettledSendTakesItsNoticeOff(route: Route) async throws {
        let noticed = try Noticed()
        defer { noticed.stop() }
        let notice: @MainActor @Sendable (ModelContainer) async throws -> Void = { container in
            noticed.start(over: container)
            noticed.raise(for: try Self.waiting(in: container))
            #expect(noticed.standing.count == 1)
        }
        func answeringLate(_ container: ModelContainer) -> LateGmailAnswerTests.GmailAnsweringLate {
            .init(.success(SentReceipt(threadId: "thread-1", messageID: nil, gmailMessageID: "m1"))) {
                try await notice(container)
            }
        }

        switch route {
        case .firstSendAnsweredLate:
            let (container, id) = try LateGmailAnswerTests.draft()
            let gmail = answeringLate(container)
            #expect(await LateGmailAnswerTests.send(id, in: container, gmail: gmail).isSent)
            #expect(gmail.failure == nil)
        case .firstSendCanceled:
            let container = try OvationSchema.container(inMemory: true)
            let id = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: container)
            try await notice(container)
            try LostSendFixture.cancel(id, in: container)
        case .correctionAnsweredLate:
            let world = try CorrectionWorld()
            let invoice = try world.sentInvoice()
            try await world.correctByRemovingTheRehearsal(invoice)
            let gmail = answeringLate(world.container)
            #expect(try await CorrectionSenderTests.send(invoice, in: world, gmail: gmail).isSent)
            #expect(gmail.failure == nil)
        case .correctionDanSaysWentOut:
            let (world, invoice, _) = try await CorrectionSenderTests.unsettled()
            try await notice(world.container)
            try await CorrectionSender(modelContainer: world.container)
                .itWentOut(invoice.persistentModelID, now: CorrectionSenderTests.later)
        case .reminderAnsweredLate, .copyAnsweredLate:
            let (container, id) = try OneSentMatchRuleTests.sentInvoice()
            let gmail = answeringLate(container)
            #expect(await OneSentMatchRuleTests.resend(route == .copyAnsweredLate ? .copy : .reminder, id,
                                                       in: container, gmail: gmail).isSent)
            #expect(gmail.failure == nil)
        }

        try await noticed.waitUntil { noticed.standing.isEmpty }
        #expect(noticed.standing.isEmpty)
    }

    @Test("Send not recorded stays through every write that settles nothing, Mark unsent included")
    func awriteThatSettlesNothingKeepsTheNotice() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try LostSendFixture.add(.attempting(LostSendFixture.attempt()), to: container)
        let noticed = try Noticed()
        defer { noticed.stop() }
        noticed.start(over: container)
        noticed.raise(for: try Self.waiting(in: container))
        let raised = noticed.standing
        #expect(raised.count == 1)

        for write in [{ try await LostSendFixture.markUnsent(id, in: container) },
                      { _ = try LostSendFixture.add(.notSent, number: 1_124, to: container) }] {
            noticed.raise(FoundNotRecorded(email: .invoice, id: UUID(), number: 1_130, client: nil,
                                           foundAt: LostSendFixture.foundAt))
            #expect(noticed.standing.count == 2)
            try await write()
            try await noticed.waitUntil { noticed.standing.count < 2 }
            #expect(noticed.standing == raised)
        }
    }

    @Test("a notice holds only a send whose own ten minutes the found email falls inside, so one left by an earlier correction does not hold a later one",
          arguments: [(-3_600, false), (-1, false), (0, true), (600, true), (601, false)])
    func anoticeHoldsOnlyItsOwnSend(foundAfter seconds: TimeInterval, holds: Bool) async throws {
        let (world, invoice, _) = try await CorrectionSenderTests.unsettled()
        let noticed = try Noticed()
        defer { noticed.stop() }
        noticed.start(over: world.container)
        noticed.raise(for: try Self.waiting(in: world.container), foundAfter: seconds)

        await noticed.pass()

        #expect(noticed.standing.count == (holds ? 1 : 0))
        let sender = CorrectionSender(modelContainer: world.container)
        let putBack: Bool
        do {
            try await sender.itDidNotGoOut(invoice.persistentModelID, on: .stamping(CorrectionSenderTests.later),
                                           foundNotRecorded: noticed.problems.sendFound)
            putBack = true
        } catch is GmailShowsItWent { putBack = false }
        #expect(putBack == !holds)
    }

    @Test("a send settled another way while the look that found it could not save leaves no notice")
    func asendSettledWhileTheLookCouldNotSave() async throws {
        let (world, invoice, sheet) = try await CorrectionSenderTests.unsettled()
        let id = invoice.persistentModelID
        let container = world.container
        let recorder = RecorderThatCannotSave(container) {
            try await CorrectionSender(modelContainer: container).itWentOut(id, now: CorrectionSenderTests.later)
        }
        let gmail = StandInGmail([
            .init(id: "c1", at: CorrectionSenderTests.later.addingTimeInterval(20), to: CorrectionSenderTests.recipients,
                  subject: InvoiceMail.correctedSubject(number: 1_042, shoots: sheet.charges.shoots.map(\.name)),
                  pdf: "Invoice 1042.pdf"),
        ])
        let looked = CorrectionSenderTests.later.addingTimeInterval(7_200)
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        await SentFolderCheck(recorder: recorder, mailbox: { .readable(gmail) }, problems: problems, now: { looked },
                              hasPassed: { _ in true }, launchedAt: looked,
                              sleep: { _ in throw CancellationError() }).pass()

        #expect(await recorder.refusals == 1)
        #expect(try world.reread(invoice).correction == nil)
        #expect(problems.open.isEmpty)
    }
}
