// ovation#489, PRD 51p to 51t. A line being added on the invoice, as one value.
//
// ONE VALUE, AND AN OPTIONAL ONE ON THE SCREEN. No row, a row with no type yet,
// and a row with a type are three states, and they were two pieces of `@State`
// on the screen (a flag and an optional type) plus a third in the row (whether
// its list was open). Escape has to know about all three at once to decide
// whether it closes the list or the line, so they live together, and "no row"
// is the screen holding nil rather than a flag beside a value (L544).
//
// IT IS A VALUE RATHER THAN A VIEW'S STATE so that every rule Dan settled on
// 2026-09-29 is a case a test can produce. A view tree test cannot press a word
// and then see what a view's `@State` did with it (L442).
import Foundation
import SwiftData

struct LineBeingAdded: Equatable {

    /// The type chosen, or nil while it is still being chosen.
    private(set) var chosen: InvoiceScreenPresenter.ServiceChoice?
    var amount = ""
    var hours = ""
    var rate = ""
    /// Whether the list of types is showing.
    var listIsOpen = false

    init(listIsOpen: Bool = false) {
        self.listIsOpen = listIsOpen
    }

    init(chargedAs type: InvoiceScreenPresenter.ServiceChoice) {
        choose(type)
    }

    /// What an Escape did.
    enum AfterEscape: Equatable {
        case listClosed
        /// The line is gone, and the screen drops it.
        case lineCancelled
    }

    /// Chooses a type, or chooses again.
    ///
    /// A FIGURE GOES WITH THE OLD TYPE ONLY WHILE IT IS STILL THAT TYPE'S USUAL
    /// ONE (Dan, 2026-09-29, PRD 51r). A figure that came from the old type was never
    /// Dan's, and keeping it would price the new line at the wrong type's rate; one
    /// he typed himself is his, and changing the type is no reason to throw it away.
    mutating func choose(_ type: InvoiceScreenPresenter.ServiceChoice) {
        let isHourly = chosen?.isByTheHour == true
        if Self.isStill(isHourly ? nil : chosen?.usually, amount) {
            amount = type.isByTheHour ? "" : Self.prefill(for: type)
        }
        if Self.isStill(isHourly ? chosen?.usually : nil, rate) {
            rate = type.isByTheHour ? Self.prefill(for: type) : ""
        }
        chosen = type
        listIsOpen = false
    }

    /// COMPARED AS AMOUNTS, not as text, so retyping `150.00` as `150` is still the
    /// usual amount. With no usual amount, or no type yet, the usual is an empty field.
    private static func isStill(_ usual: Money?, _ typed: String) -> Bool {
        guard let usual else { return trimmed(typed).isEmpty }
        return Money.read(typed) == usual
    }

    private static func trimmed(_ typed: String) -> String {
        typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What Escape does: THE LIST FIRST, THEN THE LINE (Dan, 2026-09-29, PRD 51s), which is
    /// the order a person backs out of anything, the innermost thing first.
    mutating func escape() -> AfterEscape {
        guard listIsOpen else { return .lineCancelled }
        listIsOpen = false
        return .listClosed
    }

    /// The line to write, or nil where there is nothing writable yet.
    ///
    /// A FIGURE IT CANNOT READ WRITES NOTHING, rather than a line worth nothing
    /// that would be indistinguishable from a comped one (PRD 5.1b), and the row
    /// stays where it is.
    var written: (type: PersistentIdentifier, price: LinePrice)? {
        guard let chosen else { return nil }
        guard chosen.isByTheHour else {
            return Money.read(amount).map { (chosen.id, .amount($0)) }
        }
        guard let shot = readableHours, let charged = readableRate else { return nil }
        return (chosen.id, .hours(shot, rate: charged))
    }

    var workedOut: Money? {
        guard case .hours(let shot, let charged)? = written?.price else { return nil }
        return InvoiceCharges.Line.amount(billedHours: shot, unitAmount: charged)
    }

    private var readableHours: Hours? {
        Hundredths.read(hours).map(Hours.init(hundredths:)).flatMap { shot in
            LinePrice.refusal(ofHours: shot) == nil ? shot : nil
        }
    }

    private var readableRate: Money? {
        Money.read(rate).flatMap { $0 < .zero ? nil : $0 }
    }

    var waitsOnTheHours: Bool {
        guard chosen?.isByTheHour == true else { return false }
        return readableHours == nil || readableRate != nil
    }

    var holdsReview: String? {
        guard chosen?.isByTheHour == true else {
            let typed = Self.trimmed(amount)
            guard !typed.isEmpty else { return nil }
            return Money.read(amount) == nil
                ? "\"\(typed)\" is not an amount, so the review did not open." : nil
        }
        let typedHours = Self.trimmed(hours), typedRate = Self.trimmed(rate)
        guard !typedHours.isEmpty else {
            return typedRate.isEmpty || Self.isStill(chosen?.usually, rate)
                ? nil : "The line being added has no hours yet, so the review did not open."
        }
        guard readableHours != nil else {
            guard let read = Hundredths.read(hours) else {
                return "\"\(typedHours)\" is not a number of hours, so the review did not open."
            }
            guard read > 0 else { return "Hours have to be more than zero, so the review did not open." }
            return "\"\(typedHours)\" is more than \(PDFText.hoursSaid(ShootDuration.cap)) hours, "
                + "so the review did not open."
        }
        guard !typedRate.isEmpty else {
            return "The line being added has no rate yet, so the review did not open."
        }
        guard let read = Money.read(rate) else {
            return "\"\(typedRate)\" is not a rate, so the review did not open."
        }
        return read < .zero ? "A rate cannot be below zero, so the review did not open." : nil
    }

    /// Whether leaving the row's fields commits the line.
    ///
    /// NOT WHILE THE ROW'S OWN LIST IS OPEN. The list opens from this row, and a
    /// blur that committed there would write the line at the moment Dan was
    /// changing its type, which would make PRD 51r unreachable through PRD
    /// 51q. Leaving for anywhere else commits a readable line.
    var leavingTheFieldCommits: Bool { !listIsOpen }

    /// What the amount, or the rate of a type charged by the hour, starts at when a
    /// type is chosen.
    ///
    /// A TYPE WITH NO USUAL AMOUNT LEAVES IT EMPTY, never a zero: the design
    /// record says in terms that a type charging nothing and a type with no usual
    /// amount are different things, and one of them would prefill every line it
    /// is used on with 0.00 (PRD 5.1b).
    static func prefill(for type: InvoiceScreenPresenter.ServiceChoice) -> String {
        type.usually.map { type.isByTheHour ? PDFText.money($0) : PDFText.amount($0) } ?? ""
    }
}
