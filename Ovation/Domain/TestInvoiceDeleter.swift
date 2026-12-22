// ovation#1017, PRD 1f. Telling a test invoice from a real one, and deleting it
// outright.
//
// A TEST INVOICE IS ONE WHOSE EVERY SEND WENT SOMEWHERE OTHER THAN ITS CLIENT. It
// has at least one sent record, and no send on record was addressed to the
// client's email, their contract email, or an address either of those has been
// before (`Client.ownAddresses`, judged by `ClientAddresses.areAmong`). One send
// that reached the client, among others that did not, makes it real. An invoice
// never sent is not one: Delete this draft is the word for that.
//
// A SEND WITH NO SENT RECORD COUNTS AGAINST IT TOO. The invoice's own send state
// can say it went, or may have gone, where no record says who to: a send Gmail
// never answered, a send that could not be determined, an invoice found in
// Gmail's Sent folder or billed in QuickBooks. A test email on record beside one
// of those is not every send, so each is refused by name.
//
// THE ROW IS REMOVED, NOT KEPT AS DELETED, and that is safe for exactly this
// invoice. A deleted draft keeps its row for one reader, the January reconcile,
// which matches Downbeat's bookings to invoices by booking key and would otherwise
// take a deliberate deletion for a shoot lost between the two apps. So an invoice
// carrying a booking key, on itself or on a shoot, is refused here: it answers for
// a booking. One carrying none answers for nothing, and its number is free again
// once it is gone, because the next number is one above the highest in the store.
//
// MONEY IS NEVER REMOVED WITH IT. A payment allocated to it, a refund against it,
// or a referral credit spent on it is a fact about a client that outlives a test,
// so each is refused by name and nothing is written.
//
// THE ROWS GO IN ONE SAVE, THROUGH `saveUndoingOnFailure`, whose context is made
// for the call and dropped with it. A context kept across presses would remove the
// invoice on the next good save after a failed one, because a failed save does not
// take its deletes back. The refusals are asked inside that write, of the rows it
// is about to delete.
//
// THE FILES GO AFTER THE SAVE, NEVER BEFORE. A crash between the two leaves kept
// PDFs nothing points at, which is harmless and which the backup names; the other
// order would leave sent records pointing at files that are gone. A file is
// removed only where the store, read again after the save, points at it from
// nowhere else, because a kept file is named by its content and two records can
// name one; and then only where the saved records, asked once more under the
// write gate just before the removal, still name it nowhere, since a send can
// have saved a record naming it after that read. A file that could not be
// removed, or could not be checked, is said in what the delete came to.
//
// UNDER THE GATE EVERY WRITER OF MONEY TAKES, taken before the read, so a payment
// landing on the invoice between the refusals and the save cannot be deleted
// with it.
import Foundation
import SwiftData

/// Why an invoice is not deleted as a test invoice. Each is its own case, so the
/// panel says which one stopped it.
enum TestInvoiceRefusal: Error, Equatable {
    /// No send is on record for it.
    case neverSent
    /// A send on record names nobody, so where it went is not known.
    case sendNamesNoRecipient
    /// A send on record was addressed to the client.
    case reachedTheClient
    /// Ovation began sending the invoice itself and never heard whether it went.
    case ownSendUnderWay
    /// Whether the invoice itself was sent could not be determined.
    case ownSendUndetermined
    /// The invoice itself is on record as sent by a route that keeps no record of
    /// who it went to.
    case sentOutsideOvation(SentRoute)
    /// A correction to it may have gone out.
    case correctionMayHaveGone
    /// A send Dan said did not go was addressed to the client (ovation#955): he can be
    /// wrong, so it may have reached them.
    case unsentSendWasToTheClient
    /// A send Dan said did not go names nobody, so where it would have gone is not known.
    case unsentSendNamesNoRecipient
    /// A payment was put against it, or a refund recorded against it.
    case carriesMoney
    /// It, or a shoot on it, answers for a booking.
    case answersForABooking
    /// A referral credit was spent on it.
    case spentAReferralCredit
    case noSuchInvoice
    /// The save reported success and the invoice is still in the store.
    case stillThere

