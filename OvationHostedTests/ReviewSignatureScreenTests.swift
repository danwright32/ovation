import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// How the signature answers in a hosted case, in names nobody has.
@MainActor
enum HostedSignatures {
    static let html = #"<div dir="ltr"><b>Ada Marsh</b><div>Marsh Studio</div>"#
        + #"<div><a href="https://marsh.example">marsh.example</a></div></div>"#

    static let mark = "https://pictures.example/mark.png"

    static func loading(_ html: String, pictures: [String: SignaturePicture] = [:]) -> SignatureLoad {
        { _ in
            ReviewSignature(html: html, pictures: pictures).map { .success($0) } ?? .failure(.notSignedIn)
        }
    }

    static let loads = loading(html)
    static let doesNotLoad: SignatureLoad = { _ in .failure(.notSignedIn) }
    static let isDamaged: SignatureLoad = { _ in .failure(.gmail(.damaged(octalEscape: #"\240"#))) }

    /// Still asking until its review stops it, which every case using it must do.
    static let neverAnswers: SignatureLoad = { _ in
        try? await Task.sleep(for: .seconds(3600))
        return .failure(.notSignedIn)
    }

    /// A mark over the same three lines, in a table beside them as a signature
    /// made in Gmail's editor often is.
    static let loadsWithAMark: SignatureLoad = { _ in
        guard let picture = picture(width: 192, height: 48) else { return .failure(.notSignedIn) }
        let html = #"<div dir="ltr"><img src="\#(mark)" width="96" height="24"><br>"#
            + #"<b style="color:#1F1812">Ada Marsh</b><div>Marsh Studio</div>"#
            + #"<div><a href="https://marsh.example" style="color:rgb(17,85,204)">marsh.example</a></div></div>"#
        return await loading(html, pictures: [mark: picture])(false)
    }

    /// More lines than the signature's place is ever given.
    static let longHTML = (1...14).map { "<div>Line \($0) of a long signature</div>" }.joined()
    static let loadsALongOne = loading(longHTML)

    /// A flat picture of this many pixels.
    static func picture(width: Int, height: Int) -> SignaturePicture? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 0.23, green: 0.17, blue: 0.13, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return SignaturePicture(bytes: data as Data)
    }
}

/// ovation#1012, PRD 52i to 52k. The signature's place in the review sheet's message
/// box, in each of its three states, read off the views the sheet draws.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ReviewSignatureScreenTests {

    private static let day = Date(timeIntervalSince1970: 1_790_000_000)

    private static func review(_ signature: @escaping SignatureLoad,
                               awaitingSignature: Bool = true,
                               hand: SecondHand? = nil) async throws -> InvoiceReview {
        try await ReviewSheetShotTests.review(redirected: false, dueToday: false, day: day,
                                              signature: signature, awaitingSignature: awaitingSignature,
                                              hand: hand)
    }

    /// Every text drawn. What hovering over a control says is a text in the view
    /// tree too, and is left out: it is not drawn on the sheet.
    private static func texts(in view: some View) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self, where: { !$0.pathToRoot.contains("help()") })
            .map { try $0.string() }
    }

    /// The signature as drawn, read once. Its place holds it twice in the view
    /// tree, as it is and inside the scroll it is given once too long, and draws
    /// whichever of the two fits.
    private static func signatureLines(in view: some View) throws -> [String] {
        try view.inspect().find(SignatureDrawing.self).findAll(ViewType.Text.self).map { try $0.string() }
    }

    private static func send(_ review: InvoiceReview) throws -> InspectableView<ViewType.Button> {
        try ReviewFoot(review: review, cancel: {}).inspect().find(button: "Send")
    }

    private static func sendSays(_ review: InvoiceReview) throws -> String {
        try send(review).help().string()
    }

    private static func bars(in view: some View) throws -> [CGFloat] {
        try view.inspect().findAll(ViewType.Shape.self).compactMap { try? $0.fixedWidth() }
    }

    @Test("the signature Gmail holds is drawn under the message, each of its lines once, and Send may be pressed")
    func aLoadedSignatureIsDrawn() async throws {
        let review = try await Self.review(HostedSignatures.loads)
        let message = ReviewMessage(review: review)

        #expect(try Self.signatureLines(in: message) == ["Ada Marsh", "Marsh Studio", "marsh.example"])
        #expect(try Self.bars(in: message).isEmpty)
        #expect(try Self.sendSays(review).isEmpty)
        #expect(try Self.send(review).isDisabled() == false)
        #expect(review.whySendIsWaiting == nil)
        // Read only: the one thing in the box that takes typing is the message.
        #expect(try message.inspect().findAll(ViewType.TextEditor.self).count == 1)
    }

