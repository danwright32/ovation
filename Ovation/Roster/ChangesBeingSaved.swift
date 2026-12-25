import SwiftData

@MainActor
final class ChangesBeingSaved {
    private struct Changes {
        var last: Task<Void, Never>?
        var made = 0
        var saved = 0
        var refusals: [(change: Int, says: String)] = []
    }

    private var kept: [PersistentIdentifier: Changes] = [:]

    func made(on invoice: PersistentIdentifier) -> Int { kept[invoice]?.made ?? 0 }

    func saved(on invoice: PersistentIdentifier) -> Int { kept[invoice]?.saved ?? 0 }

    func save(on invoice: PersistentIdentifier, _ write: @escaping @MainActor () async -> String?) {
        var changes = kept[invoice] ?? Changes()
        let before = changes.last
        changes.made += 1
        let change = changes.made
        changes.last = Task {
            await before?.value
            let refusal = await write()
            kept[invoice]?.saved = change
            if let refusal { kept[invoice]?.refusals.append((change, refusal)) }
            if made(on: invoice) == change { kept[invoice]?.last = nil }
        }
        kept[invoice] = changes
    }

    func refusal(on invoice: PersistentIdentifier, after change: Int) async -> String? {
        while let last = kept[invoice]?.last { await last.value }
        return kept[invoice]?.refusals.first { $0.change > change }?.says
    }
}
