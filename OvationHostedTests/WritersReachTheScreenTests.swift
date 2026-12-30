import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#485. Every write the invoice screen offers REACHES it, through the layers
/// the app really uses, and reaches the WRITER it is named for.
///
/// Each write travels from `OvationApp` through `RootView` and `ShellView` as a
/// closure passed down by name at every layer, and nil is a legitimate value there,
/// meaning this launch has no store: the screen then draws the value as text with
/// no control. So a layer that forgets one draws exactly the screen of a launch that
/// cannot write, and every other test passed that screen, because each built
/// `InvoiceScreenView` directly and handed it the closure itself (L718, L3). The two
/// menu entries are worse: a lost closure there leaves an entry present, enabled and
/// doing nothing, and the referral credit has no other interface at all.
///
/// SO THIS STARTS AT `RootView`, takes the `ShellView` that RootView itself builds,
/// puts THAT on screen, opens the invoice the way Dan does, from a row of the list,
/// and then presses what the screen and the menu were given. It is the shell RootView
/// built rather than one made here, so both hops are the app's own. Each spy says
/// which writer it is, so a layer passing the right closure to the wrong control
/// fails here as well as one passing none. The hop above `RootView`, from the app
/// itself, is `scripts/check-writers-wired.sh`, because an `App`'s scene cannot be
/// built in a test.
///
/// ON SCREEN, THROUGH `Inspection`, because the open invoice is the shell's `@State`
/// and a view value inspected off screen reads that as nil for ever. The first
/// version of this test inspected RootView directly and never found the screen.
///
/// THE WRITERS ARE ENUMERATED FROM `RootView` ITSELF rather than typed here, so the
/// next write added to it fails this until it is routed below (L41, L96).
/// The conformance that lets a test wait on a view on screen. Declared here, so the
/// app target carries no dependency on the inspector.
extension Inspection: InspectionEmissary {}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct WritersReachTheScreenTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    /// Which writer each spy is, as `RootView` names it.
    @MainActor
    final class Heard {
        var names: [String] = []
        func record(_ name: String) { names.append(name) }
    }

    /// One draft with a shoot and a line, in a store that lives as long as the test.
    struct Draft {
        let context: ModelContext
        let invoice: Invoice
        let shoot: Shoot
        let client: Client
        let type: ServiceType
    }

    private static func draft() throws -> Draft {
        let context = ModelContext(try OvationSchema.container(inMemory: true))
        let client = Client(name: "Cedar Hill Youth Orchestra", taxStatus: .notExempt)
        client.setEmail("booker@example.com")
        context.insert(client)
        let type = ServiceType(name: "Rush turnaround", role: .ordinary,
                               defaultUnitAmount: Money(dollars: 150))
        context.insert(type)
        let invoice = Invoice(client: client, kind: .photography, invoiceDate: today,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        invoice.dueDate = .stamping(noon.addingTimeInterval(14 * 86_400))
        context.insert(invoice)
        let shoot = Shoot(name: "Autumn Evensong", when: .dayOnly(today), venue: "St Anne's")
        shoot.shotFrom = ClockTime("19:00")
        invoice.add(shoot)
        let line = LineItem.hourly(hours: Hours(whole: 1), at: Money(dollars: 250),
                                   describedAs: "Photography", for: shoot)
        invoice.add(line)
        try context.save()
        return Draft(context: context, invoice: invoice, shoot: shoot, client: client, type: type)
    }

    /// The window the app builds once the shell owns it, with every writer either a
    /// spy that says its own name or, with `spying` false, absent as on a launch
    /// with no store.
    /// `writePayment` and `writeCleared` replace the spy for one case, a double
    /// optional so a case can hand over an explicit nil.
    private static func window(
        _ draft: Draft, heard: Heard, edits: InvoiceEditCommand, spying: Bool,
        writeDueDate: ((PersistentIdentifier, BusinessDate) async -> String?)?? = nil,
        writePayment: ((PersistentIdentifier, PaymentEntry) async -> String?)?? = nil,
        writeCleared: ((PersistentIdentifier) async -> String?)?? = nil,
        writeDiscount: ((PersistentIdentifier, Discount?) async -> String?)?? = nil,
        writeDeletion: ((PersistentIdentifier, CancelledInvoiceMoney?) async -> String?)?? = nil,
        writeServiceType: ((String, Money?) async -> String?)?? = nil,
        openings: Heard? = nil, on destination: Destination = .invoices,
        reviewer: InvoiceReviewer? = nil,
        documents: URL? = nil, openFile: ((URL) async -> String?)? = nil
    ) -> RootView {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let roster = RosterPresenter(clients: [blocking], write: { _, _ in })
        return RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: roster,
            shell: ShellPresenter(selected: destination, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [draft.invoice], heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            openInvoice: { _ in
                openings?.record("openInvoice")
                return InvoiceScreenPresenter(invoice: draft.invoice, footer: .fixed, launch: .beforeAnyFixture, today: today,
                                              serviceTypes: (try? draft.context.fetch(FetchDescriptor<ServiceType>())) ?? [draft.type],
                                              documentsRoot: documents)
            },
            writeTime: spying ? { _, _, _ in heard.record("writeTime"); return nil } : nil,
            writeDueDate: writeDueDate
                ?? (spying ? { _, _ in heard.record("writeDueDate"); return nil } : nil),
            writeTaxStatus: spying ? { _, _ in heard.record("writeTaxStatus"); return nil } : nil,
            writeLine: spying ? { _, _, _ in heard.record("writeLine"); return nil } : nil,
            writeServiceType: writeServiceType
                ?? (spying ? { _, _ in heard.record("writeServiceType"); return nil } : nil),
            writeDiscount: writeDiscount
                ?? (spying ? { _, _ in heard.record("writeDiscount"); return nil } : nil),
            writeReferralCredit: spying ? { _, _ in heard.record("writeReferralCredit"); return nil } : nil,
            writePayment: writePayment
                ?? (spying ? { _, _ in heard.record("writePayment"); return nil } : nil),
            writeCleared: writeCleared
                ?? (spying ? { _ in heard.record("writeCleared"); return nil } : nil),
            writeHeldMoney: spying ? { _, _ in heard.record("writeHeldMoney"); return nil } : nil,
            writeDeletion: writeDeletion
                ?? (spying ? { _, _ in heard.record("writeDeletion"); return nil } : nil),
            writeCorrection: spying ? { _, _ in heard.record("writeCorrection"); return nil } : nil,
            writeDraft: spying ? { _, _ in heard.record("writeDraft"); return nil } : nil,
            clients: ClientsPresenter(clients: [draft.client]),
            writePaymentTerm: spying ? { _, _ in heard.record("writePaymentTerm"); return nil } : nil,
            acknowledgeSharedAddress: spying ? { _ in heard.record("acknowledgeSharedAddress"); return nil } : nil,
            writePastAddressRemoval: spying ? { _, _ in heard.record("writePastAddressRemoval"); return nil } : nil,
            writeDeposit: spying ? { _, _ in heard.record("writeDeposit"); return nil } : nil,
            writeDraftAgain: spying ? { _ in heard.record("writeDraftAgain"); return nil } : nil,
            edits: edits, reviewer: reviewer,
            writeFromScratch: spying ? { _, _ in heard.record("writeFromScratch"); return nil } : nil,
            openFile: openFile)
    }

    /// What an inspection found, carried out of its closure.
    @MainActor
    final class Found {
        var screen: InvoiceScreenView?
    }

    /// The shell RootView builds for this window: the first hop, and the value that
    /// is put on screen for the rest.
    private static func shell(of root: RootView) throws -> ShellView {
        try root.inspect().find(ShellView.self).actualView()
    }

    /// Opens the draft from its row, through the list's own `open` on the shell that
    /// is on screen, which is the only way its invoice comes to be open.
    private static func open(_ draft: Draft, in shell: ShellView) async throws -> InvoiceScreenView {
        let id = draft.invoice.persistentModelID
        try await shell.inspection.inspect { view in
            let list = try view.find(InvoiceListView.self).actualView()
            let open = try #require(list.open, "the list was given no way to open a row")
            open(id)
        }
        let found = Found()
        try await shell.inspection.inspect { view in
            found.screen = try view.find(InvoiceScreenView.self).actualView()
        }
        return try #require(found.screen, "opening the row did not put the invoice on screen")
    }

    /// Waits for the writes the presses start, which run in tasks of their own, and
    /// gives up at a bound rather than hanging, so a write that never arrives is a
    /// failure with its name rather than a stalled run (L110, L290).
    private static func settle(_ heard: Heard, until count: Int) async {
        for _ in 0..<500 where heard.names.count < count {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test("every write RootView is given reaches the control or menu entry named for it")
    func everyWriterReachesItsControl() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let root = Self.window(draft, heard: heard, edits: edits, spying: true)
        let shell = try Self.shell(of: root)
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }

        let screen = try await Self.open(draft, in: shell)
        let shoot = draft.shoot.persistentModelID
        let invoice = draft.invoice.persistentModelID

        // What each press is, and the writer it must reach. The screen's own
        // controls first, then the Edit menu's, which the shell publishes on open.
        var presses: [(control: String, writer: String, press: (() -> Void)?)] = [
            ("setTime", "writeTime", screen.setTime.map { set in { set(shoot, .start, ClockTime("20:00")) } }),
            ("setDueDate", "writeDueDate", screen.setDueDate.map { set in { set(Self.today) } }),
            ("answerTax", "writeTaxStatus",
             screen.answerTax.map { answer in { answer(draft.client.persistentModelID, .exempt) } }),
            ("addLine", "writeLine",
             screen.addLine.map { add in { add(draft.type.persistentModelID, .amount(Money(dollars: 150))) } }),
            ("createType", "writeServiceType", screen.createType.map { make in { make("Travel", nil) } }),
            ("setDiscount", "writeDiscount",
             screen.setDiscount.map { set in { set(InvoiceEditCommand.whatItAdds) } }),
        ]
        // ovation#510. The payment sheet's Record, and Mark cleared on a check.
        let entry = PaymentEntry(amount: Money(dollars: 100), method: .zelle,
                                 received: Self.today, press: UUID())
        presses.append(("payment sheet: Record", "writePayment",
                        screen.payment.map { payment in { payment.record(entry) } }))
        presses.append(("Mark cleared", "writeCleared",
                        screen.payment.map { payment in { payment.markCleared(invoice) } }))
        // ovation#185. Use it here and Remove on the held money lines.
        presses.append(("held money: Use it here", "writeHeldMoney",
                        screen.heldMoney.map { held in { held.apply(invoice) } }))
        presses.append(("held money: Remove", "writeHeldMoney",
                        screen.heldMoney.map { held in { held.remove(invoice) } }))
        // ovation#914. A choice made in the head of a draft made from scratch.
        presses.append(("changeFromScratch", "writeFromScratch",
                        screen.changeFromScratch.map { change in { change(.workDay(Self.today)) } }))
        presses.append(("Edit menu: add a discount", "writeDiscount",
                        edits.addDiscount.map { add in { add(invoice, InvoiceEditCommand.whatItAdds) } }))
        presses.append(("Edit menu: apply the referral credit", "writeReferralCredit",
                        edits.applyReferralCredit.map { apply in { apply(invoice) } }))
        presses.append(("Edit menu: remove the referral credit", "writeReferralCredit",
                        edits.removeReferralCredit.map { remove in { remove(invoice) } }))
        // ovation#951. Edit and resend, which the shell hands the one corrector. What
        // the corrector's changes do on a sent invoice is `CorrectionScreenTests`.
        presses.append(("Edit menu: Edit and resend", "writeCorrection",
                        edits.editAndResend.map { correct in { correct(invoice) } }))
        // ovation#1053. A draft's own Change and Remove, which the shell hands the
        // draft writer. What the writer does with them is `DraftShootScreenTests`.
        presses.append(("draft line: Change", "writeDraft",
                        screen.editingDraft.map { editing in { editing.change(.removeLine(UUID())) } }))
        // ovation#1015. The foot's Edit and resend, which the shell hands the same
        // corrector as the menu's entry.
        presses.append(("foot: Edit and resend", "writeCorrection", screen.menuActions[.editAndResend]))
        // ovation#96 and ovation#692. The Delete this draft panel's own button.
        // LAST, because a delete that lands leaves the invoice for the list.
        presses.append(("Delete this draft panel: Delete it", "writeDeletion",
                        screen.deletion.map { deletion in { deletion.delete(nil) } }))

        // THE LIST ABOVE COVERS EVERY WRITER ROOTVIEW DECLARES, read off RootView
        // rather than typed, so a new one fails here until it is routed.
        // EVERY CLOSURE THAT WRITES, not only those named `write...`: the shared
        // address's `acknowledgeSharedAddress` writes too (review of ovation#600).
        let declared = Set(Mirror(reflecting: root).children.compactMap(\.label)
            .filter { $0.hasPrefix("write") || $0.hasPrefix("acknowledge") })
        #expect(!declared.isEmpty, "no writer was read off RootView, so nothing was judged")
        #expect(declared == Set(presses.map(\.writer)).union(Self.clientsScreenWriters)
                    .union(Self.askingPanelWriters).union(Self.clientPageSheetWriters),
                "RootView's writers and the ones this test presses differ")

        for (control, writer, press) in presses {
            let before = heard.names.count
            guard let press else {
                Issue.record("\(control) was not given to the screen or menu, so \(writer) cannot be reached")
                continue
            }
            press()
            await Self.settle(heard, until: before + 1)
            #expect(heard.names.count == before + 1, "pressing \(control) wrote nothing")
            #expect(heard.names.last == writer,
                    "pressing \(control) reached \(heard.names.last ?? "nothing") instead of \(writer)")
        }
    }

    /// ovation#568. The writes that reach the Clients screen rather than the invoice
    /// screen, pressed by the case below and counted by the one above.
    private static let clientsScreenWriters: Set<String> = ["writePaymentTerm", "acknowledgeSharedAddress",
                                                            "writePastAddressRemoval", "writeDraftAgain"]

    private static let clientPageSheetWriters: Set<String> = ["writeDeposit"]

    private static let askingPanelWriters: Set<String> = ["writeCancellation", "writeTestInvoiceDeletion", "writeWhichSend"]

    @Test("the Clients screen is given the tax status, payment terms, shared address, past address removal and Draft again writes")
    func theclientsScreenIsGivenItsWrites() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let root = Self.window(draft, heard: heard, edits: InvoiceEditCommand(), spying: true,
                               on: .clients)
        let screen = try Self.shell(of: root).inspect().find(ClientsView.self).actualView()
        let client = draft.client.persistentModelID

        let presses: [(control: String, writer: String, press: (() async -> Void)?)] = [
            ("Sales tax", "writeTaxStatus", screen.writeTax.map { w in { _ = await w(client, .exempt) } }),
            ("Payment terms", "writePaymentTerm",
             screen.writeTerm.map { w in { _ = await w(client, PaymentTerms.standard) } }),
            ("That is correct", "acknowledgeSharedAddress",
             screen.acknowledgeShared.map { w in { _ = await w(client) } }),
            ("Remove, asked", "writePastAddressRemoval",
             screen.removePastAddress.map { w in { _ = await w(client, "old@example.example") } }),
            ("Draft again", "writeDraftAgain",
             screen.draftAgain.map { w in { _ = await w(draft.invoice.persistentModelID) } }),
        ]
        #expect(Set(presses.map(\.writer)).isSuperset(of: Self.clientsScreenWriters))
        for (control, writer, press) in presses {
            guard let press else {
                Issue.record("\(control) was not given to the Clients screen, so \(writer) cannot be reached")
                continue
            }
            await press()
            #expect(heard.names.last == writer, "pressing \(control) reached \(heard.names.last ?? "nothing")")
        }
    }

    /// THE OTHER DIRECTION, or the test above is satisfied by a shell that offers
    /// every control unconditionally (L98, L159). A launch with no store is given no
    /// writers, and then the screen draws no control and the menu has no action.
    /// The screen as the shell draws it now, read again rather than kept, because
    /// the shell rebuilds it after every write.
    private static func current(in shell: ShellView) async throws -> InvoiceScreenView? {
        let found = Found()
        try await shell.inspection.inspect { view in
            found.screen = try? view.find(InvoiceScreenView.self).actualView()
        }
        return found.screen
    }

    /// Waits, bounded, for the shell to be drawing what `holds` asks of its screen.
    private static func eventually(in shell: ShellView,
                                   _ holds: (InvoiceScreenView?) -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if holds(try await current(in: shell)) { return true }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return holds(try await current(in: shell))
    }

    /// ovation#96 and ovation#692. The menu entry deletes nothing: it opens the
    /// panel that asks first, over the invoice the menu was describing.
    @Test("the Edit menu's Delete this draft opens the panel over the draft on screen, and writes nothing")
    func theMenuOpensTheDeletePanel() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(draft, heard: heard, edits: edits, spying: true))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        #expect(screen.deletion?.isOpen == false)
        #expect(screen.presenter.deletion != nil, "an unsent, unnumbered draft can be asked about")

        let ask = try #require(edits.askToDeleteTheDraft, "the shell gave the menu nothing to open")
        ask(draft.invoice.persistentModelID)

        #expect(try await Self.eventually(in: shell) { $0?.deletion?.isOpen == true })
        #expect(heard.names.isEmpty, "asking deleted nothing")
    }

    @Test("with no deletion writer the menu is given nothing to open and the screen no panel")
    func noWriterOffersNoDelete() async throws {
        let draft = try Self.draft()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: edits, spying: false))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        #expect(screen.deletion == nil)
        #expect(edits.askToDeleteTheDraft == nil)
    }

    @Test("a draft deleted from the panel leaves the invoice for the list, and the delete was handed the panel's answer")
    func adeletedDraftLeavesTheInvoice() async throws {
        let draft = try Self.draft()
        let edits = InvoiceEditCommand()
        @MainActor final class Handed { var money: [CancelledInvoiceMoney?] = [] }
        let handed = Handed()
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: edits, spying: false,
            writeDeletion: .some({ _, money in handed.money.append(money); return nil })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)
        let ask = try #require(edits.askToDeleteTheDraft, "the shell gave the menu nothing to open")
        ask(draft.invoice.persistentModelID)
        #expect(try await Self.eventually(in: shell) { $0?.deletion?.isOpen == true })

        try #require(try await Self.current(in: shell)?.deletion).delete(.heldForTheClient)

        #expect(try await Self.eventually(in: shell) { $0 == nil }, "the invoice stayed open after its delete")
        #expect(handed.money == [.heldForTheClient])
        #expect(edits.open == nil, "the menu still describes a deleted draft")
    }

    @Test("a refused delete stays on the panel in the writer's words, and Keep it closes the panel and clears it")
    func arefusedDeleteStaysOnThePanel() async throws {
        let draft = try Self.draft()
        let edits = InvoiceEditCommand()
        let refusal = DraftDeletionRefusal.moneyIsNotAccountedFor(paid: Money(dollars: 500)).sentence
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: edits, spying: false,
            writeDeletion: .some({ _, _ in refusal })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)
        let ask = try #require(edits.askToDeleteTheDraft, "the shell gave the menu nothing to open")
        ask(draft.invoice.persistentModelID)
        #expect(try await Self.eventually(in: shell) { $0?.deletion?.isOpen == true })

        try #require(try await Self.current(in: shell)?.deletion).delete(nil)
        #expect(try await Self.eventually(in: shell) { $0?.deletion?.refused == refusal })
        #expect(try await Self.current(in: shell)?.deletion?.isOpen == true, "a refusal closed the panel it answers")

        try #require(try await Self.current(in: shell)?.deletion).close()
        #expect(try await Self.eventually(in: shell) {
            $0?.deletion?.isOpen == false && $0?.deletion?.refused == nil
        })
    }

    /// A change to the panel's choice clears the refusal sentence, but the draft was
    /// still not what the screen thought, so closing must still read it again.
    @Test("after a refused delete, Keep it reads the invoice again even when the panel was changed since")
    func arefusedDeleteIsReadAgainAfterAnEdit() async throws {
        let draft = try Self.draft()
        let edits = InvoiceEditCommand()
        let openings = Heard()
        let refusal = DraftDeletionRefusal.moneyIsNotAccountedFor(paid: Money(dollars: 500)).sentence
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: edits, spying: false,
            writeDeletion: .some({ _, _ in refusal }), openings: openings))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)
        let ask = try #require(edits.askToDeleteTheDraft, "the shell gave the menu nothing to open")
        ask(draft.invoice.persistentModelID)
        #expect(try await Self.eventually(in: shell) { $0?.deletion?.isOpen == true })
        try #require(try await Self.current(in: shell)?.deletion).delete(nil)
        #expect(try await Self.eventually(in: shell) { $0?.deletion?.refused == refusal })

        try #require(try await Self.current(in: shell)?.deletion).edited()
        #expect(try await Self.eventually(in: shell) { $0?.deletion?.refused == nil })
        let before = openings.names.count
        try #require(try await Self.current(in: shell)?.deletion).close()

        #expect(try await Self.eventually(in: shell) { $0?.deletion?.isOpen == false })
        #expect(openings.names.count == before + 1,
                "Keep it after a refusal left the screen showing what was refused")
    }

    /// ovation#510. The payment controls offer Record AND Mark cleared, so they
    /// need both writers: one without the other would draw a word that does
    /// nothing (L109).
    @Test("with a payment writer and no clearing writer, no payment controls are offered")
    func halfTheWritersOffersNoPayment() async throws {
        let draft = try Self.draft()
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: InvoiceEditCommand(), spying: false,
            writePayment: .some({ _, _ in nil }), writeCleared: .some(nil)))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        #expect(screen.payment == nil)
    }

    /// A refused Mark cleared is said beside the foot, and opening the payment sheet
    /// clears it, so an old refusal never sits beside a new action (L680).
    @Test("a refused Mark cleared is said, and opening the sheet clears it")
    func arefusedClearingIsClearedOnOpen() async throws {
        let draft = try Self.draft()
        let refusal = PaymentRecordingRefusal.hasNoClearedStep.sentence
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: InvoiceEditCommand(), spying: false,
            writePayment: .some({ _, _ in nil }), writeCleared: .some({ _ in refusal })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        let controls = try #require(screen.payment)

        controls.markCleared(draft.invoice.persistentModelID)
        var said: String?
        for _ in 0..<200 {
            said = try await Self.current(in: shell)?.payment?.refusedClearing
            if said != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(said == refusal)

        try #require(try await Self.current(in: shell)?.payment).open()
        var after: String? = refusal
        for _ in 0..<200 {
            after = try await Self.current(in: shell)?.payment?.refusedClearing
            if after == nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(after == nil)
    }

    /// ovation#495. The discount field shows what was typed the moment it is
    /// committed, before the write lands. A write the writer then REFUSES changes
    /// nothing in the store, so the store's own reseed never fires, and the field
    /// would go on showing a discount the invoice does not carry (L415). So every
    /// finished discount write, refused or not, is handed to the screen as a new
    /// count, and the screen refills the field from the store on it.
    @Test("a refused discount write still tells the screen the write finished")
    func arefusedDiscountIsSettled() async throws {
        let draft = try Self.draft()
        let refusal = InvoiceDiscountRefusal.invoiceWasSent.sentence
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: InvoiceEditCommand(), spying: false,
            writeDiscount: .some({ _, _ in refusal })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        #expect(screen.discountSettled == 0)
        let set = try #require(screen.setDiscount, "the screen was given no discount write")

        set(InvoiceEditCommand.whatItAdds)
        var settled = 0
        for _ in 0..<200 {
            settled = try await Self.current(in: shell)?.discountSettled ?? 0
            if settled == 1 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(settled == 1, "a refused write left the screen's count where it was")
        #expect(try await Self.current(in: shell)?.refusedLine == refusal)
    }

    // MARK: a date and what the writer answers (ovation#994)

    /// What the Another date panel says now, or nil where it is not on screen. Read
    /// through the screen's own inspection, because the shell's tree builds the
    /// screen again from nothing and a panel the screen opened is never in it.
    private static func anotherDatePanel(in shell: ShellView) async throws -> [String]? {
        final class Seen { var words: [String]? }
        let seen = Seen()
        try await shell.screenInspection.inspect { view in
            seen.words = (try? view.find(FloatingSheet<AnotherDatePanel>.self))?
                .findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        return seen.words
    }

    /// Every sentence the invoice screen is drawing now, a panel floating over it
    /// included.
    private static func words(on shell: ShellView) async throws -> [String] {
        final class Seen { var words: [String] = [] }
        let seen = Seen()
        try await shell.screenInspection.inspect { view in
            seen.words = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        }
        return seen.words
    }

    /// Waits, bounded, for the screen to be drawing what `holds` asks, and hands back
    /// what it drew last.
    private static func words(on shell: ShellView,
                              until holds: ([String]) -> Bool) async throws -> [String] {
        var words = try await words(on: shell)
        for _ in 0..<200 where !holds(words) {
            try await Task.sleep(nanoseconds: 10_000_000)
            words = try await Self.words(on: shell)
        }
        return words
    }

    /// Chooses Another date from the due date's list, as the list's last entry does.
    private static func askAnotherDate(in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in
            let ask = try #require(try view.find(DueDateControl.self).actualView().askAnotherDate,
                                   "the screen offers no Another date")
            ask()
        }
    }

    /// Opens Another date from the foot and presses its Save, which reads the date
    /// the field opens holding.
    private static func saveAnotherDate(in shell: ShellView) async throws {
        try await askAnotherDate(in: shell)
        try await shell.screenInspection.inspect { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
    }

    /// Presses Cancel where the panel is on screen, and says whether it was.
    private static func cancelAnotherDate(in shell: ShellView) async throws -> Bool {
        final class Seen { var pressed = false }
        let seen = Seen()
        try await shell.screenInspection.inspect { view in
            guard let panel = try? view.find(FloatingSheet<AnotherDatePanel>.self) else { return }
            try panel.find(button: "Cancel").tap()
            seen.pressed = true
        }
        return seen.pressed
    }

    /// Chooses a term from the due date's list, as a press on its row does.
    private static func chooseATerm(_ day: BusinessDate, in shell: ShellView) async throws {
        try await shell.screenInspection.inspect { view in
            let save = try #require(try view.find(DueDateControl.self).actualView().save,
                                    "the due date is not a control on this draft")
            save(day)
        }
    }

    /// Waits, bounded, for the panel to say what `holds` asks, and hands back what
    /// it said last.
    private static func anotherDatePanel(in shell: ShellView,
                                         until holds: ([String]?) -> Bool) async throws -> [String]? {
        var words = try await anotherDatePanel(in: shell)
        for _ in 0..<200 where !holds(words) {
            try await Task.sleep(nanoseconds: 10_000_000)
            words = try await anotherDatePanel(in: shell)
        }
        return words
    }

    /// A draft on screen whose due date writer is held until the case answers it.
    private static func heldDueDates(_ draft: Draft, heard: Heard) async throws
        -> (shell: ShellView, dates: HeldAnswers) {
        let dates = HeldAnswers()
        let shell = try Self.shell(of: Self.window(
            draft, heard: heard, edits: InvoiceEditCommand(), spying: false,
            writeDueDate: .some({ _, due in heard.record(due.dayKey); return await dates.hold() })))
        ViewHosting.host(view: shell)
        do {
            _ = try await Self.open(draft, in: shell)
        } catch {
            ViewHosting.expel()
            throw error
        }
        return (shell, dates)
    }

    /// THE REFUSAL IS READ WHERE THE DATE WAS TYPED, at the moment the writer gives
    /// it, with no second press to open the panel again.
    @Test("a due date the writer refuses leaves Another date open, with the refusal said in it")
    func arefusedDueDateStaysInThePanel() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.beforeTheInvoiceDate.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        dates.answer(refusal)
        try #require(try await Self.eventually(in: shell) { $0?.waiting.date.refused == refusal },
                     "the refusal never reached the screen, so nothing below is judged")
        let words = try await Self.anotherDatePanel(in: shell) { $0?.contains(refusal) == true }

        #expect(heard.names == ["2026-11-26"])
        #expect(words != nil, "a refused date closed the panel as though it was saved")
        #expect(words?.contains(refusal) == true, "the refusal is not said in the panel the date was typed in")
        #expect(try await Self.words(on: shell).filter { $0 == refusal }.count == 1,
                "the refusal is said twice, in the panel and behind it")
    }

    /// AND AN ACCEPTED DATE STILL CLOSES IT, or the test above is satisfied by a
    /// panel that never closes. The writer is held unanswered first, so the panel is
    /// seen open while nothing has yet said the date was saved.
    @Test("Another date stays open while its save is out, and closes once the writer accepts the date")
    func anotherDateClosesOnceItsDateIsAccepted() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        #expect(try await Self.anotherDatePanel(in: shell) != nil,
                "the panel closed before the writer had answered")

        dates.answer()
        let words = try await Self.anotherDatePanel(in: shell) { $0 == nil }

        #expect(heard.names == ["2026-11-26"])
        #expect(words == nil, "an accepted date left the panel open")
    }

    /// A TERM IS CHOSEN FROM A LIST THAT CLOSES ON THE PRESS, so no panel is open to
    /// say why it was not saved, and the screen says it where it says every other
    /// write a change underneath it refused.
    @Test("a term chosen from the due date's list that the writer refuses is said on the screen, and Another date opened afterwards does not say it again")
    func arefusedTermIsSaid() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.sendIsUnsettled.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }
        #expect(!(try await Self.words(on: shell).contains(refusal)))

        try await Self.chooseATerm(Self.today, in: shell)
        await dates.arrived()
        dates.answer(refusal)
        let said = try await Self.words(on: shell) { $0.contains(refusal) }

        #expect(heard.names == [Self.today.dayKey])
        #expect(said.filter { $0 == refusal }.count == 1, "a refused term is said nowhere on the screen")
        #expect(try await Self.anotherDatePanel(in: shell) == nil)

        try await Self.askAnotherDate(in: shell)
        let reopened = try await Self.words(on: shell) { !$0.contains(refusal) }
        #expect(try await Self.anotherDatePanel(in: shell) != nil, "Another date did not open")
        #expect(!reopened.contains(refusal), "the panel opened saying a refusal of an earlier date")
    }

    @Test("a refusal read in Another date is not said again once the panel is cancelled, nor when it is opened again")
    func anOldRefusalIsNotSaidAgain() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.beforeTheInvoiceDate.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        dates.answer(refusal)
        try #require(try await Self.eventually(in: shell) { $0?.waiting.date.refused == refusal },
                     "the refusal never reached the screen, so nothing below is judged")
        _ = try await Self.cancelAnotherDate(in: shell)
        let cancelled = try await Self.words(on: shell) { !$0.contains(refusal) }
        #expect(try await Self.anotherDatePanel(in: shell) == nil)
        #expect(!cancelled.contains(refusal), "a refusal already read and cancelled is still said on the screen")

        try await Self.askAnotherDate(in: shell)
        let reopened = try await Self.anotherDatePanel(in: shell) { $0 != nil }
        #expect(reopened != nil, "Another date did not open again")
        #expect(reopened?.contains(refusal) == false, "the panel opened saying the refusal of an earlier date")
    }

    // THE NEW TYPE PANEL WAITS ON ITS ANSWER (ovation#1014), as the date panels do.

    @Test("Create leaves the new type panel open until the type is written, a second Create writes nothing more, and a refusal is said in it with the name kept")
    func theNewTypePanelWaitsOnItsAnswer() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = "A service type named Travel already exists."
        let types = HeldAnswers()
        let shell = try Self.shell(of: Self.window(
            draft, heard: heard, edits: InvoiceEditCommand(), spying: true,
            writeServiceType: .some({ name, _ in heard.record(name); return await types.hold() })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)
        try await shell.screenInspection.inspect { view in try view.find(button: "Add a line").tap() }
        try await shell.screenInspection.inspect { view in
            let ask = try #require(try view.find(AddingLineRow.self).actualView().askNewType)
            ask()
        }
        try await shell.screenInspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: "Name").textField().setInput("Travel")
        }
        try await shell.screenInspection.inspect { view in try view.find(button: "Create").tap() }
        await types.arrived()

        try #require(try await Self.words(on: shell).contains("A new service type"),
                     "the panel closed before the type was written")
        try await shell.screenInspection.inspect { view in try view.find(button: "Create").tap() }
        #expect(heard.names.filter { $0 == "Travel" }.count == 1, "a second Create wrote the type again")

        types.answer(refusal)
        let said = try await Self.words(on: shell) { $0.contains(refusal) }
        #expect(said.contains("A new service type"), "a refused type closed the panel as though it was made")
        #expect(said.filter { $0 == refusal }.count == 1)
        final class Typed { var name: String? }
        let typed = Typed()
        try await shell.screenInspection.inspect { view in
            typed.name = try? view.find(viewWithAccessibilityLabel: "Name").textField().input()
        }
        #expect(typed.name == "Travel", "the name typed was lost")

        try await shell.screenInspection.inspect { view in try view.find(button: "Create").tap() }
        await types.arrived()
        types.answer()
        let made = try await Self.words(on: shell) { !$0.contains("A new service type") }
        #expect(!made.contains("A new service type"), "the answer did not close the panel")
    }

    @Test("a second Create with an edited name while the first type is out writes nothing, and the type made is the one chosen")
    func anEditedNameWhileATypeIsOutChangesNothing() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let types = HeldAnswers()
        let shell = try Self.shell(of: Self.window(
            draft, heard: heard, edits: InvoiceEditCommand(), spying: true,
            writeServiceType: .some({ name, usual in
                heard.record(name)
                let refusal = await types.hold()
                if refusal == nil {
                    draft.context.insert(ServiceType(name: name, role: .ordinary, defaultUnitAmount: usual))
                    try? draft.context.save()
                }
                return refusal
            })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)
        try await shell.screenInspection.inspect { view in try view.find(button: "Add a line").tap() }
        try await shell.screenInspection.inspect { view in
            let ask = try #require(try view.find(AddingLineRow.self).actualView().askNewType)
            ask()
        }
        try await shell.screenInspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: "Name").textField().setInput("Travel")
        }
        try await shell.screenInspection.inspect { view in try view.find(button: "Create").tap() }
        await types.arrived()

        try await shell.screenInspection.inspect { view in
            try view.find(viewWithAccessibilityLabel: "Name").textField().setInput("Travel day")
        }
        try await shell.screenInspection.inspect { view in try view.find(button: "Create").tap() }
        #expect(heard.names.filter { $0.hasPrefix("Travel") } == ["Travel"], "the edited name was written too")

        types.answer()
        _ = try await Self.words(on: shell) { !$0.contains("A new service type") }
        final class Chosen { var name: String? }
        let chosen = Chosen()
        for _ in 0..<50 where chosen.name == nil {
            try await shell.screenInspection.inspect { view in
                chosen.name = try? view.find(AddingLineRow.self).actualView().line.chosen?.name
            }
            if chosen.name == nil { await Task.yield() }
        }
        #expect(chosen.name == "Travel", "the type made was not chosen for the line")
    }

    // ONE DATE AT A TIME. While a date is with its writer nothing starts another
    // or opens or closes a date panel, so the answer is always the answer to the
    // panel on screen, or to no panel at all.

    @Test("a second Save while the first date is with the writer writes nothing more, and the panel waits for the one answer")
    func asecondSaveWhileADateIsOutIsIgnored() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        #expect(try await Self.current(in: shell)?.waiting.date.isOut == true)
        try await shell.screenInspection.inspect { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(button: "Save").tap()
        }
        #expect(try await Self.anotherDatePanel(in: shell) != nil)
        #expect(heard.names == ["2026-11-26"], "a second press wrote the date again")

        dates.answer()
        let words = try await Self.anotherDatePanel(in: shell) { $0 == nil }
        #expect(words == nil, "the one answer did not close the panel")
        #expect(heard.names == ["2026-11-26"], "a second press wrote the date again")
        #expect(try await Self.current(in: shell)?.waiting.date.isOut == false)
    }

    @Test("Cancel while a date is with the writer leaves the panel, and the writer's refusal is said in it")
    func cancelWhileADateIsOutIsIgnored() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.beforeTheInvoiceDate.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        #expect(try await Self.cancelAnotherDate(in: shell), "the panel was gone before Cancel could be pressed")
        #expect(try await Self.anotherDatePanel(in: shell) != nil,
                "Cancel closed a panel whose date was still with the writer")

        dates.answer(refusal)
        let words = try await Self.anotherDatePanel(in: shell) { $0?.contains(refusal) == true }
        #expect(words?.contains(refusal) == true, "the refusal was not said in the panel that asked")
    }

    @Test("Another date does not open while a term is with the writer, so the term's refusal is said on the screen and in no panel")
    func noDatePanelOpensWhileADateIsOut() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.sendIsUnsettled.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.chooseATerm(Self.today, in: shell)
        await dates.arrived()
        try await Self.askAnotherDate(in: shell)
        #expect(try await Self.anotherDatePanel(in: shell) == nil,
                "a date panel opened while another date was still with the writer")

        dates.answer(refusal)
        let said = try await Self.words(on: shell) { $0.contains(refusal) }
        #expect(said.filter { $0 == refusal }.count == 1)
        #expect(try await Self.anotherDatePanel(in: shell) == nil)
    }

    @Test("an edit to the field drops the refusal of the date that was in it, from the panel and from the screen")
    func anEditDropsTheRefusal() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.beforeTheInvoiceDate.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        dates.answer(refusal)
        let refused = try await Self.anotherDatePanel(in: shell) { $0?.contains(refusal) == true }
        try #require(refused?.contains(refusal) == true, "the refusal never reached the panel, so nothing below is judged")

        // As the field does when it is typed in (DueDateControlTests holds that).
        try await shell.screenInspection.inspect { view in
            try view.find(FloatingSheet<AnotherDatePanel>.self).find(AnotherDatePanel.self).actualView().edited()
        }
        let edited = try await Self.words(on: shell) { !$0.contains(refusal) }
        #expect(try await Self.anotherDatePanel(in: shell) != nil, "an edit closed the panel")
        #expect(!edited.contains(refusal), "the refusal of a date no longer in the field is still said")
    }

    /// A REFUSAL USUALLY MEANS THE INVOICE CHANGED UNDERNEATH THE SCREEN, and an
    /// invoice that was sent offers no due date to change, so the panel the date was
    /// typed in cannot be drawn to say so.
    @Test("a due date refused because the invoice was sent meanwhile is said on the screen, where the panel it was typed in can no longer be drawn")
    func arefusalThatTakesThePanelAwayIsSaid() async throws {
        let draft = try Self.draft()
        let heard = Heard()
        let refusal = InvoiceDueDateRefusal.invoiceWasSent.sentence
        let (shell, dates) = try await Self.heldDueDates(draft, heard: heard)
        defer { ViewHosting.expel() }

        try await Self.saveAnotherDate(in: shell)
        await dates.arrived()
        draft.invoice.number = 1_042
        draft.invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        try draft.context.save()
        dates.answer(refusal)
        try #require(try await Self.eventually(in: shell) { $0?.presenter.mayEdit == false },
                     "the screen never read the sent invoice, so nothing below is judged")
        let said = try await Self.words(on: shell) { $0.contains(refusal) }

        #expect(try await Self.anotherDatePanel(in: shell) == nil,
                "a sent invoice still offers a panel to change its due date")
        #expect(said.filter { $0 == refusal }.count == 1,
                "the refusal went unsaid when the panel it was typed in closed")
    }

    /// ovation#185. A write the screen did not make still changes the invoice on
    /// it: the held money pass puts money on a draft the moment its times price
    /// it, after the screen has already read it back. So the open invoice is read
    /// again whenever the list is, which is on every committed write (L14).
    @Test("the open invoice is read again whenever the list is")
    func theopenInvoiceFollowsTheList() async throws {
        let draft = try Self.draft()
        let openings = Heard()
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: InvoiceEditCommand(), spying: false,
            openings: openings))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)
        let before = openings.names.count
        #expect(before >= 1, "opening the row read the invoice")

        let reread = InvoiceListPresenter(invoices: [draft.invoice], heldMoney: [:], today: Self.today,
                                          sendsUnderWay: [], foundNotRecorded: [])
        try await shell.inspection.inspect { view in
            try view.hStack().callOnChange(oldValue: UUID?.none,
                                           newValue: Optional(reread.reading))
        }

        #expect(openings.names.count == before + 1, "a new list did not read the open invoice again")
    }

    @Test("with no writers given, the screen offers no write and the menu no action")
    func noWriterNoControl() async throws {
        let draft = try Self.draft()
        let edits = InvoiceEditCommand()
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: edits, spying: false))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }

        let screen = try await Self.open(draft, in: shell)

        #expect(screen.setTime == nil)
        #expect(screen.setDueDate == nil)
        #expect(screen.answerTax == nil)
        #expect(screen.addLine == nil)
        #expect(screen.createType == nil)
        #expect(screen.setDiscount == nil)
        #expect(screen.payment == nil, "no payment writer, so no Record a payment and no Mark cleared")
        #expect(screen.heldMoney == nil, "no held money writer, so no Use it here and no Remove")
        #expect(screen.resend == nil, "no reviewer, so neither Remind nor Send a copy can send")
        #expect(edits.addDiscount == nil)
        #expect(edits.applyReferralCredit == nil)
        #expect(edits.removeReferralCredit == nil)
        // The invoice really is on screen and the menu knows it, so the absences
        // above are about the writers rather than about nothing being open.
        #expect(edits.open?.id == draft.invoice.persistentModelID)
    }

    /// ovation#566 and ovation#99. A notice arriving while an invoice is open, and
    /// Read pressed on it, leave the invoice open (Dan, 2026-09-26). Before this a
    /// mid session notice replaced the whole window and closed the invoice; the
    /// foot now carries it, and Read opens a popover without moving anything.
    @Test("a notice arriving and Read pressed on it leave the open invoice open")
    func aNoticeAndItsReadLeaveTheInvoiceOpen() async throws {
        let draft = try Self.draft()
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(),
                                                   edits: InvoiceEditCommand(), spying: false))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        _ = try await Self.open(draft, in: shell)

        let notice = shell.problems.raise(kind: .exportWritten, subject: "year-end-export-2026",
                                          sentence: "The 2026 export is written.", now: Self.noon, ifOpenAndRead: .showAgain)
        try await shell.inspection.inspect { view in
            try view.find(text: "2026 export written")
            let reads = try view.findAll(ViewType.Button.self)
                .filter { (try? $0.labelView().text().string()) == RailFoot.readWord }
            try #require(reads.count == 1)
            try reads[0].tap()
        }

        #expect(shell.shell.reading == notice.id)
        let still = try await Self.current(in: shell)
        #expect(still != nil, "pressing Read closed the invoice")
    }

    /// ovation#548. Remind and Send a copy reach the screen through the one reviewer
    /// RootView is given, the same one Review uses, so a reminder cannot travel a
    /// second sending path (L263).
    @Test("with a reviewer, the screen is given Remind and Send a copy")
    func theReviewerReachesResend() async throws {
        let draft = try Self.draft()
        let container = draft.context.container
        let noon = Self.noon
        let reviewer = InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil,
                                       clock: { noon })
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: InvoiceEditCommand(),
                                                   spying: false, reviewer: reviewer))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        #expect(screen.resend != nil)
        #expect(screen.history != nil, "the shell holds the history pane")
    }

    final class Floating {
        var found = false
    }

    // MARK: Escape on the review sheet, pressed as a key (ovation#1011)

    /// A send that waits at Gmail until the case lets it answer, so the sheet can be
    /// looked at while a send holds it open.
    @MainActor
    final class GmailGate {
        private(set) var reached = false
        private var opened = false
        private var waiting: CheckedContinuation<Void, Never>?

        func wait() async {
            reached = true
            if opened { return }
            await withCheckedContinuation { waiting = $0 }
        }

        func open() {
            opened = true
            waiting?.resume()
            waiting = nil
        }
    }

    final class Held<Value> {
        var value: Value?
    }

    private static let reviewWindow = CGSize(width: OvationWindow.minimumWidth,
                                             height: OvationWindow.minimumHeight)

    /// The draft's number as the store holds it, read from a fresh context because
    /// the draft's own object is not refreshed by the allocator's.
    private static func storedNumber(of draft: Draft) throws -> Int64? {
        let fresh = ModelContext(draft.context.container)
        return (fresh.model(for: draft.invoice.persistentModelID) as? Invoice)?.number
    }

    private static func reviewSheetIsOpen(in shell: ShellView) async throws -> Bool {
        let floating = Floating()
        try await shell.inspection.inspect { view in
            floating.found = (try? view.find(FloatingSheet<ReviewSheet>.self)) != nil
        }
        return floating.found
    }

    /// Whether the review sheet came to be `open`, asked again until it is, for at
    /// most three seconds.
    private static func reviewSheet(becomes open: Bool, in shell: ShellView) async throws -> Bool {
        for _ in 0..<300 {
            if try await reviewSheetIsOpen(in: shell) == open { return true }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    /// Opens the draft from its row and presses Review, as Dan does, and returns the
    /// review the sheet shows once it is on screen.
    private static func pressReview(_ draft: Draft, in shell: ShellView) async throws -> InvoiceReview {
        let screen = try await Self.open(draft, in: shell)
        let review = try #require(screen.review, "the screen was given no Review")
        review()
        #expect(try await reviewSheet(becomes: true, in: shell), "Review did not float the sheet over the window")
        let held = Held<InvoiceReview>()
        try await shell.inspection.inspect { view in
            held.value = try view.find(ReviewSheet.self).actualView().review
        }
        return try #require(held.value, "the sheet on screen shows no review")
    }

    /// ovation#547, PRD 48a. Review opens the sheet FLOATING over the window, and a
    /// real Escape closes it through the reviewer, as Cancel does, so the number the
    /// review took is handed back. Escape is PRESSED AS A KEY, never by calling the
    /// sheet's exit command, which runs whether or not a real Escape would reach it.
    @Test("a real Escape on a ready review sheet closes it and gives the number back, as Cancel does")
    func escapeKeyClosesAReadyReview() async throws {
        let draft = try Self.draft()
        let noon = Self.noon
        let reviewer = InvoiceReviewer(container: draft.context.container, footer: { .fixed },
                                       launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil, clock: { noon })
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: InvoiceEditCommand(),
                                                   spying: false, reviewer: reviewer))
        let window = RealClick.host(shell, size: Self.reviewWindow)
        _ = try await Self.pressReview(draft, in: shell)
        // The control: the review took a number, so a hand back can be seen.
        #expect(try Self.storedNumber(of: draft) != nil, "the review took no number, so its hand back proves nothing")

        #expect(RealKey.escape(in: window) != .notSent)

        #expect(try await Self.reviewSheet(becomes: false, in: shell), "a real Escape did not close the review")
        for _ in 0..<300 where try Self.storedNumber(of: draft) != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(try Self.storedNumber(of: draft) == nil, "a real Escape did not hand back the number the review took")
    }

    /// While a send waits on Gmail, the sheet offers no button and Escape does nothing; once
    /// Gmail has answered, the same press closes the sheet, which is what shows the
    /// first press was really delivered and refused rather than lost.
    @Test("a real Escape while a send holds the review sheet open does nothing")
    func escapeKeyWhileSendingDoesNothing() async throws {
        let draft = try Self.draft()
        let noon = Self.noon
        let settings = URL.temporaryDirectory.appending(path: "ovation-escape-sending-\(UUID().uuidString).json")
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@example.com","destination":"clients"}"#.utf8)
            .write(to: settings)
        defer { try? FileManager.default.removeItem(at: settings) }
        let gate = GmailGate()
        // Opened however the case ends, or a step that throws leaves the held send
        // waiting on Gmail for the rest of the run (ovation#1043).
        defer { gate.open() }
        let reviewer = InvoiceReviewer(container: draft.context.container, footer: { .fixed },
                                       launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
                                       makeSender: { _, _ in
                                           await gate.wait()
                                           return .failure(SenderUnavailable(sentence: "Gmail could not be reached."))
                                       },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil, clock: { noon })
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: InvoiceEditCommand(),
                                                   spying: false, reviewer: reviewer))
        let window = RealClick.host(shell, size: Self.reviewWindow)
        let review = try await Self.pressReview(draft, in: shell)

        let sending = Task { await review.send() }
        for _ in 0..<300 where !gate.reached {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(review.state.holdsTheSheetOpen, "the send never reached Gmail, so nothing held the sheet open: \(review.state)")

        #expect(RealKey.escape(in: window) != .notSent)

        gate.open()
        await sending.value
        #expect(!review.state.holdsTheSheetOpen, "Gmail answered and the send still holds the sheet")
        #expect(try await Self.reviewSheetIsOpen(in: shell), "Escape during a send closed the sheet")
        #expect(try Self.storedNumber(of: draft) != nil, "Escape during a send handed the number back")

        // The control: the same press, now nothing holds the sheet, closes it.
        #expect(RealKey.escape(in: window) != .notSent)
        #expect(try await Self.reviewSheet(becomes: false, in: shell), "a real Escape did not close the sheet once the send had answered")
    }

    @Test("the opened invoice page covers the sidebar as well as the review, and a press there or Escape closes only the page",
          arguments: [OvationWindow.minimumWidth, 1_180])
    func theOpenedPageCoversTheWholeWindow(width: CGFloat) async throws {
        let draft = try Self.draft()
        let noon = Self.noon
        let reviewer = InvoiceReviewer(container: draft.context.container, footer: { .fixed },
                                       launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil, clock: { noon })
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: InvoiceEditCommand(),
                                                   spying: false, reviewer: reviewer))
        let size = CGSize(width: width, height: OvationWindow.minimumHeight)
        let window = RealClick.host(shell, size: size)
        let clients = try Self.placeOfClientsInTheSidebar(of: shell, in: window)
        let review = try await Self.pressReview(draft, in: shell)
        func pages(_ view: NSView?) -> [DrawnInvoicePage] {
            guard let view else { return [] }
            return (view as? DrawnInvoicePage).map { [$0] } ?? view.subviews.flatMap(pages)
        }
        func opened() -> DrawnInvoicePage? { pages(window.contentView).first { $0.frame.width > 600 } }

        for byEscape in [false, true] {
            try review.presenter.openPage()
            try #require(await RealKey.eventually { opened() != nil }, "the shell draws no opened page")
            let page = try #require(opened())
            let place = page.convert(page.bounds, to: nil)
            #expect(place.minX >= 0 && place.maxX <= width && abs(place.midX - width / 2) <= 10,
                    "the page stands from \(place.minX) to \(place.maxX) in a window \(width) wide")
            if byEscape {
                #expect(RealKey.escape(in: window) != .notSent)
            } else {
                try RealClick.click(at: clients, in: window)
            }
            #expect(await RealKey.eventually { opened() == nil }, "\(RealClick.said)")
            #expect(try await Self.reviewSheetIsOpen(in: shell), "closing the page closed the review")
            #expect(shell.shell.selected == .invoices, "the press reached the sidebar under the page")
        }
    }

    private static func placeOfClientsInTheSidebar(of shell: ShellView, in window: NSWindow) throws -> NSPoint {
        let height = try #require(window.contentView).bounds.height
        for down in stride(from: ShellView.titleBarHeight, to: height, by: 12) {
            let point = NSPoint(x: 40, y: height - down)
            try RealClick.click(at: point, in: window)
            if shell.shell.selected == .clients {
                shell.shell.go(to: .invoices)
                return point
            }
        }
        throw NothingAnswered()
    }

    private struct NothingAnswered: Error, CustomStringConvertible {
        let description = "no click down the sidebar opened Clients, so a click there proves nothing"
    }

    // MARK: what the shell holds about the invoice on screen (ovation#914)

    /// Each thing the shell holds about the invoice on screen, by the name the
    /// screen is handed it under, and whether the screen is being handed one now.
    private static func held(on screen: InvoiceScreenView) -> [String: Bool] {
        waitingNames(screen.waiting).merging([
         "refused": screen.refused != nil,
         "refusedTax": screen.refusedTax != nil,
         "refusedLine": screen.refusedLine != nil,
         "discountSettled": screen.discountSettled != 0,
         "refusedReview": screen.refusedReview != nil,
         "refusedResend": screen.refusedResend != nil,
         "payment.isOpen": screen.payment?.isOpen == true,
         "payment.isRecording": screen.payment?.isRecording == true,
         "payment.refused": screen.payment?.refused != nil,
         "payment.refusedClearing": screen.payment?.refusedClearing != nil,
         "heldMoney.refused": screen.heldMoney?.refused != nil,
         "history.isOpen": screen.history?.isOpen == true,
         "history.marked": screen.history?.marked.isEmpty == false,
         "history.pdfPresses": screen.history.map { $0.pdfPresses != InvoiceHistory.PDFPresses() } == true,
         "deletion.isOpen": screen.deletion?.isOpen == true,
         "deletion.isDeleting": screen.deletion?.isDeleting == true,
         "deletion.refused": screen.deletion?.refused != nil,
         "asking": screen.asking != nil,
         "whichSend.asking": screen.whichSend?.asking != nil]) { $1 }
    }

    /// The panels the screen waits on, each by its refusal and its change out.
    private static func waitingNames(_ waiting: InvoiceScreenView.Waiting) -> [String: Bool] {
        ["waiting.date.refused": waiting.date.refused != nil,
         "waiting.date.isOut": waiting.date.isOut,
         "waiting.line.refused": waiting.line.refused != nil,
         "waiting.line.isOut": waiting.line.isOut,
         "waiting.newType.refused": waiting.newType.refused != nil,
         "waiting.newType.isOut": waiting.newType.isOut]
    }

    private static func names(held: [String: Bool]) -> [String] {
        held.filter(\.value).keys.sorted()
    }

    /// The window with every writer refusing, as the leftover cases build it.
    /// `writeDraft` is left out unless asked for, because with it a draft's time
    /// and lines are the draft writer's and not the ones those cases press.
    private static func refusingEveryWrite(
        _ draft: Draft, command: NewInvoiceCommand,
        writeDraft: ((PersistentIdentifier, DraftChange) async -> String?)? = nil
    ) -> (RootView, ProblemsStore) {
        let container = draft.context.container
        let noon = Self.noon
        let today = Self.today
        let reviewer = InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture },
                                       foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: nil,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "no")) },
                                       loadSignature: HostedSignatures.loads,
                                       documentsRoot: nil,
                                       clock: { noon })
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let blocking = Client(name: "Client 0", taxStatus: .neverRecorded)
        blocking.setEmail("c0@example.example")
        let root = RootView(
            presenter: LaunchPresenter(store: store), store: store, now: { Date(timeIntervalSince1970: 1_790_000_000) },
            roster: RosterPresenter(clients: [blocking], write: { _, _ in }),
            shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
            invoices: InvoiceListPresenter(invoices: [draft.invoice], heldMoney: [:], today: today,
                                           sendsUnderWay: [], foundNotRecorded: []),
            openInvoice: { id in
                let invoices = (try? draft.context.fetch(FetchDescriptor<Invoice>())) ?? []
                return invoices.first { $0.persistentModelID == id }.map {
                    InvoiceScreenPresenter(invoice: $0, footer: .fixed, launch: .beforeAnyFixture,
                                           today: today, serviceTypes: [draft.type], documentsRoot: nil)
                }
            },
            writeTime: { _, _, _ in "refused by writeTime" },
            writeDueDate: { _, _ in "refused by writeDueDate" },
            writeTaxStatus: { _, _ in "refused by writeTaxStatus" },
            writeLine: { _, _, _ in "refused by writeLine" },
            writeServiceType: { _, _ in "refused by writeServiceType" },
            writeDiscount: { _, _ in "refused by writeDiscount" },
            writeReferralCredit: { _, _ in "refused by writeReferralCredit" },
            writePayment: { _, _ in "refused by writePayment" },
            writeCleared: { _ in "refused by writeCleared" },
            writeHeldMoney: { _, _ in "refused by writeHeldMoney" },
            writeDeletion: { _, _ in "refused by writeDeletion" },
            writeDraft: writeDraft,
            edits: InvoiceEditCommand(), reviewer: reviewer,
            writeFromScratch: { _, change in change == .left ? nil : "refused by writeFromScratch" },
            newInvoice: command)
        return (root, store)
    }

    /// New invoice is the one way an invoice takes another's place with no list
    /// between them, so it is where anything the shell kept by the window rather
    /// than by the invoice shows: a refusal of the last invoice's write, said over
    /// a draft that was never written to.
    @Test("a new draft opened over an invoice is handed none of the refusals, counts or open panes the shell held about that invoice")
    func anewDraftIsHandedNothingHeldAboutTheLastInvoice() async throws {
        let draft = try Self.draft()
        // With no due date the review cannot be drawn, so Review is refused too.
        draft.invoice.dueDate = nil
        try draft.context.save()
        let container = draft.context.container
        let noon = Self.noon
        let today = Self.today
        let command = NewInvoiceCommand()
        let (root, store) = Self.refusingEveryWrite(draft, command: command)
        let shell = try Self.shell(of: root)
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        let invoice = draft.invoice.persistentModelID
        #expect(Self.names(held: Self.held(on: screen)) == [], "the shell held something before any press")

        // One press for each thing the shell can hold. The payment sheet and the
        // delete and cancel panels are left closed and nothing is recorded, because
        // New invoice is refused over each of them, and a mark needs a payment that
        // was written.
        let setTime = try #require(screen.setTime)
        setTime(draft.shoot.persistentModelID, .start, ClockTime("20:00"))
        // The time is answered before the date is pressed: the head's answer drops
        // a date's refusal, so the two are held together only in this order.
        try #require(try await Self.eventually(in: shell) { $0?.refused != nil },
                     "the time's refusal never reached the head")
        let setDueDate = try #require(screen.setDueDate)
        setDueDate(today)
        let answerTax = try #require(screen.answerTax)
        answerTax(draft.client.persistentModelID, .exempt)
        let addLine = try #require(screen.addLine)
        addLine(draft.type.persistentModelID, .amount(Money(dollars: 150)))
        let setDiscount = try #require(screen.setDiscount)
        setDiscount(InvoiceEditCommand.whatItAdds)
        try #require(try await Self.eventually(in: shell) {
            $0?.refusedTax != nil && $0?.refusedLine == "refused by writeDiscount"
        }, "the refusals under the lines and beside the tax never arrived")
        try await shell.inspection.inspect { try $0.actualView().changesBeingSaved.aPressBegins() }
        let review = try #require(screen.review)
        review()
        try #require(try await Self.eventually(in: shell) { $0?.refusedReview != nil }, "Review was never refused")
        let resend = try #require(screen.resend)
        resend(.reminder)
        try #require(try await Self.eventually(in: shell) { $0?.refusedResend != nil }, "Remind was never refused")
        let payment = try #require(screen.payment)
        payment.record(PaymentEntry(amount: Money(dollars: 100), method: .zelle,
                                    received: today, press: UUID()))
        payment.markCleared(invoice)
        let heldMoney = try #require(screen.heldMoney)
        heldMoney.apply(invoice)
        let history = try #require(screen.history)
        history.toggle()
        let pressed = ["discountSettled", "heldMoney.refused", "history.isOpen", "payment.refused",
                       "payment.refusedClearing", "refused", "refusedLine",
                       "refusedResend", "refusedReview", "refusedTax", "waiting.date.refused"]
        var before: [String] = []
        for _ in 0..<300 {
            before = Self.names(held: Self.held(on: try #require(try await Self.current(in: shell))))
            if before == pressed { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(before == pressed, "the last invoice was not holding each one, so nothing below is judged")

        await command.press(now: noon, container: container, problems: store)?.value
        let made = try #require(command.asked)
        var arrived: InvoiceScreenView?
        for _ in 0..<300 {
            arrived = try await Self.current(in: shell)
            if arrived?.presenter.editMenuFacts.id == made { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let new = try #require(arrived)
        try #require(new.presenter.editMenuFacts.id == made, "New invoice did not open its draft")
        #expect(Self.names(held: Self.held(on: new)) == [],
                "the new draft was handed what the shell held about the last invoice")
    }

    /// The registry is written by hand, so each panel the screen waits on is
    /// checked against it: a panel added to `Waiting` fails this until its
    /// refusal and its change out are named there.
    @Test("each panel the screen waits on is named, by its refusal and its change out, in what the shell holds about the invoice on screen")
    func everyPanelTheScreenWaitsOnIsNamed() {
        let panels = Mirror(reflecting: InvoiceScreenView.Waiting()).children.compactMap(\.label)
        #expect(!panels.isEmpty, "Waiting holds no panel, so nothing here is judged")
        let named = Set(Self.waitingNames(InvoiceScreenView.Waiting()).keys)
        let wanted = Set(panels.flatMap { ["waiting.\($0).refused", "waiting.\($0).isOut"] })
        #expect(wanted.subtracting(named).sorted() == [], "a panel the screen waits on is missing from the registry")
    }

    /// The panels' refusals beneath the lines cannot be held together, since each
    /// answer there drops the others', so each is held alone before New invoice.
    @Test("a new draft opened over an invoice is handed no refusal a line's panel or the new type panel held about it",
          arguments: ["waiting.line.refused", "waiting.newType.refused"])
    func anewDraftIsHandedNoPanelsRefusal(_ held: String) async throws {
        let draft = try Self.draft()
        // A written line, which Change is offered on; the shoot's own hours are not.
        draft.invoice.add(LineItem.flat(Money(dollars: 60), describedAs: "Gallery prints"))
        try draft.context.save()
        let command = NewInvoiceCommand()
        let (root, store) = Self.refusingEveryWrite(draft, command: command,
                                                    writeDraft: { _, _ in "refused by writeDraft" })
        let shell = try Self.shell(of: root)
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        if held == "waiting.line.refused" {
            let line = try #require(screen.presenter.lines.compactMap(\.changes).first, "the draft offers no line to change")
            let change = try #require(screen.editingDraft?.change, "the draft cannot be changed")
            change(.line(line.line, type: nil, amount: Money(dollars: 80)))
        } else {
            let make = try #require(screen.createType, "the screen cannot make a type")
            make("Travel", nil)
        }
        try #require(try await Self.eventually(in: shell) {
            $0.map { Self.names(held: Self.held(on: $0)) } == [held]
        }, "the last invoice never held \(held), so nothing below is judged")

        await command.press(now: Self.noon, container: draft.context.container, problems: store)?.value
        let made = try #require(command.asked)
        try #require(try await Self.eventually(in: shell) { $0?.presenter.editMenuFacts.id == made },
                     "New invoice did not open its draft")
        let new = try #require(try await Self.current(in: shell))
        #expect(Self.names(held: Self.held(on: new)) == [],
                "the new draft was handed what the shell held about the last invoice")
    }

    /// The guard on the structure. What the shell keeps about the invoice on
    /// screen is ONE value, replaced whole when another invoice is shown, so a
    /// fact added to it cannot be left behind. A `@State` added beside it is the
    /// way one could be, so each one the shell keeps is named here, and a new one
    /// fails this until it is put in that value or named as the window's own.
    @Test("the shell keeps one value about the invoice on screen, and its only other state is the window's own")
    func theShellKeepsOneValueAboutTheInvoiceOnScreen() throws {
        let shell = try Self.shell(of: Self.window(try Self.draft(), heard: Heard(),
                                                   edits: InvoiceEditCommand(), spying: false))
        // The storage of a `@State` is a wrapper whose type says so, under the
        // property's own name behind underscores.
        let kept = Mirror(reflecting: shell).children
            .filter { String(describing: type(of: $0.value)).contains("State<") }
            .compactMap(\.label)
            .map { String($0.drop { $0 == "_" }) }
        #expect(kept.contains("selectedInvoice"),
                "state the shell is known to keep was not read off it, so nothing was judged")
        #expect(Set(kept) == ["onScreen",
                              "selectedClient", "selectedInvoice", "openReview",
                              "reviewOnScreen", "reviewsOpening", "saidOnTheList", "changesBeingSaved",
                              "doneOnTheClientsPage", "clientPageScroll", "clientDeposit"],
                "the shell keeps \(kept.sorted())")
    }

    /// ovation#556, PRD 51o. ONCE RECORD IS PRESSED THE HISTORY OPENS WITH THE NEW
    /// PAYMENT MARKED, and the mark clears when the history is closed. The writer here
    /// writes a real payment into the store the screen is read from, so what is
    /// marked is found by the same re-read the app does.
    @Test("recording a payment opens the history with that payment marked, and closing clears the mark")
    func recordingOpensTheHistory() async throws {
        let draft = try Self.draft()
        draft.shoot.shotUntil = ClockTime("20:00")
        draft.invoice.number = 1_123
        draft.invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        try draft.context.save()
        let context = draft.context
        let invoice = draft.invoice
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: InvoiceEditCommand(), spying: false,
            writePayment: .some({ _, entry in
                let payment = Payment(client: invoice.client, amount: entry.amount,
                                      method: entry.method, receivedOn: entry.received)
                context.insert(payment)
                context.insert(PaymentAllocation(payment: payment, invoice: invoice, amount: entry.amount,
                                                 allocatedOn: entry.received,
                                                 source: .recordedWithThePayment))
                return nil
            }),
            writeCleared: .some({ _ in nil })))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        #expect(screen.history?.isOpen == false, "the pane starts closed")

        try #require(screen.payment).record(PaymentEntry(amount: Money(dollars: 100), method: .zelle,
                                                         received: Self.today, press: UUID()))
        var history: InvoiceScreenView.HistoryControls?
        for _ in 0..<300 {
            history = try await Self.current(in: shell)?.history
            if history?.isOpen == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let opened = try #require(history)
        #expect(opened.isOpen, "recording a payment did not open the history")
        #expect(opened.marked.count == 1)
        let entries = try #require(try await Self.current(in: shell)).presenter.history.entries
        #expect(entries.filter { opened.marked.contains($0.id) }.map(\.what) == ["Payment recorded"])

        opened.toggle()
        var after: InvoiceScreenView.HistoryControls?
        for _ in 0..<300 {
            after = try await Self.current(in: shell)?.history
            if after?.isOpen == false { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(after?.isOpen == false)
        #expect(after?.marked.isEmpty == true, "closing the history left the payment marked")
    }

    // MARK: Open PDF (ovation#949, PRD 11j)

    /// A stand in for whatever opens a file: what it was handed and the bytes it
    /// found there, in order, with each press HELD UNANSWERED until the case answers
    /// it, so the case sees the press while it is still opening and never waits on a
    /// clock for the hand over.
    @MainActor
    final class OpenedFiles {
        var files: [URL] = []
        var bytes: [Data?] = []
        private let presses = HeldAnswers()

        func open(_ file: URL) async -> String? {
            files.append(file)
            bytes.append(try? Data(contentsOf: file))
            return await presses.hold()
        }

        /// Returns once the opener has been handed a file, on the hand over itself.
        func handedAFile() async { await presses.arrived() }

        /// Answers the press being held: nil where the file opened.
        func answer(_ refusal: String? = nil) { presses.answer(refusal) }
    }

    /// Something the shell awaits, with each ask HELD UNANSWERED until the case
    /// answers it, so the case sees the screen while the ask is still out and never
    /// waits on a clock for the hand over.
    @MainActor
    final class HeldAnswers {
        private let asked: AsyncStream<Void>
        private let ask: AsyncStream<Void>.Continuation
        private var held: CheckedContinuation<String?, Never>?

        init() {
            (asked, ask) = AsyncStream.makeStream(of: Void.self)
        }

        func hold() async -> String? {
            ask.yield()
            return await withCheckedContinuation { held = $0 }
        }

        /// Returns once something has been asked, on the ask itself. An ask that
        /// never arrives is ended by the suite's time limit.
        func arrived() async {
            var arrivals = asked.makeAsyncIterator()
            await arrivals.next()
        }

        /// Answers the ask being held: nil where it is accepted.
        func answer(_ refusal: String? = nil) {
            held?.resume(returning: refusal)
            held = nil
        }
    }

    /// The draft, sent, with the PDF the send kept in a folder of this case's own.
    private static func sentKeeping(_ bytes: Data, in root: URL) throws -> (draft: Draft, kept: DocumentReference) {
        let draft = try Self.draft()
        draft.shoot.shotUntil = ClockTime("20:00")
        draft.invoice.number = 1_123
        draft.invoice.recordSendState(.sent(route: .ovationSentIt, at: Self.noon))
        let kept = try DocumentStore(root: root).store(bytes, extension: "pdf")
        let message = SentMessage(kind: .invoice, recipients: ["booker@example.com"], copied: [], sentAt: Self.noon,
                                  subject: "Invoice 1123", gmailThreadID: "thread-1",
                                  messageID: "<m1@messages.example>", gmailMessageID: nil, document: kept, figures: nil)
        draft.context.insert(message)
        message.invoice = draft.invoice
        try draft.context.save()
        return (draft, kept)
    }

    /// FROM ROOTVIEW DOWN, as the writers are: the opener and the documents folder each
    /// travel by name through every layer, and a layer that forgets either draws a
    /// history whose Open PDF opens nothing.
    @Test("Open PDF hands the opener a verified copy and reads Opening until it answers, a PDF changed since the screen was read is said and never opened, and Try again opens it once it is put right")
    func openPDFReachesTheOpener() async throws {
        let root = URL.temporaryDirectory
            .appending(path: "ovation-shell-documents-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        // Bytes of this case's own, so the copy it opens is at a path nothing else writes.
        let bytes = Data("%PDF-1.7 \(UUID().uuidString)".utf8)
        defer {
            try? FileManager.default.removeItem(at: InvoiceHistory.openedCopies
                .appending(path: DocumentStore.hash(of: bytes) + ".pdf", directoryHint: .notDirectory))
        }
        let (draft, kept) = try Self.sentKeeping(bytes, in: root)
        let opened = OpenedFiles()
        let shell = try Self.shell(of: Self.window(
            draft, heard: Heard(), edits: InvoiceEditCommand(), spying: false, documents: root,
            openFile: { file in await opened.open(file) }))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }
        let screen = try await Self.open(draft, in: shell)
        let sent = try #require(screen.presenter.history.entries.first { $0.what == "Sent" })
        try #require(screen.presenter.pdfLines[sent.id] == .openPDF,
                     "the documents folder did not reach the screen, so there is no Open PDF to press")
        let open = try #require(screen.history?.openPDF, "the screen was given no way to open a PDF")

        /// What stands under the send on the screen the shell is drawing now.
        func stands(_ line: InvoiceHistory.PDFLine) async throws -> Bool {
            try await Self.eventually(in: shell) { screen in
                guard let screen, let history = screen.history else { return false }
                return history.pdfPresses.line(for: sent.id, atRest: screen.presenter.pdfLines[sent.id]) == line
            }
        }

        open(sent)
        await opened.handedAFile()
        #expect(try await stands(.opening), "a press the opener has not answered does not read Opening")
        open(sent)
        opened.answer()
        #expect(try await stands(.openPDF), "an opened PDF left its send reading Opening")
        #expect(opened.bytes == [bytes], "the opener was not handed the PDF that was kept, once")
        #expect(opened.files.first != DocumentStore(root: root).url(for: kept), "the kept file itself was handed out")

        let file = try #require(DocumentStore(root: root).url(for: kept))
        try Data("%PDF-1.7 changed since".utf8).write(to: file, options: .atomic)
        open(sent)
        let changed = "The PDF kept for this message has changed since it was sent, so it is not the one the client got."
        #expect(try await stands(.couldNotOpen(changed)),
                "the press on a changed PDF did not put its sentence where Open PDF was, with a way back under it")
        #expect(opened.files.count == 1, "a PDF that is not the one the client got was opened")

        // THE WAY BACK, through the shell: the file is put right, and the same press
        // that Try again makes takes the sentence down and opens it.
        try bytes.write(to: file, options: .atomic)
        open(sent)
        await opened.handedAFile()
        #expect(try await stands(.opening), "Try again left the refusal standing while it opened")
        opened.answer("This PDF is the one that was sent, but macOS could not open it: no application opens it.")
        #expect(try await stands(.couldNotOpen(
            "This PDF is the one that was sent, but macOS could not open it: no application opens it.")),
                "what the Mac said did not reach the screen")
        #expect(opened.bytes == [bytes, bytes])
    }

    /// THE ONE HOP NO SHELL TEST REACHES is the call to macOS itself, so what its
    /// answer comes to is driven here through a stand in for that call. Nothing is
    /// opened on the Mac that runs this.
    @Test("what macOS says when it cannot open a file becomes the press's sentence, and a file it opens says nothing")
    func whatTheMacSaysBecomesTheSentence() async {
        struct NoApplication: LocalizedError {
            var errorDescription: String? { "No application is set to open the file." }
        }
        let file = URL(filePath: "/nowhere/kept.pdf")
        var asked: [URL] = []

        let refused = await OvationApp.openWithTheMac(file, asking: { file, answered in
            asked.append(file)
            answered(NoApplication())
        })
        // Answered from another thread, as the workspace answers. A thread of its
        // own, because a block on a global queue never runs once the app under test
        // has used up its dispatch threads, and this case would wait on it forever.
        let opened = await OvationApp.openWithTheMac(file, asking: { file, answered in
            asked.append(file)
            Thread.detachNewThread { answered(nil) }
        })

        #expect(refused == "This PDF is the one that was sent, but macOS could not open it: "
            + "No application is set to open the file.")
        #expect(opened == nil)
        #expect(asked == [file, file])
    }

    @Test("with nothing to open a file with, the screen is given no Open PDF to press")
    func noOpenerNoOpenPDF() async throws {
        let root = URL.temporaryDirectory
            .appending(path: "ovation-shell-documents-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let (draft, _) = try Self.sentKeeping(Data("%PDF-1.7 as it went".utf8), in: root)
        let shell = try Self.shell(of: Self.window(draft, heard: Heard(), edits: InvoiceEditCommand(),
                                                   spying: false, documents: root))
        ViewHosting.host(view: shell)
        defer { ViewHosting.expel() }

        let screen = try await Self.open(draft, in: shell)

        #expect(screen.history != nil)
        #expect(screen.history?.openPDF == nil)
    }
}
