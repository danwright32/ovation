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

    var kind: SentMatchKind? { SentMatchKind.allCases.first { $0.list == self } }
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

    var singular: String {
        switch self {
        case .firstSend: "first send"
        case .correction: "correction"
        case .reminder: "reminder"
        case .copy: "copy"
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
                    return "Invoice \(number) was corrected, so it cannot also be in --ovation, which shows that "
                        + "looking for a correction finds nothing for an invoice never corrected."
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
    struct Held: Sendable {
        let id: String
        let answer: Data
        let labels: [String]?
        let at: TimeInterval?
        let subject: String
        let pdf: String?
        let hiddenFromTheProbe: Bool
        let hiddenFromTheApp: Bool

        init?(_ id: String, _ value: [String: Any]) {
            guard let message = value["message"] as? [String: Any],
                  let answer = try? JSONSerialization.data(withJSONObject: message) else { return nil }
            self.id = id
            self.answer = answer
            labels = message["labelIds"] as? [String]
            at = SentFolderMatch.moment(of: message)?.timeIntervalSince1970
            subject = SentFolderMatch.header("Subject", of: message) ?? ""
            pdf = value["pdf"] as? String
            hiddenFromTheProbe = value["hiddenFrom"] as? String == "probe"
            hiddenFromTheApp = value["hiddenFrom"] as? String == "app"
        }

        func matches(_ query: String) -> Bool {
            let isTheAppsSearch = query.contains("filename:")
            if isTheAppsSearch ? hiddenFromTheApp : hiddenFromTheProbe { return false }
            let folders = isTheAppsSearch ? ["SENT"] : ["SENT", "DRAFT"]
            if let labels, folders.allSatisfy({ !labels.contains($0) }) { return false }
            guard let quoted = query.split(separator: "\"").dropFirst().first.map(String.init) else { return false }
            guard isTheAppsSearch else { return subject.localizedCaseInsensitiveContains(quoted) }
            guard let after = Self.seconds("after:", in: query), let before = Self.seconds("before:", in: query),
                  pdf == quoted else { return false }
            return at.map { after <= $0 && $0 < before } ?? true
        }

        private static func seconds(_ name: String, in query: String) -> TimeInterval? {
            query.split(separator: " ").first { $0.hasPrefix(name) }.flatMap { TimeInterval($0.dropFirst(name.count)) }
        }
    }

    let held: [Held]
    let failures: [String: GmailReadFailure]

    static func load(_ path: String) -> Result<any GmailMailboxReading, Refusal> {
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let given = root["messages"] as? [String: [String: Any]] else {
            return .failure(Refusal("COULD NOT RUN: the fixture mailbox at \(path) could not be read."))
        }
        let held = given.compactMap { Held($0.key, $0.value) }
        guard held.count == given.count else {
            return .failure(Refusal("COULD NOT RUN: a message of the fixture mailbox at \(path) could not be read."))
        }
        let failures = ((root["failures"] as? [String: Any]) ?? [:]).mapValues { value -> GmailReadFailure in
            (value as? Int).map { .answered(status: $0) } ?? (value as? String == "unreadable" ? .unreadable : .unreachable)
        }
        return .success(FixtureMailbox(held: held.sorted { ($0.at ?? 0, $0.id) > ($1.at ?? 0, $1.id) }, failures: failures))
    }

    func search(_ query: String, maxResults: Int) async throws -> SentFolderSearchPage {
        if let failure = failures.first(where: { query.contains($0.key) }) { throw failure.value }
        let ids = held.filter { $0.matches(query) }.map(\.id)
        return SentFolderSearchPage(messageIDs: Array(ids.prefix(maxResults)), hasMore: ids.count > maxResults)
    }

    func message(_ id: String) async throws -> Data {
        guard let found = held.first(where: { $0.id == id }) else { throw GmailReadFailure.answered(status: 404) }
        return found.answer
    }
}

struct Written: Sendable {
    let kind: SentMatchKind
    let subject: String
    let shoots: String

    init?(_ subject: String, about number: Int64) {
        func shoots(after beginning: String) -> String? {
            guard subject == beginning || subject.hasPrefix(beginning + ", ") else { return nil }
            return String(subject.dropFirst(beginning.count))
        }
        let invoice = SentSubject.invoice(number, shoots: []), corrected = SentSubject.corrected(number, shoots: [])
        let readings: [(SentMatchKind, String)] = [
            (.firstSend, invoice), (.correction, corrected), (.copy, SentSubject.copy(invoice)),
            (.reminder, SentSubject.reply(to: invoice)), (.reminder, SentSubject.reply(to: corrected)),
            (.reminder, SentSubject.reminder(invoice)), (.reminder, SentSubject.reminder(corrected)),
        ]
        guard let (kind, shoots) = readings.lazy.compactMap({ reading in shoots(after: reading.1).map { (reading.0, $0) } })
            .first else { return nil }
        self.kind = kind
        self.subject = subject
        self.shoots = shoots
    }

    func subject(ofA kind: SentMatchKind, on number: Int64) -> SentMailToFind.Subject {
        let invoice = SentSubject.invoice(number, shoots: []) + shoots
        switch kind {
        case .firstSend: return .naming(shootsKept: SentSubject.names(in: invoice, invoice: number) ?? [])
        case .correction: return .asSent(SentSubject.corrected(number, shoots: []) + shoots)
        case .reminder: return .asSent(SentSubject.reply(to: subject))
        case .copy: return .asSent(SentSubject.copy(invoice))
        }
    }
}

struct Candidate: Sendable {
    let id: String
    let hasLabelIds: Bool
    let carriesSent: Bool
    let carriesDraft: Bool
    let takenAsSent: Bool
    let isDated: Bool
    let sent: SentMailFound?
    let written: Written?

    init?(_ id: String, _ answer: Data, about number: Int64) {
        guard let message = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else { return nil }
        let labels = GmailSentStatus.labelIds(of: message)
        self.id = id
        hasLabelIds = labels != nil
        carriesSent = labels?.contains("SENT") == true
        carriesDraft = labels?.contains("DRAFT") == true
        isDated = SentFolderMatch.moment(of: message) != nil
        switch SentFolderMatch.sent(id, in: answer) {
        case .success(let found): (sent, takenAsSent) = (found, found != nil)
        case .failure(.doubt(.noMoment)), .failure(.doubt(.noRecipient)): (sent, takenAsSent) = (nil, true)
        case .failure: (sent, takenAsSent) = (nil, false)
        }
        written = SentFolderMatch.header("Subject", of: message).flatMap { Written($0, about: number) }
    }

    func isA(_ kind: SentMatchKind) -> Bool { takenAsSent && written?.kind == kind }
}

struct FolderSearch: Sendable {
    static let messagesRead = 50

    let list: ProbeList
    let number: Int64
    let candidates: [Candidate]
    let cutShort: Bool

    static func read(_ list: ProbeList, number: Int64,
                     from reader: any GmailMailboxReading) async -> Result<FolderSearch, Refusal> {
        do {
            let page = try await reader.search(#"{in:sent in:drafts} "Invoice \#(number)""#, maxResults: messagesRead)
            var candidates: [Candidate] = []
            for id in page.messageIDs {
                guard let candidate = Candidate(id, try await reader.message(id), about: number) else {
                    return .failure(Refusal("Gmail's answer for message \(id) could not be read"))
                }
                candidates.append(candidate)
            }
            return .success(FolderSearch(list: list, number: number, candidates: candidates, cutShort: page.hasMore))
        } catch GmailReadFailure.answered(let status) {
            return .failure(Refusal("Gmail answered with error \(status)"))
        } catch GmailReadFailure.unreadable {
            return .failure(Refusal("Gmail's answer could not be read"))
        } catch {
            return .failure(Refusal("Gmail could not be reached, or would not let the probe read"))
        }
    }

    func held(before moment: Date) -> (written: Written, thread: String?)? {
        candidates.filter { $0.isA(.firstSend) || $0.isA(.correction) }
            .compactMap { candidate in candidate.sent.flatMap { sent in candidate.written.map { (sent, $0) } } }
            .filter { $0.0.at <= moment }
            .max { $0.0.at < $1.0.at }
            .map { ($0.1, $0.0.threadID) }
    }
}

func asIfItsAnswerWereLost(_ kind: SentMatchKind, number: Int64, naming written: Written, thread: String?,
                           like sent: SentMailFound) -> SentMailToFind {
    SentMailToFind(kind: kind, send: UUID(), number: number, subject: written.subject(ofA: kind, on: number),
                   recipients: sent.recipients, begunAt: sent.at, threadAskedFor: kind == .reminder ? thread : nil,
                   messageIDsRecorded: [], unidentifiedNearby: false, recordedGmailIDs: .none)
}

func theAppsVerdict(on mail: SentMailToFind,
                    from reader: any GmailMailboxReading) async -> Result<SentMailVerdict, Refusal> {
    let verdict = SentFolderMatch.verdicts(for: [(mail, await SentFolderMatch.read(mail, from: reader))])[0]
    switch verdict {
    case .gmailCouldNotBeRead(let status?): return .failure(Refusal("Gmail answered with error \(status)"))
    case .gmailCouldNotBeRead: return .failure(Refusal("Gmail's answer could not be read"))
    case .mailboxUnreachable: return .failure(Refusal("Gmail could not be reached, or would not let the probe read"))
    case .found, .sharedWithAnotherSend, .notInSent, .cannotTell: return .success(verdict)
    }
}

extension SentMailVerdict {
    func found(_ id: String) -> Bool {
        if case .found(let mail, _) = self { return mail.gmailMessageID == id }
        return false
    }
}

struct FoundAgain: Sendable {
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

    static func read(_ kind: SentMatchKind, in folder: FolderSearch,
                     from reader: any GmailMailboxReading) async -> Result<FoundAgain, Refusal> {
        var search = FoundAgain(kind: kind, number: folder.number)
        var compared = 0
        for candidate in folder.candidates where candidate.isA(kind) {
            search.inSent.append(candidate.id)
            guard let sent = candidate.sent, let written = candidate.written else {
                compared += 1
                search.whyNot.append((candidate.id, candidate.isDated ? "it carries no recipient that can be read"
                    : "Gmail gave it no date"))
                continue
            }
            let isItsOwn = kind == .firstSend || kind == .correction
            guard let held = isItsOwn ? (written, nil) : folder.held(before: sent.at) else {
                search.whyNot.append((candidate.id, "no earlier send of the invoice was read to compare it with"))
                continue
            }
            compared += 1
            let mail = asIfItsAnswerWereLost(kind, number: folder.number, naming: held.written, thread: held.thread,
                                             like: sent)
            switch await theAppsVerdict(on: mail, from: reader) {
            case .failure(let refusal): return .failure(refusal)
            case .success(.found(let found, _)) where found.gmailMessageID == candidate.id:
                search.foundAgain.append(candidate.id)
            case .success(.found): search.whyNot.append((candidate.id, "the app's own search settled on another message"))
            case .success(.cannotTell(let doubt)): search.whyNot.append((candidate.id, doubt.rawValue))
            case .success: search.whyNot.append((candidate.id, "the app's own search did not find it"))
            }
        }
        if !search.inSent.isEmpty, search.foundAgain.count == search.inSent.count {
            search.outcome = .found
        } else if folder.cutShort {
            search.outcome = .notJudged(cutShort)
        } else if search.inSent.count > compared, search.foundAgain.count == compared {
            search.outcome = .notJudged(nothingToCompare)
        }
        return .success(search)
    }
}

struct Mistaken: Sendable {
    var neverSent: [Int64] = []
    var forAnotherKind: [Int64] = []

    static func read(_ folder: [FolderSearch], from reader: any GmailMailboxReading) async -> Result<Mistaken, Refusal> {
        var mistaken = Mistaken()
        let all = folder.flatMap { search in search.candidates.map { (search, $0) } }
        for search in folder where search.list == .notSent {
            for (_, candidate) in all {
                guard let sent = candidate.sent, let written = candidate.written else { continue }
                let mail = asIfItsAnswerWereLost(.firstSend, number: search.number, naming: written, thread: nil, like: sent)
                switch await theAppsVerdict(on: mail, from: reader) {
                case .failure(let refusal): return .failure(refusal)
                case .success(.notInSent): continue
                case .success: if !mistaken.neverSent.contains(search.number) { mistaken.neverSent.append(search.number) }
                }
            }
        }
        for (search, candidate) in all where search.list != .notSent {
            guard let sent = candidate.sent, let written = candidate.written else { continue }
            for kind in SentMatchKind.allCases where kind != written.kind {
                let mail = asIfItsAnswerWereLost(kind, number: search.number, naming: written, thread: sent.threadID,
                                                 like: sent)
                switch await theAppsVerdict(on: mail, from: reader) {
                case .failure(let refusal): return .failure(refusal)
                case .success(.notInSent): continue
                case .success(let verdict):
                    let wasNeverSent = kind == .correction && search.list == .ovation
                    guard wasNeverSent || verdict.found(candidate.id),
                          !mistaken.forAnotherKind.contains(search.number) else { continue }
                    mistaken.forAnotherKind.append(search.number)
                }
            }
        }
        return .success(mistaken)
    }
}

func yes(_ value: Bool) -> String { value ? "yes" : "no" }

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

struct Judgment {
    let lists: GivenLists
    let folder: [FolderSearch]
    let foundAgain: [FoundAgain]
    let mistaken: Mistaken

    var measured: [SentMatchKind] {
        SentMatchKind.allCases.filter { $0 == .firstSend || !(lists[$0.list] ?? []).isEmpty }
    }

    var candidates: [Candidate] {
        var seen = Set<String>()
        return folder.flatMap(\.candidates).filter { seen.insert($0.id).inserted }
    }

    var short: [ProbeList] { ProbeList.needed.filter { (lists[$0] ?? []).count < $0.fewestCases } }

    enum Standing { case met, missed, unmeasured }

    func standing(_ kind: SentMatchKind) -> (standing: Standing, detail: String) {
        let asked = foundAgain.filter { $0.kind == kind }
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
        case .found: return standing(.firstSend)
        case .correctionFound: return standing(.correction)
        case .reminderFound: return standing(.reminder)
        case .copyFound: return standing(.copy)
        case .noFalsePositives:
            return judged(mistaken.neverSent.isEmpty, "taken for a send that never went: \(list(mistaken.neverSent))")
        case .kindsToldApart:
            return judged(mistaken.forAnotherKind.isEmpty,
                          "an email taken for one of another kind: \(list(mistaken.forAnotherKind))")
        case .draftsRefused:
            let accepted = candidates.filter { $0.carriesDraft && $0.takenAsSent }.map(\.id)
            return judged(accepted.isEmpty, "accepted: \(list(accepted))")
        case .draftsSeen:
            let seen = candidates.filter(\.carriesDraft).count
            return judged(seen > 0, seen > 0
                ? "\(seen)" : "no message carried DRAFT; make the draft control and run again", otherwise: .unmeasured)
        case .labelsPresent:
            let without = candidates.filter { !$0.hasLabelIds }.map(\.id)
            return judged(without.isEmpty, "without labelIds: \(list(without))")
        case .recipientsPresent:
            let without = candidates.filter { $0.takenAsSent && $0.isDated && $0.sent == nil }.map(\.id)
            return judged(without.isEmpty, "sent with no recipient it could read: \(list(without))")
        case .replyDetailsPresent:
            let without = candidates.filter { candidate in
                guard candidate.isA(.firstSend) || candidate.isA(.correction), let sent = candidate.sent else { return false }
                return sent.threadID == nil || sent.messageID == nil
            }
            return judged(without.isEmpty, "sent with no thread or no Message-ID: \(list(without.map(\.id)))")
        case .enoughCases:
            let gaps = short.map { "\((lists[$0] ?? []).count) of \($0.fewestCases) \($0.title)" }
            return judged(gaps.isEmpty, gaps.isEmpty ? "all" : gaps.joined(separator: "; "), otherwise: .unmeasured)
        }
    }
}

func whatEachSearchRead(_ judgment: Judgment) -> [String] {
    var out: [String] = []
    for search in judgment.folder {
        out.append("\(search.list.title) \(search.number): \(search.candidates.count) messages name it")
        for candidate in search.candidates {
            out.append("  message \(candidate.id): labelIds \(yes(candidate.hasLabelIds)), "
                + "SENT \(yes(candidate.carriesSent)), DRAFT \(yes(candidate.carriesDraft)), "
                + "taken as sent \(yes(candidate.takenAsSent)), "
                + "worded as \(candidate.written.map { "a " + $0.kind.singular } ?? "no email Ovation writes")")
        }
    }
    for search in judgment.foundAgain {
        out.append("\(search.kind.list.title) \(search.number): \(search.kind.plural) in Sent \(search.inSent.count), "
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
    var foundAgain: [FoundAgain] = []
    for list in ProbeList.allCases {
        for number in lists[list] ?? [] {
            let search: FolderSearch
            switch await FolderSearch.read(list, number: number, from: reader) {
            case .success(let read): search = read
            case .failure(let refusal): stopped(refusal, reading: "invoice \(number)")
            }
            folder.append(search)
            guard let kind = list.kind else { continue }
            switch await FoundAgain.read(kind, in: search, from: reader) {
            case .success(let read): foundAgain.append(read)
            case .failure(let refusal): stopped(refusal, reading: "the \(kind.singular) of invoice \(number)")
            }
        }
    }
    let mistaken: Mistaken
    switch await Mistaken.read(folder, from: reader) {
    case .success(let read): mistaken = read
    case .failure(let refusal): stopped(refusal, reading: "what each email must not be taken for")
    }

    let judgment = Judgment(lists: lists, folder: folder, foundAgain: foundAgain, mistaken: mistaken)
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
    let sent = judgment.candidates.compactMap(\.sent)
    out.append("  numbers named by more messages than the probe reads: \(list(folder.filter(\.cutShort).map(\.number)))")
    out.append("  sent messages Gmail dated to a fraction of a second: "
        + "\(sent.filter { $0.at.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) != 0 }.count) of \(sent.count)")
    out.append("  who each email went to, when it began, and the shoots a first send or a correction names: taken from "
        + "the message itself, so not checked against what Ovation holds")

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
