// Probe 6, ovation#41. The pass marks live in docs/SENT-MATCH-PROBE.md and are fixed before
// any run; this decides each one from what it read. Built and run by
// scripts/measure-sent-match.sh, whose header says how to call it.
//
// THE SEARCH AND THE JUDGMENT ARE THE APP'S. `SentFolderMatch.read` is compiled from
// the app's own file (a symlink beside this one), so a mark met here is met by the code
// the hourly check runs, not by a neighbor of it.
//
// IT ALSO MEASURES A CORRECTION'S OWN SEARCH (ovation#1002, Dan's Q4 on ovation#952), given
// invoices Ovation sent a correction for: `SentFolderMatch.readCorrection`, the search the
// hourly check settles a lost correction by. Every mark met with those given records a second
// pass, the one that search waits on; with none given it is not measured and not recorded.
//
// IT READS GMAIL ONLY. It asks Google for gmail.readonly alone, it opens no browser, and
// it writes nothing to Ovation's store or to Gmail. It changes only these: the sign in's
// own token file, when Google hands back a fresh access token, exactly as the app does on
// every read, and, when every mark is met and on nothing less, the setting that lets the
// app's hourly check record what it finds (`SentMatchProbePass`, ovation#45) and, where
// corrected invoices were given, the one that lets it settle a lost correction.
//
// THE PASS IS READ BACK BY ANOTHER PROCESS before it is reported as recorded. This
// process's own defaults answer with the value it set even when the write never landed,
// which was measured in a folder it could not write; `defaults read` answers from what
// was stored.
//
// IT PRINTS IDS AND BOOLEANS. Each message is fetched restricted to its id, labelIds,
// internalDate and its To, Cc and Bcc headers (`GmailRESTMailbox`), which the app
// compares with a client's addresses (ovation#1017). The match reads them here too,
// and hands the probe only whether a sent message carried one that could be read.
// Nothing here prints even the rest beyond the booleans the doc names, so no
// subject, address or snippet can reach a terminal (docs/PRIVACY-FLOOR.md).
// scripts/test-output-privacy.sh drives it with a client name planted in a message
// Gmail should never have returned.
//
// A RUN THAT COULD NOT READ GMAIL JUDGES NOTHING. Any reading that failed, partway or at
// the start, ends the run with exit 3 and no marks, because a mark judged on the numbers
// that happened to be read describes a smaller list than the one given.
//
// OVATION_SENT_MATCH_FIXTURE and OVATION_SENT_MATCH_CREDENTIALS_DIR are test seams, for
// scripts/test-measure-sent-match.sh: a file standing in for Gmail, and a folder standing
// in for the app's sign in. OVATION_SENT_MATCH_PASS_DOMAIN names the defaults domain the
// pass goes to in place of the installed app's, and a run using either of the other two
// must name it, so no run over a stand in can record a pass for the installed app. None
// is needed to run it for real.
import BackstageGoogle
import Foundation

enum ProbeExit: Int32 {
    case everyMarkMet = 0
    case aMarkMissed = 1
    case unmeasured = 2
    case couldNotRun = 3
    case usedWrongly = 4
    case passNotRecorded = 5
}

/// Why the probe stopped short of judging, in the sentence it prints.
struct Refusal: Error {
    let sentence: String
    init(_ sentence: String) { self.sentence = sentence }
}

func finish(_ code: ProbeExit, refusal: String? = nil) -> Never {
    if let refusal { FileHandle.standardError.write(Data((refusal + "\n").utf8)) }
    exit(code.rawValue)
}

let usage = """
Usage: scripts/measure-sent-match.sh --outside <numbers> --ovation <numbers> --not-sent <numbers>
                                     [--corrected <numbers>]
       Each list is invoice numbers separated by commas, or "" for none. Every flag is
       given once, --corrected may be left out, and no number is in two lists.
"""

/// Invoices Ovation sent a correction for that went (ovation#1002). Optional: with
/// none, a correction's own search is not measured and its pass is not recorded.
let correctedFlag = "--corrected"
let correctedTitle = "CORRECTED BY OVATION"

// MARK: the three lists

enum ProbeList: CaseIterable {
    case outside, ovation, notSent

    var flag: String {
        switch self {
        case .outside: "--outside"
        case .ovation: "--ovation"
        case .notSent: "--not-sent"
        }
    }

