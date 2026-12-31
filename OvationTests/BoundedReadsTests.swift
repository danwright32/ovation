import Foundation
import Network
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BoundedReadsTests {

    @Test("the session every read uses gives a whole request 30 seconds, however often a byte arrives, and keeps nothing")
    func theSessionIsBounded() {
        let configuration = BoundedReads.session.configuration
        #expect(configuration.timeoutIntervalForResource == 30)
        #expect(configuration.timeoutIntervalForRequest == 30)
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
    }

    @Test("a Gmail answer arriving a byte at a time is given up on at the limit, and reads as Gmail not reached")
    func aTricklingAnswerIsGivenUpOn() async throws {
        let server = try await TricklingServer.start(bytes: 60, every: .milliseconds(50))
        defer { server.stop() }
        let session = BoundedReads.session(wholeRequestLimit: 0.5)
        let mailbox = GmailRESTMailbox(token: { "a token" }, fetch: { _ in try await session.data(from: server.address) })

        await #expect(throws: GmailReadFailure.unreachable) { try await mailbox.message("m1") }
        #expect(server.connections == 1, "the read never reached the server, so it proves nothing about a trickle")
    }

    @Test("no app source makes or borrows a network session but the one bounded session")
    func everyReadUsesTheOneSession() throws {
        let sources = try FieldWriterScan.appSources()
        #expect(sources.count > 100, "the scan read \(sources.count) files, so it proves nothing")
        #expect(sources.filter { $0.text.contains("URLSession.shared") }.map(\.name) == [])
        let making = sources.flatMap { source in
            source.text.matches(of: /URLSession\s*(\(|\.init)/).map { _ in source.name }
        }
        #expect(making == ["Mail/SentFolderMatch.swift"])
        let other = sources.filter { $0.text.contains(/NSURLConnection|CFReadStreamCreateForHTTP|NWConnection|contentsOf:\s*URL\(string/) }
        #expect(other.map(\.name) == [])
    }
}

private final class TricklingServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "trickling server")
    private let lock = NSLock()
    private var accepted: [NWConnection] = []
    let address: URL

    var connections: Int { lock.withLock { accepted.count } }

    private init(_ listener: NWListener, address: URL) {
        self.listener = listener
        self.address = address
    }

    static func start(bytes: Int, every gap: DispatchTimeInterval) async throws -> TricklingServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let (states, state) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { state.yield($0) }
        let (arrivals, arrival) = AsyncStream.makeStream(of: NWConnection.self)
        listener.newConnectionHandler = { arrival.yield($0) }
        listener.start(queue: DispatchQueue(label: "trickling listener"))
        for await now in states {
            if case .ready = now { break }
            if case .failed(let error) = now { throw error }
        }
        let port = try #require(listener.port?.rawValue)
        let server = TricklingServer(listener, address: try #require(URL(string: "http://127.0.0.1:\(port)/")))
        Task { for await connection in arrivals { server.answer(connection, bytes: bytes, every: gap) } }
        return server
    }

    private func answer(_ connection: NWConnection, bytes: Int, every gap: DispatchTimeInterval) {
        lock.withLock { accepted.append(connection) }
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] _, _, _, _ in
            let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(bytes)\r\n\r\n"
            connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
            trickle(bytes, to: connection, every: gap)
        }
    }

    private func trickle(_ left: Int, to connection: NWConnection, every gap: DispatchTimeInterval) {
        guard left > 0 else { return }
        queue.asyncAfter(deadline: .now() + gap) { [self] in
            connection.send(content: Data(" ".utf8), completion: .contentProcessed { error in
                if error == nil { self.trickle(left - 1, to: connection, every: gap) }
            })
        }
    }

    func stop() {
        listener.cancel()
        lock.withLock { accepted.forEach { $0.cancel() } }
    }
}
