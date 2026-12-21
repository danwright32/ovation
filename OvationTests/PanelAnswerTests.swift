import Testing

/// ovation#1014. What every panel that asks for a change waits on, as one value, so
/// the date panels, a line's panel and the new type panel open, close and say a
/// refusal by the same rules.
struct PanelAnswerTests {

    @Test("nothing is out, refused or saved before anything is asked")
    func startsIdle() {
        let answer = PanelAnswer()

        #expect(!answer.isOut)
        #expect(answer.refused == nil)
        #expect(answer.saved == 0)
    }

    @Test("a change goes out once, and a second press while it is out is ignored")
    func oneChangeAtATime() {
        var answer = PanelAnswer()

        let first = answer.goesOut()
        let second = answer.goesOut()

        #expect(first)
        #expect(!second, "a second press while the first is out went out too")
        #expect(answer.isOut)
    }

    @Test("a saved change counts as saved, which is what closes the panel, and clears an older refusal")
    func savedClosesThePanel() {
        var answer = PanelAnswer()
        _ = answer.goesOut()
        answer.answered("Not saved.")
        _ = answer.goesOut()

        answer.answered(nil)

        #expect(!answer.isOut)
        #expect(answer.saved == 1)
        #expect(answer.refused == nil)
        let next = answer.goesOut()
        #expect(next, "the next change could not go out once the last was answered")
    }

    @Test("a refused change is held to be said, and is not counted as saved, so the panel stays open")
    func refusedKeepsThePanel() {
        var answer = PanelAnswer()
        _ = answer.goesOut()

        answer.answered("The correction may already have gone out.")

        #expect(!answer.isOut)
        #expect(answer.saved == 0)
        #expect(answer.refused == "The correction may already have gone out.")
    }

    @Test("forgetting drops the refusal and nothing else")
    func forgetting() {
        var answer = PanelAnswer()
        _ = answer.goesOut()
        answer.answered(nil)
        _ = answer.goesOut()
        answer.answered("Not saved.")

        answer.forget()

        #expect(answer.refused == nil)
        #expect(answer.saved == 1)
        #expect(!answer.isOut)
    }

    @Test("a refusal is said inside the panel while it is open, and outside it only once it is gone")
    func whereTheRefusalIsSaid() {
        var answer = PanelAnswer()
        _ = answer.goesOut()
        answer.answered("Not saved.")

        #expect(answer.refusedAtRest(panelIsOpen: true) == nil)
        #expect(answer.refusedAtRest(panelIsOpen: false) == "Not saved.")
    }

    @Test("Cancel and Escape close the panel only while nothing is out")
    func cancelWaitsOnTheAnswer() {
        var answer = PanelAnswer()
        #expect(answer.mayClose)

        _ = answer.goesOut()
        #expect(!answer.mayClose, "a panel could be cancelled with its change still out")

        answer.answered("Not saved.")
        #expect(answer.mayClose)
    }
}
