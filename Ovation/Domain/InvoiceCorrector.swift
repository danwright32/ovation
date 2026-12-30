// Opening, changing and discarding the correction to a sent invoice (ovation#46).
import Foundation
import SwiftData

/// Why a correction was not opened, changed, discarded or sent.
enum CorrectionRefusal: Error, Equatable {
    case noSuchInvoice
    /// The invoice was never sent, so it is a draft and is changed as it is.
    case neverSent
    /// Ovation has not settled whether the invoice itself went out.
    case sendIsUnsettled
    /// The invoice was cancelled or deleted, carrying the day it happened.
    case invoiceIsClosed(on: String)
    case noCorrectionWaiting
    /// The correction's own send was begun, so the client may hold it.
    case sendMayHaveGone
    /// The invoice is dated in a tax year before this one, and the correction
    /// changes its row in that year's income.
    case changesAnEarlierTaxYear(year: Int)
    /// The invoice is dated in a tax year before this one, and the correction
    /// changes nothing in that year's row but the date it is listed under.
    case redatesAnEarlierTaxYear(year: Int)
    /// The correction dates the invoice in a tax year before this one, which would
    /// add its income to that year.
    case movesIntoAnEarlierTaxYear(year: Int)

    /// Why this invoice takes no correction, or nil when it takes one.
    ///
    /// ONLY WHAT THE CLIENT HOLDS IS CORRECTED. A draft is changed as it is, an
    /// invoice whose own send is unsettled may not be in anybody's hands, and a
    /// closed one is no longer owed.
    static func refusingToOpen(_ invoice: Invoice) -> CorrectionRefusal? {
        if let closure = invoice.closure {
            return .invoiceIsClosed(on: closure.closedOn.dayKey)
        }
        switch invoice.sentStatus {
        case .sent: return nil
        case .attempting, .couldNotDetermine: return .sendIsUnsettled
        case .notSent: return .neverSent
        }
    }

    /// Why a correction charging this is not sent, or nil when it may be.
    ///
    /// THE TAX EXPORT'S OWN ROW IS WHAT IS COMPARED, every column of it, so a
    /// correction is refused exactly when a reported year's export would read
    /// differently, and a change the export never shows (wording, the due date)
    /// is not.
    ///
    /// THE STAMPED DAY DECIDES THE YEAR, never the instant, as cancelling decides
    /// it. Both days are asked: the one the client was told puts the invoice in
    /// the year it was reported in, and the corrected one says which year the
    /// income would move to.
    static func refusingToSend(_ invoice: Invoice, charging charges: InvoiceCharges,
                               now: Date) -> CorrectionRefusal? {
        let told = invoice.charges
        guard TaxExport.incomeRow(invoice, charging: told)
                != TaxExport.incomeRow(invoice, charging: charges) else { return nil }
        let thisYear = BusinessCalendar.year(for: now)
        func year(_ day: BusinessDate?) -> Int? {
            day.flatMap { BusinessCalendar.year(forDayKey: $0.dayKey) }
        }
        if let reported = year(told.invoiceDate), reported < thisYear {
            // A CHANGE OF DATE ALONE IS SAID AS ONE. Put back on the day the client
            // was told, the corrected row either matches the reported one, so only
            // its date moved, or still differs, so its income did.
            var onTheDayTold = charges
            onTheDayTold.invoiceDate = told.invoiceDate
            let onlyTheDateMoved = TaxExport.incomeRow(invoice, charging: onTheDayTold)
                == TaxExport.incomeRow(invoice, charging: told)
            return onlyTheDateMoved ? .redatesAnEarlierTaxYear(year: reported)
                                    : .changesAnEarlierTaxYear(year: reported)
        }
        if let moved = year(charges.invoiceDate), moved < thisYear {
            return .movesIntoAnEarlierTaxYear(year: moved)
        }
        return nil
    }

    var sentence: String {
        switch self {
        case .noSuchInvoice:
            return "That invoice is no longer in the store, so there was nothing to correct. "
                + "It may have been removed by another window since this one read it."
        case .neverSent:
            return "This invoice has not been sent, so there is nothing to correct: change it as "
                + "it is. Nothing has been changed."
        case .sendIsUnsettled:
            return "Ovation has not settled whether this invoice went out, so it is not corrected "
                + "until that is answered. Nothing has been changed."
        case .invoiceIsClosed(let day):
            return "This invoice was closed on \(day), so it is not corrected. Nothing has been changed."
        case .noCorrectionWaiting:
            return "No correction to this invoice is waiting, so nothing was changed."
        case .sendMayHaveGone:
            return "This correction may have gone out, so it is not changed or discarded until "
                + "Ovation knows whether it did. Nothing has been changed."
        case .changesAnEarlierTaxYear(let year):
            return "This invoice belongs to the \(year) tax year, and that year's income has "
                + "already been reported. This correction changes its income, so it cannot be "
                + "sent. A change to the wording or the due date can be."
        case .redatesAnEarlierTaxYear(let year):
            return "This invoice belongs to the \(year) tax year, and that year's income has "
                + "already been reported. This correction changes the date it is listed under, "
                + "so it cannot be sent. A change to the wording or the due date can be."
        case .movesIntoAnEarlierTaxYear(let year):
            return "This correction dates the invoice in the \(year) tax year, and that year's "
                + "income has already been reported. It would add to that income, so it cannot "
                + "be sent. A change to the wording or the due date can be."
        }
    }
}

