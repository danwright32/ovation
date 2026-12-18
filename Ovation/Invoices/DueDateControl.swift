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
        PopupList(choices: Self.rows(for: choices),
                  asks: askAnotherDate == nil ? nil : "Another date...",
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

/// "Another date...": one of an invoice's dates, picked from a calendar or typed as
/// numbers (ovation#473, PRD 51u to 51w). It floats over the window as every sheet
/// does (PRD 48a, ovation#547), which is why it is its own view rather than a part
/// of the word in the foot that opens it.
///
/// THE FIELD AND THE CALENDAR SHOW ONE DATE. The field is the platform's own date
/// field, the control the shoot's times are typed into, so it holds a month, a
/// day and a year as numbers and can hold nothing that is not a calendar day:
/// there is no shape to refuse. Typing in it turns the calendar to that month, and
/// a day pressed on the calendar fills it.
///
/// THE CLIENT'S BOOKED DAYS ARE MARKED, and the booking on the picked day is named
/// under the calendar, so a shoot dated on a day the client booked nothing is seen
/// before it is saved. Nothing says what a dot means, and a day with no booking
/// says nothing at all: both are the settled design's decisions.
struct AnotherDatePanel: View {
    /// Which of an invoice's dates the panel is asking for. One panel for all of
    /// them, so a date is picked and refused the same way wherever it is asked.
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

    /// The settled design's width, which holds the field and the calendar side by
    /// side. Fixed, so a long sentence wraps inside it and never widens it.
    static let width: CGFloat = 520

    let asks: Asks
    /// The date as it stands, as the screen writes it, which the field starts on.
    let due: String
    /// Where the field starts when there is no date yet: this invoice's own date,
    /// or today where the date being asked for is the invoice's own.
    let example: BusinessDate
    /// The shoots this invoice's client has booked, which the calendar marks.
    let booked: [ClientBooking]
    /// Why the last save did not happen, said rather than swallowed.
    let refused: String?
    /// Asks for the date to be saved. Whoever hears the answer closes the panel
    /// once the date is saved, and hands a refusal back as `refused`.
    let save: (BusinessDate) -> Void
    /// What Cancel does.
    let close: () -> Void
    /// Told each time the date changes. `refused` answers the date that was in the
    /// field when Save was pressed, so whoever holds it drops it here and the panel
    /// never says it beside a date it was not about.
    let edited: () -> Void

    @State private var picked: BusinessDate
    /// The month the calendar is turned to, which the arrows move without moving
    /// the date.
    @State private var showing: CalendarMonth
    /// ViewInspector's way into the hosted panel, so a test can drive it (L442).
    let inspection = Inspection<Self>()

    init(asks: Asks = .due, due: String, example: BusinessDate, booked: [ClientBooking],
         refused: String?,
         save: @escaping (BusinessDate) -> Void, close: @escaping () -> Void,
         edited: @escaping () -> Void = {}) {
        self.asks = asks
        self.due = due
        self.example = example
        self.booked = booked
        self.refused = refused
        self.save = save
        self.close = close
        self.edited = edited
        let starts = PaymentTerms.read(due) ?? example
        _picked = State(initialValue: starts)
        _showing = State(initialValue: CalendarMonth(holding: starts) ?? .earliest)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 0) {
                    sentence(Self.words(asks.title, .system(size: 21, design: .serif)), OvationPalette.ink)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                    sentence(Self.words(asks.label, .system(size: 12)), OvationPalette.quiet)
                        .padding(.bottom, 3)
                    field
                    if let refused {
                        sentence(Self.words(refused, .system(size: 12)), OvationPalette.soft)
                            .padding(.top, 10)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    DateCalendar(showing: showing, picked: picked,
                                 booked: Set(booked.map(\.day.dayKey)),
                                 pick: pick, show: { showing = $0 })
                    ForEach(booked.filter { $0.day.dayKey == picked.dayKey }) { booking in
                        sentence(Self.words(naming: booking), OvationPalette.ink)
                            .padding(.top, 10)
                    }
                }
                .frame(width: DateCalendar.width, alignment: .leading)
            }
            .padding(.bottom, 14)
            HStack(spacing: 14) {
                Spacer(minLength: 0)
                Button("Cancel", action: close)
                    .buttonStyle(WholeTarget())
                    .foregroundStyle(AskingPanel.color(of: .quiet))
                Button("Save", action: commit)
                    .buttonStyle(WholeTarget())
                    .fontWeight(.semibold)
                    .foregroundStyle(AskingPanel.color(of: .accent))
                    .keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 13.5))
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(width: Self.width, alignment: .leading)
        .modifier(ReportsWhereItIsLaid(words: nil))
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
    }

    /// Month, day and year as numbers, in the business zone and never the Mac's: a
    /// date field draws its date in the environment's zone, so on a Mac set
    /// anywhere else the day drawn would not be the day saved.
    private var field: some View {
        DatePicker(asks.spoken, selection: Binding(
            get: { BusinessCalendar.noon(of: picked) ?? picked.instant },
            set: { pick(BusinessCalendar.day(forKey: BusinessCalendar.dayKey(for: $0))) }),
                   in: Self.pickable, displayedComponents: .date)
            .datePickerStyle(.stepperField)
            .labelsHidden()
            .environment(\.timeZone, BusinessCalendar.timeZone)
            .environment(\.calendar, Self.businessCalendar)
            .environment(\.locale, Self.monthDayYear)
            .accessibilityLabel(asks.spoken)
            .fixedSize()
    }

    /// A region that writes a date as two digits of month, two of day and the
    /// year, which is how the settled design draws the field, whatever this Mac's
    /// own region writes. The field draws digits only, so nothing else of the
    /// region reaches the screen.
    private static let monthDayYear = Locale(identifier: "es_PA")

    private static var businessCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BusinessCalendar.timeZone
        return calendar
    }

    /// The days the field may hold: the years the calendar turns through.
    private static let pickable: ClosedRange<Date> = {
        let years = CalendarMonth.years
        let first = BusinessCalendar.day(forKey: "\(years.lowerBound)-01-01").flatMap(BusinessCalendar.noon)
        let last = BusinessCalendar.day(forKey: "\(years.upperBound)-12-31").flatMap(BusinessCalendar.noon)
        return (first ?? .distantPast)...(last ?? .distantFuture)
    }()

    /// One sentence of the panel, free to wrap inside the column it is in.
    private func sentence(_ words: AttributedString, _ color: Color) -> some View {
        Text(words)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(ReportsWhereItIsLaid(words: words))
    }

    /// A sentence's words in the type they are drawn in.
    static func words(_ says: String, _ font: Font) -> AttributedString {
        var words = AttributedString(says)
        words.font = font
        return words
    }

    /// "Side by Side concert, booked 7:00 to 9:00 PM", the booking's name in the
    /// heavier weight the settled design gives it.
    static func words(naming booking: ClientBooking) -> AttributedString {
        words(booking.name, .system(size: 13, weight: .semibold))
            + words(String(booking.said.dropFirst(booking.name.count)), .system(size: 13))
    }

    /// The one way the date changes, from the field or from the calendar.
    private func pick(_ day: BusinessDate?) {
        guard let day, day.dayKey != picked.dayKey else { return }
        picked = day
        if let month = CalendarMonth(holding: day) { showing = month }
        edited()
    }

    /// Hands the date over.
    ///
    /// THE PANEL NEVER CLOSES ITSELF. A date can still be refused by whatever
    /// writes it, and that answer arrives after the press, so a panel gone at the
    /// press would have nowhere to say it.
    func commit() {
        save(picked)
    }
}

extension AnotherDatePanel {
    /// Where the panel and each sentence in it were laid out, in the window, with
    /// the words and type each sentence was drawn in. A hosted test reads it to
    /// hold that no sentence is cut short or runs past the panel.
    struct Laid: Equatable, Sendable {
        struct Sentence: Equatable, Sendable {
            let words: AttributedString
            let frame: CGRect
        }

        var panel: CGRect?
        var sentences: [Sentence] = []
    }

    struct LaidKey: PreferenceKey {
        static let defaultValue = Laid()

        static func reduce(value: inout Laid, nextValue: () -> Laid) {
            let next = nextValue()
            value.panel = value.panel ?? next.panel
            value.sentences += next.sentences
        }
    }
}

/// Reports where a sentence was laid out, or the panel itself where `words` is nil.
private struct ReportsWhereItIsLaid: ViewModifier {
    let words: AttributedString?

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { space in
                let frame = space.frame(in: .global)
                Color.clear.preference(
                    key: AnotherDatePanel.LaidKey.self,
                    value: words.map { .init(sentences: [.init(words: $0, frame: frame)]) }
                        ?? .init(panel: frame))
            }
        }
    }
}
