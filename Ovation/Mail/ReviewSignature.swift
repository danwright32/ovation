// ovation#1012, PRD 52i to 52k. The signature the Gmail account keeps, as one value
// that the review sheet draws and the send carries.
//
// ONE VALUE FOR BOTH, so what Dan approves is what the client gets: `message` goes
// into the mail untouched, and `drawn` is that same HTML read for the sheet.
//
// EVERYTHING REMOTE IS FETCHED WHILE IT LOADS. A signature's pictures live at
// addresses in its HTML, so the load asks for each one, once, before the value
// exists. A value that exists holds every picture it names, and drawing it asks
// the network for nothing.
//
// A SIGNATURE MISSING ANYTHING IS NO SIGNATURE. A picture that did not arrive
// fails the whole load, because a signature drawn without its mark would be
// approved as something the client does not get.
import BackstageGoogle
import CoreGraphics
import Foundation
import ImageIO
import os

struct ReviewSignature: Equatable, Sendable {
    let message: MessageSignature
    let drawn: SignatureMarkup
    /// Every picture `drawn` names, by the address the HTML gives it.
    let pictures: [String: SignaturePicture]

    /// Nil where there is nothing to draw, or a picture the signature names is not
    /// among `pictures`: a signature is whole or it is not one.
    init?(message: MessageSignature, pictures: [String: SignaturePicture]) {
        guard let html = message.html else { return nil }
        let drawn = SignatureMarkup(html: html)
        guard !drawn.blocks.isEmpty, drawn.pictureSources.allSatisfy({ pictures[$0] != nil }) else { return nil }
        self.message = message
        self.drawn = drawn
        self.pictures = pictures
    }

    init?(html: String, pictures: [String: SignaturePicture] = [:]) {
        guard let message = try? GmailSignature.messageSignature(fromHTML: html) else { return nil }
        self.init(message: message, pictures: pictures)
    }
}

/// One picture of a signature, decoded when it arrived.
struct SignaturePicture: Equatable, @unchecked Sendable {
    let bytes: Data
    // Never changed once decoded, which is what lets it cross between tasks.
    let image: CGImage

    /// Nil where the bytes are not a picture.
    init?(bytes: Data) {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.bytes = bytes
        self.image = image
    }

    static func == (one: SignaturePicture, other: SignaturePicture) -> Bool { one.bytes == other.bytes }
}

/// Why there is no signature to show or send. One case per cause.
enum SignatureUnavailable: Error, Equatable {
    case thisBuildDoesNotReachGmail
    case couldNotSetUp(String)
    /// Nobody is signed in, and this load may not open a browser to ask.
    case notSignedIn
    case couldNotSignIn(String)
    case gmail(GmailSignatureError)
    case pictureDidNotLoad(source: String, why: String)
    /// A picture was being fetched when the load was stopped, as it is when its sheet closes.
    case pictureStopped(source: String)

    /// The load was stopped while it signed in or asked for access, as it is when its sheet closes.
    case signInStopped

    /// False for a read that was stopped, which is not a fault: nothing went wrong.
    var isLoggedAsFault: Bool {
        switch self {
        case .gmail(.canceled), .pictureStopped, .signInStopped: return false
        default: return true
        }
    }

    var reason: String {
        switch self {
        case .thisBuildDoesNotReachGmail: return "This build of Ovation does not reach Gmail."
        case .couldNotSetUp(let detail): return "Gmail could not be set up (\(detail))."
        case .notSignedIn: return "Nobody is signed in to Gmail."
        case .couldNotSignIn(let detail): return "Gmail could not be connected (\(detail.quotedWords))."
        case .pictureDidNotLoad(_, let why): return "A picture in the signature did not load (\(why))."
        case .pictureStopped: return "A picture in the signature was stopped before it arrived."
        case .signInStopped: return "The load was stopped while Ovation signed in to Gmail."
        case .gmail(let failure):
            switch failure {
            case .noAnswer(let detail): return "Gmail gave no answer (\(detail))."
            case .canceled: return "The read was stopped before Gmail answered."
            case .authExpired: return "Gmail access expired or was revoked."
            case .grantCannotRead(let detail):
                return "This Gmail sign in may not read the signature" + (detail.map { " (\($0.quotedWords))" } ?? "") + "."
            case .refused(let status, let detail):
                return "Gmail refused the read (\(status)" + (detail.map { ": \($0.quotedWords)" } ?? "") + ")."
            case .unreadable(let reason): return "Gmail's answer could not be read (\(reason))."
            case .noPrimaryAddress: return "Gmail named no address to read a signature for."
            case .noSignature: return "No signature is set up in Gmail."
            case .damaged(let octalEscape):
                return "The signature in Gmail is damaged (it holds \(octalEscape) where a character should be). "
                    + "Write it again in Gmail's settings, then try again."
            }
        }
    }
}

/// Reads the signature for one review. `mayAskToSignIn` is true only where Dan
/// pressed something, since signing in opens a browser.
typealias SignatureLoad = @MainActor (_ mayAskToSignIn: Bool) async -> Result<ReviewSignature, SignatureUnavailable>

