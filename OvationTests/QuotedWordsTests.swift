import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct QuotedWordsTests {
    private nonisolated static let page = "<!DOCTYPE html><html><body>" + String(repeating: "Made up words. ", count: 400)
        + "</body></html>"
    private nonisolated static let long = String(repeating: "Made up words ", count: 400)
    private nonisolated static let unread = "Google's answer could not be read"

    private static func connection(connected: Bool, token: (any Error)? = nil,
                                   connecting: (any Error)? = nil) -> FakeConnection {
        let connection = FakeConnection(connected: connected, connectFails: false)
        connection.tokenThrows = token
        connection.connectThrows = connecting
        return connection
    }

    @Test("a web page Google sent in place of a refreshed sign in is not quoted by any kind of send",
          arguments: ReviewedEmail.Kind.allCases)
    func aPageIsNotQuotedByASend(kind: ReviewedEmail.Kind) async throws {
        let settings = try ReviewedEmail.settingsFile()
        defer { try? FileManager.default.removeItem(at: settings.deletingLastPathComponent()) }
        let connection = Self.connection(connected: true, token: GmailAuthManager.AuthError.refreshFailed(Self.page))
        let email = try await ReviewedEmail.open(kind, settings: settings, connection: connection) { _ in
            throw URLError(.badURL)
        }

        await email.review.send()

        guard case .couldNotTell(let sentence) = email.review.state else {
            Issue.record("got \(email.review.state)")
            return
        }
        #expect(sentence.hasPrefix("Gmail did not answer (\(Self.unread)), so Ovation cannot tell whether "))
    }

    @Test("a web page Google sent in place of a sign in is not quoted when Gmail could not be connected")
    func aPageIsNotQuotedByAConnect() async throws {
        let connection = Self.connection(connected: false,
                                         connecting: GmailAuthManager.AuthError.exchangeFailed(Self.page))
        let settings = SendingSettings(fromName: "Ada Marsh", fromEmail: "ada@marsh.example", destination: .clients)
        let route = try OvationGmail.sender(for: settings, signature: try SignatureFixtures.signature.message,
                                            connection: { connection }).get()

        #expect(await route.ready()?.sentence
            == "Gmail could not be connected (\(Self.unread)), so nothing was sent.")
    }

    @Test("a web page Google sent in place of a sign in is not written to the log when the signature did not load",
          arguments: [true, false])
    func aPageIsNotLogged(connected: Bool) async throws {
        let connection = Self.connection(connected: connected,
                                         token: GmailAuthManager.AuthError.refreshFailed(Self.page),
                                         connecting: GmailAuthManager.AuthError.exchangeFailed(Self.page))
        let result = await OvationGmail.signature(mayAskToSignIn: true, connection: { connection },
                                                  gmail: { _ in throw URLError(.badURL) },
                                                  pictures: { _ in throw URLError(.badURL) })
        guard case .failure(let why) = result else {
            Issue.record("a signature loaded")
            return
        }
        #expect(why.reason == "Gmail could not be connected (\(Self.unread)).")
    }

    @Test("Google's words for refusing a sign in are cut to 300 characters, and the cut shows")
    func aLongRefusalIsCut() {
        let answer = #"{"error": "invalid_client", "error_description": "\#(Self.long)"}"#
        let said = SigningIn.reason(for: GmailAuthManager.AuthError.exchangeFailed(answer))
        #expect(said == Self.long.prefix(300) + "\u{2026}.")
    }

    @Test("a signature read refused with no words from Gmail gives the status once and no empty brackets",
          arguments: [(500, "", "Gmail refused the read (500)."),
                      (403, #""errors": [{"reason": "insufficientPermissions"}]"#,
                       "This Gmail sign in may not read the signature.")])
    func aSilentRefusalSaysTheStatusOnce(status: Int, details: String, said: String) async throws {
        let result = await OvationGmail.signature(
            mayAskToSignIn: false,
            connection: { FakeConnection(connected: true, connectFails: false) },
            gmail: { (Data("{\"error\": {\(details)}}".utf8), try SignatureFixtures.answer(status, to: $0)) },
            pictures: { _ in throw URLError(.badURL) })
        guard case .failure(let why) = result else {
            Issue.record("a signature loaded")
            return
        }
        #expect(why.reason == said)
    }
}
