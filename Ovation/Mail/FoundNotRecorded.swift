import Foundation
import SwiftData

extension ProblemKind {
    static let foundSendNotRecorded = ProblemKind("invoice-sent.found-not-recorded")
    static let lookNotRecorded = ProblemKind("invoice-sent.look-not-recorded")
}

struct FoundNotRecorded: Equatable, Sendable {
    enum Email: String, Equatable, Sendable {
        case invoice, correction, reminder, copy
    }

    let email: Email
    let id: UUID
    let number: Int64
    let client: String?
    let foundAt: Date

    var subject: String {
        [email.rawValue, id.uuidString, String(Int64((foundAt.timeIntervalSince1970 * 1_000).rounded()))]
            .joined(separator: "/")
    }

    var unconfirmedSubject: String? {
        switch email {
        case .invoice: return UnconfirmedSends.Unconfirmed.subject(ofTheFirstSendOf: id)
        case .correction: return UnconfirmedSends.Unconfirmed.subject(ofTheCorrectionTo: number)
        case .reminder, .copy: return nil
        }
    }

    func sentence(because error: any Error, readOn today: BusinessDate) -> String {
        let about = [String(number), client].compactMap { $0 }.joined(separator: ", ")
        let named: String
        switch email {
        case .invoice: named = "invoice \(about)"
        case .correction: named = "the correction to invoice \(about)"
        case .reminder: named = "a reminder of invoice \(about)"
        case .copy: named = "a copy of invoice \(about)"
        }
        return Self.says(client == nil ? named : named + ",", on: foundAt, readOn: today, because: Self.reason(error))
    }

    static func reason(_ error: any Error) -> String {
        let said = (error as? CorrectedWriteRefusal)?.sentence ?? error.localizedDescription
        return said.hasSuffix(".") ? String(said.dropLast()) : said
    }

    static func band(number: Int64?, foundAt: Date, readOn today: BusinessDate) -> String {
        says(number.map { "invoice \($0)" } ?? "this invoice", on: foundAt, readOn: today)
    }

    static func band(correctionTo number: Int64?, foundAt: Date, readOn today: BusinessDate) -> String {
        says(number.map { "the correction to invoice \($0)" } ?? "the correction to this invoice",
             on: foundAt, readOn: today)
    }

    private static func says(_ named: String, on foundAt: Date, readOn today: BusinessDate,
                             because reason: String? = nil) -> String {
        let day = BusinessCalendar.dayInASentence(foundAt, readOn: today).map { " on \($0)" } ?? ""
        return "Gmail's Sent folder shows \(named) went out\(day), but Ovation could not record it as sent"
            + (reason.map { " (\($0))" } ?? "") + ". It tries again every hour."
    }

    struct Named: Hashable, Sendable {
        let email: Email
        let id: UUID
        let foundAt: Date
    }

    static func named(by subject: String?) -> Named? {
        let parts = (subject ?? "").split(separator: "/").map(String.init)
        guard parts.count == 3, let email = Email(rawValue: parts[0]), let id = UUID(uuidString: parts[1]),
              let milliseconds = Int64(parts[2]) else { return nil }
        return Named(email: email, id: id, foundAt: Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000))
    }
}

struct GmailShowsItWent: Error, Equatable {
    let sentence: String
}

extension Invoice {
    func whyItIsHeldAsSent(foundAt: Date?, readOn today: BusinessDate) -> String? {
        guard closure == nil, !sentStatus.wasSent, let foundAt else { return nil }
        return FoundNotRecorded.band(number: number, foundAt: foundAt, readOn: today)
    }

    func refuseWhileGmailShowsItWent(_ foundNotRecorded: SendFound, readOn today: BusinessDate,
                                     isolation: isolated (any Actor)? = #isolation) async throws {
        if let went = whyItIsHeldAsSent(foundAt: await foundNotRecorded(.invoice, id), readOn: today) {
            throw GmailShowsItWent(sentence: went)
        }
    }

    func whyItCannotGo(in context: ModelContext, readOn today: BusinessDate, foundNotRecorded: SendFound,
                       isolation: isolated (any Actor)? = #isolation) async throws -> String? {
        if let went = whyItIsHeldAsSent(foundAt: await foundNotRecorded(.invoice, id), readOn: today) { return went }
        for billed in try shootsBilledBySendsMarkedUnsent(in: context) {
            guard let foundAt = await foundNotRecorded(.invoice, billed.invoice) else { continue }
            return InvoiceMail.shootAlreadyWent(billed.shoot, on: billed.number, foundAt: foundAt, readOn: today)
        }
        return nil
    }

    private func shootsBilledBySendsMarkedUnsent(in context: ModelContext) throws
    -> [(invoice: UUID, number: Int64?, shoot: String)] {
        try context.fetch(FetchDescriptor<Invoice>())
            .filter { $0.id != id && $0.closure == nil && !$0.sentStatus.wasSent }
            .flatMap { other in
                other.unsentAnswers.filter { $0.send == .invoice }.flatMap { $0.charges?.charges.shoots ?? [] }
                    .filter { went in shoots.contains { $0.isBilled(as: went) } }
                    .map { (invoice: other.id, number: other.number, shoot: $0.name) }
            }
    }
}

extension Shoot {
    func isBilled(as went: InvoiceCharges.Shoot) -> Bool {
        id == went.id || (bookingKey != nil && bookingKey == went.bookingKey)
    }
}

typealias SendFound = @MainActor @Sendable (FoundNotRecorded.Email, UUID) -> Date?

extension ProblemsStore {
    var sendFound: SendFound {
        { [self] in open.foundNotRecorded($0, for: $1) }
    }
}

extension [Problem] {
    var foundNotRecorded: [FoundNotRecorded.Named] {
        filter { $0.kind == .foundSendNotRecorded }.compactMap { FoundNotRecorded.named(by: $0.subject) }
    }

    var sendsFoundNotRecorded: Set<FoundNotRecorded.Named> {
        Set(foundNotRecorded.filter { $0.email == .invoice || $0.email == .correction })
    }

    func foundNotRecorded(_ email: FoundNotRecorded.Email, for id: UUID) -> Date? {
        foundNotRecorded.filter { $0.email == email && $0.id == id }.map(\.foundAt).max()
    }
}
