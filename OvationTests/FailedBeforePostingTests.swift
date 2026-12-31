import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct FailedBeforePostingTests {

    struct Failure: Sendable, CustomTestStringConvertible {
        let named: String
        let error: any Error
        let said: String
        var testDescription: String { named }

        static func dropped(_ code: URLError.Code, _ words: String) -> Failure {
            Failure(named: words, error: URLError(code, userInfo: [NSLocalizedDescriptionKey: words]),
                    said: "Gmail could not be connected (\(words.dropLast())).")
        }
    }

    private nonisolated static let expired = "Gmail access has expired, so connect Gmail again."

    private nonisolated static let failures: [Failure] = [
        Failure(named: "expired", error: GmailAuthManager.AuthError.authExpired, said: expired),
        Failure(named: "not connected", error: GmailAuthManager.AuthError.notConnected,
                said: "Gmail could not be connected (Gmail isn't connected yet)."),
        Failure(named: "Google busy",
                error: GmailAuthManager.AuthError.refreshFailed(#"{"error": "temporarily_unavailable"}"#),
                said: "Gmail could not be connected (Google answered temporarily_unavailable)."),
        Failure(named: "a web page in place of an answer",
                error: GmailAuthManager.AuthError.refreshFailed("<!DOCTYPE html><html><body>Made up page</body></html>"),
                said: "Gmail could not be connected (Google's answer could not be read)."),
        Failure(named: "token not saved", error: GmailAuthManager.AuthError.tokenSaveFailed,
                said: "Gmail could not be connected (Couldn't save the Gmail credentials to disk. "
                    + "Check available storage and try again)."),
        .dropped(.networkConnectionLost, "The network connection was lost."),
        .dropped(.timedOut, "The request timed out."),
    ]

    private nonisolated static let eitherStep: [Failure] = [
        .dropped(.networkConnectionLost, "The network connection was lost."),
        .dropped(.timedOut, "The request timed out."),
        .dropped(.cancelled, "The request was canceled."),
    ]

    private static func notSent(_ kind: ReviewedEmail.Kind) -> String {
        switch kind {
        case .invoice: "Nothing was sent, and this is still a draft."
        case .reminder, .copy: "Nothing was sent."
        case .correction: "Nothing was sent, and the correction is still waiting to be sent."
        }
    }

    private struct Stored: Equatable {
        let status: SentStatus
        let correction: SentStatus?
        let messages: Set<UUID>
        let number: Int64?
        let waiting: Int

        @MainActor
        init(_ email: ReviewedEmail) throws {
            let context = ModelContext(email.world.container)
            let invoice = try email.world.reread(email.invoice)
            status = invoice.sentStatus
            correction = invoice.correction?.sentStatus
            messages = Set(invoice.everySentMessageRow.map(\.id))
            number = invoice.number
            waiting = try SendsWaitingOnGmail.everySendWaiting(in: context).count
        }
    }

    private static func open(_ kind: ReviewedEmail.Kind, connection: any GmailSignIn,
                             gmail: @escaping OvationGmail.Fetch) async throws -> (ReviewedEmail, URL) {
        let settings = try ReviewedEmail.settingsFile()
        return (try await ReviewedEmail.open(kind, settings: settings, connection: connection, gmail: gmail),
                settings.deletingLastPathComponent())
    }

    private static func accepting(_ posted: SeenRequests) -> OvationGmail.Fetch {
        { request in
            posted.record(request)
            return (Data(#"{"id":"m1","threadId":"t1"}"#.utf8), try SignatureFixtures.answer(200, to: request))
        }
    }

    @Test("a send that fails before the email is posted says nothing was sent, changes nothing and can be tried again",
          arguments: ReviewedEmail.Kind.allCases, failures)
    func aFailureBeforePostingSaysNothingWasSent(kind: ReviewedEmail.Kind, failure: Failure) async throws {
        let posted = SeenRequests()
        let connection = FakeConnection(connected: true, connectFails: false)
        connection.tokenThrows = failure.error
        let (email, folder) = try await Self.open(kind, connection: connection, gmail: Self.accepting(posted))
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try Stored(email)

        await email.review.send()

        #expect(email.review.state == .refused("\(failure.said) \(Self.notSent(kind))"))
        #expect(try Stored(email) == before)
        #expect(before.waiting == 0)
        #expect(posted.all.isEmpty)

        connection.tokenThrows = nil
        email.review.tryAgain()
        await email.review.send()

        guard case .sent = email.review.state else {
            Issue.record("the second try ended \(email.review.state)")
            return
        }
    }

    @Test("the same network error says nothing was sent before the post, and that Ovation cannot tell once it has begun",
          arguments: ReviewedEmail.Kind.allCases, eitherStep)
    func theStepDecidesTheAnswer(kind: ReviewedEmail.Kind, failure: Failure) async throws {
        let signingIn = FakeConnection(connected: true, connectFails: false)
        signingIn.tokenThrows = failure.error
        let posted = SeenRequests()
        let (stopped, folder) = try await Self.open(kind, connection: signingIn, gmail: Self.accepting(posted))
        defer { try? FileManager.default.removeItem(at: folder) }

        await stopped.review.send()

        #expect(stopped.review.state == .refused("\(failure.said) \(Self.notSent(kind))"))
        #expect(posted.all.isEmpty)
        #expect(try Stored(stopped).waiting == 0)

        let error = failure.error
        let (begun, other) = try await Self.open(
            kind, connection: FakeConnection(connected: true, connectFails: false)) { request in
                posted.record(request)
                throw error
            }
        defer { try? FileManager.default.removeItem(at: other) }

        await begun.review.send()

        guard case .couldNotTell(let sentence) = begun.review.state else {
            Issue.record("a send that may have gone ended \(begun.review.state)")
            return
        }
        #expect(sentence.hasPrefix("Gmail did not answer ("))
        #expect(!sentence.contains("Nothing was sent"))
        #expect(posted.all.count == 1)
        #expect(try Stored(begun).waiting == 1)
    }

    @Test("an invoice's number stays with its draft for the next review, whether access could not be fetched or Gmail refused",
          arguments: [GmailAuthManager.AuthError.authExpired, nil])
    func theNextReviewUsesTheSameNumber(accessFails: GmailAuthManager.AuthError?) async throws {
        let connection = FakeConnection(connected: true, connectFails: false)
        connection.tokenThrows = accessFails
        let settings = try ReviewedEmail.settingsFile()
        defer { try? FileManager.default.removeItem(at: settings.deletingLastPathComponent()) }
        let email = try await ReviewedEmail.open(.invoice, settings: settings, connection: connection,
                                                 takingANumber: true) { request in
            (Data(), try SignatureFixtures.answer(403, to: request))
        }
        let taken = try #require(email.review.numberTakenHere)

        await email.review.send()
        await email.reviewer.close(email.review)
        #expect(try Stored(email).status == .notSent)
        let next = try await email.reviewer.open(email.invoice.persistentModelID).get()

        #expect(next.number == taken)
        #expect(try Stored(email).number == taken)
    }

    @Test("a send canceled while Gmail's access is being fetched posts nothing and goes back to what it was",
          .timeLimit(.minutes(1)), arguments: ReviewedEmail.Kind.allCases)
    func canceledBeforePosting(kind: ReviewedEmail.Kind) async throws {
        let posted = SeenRequests()
        let connection = FakeConnection(connected: true, connectFails: false)
        let (reached, reaching) = AsyncStream.makeStream(of: Void.self)
        connection.beforeEachToken = {
            reaching.finish()
            try await Task.sleep(for: .seconds(3600))
        }
        let (email, folder) = try await Self.open(kind, connection: connection, gmail: Self.accepting(posted))
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try Stored(email)

        let sending = Task { await email.review.send() }
        for await _ in reached {}
        sending.cancel()
        await sending.value

        guard case .refused(let sentence) = email.review.state else {
            Issue.record("a send canceled before posting ended \(email.review.state)")
            return
        }
        #expect(sentence.hasPrefix("Gmail could not be connected ("))
        #expect(sentence.hasSuffix("). \(Self.notSent(kind))"))
        #expect(try Stored(email) == before)
        #expect(posted.all.isEmpty)
    }

    enum StopsAt: CaseIterable, CustomTestStringConvertible {
        case fetchingAccess, gmailRefusing
        var testDescription: String {
            self == .fetchingAccess ? "access could not be fetched" : "Gmail refused"
        }
        var said: String {
            switch self {
            case .fetchingAccess: FailedBeforePostingTests.expired
            case .gmailRefusing: "Gmail refused it: quota."
            }
        }
    }

    private static let diskFull = FailingSaves.DiskFull().localizedDescription

    private static func unrecorded(_ kind: ReviewedEmail.Kind, _ stop: StopsAt) async throws -> (ReviewedEmail, URL) {
        let connection = FakeConnection(connected: true, connectFails: false)
        let store = Store()
        let failEverySave: @Sendable () -> Void = {
            guard let container = store.container else { return }
            SaveStandIns.set({ _ in throw FailingSaves.DiskFull() }, for: container)
        }
        if stop == .fetchingAccess {
            connection.beforeEachToken = failEverySave
            connection.tokenThrows = GmailAuthManager.AuthError.authExpired
        }
        let (email, folder) = try await Self.open(kind, connection: connection) { request in
            failEverySave()
            return (Data(#"{"error": {"code": 403, "message": "quota"}}"#.utf8),
                    try SignatureFixtures.answer(403, to: request))
        }
        store.container = email.world.container
        await email.review.send()
        return (email, folder)
    }

    private final class Store: @unchecked Sendable {
        var container: ModelContainer?
    }

    @Test("a first send that stopped and could not be put back says nothing was sent, and offers Mark unsent as the way out",
          arguments: StopsAt.allCases)
    func aFirstSendNotRecordedAsUnsent(stop: StopsAt) async throws {
        let (email, folder) = try await Self.unrecorded(.invoice, stop)
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(email.review.state == .notSentNotRecorded(
            "\(stop.said) Nothing was sent. Ovation could not record that (\(Self.diskFull)), "
                + "so the invoice still says it may have gone out."))
        #expect(try Stored(email).waiting == 1)
        #expect(email.review.offersMarkUnsent)
        #expect(!email.review.state.holdsTheSheetOpen)

        let said = email.review.state
        email.review.tryAgain()
        #expect(email.review.state == said)

        SaveStandIns.set(nil, for: email.world.container)
        await email.review.markNotSent()

        #expect(email.review.state == .ready)
        #expect(try Stored(email).status == .notSent)
    }

    @Test("a correction that stopped and could not be put back says nothing was sent and where to answer, and offers no Mark unsent",
          arguments: StopsAt.allCases)
    func aCorrectionNotRecordedAsUnsent(stop: StopsAt) async throws {
        let (email, folder) = try await Self.unrecorded(.correction, stop)
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(email.review.state == .notSentNotRecorded(
            "\(stop.said) Nothing was sent, and the correction is still waiting to be sent. "
                + "Ovation could not record that (\(Self.diskFull)), so the invoice still says it may have gone out. "
                + "Answer It did not go out there."))
        #expect(try Stored(email).waiting == 1)
        #expect(!email.review.offersMarkUnsent)

        SaveStandIns.set(nil, for: email.world.container)
        #expect(await email.reviewer.correctionDidNotGoOut(email.invoice.persistentModelID) == nil)
        #expect(try Stored(email).correction == .notSent)
    }

    @Test("Mark unsent failing to save still says the email was not sent, and still offers Mark unsent")
    func markUnsentThatCannotBeSaved() async throws {
        let (email, folder) = try await Self.unrecorded(.invoice, .fetchingAccess)
        defer { try? FileManager.default.removeItem(at: folder) }

        await email.review.markNotSent()

        #expect(email.review.state == .notSentNotRecorded(
            "The invoice could not be changed, so it is still unsettled: \(Self.diskFull)"))
        #expect(email.review.offersMarkUnsent)
    }

    @Test("Mark unsent refused because the invoice was sent never leaves the sheet saying it was not")
    func markUnsentOfAnInvoiceSinceSent() async throws {
        let (email, folder) = try await Self.unrecorded(.invoice, .fetchingAccess)
        defer { try? FileManager.default.removeItem(at: folder) }
        SaveStandIns.set(nil, for: email.world.container)
        let context = ModelContext(email.world.container)
        try #require(try context.fetch(FetchDescriptor<Invoice>()).first)
            .recordSendState(.sent(route: .ovationSentIt, at: CorrectionWorld.now))
        try context.save()

        await email.review.markNotSent()

        #expect(email.review.state == .couldNotTell(SendSettleRefusal.invoiceWasSent.sentence))
    }

    @Test("an invoice removed while its send was stopping says nothing was sent, and never that the invoice still says otherwise")
    func removedWhileStopping() async throws {
        let connection = FakeConnection(connected: true, connectFails: false)
        let store = Store()
        connection.tokenThrows = GmailAuthManager.AuthError.authExpired
        connection.beforeEachToken = {
            let context = ModelContext(try #require(store.container))
            for invoice in try context.fetch(FetchDescriptor<Invoice>()) { context.delete(invoice) }
            try context.save()
        }
        let (email, folder) = try await Self.open(.invoice, connection: connection,
                                                  gmail: Self.accepting(SeenRequests()))
        defer { try? FileManager.default.removeItem(at: folder) }
        store.container = email.world.container

        await email.review.send()

        #expect(email.review.state == .refused("\(Self.expired) Nothing was sent."))
    }

    private final class StoredSignIn: GmailSignIn {
        let manager: GmailAuthManager
        let signingIn: @MainActor () throws -> Void
        private(set) var connects = 0

        init(_ manager: GmailAuthManager, signingIn: @escaping @MainActor () throws -> Void) {
            self.manager = manager
            self.signingIn = signingIn
        }

        var isConnected: Bool { manager.isConnected }
        func connectNow() async throws {
            connects += 1
            try signingIn()
        }
        var readsGmailJustBefore = false

        func validAccessToken() async throws -> String {
            if readsGmailJustBefore { _ = try? await manager.validAccessToken() }
            return try await manager.validAccessToken()
        }
        func signalAuthExpired() throws { try manager.signalAuthExpired() }
    }

    enum FindsItEnded: CaseIterable, CustomTestStringConvertible {
        case theSend, aReadJustBeforeIt
        var testDescription: String { self == .theSend ? "the send" : "a read of Gmail just before the send" }
        var said: String {
            switch self {
            case .theSend: FailedBeforePostingTests.expired
            case .aReadJustBeforeIt: "Gmail could not be connected (Gmail isn't connected yet)."
            }
        }
    }

    @Test("after Google ends the sign in, a send says nothing was sent whoever finds out first, and the next signs in again and sends",
          arguments: ReviewedEmail.Kind.allCases, FindsItEnded.allCases)
    func theNextSendSignsInAgain(kind: ReviewedEmail.Kind, finds: FindsItEnded) async throws {
        try await BackstageGrantTests.inFolder(client: BackstageGrantTests.usableClient()) { credentials in
            try BackstageGrantTests.saveToken(in: credentials, accessToken: nil, granted: OvationGmail.approvedScopes)
            let manager = try BackstageGrantTests.manager(
                in: credentials,
                reply: #"{"error": "invalid_grant", "error_description": "Token has been expired or revoked."}"#,
                status: 400)
            let gmail = StoredSignIn(manager) {
                try BackstageGrantTests.saveToken(in: credentials, accessToken: "fresh",
                                                  granted: OvationGmail.approvedScopes)
            }
            let posted = SeenRequests()
            let (email, folder) = try await Self.open(kind, connection: gmail, gmail: Self.accepting(posted))
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(gmail.isConnected)
            gmail.readsGmailJustBefore = finds == .aReadJustBeforeIt

            await email.review.send()

            #expect(email.review.state == .refused("\(finds.said) \(Self.notSent(kind))"))
            #expect(!gmail.isConnected)
            #expect(gmail.connects == 0)
            #expect(posted.all.isEmpty)

            email.review.tryAgain()
            await email.review.send()

            #expect(gmail.connects == 1)
            guard case .sent = email.review.state else {
                Issue.record("the send after signing in again ended \(email.review.state)")
                return
            }
            #expect(posted.all.first?.value(forHTTPHeaderField: "Authorization") == "Bearer fresh")
        }
    }

    enum GmailDoes: Sendable, CustomTestStringConvertible {
        case answers(Int)
        case drops

        var testDescription: String {
            switch self {
            case .answers(let status): "HTTP \(status)"
            case .drops: "a dropped connection"
            }
        }
    }

    @Test("Gmail's access is fetched once and before the post whatever Gmail then does, so failing to fetch it never follows a post",
          arguments: [.answers(200), .answers(400), .answers(401), .answers(403), .answers(408), .answers(429),
                      .answers(500), .answers(503), .drops] as [GmailDoes])
    func accessIsFetchedOnceBeforeThePost(gmail: GmailDoes) async throws {
        let posted = SeenRequests()
        let connection = FakeConnection(connected: true, connectFails: false)
        connection.beforeEachToken = { #expect(posted.all.isEmpty, "access was fetched after the post") }
        let route = try OvationGmail.sender(
            for: SendingSettings(fromName: "Ada Marsh", fromEmail: "ada@marsh.example", destination: .clients),
            signature: try SignatureFixtures.signature.message, connection: { connection },
            fetch: { request in
                posted.record(request)
                switch gmail {
                case .answers(let status):
                    return (Data(#"{"id":"m1","threadId":"t1"}"#.utf8), try SignatureFixtures.answer(status, to: request))
                case .drops: throw URLError(.networkConnectionLost)
                }
            }).get()
        let mail = try #require(OutgoingMail(to: ["booker@client.example"], subject: "Invoice 7", body: "Hello"))

        _ = await GmailAnswer.sending(mail, called: "it", through: route.sender)

        #expect(connection.tokensAskedFor == 1)
        #expect(posted.all.filter { $0.httpMethod == "POST" }.count == 1)
    }
}