/// One thing the invoice screen asks of a correction. Shoots and lines are named
/// by the id `InvoiceCharges` carries for them, which for a row copied from the
/// invoice is the invoice's own row's.
enum CorrectionChange: Equatable, Sendable {
    /// Edit and resend: opens the correction, or finds the one waiting.
    case open
    case startTime(shoot: UUID, ClockTime)
    case endTime(shoot: UUID, ClockTime)
    /// The shoot moved to another day, the invoice's dates with it.
    case shootDay(shoot: UUID, BusinessDate)
    case dueDate(BusinessDate)
    /// One line more, charged as this service type.
    case addLine(type: PersistentIdentifier, price: LinePrice)
    /// A line charged at another amount, and as another service type where one
    /// is given.
    case line(UUID, type: PersistentIdentifier?, amount: Money)
    /// A line charged by its own hours, charged for these hours at this rate, and
    /// as another service type where one is given (ovation#995).
    case hourlyLine(UUID, type: PersistentIdentifier?, hours: Hours, rate: Money)
    case removeLine(UUID)
    /// A shoot that did not happen, taken off with every line it prices
    /// (ovation#992).
    case removeShoot(UUID)
    case discard

    /// The service type the change charges a line as, where it names one.
    var chargedAs: PersistentIdentifier? {
        switch self {
        case .addLine(let type, _): return type
        case .line(_, let type, _), .hourlyLine(_, let type, _, _): return type
        case .open, .startTime, .endTime, .shootDay, .dueDate, .removeLine, .removeShoot, .discard: return nil
        }
    }
}

extension InvoiceCharges {

    /// These charges after one change the invoice screen asks for, each by the rule
    /// kept for it, so a correction and a draft are changed by the same rules.
    /// `type` is the service type `change.chargedAs` names, read in the writer's own
    /// context. Opening and discarding change no charges and are refused.
    func applying(_ change: CorrectionChange, chargedAs type: ServiceType?) throws -> InvoiceCharges {
        switch change {
        case .startTime(let shoot, let time):
            return try settingStart(time, ofShoot: shoot)
        case .endTime(let shoot, let time):
            return try settingEnd(time, ofShoot: shoot)
        case .shootDay(let shoot, let moved):
            return try movingShoot(shoot, to: moved)
        case .dueDate(let due):
            return try dueOn(due)
        case .addLine(_, let price):
            guard let type else { throw InvoiceLineRefusal.noSuchServiceType }
            try price.refuseUnlessItFits(type.role)
            switch price {
            case .amount(let amount):
                return try addingLine(UUID(), summary: type.name, unitAmount: amount, serviceTypeID: type.id)
            case .hours(let hours, let rate):
                return try addingLine(UUID(), summary: type.name, hours: hours, unitAmount: rate,
                                      serviceTypeID: type.id)
            }
        case .line(let line, _, let amount):
            guard let was = lines.first(where: { $0.id == line }) else { throw InvoiceChargesRefusal.noSuchLine }
            if let refusal = type.flatMap(was.refusal(chargedAs:)) { throw refusal }
            return try chargingLine(line, as: type?.name ?? was.summary,
                                    serviceTypeID: type?.id ?? was.serviceTypeID, unitAmount: amount)
        case .hourlyLine(let line, _, let hours, let rate):
            guard let was = lines.first(where: { $0.id == line }) else { throw InvoiceChargesRefusal.noSuchLine }
            let summary = type?.name ?? was.summary
            if let refusal = type.flatMap(was.refusal(chargedAs:)) { throw refusal }
            if let own = was.hours, was.shootID == nil, hours != own, let refusal = LinePrice.refusal(ofHours: hours) {
                throw refusal
            }
            if rate != was.unitAmount, rate < .zero { throw InvoiceChargesRefusal.rateBelowZero }
            return try chargingLine(line, as: summary, serviceTypeID: type?.id ?? was.serviceTypeID,
                                    unitAmount: rate)
                .editingLine(line, summary: summary, hours: hours, unitAmount: rate)
        case .removeLine(let line):
            return try removingLine(line)
        case .removeShoot(let shoot):
            return try removingShoot(shoot)
        case .open, .discard:
            throw InvoiceChargesRefusal.notWrittenHere
        }
    }
}

extension ServiceType {

    /// The service type a line is to be charged as, refused by `InvoiceLineWriter`'s
    /// own names where it is gone or retired, since a retired type names work no
    /// longer offered.
    static func chargeable(_ typeID: PersistentIdentifier, in context: ModelContext) throws -> ServiceType {
        guard let type = try context.fetch(FetchDescriptor<ServiceType>())
            .first(where: { $0.persistentModelID == typeID })
        else { throw InvoiceLineRefusal.noSuchServiceType }
        guard type.retiredOn == nil else { throw InvoiceLineRefusal.serviceTypeIsRetired }
        return type
    }
}

