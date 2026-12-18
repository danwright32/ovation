import Foundation
import SwiftData
import Testing

/// ovation#1018, PRD 11m to 11o. Putting on the charges of a correction Gmail
/// accepted whose apply was never saved: one invoice at a time, as opening it
/// and Try again do, and what the screen says while that is left to do.
@MainActor
struct AcceptedApplyTests {

    /// The error a full disk makes SwiftData's save throw, as measured on a full
    /// volume: the SQLite error, with no Cocoa error around it.
    static let diskFull = NSError(domain: "NSSQLiteErrorDomain", code: 13,
                                  userInfo: [NSFilePathErrorKey: "/store.sqlite", "NSSQLiteErrorDomain": 13])

    private final class FailingSave: @unchecked Sendable {
        let error: any Error
        init(_ error: any Error) { self.error = error }
        var save: CorrectionSender.SettleSave { { _ in throw self.error } }
    }

    /// Invoice 1042 with its rehearsal corrected away, the correction accepted by
    /// Gmail and its apply never saved, as a send whose last save failed leaves it.
    private static func acceptedNotApplied() async throws -> (CorrectionWorld, Invoice) {
        let world = try CorrectionWorld()
        let invoice = try world.sentInvoice()
        try await world.correctByRemovingTheRehearsal(invoice)
        let context = ModelContext(world.container)
        let read = try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
        let correction = try #require(read.correction)
        let accepted = SentMessage(kind: .correction, recipients: ["booker@client.example"],
                                   sentAt: CorrectionWorld.now, subject: "Corrected invoice 1042",
                                   gmailThreadID: nil, messageID: nil, document: nil,
                                   figures: CorrectionSettlement(of: read)?.figures)
        accepted.establishedBy = .gmailAccepted
        context.insert(accepted)
        accepted.invoice = read
        correction.recordSendState(.sent(route: .ovationSentIt, at: CorrectionWorld.now))
        try context.save()
        return (world, invoice)
    }

    private static func corrections(on invoice: Invoice, in world: CorrectionWorld) throws -> [SentMessage] {
        try world.reread(invoice).orderedSentMessages.filter { $0.kind == .correction }
    }

    private static func screen(_ invoice: Invoice, in world: CorrectionWorld) throws -> InvoiceScreenPresenter {
        InvoiceScreenPresenter(invoice: try world.reread(invoice), footer: .fixed, launch: .beforeAnyFixture,
                               today: CorrectionWorld.today, documentsRoot: nil)
    }

    private static let tried = CorrectionWorld.now.addingTimeInterval(3_600)

    // MARK: the reason

    @Test("a save failure is named by what the store said: a full disk, one of Ovation's own rules, or that the store could not be written")
    func eachFailureIsNamedByItsCause() {
        #expect(AcceptedApplyFailure(Self.diskFull) == .noRoomOnDisk)
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 134_030,
                              userInfo: [NSUnderlyingErrorKey: Self.diskFull])
        #expect(AcceptedApplyFailure(wrapped) == .noRoomOnDisk)
        #expect(AcceptedApplyFailure(CorrectedWriteRefusal.notPricedYet) == .refusedByARule)
        #expect(AcceptedApplyFailure(CorrectionRefusal.noCorrectionWaiting) == .refusedByARule)
        #expect(AcceptedApplyFailure(NSError(domain: "NSSQLiteErrorDomain", code: 10)) == .storeNotWritten)
        struct Unknown: Error {}
        #expect(AcceptedApplyFailure(Unknown()) == .storeNotWritten)

