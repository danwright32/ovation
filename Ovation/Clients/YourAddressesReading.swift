// The one reading of the sending settings for what needs to know which addresses
// are Dan's: the launch pass that fills clients' past addresses from their sends
// (PRD 38f) and the Clients screen, which names his sending address on a client's
// address used before (PRD 38e).
//
// ONE PROBLEM FOR A FILE THAT CANNOT SAY, whichever of the two read it. Every
// reading raises it or clears it, so it is cleared by the first reading that
// works, and its sentence names the field at fault and never a value.
import Foundation

extension ProblemKind {
    /// The sending settings could not say which addresses are Dan's.
    ///
    /// THE RAW VALUE IS THE ONE THE LAUNCH PASS RAISED THIS CONDITION UNDER before
    /// the Clients screen shared the reading, so a problem a store already holds
    /// open is this one, and the reading clears it.
    static let yourAddressesUnread = ProblemKind("clients.past-addresses-not-found-from-sends")
}

@MainActor
final class YourAddressesReading {
    private let file: URL
    private let problems: ProblemsStore
    private let now: () -> Date
    /// Whether this launch's pass left clients' sends unread for want of the
    /// settings. The pass runs once a launch, so this holds until the next.
    private var pastAddressesWaiting = false

    init(file: URL, problems: ProblemsStore, now: @escaping () -> Date) {
        self.file = file
        self.problems = problems
        self.now = now
    }

    /// Dan's sending address as the file gives it now, or nil where the file
    /// cannot say, which the problems list then says.
    func sendingAddress() -> String? {
        let settings = SendingSettings.yourAddresses(from: file)
        say(settings)
        guard case .success(let yours) = settings else { return nil }
        return yours.sending
    }

    /// The launch pass's reading: the file is read once, handed to `pass`, and
    /// said once the pass has answered whether clients' sends waited on it, so the
    /// one problem names both things a broken file stops.
    func read(forLaunchPass pass: (Result<YourAddresses, SendingSettingsRefusal>) async -> Bool) async {
        let settings = SendingSettings.yourAddresses(from: file)
        pastAddressesWaiting = await pass(settings)
        say(settings)
    }

    private func say(_ settings: Result<YourAddresses, SendingSettingsRefusal>) {
        switch settings {
        case .success:
            let id = Problem.identity(kind: .yourAddressesUnread, subject: nil)
            if problems.open.contains(where: { $0.id == id }) {
                _ = problems.resolve(id, because: "the sending settings were read", now: now())
            }
        case .failure(let refusal):
            var sentence = "The sending settings, which say which addresses are yours, \(Self.reason(refusal)), "
                + "so no address a client used before can be marked as your own"
            sentence += pastAddressesWaiting
                ? ", and the addresses clients used before have not been filled in from invoices already sent. "
                    + "Ovation will try again next launch."
                : "."
            // The Clients screen reads at every write, so a repeat of the same
            // condition stays read and is not written again.
            _ = problems.raise(kind: .yourAddressesUnread, subject: nil, sentence: sentence,
                               now: now(), ifOpenAndRead: .updateQuietly)
        }
    }

    /// What about the sending settings stops the reading, naming fields and never
    /// their values.
    private static func reason(_ refusal: SendingSettingsRefusal) -> String {
        switch refusal {
        case .noFile(let path): return "are not at \(path)"
        case .unreadable(let detail): return "could not be read (\(detail))"
        case .missing(let field): return "have no \(field)"
        case .notAnAddress(let field): return "have a \(field) that is not an email address"
        case .unknownDestination: return "name a destination that is not test, clients or clientsFromLaunchDay"
        case .launchDayNotKnown: return "wait on a launch day that is not confirmed"
        }
    }
}
