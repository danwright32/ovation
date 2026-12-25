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

    var sentence: String? {
        guard case .didNotFinish(let why) = self else { return nil }
        let reason = why.hasSuffix(".") ? String(why.dropLast()) : why
        return "Signing in to Gmail did not finish (\(reason)), so Ovation has not looked for the email."
    }
}

@MainActor
@Observable
final class SignInToLook {
    typealias Connection = @MainActor () throws -> (any GmailSignIn)?

    private(set) var state = SigningIn.idle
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
                state = state.after(.failed(why: "this build of Ovation does not reach Gmail"))
                return
            }
            if !gmail.isConnected { try await gmail.connectNow() }
        } catch {
            state = state.after(.failed(why: error.localizedDescription))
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
