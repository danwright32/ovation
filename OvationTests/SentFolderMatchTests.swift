import Foundation
import Testing

struct SentFolderMatchTests {

    private static let begun = Date(timeIntervalSince1970: 1_794_506_400)
    private static let inWindow = begun.addingTimeInterval(20)
    private static let client = ["booker@client.example", "accounts@client.example"]
    private static let toBoth = [(name: "To", value: "booker@client.example, accounts@client.example")]

    private static func mail(_ kind: SentMatchKind = .firstSend,
                             _ subject: SentMailToFind.Subject = .naming(shootsKept: ["Spring Gala"]),
                             send: UUID = UUID(), to recipients: [String] = client, begunAt: Date = begun,
                             into thread: String? = nil, messageIDs: Set<String> = [], unidentified: Bool = false,
                             recorded: [String] = []) -> SentMailToFind {
        SentMailToFind(kind: kind, send: send, number: 1_123, subject: subject,
                       recipients: ClientAddresses(fields: recipients).own, begunAt: begunAt, threadAskedFor: thread,
                       messageIDsRecorded: messageIDs, unidentifiedNearby: unidentified,
                       recordedGmailIDs: RecordedGmailIDs(recorded))
    }

    private static func message(_ id: String = "m1", labels: [String]? = ["SENT"], at moment: Date? = inWindow,
                                subject: String? = "Invoice 1123, Spring Gala",
                                headers: [(name: String, value: String)]? = toBoth,
                                more: [String: Any] = [:]) -> String {
        var fields: [String: Any] = ["id": id, "threadId": "thread-own"]
        fields["labelIds"] = labels
        fields["internalDate"] = moment.map { String(Int64(($0.timeIntervalSince1970 * 1_000).rounded())) }
        if let headers {
            let all = headers + (subject.map { [(name: "Subject", value: $0)] } ?? [])
                + [(name: "Message-ID", value: "<\(id)@messages.example>")]
            fields["payload"] = ["headers": all.map { ["name": $0.name, "value": $0.value] }]
        }
        fields.merge(more) { $1 }
        return (try? JSONSerialization.data(withJSONObject: fields)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static func verdict(_ messages: [String: String]) async -> SentMailVerdict { await verdict(mail(), messages) }

    private static func verdict(_ mail: SentMailToFind, _ messages: [String: String]) async -> SentMailVerdict {
        await verdict(mail, in: FakeMailbox(ids: messages.keys.sorted(), messages: messages))
    }

    private static func verdict(_ mail: SentMailToFind = mail(), in mailbox: any GmailMailboxReading) async -> SentMailVerdict {
        SentFolderMatch.verdicts(for: [(mail, await SentFolderMatch.read(mail, from: mailbox))])[0]
    }

    @Test("the send's own message is found with its thread, its Message-ID, its subject and Gmail's own id and moment")
    func theSendIsFoundWhole() async {
        let mail = Self.mail()

        #expect(await Self.verdict(mail, ["m1": Self.message(labels: ["SENT", "INBOX"])]) == .found(
            SentMailFound(gmailMessageID: "m1", at: Self.inWindow, threadID: "thread-own",
                          messageID: "<m1@messages.example>", subject: "Invoice 1123, Spring Gala",
                          recipients: Set(Self.client)),
            weighedAgainst: [mail.send]))
    }

