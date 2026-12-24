import Foundation
import SwiftData

protocol ChargedShootRow: AnyObject {
    var id: UUID { get }
    var name: String { get set }
    var when: ShootWhen? { get set }
    var venue: String? { get set }
    var bookingKey: String? { get set }
    var shotFrom: ClockTime? { get set }
    var shotUntil: ClockTime? { get set }
    var sortIndex: Int { get set }
}

protocol ChargedLineRow: AnyObject {
    var id: UUID { get }
    var summary: String { get set }
    var hours: Hours? { get set }
    var unitAmount: Money { get set }
    var serviceTypeID: UUID? { get set }
    var shootID: UUID? { get set }
    var sortIndex: Int { get set }
}

extension ChargedShootRow {
    var charged: InvoiceCharges.Shoot {
        InvoiceCharges.Shoot(id: id, name: name, when: when, venue: venue, bookingKey: bookingKey,
                             shotFrom: shotFrom, shotUntil: shotUntil)
    }

    func take(_ shoot: InvoiceCharges.Shoot, at position: Int) {
        name = shoot.name
        when = shoot.when
        venue = shoot.venue
        bookingKey = shoot.bookingKey
        shotFrom = shoot.shotFrom
        shotUntil = shoot.shotUntil
        sortIndex = position
    }
}

extension ChargedLineRow {
    var charged: InvoiceCharges.Line {
        InvoiceCharges.Line(id: id, summary: summary, hours: hours, unitAmount: unitAmount,
                            serviceTypeID: serviceTypeID, shootID: shootID)
    }

    func take(_ line: InvoiceCharges.Line, at position: Int) {
        summary = line.summary
        hours = line.hours
        unitAmount = line.unitAmount
        serviceTypeID = line.serviceTypeID
        shootID = line.shootID
        sortIndex = position
    }
}

extension CorrectionShoot: ChargedShootRow {}
extension CorrectionLine: ChargedLineRow {}
extension SendChargesShoot: ChargedShootRow {}
extension SendChargesLine: ChargedLineRow {}

extension OvationSchemaV21 {
    @Model
    final class SendCharges {
        var id: UUID = UUID()
        var startedAt: Date = Date.distantPast
        var clientID: UUID?
        var kind: InvoiceKind = InvoiceKind.photography
        var invoiceDate: BusinessDate?
        var dueDate: BusinessDate?
        var hourlyRate: Money = Money.zero
        var taxRate: TaxRate = TaxRate.newYorkCity
        var taxStatus: TaxStatus?
        var discount: Discount?
        var referralCredit: ReferralCredit?
        var figures: SentFigures?
        var invoice: Invoice?
        var answer: UnsentAnswer?

        @Relationship(deleteRule: .cascade, inverse: \SendChargesShoot.send)
        var shoots: [SendChargesShoot] = []

        @Relationship(deleteRule: .cascade, inverse: \SendChargesLine.send)
        var lines: [SendChargesLine] = []

        init(startedAt: Date, clientID: UUID?, charging charges: InvoiceCharges, figures: SentFigures) {
            self.startedAt = startedAt
            self.clientID = clientID
            self.figures = figures
            kind = charges.kind
            invoiceDate = charges.invoiceDate
            dueDate = charges.dueDate
            hourlyRate = charges.hourlyRate
            taxRate = charges.taxRate
            taxStatus = charges.taxStatus
            discount = charges.discount
            referralCredit = charges.referralCredit
            shoots = charges.shoots.enumerated().map { position, shoot in
                let row = SendChargesShoot(id: shoot.id)
                row.take(shoot, at: position)
                return row
            }
            lines = charges.lines.enumerated().map { position, line in
                let row = SendChargesLine(id: line.id)
                row.take(line, at: position)
                return row
            }
        }

        var charges: InvoiceCharges {
            InvoiceCharges(
                kind: kind, invoiceDate: invoiceDate, dueDate: dueDate, hourlyRate: hourlyRate,
                taxRate: taxRate, taxStatus: taxStatus, discount: discount, referralCredit: referralCredit,
                shoots: shoots.sorted { $0.sortIndex < $1.sortIndex }.map(\.charged),
                lines: lines.sorted { $0.sortIndex < $1.sortIndex }.map(\.charged))
        }
    }

    @Model
    final class SendChargesShoot {
        var id: UUID = UUID()
        var name: String = ""
        var when: ShootWhen?
        var venue: String?
        var bookingKey: String?
        var shotFrom: ClockTime?
        var shotUntil: ClockTime?
        var sortIndex: Int = 0
        var send: SendCharges?

        init(id: UUID) {
            self.id = id
        }
    }

    @Model
    final class SendChargesLine {
        var id: UUID = UUID()
        var summary: String = ""
        var hours: Hours?
        var unitAmount: Money = Money.zero
        var serviceTypeID: UUID?
        var shootID: UUID?
        var sortIndex: Int = 0
        var send: SendCharges?

        init(id: UUID) {
            self.id = id
        }
    }
}

typealias SendCharges = OvationSchemaV21.SendCharges
typealias SendChargesShoot = OvationSchemaV21.SendChargesShoot
typealias SendChargesLine = OvationSchemaV21.SendChargesLine
