import Foundation
import Testing

/// ovation#42. Where Ovation's own sends go, and who they are from, read from a file on
/// Dan's Mac and never from this repository.
///
/// THE DESTINATION FAILS CLOSED. The first draft of the plan had an environment
/// variable whose ABSENCE meant "send to the real client", which is the inverted
/// default (L42, L72), and a variable does nothing to an app already running. So the
/// send refuses until a destination is written down explicitly, and nothing here has a
/// default that reaches a client.
struct SendingSettingsTests {

    private static func file(_ json: String) throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-sending-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "sending.json")
        try Data(json.utf8).write(to: url)
        return url
    }

    private static let launchDay = LaunchDay(dayKey: "2027-01-01")!
    private static let launchMidnight = BusinessCalendar.startOfDay(forDayKey: "2027-01-01")!

    private static func read(_ url: URL, launch: LaunchCutoff = .confirmed(launchDay),
                             at now: Date = launchMidnight) -> Result<SendingSettings, SendingSettingsRefusal> {
        SendingSettings.read(from: url, launch: launch, at: now)
    }

    private static let fromLaunchDay = #"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clientsFromLaunchDay","testAddress":"second@elsewhere.example"}"#

    @Test("clients from launch day goes to the test address until midnight in New York on that day, and to clients from then on")
    func clientsFromLaunchDay() throws {
        let url = try Self.file(Self.fromLaunchDay)
        let test = SendDestination.testAddress("second@elsewhere.example")

        for (seconds, expected) in [(-86_400.0, test), (-1, test), (0, .clients), (1, .clients), (40_000_000, .clients)] {
            let now = Self.launchMidnight.addingTimeInterval(seconds)
            #expect(try Self.read(url, at: now).get().destination == expected, "\(seconds) seconds from launch midnight")
        }
    }

    @Test("clients from launch day follows a launch day moved later")
    func aLaterLaunchDayIsFollowed() throws {
        let url = try Self.file(Self.fromLaunchDay)
        let later = LaunchCutoff.confirmed(try #require(LaunchDay(dayKey: "2027-01-02")))

        #expect(try Self.read(url, launch: later).get().destination == .testAddress("second@elsewhere.example"))
    }

    @Test("clients from launch day sends nowhere while the launch day is not known", arguments: [
        LaunchCutoff.notConfirmed, .unreadable(stored: "soon"),
    ])
    func withoutALaunchDayNothingGoes(launch: LaunchCutoff) throws {
        let refusal = Self.read(try Self.file(Self.fromLaunchDay), launch: launch).failure

        #expect(refusal == .launchDayNotKnown)
        #expect(refusal?.sentence.contains("Settings, under Bookings") == true)
    }

    @Test("clients from launch day needs its test address, before launch day and after it", arguments: [-1.0, 1])
    func fromLaunchDayNeedsATestAddress(seconds: Double) throws {
        let now = Self.launchMidnight.addingTimeInterval(seconds)
        let none = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clientsFromLaunchDay"}"#)
        let bad = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clientsFromLaunchDay","testAddress":"second at elsewhere"}"#)

        #expect(Self.read(none, at: now).failure == .missing(field: "testAddress"))
        #expect(Self.read(bad, at: now).failure == .notAnAddress(field: "testAddress"))
    }

    @Test("test and clients never follow the launch day", arguments: [-1.0, 1])
    func theOtherTwoStayAsWritten(seconds: Double) throws {
        let now = Self.launchMidnight.addingTimeInterval(seconds)
        let test = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"test","testAddress":"second@elsewhere.example"}"#)
        let clients = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#)

        #expect(try Self.read(test, at: now).get().destination == .testAddress("second@elsewhere.example"))
        #expect(try Self.read(clients, launch: .notConfirmed, at: now).get().destination == .clients)
    }

    @Test("a file naming a test address resolves to that address, and says it is redirected")
    func atestAddressResolves() throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"test","testAddress":"second@elsewhere.example"}"#)

        let settings = try Self.read(url).get()

        #expect(settings.fromName == "Dan Wright")
        #expect(settings.fromEmail == "dan@studio.example")
        #expect(settings.destination == .testAddress("second@elsewhere.example"))
        #expect(settings.destination.recipients(forClient: ["booker@client.example"])
                == ["second@elsewhere.example"])
        #expect(settings.destination.isRedirected)
    }

    @Test("a file naming clients sends to the client's own recipients")
    func clientsResolve() throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#)

        let settings = try Self.read(url).get()

        #expect(settings.destination == .clients)
        #expect(settings.destination.recipients(forClient: ["a@client.example", "b@client.example"])
                == ["a@client.example", "b@client.example"])
        #expect(!settings.destination.isRedirected)
    }

    /// NO FILE IS A REFUSAL, never "send to the client". That is the whole of failing
    /// closed, and the sentence names the file so the remedy is where to look (L111).
    @Test("no settings file refuses, naming where it should be")
    func nofileRefuses() {
        let url = URL(fileURLWithPath: "/nonexistent/ovation-\(UUID().uuidString)/sending.json")

        let refusal = Self.read(url).failure

        #expect(refusal == .noFile(path: url.path))
        #expect(refusal?.sentence.contains(url.path) == true)
    }

    @Test("each missing field is refused by its own name", arguments: [
        (#"{"fromEmail":"dan@studio.example","destination":"clients"}"#, "fromName"),
        (#"{"fromName":"Dan Wright","destination":"clients"}"#, "fromEmail"),
        (#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example"}"#, "destination"),
        (#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"test"}"#, "testAddress"),
    ])
    func amissingFieldIsNamed(json: String, field: String) throws {
        let refusal = Self.read(try Self.file(json)).failure

        #expect(refusal == .missing(field: field))
    }

    /// A BLANK VALUE IS A MISSING ONE: a field present and empty is exactly what a
    /// half-filled template looks like (L67, L138).
    @Test("a field present and blank is refused as missing")
    func ablankFieldIsMissing() throws {
        let url = try Self.file(#"{"fromName":"  ","fromEmail":"dan@studio.example","destination":"clients"}"#)

        #expect(Self.read(url).failure == .missing(field: "fromName"))
    }

    @Test("an address that is not one address is refused, naming the field")
    func anaddressThatIsNotOneIsRefused() throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"test","testAddress":"second at elsewhere"}"#)

        #expect(Self.read(url).failure == .notAnAddress(field: "testAddress"))
    }

    @Test("a destination that is not test, clients or clientsFromLaunchDay is refused")
    func anunknownDestinationIsRefused() throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"client"}"#)

        #expect(Self.read(url).failure == .unknownDestination("client"))
    }

    @Test("a destination that is refused is quoted exactly up to 300 characters, and cut there with the cut showing",
          arguments: [("clients.", "clients."),
                      (String(repeating: "c", count: 300), String(repeating: "c", count: 300)),
                      (String(repeating: "c", count: 5_000), String(repeating: "c", count: 300) + "\u{2026}")])
    func aRefusedDestinationIsQuotedBriefly(destination: String, quoted: String) throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"\#(destination)"}"#)

        let refusal = try #require(Self.read(url).failure)

        #expect(refusal == .unknownDestination(destination))
        #expect(refusal.sentence == "The sending settings say to send to \"\(quoted)\", which is not test, clients or "
            + "clientsFromLaunchDay, so nothing can be sent.")
    }

    @Test("a file that is not JSON is refused as unreadable, not as missing")
    func afileThatIsNotJSONIsUnreadable() throws {
        let url = try Self.file("destination = test")

        guard case .unreadable = Self.read(url).failure else {
            Issue.record("expected unreadable, got \(String(describing: Self.read(url)))")
            return
        }
    }

    // MARK: where the file lives

    /// THE SAME GATE AS THE GOOGLE CREDENTIALS (ovation#425): a test run and a Debug
    /// build are given NO sending settings path, so neither can send whatever file is
    /// on the Mac, and a real Release run is given one beside the store.
    @Test("there is no live sending settings file inside a test run")
    func nolivefileUnderATestRun() {
        #expect(StoreLocation.liveSendingSettingsFile() == nil)
    }

    @Test("a run that may reach live Google is given the file beside the store, and one that may not is given nothing")
    func therealRunIsGivenTheFile() throws {
        let file = try #require(StoreLocation.liveSendingSettingsFile(mayReachLiveGoogle: true))

        #expect(file.lastPathComponent == "sending.json")
        #expect(file.path.contains("/Ovation/"))
        #expect(!file.path.contains("Ovation-Debug"))
        #expect(StoreLocation.liveSendingSettingsFile(mayReachLiveGoogle: false) == nil)
    }

    /// THE FLOOR LISTS IT AS BUILT, so the check that no test run reaches live data
    /// covers this file too, and resolving it inside a test run gives nothing.
    @Test("the floor names the sending settings file as BUILT, and a test run resolves nothing")
    func thefloorNamesTheSettingsFile() {
        let entry = LiveDataFloor.entries.first { $0.name == "liveSendingSettingsFile" }
        #expect(entry?.issue == nil)
        let resolve = entry?.resolve
        #expect(resolve != nil)
        #expect(resolve?() == nil)
    }

    /// WHAT THE SHEET SAYS about a redirected send is derived from the destination
    /// itself, so the sheet and the sender cannot disagree about where it is going
    /// (L64, L455).
    @Test("a redirected destination says, in one sentence, that the client will not get it")
    func aredirectSaysSo() {
        let sentence = SendDestination.testAddress("second@elsewhere.example").warning

        #expect(sentence?.contains("second@elsewhere.example") == true)
        #expect(sentence?.contains("not to the client") == true)
        #expect(SendDestination.clients.warning == nil)
    }

    // MARK: the addresses that are Dan's (ovation#1054)

    @Test("the addresses that are not a client's are the from address, the test address whatever the destination says, and every earlier test address named, as addresses are compared, with the from address as the sending address")
    func dansAddresses() throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"Dan@Studio.example","destination":"clients","testAddress":" second@elsewhere.example","pastTestAddresses":["Old <old@elsewhere.example>","older@elsewhere.example"]}"#)

        #expect(try SendingSettings.yourAddresses(from: url).get().all
                == ["dan@studio.example", "second@elsewhere.example", "old@elsewhere.example",
                    "older@elsewhere.example"])
        #expect(try SendingSettings.yourAddresses(from: url).get().sending == "dan@studio.example")
        #expect(try Self.read(url).get().destination == .clients,
                "reading the test address for this redirected a send")
    }

    @Test("a file with no test address and no earlier ones gives only the from address")
    func onlyTheFromAddress() throws {
        let url = try Self.file(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#)
        #expect(try SendingSettings.yourAddresses(from: url).get().all == ["dan@studio.example"])
    }

    @Test("a file that cannot say which addresses are Dan's is refused rather than read as naming none")
    func unclearFilesAreRefused() throws {
        let noFrom = try Self.file(#"{"destination":"clients"}"#)
        #expect(SendingSettings.yourAddresses(from: noFrom).failure == .missing(field: "fromEmail"))
        let notAList = try Self.file(#"{"fromEmail":"dan@studio.example","pastTestAddresses":"old@elsewhere.example"}"#)
        #expect(SendingSettings.yourAddresses(from: notAList).failure
                == .notAnAddress(field: "pastTestAddresses"))
        let badEntry = try Self.file(#"{"fromEmail":"dan@studio.example","pastTestAddresses":["old elsewhere"]}"#)
        #expect(SendingSettings.yourAddresses(from: badEntry).failure
                == .notAnAddress(field: "pastTestAddresses"))
        let badTest = try Self.file(#"{"fromEmail":"dan@studio.example","testAddress":"nobody"}"#)
        #expect(SendingSettings.yourAddresses(from: badTest).failure
                == .notAnAddress(field: "testAddress"))
        let missing = URL.temporaryDirectory.appending(path: "ovation-sending-\(UUID().uuidString)/sending.json")
        #expect(SendingSettings.yourAddresses(from: missing).failure == .noFile(path: missing.path))
    }
}

extension Result {
    /// The failure, or nil. Read by the tests above as a value rather than a switch.
    var failure: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
