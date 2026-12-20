import Foundation
import Testing

/// ovation#1017, PRD 1f and 1g. The one answer to "was this addressed to the
/// client?", which the test invoice recognizer and the Gmail sent match both ask.
struct ClientAddressesTests {

    private static let client = ClientAddresses(fields: ["Booker@Client.example ", "accounts@client.example"])

    @Test("a message to either of the client's addresses was addressed to the client, whatever the case or the space around it",
          arguments: ["booker@client.example", "BOOKER@CLIENT.EXAMPLE", "  booker@client.example\n",
                      "accounts@client.example"])
    func eitherAddressCounts(recipient: String) {
        #expect(Self.client.areAmong([recipient]))
    }

    @Test("a message to the client and to somebody else was addressed to the client")
    func mixedRecipientsCount() {
        #expect(Self.client.areAmong(["dan.own@icloud.example", "booker@client.example"]))
    }

    @Test("a message to nobody the client is was not addressed to the client",
          arguments: [["dan.own@icloud.example"], ["booker@client.example.evil.example"],
                      ["xbooker@client.example"], [""], []])
    func somebodyElseDoesNotCount(recipients: [String]) {
        #expect(!Self.client.areAmong(recipients))
    }

    @Test("the name a mail header writes in front of an address is not part of it")
    func aheaderNameIsDropped() {
        #expect(Self.client.areAmong(["Cedar Hill Booker <booker@client.example>"]))
        #expect(!Self.client.areAmong(["booker@client.example <dan.own@icloud.example>"]),
                "the address is what stands between the brackets, never the name before them")
    }

    @Test("a field holding several addresses gives each of them, split on a comma or a semicolon")
    func afieldHoldsSeveral() {
        let client = ClientAddresses(fields: ["one@client.example, two@client.example;three@client.example"])

        #expect(client.own == ["one@client.example", "two@client.example", "three@client.example"])
        #expect(client.areAmong(["three@client.example"]))
    }

    @Test("a client with no address on record is nobody a message can have been addressed to",
          arguments: [[String?](), [nil], ["", nil], ["  ", " , ; "]])
    func noAddressMatchesNothing(fields: [String?]) {
        let nobody = ClientAddresses(fields: fields)

        #expect(nobody.own.isEmpty)
        #expect(!nobody.areAmong(["booker@client.example"]))
        #expect(!nobody.areAmong([""]), "an empty recipient must not match an empty address")
    }

    @Test("a client's own addresses are its email and its contract email, both")
    func aclientsOwnAddresses() {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("Booker@client.example")
        client.setContractEmail("accounts@client.example; office@client.example")

        #expect(client.ownAddresses
            == ClientAddresses(fields: ["booker@client.example", "accounts@client.example",
                                        "office@client.example"]))
    }

    // MARK: the addresses a client has left

    private static func client(email: String, contractEmail: String? = nil) -> Client {
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail(email)
        client.setContractEmail(contractEmail)
        return client
    }

    @Test("a client first given its addresses has left none")
    func nothingIsLeftByTheFirstAddresses() {
        let client = Self.client(email: "booker@client.example", contractEmail: "accounts@client.example")

        #expect(client.pastAddresses == nil)
    }

    @Test("an email that changes stays one of the client's own addresses, beside the new one")
    func anemailTheClientLeftIsStillItsOwn() {
        let client = Self.client(email: "Booker@Client.example", contractEmail: "accounts@client.example")

        client.setEmail("new.booker@client.example")

        #expect(client.email == "new.booker@client.example")
        #expect(client.pastAddresses == ["booker@client.example"])
        #expect(client.ownAddresses
            == ClientAddresses(fields: ["new.booker@client.example", "accounts@client.example",
                                        "booker@client.example"]))
        #expect(client.ownAddresses.areAmong(["BOOKER@client.example"]))
    }

    @Test("a contract email that changes or is taken away stays one of the client's own addresses",
          arguments: [String?.none, "treasurer@client.example", ""])
    func acontractEmailTheClientLeftIsStillItsOwn(next: String?) {
        let client = Self.client(email: "booker@client.example", contractEmail: "accounts@client.example")

        client.setContractEmail(next)

        #expect(client.contractEmail == next)
        #expect(client.pastAddresses == ["accounts@client.example"])
        #expect(client.ownAddresses.areAmong(["accounts@client.example"]))
    }

    @Test("a field that held several addresses leaves each one it no longer holds, and not the one it kept")
    func eachAddressOfAFieldIsKept() {
        let client = Self.client(email: "one@client.example, two@client.example; three@client.example")

        client.setEmail("two@client.example")

        #expect(client.pastAddresses == ["one@client.example", "three@client.example"])
    }

    @Test("the same address written again, in another case or with space around it, leaves nothing behind")
    func thesameAddressAgainLeavesNothing() {
        let client = Self.client(email: "booker@client.example", contractEmail: "accounts@client.example")

        client.setEmail("  Booker@Client.Example ")
        client.setContractEmail("accounts@client.example")

        #expect(client.pastAddresses == nil)
    }

    @Test("an address left more than once is kept once, in the order the client left them")
    func anaddressIsKeptOnce() {
        let client = Self.client(email: "first@client.example")

        client.setEmail("second@client.example")
        client.setEmail("first@client.example")
        client.setEmail("third@client.example")

        #expect(client.pastAddresses == ["first@client.example", "second@client.example"])
        #expect(client.ownAddresses
            == ClientAddresses(fields: ["first@client.example", "second@client.example",
                                        "third@client.example"]))
    }

    // MARK: used before, and removing one (ovation#1055, PRD 38d)

    @Test("the addresses a client used before are the ones it left and does not hold again, in the order it left them")
    func usedBeforeLeavesOutWhatTheClientHoldsAgain() {
        let client = Self.client(email: "first@client.example", contractEmail: "accounts@client.example")

        client.setEmail("second@client.example")
        client.setEmail("first@client.example")
        client.setContractEmail("treasurer@client.example")

        #expect(client.pastAddresses
                == ["first@client.example", "second@client.example", "accounts@client.example"])
        #expect(client.addressesUsedBefore == ["second@client.example", "accounts@client.example"])
        #expect(Self.client(email: "booker@client.example").addressesUsedBefore.isEmpty)
    }

    @Test("removing an address used before takes it off the client's own addresses, whatever its case, and leaves the rest")
    func removingAnAddressUsedBefore() {
        let client = Self.client(email: "booker@client.example")
        client.setEmail("dan.own@icloud.example")
        client.setEmail("treasurer@client.example")

        #expect(client.forgetPastAddress(" Dan.Own@iCloud.example "))

        #expect(client.pastAddresses == ["booker@client.example"])
        #expect(!client.ownAddresses.areAmong(["dan.own@icloud.example"]))
        #expect(client.ownAddresses.areAmong(["booker@client.example"]))
        #expect(client.email == "treasurer@client.example")
    }

    @Test("removing the last address used before leaves none known")
    func removingTheLastLeavesNone() {
        let client = Self.client(email: "dan.own@icloud.example")
        client.setEmail("booker@client.example")

        #expect(client.forgetPastAddress("dan.own@icloud.example"))

        #expect(client.pastAddresses == nil)
        #expect(client.addressesUsedBefore.isEmpty)
    }

    @Test("an address the client holds now, or never had, is not removed, and nothing changes",
          arguments: ["booker@client.example", "first@client.example", "stranger@elsewhere.example"])
    func onlyAnAddressUsedBeforeIsRemoved(address: String) {
        let client = Self.client(email: "first@client.example")
        client.setEmail("booker@client.example")
        client.setContractEmail("first@client.example")

        #expect(!client.forgetPastAddress(address))

        #expect(client.pastAddresses == ["first@client.example"])
        #expect(client.ownAddresses.areAmong([address]) == (address != "stranger@elsewhere.example"))
    }
}
