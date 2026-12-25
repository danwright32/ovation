import SwiftUI

struct WhichSendAsking: Equatable {

    enum Step: Equatable {
        case choosing
        case asking(WhichSend.Send)
        case working(WhichSend.Send, since: Date)
        case refused(WhichSend.Send?, String)
    }

    enum Press: Equatable {
        case choose(UUID)
        case back
        case say
        case close
    }

    enum Effect: Equatable {
        case nothing
        case close
        case settle(UUID)
    }

    static let word = "Say which one went"
    static let question = "Which one does the client have?"
    static let answer = "The client has this one"
    static let looking = "Looking in Gmail's Sent folder"

    let which: WhichSend
    private(set) var step = Step.choosing

    init(_ which: WhichSend) { self.which = which }

    private var invoice: String { which.number.map { "Invoice \($0)" } ?? "This invoice" }

    static func heading(_ send: WhichSend.Send) -> String { "The client has the \(send.name)?" }

    func consequence(of send: WhichSend.Send) -> String {
        "\(invoice) becomes sent, " + (send.total.map { "for \(PDFText.amount($0))." }
            ?? "with the charges it holds now, because what that send charged was not kept.")
            + " If that is the wrong one, only a correction sent to the client can change it."
    }

    func panel(at now: Date) -> AskingPanelContent {
        switch step {
        case .choosing:
            return AskingPanelContent(title: Self.question, says: nil,
                                      actions: [.init(id: "close", word: "Cancel", look: .quiet)])
        case .asking(let send):
            return AskingPanelContent(title: Self.heading(send), says: consequence(of: send),
                                      actions: [.init(id: "back", word: "Cancel", look: .quiet),
                                                .init(id: "say", word: Self.answer, look: .accent)])
        case .working(let send, let since):
            let seconds = max(0, Int(now.timeIntervalSince(since)))
            return AskingPanelContent(title: Self.heading(send), says: "\(Self.looking), \(seconds)s", actions: [])
        case .refused(let send, let why):
            return AskingPanelContent(title: send.map(Self.heading) ?? Self.question, says: why,
                                      actions: [.init(id: "close", word: "Close", look: .accent)])
        }
    }

    private var sayingItOf: WhichSend.Send? {
        switch step {
        case .choosing: return nil
        case .asking(let send), .working(let send, _): return send
        case .refused(let send, _): return send
        }
    }

    var wayOut: Press? {
        switch step {
        case .choosing, .refused: return .close
        case .asking: return .back
        case .working: return nil
        }
    }

    mutating func press(_ press: Press, at now: Date) -> Effect {
        switch (step, press) {
        case (.choosing, .choose(let id)):
            guard let send = which.sends.first(where: { $0.id == id }) else { return .nothing }
            step = .asking(send)
            return .nothing
        case (.asking, .back):
            step = .choosing
            return .nothing
        case (.asking(let send), .say):
            step = .working(send, since: now)
            return .settle(send.id)
        case (.choosing, .close), (.refused, .close):
            return .close
        case (.choosing, _), (.asking, _), (.working, _), (.refused, _):
            return .nothing
        }
    }

    mutating func finished(refusal: String?) -> Bool {
        guard let refusal else { return true }
        step = .refused(sayingItOf, refusal)
        return false
    }

    mutating func readAgain(_ presenter: InvoiceScreenPresenter?) {
        guard let presenter else { return }
        switch step {
        case .working, .refused: return
        case .choosing, .asking: break
        }
        guard let now = presenter.firstSend?.which, now.sends.map(\.id) == which.sends.map(\.id) else {
            step = .refused(sayingItOf, presenter.editMenuFacts.sentStatus.wasSent
                ? WhichSendSettler.Refusal.alreadySent(which.number).sentence
                : "Ovation is no longer asking which send of \(which.number.map { "invoice \($0)" } ?? "this invoice") went, "
                    + "so nothing was changed.")
            return
        }
    }
}

extension InvoiceScreenView {
    struct WhichSendControls {
        var ask: () -> Void
        var asking: WhichSendAsking?
        var press: (WhichSendAsking.Press) -> Void
        var now: () -> Date
    }
}

struct WhichSendPanel: View {
    let controls: InvoiceScreenView.WhichSendControls
    let asking: WhichSendAsking
    let pdf: (WhichSend.Send) -> InvoiceHistory.PDFLine?
    let open: ((InvoiceHistory.Entry) -> Void)?

    var body: some View {
        let escape = asking.wayOut.map { press in { controls.press(press) } }
        if case .choosing = asking.step {
            InvoicePanel(.sends, escape: escape) {
                VStack(alignment: .leading, spacing: 0) {
                    AskingPanel.Heading(words: WhichSendAsking.question, below: 13)
                    ForEach(asking.which.sends) { send in
                        WhichSendRow(send: send, line: pdf(send), open: open.map { open in { open(send.pdf) } },
                                     choose: { controls.press(.choose(send.id)) })
                    }
                    AskingPanel.Words(actions: asking.panel(at: controls.now()).actions, press: pressed)
                }
            }
        } else {
            InvoicePanel(.asking, escape: escape) {
                EverySecond { AskingPanel(content: asking.panel(at: controls.now()), press: pressed) }
            }
        }
    }

    private func pressed(_ action: AskingPanelContent.Action) {
        switch action.id {
        case "back": controls.press(.back)
        case "say": controls.press(.say)
        default: controls.press(.close)
        }
    }
}

struct WhichSendRow: View {
    static let nameWidth: CGFloat = 190

    let send: WhichSend.Send
    let line: InvoiceHistory.PDFLine?
    let open: (() -> Void)?
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(send.says)
                    .typeFace(.body)
                    .foregroundStyle(OvationPalette.ink)
                    .frame(minWidth: Self.nameWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let line, let word = line.word {
                    ActionWord(word: word, style: .note, press: open,
                               notYet: InvoiceScreenView.nothingOpensAFile,
                               spoken: InvoiceHistory.spokenOpenPDF(send.pdf, again: line != .openPDF),
                               treatment: .heldBack)
                        .fixedSize()
                }
                ActionWord(word: WhichSendAsking.answer, style: .note, press: choose,
                           spoken: "\(WhichSendAsking.answer), \(send.says)", treatment: .heldBack)
                    .fixedSize()
            }
            if let line, line != .notKept, let said = line.said {
                Text(said)
                    .typeFace(line.isARefusal ? .pdfRefusal : .detail)
                    .foregroundStyle(OvationPalette.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 8)
    }
}
