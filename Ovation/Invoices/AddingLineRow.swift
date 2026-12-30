// ovation#457, PRD 5.4. The row being filled in when a line is being added.
//
// IT IS ITS OWN VIEW BECAUSE ITS STATE IS THE SCREEN'S. The row exists, and the
// type may or may not be chosen yet, and both are states of this viewing rather
// than of the invoice. A view tree test cannot press a button and then see what
// `@State` did, so a row drawn from the screen's own state is a row nothing can
// check (L442). Taking its state as values makes every one of them a case, the
// same arrangement `PopupList` and `DueDateControl` use.
//
// THE TYPE FIRST, THEN ITS FIGURES, IN THE ROW ITSELF, which is the order the
// design record draws and the reason the word appends a row at all: the line is
// built where it is going to live. A type charged by the hour takes its hours and
// its rate and the amount works itself out; every other type takes an amount.
//
// AND IT IS SUNK, which is what this screen already uses for a surface you are
// working on.
//
// THE LINE COMMITS ON ENTER AND ON LEAVING ITS FIELDS, both, which the design
// record specifies. With only the first, typing an amount and clicking anywhere
// else loses it and says nothing, which is exactly the defect the rest of this
// screen is written against. Going from the hours to the rate, or to the row's own
// type list, is not leaving it (PRD 51q, `LineBeingAdded.leavingTheFieldCommits`).
//
// AND IT CAN BE LEFT WITHOUT BEING WRITTEN (ovation#489, Dan 2026-09-29). Escape
// closes the list if it is open and cancels the line if it is not (PRD 51s), and
// the Cancel word the screen draws in place of Add a line does the same for the
// mouse (PRD 51p). The type stays the chooser until the line is written, so a
// type chosen by mistake is changed rather than started again (PRD 51r, 51t).
import SwiftData
import SwiftUI

struct AddingLineRow: View {

    /// The line being added: its type, its figures and whether its list is open.
    @Binding var line: LineBeingAdded
    /// The types on offer, as the one list draws them.
    let types: [PopupList.Choice]
    /// Whether the list offers to make a new type. NIL DROPS THE ENTRY rather
    /// than offering a word that opens nothing (L109).
    var askNewType: (() -> Void)?
    let choose: (PopupList.Choice) -> Void
    let commit: () -> Void
    /// Escape, which the screen answers, because cancelling the line removes
    /// this row and the row cannot remove itself.
    let escape: () -> Void

    /// The design record's own column widths, taken from the screen so the row
    /// being filled in lines up with the rows above it (L553).
    let columns: (hours: CGFloat, rate: CGFloat, amount: CGFloat,
                  gap: CGFloat, side: CGFloat)

    /// THE INSET, 8 ON EVERY SIDE (Dan, 2026-09-29, PRD 51t). Measured in the
    /// design record before it: the chooser and the amount field sat 0 from the
    /// shaded row's edge while the row gave them 8 above and below, and Dan's
    /// screenshot showed the chooser's edge touching the column's. So the shading
    /// reaches this far past the columns on each side, and the controls stay on
    /// the column edges every other line uses.
    static let inset: CGFloat = 8

    enum Place: Hashable {
        case chooser, hours, rate, amount

        static func first(for line: LineBeingAdded) -> Place {
            guard let type = line.chosen else { return .chooser }
            return type.isByTheHour ? .hours : .amount
        }

        /// A FIELD THE NEW TYPE DOES NOT TAKE LOSES THE KEYBOARD BY GOING, which is
        /// changing the type and not leaving the line.
        func isAField(of line: LineBeingAdded) -> Bool {
            guard let type = line.chosen else { return false }
            return self == .amount ? !type.isByTheHour : type.isByTheHour && self != .chooser
        }
    }

    @FocusState private var focused: Place?

    var body: some View {
        HStack(spacing: columns.gap) {
            chooser
            Spacer(minLength: 0)
            // A CELL THE TYPE DOES NOT TAKE IS BLANK, never zero: a quantity of
            // nothing is not drawn (PRD 5.1b).
            if line.chosen?.isByTheHour == true {
                field("Hours", $line.hours, .hours, columns.hours)
                field("Rate", $line.rate, .rate, columns.rate)
                Text(line.workedOut.map(PDFText.money) ?? "")
                    .typeFace(.figureRow)
                    .monospacedDigit()
                    .foregroundStyle(OvationPalette.ink)
                    .frame(width: columns.amount, alignment: .trailing)
                    .accessibilityLabel("Amount")
                    .accessibilityValue(line.workedOut.map(PDFText.money) ?? "")
            } else {
                Color.clear.frame(width: columns.hours, height: 1)
                Color.clear.frame(width: columns.rate, height: 1)
                if line.chosen == nil {
                    Color.clear.frame(width: columns.amount, height: 1)
                } else {
                    field("Amount", $line.amount, .amount, columns.amount)
                }
            }
        }
        .padding(Self.inset)
        .background(OvationPalette.sunk)
        .padding(.horizontal, columns.side - Self.inset)
        .padding(.bottom, InvoiceScreenView.Column.rule)
        .overlay(alignment: .bottom) {
            Divider().overlay(OvationPalette.ruleSoft).padding(.horizontal, columns.side - Self.inset)
        }
        // ESCAPE NEEDS SOMETHING IN THE ROW TO HOLD FOCUS. So the first thing left to
        // fill in is focused when the row appears, when the list closes and when the
        // type changes, which is also where the next keystroke belongs.
        .onExitCommand(perform: escape)
        .onAppear { focused = .first(for: line) }
        .onChange(of: line.listIsOpen) { _, isOpen in
            if !isOpen { focused = .first(for: line) }
        }
        .onChange(of: line.chosen?.id) { _, _ in focused = .first(for: line) }
        .onChange(of: focused) { was, now in
            guard now == nil, let was, was != .chooser else { return }
            guard was.isAField(of: line) else {
                focused = .first(for: line)
                return
            }
            if line.leavingTheFieldCommits { commit() }
        }
    }

