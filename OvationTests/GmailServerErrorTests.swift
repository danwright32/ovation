import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct GmailServerErrorTests {

    struct Answer: Sendable, CustomTestStringConvertible {
        let status: Int
        let body: String
        let said: String
        var testDescription: String { "HTTP \(status)" }

        static func google(_ status: Int, _ message: String, said: String) -> Answer {
            Answer(status: status, body: #"{"error": {"code": \#(status), "message": "\#(message)"}}"#, said: said)
        }
    }

    private nonisolated static let page = "<!DOCTYPE html><html><body><h1>Made up page</h1></body></html>"

    private nonisolated static let noVerdict: [Answer] = [
        .google(500, "Backend Error", said: "Gmail answered with a server error (HTTP 500: Backend Error)"),
        .google(503, "The service is currently unavailable.",
                said: "Gmail answered with a server error (HTTP 503: The service is currently unavailable)"),
        Answer(status: 502, body: page, said: "Gmail answered with a server error (HTTP 502)"),
        Answer(status: 408, body: page, said: "Gmail answered with an error (HTTP 408)"),
    ]

    private nonisolated static let refusals: [Answer] = [
        .google(403, "Daily user sending limit exceeded.", said: "Gmail refused it: Daily user sending limit exceeded."),
        Answer(status: 403, body: page, said: "Gmail refused it: HTTP 403."),
    ]

    private static func send(_ kind: ReviewedEmail.Kind, answering answer: Answer,
                             posting posted: SeenRequests) async throws -> ReviewedEmail {
        let settings = try ReviewedEmail.settingsFile()
        defer { try? FileManager.default.removeItem(at: settings.deletingLastPathComponent()) }
        let email = try await ReviewedEmail.open(kind, settings: settings) { request in
            posted.record(request)
            return (Data(answer.body.utf8), try SignatureFixtures.answer(answer.status, to: request))
        }
        await email.review.send()
        return email
    }

    private static func unsettled(_ kind: ReviewedEmail.Kind) -> String {
        switch kind {
        case .invoice: "it went. It will not be sent again until that is settled."
        case .reminder: "the reminder went. Look in Gmail's Sent folder before sending it again."
        case .copy: "the copy went. Look in Gmail's Sent folder before sending it again."
        case .correction: "the correction went. Look in Gmail's Sent folder, then say which on the invoice."
        }
    }

    private static func notSent(_ kind: ReviewedEmail.Kind) -> String {
        switch kind {
        case .invoice: "Nothing was sent, and this is still a draft."
        case .reminder, .copy: "Nothing was sent."
        case .correction: "Nothing was sent, and the correction is still waiting to be sent."
        }
    }

    private static func isLeftAsBegun(_ kind: ReviewedEmail.Kind, _ email: ReviewedEmail) throws -> Bool {
        let stored = try email.world.reread(email.invoice)
        switch kind {
        case .invoice:
            if case .attempting = stored.sentStatus { return true }
            return false
        case .reminder, .copy:
            return stored.everySentMessageRow.filter { $0.unconfirmedSince != nil }.map(\.kind)
                == [kind == .reminder ? .reminder : .copy]
        case .correction:
            if case .attempting = stored.correction?.sentStatus { return true }
            return false
        }
    }

    @Test("a send Gmail answered without saying no is left as begun, says it cannot tell, and offers no second Send",
          arguments: ReviewedEmail.Kind.allCases, noVerdict)
    func anErrorThatIsNoRefusalIsLeftAsBegun(kind: ReviewedEmail.Kind, answer: Answer) async throws {
        let posted = SeenRequests()
        let email = try await Self.send(kind, answering: answer, posting: posted)

        let expected = ReviewSendState.couldNotTell(
            "\(answer.said), so Ovation cannot tell whether \(Self.unsettled(kind))")
        #expect(email.review.state == expected)
        #expect(try Self.isLeftAsBegun(kind, email))

        email.review.tryAgain()

        #expect(email.review.state == expected, "Send was offered again")
        #expect(posted.all.count == 1)
    }

    @Test("an invoice or a correction Gmail answered with a server error is not posted twice however Send is reached",
          arguments: [ReviewedEmail.Kind.invoice, .correction])
    func aSecondSendIsRefused(kind: ReviewedEmail.Kind) async throws {
        let posted = SeenRequests()
        let email = try await Self.send(kind, answering: Self.noVerdict[0], posting: posted)

        await email.review.send()

        #expect(posted.all.count == 1)
        #expect(try Self.isLeftAsBegun(kind, email))
    }

    @Test("a send Gmail refused goes back to what it was, says only Gmail's own message, and can be tried again",
          arguments: ReviewedEmail.Kind.allCases, refusals)
    func aRefusalGoesBack(kind: ReviewedEmail.Kind, answer: Answer) async throws {
        let posted = SeenRequests()
        let email = try await Self.send(kind, answering: answer, posting: posted)

        #expect(email.review.state == .refused("\(answer.said) \(Self.notSent(kind))"))
        let stored = try email.world.reread(email.invoice)
        switch kind {
        case .invoice: #expect(stored.sentStatus == .notSent)
        case .reminder, .copy: #expect(stored.everySentMessageRow.allSatisfy { $0.isConfirmed })
        case .correction: #expect(stored.correction?.sentStatus == .notSent)
        }

        email.review.tryAgain()

        #expect(email.review.state == .ready)
        #expect(posted.all.count == 1)
    }

    @Test("the app hands mail to Gmail in one place, so every kind of send reads its answer the same way")
    func oneRouteToGmail() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Ovation")
        let handsOver = /try[?!]?\s+await\s+[\w.]+\.send\(/
        var files: [String] = []
        let walker = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let url as URL in walker where url.pathExtension == "swift" {
            let found = try String(contentsOf: url, encoding: .utf8).matches(of: handsOver)
            files += found.map { _ in url.lastPathComponent }
        }
        #expect(files == ["GmailAnswer.swift"])
    }
}
