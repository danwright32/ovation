// ovation#49 and ovation#451. Where the invoice list comes from, and how it stays
// true.
//
// IT IS THE SCREEN THE APP OPENS ON. `RosterLaunch` already selects `.invoices`
// whenever the roster has nothing to ask (and since ovation#298 it never has), so
// this is what Dan sees when he opens Ovation.
//
// WHY THE BUILD AND THE RE-READ ARE ONE THING. This began as `InvoiceListLaunch`,
// which built the list once inside the launch and had no way to be asked again.
// Adding a second entry point for re-reading would have been two pieces of code
// deriving one screen, which is the shape where a change lands in one of them and
// the other goes on answering (L370, L107). So there is one derivation, run at
// launch and run again on every write, and the launch is simply its first read.
//
// A FAILED READ IS ITS OWN PROBLEM, never an empty list. An invoice list drawn
// empty because the fetch threw is indistinguishable from one empty because
// everything is paid, and this screen's empty state says exactly that everything
// is paid (L10, L215). So a read either produces a list or raises a problem and
// produces nothing.
//
// AND A FAILED RE-READ DOES NOT KEEP THE LAST GOOD ANSWER EITHER. A stale list of
// rows that may no longer exist, drawn exactly like a current one, is ovation#451
// wearing a different hat.
//
// BOTH DERIVED FIGURES COME OUT OF ONE READ, by construction rather than by
// anybody remembering. The list and PRD 46b's held money line used to be two
// separate pieces of state on `OvationApp` built from two separate fetches, which
// is precisely the shape where one is rebuilt and the other is left behind,
// reading correctly formed and wrong.
//
// A FRESH CONTEXT EVERY READ, and that is measured rather than preferred.
// `SwiftDataBehaviourTests` records that two contexts over one container do not
// merge, that a settled context CAN see another's write by fetching again, and
// that a DIRTY one CANNOT: a context with one unsaved edit on it reads the old
// value. The launch's context is shared with the roster, which saves through it,
// so re-reading there would be correct only while nobody was working. A context
// made for one read and thrown away has nothing unsaved by construction, and the
// probe confirms it sees the write at the instant the notice arrives.
//
// IT NEVER WRITES, which is what makes a second context safe here at all. The
// rule the shared context exists for (ovation#84, ovation#133) is about a fetch
// and a SAVE through two contexts being two writers. This one only ever fetches.
import Foundation
import SwiftData

extension ProblemKind {
    /// Raised when the store opened but something an invoice screen needs could
    /// not be read out of it: the invoice list, the one invoice a screen opens,
    /// the service types its lines are added as, or the clients a draft made from
    /// scratch chooses from. Each has its own subject and a sentence that says
    /// which.
    ///
    /// ITS OWN KIND rather than the roster's, because the two failures need
    /// different sentences: one means no invoice can be sent, the other means the
    /// screen Dan works from cannot be drawn at all (L11).
    ///
    /// DECLARED ON THE KIND rather than on `InvoiceListSource` (ovation#99), where
    /// it was isolated to the main actor with the class, so the rail foot's table
    /// of short names, which every kind is in, could not name it.
    static let invoicesUnreadable = ProblemKind("invoices.unreadable")
}

@MainActor
@Observable
final class InvoiceListSource {

    /// Every invoice and every client, read together.
    ///
    /// ONE CLOSURE RATHER THAN TWO, so both halves necessarily come from one read
    /// at one instant. Two closures would let a caller give each its own context
    /// and read the store at two different moments, and the held money band is a
    /// fact about a client's whole set of invoices (PRD 14j, 46d), so the two
    /// disagreeing is a band with the wrong rows in it.
    typealias Read = () throws -> (invoices: [Invoice], clients: [Client])

    /// The list, or nil where it could not be read. Never an empty list standing
    /// for a failure.
    private(set) var list: InvoiceListPresenter?

