// ovation#1017, PRD 1f. Telling a test invoice from a real one, and deleting it
// outright.
//
// A TEST INVOICE IS ONE WHOSE EVERY SEND WENT SOMEWHERE OTHER THAN ITS CLIENT. It
// has at least one sent record, and no send on record was addressed to the
// client's email or contract email (`ClientAddresses.areAmong`). One send that
// reached the client, among others that did not, makes it real. An invoice never
// sent is not one: Delete this draft is the word for that.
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
// name one. A file that could not be removed, or could not be checked, is said in
// what the delete came to.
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
    /// A correction to it may have gone out.
    case correctionMayHaveGone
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
        case .correctionMayHaveGone:
            return "A correction to this invoice may have gone to its client, so it is not deleted. "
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
    /// Why this is not a test invoice, or nil where it is one: read off its sends
    /// alone.
    ///
    /// ONE ANSWER, read by the writer and by the Edit menu's entry, so the entry is
    /// drawn exactly where the writer would find a test invoice.
    ///
    /// A SEND THAT NAMES NOBODY IS NOT EVIDENCE IT MISSED THE CLIENT, so it stops
    /// the invoice counting as a test rather than letting it: the delete cannot be
    /// undone, and the doubt is resolved toward keeping.
    ///
    /// WHO IT WENT TO IS COMPARED WITH THE CLIENT AS THEY STAND NOW. A send keeps
    /// the addresses it left for, and the client's can be corrected afterwards.
    var whyItIsNotATestInvoice: TestInvoiceRefusal? {
        guard !sentMessages.isEmpty else { return .neverSent }
        // Bound first rather than read as `client?.member`: that form trips a
        // compiler fault that depends on how files are batched (ovation#497).
        let whose = client
        let own = whose?.ownAddresses ?? ClientAddresses(fields: [])
        for message in sentMessages {
            if message.recipients.isEmpty { return .sendNamesNoRecipient }
            if own.areAmong(message.recipients) { return .reachedTheClient }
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

    /// Every PDF kept for a send of this invoice: with each sent record, and on a
    /// send still under way, the invoice's or its correction's.
    fileprivate var keptDocuments: [DocumentReference] {
        var found = sentMessages.compactMap(\.document)
        for status in [sentStatus, correction?.sentStatus].compactMap({ $0 }) {
            if case .attempting(let attempt) = status, let kept = attempt.document {
                found.append(kept)
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.relativePath).inserted }
    }
}

/// What deleting a test invoice came to, once its rows are gone.
struct TestInvoiceDeletion: Equatable, Sendable {

    /// Why a kept PDF is still in the documents folder.
    enum Left: Equatable, Sendable {
        /// Removing it failed, and this is what the system said.
        case couldNotRemove(String)
        /// What the store still points at could not be read, so no file was
        /// removed on a guess.
        case couldNotCheck(String)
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

    /// What Dan is told. The delete itself always happened by the time this exists;
    /// a file left behind is said after it, with the reason the system gave.
    var sentence: String {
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
        case .noDocumentsFolder: return "this launch has no documents folder to remove it from"
        }
    }
}

@ModelActor
actor TestInvoiceDeleter {

    /// What the store still points at, read after the save.
    typealias StillReferenced = @Sendable () throws -> [ReferencedDocument]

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
    func delete(_ invoiceID: PersistentIdentifier, documentsRoot: URL?,
                stillReferenced: StillReferenced,
                saving save: (@Sendable (ModelContext) throws -> Void)? = nil)
        async throws -> TestInvoiceDeletion {
        let gate = MoneyWriteGates.gate(for: modelContainer)
        await gate.lock()
        defer { gate.unlock() }

        let gone = try modelContainer.saveUndoingOnFailure(using: save) { context -> () -> Gone in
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
            invoice.sentMessages.forEach { context.delete($0) }
            invoice.lineItems.forEach { context.delete($0) }
            invoice.shoots.forEach { context.delete($0) }
            context.delete(invoice)
            return { gone }
        }

        // READ BACK, in a context that never held the delete: the save is a request
        // until the store says the invoice is gone, and no file is touched before.
        let isStillThere = try modelContainer.reading { context in
            try context.fetch(FetchDescriptor<Invoice>()).contains { $0.id == gone.stableID }
        }
        guard !isStillThere else { throw TestInvoiceRefusal.stillThere }

        return removeFiles(gone.kept, number: gone.number, documentsRoot: documentsRoot,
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
                             stillReferenced: StillReferenced) -> TestInvoiceDeletion {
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

        let documents = DocumentStore(root: documentsRoot)
        var removed = 0
        var left: [String: TestInvoiceDeletion.Left] = [:]
        for document in kept where !pointedAt.contains(document.relativePath) {
            do {
                try documents.remove(document)
                removed += 1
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
