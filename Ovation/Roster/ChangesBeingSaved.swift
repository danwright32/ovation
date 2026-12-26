import AppKit
import SwiftData

@MainActor
final class ChangesBeingSaved {
    private struct Changes {
        var last: Task<Void, Never>?
        var made = 0
        var saved = 0
        var refusals: [(change: Int, says: String)] = []
        var toldThrough = 0
    }

    private var kept: [PersistentIdentifier: Changes] = [:]
    private var savedAsAPressBegan: [PersistentIdentifier: Int] = [:]
    private var deleted: Set<PersistentIdentifier> = []
    private var presses: Any?

    var refused: ((PersistentIdentifier, String) -> Void)?

    func made(on invoice: PersistentIdentifier) -> Int { kept[invoice]?.made ?? 0 }

    func saved(on invoice: PersistentIdentifier) -> Int { kept[invoice]?.saved ?? 0 }

    var savedOnEach: [PersistentIdentifier: Int] { kept.mapValues(\.saved) }

    var areBeingSaved: Bool { kept.values.contains { $0.last != nil } }

    func save(on invoice: PersistentIdentifier, _ write: @escaping @MainActor () async -> String?) {
        guard !deleted.contains(invoice) else { return }
        var changes = kept[invoice] ?? Changes()
        let before = changes.last
        changes.made += 1
        let change = changes.made
        changes.last = Task {
            await before?.value
            let refusal = await write()
            kept[invoice]?.saved = change
            if let refusal {
                kept[invoice]?.refusals.append((change, refusal))
                refused?(invoice, refusal)
            }
            if made(on: invoice) == change { kept[invoice]?.last = nil }
        }
        kept[invoice] = changes
    }

    func refusal(on invoice: PersistentIdentifier, after change: Int) async -> String? {
        while let last = kept[invoice]?.last { await last.value }
        guard let refusal = kept[invoice]?.refusals.first(where: { $0.change > change }) else { return nil }
        let saved = saved(on: invoice)
        kept[invoice]?.toldThrough = saved
        return refusal.says
    }

    func allSaved() async {
        while let last = kept.values.compactMap(\.last).first { await last.value }
    }

    func wereRefused(after saved: [PersistentIdentifier: Int]) -> Bool {
        kept.contains { invoice, changes in
            changes.refusals.contains { $0.change > saved[invoice] ?? 0 }
        }
    }

    func wasDeleted(_ invoice: PersistentIdentifier) { deleted.insert(invoice) }

    func aPressBegins() { savedAsAPressBegan = savedOnEach }

    func savedAsThePressBegan(on invoice: PersistentIdentifier) -> Int {
        max(savedAsAPressBegan[invoice] ?? 0, kept[invoice]?.toldThrough ?? 0)
    }

    func watchForPresses() {
        guard presses == nil else { return }
        presses = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.aPressBegins()
            return event
        }
    }

    func stopWatchingForPresses() {
        if let presses { NSEvent.removeMonitor(presses) }
        presses = nil
    }
}
