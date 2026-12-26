import BackstageGoogle
import Foundation
import Observation

enum SigningIn: Equatable, Sendable {
    case idle
    case waitingOnGoogle(since: Date)
    case looking(since: Date)
    case didNotFinish(why: String)

    enum Event: Equatable, Sendable {
        case pressed(at: Date)
        case signedIn(at: Date)
        case failed(why: String)
        case lookEnded
        case entryRaisedAfresh
    }

    func after(_ event: Event) -> SigningIn {
        switch (self, event) {
        case (.idle, .pressed(let moment)), (.didNotFinish, .pressed(let moment)):
            return .waitingOnGoogle(since: moment)
        case (.waitingOnGoogle, .signedIn(let moment)): return .looking(since: moment)
        case (.waitingOnGoogle, .failed(let why)): return .didNotFinish(why: why)
        case (.looking, .lookEnded), (.didNotFinish, .entryRaisedAfresh): return .idle
        default: return self
        }
    }

    static let waitingWords = "Waiting on Google in your browser"

    var sentence: String? {
        switch self {
        case .idle, .waitingOnGoogle: return nil
        case .looking:
            return "You are signed in to Gmail. Ovation is looking in the Sent folder for the email it lost touch with "
                + "while sending."
        case .didNotFinish(let why): return "Signing in to Gmail did not finish. \(why)"
        }
    }

    func waitWords(at moment: Date) -> String? {
        switch self {
        case .idle, .didNotFinish: return nil
        case .waitingOnGoogle(let since): return "\(Self.waitingWords), \(Self.seconds(since: since, at: moment))"
        case .looking(let since): return "Looking, \(Self.seconds(since: since, at: moment))"
        }
    }

    private static func seconds(since: Date, at moment: Date) -> String {
        "\(max(0, Int(moment.timeIntervalSince(since))))s"
    }

    static func reason(for error: any Error) -> String {
        guard let refused = error as? GmailAuthManager.AuthError else {
            return asASentence(error.localizedDescription)
        }
        switch refused {
        case .exchangeFailed(let answer), .refreshFailed(let answer):
            return asASentence(packageSentences.contains(answer) ? answer : refusal(in: answer) ?? unreadableAnswer)
        case .consentRefused(let code):
            return asASentence(isARefusalCode(code) ? refused.localizedDescription : unreadableAnswer)
        case .noClientConfig, .notConnected, .listenerUnreachable, .stateMismatch, .authExpired, .tokenSaveFailed,
             .alreadyConnecting, .noScopes, .grantUnreported, .scopesNotGranted, .clientConfigUnusable:
            return asASentence(refused.localizedDescription)
        }
    }

    private static let unreadableAnswer = "Google's answer could not be read."

    private static let packageSentences: Set = [
        "no code in redirect",
        "Timed out waiting for Google. Close any old browser tabs and try again.",
        "Google did not return a refresh token. Revoke prior access and retry.",
    ]

    private struct GoogleRefusal: Decodable {
        let error: String
        let error_description: String?
    }

    private static func refusal(in answer: String) -> String? {
        guard let refusal = try? JSONDecoder().decode(GoogleRefusal.self, from: Data(answer.utf8)),
              isARefusalCode(refusal.error) else { return nil }
        return refusal.error_description ?? "Google answered \(refusal.error)"
    }

    private static func isARefusalCode(_ words: String) -> Bool {
        words.wholeMatch(of: /[a-z_]{1,40}/) != nil
    }

    private static func asASentence(_ words: String) -> String {
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst() + "."
    }
}

@MainActor
@Observable
final class SignInToLook {
    typealias Connection = @MainActor () throws -> (any GmailSignIn)?

    static let notInThisBuild = "This build of Ovation does not reach Gmail."

    private(set) var state = SigningIn.idle
    var wait: String? { state.waitWords(at: now()) }
    private let connection: Connection
    private let now: () -> Date
    private let look: @MainActor () async -> Void

    init(connection: @escaping Connection, now: @escaping () -> Date, look: @escaping @MainActor () async -> Void) {
        self.connection = connection
        self.now = now
        self.look = look
    }

    func press() async {
        let pressed = state.after(.pressed(at: now()))
        guard pressed != state else { return }
        state = pressed
        do {
            guard let gmail = try connection() else {
                state = state.after(.failed(why: Self.notInThisBuild))
                return
            }
            if !gmail.isConnected { try await gmail.connectNow() }
        } catch {
            state = state.after(.failed(why: SigningIn.reason(for: error)))
            return
        }
        state = state.after(.signedIn(at: now()))
        await look()
        state = state.after(.lookEnded)
    }

    func entryWasRaisedAfresh() {
        state = state.after(.entryRaisedAfresh)
    }
}
