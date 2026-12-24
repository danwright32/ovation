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
        case .reminder: [SentSubject.reply(to: ""), SentSubject.reminder("")]
        case .copy: [SentSubject.copy("")]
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
                  let written = value["subject"] as? String, let since = SentFolderMatch.moment(of: message)
            else { continue }
            let lost = asIfItsAnswerWereLost(.reminder, number: number, subject: written, thread: nil,
                                             to: [], since: since)
            searches[UnconfirmedResends.query(for: lost)] = Search(value)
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

func asIfItsAnswerWereLost(_ kind: SentMatchKind, number: Int64, subject: String, thread: String?,
                           to recipients: [String], since: Date) -> ResendToCheck {
    ResendToCheck(kind: kind, row: UUID(), number: number, client: nil, recipients: recipients, subject: subject, since: since,
                  threadAskedFor: thread, recorded: [], unidentifiedNearby: false, recordedGmailIDs: .none)
}

struct SentByOvation: Sendable {
    let id: String
    let subject: String
    let at: Date?
    let recipients: [String]?
    let threadID: String?

    init?(_ message: [String: Any], id: String) {
        guard GmailSentStatus.wasSentByUser(message),
              let subject = UnconfirmedResends.header("Subject", of: message) else { return nil }
        self.id = id
        self.subject = subject
        at = SentFolderMatch.moment(of: message)
        recipients = SentFolderMatch.recipients(of: message)
        threadID = (message["threadId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    func shootsNamed(on number: Int64) -> String? {
        for name in [SentSubject.invoice(number, shoots: []), SentSubject.corrected(number, shoots: [])]
        where subject == name || subject.hasPrefix(name + ", ") {
            return String(subject.dropFirst(name.count))
        }
        return nil
    }
}

struct ResendSearch: Sendable {
    enum Outcome: Equatable, Sendable {
        case found, missed
        case notJudged(String)
    }

    let kind: SentMatchKind
    let number: Int64
    var inSent: [String] = []
    var foundAgain: [String] = []
    var whyNot: [(id: String, why: String)] = []
    var outcome = Outcome.missed

    static let cutShort = "whose list of messages was cut short"
    static let nothingToCompare = "with no earlier send to compare it with"

    static func read(_ kind: SentMatchKind, number: Int64,
                     from reader: any GmailMailboxReading) async -> Result<ResendSearch, Refusal> {
        var search = ResendSearch(kind: kind, number: number)
        do {
            let page = try await reader.search(SentFolderMatch.query(for: number),
                                               maxResults: SentFolderMatch.candidatesRead)
            var sent: [SentByOvation] = []
            for id in page.messageIDs {
                let answer = try JSONSerialization.jsonObject(with: await reader.messageForAResend(id))
                if let message = (answer as? [String: Any]).flatMap({ SentByOvation($0, id: id) }) { sent.append(message) }
            }
            var compared = 0
            for resend in sent where kind.subjectBeginnings.contains(where: resend.subject.hasPrefix) {
                search.inSent.append(resend.id)
                guard let at = resend.at, let recipients = resend.recipients else {
                    compared += 1
                    search.whyNot.append((resend.id, resend.at == nil ? "Gmail gave it no date"
                        : "it carries no recipient that can be read"))
                    continue
                }
                guard let lost = lost(kind, number: number, to: recipients, since: at, among: sent) else {
                    search.whyNot.append((resend.id, "no earlier send of the invoice was read to compare it with"))
                    continue
                }
                compared += 1
                let reading = await UnconfirmedResends.read(lost, from: reader)
                switch UnconfirmedResends.verdicts(for: [(lost, reading)])[0] {
                case .found(_, _, _, resend.id, _): search.foundAgain.append(resend.id)
                case .found: search.whyNot.append((resend.id, "the app's own search settled on another message"))
                case .cannotTell(let why): search.whyNot.append((resend.id, why))
                case .gmailCouldNotBeRead(let why): return .failure(Refusal(why))
                case .mailboxUnreachable: return .failure(Refusal("Gmail could not be reached"))
                }
            }
            if compared > 0, search.foundAgain.count == compared {
                search.outcome = .found
            } else if page.hasMore {
                search.outcome = .notJudged(cutShort)
            } else if !search.inSent.isEmpty, compared == 0 {
                search.outcome = .notJudged(nothingToCompare)
            }
            return .success(search)
        } catch {
            return .failure(Refusal("Gmail could not be read"))
        }
    }

    private static func lost(_ kind: SentMatchKind, number: Int64, to recipients: [String], since: Date,
                             among sent: [SentByOvation]) -> ResendToCheck? {
        let versions = sent.compactMap { message -> (shoots: String, at: Date, message: SentByOvation)? in
            guard let shoots = message.shootsNamed(on: number), let at = message.at, at <= since else { return nil }
            return (shoots, at, message)
        }
        guard let held = versions.max(by: { $0.at < $1.at }) else { return nil }
        let isACopy = kind == .copy
        return asIfItsAnswerWereLost(
            kind, number: number,
            subject: isACopy ? SentSubject.copy(SentSubject.invoice(number, shoots: []) + held.shoots)
                : SentSubject.reply(to: held.message.subject),
            thread: isACopy ? nil : held.message.threadID, to: recipients, since: since)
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

    enum Standing { case met, missed, unmeasured }

    func resendStanding(_ kind: SentMatchKind) -> (standing: Standing, detail: String) {
        let asked = resends.filter { $0.kind == kind }
        let missed = asked.filter { $0.outcome == .missed }.map(\.number)
        let notJudged = asked.compactMap { search -> String? in
            guard case .notJudged(let why) = search.outcome else { return nil }
            return "\(search.number), \(why)"
        }
        let gaps = notJudged.isEmpty ? [] : ["not judged: " + notJudged.joined(separator: "; ")]
        guard missed.isEmpty else { return (.missed, (["missed: \(list(missed))"] + gaps).joined(separator: "; ")) }
        return gaps.isEmpty ? (.met, "missed: none") : (.unmeasured, gaps[0])
    }

    func judge(_ mark: SentMatchMark) -> (standing: Standing, detail: String) {
        func judged(_ isMet: Bool, _ detail: String, otherwise short: Standing = .missed) -> (Standing, String) {
            (isMet ? .met : short, detail)
        }
        switch mark {
        case .found:
            let missed = firstSends(.ovation).filter { !$0.isSettledByTheApp }.map(\.number)
            return judged(missed.isEmpty, "missed: \(list(missed))")
        case .noFalsePositives:
            let accepted = firstSends(.notSent).filter(\.acceptsASentMessage).map(\.number)
            return judged(accepted.isEmpty, "accepted as sent: \(list(accepted))")
        case .draftsRefused:
            let accepted = candidates.filter { $0.carriesDraft && $0.acceptedAsSent }.map(\.messageID)
            return judged(accepted.isEmpty, "accepted: \(list(accepted))")
        case .draftsSeen:
            return judged(draftsSeen > 0, draftsSeen > 0
                ? "\(draftsSeen)" : "no candidate carried DRAFT; make the draft control and run again", otherwise: .unmeasured)
        case .labelsPresent:
            let without = candidates.filter { !$0.hasLabelIds }.map(\.messageID)
            return judged(without.isEmpty, "without labelIds: \(list(without))")
        case .recipientsPresent:
            let without = candidates.filter { $0.recipientsRead == false }.map(\.messageID)
            return judged(without.isEmpty, "sent with no recipient it could read: \(list(without))")
        case .enoughCases:
            let gaps = short.map { "\((lists[$0] ?? []).count) of \($0.fewestCases) \($0.title)" }
            return judged(gaps.isEmpty, gaps.isEmpty ? "all" : gaps.joined(separator: "; "), otherwise: .unmeasured)
        case .correctionFound:
            let missed = folder.filter { $0.list == .corrected && !$0.isSettledByTheApp }.map(\.number)
            return judged(missed.isEmpty, "missed: \(list(missed))")
        case .correctionToldApart:
            let confused = folder
                .filter { $0.forItsCorrection && $0.list != .corrected && $0.acceptsASentMessage }.map(\.number)
            return judged(confused.isEmpty,
                          "never corrected, yet the correction search accepted a message as sent: \(list(confused))")
        case .reminderFound: return resendStanding(.reminder)
        case .copyFound: return resendStanding(.copy)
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
        for (id, why) in search.whyNot { out.append("  message \(id): not found again, because \(why)") }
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
        let (standing, detail) = judgment.judge(mark)
        let word: String
        switch standing {
        case .met:
            met.insert(mark)
            word = "met"
        case .missed:
            missed.append(mark.title)
            word = "MISSED"
        case .unmeasured:
            unmeasured.append(mark.title)
            word = "UNMEASURED"
        }
        out.append("  \(mark.title): \(word) (\(detail))")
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
    if !resends.isEmpty {
        out.append("  who each reminder and copy went to, and when it began: taken from the message itself, "
            + "so not checked")
    }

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
