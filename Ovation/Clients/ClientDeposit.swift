import Foundation
import SwiftData
import SwiftUI

struct ClientDeposit: Equatable {
    let clientID: UUID
    let client: PersistentIdentifier
    let name: String
    let starts: InvoiceScreenPresenter.PaymentStart
    var answer = PanelAnswer()

    init(for page: ClientsPresenter.Page, today: BusinessDate) {
        clientID = page.clientID
        client = page.storeID
        name = page.name
        starts = InvoiceScreenPresenter.PaymentStart(amount: "", received: today, method: .zelle,
                                                     heading: "Record a payment from \(page.name)")
    }

    func recorded(_ entry: PaymentEntry) -> String {
        let received = BusinessCalendar.shortDate(entry.received).map { "received \($0) " } ?? "received "
        return "Recorded \(PDFText.money(entry.amount)) from \(name), \(received)by \(entry.method.inASentence)."
    }
}

struct ClientDepositSheet: ViewModifier {
    @Binding var deposit: ClientDeposit?
    let write: ((PersistentIdentifier, PaymentEntry) async -> String?)?
    let done: (ClientDeposit, String) -> Void

    func body(content: Content) -> some View {
        content
            .overlay {
                if let open = deposit {
                    PaymentSheet(starts: open.starts, refused: open.answer.refused,
                                 isRecording: open.answer.isOut, record: { record($0) },
                                 close: { if deposit?.answer.mayClose == true { deposit = nil } },
                                 edited: { deposit?.answer.forget() })
                }
            }
            .onDisappear { if deposit?.answer.mayClose == true { deposit = nil } }
    }

    private func record(_ entry: PaymentEntry) {
        guard let write, let open = deposit, deposit?.answer.goesOut() == true else { return }
        Task {
            let refusal = await write(open.client, entry)
            guard refusal == nil else {
                deposit?.answer.answered(refusal)
                return
            }
            deposit = nil
            done(open, open.recorded(entry))
        }
    }
}

enum RecordDeposit {
    static func run(_ entry: PaymentEntry, for client: PersistentIdentifier,
                    container: ModelContainer) async -> String? {
        do {
            try await PaymentAllocator(modelContainer: container)
                .recordDeposit(entry.amount, method: entry.method, receivedOn: entry.received,
                               for: client, press: entry.press)
            return nil
        } catch let refusal as PaymentRecordingRefusal {
            return refusal.sentence
        } catch {
            return "That payment could not be recorded: \(error)"
        }
    }
}