    var sentence: String {
        switch self {
        case .neverSent:
            return "No email is on record for this invoice, so it is not a test invoice. "
                + "Nothing has been changed."
        case .sendNamesNoRecipient:
            return "An email on record for this invoice names nobody it went to, so Ovation cannot "
                + "tell that it missed the client, and the invoice is not deleted. "
                + "Nothing has been changed."
        case .reachedTheClient:
            return "An email on record for this invoice went to its client's own address, so it is "
                + "not a test invoice and is not deleted. Cancel it instead. Nothing has been changed."
        case .ownSendUnderWay:
            return "Ovation began sending this invoice itself and never heard whether it went, so it "
                + "may have reached its client and it is not deleted. Nothing has been changed."
        case .ownSendUndetermined:
            return "Ovation could not tell whether this invoice itself went out, so it may have reached "
                + "its client and it is not deleted. Nothing has been changed."
        case .sentOutsideOvation(let route):
            let how: String
            switch route {
            case .foundInTheMailbox: how = "was found in Gmail's Sent folder, sent from outside Ovation"
            case .billedInQuickBooks: how = "was billed in QuickBooks"
            case .ovationSentIt: how = "is on record as sent"
            }
            return "This invoice itself \(how), and Ovation holds no record of who that went to, so "
                + "it is not deleted. Cancel it instead. Nothing has been changed."
        case .correctionMayHaveGone:
            return "A correction to this invoice may have gone to its client, so it is not deleted. "
                + "Nothing has been changed."
        case .unsentSendWasToTheClient:
            return "A send of this invoice that you said did not go was addressed to its client's own "
                + "address, and it may have reached them, so the invoice is not deleted. Cancel it "
                + "instead. Nothing has been changed."
        case .unsentSendNamesNoRecipient:
            return "A send of this invoice that you said did not go names nobody it was addressed to, "
                + "so Ovation cannot tell that it missed the client, and the invoice is not deleted. "
                + "Nothing has been changed."
        case .carriesMoney:
            return "A payment or a refund is recorded against this invoice, so it is not deleted. "
                + "Nothing has been changed."
        case .answersForABooking:
            return "This invoice was made for a booking, so it is not deleted: the booking would be "
                + "left with no invoice against it. Cancel it instead. Nothing has been changed."
        case .spentAReferralCredit:
            return "A referral credit was spent on this invoice, so it is not deleted: the hours "
                + "would be lost with it. Cancel it instead, which gives them back. "
                + "Nothing has been changed."
        case .noSuchInvoice:
            return "That invoice is no longer in the store, so there was nothing to delete. It may "
                + "have been removed by another window since this one read it."
        case .stillThere:
            return "Ovation saved the delete and the invoice is still in the store, so it has not "
                + "been deleted and none of its kept PDFs were touched."
        }
    }
}

extension Invoice {
    /// Why this is not a test invoice, or nil where it is one: read off its sent
    /// records, its own send state and its correction's.
    ///
    /// ONE ANSWER, read by the writer and by the Edit menu's entry, so the entry is
    /// drawn exactly where the writer would find a test invoice.
    ///
    /// A SEND THAT NAMES NOBODY IS NOT EVIDENCE IT MISSED THE CLIENT, so it stops
    /// the invoice counting as a test rather than letting it: the delete cannot be
    /// undone, and the doubt is resolved toward keeping.
    ///
    /// WHO IT WENT TO IS COMPARED WITH EVERY ADDRESS THE CLIENT HAS HAD. A send
    /// keeps the addresses it left for, and `Client.ownAddresses` holds the
    /// client's email and contract email with each address either has been
    /// before, so a send to one they have since left still reached them.
    ///
    /// THE INVOICE'S OWN SEND STATE IS ASKED AFTER ITS SENT RECORDS, because a
    /// record naming the client is the plainer reason. Only a draft, or a send
    /// Ovation made and so recorded who it went to, leaves the records as the
    /// whole account of where the invoice went.
    var whyItIsNotATestInvoice: TestInvoiceRefusal? {
        guard !everySentMessageRow.isEmpty else { return .neverSent }
        // Bound first rather than read as `client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        let whose = client
        let own = whose?.ownAddresses ?? ClientAddresses(fields: [])
        for message in everySentMessageRow {
            if message.recipients.isEmpty { return .sendNamesNoRecipient }
            if own.areAmong(message.recipients) { return .reachedTheClient }
        }
        for answer in unsentAnswers {
            if answer.destination.isEmpty { return .unsentSendNamesNoRecipient }
            if own.areAmong(answer.destination) { return .unsentSendWasToTheClient }
        }
        switch sentStatus {
        case .notSent, .sent(route: .ovationSentIt, at: _): break
        case .attempting: return .ownSendUnderWay
        case .couldNotDetermine: return .ownSendUndetermined
        // Any other route, one added later included: none of them writes a sent
        // record, so who it went to is not on record.
        case .sent(let route, _): return .sentOutsideOvation(route)
        }
        if correction?.sendMayHaveGone == true { return .correctionMayHaveGone }
        return nil
    }

