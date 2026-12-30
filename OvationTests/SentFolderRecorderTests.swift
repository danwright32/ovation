import Foundation
import SwiftData
import Testing

@MainActor
struct SentFolderRecorderTests {

    private typealias Fixture = LostSendFixture

    private static func settle(_ lost: LostSendToCheck, foundAt: Date = Fixture.foundAt, as id: String = "m1",
                               in container: ModelContainer) async throws -> InvoiceSender.FoundOutcome {
        try await SentFolderRecorder(modelContainer: container).settleSend(lost, foundAt: foundAt, gmailMessageID: id, now: foundAt)
    }

    private static func onlyLostSend(in container: ModelContainer) async throws -> LostSendToCheck {
        let listed = try await SentFolderRecorder(modelContainer: container).lostSendsToCheck()
        #expect(listed.count == 1)
        return try #require(listed.first)
    }

    private static func recordAMessage(_ id: PersistentIdentifier, gmailMessageID: String,
                                       in container: ModelContainer) throws {
        let context = ModelContext(container)
        let row = SentMessage(kind: .reminder, recipients: Fixture.recipients, copied: [], sentAt: Fixture.foundAt, subject: nil,
                              gmailThreadID: nil, messageID: nil, gmailMessageID: gmailMessageID, document: nil,
                              figures: nil)
        context.insert(row)
        row.invoice = try #require(try context.fetch(FetchDescriptor<Invoice>()).first { $0.persistentModelID == id })
        try context.save()
    }

