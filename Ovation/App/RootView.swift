import SwiftData
import SwiftUI

/// Plan 1.13, ovation#59. The one window, showing the one launch notice and the
/// durable list behind it.
///
/// EVERY DECISION IS THE PRESENTER'S. This view chooses nothing: which condition
/// is showing, how many are waiting, and what dismissing does all come from
/// `LaunchPresenter`. What lives here is the binding, and the binding is what
/// the hosted tests exist to check, because the precedent this design comes from
/// (postroll#846, #855) was a defect no model level test could see.
///
/// THE NOTICE IS KEYED ON THE PROBLEM'S IDENTITY. A surface driven by a boolean
/// cannot notice that WHICH thing is showing has changed, so replacing one
/// notice with another leaves the previous content on screen (L243). `.id()`
/// makes a change of condition a change of view.
struct RootView: View {
    @Bindable var presenter: LaunchPresenter
    @Bindable var store: ProblemsStore
    /// Injected so a test can drive dismissal without reading the clock. The app
    /// passes the real one.
    var now: () -> Date
    /// ovation#162. Nil where there is no export control at all, which is every
    /// hosted test that was written before there was one.
    var exportCommand: YearEndExportCommand?

    /// ovation#40, PRD 44a. The roster pass and the rail around it. Both nil
    /// where there is no store to read clients from, which is every launch that
    /// refused to open one, and every hosted test written before this existed.
    var roster: RosterPresenter?
    var shell: ShellPresenter?
    var signIn: SignInToLook?

    /// ovation#49. The invoice list, which is the screen the window opens on once
    /// the roster has nothing to ask. Nil where the read failed, which the shell
    /// draws its own state for, and nil in every hosted test written before it
    /// existed, where the window is exactly what it has always been.
    var invoices: InvoiceListPresenter?
    /// What Ovation is holding across every client (PRD 46b), or nil where it
    /// holds nothing.
    var heldMoney: String?

    /// ovation#457. How to build the screen for a row, passed through rather than
    /// resolved here, because no view may hold the store's context (PRD 51l).
    var openInvoice: ((PersistentIdentifier) -> InvoiceScreenPresenter?)?

    /// ovation#457. Writing a time Dan typed, passed through for the same reason.
    var writeTime: ((PersistentIdentifier, InvoiceScreenView.Edge, ClockTime?) async -> String?)?
    /// ovation#473. What saving a due date does, or nil where this launch has no
    /// store to write to.
    var writeDueDate: ((PersistentIdentifier, BusinessDate) async -> String?)?
    /// ovation#457, PRD 5.5. Recording a client's sales tax status, passed through
    /// for the same reason: this view reaches no store of its own.
    var writeTaxStatus: ((PersistentIdentifier, TaxStatus) async -> String?)?
    /// ovation#457, PRD 5.4. Adding a line and making a service type, passed
    /// through for the same reason: this view reaches no store of its own.
    var writeLine: ((PersistentIdentifier, PersistentIdentifier, LinePrice) async -> String?)?
    var writeServiceType: ((String, Money?) async -> String?)?
    /// ovation#457, PRD 5.4a. Changing an invoice's discount, and what the Edit
    /// menu is allowed to offer about the invoice on screen. Passed through for
    /// the same reason as the rest: this view reaches no store of its own.
    var writeDiscount: ((PersistentIdentifier, Discount?) async -> String?)?
    /// ovation#457, PRD 5.8. Putting the client's referral credit on this invoice
    /// or taking it back off. Passed through for the same reason as the rest:
    /// this view reaches no store of its own.
    var writeReferralCredit: ((PersistentIdentifier, ReferralCreditChange) async -> String?)?
    /// ovation#510, PRD 51m and 51n. Recording a payment on the invoice on
    /// screen, and clearing a check, each answering with a sentence where it did
    /// nothing. Nil where this launch has no store to write to.
    var writePayment: ((PersistentIdentifier, PaymentEntry) async -> String?)?
    var writeCleared: ((PersistentIdentifier) async -> String?)?
    /// ovation#185, PRD 14i and 14j. Putting the client's held money on the
    /// invoice on screen, or taking it back off, answering with a sentence where
    /// it did nothing. Nil where this launch has no store to write to.
    var writeHeldMoney: ((PersistentIdentifier, HeldMoneyChange) async -> String?)?
    /// ovation#96, ovation#692, PRD 1b and 14o. Deleting the draft on screen, handed
    /// what happened to any money on it. Nil where this launch has no store.
    var writeDeletion: ((PersistentIdentifier, CancelledInvoiceMoney?) async -> String?)?
    /// ovation#47, PRD 13 and 13a. Cancelling the sent invoice on screen, or
    /// cancelling and redrafting it, answering with what happened. Nil where this
    /// launch has no store to write to.
    var writeCancellation: ((PersistentIdentifier, CancelInvoice.Choice) async -> CancelInvoice.Outcome)?
    /// ovation#1017, PRD 1f. Deleting the test invoice on screen outright, answering
    /// with what happened. Nil where this launch has no store to write to.
    var writeTestInvoiceDeletion: ((PersistentIdentifier) async -> DeleteTestInvoice.Outcome)?
    /// ovation#951, PRD 11a to 11e. One change to the correction of the sent
    /// invoice on screen: opening it, changing it or discarding it. Nil where this
    /// launch has no store to write to.
    var writeCorrection: ((PersistentIdentifier, CorrectionChange) async -> String?)?
    /// ovation#1053. One change to the draft on screen. Nil where this launch has no
    /// store to write to.
    var writeDraft: ((PersistentIdentifier, DraftChange) async -> String?)?
    /// ovation#1018, PRD 11m. Putting on an accepted correction's charges. Nil where
    /// this launch has no store to write to.
    var applyAccepted: ((PersistentIdentifier) async -> AcceptedApplyOutcome)?
    var writeWhichSend: ((PersistentIdentifier, UUID) async -> String?)?

