import Foundation
import SwiftData
#if HOSTED_TESTS
@testable import Ovation
#endif

private let noDayIsRead = BusinessDate.stamping(Date(timeIntervalSince1970: 0))

struct TheDiskIsFull: LocalizedError {
    var errorDescription: String? { "the disk is full" }
}

extension FoundNotRecorded {
    var sentence: String { sentence(because: TheDiskIsFull(), readOn: .stamping(foundAt)) }
}

@MainActor
extension SentMatchPasses {
    static var allPassed: SentMatchPasses { SentMatchPasses(read: { _ in true }) }
    static var nonePassed: SentMatchPasses { SentMatchPasses(read: { _ in false }) }
}

extension InvoiceScreenPresenter {
    convenience init(invoice: Invoice, footer: InvoiceFooter, launch: LaunchCutoff, today: BusinessDate,
                     serviceTypes: [ServiceType]? = [], clients: [Client]? = [], documentsRoot: URL?,
                     keptPDFs: InvoiceHistory.KeptPDFVerdicts? = nil) {
        self.init(invoice: invoice, footer: footer, launch: launch, today: today, serviceTypes: serviceTypes,
                  clients: clients, documentsRoot: documentsRoot, keptPDFs: keptPDFs,
                  firstSendFacts: FirstSendFacts(numbersShared: [], firstSendsAreLookedFor: false))
    }
}

extension InvoiceListSource {
    convenience init(read: @escaping Read, problems: ProblemsStore, now: @escaping () -> Date) {
        self.init(read: read, problems: problems, sendsUnderWay: SendsUnderWay(), sentMatch: .nonePassed, now: now)
    }

    convenience init(over container: ModelContainer, problems: ProblemsStore, now: @escaping () -> Date,
                     sendingAddress: @escaping () -> String? = { nil }) {
        self.init(over: container, problems: problems, sendsUnderWay: SendsUnderWay(), sentMatch: .nonePassed, now: now,
                  sendingAddress: sendingAddress)
    }
}

extension InvoiceLineWriter {
    func addLine(ofType typeID: PersistentIdentifier, amount: Money, to invoiceID: PersistentIdentifier,
                 on day: BusinessDate) async throws {
        try await addLine(ofType: typeID, price: .amount(amount), to: invoiceID, on: day)
    }

    func addLine(ofType typeID: PersistentIdentifier, price: LinePrice, to invoiceID: PersistentIdentifier,
                 on day: BusinessDate) async throws {
        try await addLine(ofType: typeID, price: price, to: invoiceID, on: day, foundNotRecorded: { _, _ in nil })
    }

    func editLine(_ lineID: PersistentIdentifier, summary: String, hours: Hours?, unitAmount: Money,
                  on day: BusinessDate) async throws {
        try await editLine(lineID, summary: summary, hours: hours, unitAmount: unitAmount, on: day,
                           foundNotRecorded: { _, _ in nil })
    }

    func removeLine(_ lineID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await removeLine(lineID, on: day, foundNotRecorded: { _, _ in nil })
    }
}

extension ShootTimesWriter {
    func setStart(_ time: ClockTime?, on shootID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await setStart(time, on: shootID, on: day, foundNotRecorded: { _, _ in nil })
    }

    func setEnd(_ time: ClockTime?, on shootID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await setEnd(time, on: shootID, on: day, foundNotRecorded: { _, _ in nil })
    }

    func moveShoot(_ shootID: PersistentIdentifier, to day: BusinessDate, on today: BusinessDate) async throws {
        try await moveShoot(shootID, to: day, on: today, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceDueDateWriter {
    func setDueDate(_ due: BusinessDate, on invoiceID: PersistentIdentifier) async throws {
        try await setDueDate(due, on: invoiceID, on: noDayIsRead, foundNotRecorded: { _, _ in nil })
    }
}

extension FromScratchDrafter {
    func apply(_ change: FromScratchChange, to invoiceID: PersistentIdentifier) async throws {
        try await apply(change, to: invoiceID, on: noDayIsRead, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceCloser {
    func cancel(_ invoiceID: PersistentIdentifier, reason: String, money: CancelledInvoiceMoney? = nil,
                on day: BusinessDate, now: Date) async throws {
        try await cancel(invoiceID, reason: reason, money: money, on: day, now: now, foundNotRecorded: { _, _ in nil })
    }

    func cancelAndRedraft(_ invoiceID: PersistentIdentifier, reason: String, on day: BusinessDate,
                          now: Date) async throws -> PersistentIdentifier {
        try await cancelAndRedraft(invoiceID, reason: reason, on: day, now: now, foundNotRecorded: { _, _ in nil })
    }

    func delete(_ invoiceID: PersistentIdentifier, reason: String, money: CancelledInvoiceMoney?,
                on day: BusinessDate) async throws {
        try await delete(invoiceID, reason: reason, money: money, on: day, foundNotRecorded: { _, _ in nil })
    }
}

extension CancelInvoice {
    static func run(_ choice: Choice, on invoice: PersistentIdentifier, container: ModelContainer,
                    now: Date) async -> Outcome {
        await run(choice, on: invoice, container: container, now: now, foundNotRecorded: { _, _ in nil })
    }
}

extension SendSettler {
    func markNotSent(_ invoiceID: PersistentIdentifier) async throws {
        try await markNotSent(invoiceID, on: noDayIsRead, foundNotRecorded: { _, _ in nil })
    }
}

extension CorrectionSender {
    func itDidNotGoOut(_ invoiceID: PersistentIdentifier) async throws {
        try await itDidNotGoOut(invoiceID, on: noDayIsRead, foundNotRecorded: { _, _ in nil })
    }
}

extension DraftChargesWriter {
    static func run(_ change: DraftChange, on invoice: PersistentIdentifier, container: ModelContainer,
                    now: Date) async -> String? {
        await run(change, on: invoice, container: container, now: now, foundNotRecorded: { _, _ in nil })
    }

    func make(_ change: DraftChange, on invoiceID: PersistentIdentifier, day: BusinessDate) async throws {
        try await make(change, on: invoiceID, day: day, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceDiscountWriter {
    func setDiscount(_ discount: Discount?, on invoiceID: PersistentIdentifier) async throws {
        try await setDiscount(discount, on: invoiceID, on: noDayIsRead, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceReferralCreditWriter {
    func applyReferralCredit(on invoiceID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await applyReferralCredit(on: invoiceID, on: day, foundNotRecorded: { _, _ in nil })
    }

    func removeReferralCredit(on invoiceID: PersistentIdentifier, on day: BusinessDate) async throws {
        try await removeReferralCredit(on: invoiceID, on: day, foundNotRecorded: { _, _ in nil })
    }
}

extension InvoiceEditCommand.Open {
    init(_ invoice: Invoice) { self.init(invoice, gmailShowsItWent: nil, readOn: noDayIsRead) }
}

extension CancellationRefusal {
    static func refusing(_ invoice: Invoice, now: Date) -> CancellationRefusal? {
        refusing(invoice, now: now, gmailShowsItWent: nil)
    }
}

extension Invoice {
    var whyItIsNotADraftToDelete: DraftDeletionRefusal? {
        whyItIsNotADraftToDelete(gmailShowsItWent: nil, readOn: noDayIsRead)
    }
}