    var title: String {
        switch self {
        case .outside: "SENT FROM OUTSIDE OVATION"
        case .ovation: "SENT BY OVATION"
        case .notSent: "KNOWN NOT SENT"
        }
    }

    /// The doc's Enough cases mark.
    var fewestCases: Int {
        switch self {
        case .outside: 3
        case .ovation: 2
        case .notSent: 3
        }
    }
}

struct GivenLists {
    let lists: [ProbeList: [Int64]]
    /// The corrected invoices, empty where none were given.
    let corrected: [Int64]
}

func parse(_ arguments: [String]) -> Result<GivenLists, Refusal> {
    var lists: [ProbeList: [Int64]] = [:]
    var corrected: [Int64]?
    var remaining = arguments[...]
    while let flag = remaining.popFirst() {
        let list = ProbeList.allCases.first(where: { $0.flag == flag })
        guard list != nil || flag == correctedFlag else {
            let place = arguments.count - remaining.count
            return .failure(Refusal("Argument \(place) is not one of --outside, --ovation, --not-sent or --corrected."))
        }
        let givenBefore = list.map { lists[$0] != nil } ?? (corrected != nil)
        guard !givenBefore else { return .failure(Refusal("\(flag) was given twice.")) }
        guard let value = remaining.popFirst() else { return .failure(Refusal("\(flag) needs a list of numbers.")) }
        var numbers: [Int64] = []
        if !value.isEmpty {
            // A REFUSAL NAMES THE ENTRY BY ITS PLACE, never its text: what was typed in
            // place of a number could be anything, a client's name included.
            for (place, part) in value.split(separator: ",", omittingEmptySubsequences: false).enumerated() {
                let text = part.trimmingCharacters(in: .whitespaces)
                guard let number = Int64(text), number > 0, text.allSatisfy(\.isASCII) else {
                    return .failure(Refusal("Entry \(place + 1) of \(flag) is not an invoice number."))
                }
                numbers.append(number)
            }
        }
        if let list { lists[list] = numbers } else { corrected = numbers }
    }
    for list in ProbeList.allCases where lists[list] == nil {
        return .failure(Refusal("\(list.flag) is missing. Give \"\" where there are none."))
    }
    var seen: Set<Int64> = []
    for number in ProbeList.allCases.flatMap({ lists[$0] ?? [] }) + (corrected ?? []) {
        guard seen.insert(number).inserted else {
            return .failure(Refusal("Invoice \(number) is given twice, and one invoice cannot be in two lists."))
        }
    }
    return .success(GivenLists(lists: lists, corrected: corrected ?? []))
}

// MARK: where Gmail is read from

/// The only scope the probe asks for, one the app is approved for
/// (`OvationGmail.approvedScopes`; test-measure-sent-match.sh holds the two together).
let readScope = "https://www.googleapis.com/auth/gmail.readonly"

let noSignIn = "COULD NOT RUN: Ovation has no Gmail sign in that can read mail, so nothing was judged. "
    + "The next Send from Ovation asks you to sign in to Google again; run this again after that."

