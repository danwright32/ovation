import Foundation
import Testing

/// ovation#45, PRD 5.10a. Reading Gmail for one invoice number and judging, by Gmail's
/// own committed state marker, whether the invoice was sent.
///
/// The judgment is backstage's shared `wasSentByUser`; these assert what Ovation does
/// around it: which messages it asks about, that a draft never counts, that a missing
/// `labelIds` is a refusal by name, and that a Gmail failure is never read as an answer.
struct SentFolderMatchTests {

    /// 2026-11-12 17:00 UTC, as Gmail writes `internalDate`: milliseconds, as a string.
    private static let earlier = "1794506400000"
    private static let later = "1794592800000"

    private static func message(_ id: String, labels: [String]?, at internalDate: String? = earlier) -> String {
        var fields = [#""id":"\#(id)""#]
        if let labels {
            fields.append(#""labelIds":[\#(labels.map { "\"\($0)\"" }.joined(separator: ","))]"#)
        }
        if let internalDate { fields.append(#""internalDate":"\#(internalDate)""#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    @Test("a message carrying SENT and no DRAFT establishes the send, at the moment Gmail recorded")
    func asentMessageEstablishesTheSend() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT", "INBOX"])])

        let reading = await SentFolderMatch.read(number: 1_123, from: mailbox)

        #expect(reading.verdict == .sentByUser(messageID: "m1", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    /// Seen to fail (plan probe 6): a draft carrying the invoice number must not
    /// establish Sent, whatever else it carries.
    @Test("an abandoned draft carrying the number does not establish the send")
    func adraftDoesNotEstablishTheSend() async {
        let mailbox = FakeMailbox(ids: ["d1"], messages: ["d1": Self.message("d1", labels: ["DRAFT"])])

        let reading = await SentFolderMatch.read(number: 1_123, from: mailbox)

        #expect(reading.verdict == .noSentMessage)
        #expect(reading.candidates == [SentFolderCandidate(messageID: "d1", hasLabelIds: true, carriesSent: false,
                                                           carriesDraft: true, acceptedAsSent: false)])
    }

    @Test("a message carrying both SENT and DRAFT is not accepted")
    func sentAndDraftTogetherIsNotAccepted() async {
        let mailbox = FakeMailbox(ids: ["d1"], messages: ["d1": Self.message("d1", labels: ["SENT", "DRAFT"])])

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict == .noSentMessage)
    }

    /// Seen to fail (plan probe 6): a response without `labelIds` is a named refusal,
    /// never read as "not a draft".
    @Test("a message whose response carries no labelIds is refused by name")
    func missingLabelIdsIsRefused() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: nil)])

        let reading = await SentFolderMatch.read(number: 1_123, from: mailbox)

        #expect(reading.verdict == .couldNotDetermine(.labelIdsMissing(messageID: "m1")))
        #expect(reading.candidates.map(\.hasLabelIds) == [false])
    }

    @Test("of several sent messages, the earliest is when the send was established")
    func theEarliestSentMessageIsTheMoment() async {
        let mailbox = FakeMailbox(ids: ["late", "early"], messages: [
            "late": Self.message("late", labels: ["SENT"], at: Self.later),
            "early": Self.message("early", labels: ["SENT"], at: Self.earlier),
        ])

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .sentByUser(messageID: "early", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("a sent message beside one with no labelIds still establishes the send")
    func asentMessageOutweighsAnUnlabelledOne() async {
        let mailbox = FakeMailbox(ids: ["m1", "m2"], messages: [
            "m1": Self.message("m1", labels: nil),
            "m2": Self.message("m2", labels: ["SENT"]),
        ])

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .sentByUser(messageID: "m2", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("a sent message with no moment recorded is refused by name, not dated by guess")
    func asentMessageWithNoMomentIsRefused() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"], at: nil)])

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .couldNotDetermine(.sentMomentMissing(messageID: "m1")))
    }

    @Test("no message at all is no sent message")
    func nothingFoundIsNoSentMessage() async {
        let reading = await SentFolderMatch.read(number: 1_123, from: FakeMailbox(ids: [], messages: [:]))

        #expect(reading.verdict == .noSentMessage)
        #expect(reading.candidates.isEmpty)
    }

    @Test("more candidates than one pass reads could not determine, even with a sent one among them")
    func moreCandidatesThanReadCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: ["m1"], hasMore: true,
                                  messages: ["m1": Self.message("m1", labels: ["SENT"])])

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .couldNotDetermine(.moreCandidatesThanRead))
    }

    @Test("a search Gmail answers with an error could not determine, never no sent message")
    func asearchErrorCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 500))

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .couldNotDetermine(.gmailFailed(status: 500)))
    }

    /// Each its own refusal, never a made up status, so the probe counts them apart.
    @Test("an answer Gmail gave that could not be read could not determine, named as such")
    func anunreadableAnswerIsItsOwnRefusal() async {
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .unreadable)

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .couldNotDetermine(.gmailAnswerUnreadable))
    }

    @Test("a failure that is not one of Gmail's could not determine, named as such")
    func anunclassedFailureIsItsOwnRefusal() async {
        struct Unclassed: Error {}
        struct ThrowingMailbox: GmailMailboxReading {
            func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage { throw Unclassed() }
            func message(_ id: String) async throws -> Data { throw Unclassed() }
        }

        #expect(await SentFolderMatch.read(number: 1_123, from: ThrowingMailbox()).verdict
            == .couldNotDetermine(.readingFailed))
    }

    @Test("a message read that fails partway could not determine")
    func amessageReadErrorCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: [:], messageFailure: .answered(status: 429))

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .couldNotDetermine(.gmailFailed(status: 429)))
    }

    @Test("a message Gmail returned that is not readable could not determine")
    func anunreadableMessageCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": "not json"])

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict
            == .couldNotDetermine(.unreadableMessage(messageID: "m1")))
    }

    @Test("a Gmail that cannot be reached at all is said as such, and is not a verdict on the invoice")
    func anunreachableMailboxIsItsOwnOutcome() async {
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)

        #expect(await SentFolderMatch.read(number: 1_123, from: mailbox).verdict == .mailboxUnreachable)
    }

    @Test("the search covers Sent and Drafts for the number as Ovation's own subject writes it")
    func thequeryNamesTheNumberAsTheSubjectDoes() async {
        let mailbox = FakeMailbox(ids: [], messages: [:])

        _ = await SentFolderMatch.read(number: 1_123, from: mailbox)

        #expect(await mailbox.queries == [#"{in:sent in:drafts} "Invoice 1123""#])
        #expect(InvoiceMail.subject(number: 1_123, shoots: ["Spring Gala"]).hasPrefix("Invoice 1123"))
    }

    @Test("no more messages are read than one pass allows")
    func readsAreBounded() async {
        let ids = (1...SentFolderMatch.candidatesRead).map { "m\($0)" }
        let mailbox = FakeMailbox(ids: ids, messages: Dictionary(uniqueKeysWithValues: ids.map {
            ($0, Self.message($0, labels: ["DRAFT"]))
        }))

        _ = await SentFolderMatch.read(number: 1_123, from: mailbox)

        #expect(await mailbox.maxResultsAsked == [SentFolderMatch.candidatesRead])
        #expect(await mailbox.messagesRead.count == SentFolderMatch.candidatesRead)
    }

    /// The privacy floor's shape rule: what a reading holds about a message is an id
    /// and four booleans, so no subject, address or body can be carried or printed.
    @Test("a candidate holds an id and booleans, and nothing a message says")
    func acandidateHoldsNoContent() async throws {
        let json = #"{"id":"m1","labelIds":["SENT"],"internalDate":"1794506400000","snippet":"Dear Zzyzx Fictional Ensemble","payload":{"headers":[{"name":"To","value":"someone@zzyzxfictional.example"}]}}"#
        let reading = await SentFolderMatch.read(number: 1_123,
                                                 from: FakeMailbox(ids: ["m1"], messages: ["m1": json]))

        let printed = String(describing: reading)
        #expect(!printed.contains("Zzyzx"))
        #expect(!printed.contains("zzyzxfictional"))
        #expect(Mirror(reflecting: try #require(reading.candidates.first)).children.compactMap(\.label)
            == ["messageID", "hasLabelIds", "carriesSent", "carriesDraft", "acceptedAsSent"])
    }
}

/// A mailbox answering from memory, recording what it was asked.
actor FakeMailbox: GmailMailboxReading {
    private let ids: [String]
    private let hasMore: Bool
    private let messages: [String: String]
    private let searchFailure: GmailReadFailure?
    private let messageFailure: GmailReadFailure?
    private(set) var queries: [String] = []
    private(set) var maxResultsAsked: [Int] = []
    private(set) var messagesRead: [String] = []

    init(ids: [String], hasMore: Bool = false, messages: [String: String],
         searchFailure: GmailReadFailure? = nil, messageFailure: GmailReadFailure? = nil) {
        self.ids = ids
        self.hasMore = hasMore
        self.messages = messages
        self.searchFailure = searchFailure
        self.messageFailure = messageFailure
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        queries.append(query)
        maxResultsAsked.append(maxResults)
        if let searchFailure { throw searchFailure }
        return SentFolderSearchPage(messageIDs: Array(ids.prefix(maxResults)), hasMore: hasMore || ids.count > maxResults)
    }

    func message(_ id: String) async throws -> Data {
        messagesRead.append(id)
        if let messageFailure { throw messageFailure }
        guard let json = messages[id] else { throw GmailReadFailure.answered(status: 404) }
        return Data(json.utf8)
    }
}