    var isATestInvoice: Bool { whyItIsNotATestInvoice == nil }

    /// Why this may not be deleted as a test invoice, or nil where it may: every
    /// refusal the delete makes, in the order it makes them, read without writing.
    ///
    /// ONE RULE FOR THE WRITER AND THE SCREEN, as cancelling has: the panel opens on
    /// what the writer would say, so it never asks about a delete that would be
    /// refused.
    var whyItIsNotDeletedAsATest: TestInvoiceRefusal? {
        if let notOne = whyItIsNotATestInvoice { return notOne }
        // EVERY ALLOCATION, a released one too: it still says money once stood
        // against this invoice, and removing the invoice would leave it saying so
        // about nothing.
        if !allocations.isEmpty || !refunds.isEmpty { return .carriesMoney }
        if bookingKey != nil || shoots.contains(where: { $0.bookingKey != nil }) {
            return .answersForABooking
        }
        // Bound first, for the reason `whyItIsNotATestInvoice` gives (ovation#497).
        let whose = client
        let spentHere = whose?.referralEntries.contains { $0.spentOnInvoiceID == id } ?? false
        if referralCredit != nil || spentHere { return .spentAReferralCredit }
        return nil
    }

    /// Every PDF kept for a send of this invoice, one with each sent record and each
    /// send Dan said did not go. A send under way keeps one too, the invoice's or its
    /// correction's, and an invoice with either is refused before this is read.
    fileprivate var keptDocuments: [DocumentReference] {
        var seen = Set<String>()
        return (everySentMessageRow.compactMap(\.document) + unsentAnswers.compactMap(\.document))
            .filter { seen.insert($0.relativePath).inserted }
    }
}

/// What deleting a test invoice came to, once its rows are gone.
struct TestInvoiceDeletion: Equatable, Sendable {

    /// Why a kept PDF is still in the documents folder.
    enum Left: Equatable, Sendable {
        /// Removing it failed, and this is what the system said.
        case couldNotRemove(String)
        /// What the store still points at could not be read after the save, so no
        /// file was removed on a guess.
        case couldNotCheck(String)
        /// The saved records could not be asked, under the write gate just before
        /// the removal, whether one names this file, so it was not removed.
        case couldNotAskRecords(String)
        /// This launch has no documents folder to remove it from.
        case noDocumentsFolder
    }

    /// The number the invoice carried.
    let number: Int64?
    /// How many kept PDFs were removed.
    let filesRemoved: Int
    /// The kept PDFs left where they were, by path, each with why. A file another
    /// record still points at is not here: it was never this invoice's alone.
    let filesLeft: [String: Left]
    /// What the store said when it could not be read again after the save, or nil
    /// where that read confirmed the invoice gone.
    var notConfirmed: String?

    /// What Dan is told. The delete was saved by the time this exists; a file left
    /// behind is said after it, with the reason the system gave.
    ///
    /// A DELETE THE STORE WAS NOT READ BACK FOR IS NOT SAID AS DELETED, only as
    /// saved, which is all that was seen.
    var sentence: String {
        if let notConfirmed {
            let which = number.map { "test invoice \($0)" } ?? "the test invoice"
            let saved = "Ovation saved the delete of \(which), and then could not read the store again "
                + "to confirm it is gone (\(notConfirmed))."
            switch filesLeft.count {
            case 0: return saved
            case 1: return "\(saved) Its kept PDF is still in Ovation's documents folder."
            default:
                return "\(saved) Its \(filesLeft.count) kept PDFs are still in Ovation's documents folder."
            }
        }
        let deleted = number.map { "Test invoice \($0) deleted." } ?? "Test invoice deleted."
        guard !filesLeft.isEmpty else { return deleted }
        let count = filesLeft.count
        let files = count == 1 ? "1 kept PDF is" : "\(count) kept PDFs are"
        let reasons = Set(filesLeft.values.map(Self.reason)).sorted().joined(separator: "; ")
        return "\(deleted) \(files) still in Ovation's documents folder, attached to nothing: \(reasons)."
    }

