import Foundation

struct ReviewOnScreen<Review: AnyObject> {
    private var current: Review?

    mutating func opened(_ review: Review) { current = review }

    /// The review to settle now, once: the first caller gets it and every later one nil.
    mutating func settle() -> Review? {
        defer { current = nil }
        return current
    }
}

extension ReviewSendState {
    /// A send in flight cannot be closed away: its answer is what the sheet is for, and
    /// closing it would hand back a number while Gmail may still be sending under it.
    var holdsTheSheetOpen: Bool {
        if case .working = self { return true }
        return false
    }
}