    @Test("a picture the signature names is drawn at the size the markup asks for, scaled as its words are")
    func aPictureIsDrawnAtItsSize() async throws {
        let review = try await Self.review(HostedSignatures.loadsWithAMark)
        let image = try ReviewSignaturePlace(review: review).inspect().find(ViewType.Image.self)
        let frame = try image.flexFrame()
        #expect(abs(frame.maxWidth - 96 * SignatureDrawing.scale) < 0.001)
        #expect(abs(frame.maxHeight - 24 * SignatureDrawing.scale) < 0.001)
    }

    @Test("while Gmail is asked, the signature's place holds four bars and no words, and Send waits")
    func barsWhileItLoads() async throws {
        let review = try await Self.review(HostedSignatures.neverAnswers, awaitingSignature: false)
        defer { review.stopLoadingSignature() }
        let message = ReviewMessage(review: review)

        #expect(review.signature == .loading)
        #expect(try Self.bars(in: ReviewSignaturePlace(review: review)) == [70, 110, 150, 170])
        #expect(try Self.texts(in: ReviewSignaturePlace(review: review)).isEmpty)
        #expect(try Self.send(review).isDisabled())
        #expect(try Self.sendSays(review) == "Waiting on your signature.")
        // The bars are the whole of it: no sentence about waiting is drawn as well.
        #expect(try !Self.texts(in: message).contains("Waiting on your signature."))
    }

