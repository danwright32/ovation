import Testing

struct CopyToTests {

    private static let first = "bookkeeper@cedarhillyo.example"
    private static let second = "treasurer@cedarhillyo.example"
    private static let goingTo = ["office@cedarhillyo.example"]

    private static func typing(_ text: String, into start: CopyTo = CopyTo()) -> CopyTo {
        var row = start
        row.addSomeone()
        row.type(text)
        return row
    }

    private static func adding(_ addresses: String...) -> CopyTo {
        addresses.reduce(into: CopyTo()) { row, address in
            row = typing(address, into: row)
            row.finish(goingTo: goingTo)
        }
    }

    @Test("it opens with nobody copied and no field, and Add someone opens an empty one")
    func itOpensEmpty() {
        var row = CopyTo()
        #expect(row.copied.isEmpty)
        #expect(row.typed == nil)
        #expect(!row.isWaiting)

        row.addSomeone()
        #expect(row.typed == "")
        #expect(!row.isWaiting)
    }

    @Test("finishing an address puts it under the ones already copied and closes the field")
    func finishingAddsIt() {
        let row = Self.adding(Self.first, Self.second)
        #expect(row.copied == [Self.first, Self.second])
        #expect(row.typed == nil)
        #expect(!row.isWaiting)
    }

    @Test("an address is read as every other address in Ovation is, its name and capitals set aside",
          arguments: ["  Treasurer@CedarHillYO.example ", "Ada Marsh <treasurer@cedarhillyo.example>",
                      "Treasurer@cedarhillyo.example <treasurer@cedarhillyo.example>"])
    func itIsReadAsOthersAre(typed: String) {
        #expect(Self.adding(typed).copied == [Self.second])
    }

    @Test("an address already under Going to, or already copied, is not listed twice",
          arguments: ["office@cedarhillyo.example", "Office@CedarHillYO.example", "bookkeeper@cedarhillyo.example",
                      "BOOKKEEPER@cedarhillyo.example"])
    func nobodyIsListedTwice(typed: String) {
        let row = Self.adding(Self.first, typed)
        #expect(row.copied == [Self.first])
        #expect(row.typed == nil)
        #expect(!row.isWaiting)
    }

    @Test("finishing an empty field closes it with nothing added", arguments: ["", "   "])
    func anEmptyFieldCloses(typed: String) {
        let row = Self.adding(typed)
        #expect(row.copied.isEmpty)
        #expect(row.typed == nil)
        #expect(!row.isWaiting)
    }

    @Test("what cannot be read as one address stays in its field and is waited on",
          arguments: ["treasurer@cedarhillyo", "treasurer", "treasurer@", "@cedarhillyo.example",
                      "treasurer@.example", "treasurer@cedarhillyo.", "treasurer@cedar..example",
                      "treasurer @cedarhillyo.example", "a@b@cedarhillyo.example",
                      "bookkeeper@cedarhillyo.example, treasurer@cedarhillyo.example",
                      "Ada Marsh <bookkeeper@cedarhillyo.example>, Bo Lane <treasurer@cedarhillyo.example>",
                      "bookkeeper@cedarhillyo.example; Bo Lane <treasurer@cedarhillyo.example>",
                      "a,treasurer@cedarhillyo.example", "a;treasurer@cedarhillyo.example",
                      "(a)treasurer@cedarhillyo.example", "\"treasurer@cedarhillyo.example"])
    func whatCannotBeReadStays(typed: String) {
        let row = Self.adding(typed)
        #expect(row.copied.isEmpty)
        #expect(row.typed == typed)
        #expect(row.isWaiting)
    }

    @Test("an address is not called unreadable while it is still being typed")
    func typingIsNotJudged() {
        #expect(!Self.typing("treasurer@cedarh").isWaiting)
    }

    @Test("fixing the address or clearing the field ends the wait before the field is left",
          arguments: [Self.second, "", "  "])
    func fixingOrClearingEndsTheWait(then: String) {
        var row = Self.adding("treasurer@cedarhillyo")
        row.type("treasurer@cedarhillyo.")
        #expect(row.isWaiting)
        row.type(then)
        #expect(!row.isWaiting)
        #expect(row.typed == then)
    }

    @Test("Remove takes one address off and leaves the rest and the field as they were")
    func removeTakesOneOff() {
        var row = Self.typing("treas", into: Self.adding(Self.first, Self.second))
        row.remove(Self.first)
        #expect(row.copied == [Self.second])
        #expect(row.typed == "treas")
    }

    @Test("Add someone pressed twice keeps what is already typed")
    func addSomeoneTwiceKeepsTheText() {
        var row = Self.typing("treas")
        row.addSomeone()
        #expect(row.typed == "treas")
    }

    @Test("a field that writes its text back as it goes away opens nothing")
    func aClosedFieldIsNotReopened() {
        var row = Self.adding(Self.first)
        row.type(Self.first)
        #expect(row.typed == nil)
    }
}
