import Foundation
import Testing

/// ovation#45. The two Gmail requests the derived Sent match makes, and how each kind
/// of failure is classed, against a fake network.
struct GmailRESTMailboxTests {

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [URLRequest] = []
        func add(_ request: URLRequest) { lock.withLock { requests.append(request) } }
        var all: [URLRequest] { lock.withLock { requests } }
    }

    private static func mailbox(status: Int = 200, body: String = "{}", recorder: Recorder = Recorder(),
                                token: @escaping @Sendable () async throws -> String = { "tok" })
        -> GmailRESTMailbox {
        GmailRESTMailbox(token: token, fetch: { request in
            recorder.add(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        })
    }

    private static func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    @Test("the search asks for message ids only, with the query and the bound, as the signed in user")
    func thesearchRequest() async throws {
        let recorder = Recorder()
        let page = try await Self.mailbox(body: #"{"messages":[{"id":"a","threadId":"t"},{"id":"b"}],"nextPageToken":"n"}"#,
                                          recorder: recorder)
            .search(#"{in:sent in:drafts} "Invoice 1123""#, maxResults: 10)

        #expect(page == SentFolderSearchPage(messageIDs: ["a", "b"], hasMore: true))
        let request = try #require(recorder.all.first)
        #expect(request.url?.host == "gmail.googleapis.com")
        #expect(request.url?.path == "/gmail/v1/users/me/messages")
        #expect(Self.query(request) == ["q": #"{in:sent in:drafts} "Invoice 1123""#, "maxResults": "10",
                                        "fields": "messages/id,nextPageToken"])
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    }

    @Test("a search that matched nothing is an empty page, not a failure")
    func anemptySearch() async throws {
        let page = try await Self.mailbox(body: "{}").search("q", maxResults: 10)

        #expect(page == SentFolderSearchPage(messageIDs: [], hasMore: false))
    }

    @Test("a search Gmail answers with no content, as the real mailbox does when nothing matches, is an empty page")
    func anemptySearchWithNoContent() async throws {
        let page = try await Self.mailbox(status: 204, body: "").search("q", maxResults: 10)

        #expect(page == SentFolderSearchPage(messageIDs: [], hasMore: false))
    }

    @Test("a message Gmail answers with no content is still an answered failure, because one asked for by its id is there")
    func amessageWithNoContentIsAFailure() async {
        await #expect(throws: GmailReadFailure.answered(status: 204)) {
            _ = try await Self.mailbox(status: 204, body: "").message("a")
        }
    }

    @Test("a message is asked for as metadata naming the five headers the match compares, restricted to them, its ids, its labels and its moment")
    func themessageRequest() async throws {
        let recorder = Recorder()
        _ = try await Self.mailbox(body: #"{"id":"a"}"#, recorder: recorder).message("a b")

        let request = try #require(recorder.all.first)
        #expect(request.url?.path == "/gmail/v1/users/me/messages/a b")
        let asked = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?
            .queryItems?.map { "\($0.name)=\($0.value ?? "")" }
        #expect(asked == ["format=metadata", "metadataHeaders=To", "metadataHeaders=Cc",
                          "metadataHeaders=Bcc", "metadataHeaders=Subject", "metadataHeaders=Message-ID",
                          "fields=id,threadId,labelIds,internalDate,payload/headers"])
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    }

    @Test("Gmail answering with an error is an answered failure carrying its status", arguments: [429, 500, 404])
    func anerrorStatusIsAnswered(status: Int) async {
        await #expect(throws: GmailReadFailure.answered(status: status)) {
            _ = try await Self.mailbox(status: status).search("q", maxResults: 10)
        }
    }

    @Test("Gmail refusing the grant is unreachable, because nothing can be read", arguments: [401, 403])
    func arefusedGrantIsUnreachable(status: Int) async {
        await #expect(throws: GmailReadFailure.unreachable) {
            _ = try await Self.mailbox(status: status).message("a")
        }
    }

    @Test("no access token is unreachable, and no request is made")
    func notokenIsUnreachable() async {
        let recorder = Recorder()
        struct NoToken: Error {}
        await #expect(throws: GmailReadFailure.unreachable) {
            _ = try await Self.mailbox(recorder: recorder, token: { throw NoToken() }).search("q", maxResults: 10)
        }
        #expect(recorder.all.isEmpty)
    }

    @Test("no network is unreachable")
    func nonetworkIsUnreachable() async {
        let mailbox = GmailRESTMailbox(token: { "tok" }, fetch: { _ in throw URLError(.notConnectedToInternet) })

        await #expect(throws: GmailReadFailure.unreachable) {
            _ = try await mailbox.search("q", maxResults: 10)
        }
    }

    @Test("a search answer that is not Gmail's shape is unreadable")
    func anunreadableSearch() async {
        await #expect(throws: GmailReadFailure.unreadable) {
            _ = try await Self.mailbox(body: "[]").search("q", maxResults: 10)
        }
    }
}
