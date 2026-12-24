import Foundation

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

    var sentence: String {
        let about = [String(number), client].compactMap { $0 }.joined(separator: ", ")
        let named: String
        switch email {
        case .invoice: named = "invoice \(about)"
        case .correction: named = "the correction to invoice \(about)"
        case .reminder: named = "a reminder of invoice \(about)"
        case .copy: named = "a copy of invoice \(about)"
        }
        return Self.says(client == nil ? named : named + ",", on: foundAt)
    }

    static func band(number: Int64?, foundAt: Date) -> String {
        says(number.map { "invoice \($0)" } ?? "this invoice", on: foundAt)
    }

    private static func says(_ named: String, on foundAt: Date) -> String {
        let day = BusinessCalendar.dayAndMonth(.stamping(foundAt)).map { " on \($0)" } ?? ""
        return "Gmail's Sent folder shows \(named) went out\(day), but Ovation could not record it as sent. "
            + "It tries again every hour."
    }

    struct Named: Equatable, Sendable {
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

extension [Problem] {
    func firstSendFoundNotRecorded(for invoice: UUID) -> Date? {
        filter { $0.kind == .foundSendNotRecorded }.compactMap { FoundNotRecorded.named(by: $0.subject) }
            .filter { $0.email == .invoice && $0.id == invoice }.map(\.foundAt).max()
    }
}
