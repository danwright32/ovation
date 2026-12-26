import Foundation
import Testing
@testable import Ovation

@MainActor
final class SignInStage: GmailSignIn {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    lazy var moment = start
    var whenTheLookEnds: () -> Void = {}
    private(set) var isConnected = false
    private(set) var pagesOpened = 0
    private(set) var looks = 0
    private var google: CheckedContinuation<Void, any Error>?
    private var folder: CheckedContinuation<Void, Never>?

    private(set) lazy var signIn = SignInToLook(connection: { [self] in self }, now: { [self] in moment }) { [self] in
        looks += 1
        await withCheckedContinuation { folder = $0 }
        whenTheLookEnds()
    }

    func connectNow() async throws {
        pagesOpened += 1
        try await withCheckedThrowingContinuation { google = $0 }
        isConnected = true
    }

    func validAccessToken() async throws -> String { "token" }
    func signalAuthExpired() throws { isConnected = false }

    private func until(_ done: () -> Bool) async {
        for _ in 0..<1_000 {
            if done() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("the sign in never got as far as this step waits for")
    }

    func googleIsOpen() async { await until { google != nil } }

    func press() async {
        Task { await signIn.press() }
        await googleIsOpen()
    }

    func signsIn() async {
        google?.resume()
        google = nil
        await until { folder != nil }
    }

    func fails(_ error: any Error) async {
        google?.resume(throwing: error)
        google = nil
        await until { if case .didNotFinish = signIn.state { true } else { false } }
    }

    func lookEnds() async {
        folder?.resume()
        folder = nil
        await until { signIn.state == .idle }
    }

    func leave() async {
        if google != nil { await fails(CancellationError()) }
        if folder != nil { await lookEnds() }
    }
}
