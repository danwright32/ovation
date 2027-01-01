import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct ReviewedEmail {
    enum Kind: String, CaseIterable, CustomTestStringConvertible {
        case invoice, reminder, copy, correction
        var testDescription: String { rawValue }
    }

    let world: CorrectionWorld
    let invoice: Invoice
    let review: InvoiceReview
    let reviewer: InvoiceReviewer

    static func open(_ kind: Kind, settings: URL,
                     connection: any GmailSignIn = FakeConnection(connected: true, connectFails: false),
                     signature: @escaping SignatureLoad = SignatureFixtures.loads,
                     takingANumber: Bool = false,
                     gmail: @escaping OvationGmail.Fetch) async throws -> ReviewedEmail {
        let world = try CorrectionWorld()
        let invoice: Invoice
        if kind == .invoice {
            invoice = try InvoiceFixtures.invoice("Ordinary", in: world.container.mainContext)
            invoice.client?.setEmail("booker@client.example")
            if takingANumber { invoice.number = nil }
            for shoot in invoice.shoots {
                shoot.shotFrom = ClockTime("19:00")
                shoot.shotUntil = ClockTime("20:00")
            }
            try world.container.mainContext.save()
        } else {
            invoice = try world.sentInvoice()
        }
        if kind == .correction { try await world.correctByRemovingTheRehearsal(invoice) }

        let now = CorrectionWorld.now
        let reviewer = InvoiceReviewer(
            container: world.container, footer: { .fixed }, launch: { .beforeAnyFixture },
            foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
            makeSender: { settings, signature in
                OvationGmail.sender(for: settings, signature: signature, connection: { connection }, fetch: gmail)
            },
            loadSignature: signature,
            documentsRoot: InvoiceSenderTests.sharedDocuments.root, clock: { now })
        let id = invoice.persistentModelID
        let review = switch kind {
        case .invoice: try await reviewer.open(id).get()
        case .reminder: try await reviewer.open(id, as: .reminder).get()
        case .copy: try await reviewer.open(id, as: .copy).get()
        case .correction: try await reviewer.openCorrection(id).get()
        }
        await review.signatureSettled()
        return ReviewedEmail(world: world, invoice: invoice, review: review, reviewer: reviewer)
    }

    static func settingsFile() throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ovation-reviewed-email-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "sending.json")
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@studio.example","destination":"clients"}"#.utf8)
            .write(to: url)
        return url
    }
}
