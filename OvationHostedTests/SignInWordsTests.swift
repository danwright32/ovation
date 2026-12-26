import BackstageGoogle
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct SignInWordsTests {

    enum Surface: CaseIterable { case panel, list }

    private static let signedOut = SentFolderCheck.signedOutSentence
    private static let looking = "You are signed in to Gmail. Ovation is looking in the Sent folder for the email it lost "
        + "touch with while sending."
    private static let timedOut = "Timed out waiting for Google. Close any old browser tabs and try again."

    @MainActor
    private final class Read { var count = 0 }

    private static func signedOutStore() -> ProblemsStore {
        let problems = ProblemsStore(journal: InMemoryProblemsJournal())
        _ = problems.raise(kind: .signedOutOfGmail, subject: nil, sentence: signedOut,
                           now: Date(timeIntervalSinceReferenceDate: 1), ifOpenAndRead: .updateQuietly)
        return problems
    }

    private static func view(_ surface: Surface, _ signIn: SignInToLook, read: Read = Read()) -> AnyView {
        switch surface {
        case .panel: AnyView(FootReading(sentence: signedOut, done: { read.count += 1 }, signIn: signIn))
        case .list: AnyView(FootReadingList(problems: signedOutStore(), read: { _ in read.count += 1 }, signIn: signIn))
        }
    }

    private static func words(_ view: some View) throws -> [ActionWord] {
        try view.inspect().findAll(ActionWord.self).map { try $0.actualView() }
    }

    private static func texts(_ view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
            .filter { $0 != "Gmail signed out" }
    }

    @Test("signed out, Sign in leads in the strong ink and I have read this stands quiet beside it",
          arguments: Surface.allCases)
    func signInLeads(surface: Surface) throws {
        let read = Read()
        let view = Self.view(surface, SignInStage().signIn, read: read)

        let words = try Self.words(view)
        #expect(words.map(\.word) == ["Sign in", "I have read this"])
        #expect(words.map(\.treatment) == [.action, .second])
        #expect(words.map(\.spoken) == (surface == .panel ? [nil, nil]
            : ["Sign in: Gmail signed out", "I have read this: Gmail signed out"]))
        #expect(try Self.texts(view) == [Self.signedOut, "Sign in", "I have read this"])
        try view.inspect().find(button: "I have read this").tap()
        #expect(read.count == 1)
    }

    @Test("pressing Sign in puts one counting line in place of both words, under the same sentence",
          arguments: Surface.allCases)
    func theWordsBecomeTheWait(surface: Surface) async throws {
        let stage = SignInStage()
        try Self.view(surface, stage.signIn).inspect().find(button: "Sign in").tap()
        await stage.googleIsOpen()
        stage.moment = stage.start.addingTimeInterval(12)

        let view = Self.view(surface, stage.signIn)
        #expect(try Self.words(view).isEmpty)
        #expect(try Self.texts(view) == [Self.signedOut, "Waiting on Google in your browser, 12s"])
        #expect(stage.pagesOpened == 1)
        await stage.leave()
    }

    @Test("closed and opened again, the wait has gone on counting and offers nothing to press twice",
          arguments: Surface.allCases)
    func theCountOutlivesThePanel(surface: Surface) async throws {
        let stage = SignInStage()
        await stage.press()
        stage.moment = stage.start.addingTimeInterval(5)
        #expect(try Self.texts(Self.view(surface, stage.signIn)).last == "Waiting on Google in your browser, 5s")

        stage.moment = stage.start.addingTimeInterval(41)
        #expect(try Self.texts(Self.view(surface, stage.signIn)).last == "Waiting on Google in your browser, 41s")
        await stage.signIn.press()
        #expect(stage.pagesOpened == 1)
        await stage.leave()
    }

    @Test("signed in, it says it is looking and counts from the sign in", arguments: Surface.allCases)
    func signedInItSaysItIsLooking(surface: Surface) async throws {
        let stage = SignInStage()
        await stage.press()
        stage.moment = stage.start.addingTimeInterval(30)
        await stage.signsIn()
        stage.moment = stage.start.addingTimeInterval(32)

        let view = Self.view(surface, stage.signIn)
        #expect(try Self.words(view).isEmpty)
        #expect(try Self.texts(view) == [Self.looking, "Looking, 2s"])
        await stage.leave()
    }

    @Test("a sign in that did not finish says why, and Sign in there opens Google's page again",
          arguments: Surface.allCases)
    func aFailureOffersAnotherTry(surface: Surface) async throws {
        let stage = SignInStage()
        await stage.press()
        await stage.fails(GmailAuthManager.AuthError.exchangeFailed(Self.timedOut))

        let view = Self.view(surface, stage.signIn)
        #expect(try Self.texts(view)
            == ["Signing in to Gmail did not finish. " + Self.timedOut, "Sign in", "I have read this"])
        #expect(try Self.words(view).map(\.treatment) == [.action, .second])

        try view.inspect().find(button: "Sign in").tap()
        await stage.googleIsOpen()
        #expect(stage.pagesOpened == 2)
        await stage.signsIn()
        #expect(stage.looks == 1)
        await stage.leave()
    }

    @Test("every other entry in the list offers I have read this alone, in the strong ink")
    func otherEntriesAreUnchanged() throws {
        let problems = Self.signedOutStore()
        for kind in [ProblemKind.backupsAreStale, .gmailNotReached] {
            _ = problems.raise(kind: kind, subject: nil, sentence: "\(kind.rawValue)",
                               now: Date(timeIntervalSinceReferenceDate: 0), ifOpenAndRead: .updateQuietly)
        }

        let words = try Self.words(FootReadingList(problems: problems, read: { _ in }, signIn: SignInStage().signIn))
        #expect(words.map(\.word) == ["Sign in", "I have read this", "I have read this", "I have read this"])
        #expect(words.map(\.treatment) == [.action, .second, .action, .action])
    }

    private static func root(_ problems: ProblemsStore, _ signIn: SignInToLook) -> RootView {
        RootView(presenter: LaunchPresenter(store: problems), store: problems, now: Date.init,
                 roster: RosterPresenter(clients: [], write: { _, _ in }),
                 shell: ShellPresenter(selected: .invoices, rosterHasWork: { false }), signIn: signIn)
    }

    @Test("the window hands its sign in to the signed out entry's panel and list, and to no other panel")
    func theWindowHandsItsSignInOn() throws {
        let problems = Self.signedOutStore()
        _ = problems.raise(kind: .backupsAreStale, subject: nil, sentence: "behind",
                           now: Date(timeIntervalSinceReferenceDate: 2), ifOpenAndRead: .updateQuietly)
        let signIn = SignInStage().signIn
        let shell = try Self.root(problems, signIn).inspect().find(ShellView.self).actualView()

        #expect(shell.everything().signIn === signIn)
        let offered = problems.open.map { ($0.kind, shell.reading(for: $0).signIn === signIn) }
        #expect(offered.filter(\.1).map(\.0) == [.signedOutOfGmail])
    }

    @Test("by keyboard alone: Tab and Space sign in, and after the wait Space signs in again without looking for the word",
          .enabled("UNMEASURED: the Mac's Keyboard navigation setting is off, so no button takes the keyboard") {
              await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled }
          })
    func theKeyboardKeepsItsPlace() async throws {
        let stage = SignInStage()
        let window = RealClick.host(Self.view(.panel, stage.signIn).padding(40), size: CGSize(width: 400, height: 260))
        window.makeKey()
        let tab = RealKey.press(keyCode: 48, characters: "\t", in: window)
        let space = RealKey.press(keyCode: 49, characters: " ", in: window)
        let opened = await RealKey.eventually { stage.pagesOpened == 1 }
        #expect(opened, "keyboard navigation \(NSApp.isFullKeyboardAccessEnabled), Tab \(tab), Space \(space)")

        await stage.googleIsOpen()
        let waiting = await RealKey.eventually { window.firstResponder !== window }
        #expect(waiting, "the keyboard's place was lost when the wait took the words' place")
        await stage.fails(CancellationError())
        #expect(await RealKey.eventually {
            if stage.pagesOpened == 1 { _ = RealKey.press(keyCode: 49, characters: " ", in: window) }
            return stage.pagesOpened == 2
        }, "Space no longer reached Sign in after the failure: \(String(describing: window.firstResponder))")
        await stage.googleIsOpen()
        await stage.leave()
    }

    @Test("the list of everything open closes once nothing is past the two lines, and stays closed when a third comes back")
    func theListClosesWithItsWord() async throws {
        let problems = Self.signedOutStore()
        func raise(_ kind: ProblemKind) {
            _ = problems.raise(kind: kind, subject: nil, sentence: kind.rawValue,
                               now: Date(timeIntervalSinceReferenceDate: 2), ifOpenAndRead: .showAgain)
        }
        raise(.backupsAreStale)
        raise(.gmailNotReached)
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        let view = ShellView(shell: presenter, roster: RosterPresenter(clients: [], write: { _, _ in }),
                             problems: problems, now: Date.init, signIn: SignInStage().signIn)
        let window = RealClick.host(view, size: CGSize(width: OvationWindow.minimumWidth,
                                                       height: OvationWindow.minimumHeight))
        func listIsUp() -> Bool { NSApp.windows.contains { $0.isVisible && $0.parent === window } }
        presenter.readEverything()
        #expect(await RealKey.eventually { listIsUp() }, "the list never opened, so nothing below was measured")

        _ = problems.resolve(ProblemKind.gmailNotReached.rawValue, because: "read",
                             now: Date(timeIntervalSinceReferenceDate: 3))
        #expect(await RealKey.eventually { !presenter.readingEverything }, "the list is still asked for with nothing to open it from")
        raise(.gmailNotReached)
        #expect(await RealKey.eventually { problems.open.count == 3 && !listIsUp() })
        #expect(!presenter.readingEverything)
        withExtendedLifetime(window) {}
    }

    @Test("an open panel follows its entry to Gmail not reached, and each change is said to VoiceOver")
    func thePanelFollowsAndEachChangeIsSaid() async throws {
        @MainActor final class Heard { var said: [String] = [] }
        let heard = Heard()
        let problems = Self.signedOutStore()
        let stage = SignInStage()
        let missed = SentFolderCheck.notReachedSentence
        stage.whenTheLookEnds = {
            _ = problems.raise(kind: .gmailNotReached, subject: nil, sentence: missed,
                               now: Date(timeIntervalSinceReferenceDate: 3), ifOpenAndRead: .updateQuietly)
            _ = problems.resolve(ProblemKind.signedOutOfGmail.rawValue, because: "signed in",
                                 now: Date(timeIntervalSinceReferenceDate: 3))
        }
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        let view = ShellView(shell: presenter, roster: RosterPresenter(clients: [], write: { _, _ in }),
                             problems: problems, now: Date.init, signIn: stage.signIn,
                             announce: { heard.said.append($0) })
        let window = RealClick.host(view, size: CGSize(width: OvationWindow.minimumWidth,
                                                       height: OvationWindow.minimumHeight))
        presenter.read(ProblemKind.signedOutOfGmail.rawValue)

        await stage.press()
        #expect(await RealKey.eventually { heard.said.count == 1 })
        await stage.signsIn()
        #expect(await RealKey.eventually { heard.said.count == 2 })
        #expect(presenter.reading == ProblemKind.signedOutOfGmail.rawValue)
        await stage.lookEnds()
        #expect(await RealKey.eventually { heard.said.count == 3 })

        #expect(heard.said == ["Waiting on Google in your browser", Self.looking, missed])
        #expect(presenter.reading == ProblemKind.gmailNotReached.rawValue)
        #expect(await RealKey.eventually { NSApp.windows.contains { $0.isVisible && $0.parent === window } },
                "the panel closed when its entry became Gmail not reached")
        #expect(presenter.reading == ProblemKind.gmailNotReached.rawValue)
        _ = problems.resolve(ProblemKind.gmailNotReached.rawValue, because: "read",
                             now: Date(timeIntervalSinceReferenceDate: 4))
        #expect(await RealKey.eventually { presenter.reading == nil })
        withExtendedLifetime(window) {}
    }
}