    @Test("only a send Ovation began and never heard back about is looked for: never an ordinary draft, a sent invoice, a closed one or an unsettled one with no send of its own")
    func onlyOwnSendsAreLookedFor() async throws {
        let container = try OvationSchema.container(inMemory: true)
        _ = try Fixture.add(.notSent, number: 1_120, to: container)
        let lost = try Fixture.add(.attempting(Fixture.attempt()), number: 1_121, to: container)
        _ = try Fixture.add(.couldNotDetermine(checkedAt: Fixture.begun), number: 1_122, to: container)
        _ = try Fixture.add(.sent(route: .ovationSentIt, at: Fixture.begun), number: 1_123, to: container)
        _ = try Fixture.add(.attempting(Fixture.attempt()), number: 1_124, to: container, canceled: true)
        _ = try Fixture.add(.attempting(Fixture.attempt()), number: nil, to: container)

        let invoiceID = try Fixture.reread(lost, in: container).id
        #expect(try await SentFolderRecorder(modelContainer: container).lostSendsToCheck()
            == [LostSendToCheck(
                invoice: lost, invoiceID: invoiceID, client: "Cedar Hill Youth Orchestra", send: .neverAnswered(Fixture.attempt()),
                mail: SentMailToFind(kind: .firstSend, send: invoiceID, number: 1_121, subject: .notKept(shootsNow: []),
                                     recipients: Set(Fixture.recipients), begunAt: Fixture.begun, threadAskedFor: nil,
                                     messageIDsRecorded: [], unidentifiedNearby: false, recordedGmailIDs: .none))])
    }

    @Test("a send Dan marked unsent is still looked for, the latest first where he marked two")
    func markedUnsentIsStillLookedFor() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        try await Fixture.markUnsent(id, in: container)
        try Fixture.sendAgain(id, .attempting(Fixture.attempt(from: Fixture.anHourOn, to: ["other@client.example"])),
                              in: container)
        try await Fixture.markUnsent(id, in: container)

        let listed = try await SentFolderRecorder(modelContainer: container).lostSendsToCheck()

        #expect(listed.map(\.send.startedAt) == [Fixture.anHourOn, Fixture.begun])
        #expect(listed.map(\.send.destination) == [["other@client.example"], Fixture.recipients])
    }

    @Test("a send again under way is the only one looked for while it is")
    func aSecondSendUnderWayIsTheOnlyOneLookedFor() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        try await Fixture.markUnsent(id, in: container)
        try Fixture.sendAgain(id, .attempting(Fixture.attempt(from: Fixture.anHourOn)), in: container)

        #expect(try await Self.onlyLostSend(in: container).send
            == .neverAnswered(Fixture.attempt(from: Fixture.anHourOn)))
    }

    @Test("a lost send found is sent, with who it went to, its kept PDF and Gmail's id, in one save")
    func aFoundSendIsRecordedWhole() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)

        #expect(try await Self.settle(try await Self.onlyLostSend(in: container), in: container) == .recorded)

        let invoice = try Fixture.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Fixture.foundAt))
        #expect(invoice.taxStatusWhenSent == .notExempt)
        let rows = invoice.orderedSentMessages
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.kind == .invoice)
        #expect(row.recipients == Fixture.recipients)
        #expect(row.document == Fixture.page)
        #expect(row.gmailMessageID == "m1")
        #expect(row.sentAt == Fixture.foundAt)
        #expect(row.establishedBy == .foundInTheMailbox)
    }

    @Test("a send Dan marked unsent and Gmail shows went is sent, naming the PDF that send kept")
    func aFoundSendOverridesMarkUnsent() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        try await Fixture.markUnsent(id, in: container)

        #expect(try await Self.settle(try await Self.onlyLostSend(in: container), in: container) == .recorded)

        let invoice = try Fixture.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: Fixture.foundAt))
        #expect(invoice.orderedSentMessages.map(\.document) == [Fixture.page])
    }

    @Test("a save that fails records neither the message nor the sent state")
    func aFailedSaveLeavesTheSendLost() async throws {
        struct Full: Error {}
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let lost = try await Self.onlyLostSend(in: container)

        await #expect(throws: Full.self) {
            _ = try await InvoiceSender(modelContainer: container)
                .settleFoundInTheMailbox(lost, as: lost.mail.asGmailHoldsIt(at: Fixture.foundAt), weighedAgainst: [],
                                         now: Fixture.foundAt, save: { _ in throw Full() })
        }

        let invoice = try Fixture.reread(id, in: container)
        #expect(invoice.sentStatus == .attempting(Fixture.attempt()))
        #expect(invoice.everySentMessageRow.isEmpty)
    }

    @Test("the same finding settled twice at once is one sent invoice with one message")
    func settlingTwiceIsOneSend() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let lost = try await Self.onlyLostSend(in: container)

        async let a = Self.settle(lost, in: container)
        async let b = Self.settle(lost, in: container)
        let outcomes = try await [a, b]

        #expect(outcomes.filter { $0 == .recorded }.count == 1)
        #expect(try Fixture.reread(id, in: container).orderedSentMessages.count == 1)
    }

    enum Moment: CaseIterable, Sendable {
        case beforeItBegan, afterItsWindow

        var date: Date {
            switch self {
            case .beforeItBegan: Date(timeIntervalSince1970: 1_794_531_599)
            case .afterItsWindow: Date(timeIntervalSince1970: 1_794_532_201)
            }
        }
    }

    @Test("a message from outside the send's ten minutes is not written as it", arguments: Moment.allCases)
    func aMessageOutsideTheWindowIsNotIt(moment: Moment) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)

        #expect(try await Self.settle(try await Self.onlyLostSend(in: container), foundAt: moment.date, in: container)
            == .nothingToSettle)
        #expect(try Fixture.reread(id, in: container).sentStatus == .attempting(Fixture.attempt()))
    }

    @Test("a message another send's row already holds is not written again")
    func aRecordedMessageIsNotThisSend() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let lost = try await Self.onlyLostSend(in: container)
        let other = try Fixture.add(.sent(route: .ovationSentIt, at: Fixture.begun), number: 1_130, to: container)
        try Self.recordAMessage(other, gmailMessageID: "m1", in: container)

        #expect(try await Self.settle(lost, in: container) == .nothingToSettle)
        #expect(try Fixture.reread(id, in: container).sentStatus == .attempting(Fixture.attempt()))
    }

    enum Since: CaseIterable, Sendable { case markedUnsent, accepted, begunAgain }

    @Test("a finding about a send that has moved on since it was listed writes nothing", arguments: Since.allCases)
    func aFindingAboutASendThatMovedOnIsDropped(since: Since) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let lost = try await Self.onlyLostSend(in: container)
        switch since {
        case .markedUnsent: try await Fixture.markUnsent(id, in: container)
        case .accepted:
            try Fixture.sendAgain(id, .sent(route: .ovationSentIt, at: Fixture.foundAt), in: container)
        case .begunAgain:
            try await Fixture.markUnsent(id, in: container)
            try Fixture.sendAgain(id, .attempting(Fixture.attempt(from: Fixture.anHourOn)), in: container)
        }
        let before = try Fixture.reread(id, in: container).sentStatus

        #expect(try await Self.settle(lost, in: container) == .nothingToSettle)
        #expect(try Fixture.reread(id, in: container).sentStatus == before)
        #expect(try Fixture.reread(id, in: container).everySentMessageRow.isEmpty)
    }

    private static func twoLostSends(secondTo recipients: [String], in container: ModelContainer) async throws
        -> (invoice: PersistentIdentifier, listed: [LostSendToCheck]) {
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        try await Fixture.markUnsent(id, in: container)
        try Fixture.sendAgain(id, .attempting(Fixture.attempt(from: Fixture.begun.addingTimeInterval(60), to: recipients)),
                              in: container)
        try await Fixture.markUnsent(id, in: container)
        return (id, try await SentFolderRecorder(modelContainer: container).lostSendsToCheck())
    }

    @Test("where a message could be either of two sends of one invoice that kept nothing of what they charged, the invoice is sent once")
    func aMessageBothCouldBeSettlesTheInvoiceOnce() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let again = ["Accounts <ACCOUNTS@client.example>", "booker@client.example"]
        let (id, listed) = try await Self.twoLostSends(secondTo: again, in: container)
        let both = Fixture.begun.addingTimeInterval(90)

        #expect(try await Self.settle(try #require(listed.last), foundAt: both, in: container) == .recorded)
        #expect(try await Self.settle(try #require(listed.first), foundAt: both, in: container) == .nothingToSettle)
        let invoice = try Fixture.reread(id, in: container)
        #expect(invoice.sentStatus == .sent(route: .foundInTheMailbox, at: both))
        #expect(invoice.orderedSentMessages.map(\.gmailMessageID) == ["m1"])
    }

    @Test("a send's message is still its own where a later send to other addresses began before it arrived")
    func aLaterSendToSomebodyElseDoesNotTakeIt() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let (id, listed) = try await Self.twoLostSends(secondTo: ["later@client.example"], in: container)

        #expect(try await Self.settle(try #require(listed.last), foundAt: Fixture.begun.addingTimeInterval(90),
                                      in: container) == .recorded)
        #expect(try Fixture.reread(id, in: container).orderedSentMessages.map(\.recipients) == [Fixture.recipients])
    }

    @Test("a lost send whose number another open invoice carries is never looked for, and is again once that one is canceled",
          arguments: [SentStatus.notSent, .couldNotDetermine(checkedAt: Date(timeIntervalSince1970: 1_794_535_200)),
                      .sent(route: .ovationSentIt, at: Date(timeIntervalSince1970: 1_794_535_200))])
    func aSharedNumberIsNeverPickedBetween(other: SentStatus) async throws {
        let container = try OvationSchema.container(inMemory: true)
        let lost = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let sharing = try Fixture.add(other, to: container)
        #expect(try await SentFolderRecorder(modelContainer: container).lostSendsToCheck().isEmpty)

        try Fixture.cancel(sharing, in: container)
        #expect(try await Self.onlyLostSend(in: container).invoice == lost)
    }

    @Test("a number another invoice came to carry since the send was listed is not settled")
    func aNumberSharedSinceItWasListedWritesNothing() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.attempting(Fixture.attempt()), to: container)
        let lost = try await Self.onlyLostSend(in: container)
        _ = try Fixture.add(.notSent, to: container)

        #expect(try await Self.settle(lost, in: container) == .nothingToSettle)
        #expect(try Fixture.reread(id, in: container).sentStatus == .attempting(Fixture.attempt()))
    }

    @Test("an invoice stored as could not determine can be marked unsent, and is then a draft again")
    func aStoredCouldNotDetermineIsNotStranded() async throws {
        let container = try OvationSchema.container(inMemory: true)
        let id = try Fixture.add(.couldNotDetermine(checkedAt: Fixture.begun), to: container)

        try await Fixture.markUnsent(id, in: container)

        #expect(try Fixture.reread(id, in: container).sentStatus == .notSent)
    }
}
