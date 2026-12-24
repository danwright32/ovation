// ovation#568 and ovation#482. The Clients screen, drawn: the names on the left,
// one client's page on the right (shape C of ovation#98).
//
// IT HOLDS NO STORE. Every write is a closure the shell hands it, which reaches an
// actor, and the page is re-derived from the store after the write lands (PRD
// 51l, L14). What it holds itself is what is open on the page and whether a write
// is in flight.
//
// IT NAMES CLIENTS ON SCREEN AND NOWHERE ELSE (docs/PRIVACY-FLOOR.md).
import AppKit
import SwiftData
import SwiftUI

struct ClientsView: View {
    let presenter: ClientsPresenter
    @Binding var selected: UUID?

    /// Recording a tax status, the same write the roster pass and the invoice
    /// screen use (`ClientTaxStatusWriter`). Nil where nothing can write, and then
    /// the value is drawn as a value with nothing to press.
    var writeTax: ((PersistentIdentifier, TaxStatus) async -> String?)?
    /// Recording the standing payment terms.
    var writeTerm: ((PersistentIdentifier, PaymentTerm) async -> String?)?
    /// Saying a shared address is correct.
    var acknowledgeShared: ((PersistentIdentifier) async -> String?)?
    /// Removing an address the client used before (PRD 38d). Nil where nothing
    /// can write, and then Remove is drawn with nothing to press.
    var removePastAddress: ((PersistentIdentifier, String) async -> String?)?
    /// Opening an invoice from its row in the client's history, on the invoice
    /// screen the invoice list opens (PRD 13c). Nil where nothing can open one,
    /// and then a row is its facts alone, with no chevron promising a way in.
    var open: ((PersistentIdentifier) -> Void)?
    var recordPayment: ((ClientsPresenter.Page) -> Void)?
    var draftAgain: ((PersistentIdentifier) async -> String?)?
    /// Where the client's page is scrolled, kept by the shell, which takes this
    /// screen down while an invoice opened from it is on screen (ovation#1022).
    var scroll: ClientPageScroll?
    /// What VoiceOver is told as something appears that moves no focus: the
    /// question, a write in flight, a refusal (L20). The app posts it; a test hears it.
    var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    /// What is open on the page. Starts from the caller's value so a test and the
    /// shot suite can draw the question state; the app starts it closed.
    @State var interaction = ClientPageInteraction()
    /// Which write is in flight, said beside the thing it changes (L608).
    @State private var saving: Saving?
    /// Why the last write did not land, said where it was pressed (L109).
    @State private var refused: String?
    @State private var refusedDraft: (invoice: PersistentIdentifier, said: String)?
    /// How wide the page is drawn, read back from layout, because an invoice row
    /// changes shape with the window (PRD 47c). Zero is unknown, not narrow.
    @State private var pageWidth: CGFloat = 0
    @State private var pagePosition = ScrollPosition()

    /// Lets a hosted test press through this view while it is on screen, the only
    /// way to reach what its `@State` does (see `Inspection`).
    let inspection = Inspection<Self>()

    enum Saving: Equatable { case tax, term, shared, pastAddress(String), draftAgain(PersistentIdentifier) }

