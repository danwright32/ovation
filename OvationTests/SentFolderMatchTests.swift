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

    /// The client every reading here is taken for, with an email and a contract
    /// email, as the app always asks.
    private static let client = SentFolderAddressee.whoTheSendWentTo(
        ClientAddresses(fields: ["booker@client.example", "accounts@client.example"]))

    /// One message as Gmail answers. `headers` are its recipient headers, by name;
    /// by default it went to the client's email, and nil leaves the payload out.
    private static func message(_ id: String, labels: [String]?, at internalDate: String? = earlier,
                                headers: [(name: String, value: String)]? = [("To", "booker@client.example")])
        -> String {
        var fields = [#""id":"\#(id)""#]
        if let labels {
            fields.append(#""labelIds":[\#(labels.map { "\"\($0)\"" }.joined(separator: ","))]"#)
        }
        if let internalDate { fields.append(#""internalDate":"\#(internalDate)""#) }
        if let headers {
            let written = headers.map { header in
                let value = header.value.replacingOccurrences(of: "\"", with: "\\\"")
                return #"{"name":"\#(header.name)","value":"\#(value)"}"#
            }
            fields.append(#""payload":{"headers":[\#(written.joined(separator: ","))]}"#)
        }
        return "{" + fields.joined(separator: ",") + "}"
    }

    // MARK: who it was addressed to (ovation#1017, PRD 1g)

    /// Seen to fail: with the addressee not judged, this message establishes the
    /// send, which is the test email settling a real invoice.
    @Test("a sent message addressed to somebody other than the client is ignored, so it establishes nothing")
    func amessageToSomebodyElseIsIgnored() async {
        let mailbox = FakeMailbox(ids: ["t1"], messages: [
            "t1": Self.message("t1", labels: ["SENT"], headers: [("To", "dan.own@icloud.example")]),
        ])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(reading.verdict == .noSentMessage)
        #expect(reading.candidates.map(\.acceptedAsSent) == [true])
        #expect(reading.candidates.map(\.addressedAsTheSendWas) == [false])
        // The control: the same mailbox read for nobody in particular finds a send.
        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: .notJudged, within: nil, recorded: .none, from: mailbox).verdict
            == .sentByUser(messageID: "t1", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("a test email beside the real send leaves the real send's moment, not the earlier test's")
    func theTestEmailDoesNotDateTheRealSend() async {
        let mailbox = FakeMailbox(ids: ["real", "test"], messages: [
            "real": Self.message("real", labels: ["SENT"], at: Self.later),
            "test": Self.message("test", labels: ["SENT"], at: Self.earlier,
                                 headers: [("To", "dan.own@icloud.example")]),
        ])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .sentByUser(messageID: "real", at: Date(timeIntervalSince1970: 1_794_592_800)))
    }

    @Test("a message counts where the client is any one of its recipients, in any recipient header, however the address is cased or named",
          arguments: [
            [(name: "To", value: "accounts@client.example")],
            [(name: "To", value: "dan.own@icloud.example, Booker <BOOKER@Client.Example>")],
            [(name: "To", value: "dan.own@icloud.example"), (name: "Cc", value: "booker@client.example")],
            [(name: "to", value: "dan.own@icloud.example"), (name: "BCC", value: "booker@client.example")],
            [(name: "To", value: "\"Hill, Cedar\" <booker@client.example>")],
          ])
    func theClientAmongTheRecipientsCounts(headers: [(name: String, value: String)]) async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"], headers: headers)])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(reading.verdict == .sentByUser(messageID: "m1", at: Date(timeIntervalSince1970: 1_794_506_400)))
        #expect(reading.candidates.map(\.addressedAsTheSendWas) == [true])
        #expect(reading.candidates.map(\.recipientsRead) == [true])
    }

    @Test("a header other than To, Cc and Bcc naming the client does not make the message addressed to them")
    func onlyRecipientHeadersCount() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"], headers: [
            ("To", "dan.own@icloud.example"), ("Reply-To", "booker@client.example"),
        ])])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .noSentMessage)
    }

    @Test("a sent message whose recipients cannot be read is refused by name, never taken as the client's or as somebody else's",
          arguments: ["no payload", "no recipient header", "a recipient header with no address"])
    func unreadableRecipientsAreRefused(shape: String) async {
        let headers: [(name: String, value: String)]?
        switch shape {
        case "no payload": headers = nil
        case "no recipient header": headers = [("Subject", "Invoice 1123")]
        default: headers = [("To", "undisclosed-recipients:;")]
        }
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"], headers: headers)])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(reading.verdict == .couldNotDetermine(.recipientsMissing(messageID: "m1")))
        #expect(reading.candidates.map(\.addressedAsTheSendWas) == [nil])
        #expect(reading.candidates.map(\.recipientsRead) == [false])
    }

    // MARK: a correction's own search (ovation#1002)

    /// When the lost correction's send began: after `earlier`, before `later`.
    private static let attemptBegan = Date(timeIntervalSince1970: 1_794_592_700)

    @Test("a correction is searched for by its own subject, never by the invoice's, so the first send cannot answer for it")
    func acorrectionIsSearchedByItsOwnSubject() async {
        let mailbox = FakeMailbox(ids: [], messages: [:])

        _ = await SentFolderMatch.readCorrection(number: 1_123, addressedTo: Self.client,
                                                 within: SentFolderMatch.window(from: Self.attemptBegan), recorded: .none, from: mailbox)

        #expect(await mailbox.queries == [#"{in:sent in:drafts} "Corrected invoice 1123""#])
        #expect(SentFolderMatch.correctionQuery(for: 1_123) != SentFolderMatch.query(for: 1_123))
    }

    @Test("a correction sent to its recipients once its send began is found, at Gmail's own moment")
    func acorrectionSentSinceItsAttemptIsFound() async {
        let mailbox = FakeMailbox(ids: ["c1"], messages: ["c1": Self.message("c1", labels: ["SENT"], at: Self.later)])

        let reading = await SentFolderMatch.readCorrection(number: 1_123, addressedTo: Self.client,
                                                           within: SentFolderMatch.window(from: Self.attemptBegan), recorded: .none, from: mailbox)

        #expect(reading.verdict == .sentByUser(messageID: "c1", at: Date(timeIntervalSince1970: 1_794_592_800)))
    }

    /// An earlier correction to the same invoice went out under the same subject,
    /// before this one's send began, so it says nothing about this one.
    @Test("a correction sent before this one's send began is an earlier correction, and finds nothing")
    func anearlierCorrectionIsNotThisOne() async {
        let mailbox = FakeMailbox(ids: ["old"], messages: ["old": Self.message("old", labels: ["SENT"], at: Self.earlier)])

        let reading = await SentFolderMatch.readCorrection(number: 1_123, addressedTo: Self.client,
                                                           within: SentFolderMatch.window(from: Self.attemptBegan), recorded: .none, from: mailbox)

        #expect(reading.verdict == .noSentMessage)
        #expect(reading.candidates.map(\.acceptedAsSent) == [true], "the earlier correction was not read and accepted as sent, so nothing shows the send's start set it aside")
    }

    @Test("a message sent more than ten minutes after the correction began is another correction", arguments: [600, 601])
    func aLaterCorrectionIsNotThisOne(after seconds: Int) async {
        let moment = String((1_794_592_700 + seconds) * 1_000)
        let mailbox = FakeMailbox(ids: ["c2"], messages: ["c2": Self.message("c2", labels: ["SENT"], at: moment)])

        let reading = await SentFolderMatch.readCorrection(number: 1_123, addressedTo: Self.client,
                                                           within: SentFolderMatch.window(from: Self.attemptBegan),
                                                           recorded: .none, from: mailbox)

        #expect((reading.verdict == .noSentMessage) == (seconds == 601))
    }

    @Test("the ten minutes open with the whole second a send began in, and close ten minutes after it began",
          arguments: [(-1, false), (0, true), (600_750, true), (600_751, false)])
    func theTenMinutesOpenOnTheWholeSecond(milliseconds: Int, isInside: Bool) {
        let second = Date(timeIntervalSince1970: 1_794_506_400)
        let begun = second.addingTimeInterval(0.75)
        let moment = second.addingTimeInterval(Double(milliseconds) / 1_000)

        #expect(SentFolderMatch.window(from: begun).contains(moment) == isInside)
    }

    @Test("a sent message says whether Gmail dated it to a whole second, and a draft or an undated one says nothing",
          arguments: [("1794506400000", ["SENT"], true), ("1794506400250", ["SENT"], false),
                      (nil, ["SENT"], nil), ("1794506400250", ["DRAFT"], nil)] as [(String?, [String], Bool?)])
    func aSentMessageSaysWhetherItsMomentIsAWholeSecond(internalDate: String?, labels: [String], isWhole: Bool?) async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: [
            "m1": Self.message("m1", labels: labels, at: internalDate),
        ])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: .notJudged, within: nil, recorded: .none,
                                                 from: mailbox)

        #expect(reading.candidates.map(\.datedToAWholeSecond) == [isWhole])
    }

    @Test("a correction left as a draft, or sent to somebody else, finds nothing",
          arguments: ["draft", "somebody else"])
    func adraftOrAnotherAddresseeIsNotTheCorrection(shape: String) async {
        let message = shape == "draft"
            ? Self.message("c1", labels: ["DRAFT"], at: Self.later)
            : Self.message("c1", labels: ["SENT"], at: Self.later, headers: [("To", "dan.own@icloud.example")])
        let mailbox = FakeMailbox(ids: ["c1"], messages: ["c1": message])

        let reading = await SentFolderMatch.readCorrection(number: 1_123, addressedTo: Self.client,
                                                           within: SentFolderMatch.window(from: Self.attemptBegan), recorded: .none, from: mailbox)

        #expect(reading.verdict == .noSentMessage)
    }

    // MARK: asked about nobody, as the probe asks (ovation#41)

    @Test("with the addressee not judged a sent message's recipients are still read, and a draft's never are")
    func recipientsAreReadWhoeverIsAskedAbout() async {
        let mailbox = FakeMailbox(ids: ["m1", "m2", "d1"], messages: [
            "m1": Self.message("m1", labels: ["SENT"], at: Self.later),
            "m2": Self.message("m2", labels: ["SENT"], headers: nil),
            "d1": Self.message("d1", labels: ["DRAFT"], headers: nil),
        ])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: .notJudged, within: nil, recorded: .none, from: mailbox)

        #expect(reading.candidates.map(\.recipientsRead) == [true, false, nil])
        #expect(reading.candidates.map(\.addressedAsTheSendWas) == [nil, nil, nil])
        #expect(reading.verdict == .sentByUser(messageID: "m1", at: Date(timeIntervalSince1970: 1_794_592_800)),
                "the earlier message has no recipient that can be read, so it is not the send")
    }

    @Test("with the addressee not judged a sent message with no recipient that can be read is refused by name, as it is for a client")
    func unreadableRecipientsAreRefusedWhoeverIsAskedAbout() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"], headers: nil)])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: .notJudged, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.recipientsMissing(messageID: "m1")))
    }

    @Test("a send to the client beside one whose recipients cannot be read still establishes the send")
    func asendToTheClientOutweighsAnUnreadableOne() async {
        let mailbox = FakeMailbox(ids: ["m1", "m2"], messages: [
            "m1": Self.message("m1", labels: ["SENT"], headers: nil),
            "m2": Self.message("m2", labels: ["SENT"]),
        ])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .sentByUser(messageID: "m2", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("a draft is never asked who it was addressed to, so one with nobody typed in is still only a draft")
    func adraftWithNoRecipientIsStillOnlyADraft() async {
        let mailbox = FakeMailbox(ids: ["d1"], messages: ["d1": Self.message("d1", labels: ["DRAFT"], headers: nil)])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .noSentMessage)
    }

    @Test("an invoice whose client has no address finds no send in any message")
    func aclientWithNoAddressMatchesNothing() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"])])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: .whoTheSendWentTo(ClientAddresses(fields: ["", nil])),
                                           within: nil, recorded: .none, from: mailbox).verdict == .noSentMessage)
    }

    // MARK: sent or a draft (ovation#45)

    @Test("a message carrying SENT and no DRAFT establishes the send, at the moment Gmail recorded")
    func asentMessageEstablishesTheSend() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT", "INBOX"])])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(reading.verdict == .sentByUser(messageID: "m1", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    /// Seen to fail (plan probe 6): a draft carrying the invoice number must not
    /// establish Sent, whatever else it carries.
    @Test("an abandoned draft carrying the number does not establish the send")
    func adraftDoesNotEstablishTheSend() async {
        let mailbox = FakeMailbox(ids: ["d1"], messages: ["d1": Self.message("d1", labels: ["DRAFT"])])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(reading.verdict == .noSentMessage)
        #expect(reading.candidates == [SentFolderCandidate(messageID: "d1", hasLabelIds: true, carriesSent: false,
                                                           carriesDraft: true, acceptedAsSent: false,
                                                           recipientsRead: nil, addressedAsTheSendWas: nil,
                                                           datedToAWholeSecond: nil)])
    }

    @Test("a message carrying both SENT and DRAFT is not accepted")
    func sentAndDraftTogetherIsNotAccepted() async {
        let mailbox = FakeMailbox(ids: ["d1"], messages: ["d1": Self.message("d1", labels: ["SENT", "DRAFT"])])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict == .noSentMessage)
    }

    /// Seen to fail (plan probe 6): a response without `labelIds` is a named refusal,
    /// never read as "not a draft".
    @Test("a message whose response carries no labelIds is refused by name")
    func missingLabelIdsIsRefused() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: nil)])

        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(reading.verdict == .couldNotDetermine(.labelIdsMissing(messageID: "m1")))
        #expect(reading.candidates.map(\.hasLabelIds) == [false])
    }

    @Test("of several sent messages, the earliest is when the send was established")
    func theEarliestSentMessageIsTheMoment() async {
        let mailbox = FakeMailbox(ids: ["late", "early"], messages: [
            "late": Self.message("late", labels: ["SENT"], at: Self.later),
            "early": Self.message("early", labels: ["SENT"], at: Self.earlier),
        ])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .sentByUser(messageID: "early", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("a sent message beside one with no labelIds still establishes the send")
    func asentMessageOutweighsAnUnlabelledOne() async {
        let mailbox = FakeMailbox(ids: ["m1", "m2"], messages: [
            "m1": Self.message("m1", labels: nil),
            "m2": Self.message("m2", labels: ["SENT"]),
        ])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .sentByUser(messageID: "m2", at: Date(timeIntervalSince1970: 1_794_506_400)))
    }

    @Test("a sent message with no moment recorded is refused by name, not dated by guess")
    func asentMessageWithNoMomentIsRefused() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message("m1", labels: ["SENT"], at: nil)])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.sentMomentMissing(messageID: "m1")))
    }

    @Test("no message at all is no sent message")
    func nothingFoundIsNoSentMessage() async {
        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: FakeMailbox(ids: [], messages: [:]))

        #expect(reading.verdict == .noSentMessage)
        #expect(reading.candidates.isEmpty)
    }

    @Test("more candidates than one pass reads could not determine, even with a sent one among them")
    func moreCandidatesThanReadCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: ["m1"], hasMore: true,
                                  messages: ["m1": Self.message("m1", labels: ["SENT"])])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.moreCandidatesThanRead))
    }

    @Test("a search Gmail answers with an error could not determine, never no sent message")
    func asearchErrorCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .answered(status: 500))

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.gmailFailed(status: 500)))
    }

    /// Each its own refusal, never a made up status, so the probe counts them apart.
    @Test("an answer Gmail gave that could not be read could not determine, named as such")
    func anunreadableAnswerIsItsOwnRefusal() async {
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .unreadable)

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.gmailAnswerUnreadable))
    }

    @Test("a failure that is not one of Gmail's could not determine, named as such")
    func anunclassedFailureIsItsOwnRefusal() async {
        struct Unclassed: Error {}
        struct ThrowingMailbox: GmailMailboxReading {
            func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage { throw Unclassed() }
            func message(_ id: String) async throws -> Data { throw Unclassed() }
        }

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: ThrowingMailbox()).verdict
            == .couldNotDetermine(.readingFailed))
    }

    @Test("a message read that fails partway could not determine")
    func amessageReadErrorCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: [:], messageFailure: .answered(status: 429))

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.gmailFailed(status: 429)))
    }

    @Test("a message Gmail returned that is not readable could not determine")
    func anunreadableMessageCouldNotDetermine() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": "not json"])

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict
            == .couldNotDetermine(.unreadableMessage(messageID: "m1")))
    }

    @Test("a Gmail that cannot be reached at all is said as such, and is not a verdict on the invoice")
    func anunreachableMailboxIsItsOwnOutcome() async {
        let mailbox = FakeMailbox(ids: [], messages: [:], searchFailure: .unreachable)

        #expect(await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox).verdict == .mailboxUnreachable)
    }

    @Test("the search covers Sent and Drafts for the number as Ovation's own subject writes it")
    func thequeryNamesTheNumberAsTheSubjectDoes() async {
        let mailbox = FakeMailbox(ids: [], messages: [:])

        _ = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(await mailbox.queries == [#"{in:sent in:drafts} "Invoice 1123""#])
        #expect(InvoiceMail.subject(number: 1_123, shoots: ["Spring Gala"]).hasPrefix("Invoice 1123"))
    }

    @Test("no more messages are read than one pass allows")
    func readsAreBounded() async {
        let ids = (1...SentFolderMatch.candidatesRead).map { "m\($0)" }
        let mailbox = FakeMailbox(ids: ids, messages: Dictionary(uniqueKeysWithValues: ids.map {
            ($0, Self.message($0, labels: ["DRAFT"]))
        }))

        _ = await SentFolderMatch.read(number: 1_123, addressedTo: Self.client, within: nil, recorded: .none, from: mailbox)

        #expect(await mailbox.maxResultsAsked == [SentFolderMatch.candidatesRead])
        #expect(await mailbox.messagesRead.count == SentFolderMatch.candidatesRead)
    }

    /// The privacy floor's shape rule: what a reading holds about a message is an id
    /// and booleans, so no subject, address or body can be carried or printed. The
    /// recipient IS read here, compared with the client's own address and matched,
    /// and still none of it is in the reading.
    @Test("a candidate holds an id and booleans, and nothing a message says, its recipients included")
    func acandidateHoldsNoContent() async throws {
        let json = #"{"id":"m1","labelIds":["SENT"],"internalDate":"1794506400000","snippet":"Dear Zzyzx Fictional Ensemble","payload":{"headers":[{"name":"To","value":"someone@zzyzxfictional.example"}]}}"#
        let client = SentFolderAddressee.whoTheSendWentTo(ClientAddresses(fields: ["someone@zzyzxfictional.example"]))
        let reading = await SentFolderMatch.read(number: 1_123, addressedTo: client,
                                                 within: nil, recorded: .none, from: FakeMailbox(ids: ["m1"], messages: ["m1": json]))

        #expect(reading.candidates.map(\.addressedAsTheSendWas) == [true],
                "the recipient was not read, so its absence below proves nothing")
        let printed = String(describing: reading)
        #expect(!printed.contains("Zzyzx"))
        #expect(!printed.contains("zzyzxfictional"))
        #expect(Mirror(reflecting: try #require(reading.candidates.first)).children.compactMap(\.label)
            == ["messageID", "hasLabelIds", "carriesSent", "carriesDraft", "acceptedAsSent",
                "recipientsRead", "addressedAsTheSendWas", "datedToAWholeSecond"])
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
