import Foundation

enum SentStatusBeforeCopied: Equatable, Hashable, Codable, Sendable {
    case notSent
    case sent(route: SentRoute, at: Date)
    case couldNotDetermine(checkedAt: Date)
    case attempting(SendAttemptBeforeCopied)
}

struct SendAttemptBeforeCopied: Equatable, Hashable, Codable, Sendable {
    let destination: [String]
    let wasRedirected: Bool
    let renderSHA256: String
    let startedAt: Date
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
}

extension OvationSchemaV11 { typealias SentStatus = SentStatusBeforeCopied }
extension OvationSchemaV12 { typealias SentStatus = SentStatusBeforeCopied }

extension OvationSchemaV13 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV14 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV15 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV16 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV17 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV18 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV19 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV20 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}

extension OvationSchemaV21 {
    typealias SentStatus = SentStatusBeforeCopied
    typealias SendAttempt = SendAttemptBeforeCopied
}