@MainActor
func mailbox(environment: [String: String]) -> Result<any GmailMailboxReading, Refusal> {
    if let fixture = environment["OVATION_SENT_MATCH_FIXTURE"] {
        return FixtureMailbox.load(fixture)
    }
    let directory = environment["OVATION_SENT_MATCH_CREDENTIALS_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? StoreLocation.liveCredentialsDirectory()
    guard let directory else {
        return .failure(Refusal("COULD NOT RUN: this build of the probe may not reach live Google, "
            + "which only a Release build outside a test run may, so nothing was judged."))
    }
    let manager: GmailAuthManager
    do {
        manager = try GmailAuthManager(credentialsDirectory: directory, scopes: [readScope],
                                       productName: "Ovation")
    } catch {
        return .failure(Refusal("COULD NOT RUN: Gmail could not be set up (\(error.localizedDescription)), "
            + "so nothing was judged."))
    }
    guard manager.isConnected else { return .failure(Refusal(noSignIn)) }
    return .success(GmailRESTMailbox(token: { try await manager.validAccessToken() }))
}

/// Gmail as a file, for the suite. Searches are keyed by invoice number and answered only
/// for the app's own query for that number, an invoice's under "searches" and a
/// correction's under "correctionSearches", so a probe searching anything else finds nothing.
struct FixtureMailbox: GmailMailboxReading {
    enum Search: Sendable {
        case found(ids: [String], hasMore: Bool)
        case fails(GmailReadFailure)
    }

    /// Every search answered, by the app's own query.
    let searches: [String: Search]
    let messages: [String: Data]

    static func load(_ path: String) -> Result<any GmailMailboxReading, Refusal> {
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(Refusal("COULD NOT RUN: the fixture mailbox at \(path) could not be read."))
        }
        var searches: [String: Search] = [:]
        let kinds: [(field: String, query: (Int64) -> String)] = [
            ("searches", SentFolderMatch.query(for:)), ("correctionSearches", SentFolderMatch.correctionQuery(for:)),
        ]
        for kind in kinds {
            for (key, value) in (root[kind.field] as? [String: [String: Any]]) ?? [:] {
                guard let number = Int64(key) else { continue }
                let query = kind.query(number)
                switch value["fail"] {
                case let status as Int: searches[query] = .fails(.answered(status: status))
                case let word as String where word == "unreachable": searches[query] = .fails(.unreachable)
                case let word as String where word == "unreadable": searches[query] = .fails(.unreadable)
                default:
                    searches[query] = .found(ids: (value["ids"] as? [String]) ?? [],
                                             hasMore: (value["hasMore"] as? Bool) ?? false)
                }
            }
        }
        var messages: [String: Data] = [:]
        for (id, value) in (root["messages"] as? [String: Any]) ?? [:] {
            messages[id] = try? JSONSerialization.data(withJSONObject: value)
        }
        return .success(FixtureMailbox(searches: searches, messages: messages))
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        guard let entry = searches[query] else {
            return SentFolderSearchPage(messageIDs: [], hasMore: false)
        }
        switch entry {
        case .fails(let failure): throw failure
        case .found(let ids, let hasMore):
            return SentFolderSearchPage(messageIDs: Array(ids.prefix(maxResults)),
                                        hasMore: hasMore || ids.count > maxResults)
        }
    }

    func message(_ id: String) async throws -> Data {
        guard let data = messages[id] else { throw GmailReadFailure.answered(status: 404) }
        return data
    }
}

// MARK: reading and judging

/// A reading Gmail did not finish, which says nothing about the invoice.
func failedToRead(_ verdict: SentFolderVerdict) -> String? {
    switch verdict {
    case .mailboxUnreachable: return "Gmail could not be reached, or would not let the probe read"
    case .couldNotDetermine(.gmailFailed(let status)): return "Gmail answered with error \(status)"
    case .couldNotDetermine(.gmailAnswerUnreadable): return "Gmail's answer to a search could not be read"
    case .couldNotDetermine(.readingFailed): return "the reading failed outside Gmail's own errors"
    case .couldNotDetermine(.unreadableMessage(let id)): return "Gmail's answer for message \(id) could not be read"
    case .sentByUser, .noSentMessage, .couldNotDetermine: return nil
    }
}

/// What the reading came to. NOT WHAT THE APP WOULD RECORD: the app also ignores a
/// sent message that was not addressed to the invoice's client, and the probe asks
/// about nobody.
func cameTo(_ verdict: SentFolderVerdict) -> String {
    switch verdict {
    case .sentByUser: "sent"
    case .noSentMessage: "not sent"
    case .couldNotDetermine(.labelIdsMissing): "could not determine (a candidate has no labelIds)"
    case .couldNotDetermine(.sentMomentMissing): "could not determine (a sent candidate has no internalDate)"
    case .couldNotDetermine(.moreCandidatesThanRead): "could not determine (more matches than it reads in one pass)"
    case .couldNotDetermine(.recipientsMissing): "could not determine (a sent candidate has no recipient it can read)"
    case .couldNotDetermine, .mailboxUnreachable: "nothing (Gmail could not be read)"
    }
}

func yes(_ value: Bool) -> String { value ? "yes" : "no" }

/// A sent message's recipients, which a message not accepted as sent is never asked.
func read(_ value: Bool?) -> String { value.map(yes) ?? "not asked" }

func list(_ numbers: [Int64]) -> String {
    numbers.isEmpty ? "none" : numbers.map { String($0) }.joined(separator: ", ")
}

