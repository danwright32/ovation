// Probe 6, ovation#41. The pass marks live in docs/SENT-MATCH-PROBE.md and are fixed before
// any run; this decides each one from what it read. Built and run by
// scripts/measure-sent-match.sh, whose header says how to call it.
//
// THE SEARCH AND THE JUDGMENT ARE THE APP'S, compiled from the app's own files (symlinks
// beside this one): `SentFolderMatch.read` for a first send, `readCorrection` for a
// correction, `UnconfirmedResends.read` for a reminder or a copy. So a mark met here is met
// by the code the hourly check runs, not by a neighbor of it.
//
// ONE PASS PER KIND OF EMAIL (Dan, ovation#41, 2026-12-18 and 2026-12-21). First sends are
// measured on every run; corrections, reminders and copies only where invoices Ovation sent
// one of are given. A pass names the marks it was judged against, and the app counts one
// that lacks a mark it asks for as no pass.
//
// IT READS GMAIL ONLY. It asks Google for gmail.readonly alone, it opens no browser, and
// it writes nothing to Ovation's store or to Gmail. It changes only the sign in's own token
// file, when Google hands back a fresh access token, exactly as the app does on every read,
// and, when every mark is met and on nothing less, the passes (`SentMatchProbePass`).
//
// A PASS IS READ BACK BY ANOTHER PROCESS before it is reported as recorded. This process's
// own defaults answer with the value it set even when the write never landed, which was
// measured in a folder it could not write; `defaults read` answers from what was stored.
//
// IT PRINTS IDS AND BOOLEANS (docs/PRIVACY-FLOOR.md). A message is fetched restricted to its
// id, labelIds, internalDate and To, Cc and Bcc headers, and one that may be a reminder or a
// copy also to its thread, Subject and Message-ID, as the app fetches it. Those are compared
// and dropped, so no subject or address can reach a terminal.
// scripts/test-output-privacy.sh drives it with a client name planted in both.
//
// A RUN THAT COULD NOT READ GMAIL JUDGES NOTHING. Any reading that failed, partway or at
// the start, ends the run with exit 3 and no marks, because a mark judged on the numbers
// that happened to be read describes a smaller list than the one given.
//
// OVATION_SENT_MATCH_FIXTURE and OVATION_SENT_MATCH_CREDENTIALS_DIR are test seams, for
// scripts/test-measure-sent-match.sh: a file standing in for Gmail, and a folder standing
// in for the app's sign in. OVATION_SENT_MATCH_PASS_DOMAIN names the defaults domain the
// passes go to in place of the installed app's, and a run using either of the other two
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

struct Refusal: Error {
    let sentence: String
    init(_ sentence: String) { self.sentence = sentence }
}

func finish(_ code: ProbeExit, refusal: String? = nil) -> Never {
    if let refusal { FileHandle.standardError.write(Data((refusal + "\n").utf8)) }
    exit(code.rawValue)
}

let usage = """
Usage: scripts/measure-sent-match.sh --ovation <numbers> --not-sent <numbers>
                                     [--corrected <numbers>] [--reminded <numbers>] [--copied <numbers>]
       Each list is invoice numbers separated by commas, or "" for none. The first two are
       needed and the others may be left out. Each flag is given once.
"""

enum ProbeList: CaseIterable {
    case ovation, notSent, corrected, reminded, copied

    static let needed: [ProbeList] = [.ovation, .notSent]

    var flag: String {
        switch self {
        case .ovation: "--ovation"
        case .notSent: "--not-sent"
        case .corrected: "--corrected"
        case .reminded: "--reminded"
        case .copied: "--copied"
        }
    }

    var title: String {
        switch self {
        case .ovation: "SENT BY OVATION"
        case .notSent: "KNOWN NOT SENT"
        case .corrected: "CORRECTED BY OVATION"
        case .reminded: "REMINDED BY OVATION"
        case .copied: "COPIED BY OVATION"
        }
    }