    // NO PLACEHOLDER READING 0.00: a figure the screen has not been given is never
    // drawn as one (PRD 5.1b).
    private func field(_ spoken: String, _ text: Binding<String>, _ place: Place,
                       _ width: CGFloat) -> some View {
        TextField("", text: text)
            .textFieldStyle(.plain)
            .typeFace(.figureRow)
            .monospacedDigit()
            .foregroundStyle(OvationPalette.ink)
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, Self.fieldInset)
            .frame(width: width, height: OvationType.figureRow.pitch)
            .background(OvationPalette.background, in: RoundedRectangle(cornerRadius: Self.corner))
            .overlay {
                RoundedRectangle(cornerRadius: Self.corner).strokeBorder(OvationPalette.rule, lineWidth: 1)
            }
            .overlay {
                if focused == place {
                    RoundedRectangle(cornerRadius: Self.corner + Self.ringStandsOff)
                        .stroke(OvationPalette.accent, lineWidth: 2)
                        .padding(-Self.ringStandsOff)
                }
            }
            .accessibilityLabel(spoken)
            .focused($focused, equals: place)
            .onSubmit(commit)
    }

    private static let corner: CGFloat = 4
    private static let fieldInset: CGFloat = 5
    private static let ringStandsOff: CGFloat = 2

    private var chooser: some View {
        TypeChooser(chosen: line.chosen?.name, listIsOpen: $line.listIsOpen, types: types,
                    askNewType: askNewType, choose: choose)
            .focusable(line.chosen == nil)
            .focusEffectDisabled()
            .focused($focused, equals: .chooser)
    }
}

/// The control a line's service type is chosen with, and the one list under it.
///
/// THE TYPE IS CHOSEN IN THE LINE'S OWN DESCRIPTION, and it reads as a control at
/// rest rather than on hover only (L49). Its triangle is drawn rather than typed,
/// so nothing between here and a render can mangle it.
///
/// A CHOSEN TYPE STAYS THE CHOOSER (Dan, 2026-09-29, PRD 51t), rejected against
/// plain text that reopens the list, because plain text reads as a line already
/// written and nothing at rest says it can be pressed. It is drawn SHADED WITH NO
/// BORDER, a soft patch of the selection shade, rejected against an underlined name
/// and a square outline: before a type is chosen the bordered button asks a
/// question, and after it the shade says the answer can still be changed without
/// asking it again.
struct TypeChooser: View {

    /// What the line is charged as, or nil while the chooser still asks.
    let chosen: String?
    @Binding var listIsOpen: Bool
    /// The types on offer, as the one list draws them.
    let types: [PopupList.Choice]
    /// Whether the list offers to make a new type. NIL DROPS THE ENTRY rather
    /// than offering a word that opens nothing (L109).
    var askNewType: (() -> Void)?
    let choose: (PopupList.Choice) -> Void

    var body: some View {
        Button { listIsOpen.toggle() } label: {
            HStack(spacing: 6) {
                Text(chosen ?? "Choose a type")
                Triangle()
                    .fill(OvationPalette.faint)
                    .frame(width: 8, height: 5)
            }
            .typeStacked(.row)
            .foregroundStyle(OvationPalette.soft)
            .padding(.horizontal, 8 + 1)
            .padding(.vertical, 1 + 1)
            .background(face)
        }
        .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 5)))
        .accessibilityLabel(chosen == nil ? "Choose a type" : "Type")
        .accessibilityValue(chosen ?? "")
        .popover(isPresented: $listIsOpen, arrowEdge: .bottom) {
            Self.list(types,
                      askNewType: askNewType.map { ask in
                          {
                              listIsOpen = false
                              ask()
                          }
                      },
                      choose: choose)
        }
    }

    /// The types as the one list draws them, static so a test can open it with
    /// nothing in it. A store can hold no type, and then the list says so above
    /// the entry that makes one.
    static func list(_ types: [PopupList.Choice], askNewType: (() -> Void)?,
                     choose: @escaping (PopupList.Choice) -> Void) -> some View {
        PopupList(choices: types,
                  whenEmpty: .init(says: "There are no types yet."),
                  asks: askNewType == nil ? nil : "New type...",
                  ask: askNewType,
                  choose: choose)
    }

    /// The chooser's face: bordered while it asks, shaded once it is answered.
    @ViewBuilder private var face: some View {
        if chosen == nil {
            RoundedRectangle(cornerRadius: 5)
                .fill(OvationPalette.chrome)
                .overlay(RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(OvationPalette.rule, lineWidth: 1))
        } else {
            RoundedRectangle(cornerRadius: 5).fill(OvationPalette.selection)
        }
    }
}

/// The disclosure triangle, drawn rather than typed.
private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