/// Where a full pass is recorded: the installed app's own domain, unless a run names
/// another. A run over a stand in for Gmail or for the sign in must name one.
func passDomain(environment: [String: String]) -> Result<String, Refusal> {
    if let named = environment["OVATION_SENT_MATCH_PASS_DOMAIN"], !named.isEmpty { return .success(named) }
    if environment["OVATION_SENT_MATCH_FIXTURE"] != nil || environment["OVATION_SENT_MATCH_CREDENTIALS_DIR"] != nil {
        return .failure(Refusal("a run over a stand in for Gmail or for the sign in must name "
            + "OVATION_SENT_MATCH_PASS_DOMAIN, so it can never record a pass for the installed app."))
    }
    return .success(SentMatchProbePass.shippingDomain)
}

/// Records a pass, then reads it back through `defaults`, as another process would:
/// the invoices' pass, or with `forCorrections` the pass a lost correction waits on.
func recordThePass(in domain: String, forCorrections: Bool = false) -> Bool {
    guard let defaults = UserDefaults(suiteName: domain) else { return false }
    let pass = SentMatchProbePass(defaults: defaults)
    let key = forCorrections ? SentMatchProbePass.correctionsKey : SentMatchProbePass.key
    if forCorrections { pass.recordForCorrections(at: Date()) } else { pass.record(at: Date()) }
    defaults.synchronize()
    guard let written = defaults.object(forKey: key) as? String else { return false }
    let reading = Process()
    reading.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
    reading.arguments = ["read", domain, key]
    let output = Pipe()
    reading.standardOutput = output
    reading.standardError = FileHandle.nullDevice
    do { try reading.run() } catch { return false }
    let readBack = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    reading.waitUntilExit()
    return reading.terminationStatus == 0
        && readBack.trimmingCharacters(in: .whitespacesAndNewlines) == written
}