    /// What Ovation is holding across every client, or nil where it holds nothing
    /// (PRD 46b: a quantity of nothing is not drawn).
    private(set) var heldMoney: String?

    /// The Clients screen (ovation#568), or nil where the store could not be read.
    ///
    /// DERIVED FROM THE SAME READ AS THE HELD MONEY LINE, because PRD 46b sums that
    /// line "from the same list the Clients screen draws its money boxes from", and
    /// a second read would be a second definition that drifts (L107). Re-derived on
    /// every committed write for the reason the list is, so a tax status corrected
    /// on a client's page reaches the page, the invoice list and every open invoice
    /// together (L14).
    private(set) var clients: ClientsPresenter?

    /// ovation#449. What the invoice list is being searched for, kept here because
    /// this outlives every list it builds, including through a read that failed.
    private var query = ""

    private let read: Read
    /// The store a screen is read from, where there is one at all. Nil under
    /// the closure based initialiser, which a test drives without one.
    private let readingFrom: ModelContainer?
    /// The subjects a screen's failed reads are raised under, one each, because
    /// `ProblemsStore.raise` overwrites the sentence of a kind and subject already
    /// open. The list's own failed read has none.
    private static let invoiceSubject = "invoice-screen-invoice"
    private static let serviceTypesSubject = "invoice-screen-service-types"
    private static let clientsSubject = "invoice-screen-clients"

    /// How a screen's invoice is found, read out of a reader.
    private let readInvoices: (ModelContext) throws -> [Invoice]
    /// How the service types a screen adds lines as are read out of a reader.
    private let readServiceTypes: (ModelContext) throws -> [ServiceType]
    /// How the clients a screen chooses from are read out of a reader.
    private let readClients: (ModelContext) throws -> [Client]
    private let problems: ProblemsStore
    /// What each kept PDF came to when last verified, kept across every reading of
    /// every invoice, because a screen is read again after each write and a kept
    /// PDF that looks untouched need not be read and hashed again for it.
    private let keptPDFs = InvoiceHistory.KeptPDFVerdicts()
    private let now: () -> Date
    private let sendsUnderWay: SendsUnderWay
    private let sentMatch: SentMatchPasses
    /// The address Dan's sends are from, or nil where it is not known.
    private let sendingAddress: () -> String?
    private var notices: StoreWriteNotices?
    private var following: [Following] = []
    private var foundWhenLastRead: Set<FoundNotRecorded.Named> = []

    /// - Parameters:
    ///   - read: the store, read whole.
    ///   - problems: where a failed read is reported.
    ///   - now: read at EVERY read rather than captured once. The bands are
    ///     decided against a day (PRD 46), so an app left open overnight would go
    ///     on banding against the day it was opened and an invoice would fall due
    ///     with the screen never saying so (L175, L74).
    ///   - sendingAddress: the address Dan's sends are from, which the Clients
    ///     screen names on a client's address used before (PRD 38e). Read at every
    ///     read, as `now` is, so a sending settings file written while the app is
    ///     open is seen at the next write.
    ///   - readInvoices, readServiceTypes, readClients: parameters only so a test
    ///     can make one of a screen's reads fail, which a real store cannot be
    ///     asked to do.
    init(read: @escaping Read, problems: ProblemsStore, sendsUnderWay: SendsUnderWay, sentMatch: SentMatchPasses,
         now: @escaping () -> Date,
         sendingAddress: @escaping () -> String? = { nil },
         readingFrom: ModelContainer? = nil,
         readInvoices: @escaping (ModelContext) throws -> [Invoice]
             = { try $0.fetch(FetchDescriptor<Invoice>()) },
         readServiceTypes: @escaping (ModelContext) throws -> [ServiceType]
             = { try $0.fetch(FetchDescriptor<ServiceType>()) },
         readClients: @escaping (ModelContext) throws -> [Client]
             = { try $0.fetch(FetchDescriptor<Client>()) }) {
        self.read = read
        self.readingFrom = readingFrom
        self.readInvoices = readInvoices
        self.readServiceTypes = readServiceTypes
        self.readClients = readClients
        self.problems = problems
        self.sendsUnderWay = sendsUnderWay
        self.sentMatch = sentMatch
        self.now = now
        self.sendingAddress = sendingAddress
        reread()
    }

