import SwiftUI

struct FootEntryWords: View {
    let signIn: SignInToLook?
    var name: String?
    let done: () -> Void

    private enum Place: Hashable {
        case signIn, wait
    }

    @FocusState private var focus: Place?
    @AccessibilityFocusState private var spokenFocus: Place?
    @State private var signInWasFocused = false

    var body: some View {
        if let signIn {
            offered(signIn)
        } else {
            word(RailFoot.readIt, press: done)
        }
    }

    private func offered(_ signIn: SignInToLook) -> some View {
        let isCounting = signIn.wait != nil
        return ZStack(alignment: .leading) {
            if isCounting {
                EverySecond {
                    Text(signIn.wait ?? "")
                        .typeFace(.sentence)
                        .monospacedDigit()
                        .foregroundStyle(OvationPalette.quiet)
                }
                .focusable(interactions: .activate)
                .focused($focus, equals: .wait)
                .accessibilityFocused($spokenFocus, equals: .wait)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: RailFoot.betweenTheTwoWords) {
                    word(RailFoot.signInWord) {
                        signInWasFocused = focus == .signIn || spokenFocus == .signIn
                        Task { await signIn.press() }
                    }
                    .focused($focus, equals: .signIn)
                    .accessibilityFocused($spokenFocus, equals: .signIn)
                    word(RailFoot.readIt, treatment: .second, press: done)
                }
            }
        }
        .onChange(of: isCounting) { _, counting in
            guard signInWasFocused else { return }
            let place = counting ? Place.wait : .signIn
            focus = place
            spokenFocus = place
        }
    }

    private func word(_ said: String, treatment: ActionWord.Treatment = .action,
                      press: @escaping () -> Void) -> ActionWord {
        ActionWord(word: said, style: .body, press: press, spoken: name.map { "\(said): \($0)" }, treatment: treatment)
    }
}

extension RailFoot {
    static let signInWord = "Sign in"
    static let betweenTheTwoWords: CGFloat = 18

    static func stillReading(_ id: Problem.ID?, among open: [Problem]) -> Problem.ID? {
        if open.contains(where: { $0.id == id }) { return id }
        guard id == Problem.identity(kind: .signedOutOfGmail, subject: nil) else { return nil }
        return open.first { $0.kind == .gmailNotReached }?.id
    }

    static func announcement(from old: SigningIn?, to new: SigningIn?, among open: [Problem]) -> String? {
        switch (old, new) {
        case (_, .waitingOnGoogle): SigningIn.waitingWords
        case (.looking, .idle): open.first { $0.kind == .gmailNotReached }?.sentence
        default: new?.sentence
        }
    }
}
