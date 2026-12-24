import Foundation

/// The ways a send can be established, each an observation of a record rather
/// than anybody's word. `allCases` is the list; nothing here repeats its count.
enum SentRoute: String, CaseIterable, Codable, Hashable, Sendable {
    /// Ovation built the message and sent it.
    case ovationSentIt = "ovation-sent-it"
    case foundInTheMailbox = "found-in-the-mailbox"
    /// ovation#68. QuickBooks issued it, and the QuickBooks import read that from
    /// QuickBooks' own record. An observation too, of the system that billed it
    /// rather than of Ovation's mail: PRD 1d already records bookings committed
    /// before launch as billed in QuickBooks. The moment it carries is the start of
    /// the invoice's own date, because QuickBooks exports no time it was sent.
    case billedInQuickBooks = "billed-in-quickbooks"
}

enum SentStatus: Equatable, Hashable, Codable, Sendable {
    /// Nothing has been observed. An ordinary draft.
    case notSent

    /// A send was established, by which route and when. The route is recorded
    /// because the routes carry different confidence: ovation#45 has to be able to
    /// report on the derived mailbox match separately, and an invoice billed in
    /// QuickBooks carries the invoice's date rather than a moment anybody saw it go.
    case sent(route: SentRoute, at: Date)

    case couldNotDetermine(checkedAt: Date)

    case attempting(SendAttempt)

    /// Whether this invoice is income under the accrual basis (PRD 24, 24b).
    ///
    /// Only an established send counts. The other two are counted and NAMED in
    /// the export manifest rather than silently left out, because an invoice
    /// missing from the file is missing income and a short CSV totals cleanly
    /// against itself (ovation#63).
    var wasSent: Bool {
        switch self {
        case .sent: return true
        // AN ATTEMPT IS NOT INCOME. Under the accrual basis an invoice counts when
        // it was issued, and nothing has been observed here, so counting it would
        // put money on a return on the strength of a request that may have failed.
        case .notSent, .couldNotDetermine, .attempting: return false
        }
    }

    /// When the send was established, or nil where it was not. Never the moment
    /// the match merely LOOKED, which is a different fact and lives in the case
    /// that carries it.
    var establishedAt: Date? {
        switch self {
        case .sent(_, let at): return at
        // The moment an attempt STARTED is not the moment a send was established,
        // and it lives on the attempt where it cannot be read as one.
        case .notSent, .couldNotDetermine, .attempting: return nil
        }
    }

    /// Which route established it, or nil where nothing did.
    var route: SentRoute? {
        switch self {
        case .sent(let route, _): return route
        case .notSent, .couldNotDetermine, .attempting: return nil
        }
    }

    /// Whether Dan is asked to settle it. A draft resolves itself when it is sent.
    var needsAPerson: Bool {
        switch self {
        case .couldNotDetermine, .attempting: return true
        case .notSent, .sent: return false
        }
    }
}

/// ovation#460. What Ovation was part way through when it wrote the attempt.
///
/// IT RECORDS WHERE THE MESSAGE ACTUALLY WENT, not merely that something went. The
/// first real send is redirected to an address Dan controls rather than to the
/// client (ovation#42), and an attempt that stored only "sent" would leave
/// ovation#41 matching that message against the client later. The destination and
/// whether it was redirected are ONE fact recorded together, never a value beside
/// a flag a reader can take without the other (L529, L544).
///
/// IT CARRIES THE RENDER'S HASH so the message that was sent can be told from the
/// invoice as it stands now. `ReviewSession` guarantees one render and hands the
/// same bytes to the page and the attachment (ovation#167); this is how a later
/// reader knows WHICH render a client received.
struct SendAttempt: Equatable, Hashable, Codable, Sendable {
    /// Every address the message was addressed to, as resolved at the moment of
    /// sending rather than as the client stands now.
    let destination: [String]
    /// Whether that destination was a redirect rather than the client's own.
    let wasRedirected: Bool
    /// SHA-256 of the rendered PDF, through the app's one hashing rule.
    let renderSHA256: String
    /// When the attempt was written, which is BEFORE Gmail was called.
    let startedAt: Date

    // THE PDF KEPT FOR THIS SEND, as the three fields of its `DocumentReference`
    // rather than one: SwiftData traps reading a nil composite nested in this one,
    // which every attempt from before version 11 is. The names are the reference's
    // own, so the columns they flatten into are the ones the backup's reference
    // reader finds a document by.
    private let relativePath: String?
    private let sha256: String?
    private let byteCount: Int?

    init(destination: [String], wasRedirected: Bool, renderSHA256: String, startedAt: Date,
         document: DocumentReference?) {
        self.destination = destination
        self.wasRedirected = wasRedirected
        self.renderSHA256 = renderSHA256
        self.startedAt = startedAt
        relativePath = document?.relativePath
        sha256 = document?.sha256
        byteCount = document?.byteCount
    }

    /// The PDF kept for this send, nil on an attempt written before schema version
    /// 11 (ovation#949).
    ///
    /// ON THE ATTEMPT, not only on the message written once Gmail accepts, because
    /// a send Gmail never answered may still have reached the client and records no
    /// message. Without this the page the client may hold is a file nothing points
    /// at, which every backup reports as spare.
    var document: DocumentReference? {
        guard let relativePath, let sha256, let byteCount else { return nil }
        return DocumentReference(relativePath: relativePath, sha256: sha256, byteCount: byteCount)
    }
}
