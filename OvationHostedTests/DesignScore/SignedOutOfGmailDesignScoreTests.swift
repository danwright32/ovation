import BackstageGoogle
import Foundation
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

struct SignedOutOfGmailFixture: Decodable {
    struct Entry: Decodable {
        let name: String
        let says: String
    }
    let waitedSeconds: Int
    let lookedSeconds: Int
    let whyItDidNotFinish: String
    let othersOpen: [Entry]
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct SignedOutOfGmailDesignScoreTests {

    static let folder = "OvationHostedTests/DesignScore/SignedOutOfGmail/"

    @MainActor
    private struct Settled {
        struct Frame {
            let id: String
            let state: String
            let isTheList: Bool
            let read: CGRect
        }
        let spec: DesignScoreSpec
        let fixture: SignedOutOfGmailFixture
        let frames: [Frame]
        let decisions: [String: [String]]
        let checks: [String: String]

        init() throws {
            let spec = try DesignScoreSpec(folder + "built-foot.json")
            func json(_ name: String) throws -> [String: Any] {
                let url = spec.fixtureURL.deletingLastPathComponent().appending(path: name)
                return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            }
            let read = try #require((try json("built-foot.json")["chrome"] as? [String: Any])?["read"] as? [String: [Int]])
            let settled = try json("settled.json")
            frames = try #require(settled["frames"] as? [[String: Any]]).map { frame in
                let id = try #require(frame["id"] as? String)
                let variant = try #require(frame["variant"] as? [String: Any])
                let box = try #require(read[id])
                try #require(box.count == 4)
                return Frame(id: id, state: try #require(variant["state"] as? String),
                             isTheList: variant["list"] as? Bool == true,
                             read: CGRect(x: box[0], y: box[1], width: box[2], height: box[3]))
            }
            var checked: [String: [String]] = [:]
            var said: [String: String] = [:]
            for decision in try #require(settled["decisions"] as? [[String: Any]]) {
                let id = try #require(decision["id"] as? String)
                said[id] = try #require(decision["check"] as? String)
                for frame in try #require(decision["frames"] as? [String]) { checked[frame, default: []].append(id) }
            }
            self.spec = spec
            fixture = try spec.fixture(SignedOutOfGmailFixture.self)
            decisions = checked
            checks = said
        }
    }

    @MainActor
    private struct Drawn {
        let frame: Settled.Frame
        let stage: SignInStage
        let line: RailFootLine
        let panel: AnyView
        let words: [ActionWord]
        let texts: [String]
        let isOneLine: Bool
    }

    private static func at(_ second: Int) -> Date { Date(timeIntervalSinceReferenceDate: TimeInterval(second)) }

    private static func open(_ frame: Settled.Frame, _ fixture: SignedOutOfGmailFixture) -> ProblemsStore {
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        let missed = frame.state == "couldNotLook"
        _ = problems.raise(kind: missed ? .gmailNotReached : .signedOutOfGmail, subject: nil,
                           sentence: missed ? SentFolderCheck.notReachedSentence : SentFolderCheck.signedOutSentence,
                           now: at(10), ifOpenAndRead: .updateQuietly)
        guard frame.isTheList else { return problems }
        let kinds: [(ProblemKind, String?)] = [
            (.exportWritten, "year-end-export-2026"), (.backupsAreStale, nil), (.bookingsDrafted, nil),
        ]
        for (index, (entry, kind)) in zip(fixture.othersOpen, kinds).enumerated() {
            _ = problems.raise(kind: kind.0, subject: kind.1, sentence: entry.says, now: at(9 - index),
                               ifOpenAndRead: .updateQuietly)
        }
        return problems
    }

    private static func stage(_ frame: Settled.Frame, _ fixture: SignedOutOfGmailFixture) async -> SignInStage {
        let stage = SignInStage()
        guard ["waiting", "looking", "didNotFinish"].contains(frame.state) else { return stage }
        await stage.press()
        switch frame.state {
        case "waiting": stage.moment = stage.start.addingTimeInterval(TimeInterval(fixture.waitedSeconds))
        case "looking":
            await stage.signsIn()
            stage.moment = stage.start.addingTimeInterval(TimeInterval(fixture.lookedSeconds))
        default: await stage.fails(GmailAuthManager.AuthError.exchangeFailed(fixture.whyItDidNotFinish))
        }
        return stage
    }

    private static func draw(_ frame: Settled.Frame, _ fixture: SignedOutOfGmailFixture) async throws -> Drawn {
        let problems = open(frame, fixture)
        let stage = await stage(frame, fixture)
        let shell = ShellView(shell: ShellPresenter(selected: .invoices, rosterHasWork: { false }),
                              roster: RosterPresenter(clients: [], write: { _, _ in }), problems: problems,
                              now: { at(20) }, signIn: stage.signIn)
        let lines = RailFoot.lines(for: problems.open)
        let first = try #require(lines.shown.first)
        let reading = shell.reading(for: first)
        let panel = frame.isTheList ? AnyView(shell.everything()) : AnyView(reading)
        let drawn = try panel.inspect()
        return Drawn(frame: frame, stage: stage,
                     line: RailFootLine(name: lines.grouping.name(of: first), read: {}, isReading: .constant(false),
                                        reading: reading),
                     panel: panel, words: try drawn.findAll(ActionWord.self).map { try $0.actualView() },
                     texts: drawn.findAll(ViewType.Text.self).compactMap { try? $0.string() },
                     isOneLine: drawn.findAll(ViewType.HStack.self).contains { $0.findAll(ActionWord.self).count == 2 })
    }

    private static func isStrong(_ word: ActionWord) -> Bool {
        word.drawn.weight == 600 && word.ink == OvationPalette.ink
    }

    private static func isQuiet(_ word: ActionWord) -> Bool {
        word.drawn.weight == 400 && word.ink == OvationPalette.quiet
    }

    private static func check(_ id: String, _ drawn: Drawn, says settled: Settled) throws -> DesignScoreCheck {
        let (words, read) = (drawn.words, RailFoot.readIt)
        let name = try #require(try drawn.line.inspect().findAll(ViewType.Text.self).first?.string())
        let panel = drawn.frame.isTheList ? Array(drawn.texts.dropFirst()) : drawn.texts
        let sentence = panel.first ?? ""
        let wait = panel.count == 2 ? panel[1] : ""
        let wanted = settled.checks[id] ?? ""
        let named = words.map(\.word)
        let leads = Array(named.prefix(2)) == ["Sign in", read] && isStrong(words[0]) && isQuiet(words[1])
        let ok = switch id {
        case "D1": leads && drawn.isOneLine
        case "D2": wanted == "The foot's first line reads \(name), and the panel reads: \(sentence)"
        case "D3": words.isEmpty && sentence == SentFolderCheck.signedOutSentence && wanted == "Under the unchanged "
            + "sentence one quiet line reads \(wait), and neither Sign in nor I have read this is drawn."
        case "D4": words.isEmpty && wanted == "The panel reads \(sentence) Then one quiet line reads \(wait), "
            + "and no word is drawn."
        case "D5": leads && wanted == "The panel reads \(sentence) Then Sign in and I have read this."
        case "D6": named == [read] && isStrong(words[0]) && wanted == "The foot's first line reads \(name), and the "
            + "panel reads \(sentence) Its one word is I have read this, in the strong ink."
        case "D7": drawn.texts.first == "Gmail signed out" && leads && named.dropFirst(2).count == 3
            && words.dropFirst(2).allSatisfy { $0.word == read && isStrong($0) }
        default: false
        }
        return DesignScoreCheck(id, ok: ok, detail: "the foot's line reads \(name); what it opens reads "
            + "\(drawn.texts), offering \(named). ")
    }

    private static func built(_ drawn: Drawn, in settled: Settled) -> some View {
        let box = drawn.frame.read.offsetBy(dx: -settled.spec.slot.minX, dy: -settled.spec.slot.minY)
        return drawn.line.ovationAppearance().overlay(alignment: .topLeading) {
            drawn.panel.fixedSize().offset(x: box.minX, y: box.minY)
        }
    }

    private static func everyFrame<T>(_ settled: Settled, _ work: ([Drawn]) throws -> T) async throws -> T {
        var drawn: [Drawn] = []
        for frame in settled.frames { drawn.append(try await draw(frame, settled.fixture)) }
        let answer = Result { try work(drawn) }
        for each in drawn { await each.stage.leave() }
        return try answer.get()
    }

    @Test("the picture and its measured panels are of the design's own six frames, and all seven decisions are on one")
    func readsTheSpec() throws {
        let settled = try Settled()
        #expect(settled.spec.slot == CGRect(x: 49, y: 530, width: 165, height: 19))
        #expect(settled.frames.map(\.id) == (1...6).map { "f\($0)" })
        #expect(Set(settled.decisions.values.joined()) == Set((1...7).map { "D\($0)" }))
    }

    @Test("every one of the six frames is built, and meets each check the design makes on it")
    func drawsTheSettledScreens() async throws {
        let settled = try Settled()
        try await Self.everyFrame(settled) { frames in
            for drawn in frames {
                for id in settled.decisions[drawn.frame.id] ?? [] {
                    let check = try Self.check(id, drawn, says: settled)
                    #expect(check.ok, "\(drawn.frame.id) \(id): \(check.detail)")
                }
            }
        }
    }

    @Test("each check fails on a frame that is not the one it is about")
    func eachCheckCanFail() async throws {
        let settled = try Settled()
        let wrong = ["D1": "f2", "D2": "f5", "D3": "f1", "D4": "f2", "D5": "f1", "D6": "f4", "D7": "f1"]
        try await Self.everyFrame(settled) { frames in
            for (id, frame) in wrong {
                let drawn = try #require(frames.first { $0.frame.id == frame })
                #expect(!(try Self.check(id, drawn, says: settled).ok), "\(id) is met by \(frame)")
            }
        }
    }

    @Test("each state is pictured light and dark, for a person to look at")
    func pictures() async throws {
        guard let named = ProcessInfo.processInfo.environment["OVATION_SHOT_DIR"], !named.isEmpty else {
            print("SIGNED OUT SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        let directory = URL(fileURLWithPath: named)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await Self.everyFrame(try Settled()) { frames in
            for drawn in frames {
                for (scheme, called) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                    try OffscreenShot.capture(drawn.panel, size: CGSize(width: 340, height: drawn.frame.isTheList ? 460 : 180),
                                              scheme: scheme, to: directory.appending(path:
                                                "signed-out-\(drawn.frame.id)-\(drawn.frame.state)-\(called).png"))
                }
            }
        }
    }

    @Test("signed out of Gmail as built, drawn for the design score")
    func matchesTheSettledDesign() async throws {
        guard let folder = DesignScoreSpec.captureFolder else {
            print("DESIGN SCORE: no TEST_RUNNER_DESIGN_SCORE_CAPTURE, so signed out of Gmail was not drawn. scripts/design-score.sh draws it.")
            return
        }
        let settled = try Settled()
        try await Self.everyFrame(settled) { frames in
            let drawn = Dictionary(uniqueKeysWithValues: frames.map { ($0.frame.id, $0) })
            var unread: [String] = []
            try DesignScoreCapture.capture(
                folder: folder,
                build: "RailFootLine with the FootReading and FootReadingList the shell opens, signed out of Gmail",
                view: { id in
                    settled.spec.framed(drawn[id].map { AnyView(Self.built($0, in: settled)) } ?? AnyView(Color.clear))
                },
                checks: { id in
                    (settled.decisions[id] ?? []).map { decision in
                        do {
                            return try Self.check(decision, try #require(drawn[id]), says: settled)
                        } catch {
                            unread.append("\(id) \(decision): \(error)")
                            return DesignScoreCheck(decision, ok: false, detail: "could not be read")
                        }
                    }
                })
            #expect(unread.isEmpty, "a frame could not be read: \(unread)")
        }
    }
}
