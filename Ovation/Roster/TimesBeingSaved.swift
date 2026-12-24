import SwiftData

@MainActor
final class TimesBeingSaved {
    private var saves: [PersistentIdentifier: (last: Task<String?, Never>, count: Int)] = [:]

    func last(on invoice: PersistentIdentifier) -> Task<String?, Never>? {
        saves[invoice]?.last
    }

    func save(on invoice: PersistentIdentifier, _ write: @escaping @MainActor () async -> String?) {
        let before = saves[invoice]
        let count = (before?.count ?? 0) + 1
        let last = Task {
            let earlier = await before?.last.value
            let refusal = await write()
            if saves[invoice]?.count == count { saves[invoice] = nil }
            return earlier ?? refusal
        }
        saves[invoice] = (last, count)
    }
}
