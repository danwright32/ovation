import SwiftData
import SwiftUI

extension ShellView {

    func whichSendControls(for held: OnScreen) -> InvoiceScreenView.WhichSendControls? {
        guard writeWhichSend != nil else { return nil }
        return InvoiceScreenView.WhichSendControls(
            ask: {
                guard onScreen?.id == held.id, onScreen?.isAsking == false,
                      let which = onScreen?.presenter?.firstSend?.which else { return }
                onScreen?.whichSendAsking = WhichSendAsking(which)
            },
            asking: held.whichSendAsking,
            press: { pressedTheWhichSendPanel($0) },
            now: now)
    }

    private func pressedTheWhichSendPanel(_ press: WhichSendAsking.Press) {
        guard let write = writeWhichSend, let invoice = onScreen?.id, var asking = onScreen?.whichSendAsking else { return }
        let effect = asking.press(press, at: now())
        onScreen?.whichSendAsking = effect == .close ? nil : asking
        guard case .settle(let send) = effect else { return }
        changesBeingSaved.save(on: invoice) {
            let refusal = await write(invoice, send)
            landed(on: invoice) { held in
                guard var asking = held.whichSendAsking else {
                    held.refusedWrite = refusal
                    return
                }
                held.whichSendAsking = asking.finished(refusal: refusal) ? nil : asking
            }
            return refusal
        }
    }
}
