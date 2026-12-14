// ovation#949. `SentStatus` AS VERSIONS 3 TO 10 STORED IT, before version 11 gave
// its attempt the PDF the send kept.
//
// FROZEN BECAUSE THE FINGERPRINT PINS SAID IT MOVED: the attempt's fields are
// flattened into `ZINVOICE`, so the new field changed what versions 3 to 10 claimed
// to hold. One copy serves all eight, for the reason `SentStatusBeforeAttempting`
// gives, and the case and field names are the stored form and may not be tidied.
//
// IN A FILE OF ITS OWN, not beside the frozen classes: declared in a file of
// `@Model` classes, it stopped the compiler seeing those classes' `Hashable`
// conformance from another file in the same batch.
//
// NOTHING HERE HAS BEHAVIOR, for the reason version 1's copy gives.
import Foundation

enum SentStatusBeforeKeptPDF: Equatable, Hashable, Codable, Sendable {
    case notSent
    case sent(route: SentRoute, at: Date)
    case couldNotDetermine(checkedAt: Date)
    case attempting(SendAttemptBeforeKeptPDF)
}

/// `SendAttempt` as versions 3 to 10 stored it.
struct SendAttemptBeforeKeptPDF: Equatable, Hashable, Codable, Sendable {
    let destination: [String]
    let wasRedirected: Bool
    let renderSHA256: String
    let startedAt: Date
}