    /// Over a real store, listening for its writes.
    ///
    /// THE LISTENING IS NOT OPTIONAL AND NOT THE CALLER'S JOB. A source over a
    /// store that did not re-read is the defect ovation#451 is, so there is no way
    /// to make one (L621).
    convenience init(
        over container: ModelContainer,
        problems: ProblemsStore,
        sendsUnderWay: SendsUnderWay,
        sentMatch: SentMatchPasses,
        now: @escaping () -> Date,
        sendingAddress: @escaping () -> String? = { nil }
    ) {
        self.init(
            read: {
                try container.reading { reader in
                    (invoices: try reader.fetch(FetchDescriptor<Invoice>()),
                     clients: try reader.fetch(FetchDescriptor<Client>()))
                }
            },
            problems: problems,
            sendsUnderWay: sendsUnderWay,
            sentMatch: sentMatch,
            now: now,
            sendingAddress: sendingAddress,
            readingFrom: container)
        notices = StoreWriteNotices(container: container) { [weak self] in
            self?.reread()
        }
        followTheSends()
    }

    func followTheSends() {
        following = [
            Following({ [sendsUnderWay] in _ = sendsUnderWay.invoices }) { [weak self] in self?.reread() },
            Following({ [sentMatch] in _ = sentMatch.passed }) { [weak self] in self?.reread() },
            Following({ [problems] in _ = problems.open }) { [weak self] in
                guard let self, problems.open.sendsFoundNotRecorded != foundWhenLastRead else { return }
                reread()
            },
        ]
    }

    /// Reads the store and derives both figures again.
    func reread() {
        let moment = now()
        foundWhenLastRead = problems.open.sendsFoundNotRecorded
        let store: (invoices: [Invoice], clients: [Client])
        do {
            store = try read()
        } catch {
            // BOTH FIGURES GO, and the held money one cannot be read as "holds
            // nothing" although nil is also what that means (L10, L11). `ShellView`
            // draws the held money line only INSIDE the list, so a nil list replaces
            // the whole surface with the could-not-be-read state and the figure is
            // not on screen at all to be misread.
            list = nil
            heldMoney = nil
            clients = nil
            _ = problems.raise(
                kind: .invoicesUnreadable,
                subject: nil,
                sentence: "Ovation opened its database but could not read the invoices out "
                    + "of it: \(error). The invoice list is the only way to reach an invoice, "
                    + "so until this is fixed nothing can be sent, chased or marked paid.",
                // Every committed write re-reads, and the list itself shows it could
                // not be read, so a repeat updates the notice without showing it again.
                now: moment, ifOpenAndRead: .updateQuietly)
            return
        }

        // HELD MONEY IS SUMMED FROM THE SAME PLACE THE CLIENTS SCREEN SUMS IT
        // (PRD 46b), never written beside it, because a second copy of a figure a
        // screen computes is a second definition of it (L107).
        //
        // READ OFF THE CLIENTS rather than off the invoices, because a client
        // holding money with no invoice at all is a real state (PRD 46e) and
        // reading the clients through the invoices would silently exclude them.
        var held: [Client: Money] = [:]
        for client in store.clients where client.moneyHeld > .zero {
            held[client] = client.moneyHeld
        }

        // THE SEARCH IS HANDED ON (ovation#449). The list is built again on every
        // write, and a search that cleared itself whenever a payment was recorded
        // would bring the whole list back under the words still in the field. It
        // is kept HERE rather than read off the old list, because a failed read
        // leaves no old list to read it from (L14).
        let made = InvoiceListPresenter(invoices: store.invoices, heldMoney: held,
                                        today: .stamping(moment), sendsUnderWay: sendsUnderWay.invoices,
                                        foundNotRecorded: Set(foundWhenLastRead.filter { $0.email == .invoice }.map(\.id)))
        made.query = query
        made.queryChanged = { [weak self] words in self?.query = words }
        list = made
        heldMoney = Self.heldMoneyLine(store.clients)
        clients = ClientsPresenter(clients: store.clients, sendingAddress: sendingAddress())

        // A READ THAT WORKED IS PROOF THE INVOICES ARE READABLE, which is the whole
        // of what the notice claimed. It is settled here for the same reason the
        // launch sequence settles the backup folder notice when a backup happens:
        // nothing else retracts it, `ProblemsStore` never retracts on its own, and
        // a standing notice about a condition that has passed is one Dan learns to
        // click past (L36).
        //
        // NOT THE SERVICE TYPES' NOTICE: this read never fetches them, so it is no
        // evidence about them. Only a types read that works settles that one.
        for standing in problems.open where standing.kind == .invoicesUnreadable
            && standing.subject != Self.serviceTypesSubject {
            _ = problems.resolve(standing.id,
                                 because: "the invoices were read",
                                 now: moment)
        }
    }

