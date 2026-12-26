import Foundation

struct ClientAddresses: Equatable, Sendable {

    let own: Set<String>

    init(fields: [String?]) {
        own = Set(fields.compactMap { $0 }.flatMap(Self.parts).map(Self.normalized)
            .filter { !$0.isEmpty })
    }

    static func parts(of value: String) -> [String] {
        value.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func normalized(_ address: String) -> String {
        var bare = address
        if let open = bare.lastIndex(of: "<"), let close = bare.lastIndex(of: ">"), open < close {
            bare = String(bare[bare.index(after: open)..<close])
        }
        return bare.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isOneAddress(_ value: String) -> Bool {
        value.filter { $0 == "@" }.count == 1 && !value.contains(where: { $0.isWhitespace })
    }

    static func oneAddress(in value: String) -> String? {
        let normalized = normalized(value)
        return isOneAddress(normalized) ? normalized : nil
    }

    func areAmong(_ recipients: [String]) -> Bool {
        recipients.contains { own.contains(Self.normalized($0)) }
    }
}