    /// The names column, the design record's fixed 240.
    static let namesWidth = OvationWindow.clientNamesWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            HStack(spacing: 0) {
                names
                Divider().overlay(OvationPalette.rule)
                ScrollView {
                    if let page = presenter.page(for: selected) {
                        pageView(page)
                            .id(page.clientID)
                    }
                }
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { pageWidth = $0 }
                .scrollPosition($pagePosition)
                .onScrollGeometryChange(for: CGFloat.self,
                                        of: { $0.contentOffset.y + $0.contentInsets.top }) { _, down in
                    scroll?.offset = down
                }
                .onAppear { putTheScrollBack() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(OvationPalette.background)
        // A FRESH PAGE, FRESH STATE: a question asked about one client can never be
        // answered on another.
        .onChange(of: presenter.page(for: selected)?.clientID) { _, _ in
            interaction = ClientPageInteraction()
            refused = nil
            refusedDraft = nil
        }
        // SAID TO VOICEOVER AS IT APPEARS (L20): the question, a write in flight, and
        // a refusal, none of which move the focus on their own.
        .onChange(of: interaction.asking?.sentence) { _, said in
            if let said { announce(said) }
        }
        .onChange(of: interaction.removing) { _, address in
            let line = presenter.page(for: selected)?.usedBefore.first { $0.address == address }
            if let asked = line?.asking { announce(asked) }
        }
        .onChange(of: saving) { _, now in
            if case .draftAgain = now {
                announce(ClientInvoiceRows.draftingWord)
            } else if now != nil {
                announce("Saving")
            }
        }
        .onChange(of: refused) { _, said in
            if let said { announce(said) }
        }
        .onChange(of: refusedDraft?.said) { _, said in
            if let said { announce(said) }
        }
        .onReceive(inspection.notice) { inspection.visit(self, $0) }
        .ovationAppearance()
    }

    /// The page comes back scrolled where it was when the shell asks for it, coming
    /// back from an invoice opened here, and otherwise starts at the top as any
    /// scroll view built again does. The offset is left for the scroll itself to
    /// report, so it says where the page really is.
    private func putTheScrollBack() {
        guard let scroll else { return }
        scroll.offset = 0
        guard let down = scroll.pending else { return }
        scroll.pending = nil
        pagePosition.scrollTo(y: down)
    }

    // MARK: the bar across the top

    private var toolbar: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(Destination.clients.title)
                .typeStyle(.pageTitle)
                .foregroundStyle(OvationPalette.ink)
            Spacer()
            Text(presenter.count == 1 ? "1 client" : "\(presenter.count) clients")
                .typeFace(.small)
                .foregroundStyle(OvationPalette.quiet)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(OvationPalette.rule).frame(height: 1) }
    }

    // MARK: the names

    private var names: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(presenter.rows) { row in
                    nameRow(row)
                }
            }
        }
        .frame(width: Self.namesWidth)
    }

    private func nameRow(_ row: ClientsPresenter.NameRow) -> some View {
        let isHere = row.clientID == presenter.page(for: selected)?.clientID
        let held = presenter.heldFigure(on: row, selected: selected)
        return Button {
            selected = row.clientID
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.name)
                    .typeFace(isHere ? .itemStrong : .item)
                    .foregroundStyle(OvationPalette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if let held {
                    Text(held)
                        .typeFace(.figureNote)
                        .foregroundStyle(OvationPalette.soft)
                        .fixedSize()
                }
            }
            .padding(.leading, 24)
            .padding(.trailing, 16)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHere ? OvationPalette.selection : Color.clear)
            // A RULE DRAWN AS A RECTANGLE, never a Divider: a Divider takes its
            // direction from the stack it lands in, and in this row's HStack it drew
            // a vertical line through every name (seen in the first capture).
            .overlay(alignment: .bottom) {
                Rectangle().fill(OvationPalette.ruleSoft).frame(height: 1)
            }
        }
        .buttonStyle(WholeTarget())
        .accessibilityLabel(held.map { "\(row.name), holding \($0)" } ?? row.name)
        .accessibilityAddTraits(isHere ? [.isButton, .isSelected] : [.isButton])
    }

    // MARK: one client

    private func pageView(_ page: ClientsPresenter.Page) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(page.name)
                    .typeStyle(.headName)
                    .foregroundStyle(OvationPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let recordPayment {
                    ActionWord(word: "Record a payment", style: .detail, press: { recordPayment(page) })
                        .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                fact("Invoices go to") { goesTo(page) }
                if page.addressProblem != nil || page.recipients != nil {
                    fact("") {
                        Text(page.addressProblem ?? page.recipients ?? "")
                            .foregroundStyle(OvationPalette.faint)
                    }
                }
                if !page.usedBefore.isEmpty {
                    usedBefore(page)
                }
                if let bookedBy = page.bookedBy {
                    fact("Booked by") { Text(bookedBy).foregroundStyle(OvationPalette.ink) }
                }
                fact("Sales tax") { taxValue(page) }
                fact("Payment terms") { termValue(page) }
            }

            if let refused {
                Text(refused)
                    .typeFace(.detail)
                    .foregroundStyle(OvationPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let question = interaction.asking {
                taxQuestion(question, on: page)
            }

            if page.sharedAddressAsks {
                sharedAddress(page)
            }

            if page.held != nil || page.referral != nil {
                money(page)
            }

            if !page.invoices.isEmpty {
                invoices(page)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func fact(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        ClientFact(label: label, value: value)
    }

    @ViewBuilder
    private func goesTo(_ page: ClientsPresenter.Page) -> some View {
        if let value = page.goesTo {
            if page.addressProblem != nil {
                // The record's `.field.bad`: the value as it is, boxed, quiet.
                Text(value)
                    .typeFace(.figureSmall)
                    .foregroundStyle(OvationPalette.quiet)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(OvationPalette.quiet))
            } else {
                Text(value)
                    .foregroundStyle(OvationPalette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        } else {
            Text("Nothing recorded").foregroundStyle(OvationPalette.faint)
        }
    }

    // MARK: addresses used before (ovation#1055, PRD 38d, 38e)

    /// The addresses the client used before, each with its Remove, which asks first
    /// in its line (`ClientUsedBefore`), so only the second Remove writes.
    private func usedBefore(_ page: ClientsPresenter.Page) -> some View {
        var savingAddress: String?
        if case .pastAddress(let address) = saving { savingAddress = address }
        return ClientUsedBefore(
            lines: page.usedBefore, removing: interaction.removing, saving: savingAddress,
            pressRemove: removePastAddress == nil || saving != nil ? nil : { address in
                interaction.pressRemove(address)
                refused = nil
            },
            confirm: removePress(on: page),
            keep: { interaction.keepAddress() })
    }

    /// The second Remove: the write, with Saving on the line until it lands.
    private func removePress(on page: ClientsPresenter.Page) -> (() -> Void)? {
        guard let removePastAddress, saving == nil else { return nil }
        return {
            guard let address = interaction.confirmRemove() else { return }
            saving = .pastAddress(address)
            refused = nil
            Task {
                refused = await removePastAddress(page.storeID, address)
                saving = nil
            }
        }
    }

    // MARK: the sales tax, corrected here (ovation#482, PRD 51j1)

    /// THE VALUE IS THE CONTROL (Dan, 2026-09-26, "Follow the terms precedent"):
    /// pressing it opens the tax chip pair beside it, the invoice's chip (PRD 5a2).
    @ViewBuilder
    private func taxValue(_ page: ClientsPresenter.Page) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ValueButton(says: page.taxSaid, isAbsent: page.taxStatus == .neverRecorded,
                        isOpen: interaction.taxIsOpen, openSaid: "Answers showing",
                        press: writeTax == nil || saving != nil ? nil : {
                            interaction.pressTaxValue()
                            refused = nil
                        },
                        spoken: "Sales tax, \(page.taxSaid)")
            if interaction.taxIsOpen {
                TaxAnswerChips(answers: TaxStatus.answers) { answer in
                    if let now = interaction.pressAnswer(answer, on: page) {
                        record(now, on: page)
                    }
                }
            }
            if saving == .tax { Self.savingWord }
        }
    }

    /// Before a recorded status changes, Ovation says how many sent invoices were
    /// charged under it. The sentence and its two words are the design record's
    /// drafting, approved by Dan on 2026-09-27 (ovation#600).
    private func taxQuestion(_ question: ClientsPresenter.TaxQuestion,
                             on page: ClientsPresenter.Page) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.sentence)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.soft)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                ActionWord(word: question.change, style: .detail, press: {
                    if let status = interaction.change() { record(status, on: page) }
                })
                ActionWord(word: question.keep, style: .detail, press: { interaction.keep() })
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OvationPalette.sunk)
        .overlay(Rectangle().stroke(OvationPalette.rule))
    }

    private func record(_ status: TaxStatus, on page: ClientsPresenter.Page) {
        guard let writeTax else { return }
        saving = .tax
        refused = nil
        Task {
            refused = await writeTax(page.storeID, status)
            saving = nil
        }
    }

    // MARK: the standing payment terms (PRD 51j)

    /// The payment terms as the one list draws them. Static so a test can open it
    /// with nothing in it: it hangs in a popover, which no view tree test reaches.
    /// `PaymentTerms.all` is a fixed list, so the sentence is never drawn today.
    static func termList(_ rows: [PopupList.Choice],
                         choose: @escaping (PopupList.Choice) -> Void) -> some View {
        PopupList(choices: rows,
                  whenEmpty: .init(says: "There are no payment terms to choose from."),
                  choose: choose)
    }

    @ViewBuilder
    private func termValue(_ page: ClientsPresenter.Page) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ValueButton(says: page.paymentTerm.says, isAbsent: false,
                        isOpen: interaction.termsAreOpen, openSaid: "Terms showing",
                        press: writeTerm == nil || saving != nil ? nil : {
                            interaction.termsAreOpen.toggle()
                            refused = nil
                        },
                        spoken: "Payment terms, \(page.paymentTerm.says)")
                .popover(isPresented: $interaction.termsAreOpen, arrowEdge: .bottom) {
                    Self.termList(PaymentTerms.all.map {
                        PopupList.Choice(id: $0.says, says: $0.says,
                                         isCurrent: $0 == page.paymentTerm)
                    }, choose: { choice in
                        interaction.termsAreOpen = false
                        // Found back by the term's own words, never by position (L237).
                        guard let term = PaymentTerms.all.first(where: { $0.says == choice.id }),
                              term != page.paymentTerm, let writeTerm else { return }
                        saving = .term
                        Task {
                            refused = await writeTerm(page.storeID, term)
                            saving = nil
                        }
                    })
                }
            if saving == .term { Self.savingWord }
        }
    }

    /// Said beside the thing a write in flight changes.
    static var savingWord: some View {
        Text("Saving")
            .typeFace(.small)
            .foregroundStyle(OvationPalette.quiet)
    }

    // MARK: a shared address (PRD 38c)

    private func sharedAddress(_ page: ClientsPresenter.Page) -> some View {
        SharedAddressNotice(said: page.sharedSaid, open: { selected = $0 }) {
            if saving == .shared {
                Self.savingWord
            } else {
                ActionWord(word: "That is correct", style: .detail,
                           press: acknowledgeShared == nil || saving != nil ? nil : {
                               guard let acknowledgeShared else { return }
                               saving = .shared
                               refused = nil
                               Task {
                                   refused = await acknowledgeShared(page.storeID)
                                   saving = nil
                               }
                           })
            }
        }
    }

    // MARK: the two balances (PRD 14f, 14l)

    /// TWO BOXES, TOLD APART BY THEIR FIGURES: the money face for dollars and the
    /// body face for hours (round A). A row holding one box keeps the two box
    /// geometry, so the row does not change shape with its contents.
    private func money(_ page: ClientsPresenter.Page) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let held = page.held {
                box(label: "Money held") {
                    Text(held)
                        .typeFace(.figureLarge)
                        .foregroundStyle(OvationPalette.ink)
                    if let said = page.heldSaid { note(said) }
                    ForEach(Array(page.arrivals.enumerated()), id: \.offset) { _, arrival in
                        HStack(alignment: .firstTextBaseline) {
                            note(arrival.words)
                            Spacer(minLength: 10)
                            Text(arrival.amount)
                                .typeFace(.figureNote)
                                .foregroundStyle(OvationPalette.faint)
                        }
                    }
                }
            }
            if let referral = page.referral {
                box(label: "Referral credit") {
                    Text(referral)
                        .typeFace(.largeWord)
                        .foregroundStyle(OvationPalette.ink)
                    note("Earned by referring. Comes off an invoice in its own block above the subtotal")
                }
            }
            if page.held == nil || page.referral == nil {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    private func box(label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .typeFace(.label)
                .textCase(.uppercase)
                .kerning(1.2)
                .foregroundStyle(OvationPalette.faint)
            content()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OvationPalette.sunk)
        .overlay(Rectangle().stroke(OvationPalette.rule))
    }

    private func note(_ said: String) -> some View {
        Text(said)
            .typeFace(.note)
            .foregroundStyle(OvationPalette.faint)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: the invoices

    /// BELOW A 1020 POINT WINDOW THE SHOOT TAKES A LINE OF ITS OWN (Dan,
    /// 2026-09-26, ovation#110 round 2, PRD 47c), at this list's own width.
    private var shootUnderneath: Bool {
        pageWidth > 0 && OvationWindow.putsClientShootUnderneath(pageWidth: pageWidth)
    }

    private func invoices(_ page: ClientsPresenter.Page) -> some View {
        VStack(alignment: .leading, spacing: ClientInvoiceRows.gap) {
            Text("Invoices")
                .typeFace(.label)
                .textCase(.uppercase)
                .kerning(1.3)
                .foregroundStyle(OvationPalette.faint)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(OvationPalette.rule).frame(height: 1) }
            ClientInvoiceRows(lines: page.invoices, shootUnderneath: shootUnderneath, open: open,
                              draftAgain: draftAgain == nil || saving != nil ? nil : { draftItAgain($0) },
                              drafting: drafting, refused: refusedDraft)
        }
    }

    private var drafting: PersistentIdentifier? {
        guard case .draftAgain(let invoice) = saving else { return nil }
        return invoice
    }

    private func draftItAgain(_ invoice: PersistentIdentifier) {
        guard let draftAgain, saving == nil else { return }
        saving = .draftAgain(invoice)
        refusedDraft = nil
        Task {
            let refusal = await draftAgain(invoice)
            saving = nil
            refusedDraft = refusal.map { (invoice, $0) }
            if refusal == nil { announce("Drafted again") }
        }
    }
}

