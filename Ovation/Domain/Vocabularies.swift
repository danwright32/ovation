// ovation#60. The closed lists the store holds, each one enumerable.
//
// A VOCABULARY THAT EXISTS IN CODE IS A PICKER AND NEVER A TEXT BOX (L611). A
// free text field for one of these offers every typo as an option and reports
// none of them, and the only symptom is a total that is one row short. Each list
// below is `CaseIterable`, so the screen that offers it, the export that maps it
// and the tests that check it all derive from this one place rather than keeping
// three copies in step by hand (L41).
//
// EACH ONE STORES AS AN EXPLICIT STRING. The raw values are written out rather
// than left to the compiler's default, because the default is the case name and
// renaming a case would then silently rewrite seven years of stored rows.
//
// COMPLETENESS IS ENFORCED BY THE COMPILER. Every property below switches over
// the whole list with no default branch, so adding a case fails the build rather
// than landing somewhere plausible (L113, PRD 5.2a, 5.19a).
//
// DELIBERATELY NOT HERE: the Schedule C map (`ScheduleCMap.swift`, ovation#62),
// the asset and duplicate flags (ovation#82), and the cleared step's own workflow
// (ovation#48). This file holds what each value IS, not what any one milestone
// does with it.
import Foundation

/// What an invoice is for. PRD 5.2a, added so print sales and licensing can be
/// totalled apart from Dan's time, and PRD 5.2c, because whether a printed
/// photograph is taxed like his time is the accountant's question and the answer
/// branches on this.
enum InvoiceKind: String, CaseIterable, Codable, Hashable, Sendable {
    case photography = "photography"
    case printSale = "print-sale"
    case licensing = "licensing"
    case other = "other"

    /// NOT A DEFAULT AND NOT AN ERROR. PRD 5.2b: a QuickBooks row carries no such
    /// field, and defaulting those rows to photography would assert a fact nobody
    /// ever recorded, in the direction that reads as complete. Every row filled,
    /// nothing to chase, the gap invisible (L192, L548). It is a real value, it is
    /// visible, and any figure computed per kind can say how much of the money it
    /// could not place.
    case notRecorded = "not-recorded"

    /// The kind an invoice drafted from a Downbeat booking takes without being
    /// asked, because that is the whole population where the answer is obvious.
    static let fromABooking = InvoiceKind.photography

    /// The kind an imported row takes. Separate from `fromABooking` so the two
    /// cannot be made equal by a later edit without a test going red.
    static let fromAnImport = InvoiceKind.notRecorded

    static let fromScratchBeforeItHasALine = InvoiceKind.notRecorded

    static func workedOut(from lines: [ChargedAs], forAShoot: Bool) -> InvoiceKind {
        if forAShoot || lines.contains(where: \.isPhotography) { return .photography }
        if lines.isEmpty { return .fromScratchBeforeItHasALine }
        if lines.contains(where: { $0.role == .printSale }) { return .printSale }
        if lines.contains(where: { $0.role == .licensing }) { return .licensing }
        return lines.allSatisfy { $0.role == .photographyExtra } ? .photography : .other
    }

    struct ChargedAs {
        let role: ServiceRole?
        let isByTheHour: Bool

        var isPhotography: Bool { role?.isByTheHour ?? isByTheHour }
    }

    /// Whether this kind says anything about what the money was for.
    var wasRecorded: Bool {
        switch self {
        case .photography, .printSale, .licensing, .other: return true
        case .notRecorded: return false
        }
    }

    /// How the kind appears in its own column in income.csv (PRD 5.25a).
    var exportLabel: String {
        switch self {
        case .photography: return "Photography"
        case .printSale: return "Print sale"
        case .licensing: return "Licensing"
        case .other: return "Other"
        case .notRecorded: return "Not recorded"
        }
    }
}