    /// ovation#568. The Clients screen and the writes of its own, passed through
    /// for the same reason as the rest: this view reaches no store of its own.
    var clients: ClientsPresenter?
    var writePaymentTerm: ((PersistentIdentifier, PaymentTerm) async -> String?)?
    var acknowledgeSharedAddress: ((PersistentIdentifier) async -> String?)?
    /// ovation#1055. Removing an address a client used before.
    var writePastAddressRemoval: ((PersistentIdentifier, String) async -> String?)?
    var writeDeposit: ((PersistentIdentifier, PaymentEntry) async -> String?)?
    var writeDraftAgain: ((PersistentIdentifier) async -> String?)?

    var edits: InvoiceEditCommand?
    /// ovation#42. The review of a real invoice, as one value. Nil where this launch
    /// has no store, and then the invoice screen offers no Review to press.
    var reviewer: InvoiceReviewer?

    /// ovation#914. The one write a draft made from scratch has, and File > New
    /// invoice, which the shell opens the drafts of. Passed through for the same
    /// reason as the rest.
    var writeFromScratch: ((PersistentIdentifier, FromScratchChange) async -> String?)?
    var newInvoice: NewInvoiceCommand?

    /// ovation#949, PRD 11j. Handing a file to whatever opens its kind on this Mac,
    /// answering with a sentence where it could not. Passed through to the history's
    /// Open PDF. Nil where nothing may be opened, and then the words cannot be pressed.
    var openFile: ((URL) async -> String?)?
    var quitting: SavesBeforeQuitting?

    /// ovation#246. What the launch is doing, while it is doing it. Nil in every
    /// hosted test written before there was one, and in that case the window is
    /// exactly what it has always been.
    var progress: LaunchProgress?

    /// WHICH WINDOW DAN GETS, decided in ONE place.
    ///
    /// The shell owns the window whenever this launch has one, which is every
    /// launch that opened a store, whether the roster is in the rail or settled
    /// (ovation#564) and whether or not a notice is waiting to be read.
    ///
    /// AN UNREAD NOTICE NO LONGER TAKES THE WINDOW (ovation#566). ovation#564 gave
    /// the window to one, because the rail's foot then named a problem with no
    /// way to read it; the year end export and the booking queue report through
    /// the same notices mid session, so pressing either replaced the shell and
    /// closed the invoice Dan had open. The foot now names each open thing with
    /// its own Read (ovation#99), and Dan settled on 2026-09-26 that a notice
    /// waiting at launch sits there like any other: Ovation opens on the shell.
    ///
    /// The problems window is what a launch with NO store gets, where there is no
    /// shell to carry anything and a refusal would otherwise reach nobody.
    private var shellOwnsTheWindow: Bool {
        shell != nil && roster != nil
    }

    var body: some View {
        // STARTING IS ITS OWN SCREEN (ovation#246). Until the launch finishes
        // there is no store, no roster and nothing to show, and the old answer
        // was to show nothing at all because the window did not exist yet.
        if let progress, progress.phase == .preparing {
            StartingView(progress: progress)
        } else if shellOwnsTheWindow, let shell, let roster {
            ShellView(shell: shell, roster: roster, problems: store, now: now,
                      exportCommand: exportCommand, signIn: signIn,
                      invoices: invoices, heldMoney: heldMoney,
                      openInvoice: openInvoice, writeTime: writeTime,
                      writeDueDate: writeDueDate, writeTaxStatus: writeTaxStatus,
                      writeLine: writeLine, writeServiceType: writeServiceType,
                      writeDiscount: writeDiscount,
                      writeReferralCredit: writeReferralCredit,
                      writePayment: writePayment, writeCleared: writeCleared,
                      writeHeldMoney: writeHeldMoney,
                      writeDeletion: writeDeletion,
                      writeCancellation: writeCancellation,
                      writeTestInvoiceDeletion: writeTestInvoiceDeletion,
                      writeCorrection: writeCorrection, writeDraft: writeDraft,
                      applyAccepted: applyAccepted, writeWhichSend: writeWhichSend,
                      clients: clients, writePaymentTerm: writePaymentTerm,
                      acknowledgeSharedAddress: acknowledgeSharedAddress,
                      writePastAddressRemoval: writePastAddressRemoval,
                      writeDeposit: writeDeposit, writeDraftAgain: writeDraftAgain,
                      edits: edits, reviewer: reviewer,
                      writeFromScratch: writeFromScratch, newInvoice: newInvoice,
                      openFile: openFile, quitting: quitting)
        } else {
            problemsWindow
        }
    }