    var fewestCases: Int {
        switch self {
        case .ovation: 2
        case .notSent: 3
        case .corrected, .reminded, .copied: 0
        }
    }

    var isAResend: Bool { self == .reminded || self == .copied }
}

extension SentMatchKind {
    var list: ProbeList {
        switch self {
        case .firstSend: .ovation
        case .correction: .corrected
        case .reminder: .reminded
        case .copy: .copied
        }
    }

    var plural: String {
        switch self {
        case .firstSend: "first sends"
        case .correction: "corrections"
        case .reminder: "reminders"
        case .copy: "copies"
        }
    }

    var subjectBeginnings: [String] {
        switch self {
        case .firstSend, .correction: []
        case .reminder: ["Re: ", "Reminder: "]
        case .copy: ["Copy: "]
        }
    }
}

extension SentMatchMark {
    var title: String {
        let words = rawValue.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

typealias GivenLists = [ProbeList: [Int64]]

func parse(_ arguments: [String]) -> Result<GivenLists, Refusal> {
    var lists: GivenLists = [:]
    var remaining = arguments[...]
    while let flag = remaining.popFirst() {
        guard let list = ProbeList.allCases.first(where: { $0.flag == flag }) else {
            let place = arguments.count - remaining.count
            let known = ProbeList.allCases.map(\.flag).joined(separator: ", ")
            return .failure(Refusal("Argument \(place) is not one of \(known)."))
        }
        guard lists[list] == nil else { return .failure(Refusal("\(flag) was given twice.")) }
        guard let value = remaining.popFirst() else { return .failure(Refusal("\(flag) needs a list of numbers.")) }
        var numbers: [Int64] = []
        if !value.isEmpty {
            for (place, part) in value.split(separator: ",", omittingEmptySubsequences: false).enumerated() {
                let text = part.trimmingCharacters(in: .whitespaces)
                guard let number = Int64(text), number > 0, text.allSatisfy(\.isASCII) else {
                    return .failure(Refusal("Entry \(place + 1) of \(flag) is not an invoice number."))
                }
                numbers.append(number)
            }
        }
        lists[list] = numbers
    }
    for list in ProbeList.needed where lists[list] == nil {
        return .failure(Refusal("\(list.flag) is missing. Give \"\" where there are none."))
    }
    return lists.contradiction.map { .failure(Refusal($0)) } ?? .success(lists)
}

extension GivenLists {
    var contradiction: String? {
        let never = Set(self[.notSent] ?? [])
        var firstSends: Set<Int64> = []
        for list in ProbeList.allCases {
            var here: Set<Int64> = []
            for number in self[list] ?? [] {
                if !here.insert(number).inserted { return "Invoice \(number) is given twice in \(list.flag)." }
                if list != .notSent, never.contains(number) {
                    return "Invoice \(number) cannot be both known not sent and in \(list.flag)."
                }
                if !list.isAResend, !firstSends.insert(number).inserted {
                    return "Invoice \(number) was corrected, so it cannot also be in --ovation, which shows a "
                        + "correction's search finds nothing for an invoice never corrected."
                }
            }
        }
        return nil
    }
}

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

struct FixtureMailbox: GmailMailboxReading {
    enum Search: Sendable {
        case found(ids: [String], hasMore: Bool)
        case fails(GmailReadFailure)

        init(_ value: [String: Any]) {
            switch value["fail"] {
            case let status as Int: self = .fails(.answered(status: status))
            case let word as String where word == "unreachable": self = .fails(.unreachable)
            case let word as String where word == "unreadable": self = .fails(.unreadable)
            default: self = .found(ids: (value["ids"] as? [String]) ?? [], hasMore: (value["hasMore"] as? Bool) ?? false)
            }
        }
    }

    let searches: [String: Search]
    let messages: [String: Data]

    static func load(_ path: String) -> Result<any GmailMailboxReading, Refusal> {
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(Refusal("COULD NOT RUN: the fixture mailbox at \(path) could not be read."))
        }
        let given = (root["messages"] as? [String: [String: Any]]) ?? [:]
        var searches: [String: Search] = [:]
        for (key, value) in (root["searches"] as? [String: [String: Any]]) ?? [:] {
            if let number = Int64(key) { searches[SentFolderMatch.query(for: number)] = Search(value) }
        }
        for (key, value) in (root["correctionSearches"] as? [String: [String: Any]]) ?? [:] {
            if let number = Int64(key) { searches[SentFolderMatch.correctionQuery(for: number)] = Search(value) }
        }
        for (id, value) in (root["resendSearches"] as? [String: [String: Any]]) ?? [:] {
            guard let message = given[id], let number = (value["number"] as? NSNumber)?.int64Value,
                  let resend = SentResend(message, id: id, kind: .reminder, number: number) else { continue }
            searches[UnconfirmedResends.query(for: resend.asIfItsAnswerWereLost)] = Search(value)
        }
        return .success(FixtureMailbox(
            searches: searches,
            messages: given.compactMapValues { try? JSONSerialization.data(withJSONObject: $0) }))
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        switch searches[query] {
        case nil: return SentFolderSearchPage(messageIDs: [], hasMore: false)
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

    func messageForAResend(_ id: String) async throws -> Data { try await message(id) }
}

struct SentResend: Sendable {
    let id: String
    let subject: String
    let asIfItsAnswerWereLost: ResendToCheck

    init?(_ message: [String: Any], id: String, kind: SentMatchKind, number: Int64) {
        guard GmailSentStatus.wasSentByUser(message), let at = SentFolderMatch.moment(of: message),
              let recipients = SentFolderMatch.recipients(of: message),
              let subject = UnconfirmedResends.header("Subject", of: message) else { return nil }
        self.id = id
        self.subject = subject
        asIfItsAnswerWereLost = ResendToCheck(
            kind: kind, row: UUID(), number: number, recipients: recipients, subject: subject, since: at,
            threadAskedFor: subject.hasPrefix("Re: ") ? message["threadId"] as? String : nil,
            recorded: [], unidentifiedNearby: false, recordedGmailIDs: .none)
    }
}

struct ResendSearch: Sendable {
    let kind: SentMatchKind
    let number: Int64
    var inSent: [String] = []
    var foundAgain: [String] = []

    static func read(_ kind: SentMatchKind, number: Int64,
                     from reader: any GmailMailboxReading) async -> Result<ResendSearch, Refusal> {
        var search = ResendSearch(kind: kind, number: number)
        do {
            let page = try await reader.search(SentFolderMatch.query(for: number),
                                               maxResults: SentFolderMatch.candidatesRead)
            for id in page.messageIDs {
                let answer = try JSONSerialization.jsonObject(with: await reader.messageForAResend(id))
                guard let message = answer as? [String: Any],
                      let resend = SentResend(message, id: id, kind: kind, number: number),
                      kind.subjectBeginnings.contains(where: resend.subject.hasPrefix) else { continue }
                search.inSent.append(id)
                let lost = resend.asIfItsAnswerWereLost
                let reading = await UnconfirmedResends.read(lost, from: reader)
                switch reading {
                case .matches: break
                case .stopped(.cannotTell(let why)): return .failure(Refusal(why))
                case .stopped: return .failure(Refusal("Gmail could not be reached"))
                }
                if case .found(_, _, _, id, _) = UnconfirmedResends.verdicts(for: [(lost, reading)])[0] {
                    search.foundAgain.append(id)
                }
            }
            return .success(search)
        } catch {
            return .failure(Refusal("Gmail could not be read"))
        }
    }
}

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

func read(_ value: Bool?) -> String { value.map(yes) ?? "not asked" }

func list(_ numbers: [Int64]) -> String { list(numbers.map { String($0) }) }

func list(_ words: [String]) -> String { words.isEmpty ? "none" : words.joined(separator: ", ") }

func passDomain(environment: [String: String]) -> Result<String, Refusal> {
    let named = environment["OVATION_SENT_MATCH_PASS_DOMAIN"].flatMap { $0.isEmpty ? nil : $0 }
    let domain = named ?? SentMatchProbePass.shippingDomain
    let overAStandIn = environment["OVATION_SENT_MATCH_FIXTURE"] != nil
        || environment["OVATION_SENT_MATCH_CREDENTIALS_DIR"] != nil
    if overAStandIn, isTheInstalledAppsOwn(domain) {
        return .failure(Refusal("a run over a stand in for Gmail or for the sign in must name an "
            + "OVATION_SENT_MATCH_PASS_DOMAIN other than the installed app's own, so it can never record "
            + "a pass for it."))
    }
    return .success(domain)
}

func isTheInstalledAppsOwn(_ domain: String) -> Bool {
    let file = URL(fileURLWithPath: domain).lastPathComponent.lowercased()
    let shipping = SentMatchProbePass.shippingDomain.lowercased()
    return file == shipping || file == shipping + ".plist"
}

func recordThePass(for kind: SentMatchKind, met marks: Set<SentMatchMark>, in domain: String) -> Bool {
    guard let defaults = UserDefaults(suiteName: domain),
          SentMatchProbePass(defaults: defaults).record(kind, met: marks, at: Date()) else { return false }
    let key = SentMatchProbePass.key(for: kind)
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

struct FolderSearch: Sendable {
    let list: ProbeList
    let forItsCorrection: Bool
    let reading: SentFolderReading

    var number: Int64 { reading.number }
    var acceptsASentMessage: Bool { reading.candidates.contains(where: \.acceptedAsSent) }
    var isSettledByTheApp: Bool {
        if case .sentByUser = reading.verdict { return true }
        return false
    }

    static func read(_ list: ProbeList, number: Int64, forItsCorrection: Bool,
                     from reader: any GmailMailboxReading) async -> Result<FolderSearch, Refusal> {
        let reading = forItsCorrection
            ? await SentFolderMatch.readCorrection(number: number, addressedTo: .notJudged, within: nil,
                                                   recorded: .none, from: reader)
            : await SentFolderMatch.read(number: number, addressedTo: .notJudged, within: nil,
                                         recorded: .none, from: reader)
        if let failure = failedToRead(reading.verdict) { return .failure(Refusal(failure)) }
        return .success(FolderSearch(list: list, forItsCorrection: forItsCorrection, reading: reading))
    }
}

struct Judgment {
    let lists: GivenLists
    let folder: [FolderSearch]
    let resends: [ResendSearch]

    var measured: [SentMatchKind] {
        SentMatchKind.allCases.filter { $0 == .firstSend || !(lists[$0.list] ?? []).isEmpty }
    }

    var candidates: [SentFolderCandidate] { folder.flatMap(\.reading.candidates) }

    var short: [ProbeList] { ProbeList.needed.filter { (lists[$0] ?? []).count < $0.fewestCases } }

    var draftsSeen: Int { candidates.filter(\.carriesDraft).count }

    var momentsOfSentCandidates: [Bool] {
        let sent = candidates.compactMap { found in found.datedToAWholeSecond.map { (found.messageID, $0) } }
        return Array(Dictionary(sent, uniquingKeysWith: { first, _ in first }).values)
    }

    func firstSends(_ list: ProbeList) -> [FolderSearch] {
        folder.filter { !$0.forItsCorrection && $0.list == list }
    }

    func resendsNotFoundAgain(_ kind: SentMatchKind) -> [Int64] {
        resends.filter { $0.kind == kind && $0.foundAgain.isEmpty }.map(\.number)
    }

    func judge(_ mark: SentMatchMark) -> (met: Bool, detail: String) {
        switch mark {
        case .found:
            let missed = firstSends(.ovation).filter { !$0.isSettledByTheApp }.map(\.number)
            return (missed.isEmpty, "missed: \(list(missed))")
        case .noFalsePositives:
            let accepted = firstSends(.notSent).filter(\.acceptsASentMessage).map(\.number)
            return (accepted.isEmpty, "accepted as sent: \(list(accepted))")
        case .draftsRefused:
            let accepted = candidates.filter { $0.carriesDraft && $0.acceptedAsSent }.map(\.messageID)
            return (accepted.isEmpty, "accepted: \(list(accepted))")
        case .draftsSeen:
            return (draftsSeen > 0, draftsSeen > 0
                ? "\(draftsSeen)" : "no candidate carried DRAFT; make the draft control and run again")
        case .labelsPresent:
            let without = candidates.filter { !$0.hasLabelIds }.map(\.messageID)
            return (without.isEmpty, "without labelIds: \(list(without))")
        case .recipientsPresent:
            let without = candidates.filter { $0.recipientsRead == false }.map(\.messageID)
            return (without.isEmpty, "sent with no recipient it could read: \(list(without))")
        case .enoughCases:
            let gaps = short.map { "\((lists[$0] ?? []).count) of \($0.fewestCases) \($0.title)" }
            return (gaps.isEmpty, gaps.isEmpty ? "all" : gaps.joined(separator: "; "))
        case .correctionFound:
            let missed = folder.filter { $0.list == .corrected && !$0.isSettledByTheApp }.map(\.number)
            return (missed.isEmpty, "missed: \(list(missed))")
        case .correctionToldApart:
            let confused = folder
                .filter { $0.forItsCorrection && $0.list != .corrected && $0.acceptsASentMessage }.map(\.number)
            return (confused.isEmpty,
                    "never corrected, yet the correction search accepted a message as sent: \(list(confused))")
        case .reminderFound:
            let missed = resendsNotFoundAgain(.reminder)
            return (missed.isEmpty, "missed: \(list(missed))")
        case .copyFound:
            let missed = resendsNotFoundAgain(.copy)
            return (missed.isEmpty, "missed: \(list(missed))")
        }
    }
}

func whatEachSearchRead(_ judgment: Judgment) -> [String] {
    var out: [String] = []
    for search in judgment.folder {
        let heading = search.forItsCorrection ? "CORRECTION SEARCH, \(search.list.title)" : search.list.title
        out.append("\(heading) \(search.number): \(search.reading.candidates.count) candidates; "
            + "with the addressee not judged, the reading came to: \(cameTo(search.reading.verdict))")
        for candidate in search.reading.candidates {
            out.append("  message \(candidate.messageID): labelIds \(yes(candidate.hasLabelIds)), "
                + "SENT \(yes(candidate.carriesSent)), DRAFT \(yes(candidate.carriesDraft)), "
                + "accepted as sent \(yes(candidate.acceptedAsSent)), "
                + "recipients read \(read(candidate.recipientsRead))")
        }
    }
    for search in judgment.resends {
        out.append("\(search.kind.list.title) \(search.number): \(search.inSent.count) in Sent, "
            + "found again by the app's own search: \(list(search.foundAgain))")
    }
    return out
}

@MainActor
func run() async -> Never {
    let environment = ProcessInfo.processInfo.environment
    let lists: GivenLists
    switch parse(Array(CommandLine.arguments.dropFirst())) {
    case .success(let given): lists = given
    case .failure(let problem): finish(.usedWrongly, refusal: "USED WRONGLY: \(problem.sentence)\n\(usage)")
    }
    let domain: String
    switch passDomain(environment: environment) {
    case .success(let named): domain = named
    case .failure(let problem): finish(.usedWrongly, refusal: "USED WRONGLY: \(problem.sentence)")
    }
    let reader: any GmailMailboxReading
    switch mailbox(environment: environment) {
    case .success(let made): reader = made
    case .failure(let refusal): finish(.couldNotRun, refusal: refusal.sentence)
    }

    func stopped(_ refusal: Refusal, reading what: String) -> Never {
        finish(.couldNotRun, refusal: "COULD NOT RUN: \(refusal.sentence) while reading \(what), "
            + "so nothing was judged and no mark is reported as met.")
    }

    var folder: [FolderSearch] = []
    for list in ProbeList.needed {
        for number in lists[list] ?? [] {
            switch await FolderSearch.read(list, number: number, forItsCorrection: false, from: reader) {
            case .success(let search): folder.append(search)
            case .failure(let refusal): stopped(refusal, reading: "invoice \(number)")
            }
        }
    }
    if !(lists[.corrected] ?? []).isEmpty {
        for list in [ProbeList.corrected] + ProbeList.needed {
            for number in lists[list] ?? [] {
                switch await FolderSearch.read(list, number: number, forItsCorrection: true, from: reader) {
                case .success(let search): folder.append(search)
                case .failure(let refusal): stopped(refusal, reading: "the correction to invoice \(number)")
                }
            }
        }
    }
    var resends: [ResendSearch] = []
    for kind in [SentMatchKind.reminder, .copy] {
        for number in lists[kind.list] ?? [] {
            switch await ResendSearch.read(kind, number: number, from: reader) {
            case .success(let search): resends.append(search)
            case .failure(let refusal): stopped(refusal, reading: "the \(kind.rawValue) of invoice \(number)")
            }
        }
    }

    let judgment = Judgment(lists: lists, folder: folder, resends: resends)
    var out = whatEachSearchRead(judgment)

    out.append("Given")
    for list in ProbeList.allCases {
        out.append("  \(list.title): \((lists[list] ?? []).count)")
    }

    let judged = SentMatchMark.allCases.filter { mark in
        judgment.measured.contains { $0.requiredMarks.contains(mark) }
    }
    var met: Set<SentMatchMark> = []
    var missed: [String] = []
    var unmeasured: [String] = []
    out.append("Marks")
    for mark in judged {
        let (isMet, detail) = judgment.judge(mark)
        let needsMoreCases = mark == .draftsSeen || mark == .enoughCases
        out.append("  \(mark.title): \(isMet ? "met" : needsMoreCases ? "UNMEASURED" : "MISSED") (\(detail))")
        if isMet {
            met.insert(mark)
        } else if needsMoreCases {
            unmeasured.append(mark.title)
        } else {
            missed.append(mark.title)
        }
    }

    out.append("Reported, not judged")
    let firstSearches = folder.filter { !$0.forItsCorrection }
    let several = firstSearches.filter { $0.reading.candidates.filter(\.acceptedAsSent).count > 1 }.map(\.number)
    let tooMany = firstSearches.filter { $0.reading.verdict == .couldNotDetermine(.moreCandidatesThanRead) }
        .map(\.number)
    out.append("  numbers with more than one candidate accepted as sent: \(list(several))")
    out.append("  numbers with more matches than the app reads in one pass: \(list(tooMany))")
    let moments = judgment.momentsOfSentCandidates
    out.append("  sent candidates Gmail dated to a fraction of a second: "
        + "\(moments.filter { !$0 }.count) of \(moments.count)")
    out.append("  who each first send and correction went to, and when it began: the app also counts only a "
        + "message to an address that send went to, within ten minutes of it, and the probe knows neither")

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
    guard code == .everyMarkMet else { finish(code) }

    for kind in SentMatchKind.allCases {
        guard judgment.measured.contains(kind) else {
            print("Not measured: \(kind.plural), since no \(kind.list.flag) invoices were given, so Ovation "
                + "still settles none of them from Gmail unless an earlier run measured them.")
            continue
        }
        guard recordThePass(for: kind, met: met, in: domain) else {
            finish(.passNotRecorded, refusal: "COULD NOT RECORD: every mark was met, but the pass for "
                + "\(kind.plural) could not be written where Ovation reads it, so Ovation still settles none "
                + "of them from Gmail. Run this again.")
        }
        print("Recorded the pass for \(kind.plural) where Ovation reads it.")
    }
    finish(code)
}

await run()
