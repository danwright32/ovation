import Observation

@MainActor
final class Following {
    private let what: () -> Void
    private let changed: () -> Void
    private var isStopped = false

    init(_ what: @escaping () -> Void, changed: @escaping () -> Void) {
        self.what = what
        self.changed = changed
        track()
    }

    func stop() { isStopped = true }

    private func track() {
        withObservationTracking(what) { [weak self] in
            Task { @MainActor in self?.sawAChange() }
        }
    }

    private func sawAChange() {
        guard !isStopped else { return }
        track()
        changed()
    }
}
