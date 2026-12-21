// ovation#1014. What a floating panel that asks for a change waits on, from the
// press until whatever writes the change answers, held where that answer lands.
//
// THE PANEL CLOSES ON THE ANSWER, NEVER ON THE PRESS. A change can still be refused
// by whatever writes it, and that answer arrives after the press, so a panel gone
// at the press would have nowhere to say it and what was typed in it would be lost.
// So the panel stays open while the change is out, closes each time `saved` moves,
// and says `refused` inside itself while it is open. Where it has gone for another
// reason, the screen says the refusal where the panel was asked from.
//
// `scripts/check-forbidden-constructs.sh` refuses a panel that closes in the same
// breath it hands a change away, and names this type as the way to wait instead.
struct PanelAnswer: Equatable, Sendable {

    /// Whether a change is with its writer. One at a time, so an answer is always
    /// the answer to the one change that was asked.
    private(set) var isOut = false
    /// Why the last change asked for was not made, or nil.
    private(set) var refused: String?
    /// How many changes have been saved. The panel that asked closes each time it
    /// moves.
    private(set) var saved = 0

    /// Marks a change as with its writer, or answers false where one already is:
    /// that press is ignored, so no change is written twice and no answer arrives
    /// for a change other than the one being waited on.
    mutating func goesOut() -> Bool {
        guard !isOut else { return false }
        isOut = true
        return true
    }

    /// What writing the change came to: nil where it was saved.
    mutating func answered(_ refusal: String?) {
        isOut = false
        refused = refusal
        if refusal == nil { saved += 1 }
    }

    /// Drops the refusal: it has been read, or a change is about to be asked for
    /// that it does not answer.
    mutating func forget() {
        refused = nil
    }

    /// Whether Cancel and Escape may close the panel, and whether another may be
    /// opened. NOT WHILE A CHANGE IS OUT: it may already be saved, and the answer
    /// is what closes the panel then.
    var mayClose: Bool { !isOut }

    /// The refusal to say outside the panel: none while it is open, since the panel
    /// says it itself, and the refusal once it has gone.
    func refusedAtRest(panelIsOpen: Bool) -> String? {
        panelIsOpen ? nil : refused
    }
}