/// Returns a second later, and throws when its task is stopped. A review counts
/// how long its signature has been asked for by these, and a test hands it one
/// that waits for nothing.
typealias SignatureTick = @MainActor () async throws -> Void

extension OvationGmail {

    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The signature Gmail holds for the address Ovation sends from, with its pictures.
    ///
    /// - Parameters:
    ///   - gmail: how the signature is asked of Gmail, or nil for the package's own
    ///     bounded session.
    ///   - pictures: how a picture's address is fetched. It is handed only the
    ///     address: the Gmail token never goes to wherever a picture lives.
    @MainActor
    static func signature(mayAskToSignIn: Bool,
                          connection make: @MainActor () throws -> (any GmailSignIn)?,
                          gmail: Fetch? = nil,
                          pictures: @escaping Fetch = { try await SignaturePictures.session.data(for: $0) })
        async -> Result<ReviewSignature, SignatureUnavailable> {
        let result = await read(mayAskToSignIn: mayAskToSignIn, connection: make, gmail: gmail, pictures: pictures)
        if case .failure(let unavailable) = result, unavailable.isLoggedAsFault {
            signatureLog.error("The Gmail signature did not load: \(unavailable.reason, privacy: .public)")
        }
        return result
    }

    private static let signatureLog = Logger(subsystem: "com.danwright.ovation", category: "signature")

    /// A request stopped because its task was canceled, in either shape a stopped request takes.
    nonisolated static func wasStopped(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    @MainActor
    private static func read(mayAskToSignIn: Bool,
                             connection make: @MainActor () throws -> (any GmailSignIn)?,
                             gmail: Fetch?, pictures: @escaping Fetch)
        async -> Result<ReviewSignature, SignatureUnavailable> {
        let signIn: any GmailSignIn
        do {
            guard let made = try make() else { return .failure(.thisBuildDoesNotReachGmail) }
            signIn = made
        } catch {
            return .failure(.couldNotSetUp(error.localizedDescription))
        }
        if !signIn.isConnected {
            guard mayAskToSignIn else { return .failure(.notSignedIn) }
            do { try await signIn.connectNow() } catch {
                return .failure(wasStopped(error) ? .signInStopped : .couldNotSignIn(SigningIn.reason(for: error)))
            }
        }
        let token: String
        do { token = try await signIn.validAccessToken() } catch {
            return .failure(wasStopped(error) ? .signInStopped : .couldNotSignIn(SigningIn.reason(for: error)))
        }
        let message: MessageSignature
        do {
            message = try await GmailSignature.fetch(token: token, fetch: gmail)
        } catch {
            // A token Gmail no longer honors is forgotten, so the next try signs in again.
            if error == .authExpired { try? signIn.signalAuthExpired() }
            return .failure(.gmail(error))
        }
        var arrived: [String: SignaturePicture] = [:]
        for source in SignatureMarkup(html: message.html ?? "").pictureSources {
            switch await SignaturePictures.picture(at: source, fetch: pictures) {
            case .success(let picture): arrived[source] = picture
            case .failure(let why):
                return .failure(why.stopped
                    ? .pictureStopped(source: source) : .pictureDidNotLoad(source: source, why: why.words))
            }
        }
        guard let signature = ReviewSignature(message: message, pictures: arrived) else {
            return .failure(.gmail(.noSignature))
        }
        return .success(signature)
    }
}

/// Fetching the pictures a signature names.
enum SignaturePictures {

    /// Bounded, so a picture that never arrives becomes a signature that did not
    /// load and can be tried again. It keeps nothing between requests.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    struct Failure: Error, Equatable {
        let words: String
        /// The fetch was stopped, in either shape a stopped request takes, rather than failing.
        var stopped = false
    }

    /// The picture at an address a signature names: fetched where it is an https
    /// address, read in place where the address holds the picture itself.
    static func picture(at source: String, fetch: OvationGmail.Fetch) async -> Result<SignaturePicture, Failure> {
        if let inline = inlineBytes(source) {
            return SignaturePicture(bytes: inline).map { .success($0) }
                ?? .failure(Failure(words: "the address holds no picture"))
        }
        guard let url = URL(string: source), url.scheme?.lowercased() == "https" else {
            return .failure(Failure(words: "it is not an https address"))
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await fetch(URLRequest(url: url)) } catch {
            return .failure(Failure(words: error.localizedDescription, stopped: OvationGmail.wasStopped(error)))
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            return .failure(Failure(words: "the answer was not an HTTP response"))
        }
        guard (200..<300).contains(status) else { return .failure(Failure(words: "HTTP \(status)")) }
        return SignaturePicture(bytes: data).map { .success($0) }
            ?? .failure(Failure(words: "what arrived is not a picture"))
    }

    /// The bytes of a `data:` address in base64, or nil for any other address.
    private static func inlineBytes(_ source: String) -> Data? {
        guard source.lowercased().hasPrefix("data:"), let comma = source.firstIndex(of: ","),
              source[..<comma].lowercased().hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(source[source.index(after: comma)...]))
    }
}
