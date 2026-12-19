// ovation#450, PRD 46a, 47. The product's one word that is a control, and the
// one way it is drawn when there is nothing behind it yet.
//
// THE IDIOM IS THE DESIGN RECORD'S. A control here is a WORD carrying an
// underline at rest rather than a button with a border, and it carries that
// underline at rest rather than on hover, because a control must look like a
// control before anybody points at it (L49).
//
// AND THE HONEST STATE IS QUIET, NOT DISABLED. ovation#450's subject is eight
// words on the invoice list, every one of them drawn semibold and underlined,
// and none of them doing what the word says. That is worse than a greyed
// control, because it does not look disabled: it looks exactly like the live
// control it will become, and a control that is dead with no reason beside it is
// one somebody presses repeatedly and then works around (L109, L148).
//
// So a word with nowhere to go is drawn in the ordinary weight and the faint
// colour, reading as what the row still needs rather than as an offer, and its
// screen reader label says NOT YET and why. The row still says the same word,
// which matters: PRD 46a counts the list's rows BY their action word, so what
// the word IS may not change, only how it is drawn and what pressing it does.
//
// ONE COMPONENT AND THE GUARD THAT KEEPS IT THE ONLY ONE, in the same change.
// There were two hand rolled copies of this treatment when it was written, the
// invoice screen's Review and the list's action, and a shared thing that
// converts the site in front of whoever built it and leaves the rest is not
// consolidation (L613). `scripts/check-one-action-word.sh` refuses an underline
// anywhere else in the app's Swift, which is the shape a third copy would have
// to declare in order to look the same.
import SwiftUI

struct ActionWord: View {

    let word: String
    /// The design record gives the list's action 12.5 and the invoice screen's
    /// Review 14, so the size is the caller's and everything else is not.
    let size: CGFloat
    /// What pressing it does, or nil where nothing does that yet.
    var press: (() -> Void)?
    /// Why it cannot be pressed, said after the word to a screen reader. A
    /// refusal that only sighted readers can see is not a refusal (PRD 47).
    var notYet: String?
    /// What it is drawn on. The rail's foot carries Read on the espresso rail
    /// (ovation#99), where the page's ink would vanish, so it takes the design
    /// record's `--rail-read` there instead. One word, two grounds, one treatment.
    var ground: Ground = .page
    /// What a screen reader says for it, where the word alone is ambiguous: every
    /// line of the rail's foot says Read, so each says what it reads.
    var spoken: String?
    /// How the word is drawn where it can be pressed.
    var treatment: Treatment = .action

    enum Treatment {
        /// What the row or the screen is for: semibold, in the ground's ink.
        case action
        /// A small control beside the thing it acts on, which must not outweigh it
        /// (the settled designs' `.heldback`): the regular weight, in the accent,
        /// and underlined at rest like every other.
        case heldBack
        /// The way out of a refusal, said beside it (the settled review signature's
        /// `.sigagain`): semibold like an action, and in the accent, so it is read
        /// as the thing to press and not as more of the refusal's sentence.
        case remedy
    }

    /// The weight a pressable word is drawn in.
    var weight: Font.Weight {
        switch treatment {
        case .action, .remedy: return .semibold
        case .heldBack: return .regular
        }
    }

    /// The color a pressable word is drawn in. The accent is a page color, so a
    /// held back word or a remedy on the rail keeps the rail's own, where the
    /// accent would vanish as the page's ink does.
    var ink: Color {
        switch (treatment, ground) {
        case (.heldBack, .page), (.remedy, .page): return OvationPalette.accent
        case (.action, _), (.heldBack, .rail), (.remedy, .rail): return ground.ink
        }
    }

    enum Ground {
        case page
        case rail

        var ink: Color {
            switch self {
            case .page: return OvationPalette.ink
            case .rail: return OvationPalette.railRead
            }
        }
    }

    var body: some View {
        if let press {
            Button(word, action: press)
                .buttonStyle(WholeTarget())
                .font(.system(size: size, weight: weight))
                .foregroundStyle(ink)
                .underline()
                .accessibilityLabel(spoken ?? word)
        } else {
            Text(word)
                .font(.system(size: size))
                .foregroundStyle(OvationPalette.faint)
                .accessibilityLabel(notYet.map { "\(word), not yet: \($0)" } ?? word)
        }
    }
}