    private var problemsWindow: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let command = exportCommand, case .running = command.progress {
                RunningExportView(command: command, now: now)
            }

            if let problem = presenter.showing {
                LaunchNoticeView(problem: problem,
                                 waiting: presenter.waiting,
                                 dismiss: { presenter.dismiss(now: now()) })
                    .id(problem.id)
            }

            ProblemsListView(problems: store.open)
        }
        .padding()
        .frame(minWidth: 520, minHeight: 360, alignment: .topLeading)
    }
}

/// One condition, said in the sentence whatever measured it wrote.
struct LaunchNoticeView: View {
    let problem: Problem
    let waiting: Int
    let dismiss: () -> Void

    /// What the notice says about the ones behind it. Nothing at all when there
    /// are none, because "0 more" is noise.
    static func waitingSentence(_ waiting: Int) -> String? {
        switch waiting {
        case ..<1: return nil
        case 1: return "1 more to read"
        default: return "\(waiting) more to read"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(problem.sentence)
                .typeFace(.bodyStrong)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button(RailFoot.readIt, action: dismiss)
                if let waiting = Self.waitingSentence(waiting) {
                    Text(waiting).typeFace(.body).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The durable list. A condition that persists in the data must not be reachable
/// only from a notice that clears (L126), so everything open is here whether or
/// not it is the one being presented.
struct ProblemsListView: View {
    let problems: [Problem]

    /// The empty state is its own sentence, and it is not an error (L10).
    static let nothingWrong = "Nothing has gone wrong."

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Problems").typeFace(.panelTitle)

            if problems.isEmpty {
                Text(Self.nothingWrong).typeFace(.body).foregroundStyle(.secondary)
            } else {
                ForEach(problems) { problem in
                    Text(problem.sentence)
                        .typeFace(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}


/// ovation#162. An export in flight, said in a way that separates working, still
/// alive, and failed.
///
/// THIS IS A STANDING RULE RATHER THAN A DETAIL OF THIS FEATURE. Any action that
/// does not return at once has to let the reader tell, at a glance, that it
/// started, that it is still going, and that it ended. A spinner that looks the
/// same whether the work is progressing, hung or dead is a defect, so this counts
/// seconds: a number that stops moving is a run that has stopped.
///
/// THE OUTCOME IS NOT SHOWN HERE. It arrives as a problem in the list below,
/// through the same presenter every other condition uses (L242), which is also
/// why this surface disappears the moment the run ends rather than becoming a
/// second place the result is stated (L605).
struct RunningExportView: View {
    let command: YearEndExportCommand
    let now: () -> Date
    /// Drawn at the foot of the rail (ovation#566), in the rail's own colours and
    /// the foot's size, with a spinner that reads on the dark rail.
    var onRail = false
    @Environment(\.colorScheme) private var scheme

    var said: String { sentence(at: now()) }

    var body: some View {
        EverySecond {
            HStack(spacing: onRail ? 6 : 8) {
                ProgressView()
                    .controlSize(onRail ? .mini : .small)
                    // The rail is dark and the product's appearance is light, so the
                    // spinner there is drawn for a dark ground or it cannot be seen.
                    .environment(\.colorScheme, onRail ? .dark : scheme)
                if onRail {
                    Text(said)
                        .typeFace(.note)
                        .foregroundStyle(OvationPalette.railFault)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(said).typeFace(.body)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(said)
        }
    }

    func sentence(at instant: Date) -> String {
        guard let seconds = command.elapsed(now: instant) else {
            return "\(YearEndExportCommand.title) has finished."
        }
        return "Exporting the year. \(Int(seconds.rounded()))s so far."
    }
}

/// ovation#246. What Ovation shows while it is starting.
///
/// THREE STATES, VISIBLY DIFFERENT, which is the standing rule this exists for.
/// STARTED is the window being here at all with a sentence in it. STILL ALIVE is
/// that sentence changing as the launch moves, and a second line once one step
/// has been going long enough to be worth mentioning. FAILED is the refusal,
/// which replaces both rather than sitting beside them.
///
/// IT SAYS WHAT IS HAPPENING TO DAN'S RECORDS, never what a function is called
/// (L604): "Backing up", not "runBackupStep".
struct StartingView: View {
    @Bindable var progress: LaunchProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(OvationBuild.displayName)
                .typeFace(.panelTitle)
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(progress.sentence).typeFace(.body)
            }
            // THE SECOND SIGNAL OF LIFE. A step that is itself slow does not
            // change, and a screen frozen on one sentence is the indefinite wait
            // this whole surface exists to replace.
            if progress.isTakingLongerThanExpected {
                Text("This is taking longer than usual. Ovation is still working.")
                    .typeFace(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(minWidth: 360, alignment: .leading)
    }
}