    @Test("a signature that did not load is said in its place, once, with Try again, and Send is greyed")
    func theRefusalInItsPlace() async throws {
        let review = try await Self.review(HostedSignatures.doesNotLoad)
        let message = ReviewMessage(review: review)

        #expect(try Self.texts(in: ReviewSignaturePlace(review: review))
            == ["Your signature didn't load from Gmail.", "Try again"])
        #expect(try Self.sendSays(review) == "Your signature didn't load from Gmail.")
        #expect(try Self.texts(in: message).filter { $0 == "Your signature didn't load from Gmail." }.count == 1)
        #expect(try Self.bars(in: message).isEmpty)
        #expect(try Self.send(review).isDisabled())
        #expect(try message.inspect().find(button: "Try again").isDisabled() == false)
        let again = try ReviewSignaturePlace(review: review).inspect().find(ActionWord.self).actualView()
        #expect(again.word == "Try again")
        #expect(again.treatment == .remedy)
    }

    @Test("a damaged signature is said to be damaged in its place, once, with what to do and Try again, and Send is greyed")
    func theDamageInItsPlace() async throws {
        let review = try await Self.review(HostedSignatures.isDamaged)
        let sentence = #"Your signature in Gmail is damaged: it shows \240 where a character should be. "#
            + "Write it again in Gmail's settings."

        #expect(try Self.texts(in: ReviewSignaturePlace(review: review)) == [sentence, "Try again"])
        #expect(try Self.sendSays(review) == sentence)
        #expect(try Self.send(review).isDisabled())
        #expect(try ReviewMessage(review: review).inspect().find(button: "Try again").isDisabled() == false)
    }

    @Test("what is wrong with the signature is drawn whole, however little height its place is offered")
    func theRefusalIsNeverCutShort() async throws {
        func height(_ review: InvoiceReview, offered: CGFloat) -> CGFloat {
            NSHostingController(rootView: ReviewSignaturePlace(review: review))
                .sizeThatFits(in: CGSize(width: 356, height: offered)).height
        }
        let damaged = try await Self.review(HostedSignatures.isDamaged)
        let didNotLoad = try await Self.review(HostedSignatures.doesNotLoad)

        #expect(height(damaged, offered: 1) == height(damaged, offered: 1_000))
        #expect(height(didNotLoad, offered: 1) == height(didNotLoad, offered: 1_000))
        #expect(height(damaged, offered: 1) >= height(didNotLoad, offered: 1) + OvationType.signature.line)
    }

    @Test("Try again asks Gmail again, this time allowed to sign in, and the signature that arrives is drawn and frees Send",
          arguments: [false, true])
    func tryAgainLoadsIt(damagedAtFirst: Bool) async throws {
        let asks = Asks()
        let first = damagedAtFirst ? HostedSignatures.isDamaged : HostedSignatures.doesNotLoad
        let review = try await Self.review { mayAskToSignIn in
            asks.mayAskToSignIn.append(mayAskToSignIn)
            return await (asks.mayAskToSignIn.count == 1 ? first : HostedSignatures.loads)(mayAskToSignIn)
        }
        #expect(review.signature == (damagedAtFirst ? .damaged(octalEscape: #"\240"#) : .didNotLoad))

        try ReviewSignaturePlace(review: review).inspect().find(button: "Try again").tap()
        await review.signatureSettled()

        #expect(asks.mayAskToSignIn == [false, true])
        #expect(try Self.signatureLines(in: ReviewSignaturePlace(review: review))
            == ["Ada Marsh", "Marsh Studio", "marsh.example"])
        #expect(try Self.send(review).isDisabled() == false)
    }

    @Test("an empty message still says its own sentence under the box, whatever the signature is doing")
    func theEmptyMessageLineIsItsOwn() async throws {
        let review = try await Self.review(HostedSignatures.doesNotLoad)
        review.message = ""
        let all = try Self.texts(in: ReviewMessage(review: review))
        #expect(all.contains(InvoiceMail.emptyMessage))
        #expect(all.contains("Your signature didn't load from Gmail."))
    }

    @Test("a short signature takes its own height, and one longer than its place takes the place's and no more however long it is")
    func aLongSignatureScrollsInItsPlace() async throws {
        let short = try await Self.review(HostedSignatures.loads)
        let long = try await Self.review(HostedSignatures.loadsALongOne)
        let longer = try await Self.review(HostedSignatures.loading(HostedSignatures.longHTML + HostedSignatures.longHTML))
        func height(_ review: InvoiceReview) -> CGFloat {
            FixedSurfaceHeightTests.height(of: ReviewSignaturePlace(review: review), width: 358)
        }

        // The rule, and the room above and below the signature.
        let around: CGFloat = 1 + 8 + 10
        #expect(height(short) > around)
        #expect(height(short) < height(long))
        #expect(height(long) == ReviewSignaturePlace.tallest + around)
        #expect(height(longer) == height(long), "twice the signature made its place taller")
    }

    @Test("a load past two seconds says Still loading your signature under the bars, counting, and the bars and the waiting Send stay as they were")
    func aLongLoadSaysSoUnderTheBars() async throws {
        let hand = SecondHand(from: Self.day)
        defer { hand.stop() }
        let review = try await Self.review(HostedSignatures.neverAnswers, awaitingSignature: false, hand: hand)
        defer { review.stopLoadingSignature() }

        try await hand.pass(seconds: 1)
        #expect(try Self.texts(in: ReviewSignaturePlace(review: review)).isEmpty)

        try await hand.pass(seconds: 2)
        #expect(try Self.texts(in: ReviewSignaturePlace(review: review)) == ["Still loading your signature, 3s"])
        #expect(try Self.bars(in: ReviewSignaturePlace(review: review)) == [70, 110, 150, 170])
        #expect(try Self.send(review).isDisabled())
        #expect(try Self.sendSays(review) == "Waiting on your signature.")
    }

    @Test("a signature given no room keeps the room the bars and their still loading line take, so a crowded sheet scrolls its fields before it squeezes a signature")
    func theSmallestPlaceIsTheBarsAndTheirLine() async throws {
        let long = try await Self.review(HostedSignatures.loadsALongOne)
        let hand = SecondHand(from: Self.day)
        defer { hand.stop() }
        let loading = try await Self.review(HostedSignatures.neverAnswers, awaitingSignature: false, hand: hand)
        defer { loading.stopLoadingSignature() }
        func height(_ review: InvoiceReview) -> CGFloat {
            NSHostingController(rootView: ReviewSignaturePlace(review: review))
                .sizeThatFits(in: CGSize(width: 356, height: 1)).height
        }

        let bars = height(loading)
        try await hand.pass(seconds: 2)
        let barsAndLine = height(loading)

        #expect(bars > 0)
        #expect(barsAndLine - bars == 7 + OvationType.small.line,
                "the still loading line adds \(barsAndLine - bars) points, and its words stand \(OvationType.small.line)")
        #expect(height(long) == barsAndLine)
    }

    @Test("words Gmail colored keep their color; the rest take the sheet's own: its ink where they are bold, its accent on a link, its quiet ink otherwise")
    func wordsNobodyColoredTakeTheSheetsOwn() {
        typealias Style = SignatureMarkup.Style
        let red = SignatureMarkup.Shade(hex: 0xFF0000)
        #expect(SignatureDrawing.color(of: Style()) == OvationPalette.soft)
        #expect(SignatureDrawing.color(of: Style(bold: true)) == OvationPalette.ink)
        #expect(SignatureDrawing.color(of: Style(isLink: true)) == OvationPalette.accent)
        #expect(SignatureDrawing.color(of: Style(bold: true, isLink: true)) == OvationPalette.accent)
        #expect(SignatureDrawing.color(of: Style(bold: true, color: red, isLink: true)) == Color(hex: 0xFF0000))
    }

    @Test("a signature scrolled in its place fades at its foot while lines wait below, and stops once the last one is shown")
    func theFootFadesOnlyWhileMoreWaits() {
        #expect(ReviewSignaturePlace.continuesBelow(top: 0, shown: 132, whole: 263))
        #expect(ReviewSignaturePlace.continuesBelow(top: 100, shown: 132, whole: 263))
        #expect(!ReviewSignaturePlace.continuesBelow(top: 131, shown: 132, whole: 263))
        // A scroll pulled past its end reports more than the whole.
        #expect(!ReviewSignaturePlace.continuesBelow(top: 140, shown: 132, whole: 263))
        #expect(!ReviewSignaturePlace.continuesBelow(top: 0, shown: 132, whole: 132))
    }

    private final class Asks {
        var mayAskToSignIn: [Bool] = []
    }
}