/// A client's invoices, one row each, and each row the control that opens its
/// invoice (PRD 13c, docs/design/settled/client-history.html).
///
/// THE CHEVRON IS WHAT SHOWS AT REST THAT A ROW OPENS, and it is drawn only where
/// pressing does something: with nothing to open, a row is its facts alone.
///
/// Its own view so the design score draws the rows the Clients screen draws.
struct ClientInvoiceRows: View {
    let lines: [ClientsPresenter.InvoiceLine]
    /// Whether each shoot takes a line of its own above its figures (PRD 47c).
    let shootUnderneath: Bool
    let open: ((PersistentIdentifier) -> Void)?
    static let draftingWord = "Drafting"
    var draftAgain: ((PersistentIdentifier) -> Void)?
    var drafting: PersistentIdentifier?
    var refused: (invoice: PersistentIdentifier, said: String)?

    private enum Column {
        static let number: CGFloat = 44
        static let date: CGFloat = 120
        static let amount: CGFloat = 92
        static let status: CGFloat = 108
        static let chevron: CGFloat = 14
        static let gap: CGFloat = 12
    }

    /// The mark that closes a row that opens, the one macOS lists use for a row
    /// that goes somewhere.
    static let chevron = "\u{203A}"
    /// The tint under a row the pointer is on, the settled design's 5% of the
    /// accent.
    static let pointedAt = OvationPalette.accent.opacity(0.05)
    /// The focus ring, the settled design's `outline: 2px; outline-offset: -2px`,
    /// which is 2 points of the accent just inside the row's edge.
    static let focusRingWidth: CGFloat = 2