/// How money arrived. PRD 5.15.
enum PaymentMethod: String, CaseIterable, Codable, Hashable, Sendable {
    case check = "check"
    case zelle = "zelle"
    case venmo = "venmo"
    case payPal = "paypal"
    /// ovation#68. How money an import brought in arrived, which QuickBooks does
    /// not export: it records the account the money went to, never the method. The
    /// same rule as PRD 2b's kind, for the same reason (L192): naming a method
    /// would assert a fact nobody recorded. Never offered to Dan (`recordable`).
    case notRecorded = "not-recorded"

    /// The methods a person records a payment by, in the order the payment sheet
    /// offers them. DERIVED FROM `allCases`, as `TaxStatus.answers` is, so a new
    /// method cannot be left off the sheet by a second hand kept list (L41, L611).
    /// `notRecorded` is the absence of an answer, so a person never chooses it.
    static let recordable: [PaymentMethod] = allCases.filter { $0 != .notRecorded }

    /// Whether this method has a cleared step after it is recorded.
    ///
    /// ONLY A CHECK, and the reason it is a property of the METHOD rather than of
    /// the payment is PRD 5.15's other half: cleared belongs to the payment and
    /// never to an allocation, so one check clears once however many invoices it
    /// settled, and an invoice can never be cleared on its own.
    var gainsAClearedStep: Bool {
        switch self {
        case .check: return true
        case .zelle, .venmo, .payPal, .notRecorded: return false
        }
    }

    var exportLabel: String {
        switch self {
        case .check: return "Check"
        case .zelle: return "Zelle"
        case .venmo: return "Venmo"
        case .payPal: return "PayPal"
        case .notRecorded: return "Not recorded"
        }
    }

    /// The method named inside a sentence: "by check", while the names that are
    /// brands keep their capitals. One spelling, read by the invoice's payment line
    /// and by its history, so the two cannot word one payment differently (L118).
    var inASentence: String {
        switch self {
        case .check: return "check"
        case .notRecorded: return "a method not recorded"
        case .zelle, .venmo, .payPal: return exportLabel
        }
    }
}

/// What an expense was for. PRD 5.19, Dan's own list.
///
/// The Schedule C line each one maps to is in `ScheduleCMap.swift` (ovation#62),
/// and it is deliberately not in this file: the map has to be complete over this
/// enum, and putting it here would let one edit satisfy both halves. Adding a
/// case below therefore fails the BUILD until it is given a line, which was seen
/// to happen before it was relied on.
enum ExpenseCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case gear = "gear"
    case software = "software"
    case travel = "travel"
    case insurance = "insurance"
    case contractLabour = "contract-labour"
    case professionalFees = "professional-fees"
    case marketing = "marketing"
    case meals = "meals"

    var exportLabel: String {
        switch self {
        case .gear: return "Gear"
        case .software: return "Software"
        case .travel: return "Travel"
        case .insurance: return "Insurance"
        case .contractLabour: return "Contract labor"
        case .professionalFees: return "Professional fees"
        case .marketing: return "Marketing"
        case .meals: return "Meals"
        }
    }
}

