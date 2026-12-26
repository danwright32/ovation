import Foundation

struct CopyTo: Equatable {
    static let notAnAddress = "This is not an email address. Nothing is sent until it is fixed or cleared."

    private(set) var copied: [String] = []
    private(set) var typed: String?
    private(set) var isWaiting = false

    mutating func addSomeone() {
        typed = typed ?? ""
    }

    mutating func type(_ text: String) {
        guard typed != nil else { return }
        typed = text
        if Self.isBlank(text) || Self.address(in: text) != nil { isWaiting = false }
    }

    mutating func finish(goingTo: [String]) {
        guard let typed else { return }
        guard !Self.isBlank(typed) else { return close() }
        guard let address = Self.address(in: typed) else {
            isWaiting = true
            return
        }
        if !ClientAddresses(fields: goingTo + copied).areAmong([address]) { copied.append(address) }
        close()
    }

    mutating func remove(_ address: String) {
        copied.removeAll { $0 == address }
    }

    private mutating func close() {
        typed = nil
        isWaiting = false
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func address(in text: String) -> String? {
        guard let address = ClientAddresses.oneAddress(in: text),
              Set(SentFolderMatch.addresses(inHeader: text.lowercased())) == [address] else { return nil }
        let ending = address.drop { $0 != "@" }.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        return ending.count > 1 && !ending.contains(where: \.isEmpty) ? address : nil
    }
}
