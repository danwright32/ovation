import Foundation
import SwiftData
import Testing

/// ovation#45, PRD 5.10a. What a reading of the mailbox writes onto an invoice.
///
/// Sent is written only from a message the mailbox really sent. A Gmail that cannot be
/// read writes nothing; an error partway, a message with no labelIds, or one number on
/// two invoices writes could not determine; a later clean reading that finds no sent
/// message makes it a draft again; a send still under way is never overwritten (Dan's
/// decisions on ovation#45).
///
/// EVERY CASE DRIVES THE ACTOR FROM A DIFFERENT CONTEXT THAN THE ONE READING BACK.
@MainActor
struct SentFolderRecorderTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let sentAt = Date(timeIntervalSince1970: 1_794_506_400)
    private static let attempt = SentStatus.attempting(SendAttempt(
        destination: ["booker@client.example"], wasRedirected: false, renderSHA256: "abc", startedAt: noon,
        document: nil))

    @discardableResult
    private static func add(_ status: SentStatus, number: Int64? = 1_123, to container: ModelContainer,
                            heldByAReview: Bool = false, closed: Bool = false,
                            email: String = "", contractEmail: String? = nil) throws -> PersistentIdentifier {
        let context = ModelContext(container)
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail(email)
        client.setContractEmail(contractEmail)
        context.insert(client)
        let invoice = Invoice(client: client, kind: .photography,
                              invoiceDate: BusinessCalendar.day(forKey: "2026-11-12"),
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.number = number
        // AFTER the send state, which ends any hold (ovation#362).
        invoice.recordSendState(status)
        if heldByAReview, let number { invoice.holdNumberForAReview(number) }
        if closed {
            invoice.closure = .deleted(on: try #require(BusinessCalendar.day(forKey: "2026-11-13")),
                                       reason: "never billed")
        }
        context.insert(invoice)
        try context.save()
        return invoice.persistentModelID
    }

    private static func status(_ id: PersistentIdentifier, in container: ModelContainer) throws -> SentStatus {
        try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
            .first { $0.persistentModelID == id }).sentStatus
    }

    private static func container() throws -> ModelContainer { try OvationSchema.container(inMemory: true) }

    private static let nobody = ClientAddresses(fields: [])

    private static let found = SentFolderVerdict.sentByUser(messageID: "m1", at: sentAt)
    private static let unsure = SentFolderVerdict.couldNotDetermine(.labelIdsMissing(messageID: "m1"))

    @Test("a sent message found in the mailbox marks an unsettled invoice sent by that route, at Gmail's moment",
          arguments: ["draft", "could not determine"])
    func asentMessageMarksItSent(state: String) async throws {
        let container = try Self.container()
        let before: SentStatus = state == "draft" ? .notSent : .couldNotDetermine(checkedAt: Self.noon)
        let id = try Self.add(before, to: container)

        let changed = try await SentFolderRecorder(modelContainer: container)
            .record(Self.found, number: 1_123, now: Self.noon)

        #expect(changed == 1)
        #expect(try Self.status(id, in: container) == .sent(route: .foundInTheMailbox, at: Self.sentAt))
    }

    @Test("an invoice already sent is never rewritten, whatever the reading says")
    func asentInvoiceIsLeftAlone() async throws {
        let container = try Self.container()
        let sent = SentStatus.sent(route: .ovationSentIt, at: Self.noon)
        let id = try Self.add(sent, to: container)
        let recorder = SentFolderRecorder(modelContainer: container)

        for verdict in [Self.found, .noSentMessage, Self.unsure] {
            #expect(try await recorder.record(verdict, number: 1_123, now: Self.noon) == 0)
        }
        #expect(try Self.status(id, in: container) == sent)
    }

    /// Assume it runs twice, and beside Ovation's own send: the same finding recorded
    /// twice at once is one sent invoice, written once.
    @Test("the same finding recorded twice at once marks it sent once")
    func recordingTwiceIsOneSend() async throws {
        let container = try Self.container()
        let id = try Self.add(.notSent, to: container)
        let first = SentFolderRecorder(modelContainer: container)
        let second = SentFolderRecorder(modelContainer: container)

        async let a = first.record(Self.found, number: 1_123, now: Self.noon)
        async let b = second.record(Self.found, number: 1_123, now: Self.noon)
        let changes = try await a + b

        #expect(changes >= 1)
        #expect(try Self.status(id, in: container) == .sent(route: .foundInTheMailbox, at: Self.sentAt))
        #expect(try await first.record(Self.found, number: 1_123, now: Self.noon) == 0)
    }

    @Test("a draft the reading could not determine becomes could not determine, checked now")
    func adraftBecomesCouldNotDetermine() async throws {
        let container = try Self.container()
        let id = try Self.add(.notSent, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(Self.unsure, number: 1_123, now: Self.noon) == 1)
        #expect(try Self.status(id, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    /// The moment it became unsure is what "stuck over a day" is measured from, so a
    /// later unsure reading must not move it.
    @Test("an invoice already could not determine keeps the moment it first became so")
    func couldNotDetermineKeepsItsFirstMoment() async throws {
        let container = try Self.container()
        let id = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(Self.unsure, number: 1_123, now: Self.noon.addingTimeInterval(3_600)) == 0)
        #expect(try Self.status(id, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    @Test("a clean reading with no sent message makes could not determine a draft again")
    func acleanReadingMakesItADraftAgain() async throws {
        let container = try Self.container()
        let id = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(.noSentMessage, number: 1_123, now: Self.noon) == 1)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    /// Dan on ovation#45: "A send still under way (`attempting`) is never overwritten."
    /// Ovation's own send settles it, a sent message in the mailbox included.
    @Test("a send still under way is never overwritten, whatever the reading says",
          arguments: ["sent message", "no sent message", "could not determine", "unreachable"])
    func anattemptIsKept(reading: String) async throws {
        let container = try Self.container()
        let id = try Self.add(Self.attempt, to: container)
        let verdict: SentFolderVerdict = reading == "sent message" ? Self.found
            : reading == "no sent message" ? .noSentMessage
            : reading == "unreachable" ? .mailboxUnreachable : Self.unsure

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(verdict, number: 1_123, now: Self.noon) == 0)
        #expect(try Self.status(id, in: container) == Self.attempt)
    }

    @Test("a Gmail that could not be read at all writes nothing", arguments: ["draft", "could not determine"])
    func unreachableWritesNothing(state: String) async throws {
        let container = try Self.container()
        let before: SentStatus = state == "draft" ? .notSent : .couldNotDetermine(checkedAt: Self.noon)
        let id = try Self.add(before, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(.mailboxUnreachable, number: 1_123, now: Self.noon) == 0)
        #expect(try Self.status(id, in: container) == before)
    }

    @Test("a draft whose number a review is holding is left to the review")
    func adraftHeldByAReviewIsLeftAlone() async throws {
        let container = try Self.container()
        let id = try Self.add(.notSent, to: container, heldByAReview: true)
        let recorder = SentFolderRecorder(modelContainer: container)

        #expect(try await recorder.numbersToCheck().isEmpty)
        #expect(try await recorder.record(Self.found, number: 1_123, now: Self.noon) == 0)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    /// L521: one number on two invoices is a refusal, never a pick.
    @Test("one number on two invoices makes each unsettled one could not determine, even with a sent message")
    func asharedNumberIsARefusal() async throws {
        let container = try Self.container()
        let draft = try Self.add(.notSent, to: container)
        let sent = try Self.add(.sent(route: .billedInQuickBooks, at: Self.noon), to: container)
        let recorder = SentFolderRecorder(modelContainer: container)

        #expect(try await recorder.numbersToCheck() == [InvoiceToCheck(number: 1_123, sharesItsNumber: true, client: Self.nobody, recordedGmailIDs: .none)])
        #expect(try await recorder.record(Self.found, number: 1_123, now: Self.noon) == 1)
        #expect(try Self.status(draft, in: container) == .couldNotDetermine(checkedAt: Self.noon))
        #expect(try Self.status(sent, in: container) == .sent(route: .billedInQuickBooks, at: Self.noon))
    }

    @Test("the numbers to check are each unsettled invoice's, once, in order, and nothing settled, under way or unnumbered")
    func thenumbersToCheck() async throws {
        let container = try Self.container()
        try Self.add(.notSent, number: 1_130, to: container)
        try Self.add(Self.attempt, number: 1_121, to: container)
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_125, to: container)
        try Self.add(.sent(route: .ovationSentIt, at: Self.noon), number: 1_100, to: container)
        try Self.add(.notSent, number: nil, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container).numbersToCheck().map(\.number)
            == [1_125, 1_130])
    }

    /// ovation#1017, PRD 1g: the pass judges a message against these, so both of
    /// the client's addresses travel with the number.
    @Test("a number to check carries its client's own addresses, both of them, and none where two invoices share it")
    func anumberToCheckCarriesItsClientsAddresses() async throws {
        let container = try Self.container()
        try Self.add(.notSent, number: 1_130, to: container,
                     email: "Booker@Client.example", contractEmail: "accounts@client.example")
        try Self.add(.notSent, number: 1_131, to: container, email: "one@client.example")
        try Self.add(.notSent, number: 1_131, to: container, email: "two@client.example")

        let toCheck = try await SentFolderRecorder(modelContainer: container).numbersToCheck()

        #expect(toCheck == [
            InvoiceToCheck(number: 1_130, sharesItsNumber: false,
                           client: ClientAddresses(fields: ["booker@client.example", "accounts@client.example"]), recordedGmailIDs: .none),
            InvoiceToCheck(number: 1_131, sharesItsNumber: true, client: Self.nobody, recordedGmailIDs: .none),
        ])
        #expect(toCheck[0].client.areAmong(["ACCOUNTS@client.example"]))
        #expect(!toCheck[1].client.areAmong(["one@client.example"]))
    }

    /// A message Gmail holds from before the client moved was still sent to the
    /// client, so the address it went to travels with the number too.
    @Test("a number to check carries an address its client has since left, read back from the store")
    func anumberToCheckCarriesAnAddressTheClientLeft() async throws {
        let container = try Self.container()
        try Self.add(.notSent, number: 1_130, to: container, email: "booker@client.example")
        do {
            let context = ModelContext(container)
            let client = try #require(try context.fetch(FetchDescriptor<Client>()).first)
            client.setEmail("new.booker@client.example")
            try context.save()
        }

        let toCheck = try await SentFolderRecorder(modelContainer: container).numbersToCheck()

        #expect(toCheck == [
            InvoiceToCheck(number: 1_130, sharesItsNumber: false,
                           client: ClientAddresses(fields: ["new.booker@client.example", "booker@client.example"]), recordedGmailIDs: .none),
        ])
    }

    @Test("what is stuck is every invoice could not determine, with the moment it became so")
    func whatIsStuck() async throws {
        let container = try Self.container()
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_125, to: container)
        try Self.add(.notSent, number: 1_130, to: container)
        try Self.add(Self.attempt, number: 1_121, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container).stuck()
            == [StuckInvoice(number: 1_125, since: Self.noon, sharesItsNumber: false)])
    }

    @Test("what is stuck says when its number is on another invoice too")
    func astuckSharedNumberSaysSo() async throws {
        let container = try Self.container()
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_125, to: container)
        try Self.add(.sent(route: .billedInQuickBooks, at: Self.noon), number: 1_125, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container).stuck()
            == [StuckInvoice(number: 1_125, since: Self.noon, sharesItsNumber: true)])
    }

    /// Dan, ovation#45: canceling or deleting the duplicate frees the number, so the
    /// invoice left on it is judged against Gmail as usual.
    @Test("a closed invoice no longer carries its number, so the one left on it is read alone")
    func aclosedInvoiceStopsCarryingItsNumber() async throws {
        let container = try Self.container()
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_125, to: container)
        try Self.add(.notSent, number: 1_125, to: container, closed: true)
        let draft = try Self.add(.notSent, number: 1_126, to: container)
        try Self.add(.notSent, number: 1_126, to: container, closed: true)
        let recorder = SentFolderRecorder(modelContainer: container)

        #expect(try await recorder.numbersToCheck() == [InvoiceToCheck(number: 1_125, sharesItsNumber: false, client: Self.nobody, recordedGmailIDs: .none),
                                                       InvoiceToCheck(number: 1_126, sharesItsNumber: false, client: Self.nobody, recordedGmailIDs: .none)])
        #expect(try await recorder.record(.noSentMessage, number: 1_126, now: Self.noon) == 0)
        #expect(try await recorder.recordSharedNumber(1_126, now: Self.noon) == 0)
        #expect(try Self.status(draft, in: container) == .notSent)
        #expect(try await recorder.stuck()
            == [StuckInvoice(number: 1_125, since: Self.noon, sharesItsNumber: false)])
    }

    /// A closed invoice is never read again, so it would never settle, and a problem
    /// raised for it would stand for ever. What is stuck is judged by the same rule
    /// that decides what is read.
    @Test("a closed invoice could not determine is not stuck, because it is never read again")
    func aclosedInvoiceIsNotStuck() async throws {
        let container = try Self.container()
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), number: 1_125, to: container, closed: true)
        let recorder = SentFolderRecorder(modelContainer: container)

        #expect(try await recorder.numbersToCheck().isEmpty)
        #expect(try await recorder.stuck().isEmpty)
    }

    /// The shared number rule is decided from the store, before Gmail is asked, so it
    /// holds whatever the mailbox answered, even when it could not be read at all.
    @Test("one number on two invoices makes the draft could not determine even when Gmail could not be read")
    func asharedNumberIsDecidedFromTheStore() async throws {
        let container = try Self.container()
        let draft = try Self.add(.notSent, to: container)
        try Self.add(.notSent, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container).recordSharedNumber(1_123, now: Self.noon) == 2)
        #expect(try Self.status(draft, in: container) == .couldNotDetermine(checkedAt: Self.noon))
    }

    /// Dan's Mark unsent, through the one route that records it as his answer.
    private static func markUnsent(_ id: PersistentIdentifier, in container: ModelContainer) async throws {
        try await SendSettler(modelContainer: container).markNotSent(id)
    }

    /// ovation#933. The shared number sentence asks Dan to Mark unsent the one that
    /// was not sent and then cancel it, and cancel refuses an unsure send, so a pass
    /// between his two steps must leave his answer as he gave it.
    @Test("an invoice Dan marked unsent keeps his answer on a number another invoice shares, whatever the reading",
          arguments: ["shared number rule", "sent message", "could not determine"])
    func dansAnswerHoldsOnASharedNumber(writer: String) async throws {
        let container = try Self.container()
        let left = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        let duplicate = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        try await Self.markUnsent(duplicate, in: container)
        let recorder = SentFolderRecorder(modelContainer: container)
        let later = Self.noon.addingTimeInterval(3_600)

        let changed = writer == "shared number rule"
            ? try await recorder.recordSharedNumber(1_123, now: later)
            : try await recorder.record(writer == "sent message" ? Self.found : Self.unsure, number: 1_123, now: later)

        #expect(changed == 0)
        #expect(try Self.status(duplicate, in: container) == .notSent)
        #expect(try Self.status(left, in: container) == .couldNotDetermine(checkedAt: Self.noon))
        #expect(try await recorder.stuck() == [StuckInvoice(number: 1_123, since: Self.noon, sharesItsNumber: true)])
    }

    /// The non shared sentence tells Dan "If it never went, mark it unsent", which a
    /// reading that still cannot tell would otherwise undo within the hour.
    @Test("an invoice Dan marked unsent keeps his answer against a reading that could not determine")
    func dansAnswerHoldsAgainstAnUnsureReading() async throws {
        let container = try Self.container()
        let id = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        try await Self.markUnsent(id, in: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(Self.unsure, number: 1_123, now: Self.noon.addingTimeInterval(3_600)) == 0)
        #expect(try Self.status(id, in: container) == .notSent)
    }

    /// Dan can be wrong about whether it went, and Gmail showing the message is what
    /// settles that, so his answer never hides a send the mailbox shows.
    @Test("a sent message found in the mailbox still marks it sent after Dan said it was not")
    func asentMessageOverridesDansAnswer() async throws {
        let container = try Self.container()
        let id = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        try await Self.markUnsent(id, in: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(Self.found, number: 1_123, now: Self.noon) == 1)
        #expect(try Self.status(id, in: container) == .sent(route: .foundInTheMailbox, at: Self.sentAt))
    }

    /// His answer was about the send that was in question. A later send of the same
    /// invoice is a new question, so a send state recorded after it ends the answer.
    @Test("a send recorded after Dan's answer ends it, so the shared number rule applies again")
    func alaterSendEndsDansAnswer() async throws {
        let container = try Self.container()
        try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        let duplicate = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        try await Self.markUnsent(duplicate, in: container)
        do {
            // Sent again, and Gmail refused it outright, which makes it a draft again.
            let context = ModelContext(container)
            let invoice = try #require(try context.fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == duplicate })
            invoice.recordSendState(Self.attempt)
            invoice.recordSendState(.notSent)
            try context.save()
        }
        let later = Self.noon.addingTimeInterval(3_600)

        #expect(try await SentFolderRecorder(modelContainer: container).recordSharedNumber(1_123, now: later) == 1)
        #expect(try Self.status(duplicate, in: container) == .couldNotDetermine(checkedAt: later))
    }

    /// L521: a shared number is a refusal, never a pick. Dan's answer on one of them
    /// leaves the number to the other; an answer on every one of them leaves it on
    /// open drafts that could each be sent, so the rule still holds them.
    @Test("when Dan marked every invoice on a shared number unsent, the number is still refused")
    func everyCarrierMarkedUnsentIsStillRefused() async throws {
        let container = try Self.container()
        let first = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        let second = try Self.add(.couldNotDetermine(checkedAt: Self.noon), to: container)
        try await Self.markUnsent(first, in: container)
        try await Self.markUnsent(second, in: container)
        let later = Self.noon.addingTimeInterval(3_600)

        #expect(try await SentFolderRecorder(modelContainer: container).recordSharedNumber(1_123, now: later) == 2)
        #expect(try Self.status(first, in: container) == .couldNotDetermine(checkedAt: later))
        #expect(try Self.status(second, in: container) == .couldNotDetermine(checkedAt: later))
    }

    @Test("a Gmail that could not be read writes nothing even on a number two invoices share")
    func unreachableWritesNothingOnASharedNumber() async throws {
        let container = try Self.container()
        let draft = try Self.add(.notSent, to: container)
        try Self.add(.notSent, to: container)

        #expect(try await SentFolderRecorder(modelContainer: container)
            .record(.mailboxUnreachable, number: 1_123, now: Self.noon) == 0)
        #expect(try Self.status(draft, in: container) == .notSent)
    }
}