    private static func reason(_ left: Left) -> String {
        switch left {
        case .couldNotRemove(let said): return "it could not be removed (\(said))"
        case .couldNotCheck(let said):
            return "Ovation could not read what the store still points at (\(said)), so it removed no file"
        case .couldNotAskRecords(let said):
            return "Ovation could not read the saved records to check that none names it (\(said)), "
                + "so it was not removed"
        case .noDocumentsFolder: return "this launch has no documents folder to remove it from"
        }
    }
}

@ModelActor
actor TestInvoiceDeleter {

    /// What the store still points at, read after the save.
    typealias StillReferenced = @Sendable () throws -> [ReferencedDocument]
    /// Whether the invoice with this id is in the store a context reads.
    typealias ReadBack = @Sendable (ModelContext, UUID) throws -> Bool

    private static let isInTheStore: ReadBack = { context, id in
        try context.fetch(FetchDescriptor<Invoice>()).contains { $0.id == id }
    }

    /// Deletes one test invoice with everything attached to it: its lines, its
    /// shoots, its sent records, any correction waiting on it, and then the PDFs
    /// kept for its sends.
    ///
    /// - Parameters:
    ///   - documentsRoot: the folder kept PDFs live in, or nil where this launch
    ///     has none, and then every kept PDF is reported as left.
    ///   - stillReferenced: every document the store points at once the invoice is
    ///     gone. The app passes `storeReferences`, which reads the store's own
    ///     columns rather than a list of models.
    ///   - save: how the context is saved in place of its own save, a seam so the
    ///     failing save can be tested. Nil in the app.
    ///   - readingBack: how the store is asked whether the invoice is still in it
    ///     once the save has landed, a seam so a read back that fails, or finds
    ///     it, can be tested. Nil in the app.
    /// - Throws: a `TestInvoiceRefusal`, or whatever the write threw. Every error
    ///   but `stillThere` is thrown before the save lands or by the save itself,
    ///   so the store is as it was.
    func delete(_ invoiceID: PersistentIdentifier, documentsRoot: URL?,
                stillReferenced: StillReferenced,
                saving save: (@Sendable (ModelContext) throws -> Void)? = nil,
                readingBack: ReadBack? = nil)
        async throws -> TestInvoiceDeletion {
        // THE GATE COVERS THE REFUSAL READS AND THE ONE SAVE, and is let go once the
        // save has landed or thrown: the read back and the store file's copy below
        // write no money, so a payment queued behind them would wait on disk work. The
        // removals take it again for their own question (`removeFiles`).
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        let gone: Gone
        do {
            defer { gate.unlock() }
            gone = try modelContainer.saveUndoingOnFailure(using: save) { context -> () -> Gone in
                guard let invoice = try context.fetch(FetchDescriptor<Invoice>())
                    .first(where: { $0.persistentModelID == invoiceID }) else {
                    throw TestInvoiceRefusal.noSuchInvoice
                }
                if let refusal = invoice.whyItIsNotDeletedAsATest { throw refusal }

                let gone = Gone(number: invoice.number, stableID: invoice.id, kept: invoice.keptDocuments)

                // EVERY ROW IS DELETED BY NAME, not left to the relationships' cascade,
                // so what goes is what this lists and a rule changed on the model
                // cannot quietly leave rows behind or take more.
                if let correction = invoice.correction {
                    correction.lines.forEach { context.delete($0) }
                    correction.shoots.forEach { context.delete($0) }
                    context.delete(correction)
                }
                invoice.everySentMessageRow.forEach { context.delete($0) }
                invoice.unsentAnswers.forEach { context.delete($0) }
                invoice.lineItems.forEach { context.delete($0) }
                invoice.shoots.forEach { context.delete($0) }
                context.delete(invoice)
                return { gone }
            }
        }

        // READ BACK, in a context that never held the delete: the save is a request
        // until the store says the invoice is gone, and no file is touched before.
        //
        // NOTHING BELOW THROWS ANYTHING BUT `stillThere`. The save has landed, so
        // an error from here on would be read by the caller as nothing changed. A
        // read back that fails is part of what the delete came to instead.
        let isStillThere: Bool
        do {
            isStillThere = try modelContainer.reading { context in
                try (readingBack ?? Self.isInTheStore)(context, gone.stableID)
            }
        } catch {
            let said = String(describing: error)
            return TestInvoiceDeletion(
                number: gone.number, filesRemoved: 0,
                filesLeft: Dictionary(gone.kept.map { ($0.relativePath, .couldNotCheck(said)) },
                                      uniquingKeysWith: { first, _ in first }),
                notConfirmed: said)
        }
        guard !isStillThere else { throw TestInvoiceRefusal.stillThere }

        return await removeFiles(gone.kept, number: gone.number, documentsRoot: documentsRoot,
                                 stillReferenced: stillReferenced)
    }

    /// What is read off the invoice before its row goes: what to say was deleted,
    /// what to look for in the store afterwards, and the files to remove.
    private struct Gone {
        let number: Int64?
        let stableID: UUID
        let kept: [DocumentReference]
    }

    /// Removes each kept PDF the store no longer points at, and says which stayed.
    private func removeFiles(_ kept: [DocumentReference], number: Int64?, documentsRoot: URL?,
                             stillReferenced: StillReferenced) async -> TestInvoiceDeletion {
        guard !kept.isEmpty else {
            return TestInvoiceDeletion(number: number, filesRemoved: 0, filesLeft: [:])
        }
        func leftAll(_ why: TestInvoiceDeletion.Left) -> TestInvoiceDeletion {
            TestInvoiceDeletion(number: number, filesRemoved: 0,
                                filesLeft: Dictionary(uniqueKeysWithValues:
                                                        kept.map { ($0.relativePath, why) }))
        }
        guard let documentsRoot else { return leftAll(.noDocumentsFolder) }
        let pointedAt: Set<String>
        do {
            pointedAt = Set(try stillReferenced().map(\.relativePath))
        } catch BackupError.couldNotRead(let what) {
            return leftAll(.couldNotCheck(what))
        } catch {
            return leftAll(.couldNotCheck(String(describing: error)))
        }

        // THE REMOVALS TAKE THE GATE AGAIN, after the store file was read, because
        // each asks the records once more under it (ovation#1119): a record naming the
        // file can have been saved since that read. Only the question and the removal
        // are held, not the copy of the store above.
        let gate = MoneyWriteGates.gate(for: modelContainer)
        let held = await gate.lock()
        defer { gate.unlock() }
        let documents = DocumentStore(root: documentsRoot)
        var removed = 0
        var left: [String: TestInvoiceDeletion.Left] = [:]
        for document in kept where !pointedAt.contains(document.relativePath) {
            do {
                if try documents.remove(document, unlessNamedIn: modelContainer, holding: held) { removed += 1 }
            } catch DocumentStoreError.recordsUnreadable(_, let said) {
                left[document.relativePath] = .couldNotAskRecords(said)
            } catch DocumentStoreError.couldNotRemove(_, let said) {
                left[document.relativePath] = .couldNotRemove(said)
            } catch DocumentStoreError.pathRefused {
                left[document.relativePath] = .couldNotRemove(
                    "its recorded path is not inside the documents folder")
            } catch {
                left[document.relativePath] = .couldNotRemove(String(describing: error))
            }
        }
        return TestInvoiceDeletion(number: number, filesRemoved: removed, filesLeft: left)
    }

    /// Every document the store behind `container` points at, read from a copy of
    /// its file by the reader the backup uses, so a model that references documents
    /// is covered without being listed here.
    ///
    /// A STORE HELD ONLY IN MEMORY HAS NO FILE TO READ, and says so rather than
    /// answering that nothing is referenced, which would remove every file.
    static func storeReferences(of container: ModelContainer) throws -> [ReferencedDocument] {
        guard let configuration = container.configurations.first,
              !configuration.isStoredInMemoryOnly else {
            throw BackupError.couldNotRead("a store held only in memory, which has no file")
        }
        return try StoreDocumentReferences.readCopy(ofStoreAt: configuration.url)
    }
}