    /// The screen for one invoice, or nil where that row is no longer there or
    /// could not be read, the second raised as a problem.
    ///
    /// THE SOURCE RESOLVES IT BECAUSE A VIEW MAY NOT (PRD 51l, ovation#440). The
    /// list's rows carry a `PersistentIdentifier` and nothing else useful, and a
    /// screen needs the invoice, its client and its lines. `check-forbidden-constructs.sh`
    /// refuses a view that makes a `ModelContext`, so the resolution lives here,
    /// where the container already does.
    ///
    /// NIL RATHER THAN A TRAP. `ModelContext`'s subscript traps on a row deleted
    /// since the caller read it, and the list is a photograph taken at the last
    /// write, so a row Dan presses can be gone. It is fetched and matched rather
    /// than subscripted, and an absent row is an answer (L10).
    ///
    /// A FRESH CONTEXT, for the reason the read above gives: it only ever fetches,
    /// so it cannot be the second writer ovation#84 forbids.
    ///
    /// `documentsRoot` is the folder every sent PDF is kept in, which the screen's
    /// history verifies each send's PDF against (ovation#949), or nil in a launch
    /// that may touch nothing real. It has no default: a caller that left it out
    /// would have every kept PDF say this copy of Ovation has no documents folder.
    func screen(for id: PersistentIdentifier, footer: InvoiceFooter,
                launch: LaunchCutoff, documentsRoot: URL?) -> InvoiceScreenPresenter? {
        guard let readingFrom else { return nil }
        return readingFrom.reading { reader -> InvoiceScreenPresenter? in
            // A READ THAT FAILED IS SAID, never answered as a row that is gone
            // (ovation#936). It opens nothing either way, but only an absent row is
            // an answer.
            //
            // EACH OF THE SCREEN'S READS SETTLES ITS OWN NOTICE when it works. The list
            // is read again only when the store is written, so a screen opening is
            // often the first evidence the store gives up its rows again.
            let firstSend: InvoiceScreenPresenter.FirstSendFacts
            let invoice: Invoice
            do {
                let read = try readInvoices(reader)
                settle(Self.invoiceSubject, because: "the invoice was read")
                guard let found = read.first(where: { $0.persistentModelID == id }) else { return nil }
                invoice = found
                firstSend = InvoiceScreenPresenter.FirstSendFacts(
                    numbersShared: read.numbersSharedByOpenInvoices, underWay: sendsUnderWay.invoices,
                    foundNotRecordedAt: problems.open.foundNotRecorded(.invoice, for: found.id),
                    correctionFoundNotRecordedAt: problems.open.foundNotRecorded(.correction, for: found.id),
                    firstSendsAreLookedFor: sentMatch.passed.contains(.firstSend))
            } catch {
                _ = problems.raise(
                    kind: .invoicesUnreadable,
                    subject: Self.invoiceSubject,
                    sentence: "Ovation opened its database but could not read the invoice out of it "
                        + "when it was chosen: \(error). Until this is fixed that invoice cannot be "
                        + "opened, so it cannot be sent, chased or marked paid.",
                    now: now(), ifOpenAndRead: .showAgain)
                return nil
            }
            // ovation#457. THE TYPES COME FROM THE SAME READ AS THE INVOICE, because
            // this is the only thing here that owns the store and the screen holds no
            // context (PRD 51l). A screen given none draws no way to add a line, which
            // is correct for a store with no types and indistinguishable from this
            // step being forgotten, so it is covered by a case of its own (L3).
            //
            // NIL WHERE THEY COULD NOT BE READ, never an empty list, for the reason
            // the clients below are.
            let types: [ServiceType]?
            do {
                types = try readServiceTypes(reader)
                settle(Self.serviceTypesSubject, because: "the service types were read")
            } catch {
                types = nil
                _ = problems.raise(
                    kind: .invoicesUnreadable,
                    subject: Self.serviceTypesSubject,
                    sentence: "Ovation opened its database but could not read the service types out "
                        + "of it: \(error). Every line is added as one of them, so until this is fixed "
                        + "the invoice on screen cannot have a line added.",
                    now: now(), ifOpenAndRead: .showAgain)
            }
            // ovation#914. THE CLIENTS COME FROM THAT READ TOO, and only a draft made
            // from scratch reads them: its client is chosen from the ones the store
            // holds, so the screen is handed exactly those.
            //
            // NIL WHERE THEY COULD NOT BE READ, never an empty list, which is what a
            // store holding no client gives. It is reported the way a failed read of
            // the list is and under the same kind, because it is the same store not
            // giving up its rows, and the next read of the list that works retracts
            // it: that read takes the clients out too.
            var clients: [Client]? = []
            if invoice.isADraftFromScratch {
                do {
                    clients = try readClients(reader)
                    settle(Self.clientsSubject, because: "the clients were read")
                } catch {
                    clients = nil
                    _ = problems.raise(
                        kind: .invoicesUnreadable,
                        subject: Self.clientsSubject,
                        sentence: "Ovation opened its database but could not read the clients out "
                            + "of it: \(error). A new invoice's client is chosen from them, so until "
                            + "this is fixed the invoice on screen cannot be given a client, or have "
                            + "its client changed.",
                        now: now(), ifOpenAndRead: .showAgain)
                }
            }
            return InvoiceScreenPresenter(invoice: invoice, footer: footer, launch: launch,
                                          today: .stamping(now()), serviceTypes: types,
                                          clients: clients, documentsRoot: documentsRoot,
                                          keptPDFs: keptPDFs, firstSendFacts: firstSend)
        }
    }

    /// Resolves the notice a screen read raised under `subject`, if one stands.
    /// A notice already resolved is left as it is, so its first reason stays.
    private func settle(_ subject: String, because reason: String) {
        let raised = Problem.identity(kind: .invoicesUnreadable, subject: subject)
        guard problems.open.contains(where: { $0.id == raised }) else { return }
        _ = problems.resolve(raised, because: reason, now: now())
    }

    func stop() {
        notices?.stop()
        notices = nil
        following.forEach { $0.stop() }
        following = []
    }

    /// What the rail draws beneath the card: everything Ovation is holding, across
    /// every client (PRD 46b).
    ///
    /// A QUANTITY OF NOTHING IS NOT DRAWN, which is why this is optional rather
    /// than "0.00". PRD 46b makes it a figure rather than one of the card's counts,
    /// and the card's counts are things needing Dan while this is money sitting.
    static func heldMoneyLine(_ clients: [Client]) -> String? {
        let total = Money.sum(of: clients.map(\.moneyHeld))
        return total > .zero ? PDFText.amount(total) : nil
    }
}