/// The one writer of a correction: it opens one, changes what it charges and
/// discards it. It never writes the invoice's own charges, so every figure that
/// counts goes on reading what the client was sent.
@ModelActor
actor InvoiceCorrector {

    /// Opens the correction to a sent invoice, holding what the invoice charges
    /// under the tax status it first went out with, and answers with it. An
    /// invoice already being corrected answers with the correction it has.
    ///
    /// THE CHECK AND THE INSERT ARE ONE GATED SECTION. Two presses, or two
    /// windows, each read "no correction yet" from their own context, so the gate
    /// is taken before the fetch and the second caller reads the first one's row.
    @discardableResult
    func open(_ invoiceID: PersistentIdentifier, on day: BusinessDate) async throws -> PersistentIdentifier {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        return try modelContainer.saveUndoingOnFailure { context in
            let invoice = try fetchInvoice(invoiceID, in: context)
            if let waiting = invoice.correction {
                let found = waiting.persistentModelID
                return { found }
            }
            if let refusal = CorrectionRefusal.refusingToOpen(invoice) { throw refusal }

            let charges = invoice.charges
            let correction = InvoiceCorrection(openedOn: day, chargedUnder: charges.taxStatus)
            context.insert(correction)
            try correction.holdAsSent(charges, in: context)
            invoice.correction = correction
            return { correction.persistentModelID }
        }
    }

    /// Changes what the waiting correction charges, by one of the changes
    /// `InvoiceCharges` offers. A change that is refused writes nothing.
    ///
    /// THE CHANGE IS APPLIED TO WHAT THE STORE HOLDS NOW, inside the gate, never
    /// to what a screen last read, so two changes made at once both land.
    func change(_ invoiceID: PersistentIdentifier,
                _ change: @Sendable (InvoiceCharges) throws -> InvoiceCharges) async throws {
        try await self.change(invoiceID, chargingAs: nil) { charges, _ in try change(charges) }
    }

    /// The same, with the service type a line is to be charged as read in the
    /// write's own context, so a type retired since the press is refused.
    private func change(_ invoiceID: PersistentIdentifier, chargingAs typeID: PersistentIdentifier?,
                        _ change: (InvoiceCharges, ServiceType?) throws -> InvoiceCharges)
    async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try modelContainer.saveUndoingOnFailure { context in
            let type = try typeID.map { try ServiceType.chargeable($0, in: context) }
            let invoice = try fetchInvoice(invoiceID, in: context)
            guard let correction = invoice.correction else { throw CorrectionRefusal.noCorrectionWaiting }
            guard !correction.sendMayHaveGone else { throw CorrectionRefusal.sendMayHaveGone }
            let was = correction.charges
            let roles = Dictionary(try context.fetch(FetchDescriptor<ServiceType>()).map { ($0.id, $0.role) },
                                   uniquingKeysWith: { first, _ in first })
            try correction.hold(try change(was, type).withTheKindWorkedOut(since: was, roles: roles), in: context)
            return {}
        }
    }

    /// Discards the waiting correction and every row it holds. The invoice is
    /// left exactly as the client has it. Discarding one already gone is a
    /// success, since a second press arrives after the first one's delete.
    ///
    /// A CORRECTION WHOSE SEND WAS BEGUN IS KEPT. The client may hold it, and
    /// discarding it would leave them with numbers Ovation no longer has.
    func discard(_ invoiceID: PersistentIdentifier) async throws {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        try modelContainer.saveUndoingOnFailure { context in
            let invoice = try fetchInvoice(invoiceID, in: context)
            guard let correction = invoice.correction else { return {} }
            guard !correction.sendMayHaveGone else { throw CorrectionRefusal.sendMayHaveGone }
            invoice.correction = nil
            context.delete(correction)
            return {}
        }
    }

    /// Makes one change the invoice screen asks for, each by the rule
    /// `InvoiceCharges` keeps for it, so a correction and a draft are changed by the
    /// same rules.
    ///
    /// - Parameter day: the day Edit and resend was pressed, which only opening
    ///   records.
    func make(_ change: CorrectionChange, on invoiceID: PersistentIdentifier,
              day: BusinessDate) async throws {
        switch change {
        case .open:
            try await open(invoiceID, on: day)
        case .discard:
            try await discard(invoiceID)
        case .startTime, .endTime, .shootDay, .dueDate, .addLine, .line, .hourlyLine, .removeLine,
             .removeShoot:
            try await self.change(invoiceID, chargingAs: change.chargedAs) { charges, type in
                try charges.applying(change, chargedAs: type)
            }
        }
    }

    // FETCHED AND MATCHED, NEVER SUBSCRIPTED: the invoice may have been removed
    // since the screen read it, and a subscript on a missing row traps.
    private func fetchInvoice(_ invoiceID: PersistentIdentifier, in context: ModelContext) throws -> Invoice {
        guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
            .first(where: { $0.persistentModelID == invoiceID }) else {
            throw CorrectionRefusal.noSuchInvoice
        }
        return invoice
    }
}
