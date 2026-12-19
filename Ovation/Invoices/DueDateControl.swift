// ovation#473, PRD 5.7. When this invoice is due, as a control rather than a
// figure.
//
// THE DESIGN RECORD DRAWS IT AND THE APP PRINTED IT. `docs/design/invoice.html`
// gives the foot "Dated 29 Aug 2026, due " followed by a button that opens a list
// of four terms, each with the day it lands on beside it, and an "Another date..."
// entry that opens a panel. Ovation drew the due date as text, so the one thing
// PRD 5.7 says is overridable per invoice could not be overridden.
//
// THE LIST HANGS UPWARD, which is the design record's own `.poplist.up`: it is
// opened from the foot of the screen and there is no room below it.
//
// THE THREE DOTS SAY A QUESTION IS COMING, which is the macOS convention and is
// true here: that entry opens a panel rather than doing anything.
//
// IT IS NOT OFFERED AT ALL ON AN INVOICE THAT MAY NOT BE EDITED, rather than
// offered and then refused, because a control that opens onto a refusal is a dead
// control (L651, L109). `InvoiceDueDateWriter` refuses the same states, because a
// screen gating a write is not the write being guarded (L196).
import SwiftUI

struct DueDateControl: View {

    /// The date the invoice was written, rendered, or empty where it has none.
    let issued: String
    let due: String
    let choices: [InvoiceScreenPresenter.DueChoice]
    /// What saving a date does, or nil where this invoice may not be edited.
    var save: ((BusinessDate) -> Void)?
    /// What "Another date..." does: asks the screen to float `AnotherDatePanel`
    /// over itself (ovation#547). The panel is the screen's to draw, because a
    /// sheet floats over the window and this is a word in the foot. Nil offers no
    /// such entry, rather than one that opens nothing (L109).
    var askAnotherDate: (() -> Void)?

    @State private var listIsOpen = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(issuedAndDue)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(OvationPalette.soft)
            // THE PRODUCT'S ONE WORD THAT IS A CONTROL (ovation#450), rather
            // than a second copy of the treatment. `check-one-action-word.sh`
            // refuses an underline written anywhere else, which is what caught
            // this one being hand rolled.
            ActionWord(word: due.isEmpty ? "Set a date" : due, size: 12.5,
                       press: canBeChanged ? { listIsOpen.toggle() } : nil,
                       notYet: whyNot)
        }
        .popover(isPresented: $listIsOpen, arrowEdge: .top) { termList }
    }

    /// Whether the date can be changed at all.
    ///
    /// TWO CONDITIONS READ ONCE, so whether the word is a control and what it
    /// says when it is not come from one answer rather than two that can
    /// disagree (L70).
    private var canBeChanged: Bool { save != nil && !choices.isEmpty }

    /// Why it cannot, in a sentence rather than a silence.
    private var whyNot: String? {
        if save == nil { return "this invoice has been sent" }
        if choices.isEmpty { return "the invoice has no date to count a term from" }
        return nil
    }

    /// "Dated 12 Nov 2026, due " with the control after it.
    private var issuedAndDue: String {
        issued.isEmpty ? "Due " : "Dated \(issued), due "
    }

    // MARK: the list of terms

    /// THE DAY EACH TERM LANDS ON IS BESIDE IT, which the design record shows
    /// rather than leaving the reader to count fourteen days in their head.
    ///
    /// AND IT IS `PopupList`, THE ONE LIST, rather than the copy that used to be
    /// here. The design record builds this and the service types from one
    /// `popList` and records why in terms: they were built as two and merged in
    /// the same change, because the second copy is what makes the first stop
    /// being the single site (L370, L613). This was that second copy.
    private var termList: some View {
        Self.termList(Self.rows(for: choices),
                  ask: askAnotherDate.map { ask in
                      {
                          listIsOpen = false
                          ask()
                      }
                  },
                  choose: { choice in
                      listIsOpen = false
                      // ADDRESSED BY THE TERM'S OWN DAY, found back through the
                      // list's identity rather than by position, because a list
                      // addressed by position measures whatever occupies it
                      // (L237).
                      guard let term = choices.first(where: { $0.says == choice.id })
                      else { return }
                      save?(term.day)
                  })
    }

    /// The list itself, static so a test can open it with nothing in it.
    ///
    /// THE SENTENCE IS NEVER DRAWN TODAY: the terms are empty only where the
    /// invoice has no date, and then the word refuses to open the list at all.
    static func termList(_ rows: [PopupList.Choice], ask: (() -> Void)?,
                         choose: @escaping (PopupList.Choice) -> Void) -> some View {
        PopupList(choices: rows,
                  whenEmpty: .init(says: "This invoice has no date to count a term from."),
                  asks: ask == nil ? nil : "Another date...",
                  ask: ask,
                  choose: choose)
    }

    /// The terms as the one list draws them.
    ///
    /// NAMED AND STATIC SO IT CAN BE TESTED. The list is presented in a popover,
    /// which is its own window and beyond any view tree test, so this
    /// translation is the only part of the conversion a test can hold, and it is
    /// the part that decides which date a press saves (L442).
    ///
    /// THE IDENTITY IS THE TERM'S OWN WORDS, which `PaymentTerms` guarantees are
    /// distinct, and the control looks the term back up by it rather than by
    /// position, because a row addressed by position saves whatever currently
    /// occupies it (L237).
    static func rows(for choices: [InvoiceScreenPresenter.DueChoice]) -> [PopupList.Choice] {
        choices.map {
            PopupList.Choice(id: $0.says, says: $0.says, beside: $0.lands,
                             isCurrent: $0.isCurrent)
        }
    }

    // MARK: another date
}