@MainActor
func run() async -> Never {
    let lists: [ProbeList: [Int64]]
    let corrected: [Int64]
    switch parse(Array(CommandLine.arguments.dropFirst())) {
    case .success(let parsed):
        lists = parsed.lists
        corrected = parsed.corrected
    case .failure(let problem): finish(.usedWrongly, refusal: "USED WRONGLY: \(problem.sentence)\n\(usage)")
    }
    let domain: String
    switch passDomain(environment: ProcessInfo.processInfo.environment) {
    case .success(let named): domain = named
    case .failure(let problem): finish(.usedWrongly, refusal: "USED WRONGLY: \(problem.sentence)")
    }

    let reader: any GmailMailboxReading
    switch mailbox(environment: ProcessInfo.processInfo.environment) {
    case .success(let made): reader = made
    case .failure(let refusal): finish(.couldNotRun, refusal: refusal.sentence)
    }

    var readings: [(list: ProbeList, reading: SentFolderReading)] = []
    for list in ProbeList.allCases {
        for number in lists[list] ?? [] {
            // NOBODY IN PARTICULAR. The app also ignores a sent message not addressed
            // to the invoice's client (ovation#1017); the probe is given numbers and
            // reads no store, so it knows no client. What it can judge of that is
            // whether each sent message came back with a recipient at all.
            let reading = await SentFolderMatch.read(number: number, addressedTo: .notJudged,
                                                     recorded: .none, from: reader)
            if let failure = failedToRead(reading.verdict) {
                finish(.couldNotRun, refusal: "COULD NOT RUN: \(failure) while reading invoice \(number), "
                    + "so nothing was judged and no mark is reported as met.")
            }
            readings.append((list, reading))
        }
    }

    // A CORRECTION'S OWN SEARCH (ovation#1002), only where corrected invoices are
    // given: for each of them, where it must find the correction, and for every
    // invoice in the three lists, which were never corrected, where it must find
    // nothing, so the first send cannot answer for a correction. The app also
    // counts only a message sent after the correction's send began, to an address
    // it went to; the probe knows neither, so it asks from any moment, about nobody.
    var correctionReadings: [(title: String, wanted: Bool, reading: SentFolderReading)] = []
    if !corrected.isEmpty {
        let asked = corrected.map { (correctedTitle, true, $0) }
            + ProbeList.allCases.flatMap { list in (lists[list] ?? []).map { (list.title, false, $0) } }
        for (title, wanted, number) in asked {
            let reading = await SentFolderMatch.readCorrection(number: number, addressedTo: .notJudged,
                                                               sentSince: .distantPast, recorded: .none, from: reader)
            if let failure = failedToRead(reading.verdict) {
                finish(.couldNotRun, refusal: "COULD NOT RUN: \(failure) while reading the correction to invoice "
                    + "\(number), so nothing was judged and no mark is reported as met.")
            }
            correctionReadings.append((title, wanted, reading))
        }
    }

    var out: [String] = []
    let printed = readings.map { (heading: $0.list.title, reading: $0.reading) }
        + correctionReadings.map { (heading: "CORRECTION SEARCH, \($0.title)", reading: $0.reading) }
    for (heading, reading) in printed {
        out.append("\(heading) \(reading.number): \(reading.candidates.count) candidates; "
            + "with the addressee not judged, the reading came to: \(cameTo(reading.verdict))")
        for candidate in reading.candidates {
            out.append("  message \(candidate.messageID): labelIds \(yes(candidate.hasLabelIds)), "
                + "SENT \(yes(candidate.carriesSent)), DRAFT \(yes(candidate.carriesDraft)), "
                + "accepted as sent \(yes(candidate.acceptedAsSent)), "
                + "recipients read \(read(candidate.recipientsRead))")
        }
    }

    // NO CLOSURE IS PASSED IN: Xcode 26.6 refuses any closure parameter called from
    // this nested function ("sending 'test' risks causing data races"), whether
    // through filter or in a loop, while Xcode 27 accepts both.
    func numbers(_ list: ProbeList, found wanted: Bool) -> [Int64] {
        var matched: [Int64] = []
        for item in readings where item.list == list
            && item.reading.candidates.contains(where: \.acceptedAsSent) == wanted {
            matched.append(item.reading.number)
        }
        return matched
    }
    // EVERY CANDIDATE, a correction search's too, is held to the marks about drafts,
    // labels and recipients: the app judges both searches' messages alike.
    let candidates = printed.flatMap(\.reading.candidates)
    let correctionsMissed = correctionReadings
        .filter { $0.wanted && !$0.reading.candidates.contains(where: \.acceptedAsSent) }.map(\.reading.number)
    let correctionsConfused = correctionReadings
        .filter { !$0.wanted && $0.reading.candidates.contains(where: \.acceptedAsSent) }.map(\.reading.number)
    let outsideMissed = numbers(.outside, found: false)
    let controlMissed = numbers(.ovation, found: false)
    let falsePositives = numbers(.notSent, found: true)
    let draftsAccepted = candidates.filter { $0.carriesDraft && $0.acceptedAsSent }.map(\.messageID)
    let draftsSeen = candidates.filter(\.carriesDraft).count
    let unlabelled = candidates.filter { !$0.hasLabelIds }.map(\.messageID)
    let withoutRecipients = candidates.filter { $0.recipientsRead == false }.map(\.messageID)
    let short = ProbeList.allCases.filter { (lists[$0] ?? []).count < $0.fewestCases }

    out.append("Totals")
    for list in ProbeList.allCases {
        let given = lists[list] ?? []
        let foundSent = numbers(list, found: true).count
        out.append("  \(list.title): \(given.count) given, \(foundSent) with a candidate accepted as sent")
    }
    out.append("  \(correctedTitle): \(corrected.count) given, "
        + "\(corrected.count - correctionsMissed.count) whose correction search has a candidate accepted as sent")
    out.append("  candidates: \(candidates.count), carrying DRAFT: \(draftsSeen), "
        + "DRAFT accepted as sent: \(draftsAccepted.count), without labelIds: \(unlabelled.count), "
        + "sent with no recipient it could read: \(withoutRecipients.count)")

    var missed: [String] = []
    var unmeasured: [String] = []
    func mark(_ name: String, _ met: Bool, _ detail: String) {
        out.append("  \(name): \(met ? "met" : "MISSED") (\(detail))")
        if !met { missed.append(name) }
    }
    out.append("Marks")
    mark("Found outside Ovation", outsideMissed.isEmpty, "missed: \(list(outsideMissed))")
    mark("Found, control", controlMissed.isEmpty, "missed: \(list(controlMissed))")
    mark("No false positives", falsePositives.isEmpty, "accepted as sent: \(list(falsePositives))")
    mark("Drafts refused", draftsAccepted.isEmpty,
         "accepted: \(draftsAccepted.isEmpty ? "none" : draftsAccepted.joined(separator: ", "))")
    mark("Labels present", unlabelled.isEmpty,
         "without labelIds: \(unlabelled.isEmpty ? "none" : unlabelled.joined(separator: ", "))")
    // THE APP COUNTS A SENT MESSAGE ONLY BY WHO IT WAS ADDRESSED TO, so a mailbox
    // that hands sent messages back without their recipients is one it records
    // nothing from, however well the rest is judged.
    mark("Recipients present", withoutRecipients.isEmpty,
         "sent with no recipient it could read: "
            + "\(withoutRecipients.isEmpty ? "none" : withoutRecipients.joined(separator: ", "))")
    if !corrected.isEmpty {
        mark("Correction found", correctionsMissed.isEmpty, "missed: \(list(correctionsMissed))")
        mark("Correction told apart", correctionsConfused.isEmpty,
             "never corrected, yet the correction search accepted a message as sent: \(list(correctionsConfused))")
    }
    if draftsSeen == 0 {
        out.append("  Drafts seen: UNMEASURED (no candidate carried DRAFT; make the draft control and run again)")
        unmeasured.append("Drafts seen")
    } else {
        out.append("  Drafts seen: met (\(draftsSeen))")
    }
    if short.isEmpty {
        out.append("  Enough cases: met")
    } else {
        let gaps = short.map { "\((lists[$0] ?? []).count) of \($0.fewestCases) \($0.title)" }
        out.append("  Enough cases: UNMEASURED (\(gaps.joined(separator: "; ")))")
        unmeasured.append("Enough cases")
    }

    out.append("Reported, not judged")
    let several = readings.filter { $0.reading.candidates.filter(\.acceptedAsSent).count > 1 }.map(\.reading.number)
    let tooMany = readings.filter { $0.reading.verdict == .couldNotDetermine(.moreCandidatesThanRead) }
        .map(\.reading.number)
    out.append("  numbers with more than one candidate accepted as sent: \(list(several))")
    out.append("  numbers with more matches than the app reads in one pass: \(list(tooMany))")
    out.append("  who each sent message was addressed to: the probe knows no client, so a number "
        + "found here is one the app records only where that message went to the invoice's client")

    // A MISSED MARK WINS OVER UNMEASURED: the miss is a finding whatever else is short.
    let code: ProbeExit
    if !missed.isEmpty {
        out.append("Result: A MARK MISSED (\(missed.joined(separator: ", ")))")
        code = .aMarkMissed
    } else if !unmeasured.isEmpty {
        out.append("Result: UNMEASURED (\(unmeasured.joined(separator: ", "))): not a pass")
        code = .unmeasured
    } else {
        out.append("Result: EVERY MARK MET")
        code = .everyMarkMet
    }
    print(out.joined(separator: "\n"))
    if code == .everyMarkMet {
        guard recordThePass(in: domain) else {
            finish(.passNotRecorded, refusal: "COULD NOT RECORD: every mark was met, but the pass could not "
                + "be written where Ovation reads it, so Ovation still records nothing from Gmail. Run this again.")
        }
        print("Recorded the pass where Ovation reads it: from its next hourly check, Ovation records "
            + "what it finds in Gmail.")
        // A LOST CORRECTION WAITS ON A PASS THAT MEASURED ITS OWN SEARCH, so a run
        // given no corrected invoice records only the invoices' pass, and says so.
        if corrected.isEmpty {
            print("Corrections: not measured, since no --corrected invoices were given, so Ovation still "
                + "settles no lost correction from Gmail.")
        } else {
            guard recordThePass(in: domain, forCorrections: true) else {
                finish(.passNotRecorded, refusal: "COULD NOT RECORD: every mark was met, but the corrections' pass "
                    + "could not be written where Ovation reads it, so Ovation still settles no lost correction "
                    + "from Gmail. Run this again.")
            }
            print("Recorded the corrections' pass where Ovation reads it: from its next hourly check, Ovation "
                + "settles a lost correction it finds in Gmail.")
        }
    }
    finish(code)
}

await run()