/// Whether a client pays sales tax. PRD 5.
///
/// THREE ANSWERS, AND THE THIRD IS THE POINT. A missing status is NOT the same as
/// "not exempt", and the PRD says so: measured against the live export on
/// 2026-08-28, only 6 of 31 clients carry a status at all. Modelling this as a
/// boolean would silently assert that the other 25 are taxable, which is a fact
/// nobody recorded, and it would do it in the direction that reads as complete
/// (L163, L548). Ovation charges the tax and SAYS the status was never recorded,
/// and ovation#40's one pass roster screen is what clears them before the warning
/// starts meaning something. Downbeat answered all 25 on 2026-09-12, so the live
/// export of 2026-09-13 has none unanswered (ovation#298); the third case stays,
/// because a client can still arrive without a status.
enum TaxStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case exempt = "exempt"
    case notExempt = "not-exempt"
    case neverRecorded = "never-recorded"

    /// The two a person can actually record, in the order every surface offers
    /// them. ovation#457.
    ///
    /// DERIVED FROM `allCases` RATHER THAN LISTED, so a fourth status cannot be
    /// added and silently left unofferable by two screens that each hold their
    /// own copy of this list (L41, L611). `neverRecorded` is the ABSENCE of an
    /// answer, so it is the one thing a person may never choose: offering it
    /// would let the question be answered with itself.
    static let answers: [TaxStatus] = allCases.filter { $0 != .neverRecorded }

    /// Whether tax is charged. Never recorded is charged, because not charging on
    /// an unknown would under collect on a return.
    var isTaxed: Bool {
        switch self {
        case .exempt: return false
        case .notExempt, .neverRecorded: return true
        }
    }

    var exportLabel: String {
        switch self {
        case .exempt: return "Exempt"
        case .notExempt: return "Not exempt"
        case .neverRecorded: return "Never recorded"
        }
    }
}

/// Where an invoice stands on money. PRD 5.14.
///
/// Three answers, and every one of them is DERIVED from what is allocated to the
/// invoice rather than stored on it, so nothing can be marked paid out of money
/// nobody sent. A zero invoice is `paid` the moment it exists, which is correct:
/// PRD 5.1b makes a zero total legitimate, and nothing is outstanding on it.
enum InvoicePaymentState: String, CaseIterable, Codable, Hashable, Sendable {
    case unpaid = "unpaid"
    case partlyPaid = "partly-paid"
    case paid = "paid"

    var exportLabel: String {
        switch self {
        case .unpaid: return "Unpaid"
        case .partlyPaid: return "Partly paid"
        case .paid: return "Paid"
        }
    }

    /// THE ONE RULE FOR WHERE AN INVOICE STANDS, from what was paid and what it comes
    /// to, which also says whether that is a price yet. An invoice reads it for
    /// itself, and the tax export reads it for what a correction would charge, so the
    /// two cannot come to disagree. Money on an invoice with no price is never all
    /// of it.
    static func standing(paid: Money, total: InvoiceAmount) -> InvoicePaymentState {
        switch total {
        case .notPricedYet:
            return paid <= .zero ? .unpaid : .partlyPaid
        case .priced(let total):
            if paid <= .zero && total > .zero { return .unpaid }
            if paid >= total { return .paid }
            return .partlyPaid
        }
    }
}

/// What is wrong with a client's contact details. ovation#40, PRD 38 and 38a.
///
/// FOUR KINDS WERE PROPOSED AND TWO SURVIVED THE MEASUREMENT, then a third was
/// removed when Dan read it.
///
/// "Nothing recorded" does not exist: every one of the 31 real clients has a main
/// address, and the empty value the roster pass was built around is an empty
/// OVERRIDE, which is the ordinary case.
///
/// "Shared with another client" is a question rather than a fault: it warns where
/// the client is and can be dismissed as correct (PRD 38c).
///
/// "Two addresses in one field" is a VALUE. Dan, 2026-09-07: "there's nothing
/// stopping me from invoicing 2 emails at the same company at the same time for
/// the same event." Measured: 1 of the 31 does exactly that, on purpose.
///
/// So one kind is left, and under the corrected rule it applies to 1 client of
/// the 31 rather than the four or five ovation#40 described.
enum ClientContactProblem: String, CaseIterable, Codable, Hashable, Sendable {
    /// Nothing anywhere. Measured as zero of 31 today, and kept because a client
    /// created by hand in Ovation can reach it.
    case noAddressAtAll = "no-address-at-all"
    /// Something that is not an address, or a list where any part is not one.
    /// Measured: 1 of 31.
    case addressIsNotAnAddress = "address-is-not-an-address"

    var sentence: String {
        switch self {
        case .noAddressAtAll: return "No address at all"
        case .addressIsNotAnAddress: return "Not an address"
        }
    }
}
