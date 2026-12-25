import Foundation
import SwiftData

extension ProblemKind {
    static let foundSendNotRecorded = ProblemKind("invoice-sent.found-not-recorded")
    static let lookNotRecorded = ProblemKind("invoice-sent.look-not-recorded")
}

struct FoundSend: Hashable, Sendable {
    let at: Date
    var couldBe: [UUID] = []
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

    private static let betweenSends: Character = "+"

    var subject: String { subject(because: nil) }

    func subject(because error: (any Error)?) -> String {
        let sends = Self.couldBe(because: error).map(\.uuidString).joined(separator: String(Self.betweenSends))
        return ([email.rawValue, id.uuidString, String(Int64((foundAt.timeIntervalSince1970 * 1_000).rounded()))]
            + (sends.isEmpty ? [] : [sends]))
            .joined(separator: "/")
    }

    private static func couldBe(because error: (any Error)?) -> [UUID] {
        guard case .couldBeOneOf(let sends) = error as? FirstSendRefusal else { return [] }
        return sends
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
        let shown = client == nil ? named : named + ","
        if case .couldBeOneOf(let sends) = error as? FirstSendRefusal {
            return "\(Self.shows(shown, on: foundAt, readOn: today)). \(WhichSend.markedUnsent(sends.count)) "
                + WhichSend.open("the invoice")
        }
        return Self.says(shown, on: foundAt, readOn: today, because: Self.reason(error))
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
        shows(named, on: foundAt, readOn: today) + ", but Ovation could not record it as sent"
            + (reason.map { " (\($0))" } ?? "") + ". It tries again every hour."
    }

    static func shows(_ named: String, on foundAt: Date, readOn today: BusinessDate) -> String {
        "Gmail's Sent folder shows \(named) went out"
            + (BusinessCalendar.dayInASentence(foundAt, readOn: today).map { " on \($0)" } ?? "")
    }

    struct Named: Hashable, Sendable {
        let email: Email
        let id: UUID
        let found: FoundSend

        var foundAt: Date { found.at }

        func saysLess(than newer: Named) -> Bool {
            self != newer && email == newer.email && id == newer.id && foundAt == newer.foundAt
        }
    }

    static func named(by subject: String?) -> Named? {
        let parts = (subject ?? "").split(separator: "/").map(String.init)
        guard (3...4).contains(parts.count), let email = Email(rawValue: parts[0]), let id = UUID(uuidString: parts[1]),
              let milliseconds = Int64(parts[2]) else { return nil }
        let sends = parts.count == 4 ? parts[3].split(separator: betweenSends).map { UUID(uuidString: String($0)) } : []
        guard sends.allSatisfy({ $0 != nil }) else { return nil }
        return Named(email: email, id: id, found: FoundSend(
            at: Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000), couldBe: sends.compactMap { $0 }))
    }
}

struct GmailShowsItWent: Error, Equatable {
    let sentence: String
}

extension Invoice {
    func whyItIsHeldAsSent(by found: FoundSend?, readOn today: BusinessDate) -> String? {
        guard closure == nil, !sentStatus.wasSent, let found else { return nil }
        return WhichSend(self, found: found, readOn: today)?.band(readOn: today)
            ?? FoundNotRecorded.band(number: number, foundAt: found.at, readOn: today)
    }

    func refuseWhileGmailShowsItWent(_ foundNotRecorded: SendFound, readOn today: BusinessDate,
                                     isolation: isolated (any Actor)? = #isolation) async throws {
        if let went = whyItIsHeldAsSent(by: await foundNotRecorded(.invoice, id), readOn: today) {
            throw GmailShowsItWent(sentence: went)
        }
    }

    func whyItCannotGo(in context: ModelContext, readOn today: BusinessDate, foundNotRecorded: SendFound,
                       isolation: isolated (any Actor)? = #isolation) async throws -> String? {
        if let went = whyItIsHeldAsSent(by: await foundNotRecorded(.invoice, id), readOn: today) { return went }
        for billed in try shootsBilledBySendsMarkedUnsent(in: context) {
            guard let found = await foundNotRecorded(.invoice, billed.invoice) else { continue }
            return InvoiceMail.shootAlreadyWent(billed.shoot, on: billed.number, found: found, readOn: today)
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

typealias SendFound = @MainActor @Sendable (FoundNotRecorded.Email, UUID) -> FoundSend?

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

    func foundNotRecorded(_ email: FoundNotRecorded.Email, for id: UUID) -> FoundSend? {
        foundNotRecorded.found(email, for: id)
    }
}

extension Collection where Element == FoundNotRecorded.Named {
    func found(_ email: FoundNotRecorded.Email, for id: UUID) -> FoundSend? {
        filter { $0.email == email && $0.id == id }.map(\.found).max { $0.at < $1.at }
    }
}