    @Test("every kind is searched for by the same words: the Sent folder, the PDF's own name and the time around the send",
          arguments: SentMatchKind.allCases)
    func everyKindIsSearchedForTheSameWay(kind: SentMatchKind) async {
        let mailbox = FakeMailbox(ids: [], messages: [:])

        _ = await SentFolderMatch.read(Self.mail(kind, .asSent("Anything")), from: mailbox)

        #expect(await mailbox.queries
            == [#"in:sent filename:"Invoice 1123.pdf" after:1794505800 before:1794507600"#])
    }

    @Test("a subject recorded as it went is matched exactly", arguments: [
        ("Corrected invoice 1123, Spring Gala", true), ("Corrected invoice 1123", false),
        ("corrected invoice 1123, Spring Gala", false), ("Fwd: Corrected invoice 1123, Spring Gala", false),
        ("Invoice 1123, Spring Gala", false),
    ])
    func aRecordedSubjectIsMatchedExactly(subject: String, isIt: Bool) async {
        let verdict = await Self.verdict(Self.mail(.correction, .asSent("Corrected invoice 1123, Spring Gala")),
                                         ["m1": Self.message(subject: subject)])

        #expect((verdict != .notInSent) == isIt)
    }

    @Test("a first send's subject names every shoot kept with it, in whichever order", arguments: [
        ("Invoice 1123, Spring Gala and Matinee", true), ("Invoice 1123, Matinee and Spring Gala", true),
        ("Invoice 1123, Matinee", false), ("Invoice 1123, Matinee and Spring Gala and Encore", false),
        ("Invoice 1123", false), ("Invoice 11234, Spring Gala and Matinee", false),
        ("Invoice 1123, as promised", false),
    ])
    func aFirstSendNamesItsShoots(subject: String, isIt: Bool) async {
        let verdict = await Self.verdict(Self.mail(subject: .naming(shootsKept: ["Spring Gala", "Matinee"])),
                                         ["m1": Self.message(subject: subject)])

        #expect((verdict != .notInSent) == isIt)
    }

    private static func mail(subject: SentMailToFind.Subject) -> SentMailToFind { mail(.firstSend, subject) }

    enum Judged: Sendable { case found, cannotTell, notInSent }

    @Test("a first send whose shoots were not kept is found only under the shoots the invoice names now, and another first send's subject for the number leaves it unsettled, never not sent",
          arguments: [
            ("Invoice 1123, Spring Gala", Judged.found), ("Invoice 1123, as promised", .cannotTell),
            ("Invoice 1123", .cannotTell), ("About invoice 1123", .notInSent), ("Re: Invoice 1123, Spring Gala", .notInSent),
          ])
    func aSendWithNothingKeptIsNeverGuessed(subject: String, judged: Judged) async {
        let verdict = await Self.verdict(Self.mail(subject: .notKept(shootsNow: ["Spring Gala"])),
                                         ["m1": Self.message(subject: subject)])

        switch judged {
        case .found: guard case .found = verdict else { Issue.record("\(verdict)"); return }
        case .cannotTell: #expect(verdict == .cannotTell(.subjectNotKept))
        case .notInSent: #expect(verdict == .notInSent)
        }
    }

    @Test("a message went to the same people where its To, Cc and Bcc name exactly those the send named, however cased or named",
          arguments: [
            ([(name: "To", value: "Booker <BOOKER@Client.Example>, \"Hill, Cedar\" <accounts@client.example>")], true),
            ([(name: "to", value: "booker@client.example"), (name: "BCC", value: "accounts@client.example")], true),
            ([(name: "To", value: "booker@client.example"), (name: "Cc", value: "accounts@client.example")], true),
            ([(name: "To", value: "booker@client.example")], false),
            ([(name: "To", value: "booker@client.example"), (name: "Reply-To", value: "accounts@client.example")], false),
            ([(name: "To", value: "booker@client.example, accounts@client.example, dan.own@icloud.example")], false),
            ([(name: "To", value: "dan.own@icloud.example")], false),
          ])
    func itWentToExactlyTheSamePeople(headers: [(name: String, value: String)], same: Bool) async {
        #expect((await Self.verdict(["m1": Self.message(headers: headers)]) != .notInSent) == same)
    }

    @Test("a send that named nobody matches no message")
    func aSendToNobodyMatchesNothing() async {
        #expect(await Self.verdict(Self.mail(to: ["", " "]), ["m1": Self.message()]) == .notInSent)
    }

    @Test("the ten minutes open with the whole second a send began in, and close ten minutes after it began, for every kind",
          arguments: SentMatchKind.allCases, [(-1, false), (0, true), (600_750, true), (600_751, false)])
    func theTenMinutesOpenOnTheWholeSecond(kind: SentMatchKind, edge: (milliseconds: Int, isInside: Bool)) async {
        let mail = Self.mail(kind, .asSent("A subject"), begunAt: Self.begun.addingTimeInterval(0.75))
        let moment = Self.begun.addingTimeInterval(Double(edge.milliseconds) / 1_000)

        let verdict = await Self.verdict(mail, ["m1": Self.message(at: moment, subject: "A subject")])

        #expect((verdict != .notInSent) == edge.isInside)
    }

    @Test("a send that asked for a thread is found only in it, and one that asked for none is found in any")
    func theThreadAskedForIsHeldTo() async {
        let messages = ["m1": Self.message()]

        #expect(await Self.verdict(Self.mail(into: "thread-other"), messages) == .notInSent)
        #expect(await Self.verdict(Self.mail(into: "thread-own"), messages) != .notInSent)
        #expect(await Self.verdict(Self.mail(), messages) != .notInSent)
    }

    @Test("a message a row already holds, by Gmail's id or by its Message-ID, is that row's")
    func aRecordedMessageIsNotFoundAgain() async {
        let messages = ["m1": Self.message()]

        #expect(await Self.verdict(Self.mail(recorded: ["m1"]), messages) == .notInSent)
        #expect(await Self.verdict(Self.mail(messageIDs: ["<m1@messages.example>"]), messages) == .notInSent)
    }

    @Test("a message sent near then that no id tells apart leaves the send unsettled, and Gmail is not asked")
    func anUnidentifiedMessageNearbyIsADoubt() async {
        let mailbox = FakeMailbox(ids: ["m1"], messages: ["m1": Self.message()])

        #expect(await Self.verdict(Self.mail(unidentified: true), in: mailbox) == .cannotTell(.unidentifiedNearby))
        #expect(await mailbox.queries.isEmpty)
    }

    @Test("a draft is not the send, and neither is a message carrying both labels", arguments: [["DRAFT"], ["SENT", "DRAFT"]])
    func aDraftIsNotTheSend(labels: [String]) async {
        #expect(await Self.verdict(["d1": Self.message("d1", labels: labels)]) == .notInSent)
        #expect(await Self.verdict(["d1": Self.message("d1", labels: labels, headers: nil)]) == .notInSent)
    }

    enum Unread: CaseIterable, Sendable {
        case labels, moment, payload, recipients, addresses

        var message: String {
            switch self {
            case .labels: SentFolderMatchTests.message("m2", labels: nil)
            case .moment: SentFolderMatchTests.message("m2", at: nil)
            case .payload: SentFolderMatchTests.message("m2", headers: nil)
            case .recipients: SentFolderMatchTests.message("m2", headers: [])
            case .addresses: SentFolderMatchTests.message("m2", headers: [("To", "undisclosed-recipients:;")])
            }
        }

        var doubt: SentMailDoubt {
            switch self {
            case .labels: .noLabels
            case .moment: .noMoment
            case .payload, .recipients, .addresses: .noRecipient
            }
        }
    }

    @Test("a message missing what the rule reads leaves the send unsettled, by name, even beside the send's own message",
          arguments: Unread.allCases, [false, true])
    func aMessageThatCannotBeJudgedIsADoubt(unread: Unread, besideTheSend: Bool) async {
        let messages = ["m2": unread.message].merging(besideTheSend ? ["m1": Self.message()] : [:]) { $1 }

        #expect(await Self.verdict(messages) == .cannotTell(unread.doubt))
    }

    @Test("no message at all is not in the Sent folder")
    func nothingFound() async {
        #expect(await Self.verdict([:]) == .notInSent)
    }

    @Test("two messages that could each be the send settle nothing")
    func twoThatCouldBeIt() async {
        #expect(await Self.verdict(["m1": Self.message(), "m2": Self.message("m2")]) == .cannotTell(.severalCouldBeIt))
    }

    @Test("one message two sends could each be is neither's, and two between them settle both")
    func oneMessageForTwoSends() async throws {
        let first = Self.mail()
        let second = Self.mail(begunAt: Self.begun.addingTimeInterval(60))
        let shared = try #require(try SentFolderMatch.sent("m1", in: Data(Self.message(at: Self.begun.addingTimeInterval(90)).utf8)).get())
        let early = try #require(try SentFolderMatch.sent("m2", in: Data(Self.message("m2").utf8)).get())

        #expect(SentFolderMatch.verdicts(for: [(first, .matches([shared])), (second, .matches([shared]))])
            == [.cannotTell(.couldBeAnotherSend), .cannotTell(.couldBeAnotherSend)])
        #expect(SentFolderMatch.verdicts(for: [(first, .matches([early, shared])), (second, .matches([shared]))])
            == [.found(early, weighedAgainst: [first.send]), .found(shared, weighedAgainst: [first.send, second.send])])
    }

    @Test("more messages than one look reads leave the send unsettled, and none is read")
    func moreThanOneLookReads() async {
        let mailbox = FakeMailbox(ids: ["m1"], hasMore: true, messages: ["m1": Self.message()])

        #expect(await Self.verdict(in: mailbox) == .cannotTell(.moreThanOneLookReads))
        #expect(await mailbox.maxResultsAsked == [SentFolderMatch.candidatesRead])
        #expect(await mailbox.messagesRead.isEmpty)
    }

    @Test("a Gmail that answered with an error, or could not be read, is never an answer about the send", arguments: [
        (GmailReadFailure.answered(status: 500), SentMailVerdict.gmailCouldNotBeRead(status: 500)),
        (.unreadable, .gmailCouldNotBeRead(status: nil)), (.unreachable, .mailboxUnreachable),
    ])
    func aFailureIsNotAnAnswer(failure: GmailReadFailure, verdict: SentMailVerdict) async {
        #expect(await Self.verdict(in: FakeMailbox(ids: [], messages: [:], searchFailure: failure)) == verdict)
        #expect(await Self.verdict(in: FakeMailbox(ids: ["m1"], messages: [:], messageFailure: failure)) == verdict)
    }

    @Test("a failure that is not one of Gmail's, and a message that is not readable, are never an answer either")
    func anUnclassedFailureIsNotAnAnswer() async {
        struct Unclassed: Error {}
        struct ThrowingMailbox: GmailMailboxReading {
            func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage { throw Unclassed() }
            func message(_ id: String) async throws -> Data { throw Unclassed() }
        }

        #expect(await Self.verdict(in: ThrowingMailbox()) == .gmailCouldNotBeRead(status: nil))
        #expect(await Self.verdict(["m1": "not json"]) == .gmailCouldNotBeRead(status: nil))
    }

    @Test("what is kept of a message found is what the rule reads, and nothing else it says")
    func onlyWhatTheRuleReadsIsKept() async {
        let verdict = await Self.verdict(["m1": Self.message(more: ["snippet": "Dear Zzyzx Fictional Ensemble"])])

        guard case .found = verdict else { Issue.record("\(verdict)"); return }
        #expect(!String(describing: verdict).contains("Zzyzx"))
    }
}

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

extension SentMailToFind {
    func asGmailHoldsIt(_ id: String = "m1", at moment: Date, thread: String? = nil,
                        messageID: String? = nil) -> SentMailFound {
        let said: String
        switch subject {
        case .asSent(let subject): said = subject
        case .naming(let shoots), .notKept(let shoots): said = SentSubject.invoice(number, shoots: shoots)
        }
        return SentMailFound(gmailMessageID: id, at: moment, threadID: thread, messageID: messageID, subject: said,
                             recipients: recipients)
    }
}