/// "Another date...": a date typed, read or refused by name (ovation#473). It floats
/// over the invoice screen as every sheet does (PRD 48a, ovation#547), which is why
/// it is its own view rather than a part of the word in the foot that opens it.
///
/// A DATE TYPED IS READ OR REFUSED BY NAME, never quietly rounded to something near
/// it. The refusal shows the shape rather than describing a format, in the
/// vocabulary of what is already on screen (L399, L50).
struct AnotherDatePanel: View {
    /// Which of an invoice's dates the panel is asking for. One panel for both, so
    /// a date is typed, read and refused the same way wherever it is asked.
    enum Asks: CaseIterable {
        case due
        /// The date of the work on a draft made from scratch (ovation#914).
        case workDay
        /// The day one shoot of a correction was (ovation#951).
        case shootDay

        var title: String {
            switch self {
            case .due: return "When this invoice is due"
            case .workDay: return "The date of the work"
            case .shootDay: return "When the shoot was"
            }
        }

        var label: String {
            switch self {
            case .due: return "Due"
            case .workDay: return "Date"
            case .shootDay: return "Shoot date"
            }
        }

        var spoken: String {
            switch self {
            case .due: return "Due date"
            case .workDay: return "Date of the work"
            case .shootDay: return "Shoot date"
            }
        }
    }

    let asks: Asks
    /// The date as it stands, which the field starts with.
    let due: String
    /// The example a refusal shows: this invoice's own date, or today where the
    /// date being asked for is the invoice's own.
    let example: BusinessDate
    /// Why the last save did not happen, said rather than swallowed.
    let refused: String?
    /// Asks for the date to be saved. Whoever hears the answer closes the panel
    /// once the date is saved, and hands a refusal back as `refused`.
    let save: (BusinessDate) -> Void
    /// What Cancel does.
    let close: () -> Void
    /// Told each time the field's text changes. `refused` answers the date that
    /// was in the field when Save was pressed, so whoever holds it drops it here
    /// and the panel never says it beside a date it was not about.
    let edited: () -> Void

    @State private var typed: String
    @State private var badlyTyped = false
    /// ViewInspector's way into the hosted panel, so a test can type into it (L442).
    let inspection = Inspection<Self>()

    init(asks: Asks = .due, due: String, example: BusinessDate, refused: String?,
         save: @escaping (BusinessDate) -> Void, close: @escaping () -> Void,
         edited: @escaping () -> Void = {}) {
        self.asks = asks
        self.due = due
        self.example = example
        self.refused = refused
        self.save = save
        self.close = close
        self.edited = edited
        _typed = State(initialValue: due)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(asks.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(OvationPalette.ink)
            Text(asks.label)
                .font(.system(size: 12))
                .foregroundStyle(OvationPalette.quiet)
            TextField("", text: $typed)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .frame(width: 220)
                .onSubmit(commit)
                .onChange(of: typed) { _, _ in edited() }
                .accessibilityLabel(asks.spoken)
            if badlyTyped {
                // THE EXAMPLE IS THIS INVOICE'S OWN DATE, which is already on
                // screen beside the field, rather than a date from nowhere.
                Text(PaymentTerms.refusalSentence(showing: example))
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 260, alignment: .leading)
            } else if let refused {
                // ONE SENTENCE AT A TIME. A date that could not be read is the one
                // in the field now, so it is said over a refusal of the one before.
                Text(refused)
                    .font(.system(size: 12))
                    .foregroundStyle(OvationPalette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 260, alignment: .leading)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Cancel", action: close)
                Button("Save", action: commit)
                    .keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 13))
        }
        .padding(20)
        .frame(minWidth: 300, alignment: .leading)
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    /// Reads what was typed, or says it could not.
    ///
    /// THE PANEL STAYS OPEN ON A REFUSAL, because closing it would throw away
    /// what was typed and leave nothing saying why (L628).
    ///
    /// AND IT NEVER CLOSES ITSELF ON A DATE IT COULD READ. A date that reads can
    /// still be refused by whatever writes it, and that answer arrives after the
    /// press, so a panel gone at the press would have nowhere to say it.
    func commit() {
        guard let read = PaymentTerms.read(typed) else {
            badlyTyped = true
            return
        }
        badlyTyped = false
        save(read)
    }
}