        #expect(AcceptedApplyFailure.noRoomOnDisk.why == "there was no room left on the disk")
        #expect(AcceptedApplyFailure.storeNotWritten.why == "the store could not be written")
    }

    // MARK: one invoice's apply

    @Test("applying one invoice's accepted correction puts its charges on, once, however often it is asked")
    func oneInvoiceIsApplied() async throws {
        let (world, invoice) = try await Self.acceptedNotApplied()
        let sender = CorrectionSender(modelContainer: world.container)

        #expect(await sender.applyAccepted(on: invoice.persistentModelID, at: Self.tried) == .applied)
        #expect(await sender.applyAccepted(on: invoice.persistentModelID, at: Self.tried.addingTimeInterval(60))
                == .applied)

        let read = try world.reread(invoice)
        #expect(read.correction == nil)
        #expect(read.total == .priced(CorrectionWorld.totalWithoutTheRehearsal))
        #expect(try Self.corrections(on: invoice, in: world).map(\.appliedAt) == [Self.tried])
    }

    @Test("an apply racing itself, two presses or the launch pass and the open at once, applies once")
    func anApplyRacingItselfAppliesOnce() async throws {
        let (world, invoice) = try await Self.acceptedNotApplied()
        let id = invoice.persistentModelID
        let container = world.container
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())

        async let first = CorrectionSender(modelContainer: container).applyAccepted(on: id, at: Self.tried)
        async let second = CorrectionSender(modelContainer: container).applyAccepted(on: id, at: Self.tried)
        async let launch: Void = AcceptedCorrections.apply(over: container, problems: problems, now: Self.tried)
        let answers = await [first, second]
        await launch

        #expect(answers == [.applied, .applied])
        #expect(try Self.corrections(on: invoice, in: world).map(\.appliedAt) == [Self.tried])
        let read = try world.reread(invoice)
        #expect(read.total == .priced(CorrectionWorld.totalWithoutTheRehearsal))
        #expect(read.correction == nil)
        #expect(problems.open.isEmpty)
    }

    @Test("an apply whose save fails says why and when, and leaves the invoice as it was for the next try")
    func afailedApplySaysWhyAndWhen() async throws {
        let (world, invoice) = try await Self.acceptedNotApplied()
        let before = try world.reread(invoice).charges
        let sender = CorrectionSender(modelContainer: world.container)

        let outcome = await sender.applyAccepted(on: invoice.persistentModelID, at: Self.tried,
                                                 save: FailingSave(Self.diskFull).save)

        #expect(outcome == .failed(.noRoomOnDisk, at: Self.tried))
        #expect(try world.reread(invoice).charges == before)
        #expect(try Self.corrections(on: invoice, in: world).map(\.appliedAt) == [nil])
        #expect(await sender.applyAccepted(on: invoice.persistentModelID, at: Self.tried) == .applied)
    }

    // MARK: the problems list

    @Test("the problem a launch raised resolves once the invoice's own apply succeeds, and stays while one fails")
    func theProblemResolvesAfterTheApply() async throws {
        let (world, invoice) = try await Self.acceptedNotApplied()
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        await AcceptedCorrections.apply(
            pass: { .init(applied: 0, failed: [.init(invoice: "invoice 1042", reason: "It would not save.")]) },
            problems: problems, now: CorrectionWorld.now)
        #expect(problems.open.contains { $0.kind == .acceptedCorrectionNotApplied })

        let failed = await AcceptedCorrections.apply(invoice.persistentModelID, over: world.container,
                                                     problems: problems, now: Self.tried,
                                                     save: FailingSave(Self.diskFull).save)
        #expect(failed == .failed(.noRoomOnDisk, at: Self.tried))
        #expect(problems.open.contains { $0.kind == .acceptedCorrectionNotApplied })

        let applied = await AcceptedCorrections.apply(invoice.persistentModelID, over: world.container,
                                                      problems: problems, now: Self.tried)
        #expect(applied == .applied)
        #expect(!problems.open.contains { $0.kind == .acceptedCorrectionNotApplied })
    }

    // MARK: the screen

    @Test("the band says the correction went out and its charges could not be put on, why and when, or that a try is running")
    func theBandSaysWhereTheApplyIs() async throws {
        let (world, invoice) = try await Self.acceptedNotApplied()
        let correcting = try #require(try Self.screen(invoice, in: world).correction)
        let accepted = try #require(correcting.accepted)
        let time = Self.tried.formatted(date: .omitted, time: .shortened)

        #expect(correcting.foot == .accepted)
        #expect(accepted.band(nil) == "Correction to invoice 1042 went out on 28 May. Ovation could not put its "
            + "charges on the invoice.")
        #expect(correcting.band == accepted.band(nil))
        #expect(accepted.band(.trying) == "Putting the charges of the correction to invoice 1042 on the invoice.")
        #expect(accepted.band(.failed(.noRoomOnDisk, at: Self.tried))
                == "Correction to invoice 1042 went out on 28 May. Ovation could not put its charges on the "
                    + "invoice: there was no room left on the disk. Last tried \(time).")
    }

    @Test("once the correction has gone out the money block's last line is Outstanding, never Owed once sent")
    func thelastMoneyLineIsOutstanding() async throws {
        let (world, invoice) = try await Self.acceptedNotApplied()
        let screen = try Self.screen(invoice, in: world)

        #expect(screen.money.last?.label == "Outstanding")
        #expect(!screen.money.contains { $0.label == "Owed once sent" })
    }
}
