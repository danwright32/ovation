import Foundation

struct SendingSettings: Equatable, Sendable {
    let fromName: String
    let fromEmail: String
    let destination: SendDestination

    static func read(from url: URL, launch: LaunchCutoff,
                     at now: Date) -> Result<SendingSettings, SendingSettingsRefusal> {
        let object: [String: Any]
        switch Self.object(at: url) {
        case .success(let read): object = read
        case .failure(let refusal): return .failure(refusal)
        }
        func field(_ name: String) -> String? { Self.field(name, in: object) }

        guard let fromName = field("fromName") else { return .failure(.missing(field: "fromName")) }
        guard let fromEmail = field("fromEmail") else { return .failure(.missing(field: "fromEmail")) }
        guard ClientAddresses.isOneAddress(fromEmail) else { return .failure(.notAnAddress(field: "fromEmail")) }
        guard let destination = field("destination") else {
            return .failure(.missing(field: "destination"))
        }

        func testAddress() -> Result<SendDestination, SendingSettingsRefusal> {
            guard let address = field("testAddress") else { return .failure(.missing(field: "testAddress")) }
            guard ClientAddresses.isOneAddress(address) else { return .failure(.notAnAddress(field: "testAddress")) }
            return .success(.testAddress(address))
        }

        let goesTo: Result<SendDestination, SendingSettingsRefusal>
        switch destination {
        case "clients":
            goesTo = .success(.clients)
        case "test":
            goesTo = testAddress()
        case "clientsFromLaunchDay":
            goesTo = testAddress().flatMap { test in
                guard let launchDay = launch.confirmed else { return .failure(.launchDayNotKnown) }
                return .success(launchDay.hasArrived(at: now) ? .clients : test)
            }
        default:
            goesTo = .failure(.unknownDestination(destination))
        }
        return goesTo.map { SendingSettings(fromName: fromName, fromEmail: fromEmail, destination: $0) }
    }

    /// Every address in the file that is Dan's rather than a client's, normalized as
    /// client addresses are compared, or why the file does not say (ovation#1054):
    /// `fromEmail`, `testAddress` WHATEVER `destination` says, and each address in an
    /// optional `pastTestAddresses` list, where Dan names test addresses he used
    /// before. `fromEmail` is also given on its own, as the sending address the
    /// Clients screen names (PRD 38e).
    ///
    /// A READING OF ITS OWN, so the test address is read under "clients" here and a
    /// send can still never be redirected under "clients" by `read`. Only `fromEmail`
    /// is required. A value present and not an address refuses the whole file
    /// rather than being left out, since an address left out here can be learned
    /// as a client's.
    static func yourAddresses(from url: URL) -> Result<YourAddresses, SendingSettingsRefusal> {
        let object: [String: Any]
        switch Self.object(at: url) {
        case .success(let read): object = read
        case .failure(let refusal): return .failure(refusal)
        }

        guard let fromEmail = field("fromEmail", in: object) else { return .failure(.missing(field: "fromEmail")) }
        guard let from = ClientAddresses.oneAddress(in: fromEmail) else { return .failure(.notAnAddress(field: "fromEmail")) }
        var addresses: Set<String> = [from]
        if object["testAddress"] != nil {
            guard let test = field("testAddress", in: object).flatMap(ClientAddresses.oneAddress(in:)) else {
                return .failure(.notAnAddress(field: "testAddress"))
            }
            addresses.insert(test)
        }
        if let listed = object["pastTestAddresses"] {
            guard let values = listed as? [String] else {
                return .failure(.notAnAddress(field: "pastTestAddresses"))
            }
            for value in values {
                guard let past = ClientAddresses.oneAddress(in: value) else { return .failure(.notAnAddress(field: "pastTestAddresses")) }
                addresses.insert(past)
            }
        }
        return .success(YourAddresses(sending: from, all: addresses))
    }

    /// The file as a JSON object, or why it is not one.
    private static func object(at url: URL) -> Result<[String: Any], SendingSettingsRefusal> {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .failure(.noFile(path: url.path))
        }
        do {
            let data = try Data(contentsOf: url)
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(.unreadable(detail: "it is not a JSON object"))
            }
            return .success(parsed)
        } catch {
            return .failure(.unreadable(detail: error.localizedDescription))
        }
    }

    /// A field's text, trimmed, or nil where it is absent, not text or blank.
    private static func field(_ name: String, in object: [String: Any]) -> String? {
        guard let value = (object[name] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

/// The addresses the sending settings say are Dan's, normalized as client addresses
/// are compared.
struct YourAddresses: Equatable, Sendable {
    /// `fromEmail`, the address his sends are from.
    let sending: String
    /// `sending`, the test address and every earlier test address named.
    let all: Set<String>
}

/// Where a send goes.
enum SendDestination: Equatable, Sendable {
    /// Every send goes to this one address instead of the client, which is how the
    /// first real send is made without a client receiving a test (Dan, 2026-09-21).
    case testAddress(String)
    /// Sends go to the client's own recipients.
    case clients

    func recipients(forClient client: [String]) -> [String] {
        switch self {
        case .testAddress(let address): return [address]
        case .clients: return client
        }
    }

    func copied(_ asked: [String]) -> [String] {
        switch self {
        case .testAddress: return []
        case .clients: return asked
        }
    }

    /// Whether the message goes somewhere other than the client, recorded on the attempt
    /// together with where it went, never as a flag beside it (L544).
    var isRedirected: Bool {
        if case .testAddress = self { return true }
        return false
    }

    /// What the review sheet says when a send will not reach the client, or nil when it
    /// will. Derived here, so the sheet cannot say one thing while the send does another.
    var warning: String? {
        switch self {
        case .testAddress(let address):
            return "This goes to your test address, \(address), not to the client."
        case .clients:
            return nil
        }
    }
}

/// Why there are no sending settings. Each needs something different from Dan (L11).
enum SendingSettingsRefusal: Error, Equatable, Sendable {
    case noFile(path: String)
    case unreadable(detail: String)
    case missing(field: String)
    case notAnAddress(field: String)
    case unknownDestination(String)
    case launchDayNotKnown

    var sentence: String {
        switch self {
        case .noFile(let path):
            return "Nothing can be sent until Ovation is told where sends go and who they are from, in \(path)."
        case .unreadable(let detail):
            return "The sending settings could not be read, so nothing can be sent: \(detail)."
        case .missing(let field):
            return "The sending settings have no \(field), so nothing can be sent."
        case .notAnAddress(let field):
            return "The sending settings' \(field) is not one email address, so nothing can be sent."
        case .unknownDestination(let value):
            return "The sending settings say to send to \"\(value.cutToQuote)\", which is not test, clients or clientsFromLaunchDay, so nothing can be sent."
        case .launchDayNotKnown:
            return "The sending settings send to clients from Ovation's launch day, and that day is not confirmed, "
                + "so nothing can be sent. Confirm it in Settings, under Bookings."
        }
    }
}
