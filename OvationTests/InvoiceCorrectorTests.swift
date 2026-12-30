import Foundation
import SwiftData
import Testing

/// ovation#951. Edit and resend opens one correction to a sent invoice, holding what
/// the invoice charged with the tax status of its first send; a second press finds
/// the same one; and it is changed and discarded without the invoice moving.
@MainActor
struct InvoiceCorrectorTests {

    // MARK: opening

    @Test("a correction opens holding what the invoice charges, under the tax status it first went out with")
    func itOpensWithTheInvoicesCharges() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        // The client's status is corrected after the send, which a draft would follow.
        invoice.client?.taxStatus = .exempt
        try world.save()

        let id = try await world.corrector().open(invoice.persistentModelID, on: World.today)

        let read = try world.reread(invoice)
        let correction = try #require(read.correction, "nothing was opened")
        #expect(correction.persistentModelID == id)
        #expect(correction.charges == read.charges)
        #expect(correction.taxStatus == .notExempt, "it keeps the status the invoice was sent with, not the client's now")
        #expect(correction.charges.pricing.total == read.total)
        #expect(correction.charges.pricing.tax.price.map { $0 > .zero } == true)
        #expect(correction.openedOn == World.today)
        #expect(correction.sentStatus == .notSent)
    }

    /// An import writes the due date its file gives, which nothing holds to the
    /// invoice date, and what was sent is copied as it was sent: the rule for a due
    /// date is a rule for a change.
    @Test("a sent invoice due before its own date opens for correction as it was sent, and its due date can then be put right")
    func anInvoiceDueBeforeItsDateStillOpens() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        invoice.dueDate = BusinessCalendar.day(forKey: "2026-05-01")
        try world.save()

        try await world.corrector().open(invoice.persistentModelID, on: World.today)

        let opened = try world.reread(invoice)
        #expect(try #require(opened.correction, "nothing was opened").charges == opened.charges)

        await #expect(throws: InvoiceDueDateRefusal.beforeTheInvoiceDate) {
            try await world.corrector().change(invoice.persistentModelID) { charges in
                var changed = charges
                changed.hourlyRate = Money(dollars: 300)
                return changed
            }
        }
        let due = try #require(BusinessCalendar.day(forKey: "2026-06-03"))
        try await world.corrector().change(invoice.persistentModelID) { try $0.dueOn(due) }
        #expect(try #require(try world.reread(invoice).correction).charges.dueDate == due)
    }

    @Test("a sent invoice with a line naming a shoot it does not hold opens for correction as it was sent")
    func aLineNamingAShootElsewhereStillOpens() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        let elsewhere = Shoot(name: "Another evening", when: nil, venue: nil)
        world.context.insert(elsewhere)
        invoice.add(LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                    describedAs: "Another evening", for: elsewhere))
        try world.save()
        #expect(invoice.charges.lines.contains { $0.shootID == elsewhere.id },
                "the invoice does not carry the line this case is about")

        try await world.corrector().open(invoice.persistentModelID, on: World.today)

        let opened = try world.reread(invoice)
        #expect(try #require(opened.correction, "nothing was opened").charges == opened.charges)
    }

    @Test("a second press opens the same correction, with the changes made to it")
    func asecondPressFindsTheFirst() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let first = try await world.corrector().open(invoice.persistentModelID, on: World.today)
        let line = try #require(try world.reread(invoice).charges.lines.last)
        try await world.corrector().change(invoice.persistentModelID) {
            try $0.editingLine(line.id, summary: "Gallery prints, framed", hours: nil, unitAmount: Money(dollars: 80))
        }

        let second = try await world.corrector().open(invoice.persistentModelID, on: World.today)

        #expect(second == first)
        #expect(try world.count(InvoiceCorrection.self) == 1)
        let held = try #require(try world.reread(invoice).correction)
        #expect(held.charges.lines.last?.summary == "Gallery prints, framed", "the second press replaced the first's edits")
    }

    @Test("two presses at once open one correction")
    func twoPressesAtOnceOpenOne() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let id = invoice.persistentModelID
        let left = world.corrector()
        let right = world.corrector()

        async let first = left.open(id, on: World.today)
        async let second = right.open(id, on: World.today)
        let opened = try await [first, second]

        #expect(opened[0] == opened[1])
        #expect(try world.count(InvoiceCorrection.self) == 1)
        #expect(try world.count(CorrectionLine.self) == 3, "a second copy of the lines was written")
    }

    @Test("only a sent invoice that is still open is corrected", arguments: [
        "a draft", "an unsettled send", "a cancelled invoice",
    ])
    func whatIsNotCorrected(which: String) async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        let expected: CorrectionRefusal
        switch which {
        case "a draft":
            invoice.recordSendState(.notSent)
            expected = .neverSent
        case "an unsettled send":
            invoice.recordSendState(.couldNotDetermine(checkedAt: World.now))
            expected = .sendIsUnsettled
        default:
            invoice.closure = .cancelled(on: World.today, reason: "called off")
            expected = .invoiceIsClosed(on: World.today.dayKey)
        }
        try world.save()

        await #expect(throws: expected) {
            try await world.corrector().open(invoice.persistentModelID, on: World.today)
        }
        #expect(try world.count(InvoiceCorrection.self) == 0)
        #expect(expected.sentence.hasSuffix("Nothing has been changed."))
    }

    @Test("an invoice gone from the store is refused by name")
    func amissingInvoiceIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let id = invoice.persistentModelID
        world.context.delete(invoice)
        try world.save()

        await #expect(throws: CorrectionRefusal.noSuchInvoice) {
            try await world.corrector().open(id, on: World.today)
        }
    }

    // MARK: changing

    @Test("a change lands on the correction and leaves the invoice as the client has it")
    func achangeLeavesTheInvoiceAlone() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let before = try world.reread(invoice).charges
        try await world.corrector().open(invoice.persistentModelID, on: World.today)
        let line = try #require(before.lines.last)

        try await world.corrector().change(invoice.persistentModelID) {
            try $0.editingLine(line.id, summary: line.summary, hours: nil, unitAmount: Money(dollars: 160))
        }

        let read = try world.reread(invoice)
        #expect(read.charges == before, "the sent invoice moved")
        let held = try #require(read.correction).charges
        #expect(held.pricing.subtotal.price == (try #require(before.pricing.subtotal.price)) + Money(dollars: 100))
        #expect(try world.count(CorrectionLine.self) == 3)
    }

    @Test("a change the correction cannot hold is refused and leaves it as it was")
    func arefusedChangeWritesNothing() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        try await world.corrector().open(invoice.persistentModelID, on: World.today)
        let before = try #require(try world.reread(invoice).correction).charges

        // A correction charges tax the way the invoice first went out.
        await #expect(throws: InvoiceChargesRefusal.notWrittenHere) {
            try await world.corrector().change(invoice.persistentModelID) { charges in
                var changed = charges
                changed.taxStatus = .exempt
                changed.hourlyRate = Money(dollars: 1)
                return changed
            }
        }
        await #expect(throws: InvoiceChargesRefusal.summaryIsBlank) {
            try await world.corrector().change(invoice.persistentModelID) {
                try $0.editingLine(try #require($0.lines.last).id, summary: " ", hours: nil, unitAmount: .zero)
            }
        }

        #expect(try #require(try world.reread(invoice).correction).charges == before)
    }

    @Test("a change with no correction waiting is refused")
    func achangeNeedsACorrection() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()

        await #expect(throws: CorrectionRefusal.noCorrectionWaiting) {
            try await world.corrector().change(invoice.persistentModelID) { $0 }
        }
    }

    // MARK: a shoot that did not happen

    @Test("removing a shoot takes its line with it, so the price follows the shoots left")
    func removingAShootTakesItsLine() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        try await world.corrector().open(invoice.persistentModelID, on: World.today)
        let before = try world.reread(invoice).charges
        let rehearsal = try #require(before.shoots.last)

        try await world.corrector().change(invoice.persistentModelID) { try $0.removingShoot(rehearsal.id) }

        let held = try #require(try world.reread(invoice).correction).charges
        #expect(held.shoots.map(\.name) == ["Side by Side concert"])
        #expect(held.lines.map(\.summary) == ["Concert photography", "Gallery prints"])
        #expect(held.pricing.subtotal.price == (try #require(before.pricing.subtotal.price)) - Money(dollars: 250))
        #expect(held.invoiceDate == before.invoiceDate)
        #expect(held.dueDate == before.dueDate)
        #expect(try world.count(CorrectionShoot.self) == 1)
        #expect(try world.count(CorrectionLine.self) == 2)
        #expect(try world.reread(invoice).shoots.count == 2, "the sent invoice lost a shoot")
    }

    @Test("the only shoot is not removed, and a shoot not there is refused by name")
    func theLastShootStays() throws {
        let world = try World()
        let charges = world.sentInvoice().charges
        let concert = try #require(charges.shoots.first)
        let one = try charges.removingShoot(try #require(charges.shoots.last).id)

        #expect(throws: InvoiceChargesRefusal.onlyShoot) { try one.removingShoot(concert.id) }
        #expect(throws: InvoiceChargesRefusal.noSuchShootToRemove) { try charges.removingShoot(UUID()) }
        #expect(InvoiceChargesRefusal.onlyShoot.sentence.contains("cancel the invoice"))
    }

    @Test("Remove shoot from the screen takes the shoot and its line off the correction, and never the only shoot, which says to cancel the invoice")
    func theScreenRemovesAShoot() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let sent = try world.reread(invoice).charges
        let concert = try #require(sent.shoots.first)
        let rehearsal = try #require(sent.shoots.last)

        try await world.corrector().make(.removeShoot(rehearsal.id), on: id, day: World.today)

        let held = try #require(try world.reread(invoice).correction).charges
        #expect(held.shoots.map(\.id) == [concert.id])
        #expect(held.lines.map(\.summary) == ["Concert photography", "Gallery prints"])
        await #expect(throws: InvoiceChargesRefusal.onlyShoot) {
            try await world.corrector().make(.removeShoot(concert.id), on: id, day: World.today)
        }
        #expect(await CorrectInvoice.run(.removeShoot(concert.id), on: id, container: world.container, now: World.now)
                    == "This is the invoice's only shoot, so it stays. If the shoot did not happen, discard the correction and cancel the invoice.")
        #expect(try #require(try world.reread(invoice).correction).charges == held)
        #expect(try world.reread(invoice).charges == sent, "the sent invoice moved")
    }

    @Test("a written line priced by its own hours is changed by its hours and rate, keeping its hours as hours")
    func theScreenChangesAnHourlyLine() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75), describedAs: "Editing"))
        let album = world.serviceType("Album design", usually: 75)
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let sent = try world.reread(invoice).charges
        let editing = try #require(sent.lines.last)
        #expect(editing.hours == Hours(whole: 2))

        try await world.corrector().make(.hourlyLine(editing.id, type: nil, hours: Hours(quarters: 13),
                                                     rate: Money(dollars: 80)),
                                         on: id, day: World.today)
        var held = try #require(try world.reread(invoice).correction).charges
        var line = try #require(held.lines.first { $0.id == editing.id })
        #expect(line.hours == Hours(quarters: 13))
        #expect(line.unitAmount == Money(dollars: 80))
        #expect(line.summary == "Editing")
        #expect(held.amount(of: line) == Money(dollars: 260))

        try await world.corrector().make(.hourlyLine(editing.id, type: album.persistentModelID,
                                                     hours: Hours(whole: 1), rate: Money(dollars: 90)),
                                         on: id, day: World.today)
        held = try #require(try world.reread(invoice).correction).charges
        line = try #require(held.lines.first { $0.id == editing.id })
        #expect(line.summary == "Album design")
        #expect(line.serviceTypeID == album.id)
        #expect(line.hours == Hours(whole: 1))

        await #expect(throws: InvoiceChargesRefusal.hoursNotAboveZero) {
            try await world.corrector().make(.hourlyLine(editing.id, type: nil, hours: .zero, rate: Money(dollars: 90)),
                                             on: id, day: World.today)
        }
        let gallery = try #require(sent.lines.first { $0.summary == "Gallery prints" })
        await #expect(throws: InvoiceChargesRefusal.flatChargeTakesNoHours) {
            try await world.corrector().make(.hourlyLine(gallery.id, type: nil, hours: Hours(whole: 1),
                                                         rate: Money(dollars: 60)),
                                             on: id, day: World.today)
        }
        #expect(try #require(try world.reread(invoice).correction).charges == held)
        #expect(try world.reread(invoice).charges == sent, "the sent invoice moved")
    }

    @Test("a written line is never made Photography at a flat amount, or given more hours than a shoot can run")
    func aWrittenLineKeepsTheRulesOfAnAddedOne() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75), describedAs: "Editing"))
        let photography = ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil)
        world.context.insert(photography)
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let sent = try world.reread(invoice).charges
        let editing = try #require(sent.lines.last)
        let gallery = try #require(sent.lines.first { $0.summary == "Gallery prints" })

        await #expect(throws: InvoiceChargesRefusal.photographyTakesHours) {
            try await world.corrector().make(.line(gallery.id, type: photography.persistentModelID,
                                                   amount: Money(dollars: 60)), on: id, day: World.today)
        }
        for type in [nil, photography.persistentModelID] {
            await #expect(throws: InvoiceChargesRefusal.hoursLongerThanAShoot) {
                try await world.corrector().make(
                    .hourlyLine(editing.id, type: type, hours: ShootDuration.cap + Hours(hundredths: 1),
                                rate: Money(dollars: 75)), on: id, day: World.today)
            }
        }
        #expect(try #require(try world.reread(invoice).correction).charges == sent)

        try await world.corrector().make(.hourlyLine(editing.id, type: photography.persistentModelID,
                                                     hours: ShootDuration.cap, rate: Money(dollars: 75)),
                                         on: id, day: World.today)
        let held = try #require(try world.reread(invoice).correction).charges
        let line = try #require(held.lines.last)
        #expect(line.summary == "Photography")
        #expect(line.hours == ShootDuration.cap)
    }

    @Test("a written line's rate is never changed to below zero, and a flat amount still may be")
    func aRateIsNotChangedToBelowZero() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75), describedAs: "Editing"))
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let sent = try world.reread(invoice).charges
        let editing = try #require(sent.lines.last)
        let gallery = try #require(sent.lines.first { $0.summary == "Gallery prints" })

        await #expect(throws: InvoiceChargesRefusal.rateBelowZero) {
            try await world.corrector().make(.hourlyLine(editing.id, type: nil, hours: Hours(whole: 2),
                                                         rate: Money(dollars: -75)), on: id, day: World.today)
        }
        #expect(try #require(try world.reread(invoice).correction).charges == sent)
        #expect(InvoiceChargesRefusal.rateBelowZero.sentence
            == "A rate cannot be below zero, so nothing was saved.")

        try await world.corrector().make(.hourlyLine(editing.id, type: nil, hours: Hours(whole: 2), rate: .zero),
                                         on: id, day: World.today)
        try await world.corrector().make(.line(gallery.id, type: nil, amount: Money(dollars: -20)),
                                         on: id, day: World.today)
        let held = try #require(try world.reread(invoice).correction).charges
        #expect(held.lines.last?.unitAmount == .zero)
        #expect(held.lines.first { $0.id == gallery.id }?.unitAmount == Money(dollars: -20))
    }

    @Test("a line charged by its hours is never made one of the starting flat charges",
          arguments: [ServiceRole.printSale, .licensing, .photographyExtra])
    func anHourlyLineIsNotMadeAFlatCharge(role: ServiceRole) async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        invoice.add(LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75), describedAs: "Editing"))
        let flat = ServiceType(name: "Starting charge", role: role, defaultUnitAmount: nil)
        world.context.insert(flat)
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let sent = try world.reread(invoice).charges
        let editing = try #require(sent.lines.last)

        await #expect(throws: InvoiceChargesRefusal.flatChargeTakesNoHours) {
            try await world.corrector().make(.hourlyLine(editing.id, type: flat.persistentModelID,
                                                         hours: Hours(whole: 2), rate: Money(dollars: 75)),
                                             on: id, day: World.today)
        }
        #expect(try #require(try world.reread(invoice).correction).charges == sent)
    }

    @Test("a line keeps the type it is charged as, whatever that type is, while its figures change")
    func aLineKeepsItsOwnType() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        let photography = ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil)
        let print = ServiceType(name: "Print sale", role: .printSale, defaultUnitAmount: nil)
        for type in [photography, print] { world.context.insert(type) }
        let flat = LineItem.flat(Money(dollars: 400), describedAs: "Photography")
        flat.serviceType = photography
        invoice.add(flat)
        let hourly = LineItem.hourly(hours: Hours(whole: 2), at: Money(dollars: 75), describedAs: "Print sale")
        hourly.serviceType = print
        invoice.add(hourly)
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let lines = try world.reread(invoice).charges.lines.suffix(2)
        let (first, second) = (try #require(lines.first), try #require(lines.last))

        try await world.corrector().make(.line(first.id, type: photography.persistentModelID,
                                               amount: Money(dollars: 300)), on: id, day: World.today)
        try await world.corrector().make(.hourlyLine(second.id, type: print.persistentModelID,
                                                     hours: Hours(whole: 1), rate: Money(dollars: 75)),
                                         on: id, day: World.today)

        let held = try #require(try world.reread(invoice).correction).charges.lines.suffix(2)
        #expect(held.first?.unitAmount == Money(dollars: 300))
        #expect(held.last?.hours == Hours(whole: 1))
    }

    // MARK: discarding

    @Test("discarding removes the correction and its rows, and the invoice stays as the client has it")
    func discardingRemovesIt() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let before = try world.reread(invoice).charges
        try await world.corrector().open(invoice.persistentModelID, on: World.today)
        #expect(try world.count(CorrectionLine.self) == 3)

        try await world.corrector().discard(invoice.persistentModelID)

        let read = try world.reread(invoice)
        #expect(read.correction == nil)
        #expect(read.charges == before)
        #expect(try world.count(InvoiceCorrection.self) == 0)
        #expect(try world.count(CorrectionLine.self) == 0)
        #expect(try world.count(CorrectionShoot.self) == 0)

        // A second press, or one waiting behind the first, finds it already done.
        try await world.corrector().discard(invoice.persistentModelID)
        #expect(try world.count(InvoiceCorrection.self) == 0)
    }

    @Test("a correction whose send may have gone out is neither discarded nor changed", arguments: [
        "attempting", "could not determine",
    ])
    func asendThatMayHaveGoneHoldsIt(state: String) async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        try await world.corrector().open(invoice.persistentModelID, on: World.today)
        let correction = try #require(try world.context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        correction.recordSendState(state == "attempting"
            ? .attempting(SendAttempt(destination: ["office@cedarhillyo.example"], copied: [], wasRedirected: false,
                                      renderSHA256: "abc", startedAt: World.now, document: nil))
            : .couldNotDetermine(checkedAt: World.now))
        try world.save()
        let before = try #require(try world.reread(invoice).correction).charges

        await #expect(throws: CorrectionRefusal.sendMayHaveGone) {
            try await world.corrector().discard(invoice.persistentModelID)
        }
        await #expect(throws: CorrectionRefusal.sendMayHaveGone) {
            try await world.corrector().change(invoice.persistentModelID) { charges in
                var changed = charges
                changed.hourlyRate = Money(dollars: 1)
                return changed
            }
        }

        #expect(try #require(try world.reread(invoice).correction).charges == before)
        #expect(try world.count(InvoiceCorrection.self) == 1)
    }

    // MARK: what the screen asks for

    @Test("Edit and resend, a change and Discard each reach the correction through the one entry, and the invoice never moves")
    func theScreensChangesLand() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        let album = world.serviceType("Album design", usually: 75)
        try world.save()
        let id = invoice.persistentModelID
        let sent = try world.reread(invoice).charges
        let concert = try #require(sent.shoots.first)
        let prints = try #require(sent.lines.last)
        let later = try #require(BusinessCalendar.day(forKey: "2026-05-22"))
        let due = try #require(BusinessCalendar.day(forKey: "2026-06-30"))
        let halfPastNine = try #require(ClockTime(hour: 21, minute: 30))
        let halfPastSix = try #require(ClockTime(hour: 18, minute: 30))

        try await world.corrector().make(.open, on: id, day: World.today)
        #expect(try world.reread(invoice).correction?.charges == sent)

        try await world.corrector().make(.endTime(shoot: concert.id, halfPastNine),
                                         on: id, day: World.today)
        try await world.corrector().make(.startTime(shoot: concert.id, halfPastSix),
                                         on: id, day: World.today)
        try await world.corrector().make(.addLine(type: album.persistentModelID, price: .amount(Money(dollars: 75))),
                                         on: id, day: World.today)
        try await world.corrector().make(.line(prints.id, type: nil, amount: Money(dollars: 80)),
                                         on: id, day: World.today)
        try await world.corrector().make(.dueDate(due), on: id, day: World.today)

        var held = try #require(try world.reread(invoice).correction).charges
        #expect(held.shoots.first?.shotFrom == halfPastSix)
        #expect(held.shoots.first?.shotUntil == halfPastNine)
        #expect(held.lines.map(\.summary)
                    == ["Concert photography", "Rehearsal photography", "Gallery prints", "Album design"])
        #expect(held.lines.last?.serviceTypeID == album.id)
        #expect(held.lines.last?.unitAmount == Money(dollars: 75))
        #expect(held.lines[2].unitAmount == Money(dollars: 80))
        #expect(held.lines[2].id == prints.id, "the line Dan changed is still the invoice's own row")
        #expect(held.dueDate == due)

        try await world.corrector().make(.line(prints.id, type: album.persistentModelID, amount: Money(dollars: 90)),
                                         on: id, day: World.today)
        try await world.corrector().make(.shootDay(shoot: concert.id, later), on: id, day: World.today)
        let added = try #require(held.lines.last)
        try await world.corrector().make(.removeLine(added.id), on: id, day: World.today)

        held = try #require(try world.reread(invoice).correction).charges
        #expect(held.lines[2].summary == "Album design")
        #expect(held.lines[2].serviceTypeID == album.id)
        #expect(held.lines[2].unitAmount == Money(dollars: 90))
        #expect(held.lines.count == 3)
        #expect(held.shoots.first?.when?.day.dayKey == "2026-05-22")
        #expect(try world.reread(invoice).charges == sent, "the sent invoice moved")

        try await world.corrector().make(.discard, on: id, day: World.today)
        #expect(try world.reread(invoice).correction == nil)
        #expect(try world.reread(invoice).charges == sent)
    }

    @Test("a correction takes a Photography line at its hours and rate, and refuses it at an amount")
    func aCorrectionTakesAnHourlyLine() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        let photography = ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil)
        world.context.insert(photography)
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let two = Hours(whole: 2)

        await #expect(throws: InvoiceChargesRefusal.photographyTakesHours) {
            try await world.corrector().make(
                .addLine(type: photography.persistentModelID, price: .amount(Money(dollars: 600))), on: id, day: World.today)
        }
        try await world.corrector().make(
            .addLine(type: photography.persistentModelID, price: .hours(two, rate: Money(dollars: 300))),
            on: id, day: World.today)

        let held = try #require(try world.reread(invoice).correction).charges
        let added = try #require(held.lines.last)
        #expect(added.hours == two)
        #expect(added.shootID == nil)
        #expect(held.amount(of: added) == Money(dollars: 600))
    }

    @Test("what an invoice made by hand is for follows its lines through a correction, and a change that leaves the answer alone keeps what was sent")
    func theKindFollowsTheLinesThroughACorrection() async throws {
        let world = try World()
        let client = Client(name: "Gallery Nine", taxStatus: .notExempt)
        world.context.insert(client)
        let print = ServiceType(name: "Print sale", role: .printSale, defaultUnitAmount: nil)
        let photography = ServiceType(name: "Photography", role: .hourlyPhotography, defaultUnitAmount: nil)
        let travel = world.serviceType("Travel", usually: 40)
        for type in [print, photography] { world.context.insert(type) }
        func sent(as kind: InvoiceKind, number: Int64, _ type: ServiceType) -> Invoice {
            let made = Invoice.draft(for: client, kind: kind, workDay: World.today, at: Money(dollars: 250),
                                     createdOn: World.today)
            world.context.insert(made)
            let line = LineItem.flat(Money(dollars: 400), describedAs: type.name)
            line.serviceType = type
            made.add(line)
            made.number = number
            made.recordSendState(.sent(route: .billedInQuickBooks, at: World.now))
            return made
        }
        let prints = sent(as: .fromScratchBeforeItHasALine, number: 2_001, print)
        try world.save()
        #expect(prints.kind == .printSale)
        let id = prints.persistentModelID

        try await world.corrector().make(.open, on: id, day: World.today)
        try await world.corrector().make(
            .addLine(type: photography.persistentModelID, price: .hours(Hours(whole: 1), rate: Money(dollars: 250))),
            on: id, day: World.today)
        var held = try #require(try world.reread(prints).correction).charges
        #expect(held.kind == .photography)
        try await world.corrector().make(.removeLine(try #require(held.lines.last).id), on: id, day: World.today)
        held = try #require(try world.reread(prints).correction).charges
        #expect(held.kind == .printSale)
        let first = try #require(held.lines.first)
        try await world.corrector().make(.line(first.id, type: travel.persistentModelID, amount: Money(dollars: 40)),
                                         on: id, day: World.today)
        held = try #require(try world.reread(prints).correction).charges
        #expect(held.kind == .other)

        let chosenByHand = sent(as: .fromScratchBeforeItHasALine, number: 2_002, travel)
        chosenByHand.kind = .licensing
        try world.save()
        let kept = chosenByHand.persistentModelID
        try await world.corrector().make(.open, on: kept, day: World.today)
        let line = try #require(try world.reread(chosenByHand).correction?.charges.lines.first)
        try await world.corrector().make(.line(line.id, type: nil, amount: Money(dollars: 50)), on: kept, day: World.today)
        #expect(try #require(try world.reread(chosenByHand).correction).charges.kind == .licensing)
    }

    @Test("a line is not charged as a type that is retired or gone, and the correction is left as it was")
    func atypeThatCannotBeChargedIsRefused() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        let retired = world.serviceType("Slideshow", usually: 40)
        retired.retiredOn = World.today
        let gone = world.serviceType("Drone footage", usually: 200)
        try world.save()
        let goneID = gone.persistentModelID
        world.context.delete(gone)
        try world.save()
        let id = invoice.persistentModelID
        try await world.corrector().make(.open, on: id, day: World.today)
        let before = try #require(try world.reread(invoice).correction).charges
        let prints = try #require(before.lines.last)

        await #expect(throws: InvoiceLineRefusal.serviceTypeIsRetired) {
            try await world.corrector().make(.addLine(type: retired.persistentModelID, price: .amount(Money(dollars: 40))),
                                             on: id, day: World.today)
        }
        await #expect(throws: InvoiceLineRefusal.serviceTypeIsRetired) {
            try await world.corrector().make(.line(prints.id, type: retired.persistentModelID, amount: .zero),
                                             on: id, day: World.today)
        }
        await #expect(throws: InvoiceLineRefusal.noSuchServiceType) {
            try await world.corrector().make(.addLine(type: goneID, price: .amount(Money(dollars: 200))),
                                             on: id, day: World.today)
        }

        #expect(try #require(try world.reread(invoice).correction).charges == before)
    }

    @Test("what the screen is told is nil for a change that landed and the refusal's own sentence for one that did not")
    func theScreenIsToldWhy() async throws {
        let world = try World()
        let invoice = world.sentInvoice()
        try world.save()
        let id = invoice.persistentModelID
        let early = try #require(BusinessCalendar.day(forKey: "2026-05-01"))

        let nothingWaiting = await CorrectInvoice.run(.dueDate(early), on: id, container: world.container,
                                                      now: World.now)
        #expect(nothingWaiting == CorrectionRefusal.noCorrectionWaiting.sentence)

        let opened = await CorrectInvoice.run(.open, on: id, container: world.container, now: World.now)
        #expect(opened == nil)
        #expect(try world.reread(invoice).correction?.openedOn == World.today)

        let tooEarly = await CorrectInvoice.run(.dueDate(early), on: id, container: world.container,
                                                now: World.now)
        #expect(tooEarly == InvoiceDueDateRefusal.beforeTheInvoiceDate.sentence)
        let noLine = await CorrectInvoice.run(.removeLine(UUID()), on: id, container: world.container,
                                              now: World.now)
        #expect(noLine == InvoiceChargesRefusal.noSuchLine.sentence)
        let nine = try #require(ClockTime(hour: 21, minute: 0))
        let noShoot = await CorrectInvoice.run(.endTime(shoot: UUID(), nine), on: id,
                                               container: world.container, now: World.now)
        #expect(noShoot == ShootTimesRefusal.noSuchShoot.sentence)

        let correction = try #require(try world.context.fetch(FetchDescriptor<InvoiceCorrection>()).first)
        correction.recordSendState(.couldNotDetermine(checkedAt: World.now))
        try world.save()
        let held = await CorrectInvoice.run(.discard, on: id, container: world.container, now: World.now)
        #expect(held == CorrectionRefusal.sendMayHaveGone.sentence)
        #expect(try world.count(InvoiceCorrection.self) == 1)
    }

    // MARK: a save that fails

    private struct DiskFull: Error {}

    /// ovation#1013. Nothing a failed save tried may reach the store through any
    /// later save, here the same writer's next one, opening the correction to
    /// another invoice.
    @Test("a discard whose save fails keeps the correction, and the writer's next save does not remove it",
          arguments: [false, true])
    func afailedDiscardIsUndone(onDisk: Bool) async throws {
        let world = try World(onDisk: onDisk)
        let invoice = world.sentInvoice()
        let other = world.sentInvoice()
        other.number = 1_043
        try world.save()
        let corrector = world.corrector()
        try await corrector.open(invoice.persistentModelID, on: World.today)

        SaveStandIns.set({ _ in throw DiskFull() }, for: world.container)
        await #expect(throws: DiskFull.self) {
            try await corrector.discard(invoice.persistentModelID)
        }
        SaveStandIns.set(nil, for: world.container)
        try await corrector.open(other.persistentModelID, on: World.today)

        #expect(try world.reread(invoice).correction != nil, "the failed discard was stored by the next save")
        #expect(try world.count(InvoiceCorrection.self) == 2)
        #expect(try world.count(CorrectionLine.self) == 6)
        #expect(try world.count(CorrectionShoot.self) == 4)

        // And a discard that saves still discards.
        try await corrector.discard(invoice.persistentModelID)
        #expect(try world.reread(invoice).correction == nil)
        #expect(try world.count(InvoiceCorrection.self) == 1)
    }

    @Test("a line removal whose save fails keeps the line, and the writer's next save does not remove it",
          arguments: [false, true])
    func afailedLineRemovalIsUndone(onDisk: Bool) async throws {
        let world = try World(onDisk: onDisk)
        let invoice = world.sentInvoice()
        let other = world.sentInvoice()
        other.number = 1_043
        try world.save()
        let corrector = world.corrector()
        try await corrector.open(invoice.persistentModelID, on: World.today)
        let prints = try #require(try world.reread(invoice).correction?.charges.lines
            .first { $0.summary == "Gallery prints" })

        SaveStandIns.set({ _ in throw DiskFull() }, for: world.container)
        await #expect(throws: DiskFull.self) {
            try await corrector.change(invoice.persistentModelID) { try $0.removingLine(prints.id) }
        }
        SaveStandIns.set(nil, for: world.container)
        try await corrector.open(other.persistentModelID, on: World.today)

        let held = try #require(try world.reread(invoice).correction, "the correction went").charges
        #expect(held.lines.map(\.summary) == ["Concert photography", "Rehearsal photography", "Gallery prints"],
                "the failed removal was stored by the next save")
        #expect(try world.count(CorrectionLine.self) == 6)

        // And a removal that saves still removes.
        try await corrector.change(invoice.persistentModelID) { try $0.removingLine(prints.id) }
        #expect(try #require(try world.reread(invoice).correction).charges.lines.count == 2)
    }

    @Test("a shoot removal whose save fails keeps the shoot and its line, and the writer's next save does not remove them",
          arguments: [false, true])
    func afailedShootRemovalIsUndone(onDisk: Bool) async throws {
        let world = try World(onDisk: onDisk)
        let invoice = world.sentInvoice()
        let other = world.sentInvoice()
        other.number = 1_043
        try world.save()
        let corrector = world.corrector()
        try await corrector.open(invoice.persistentModelID, on: World.today)
        let rehearsal = try #require(try world.reread(invoice).correction?.charges.shoots
            .first { $0.name == "Dress rehearsal" })

        SaveStandIns.set({ _ in throw DiskFull() }, for: world.container)
        await #expect(throws: DiskFull.self) {
            try await corrector.change(invoice.persistentModelID) { try $0.removingShoot(rehearsal.id) }
        }
        SaveStandIns.set(nil, for: world.container)
        try await corrector.open(other.persistentModelID, on: World.today)

        let held = try #require(try world.reread(invoice).correction, "the correction went").charges
        #expect(held.shoots.map(\.name) == ["Side by Side concert", "Dress rehearsal"],
                "the failed removal was stored by the next save")
        #expect(held.lines.count == 3)
        #expect(try world.count(CorrectionShoot.self) == 4)
        #expect(try world.count(CorrectionLine.self) == 6)

        // And a removal that saves still removes.
        try await corrector.change(invoice.persistentModelID) { try $0.removingShoot(rehearsal.id) }
        #expect(try #require(try world.reread(invoice).correction).charges.shoots.count == 1)
    }

    /// The shape that stopped the process when a failed save was undone by
    /// `rollback()`: a delete that cascades to a correction's lines and shoots. The
    /// save is asked directly, with a correction in place, so the case does not
    /// rest on which writers delete an invoice or what the invoices they delete
    /// carry.
    @Test("an invoice carrying a correction, deleted by a write whose save fails, is all still there after the next save",
          arguments: [false, true])
    func afailedInvoiceDeleteIsUndone(onDisk: Bool) async throws {
        let world = try World(onDisk: onDisk)
        let invoice = world.sentInvoice()
        try world.save()
        try await world.corrector().open(invoice.persistentModelID, on: World.today)
        let id = invoice.persistentModelID

        #expect(throws: DiskFull.self) {
            try world.container.saveUndoingOnFailure(using: { _ in throw DiskFull() }) { context in
                let doomed = try #require(try context.fetch(FetchDescriptor<Invoice>())
                    .first { $0.persistentModelID == id })
                context.delete(doomed)
                return {}
            }
        }
        try world.container.saveUndoingOnFailure { context in
            context.insert(Client(name: "A later client", taxStatus: .notExempt))
            return {}
        }

        #expect(try world.count(Invoice.self) == 1, "the failed delete was stored by the next save")
        #expect(try world.count(InvoiceCorrection.self) == 1)
        #expect(try world.count(CorrectionLine.self) == 3)
        #expect(try world.count(CorrectionShoot.self) == 2)
        #expect(try world.count(Client.self) == 2, "the next save was not stored")
    }

    // MARK: fixtures

    private final class World {
        static let now = Date(timeIntervalSince1970: 1_780_000_000)  // 2026-05-28
        static let today = BusinessDate.stamping(now)
        let container: ModelContainer
        let context: ModelContext

        /// On disk where a case needs the store's own behavior, which an in memory
        /// store does not share in every respect. Left in the temporary folder,
        /// because the writer can still hold the store open when the case ends.
        init(onDisk: Bool = false) throws {
            if onDisk {
                let folder = FileManager.default.temporaryDirectory
                    .appending(path: "corrector-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                container = try OvationSchema.container(at: folder.appending(path: "Ovation.store"))
            } else {
                container = try OvationSchema.container(inMemory: true)
            }
            context = ModelContext(container)
        }

        func corrector() -> InvoiceCorrector { InvoiceCorrector(modelContainer: container) }
        func save() throws { try context.save() }

        func serviceType(_ name: String, usually dollars: Int64) -> ServiceType {
            let type = ServiceType(name: name, role: .ordinary, defaultUnitAmount: Money(dollars: dollars))
            context.insert(type)
            return type
        }

        func count<T: PersistentModel>(_ type: T.Type) throws -> Int {
            try ModelContext(container).fetchCount(FetchDescriptor<T>())
        }

        /// Read through a fresh context, because the writer has its own.
        func reread(_ invoice: Invoice) throws -> Invoice {
            let id = invoice.persistentModelID
            return try #require(try ModelContext(container).fetch(FetchDescriptor<Invoice>())
                .first { $0.persistentModelID == id })
        }

        /// Invoice 1042, sent to a taxed client: a concert and a rehearsal, each
        /// charged by its times, and a flat line.
        func sentInvoice() -> Invoice {
            let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
            context.insert(client)
            let day = BusinessCalendar.day(forKey: "2026-05-20")
            let invoice = Invoice(client: client, kind: .photography, invoiceDate: day,
                                  hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
            context.insert(invoice)
            invoice.number = 1_042
            invoice.dueDate = BusinessCalendar.day(forKey: "2026-06-03")
            let shoots: [(name: String, summary: String, until: Int)] = [
                ("Side by Side concert", "Concert photography", 21),
                ("Dress rehearsal", "Rehearsal photography", 20),
            ]
            for (name, summary, until) in shoots {
                let shoot = Shoot(name: name, when: day.map { .dayOnly($0) }, venue: "Cedar Hill Arts Center")
                shoot.shotFrom = ClockTime(hour: 19, minute: 0)
                shoot.shotUntil = ClockTime(hour: until, minute: 0)
                invoice.add(shoot)
                invoice.add(LineItem.hourly(hours: Hours(whole: Int64(until - 19)), at: Money(dollars: 250),
                                            describedAs: summary, for: shoot))
            }
            invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
            invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.now))
            return invoice
        }
    }
}