    /// How far apart the rows stand, and the first of them under its heading: the
    /// settled design's `gap: 16px`.
    static let gap: CGFloat = 16
    /// The line a row's words stand centered in, the settled design's 20.92 point
    /// line box on whole points. With 7 points over and under it and the rule's
    /// one, a row is 36 points.
    private static let lineHeight: CGFloat = 21

    var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(lines) { line in
                if line.deletedBooking != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        row(line, opens: false)
                        if let refused, refused.invoice == line.invoiceID {
                            Text(refused.said)
                                .typeFace(.detail)
                                .foregroundStyle(OvationPalette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .contain)
                } else if let open {
                    Button { open(line.invoiceID) } label: { row(line, opens: true) }
                        .buttonStyle(OpensItsInvoice())
                        // ONE RING. The style draws the design's own inside the
                        // row, and the system's would be a second around it.
                        .focusEffectDisabled()
                        .accessibilityLabel(line.openLabel)
                        .accessibilityValue(line.openValue)
                } else {
                    row(line, opens: false)
                        .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func row(_ line: ClientsPresenter.InvoiceLine, opens: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if shootUnderneath {
                // THE CHEVRON ENDS THE SHOOT'S LINE HERE, where the room it takes
                // comes off a name that already shortens. The figures beneath fill
                // the half screen's width, and a chevron after the status there
                // would cut the date.
                HStack(alignment: .firstTextBaseline, spacing: Column.gap) {
                    shoot(line).frame(maxWidth: .infinity, alignment: .leading)
                    if opens { chevron }
                }
                narrowFigures(line)
            } else {
                wideFigures(line, opens: opens)
            }
        }
        .frame(minHeight: Self.lineHeight)
        .padding(.vertical, 7)
        // THE RULE HAS A POINT OF ITS OWN under the padding, as the design's
        // border has, where an overlay alone would draw it inside the padding.
        .padding(.bottom, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(OvationPalette.ruleSoft).frame(height: 1) }
    }

    /// Under the shoot, at the half screen: the date at its own width and the room
    /// after it, so no date is ever cut (the fixed columns cut "14 Nov 2026" at 860
    /// in the second capture).
    private func narrowFigures(_ line: ClientsPresenter.InvoiceLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Column.gap) {
            number(line).frame(width: Column.number, alignment: .leading)
            figure(line.date).fixedSize()
            Spacer(minLength: 0)
            // FIXED ON THE RIGHT, so the amounts still stand in one column down the
            // list; a little narrower than the wide row's, which is what makes room.
            amount(line).frame(width: 84, alignment: .trailing)
            status(line).frame(width: 100, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func amount(_ line: ClientsPresenter.InvoiceLine) -> some View {
        if line.deletedBooking != nil {
            Text(line.amount)
                .typeFace(.body)
                .foregroundStyle(OvationPalette.faint)
                .fixedSize()
                .frame(height: 0)
        } else {
            Text(line.amount)
                .typeFace(.figureStrong)
                .foregroundStyle(OvationPalette.ink)
        }
    }

    @ViewBuilder
    private func status(_ line: ClientsPresenter.InvoiceLine) -> some View {
        if line.deletedBooking == .mayBeDraftedAgain, drafting != line.invoiceID {
            ActionWord(word: ClientsPresenter.InvoiceLine.draftAgain, style: .detail,
                       press: draftAgain.map { again in { again(line.invoiceID) } },
                       spoken: line.draftAgainLabel)
        } else {
            Text(drafting == line.invoiceID ? Self.draftingWord : line.status)
                .typeFace(.detail)
                .foregroundStyle(OvationPalette.faint)
                .lineLimit(1)
        }
    }

    private func wideFigures(_ line: ClientsPresenter.InvoiceLine, opens: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Column.gap) {
            number(line).frame(width: Column.number, alignment: .leading)
            shoot(line).frame(maxWidth: .infinity, alignment: .leading)
            figure(line.date).frame(width: Column.date, alignment: .leading)
            amount(line).frame(width: Column.amount, alignment: .trailing)
            status(line).frame(width: Column.status, alignment: .trailing)
            if opens {
                chevron
            } else if open != nil {
                Color.clear.frame(width: Column.chevron, height: 0)
            }
        }
    }

    /// NO HEIGHT OF ITS OWN, so a row that opens stands exactly as tall as the row
    /// did before it opened anything: the mark is set larger than the words
    /// beside it and would otherwise push every row apart. It still sits on their
    /// baseline, which the frame hands on from the mark inside it.
    private var chevron: some View {
        Text(Self.chevron)
            .typeFace(.mark)
            .foregroundStyle(OvationPalette.faint)
            .fixedSize()
            .frame(width: Column.chevron, height: 0, alignment: .trailing)
            .accessibilityHidden(true)
    }

    private func shoot(_ line: ClientsPresenter.InvoiceLine) -> some View {
        Text(line.shoot)
            .typeFace(.row)
            .foregroundStyle(OvationPalette.ink)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private func number(_ line: ClientsPresenter.InvoiceLine) -> some View {
        figure(line.number, ink: line.deletedBooking == nil ? OvationPalette.soft : OvationPalette.faint)
    }

    private func figure(_ said: String, ink: Color = OvationPalette.soft) -> some View {
        Text(said)
            .typeFace(.figureDetail)
            .foregroundStyle(ink)
            .lineLimit(1)
    }
}

/// A client's invoice row as a control: the whole row takes the press, is tinted
/// while the pointer is on it and ringed while it holds the keyboard.
private struct OpensItsInvoice: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .background(hovering || configuration.isPressed
                            ? ClientInvoiceRows.pointedAt : Color.clear)
                .overlay(
                    Rectangle()
                        .strokeBorder(OvationPalette.accent, lineWidth: ClientInvoiceRows.focusRingWidth)
                        .opacity(focused ? 1 : 0)
                )
                // The row is mostly clear, and a button answers only where its
                // label paints, so the whole row is named as what takes the press.
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// The shared address notice (PRD 38c): who else is on the address, and the
/// answer. Its own view so a test can draw it at the width the page gives it.
///
/// THE OTHER CLIENT IS NAMED, every one of them (ovation#616, L131), so "That is
/// correct" is said about somebody Dan can see. Each name is the product's word
/// that is a control and opens that client, because a notice naming a record so
/// he can act on it carries the way there (L80).
///
/// THE SENTENCE WRAPS, AND THE ANSWER NEVER MOVES OFF THE NOTICE. The words are
/// laid out by `WordFlow` in whatever width is left beside the answer, which keeps
/// its own ideal size, so three long names at the 860 point window take more lines
/// rather than cutting a name or pushing the answer out of view (review of
/// ovation#616, L606).
struct SharedAddressNotice<Answer: View>: View {
    let said: [ClientsPresenter.SharedName]
    let open: (UUID) -> Void
    @ViewBuilder let answer: () -> Answer
    /// Where each name and the answer were drawn, in the notice's own space, keyed
    /// by the client's id or as the answer. Nil in the app; a test reads it to prove
    /// no name is cut short and the answer stays on the notice (L606).
    var placed: ((SharedAddressNoticePart, CGRect) -> Void)?

    private static var space: String { "shared address notice" }
    static var style: OvationType { SharedAddressNoticeMetrics.style }
    static var wordSpace: CGFloat { SharedAddressNoticeMetrics.wordSpace }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            WordFlow(wordSpacing: Self.wordSpace) {
                ForEach(said) { named in
                    // SPOKEN WITH ITS CLAUSE, and the plain words below hidden, so a
                    // screen reader hears the sentence once, whole, instead of the
                    // separate words it is laid out in (review of ovation#616, L20,
                    // L577). Each name is still its own button.
                    ActionWord(word: named.sharer.name, style: Self.style,
                               press: { open(named.sharer.clientID) }, spoken: named.spoken)
                        .fixedSize()
                        .modifier(ReportsPlacement(key: .name(named.sharer.clientID),
                                                   in: Self.space, to: placed))
                    ForEach(Array(Self.words(after: named).enumerated()), id: \.offset) { _, word in
                        Text(word.text)
                            .typeFace(Self.style)
                            .foregroundStyle(OvationPalette.soft)
                            .fixedSize()
                            .accessibilityHidden(true)
                            .joinsPreviousWord(word.joins)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            answer()
                .fixedSize()
                .modifier(ReportsPlacement(key: .answer, in: Self.space, to: placed))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(OvationPalette.sunk)
        .overlay(Rectangle().stroke(OvationPalette.rule))
        .coordinateSpace(name: Self.space)
    }

    /// The words after a name, each its own view so the sentence can wrap between
    /// them. A comma belongs to the name before it.
    static func words(after named: ClientsPresenter.SharedName) -> [(text: String, joins: Bool)] {
        let parts = named.after.split(separator: " ").map(String.init)
        return parts.map { part in (part, part == ",") }
    }
}

/// One part of the shared address notice whose placement a test can ask about.
///
/// A NAME IS KEYED BY ITS CLIENT, never by the words (ovation#665): two clients
/// on one address can carry the same name, and keyed by it the second's placement
/// overwrote the first's.
enum SharedAddressNoticePart: Hashable {
    case name(UUID)
    case answer
}

enum SharedAddressNoticeMetrics {
    static let style: OvationType = .body
    static let wordSpace: CGFloat = style.spaceWidth
}

/// Reports where a view was drawn, in a named space, to a test that asked; with
/// nobody asking it adds nothing, so the app pays nothing for the test's seam
/// (review of #644).
struct ReportsPlacement<Key>: ViewModifier {
    let key: Key
    let space: String
    let report: ((Key, CGRect) -> Void)?

    init(key: Key, in space: String, to report: ((Key, CGRect) -> Void)?) {
        self.key = key
        self.space = space
        self.report = report
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if let report {
            content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(space)) }) {
                report(key, $0)
            }
        } else {
            content
        }
    }
}

/// Round D's treatment for a value that is a control: the value itself, in a
/// quiet ruled box, drawn the same for the Sales tax and the Payment terms so the
/// two read as one kind of thing (docs/design/clients.html `.termbtn, .taxval`).
/// With nothing to press it is drawn as the value alone.
private struct ValueButton: View {
    let says: String
    let isAbsent: Bool
    let isOpen: Bool
    /// What VoiceOver hears as the value's state while what it opens is showing.
    let openSaid: String
    let press: (() -> Void)?
    let spoken: String

    var body: some View {
        if let press {
            Button(action: press) {
                Text(says)
                    .typeFace(.row)
                    .foregroundStyle(isAbsent ? OvationPalette.faint : OvationPalette.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(OvationPalette.sunk))
                    .overlay(RoundedRectangle(cornerRadius: 4)
                        .stroke(isOpen ? OvationPalette.accent : OvationPalette.rule))
            }
            .buttonStyle(WholeTarget(RoundedRectangle(cornerRadius: 4)))
            .accessibilityLabel(spoken)
            // WHETHER IT IS OPEN, said (review of ovation#600, L20): the answers or
            // terms appearing beside it are otherwise silent to a screen reader.
            .accessibilityValue(isOpen ? openSaid : "Closed")
            .accessibilityAddTraits(.isButton)
        } else {
            Text(says)
                .typeFace(.row)
                .foregroundStyle(isAbsent ? OvationPalette.faint : OvationPalette.ink)
        }
    }
}
