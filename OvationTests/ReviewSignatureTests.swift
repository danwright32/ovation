import BackstageGoogle
import CoreGraphics
import Foundation
import ImageIO
import Testing

/// A signature for a case that needs one, in names nobody has.
enum SignatureFixtures {
    static let mark = "https://pictures.example/mark.png"

    static let html = #"<div dir="ltr"><b>Ada Marsh</b><div>Marsh Studio</div>"#
        + #"<div><a href="https://marsh.example">marsh.example</a></div></div>"#

    static let htmlWithMark = #"<div dir="ltr"><img src="\#(mark)" width="96" height="24"><br>"#
        + #"<b>Ada Marsh</b><div>Marsh Studio</div></div>"#

    static var signature: ReviewSignature {
        get throws { try #require(ReviewSignature(html: html)) }
    }

    /// A load that answers at once with `signature`.
    static let loads: SignatureLoad = { _ in
        guard let signature = ReviewSignature(html: html) else {
            return .failure(.gmail(.noSignature))
        }
        return .success(signature)
    }

    /// A real picture's bytes, so what decodes them has something to decode.
    static func png(width: Int = 4, height: Int = 2) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Gmail's answer to the read of the account's addresses, holding this signature.
    static func sendAsList(_ signature: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "sendAs": [["sendAsEmail": "ada@marsh.example", "isPrimary": true, "signature": signature]],
        ])
    }

    static func answer(_ status: Int, to request: URLRequest) throws -> URLResponse {
        let url = try #require(request.url)
        return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
    }
}

/// Every request a stand in for the network was handed.
final class SeenRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []

    func record(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
}

/// ovation#1012. Signature markup read into what the sheet draws.
///
/// THE MARKUP IS READ AND NEVER RUN, so a case here asserts the model and nothing
/// else: what is not in the model is not drawn, and is not asked of the network.
struct SignatureMarkupTests {
    typealias Block = SignatureMarkup.Block
    typealias Style = SignatureMarkup.Style

    private static func words(_ text: String, _ change: (inout Style) -> Void = { _ in }) -> SignatureMarkup.Piece {
        var style = Style()
        change(&style)
        return .words(text, style)
    }

    @Test("each block is a line, a bold name is bold and a link is underlined and marked a link")
    func linesBoldAndLink() {
        let drawn = SignatureMarkup(html: SignatureFixtures.html)
        #expect(drawn.blocks == [
            .line([Self.words("Ada Marsh") { $0.bold = true }]),
            .line([Self.words("Marsh Studio")]),
            .line([Self.words("marsh.example") { $0.isLink = true; $0.underlined = true }]),
        ])
        #expect(drawn.pictureSources.isEmpty)
    }

    @Test("a script, a style sheet and a comment draw nothing, and what a script names is not a picture")
    func nothingRunsAndNothingHiddenIsDrawn() {
        let drawn = SignatureMarkup(html: """
            <script>fetch("https://elsewhere.example/steal.png")</script>
            <style>div { background: url(https://elsewhere.example/bg.png) }</style>
            <!-- <img src="https://elsewhere.example/comment.png"> -->
            <div onclick="alert(1)">Ada Marsh</div>
            <img src="https://pictures.example/mark.png" onerror="alert(2)">
            """)
        #expect(drawn.blocks == [
            .line([Self.words("Ada Marsh")]),
            .line([.picture(.init(source: "https://pictures.example/mark.png", width: nil, height: nil))]),
        ])
        #expect(drawn.pictureSources == ["https://pictures.example/mark.png"])
    }

    @Test("a picture's size is read from its attributes, or from its style where it has none")
    func pictureSizes() {
        let drawn = SignatureMarkup(html: """
            <img src="a.png" width="96" height="24"><br>\
            <img src="b.png" style="width: 120px; height:30px"><br>\
            <img src="c.png" width="50">
            """)
        #expect(drawn.blocks == [
            .line([.picture(.init(source: "a.png", width: 96, height: 24))]),
            .line([.picture(.init(source: "b.png", width: 120, height: 30))]),
            .line([.picture(.init(source: "c.png", width: 50, height: nil))]),
        ])
    }

    @Test("a picture named twice is one picture to fetch")
    func aPictureNamedTwiceIsFetchedOnce() {
        let drawn = SignatureMarkup(html: #"<img src="a.png"><img src="b.png"><img src="a.png">"#)
        #expect(drawn.pictureSources == ["a.png", "b.png"])
    }

    @Test("a table is rows of cells, each cell holding its own lines")
    func tables() {
        let drawn = SignatureMarkup(html: """
            <table><tbody><tr>\
            <td><img src="a.png" width="40" height="40"></td>\
            <td><b>Ada Marsh</b><br>Marsh Studio</td>\
            </tr></tbody></table>
            """)
        #expect(drawn.blocks == [
            .table([[
                [.line([.picture(.init(source: "a.png", width: 40, height: 40))])],
                [.line([Self.words("Ada Marsh") { $0.bold = true }]), .line([Self.words("Marsh Studio")])],
            ]]),
        ])
    }

    @Test("color and size are read from a style and from a font element, and end where their element ends")
    func colorAndSize() {
        let drawn = SignatureMarkup(html: """
            <span style="color: rgb(59, 43, 33); font-size: 17px">A</span>\
            <font color="#888888" size="1">b</font>c
            """)
        #expect(drawn.blocks == [
            .line([
                Self.words("A") { $0.color = .init(hex: 0x3B2B21); $0.size = 17 },
                Self.words("b") { $0.color = .init(hex: 0x888888); $0.size = 10 },
                Self.words("c"),
            ]),
        ])
    }

    @Test("italic, underline and strike through are read from elements and from a style")
    func otherFormatting() {
        let drawn = SignatureMarkup(html: """
            <i>a</i><u>b</u><s>c</s>\
            <span style="font-style: italic; text-decoration: underline line-through; font-weight: 700">d</span>
            """)
        #expect(drawn.blocks == [
            .line([
                Self.words("a") { $0.italic = true },
                Self.words("b") { $0.underlined = true },
                Self.words("c") { $0.struck = true },
                Self.words("d") { $0.italic = true; $0.underlined = true; $0.struck = true; $0.bold = true },
            ]),
        ])
    }

    @Test("spacing in the source is one space, a named character is that character, and a break on an empty line is a blank line")
    func spacingEntitiesAndBlankLines() {
        let drawn = SignatureMarkup(html: "<div>  Ada&nbsp;Marsh  &amp;\n   Co&#46; </div><br><div>&lt;x&gt;</div>")
        #expect(drawn.blocks == [
            .line([Self.words("Ada\u{00A0}Marsh & Co.")]),
            .line([]),
            .line([Self.words("<x>")]),
        ])
    }

    @Test("a Windows line break in the source is spacing like any other, and draws no character of its own")
    func windowsLineBreaksAreSpacing() {
        let drawn = SignatureMarkup(html: "<div>Ada\r\nMarsh&nbsp;Studio</div>\r\n<div>\r\n  Marsh\r\n\r\nCo\r\n</div>")
        #expect(drawn.blocks == [
            .line([Self.words("Ada Marsh\u{00A0}Studio")]),
            .line([Self.words("Marsh Co")]),
        ])
    }

    @Test("blank lines before and after the signature are not part of it")
    func blankLinesAtTheEndsAreDropped() {
        let drawn = SignatureMarkup(html: "<br><br><div>Ada Marsh</div><br><br>")
        #expect(drawn.blocks == [.line([Self.words("Ada Marsh")])])
    }

    @Test("markup cut off inside a tag draws what came before it")
    func cutOffMarkup() {
        let drawn = SignatureMarkup(html: "<div>Ada Marsh</div><img src=\"a.png")
        #expect(drawn.blocks == [.line([Self.words("Ada Marsh")])])
        #expect(drawn.pictureSources.isEmpty)
    }

    @Test("markup that draws nothing has no blocks")
    func nothingToDraw() {
        #expect(SignatureMarkup(html: "<div><br></div>  <script>x</script>").blocks.isEmpty)
    }
}

/// ovation#1012, PRD 52i to 52k. The read of the signature, with its pictures, and
/// every way it ends with no signature.
///
/// A FAKE SIGN IN AND A FAKE NETWORK, both handed in, so nothing here opens a
/// browser or reaches Google. The package's own session refuses inside a test run,
/// so a case that forgot to hand one in fails by name.
@MainActor
struct SignatureLoadTests {

    private struct Network {
        let gmail = SeenRequests()
        let pictures = SeenRequests()
    }

    private static func gmail(answering html: String, status: Int = 200,
                              seen: SeenRequests) -> OvationGmail.Fetch {
        { request in
            seen.record(request)
            return (try SignatureFixtures.sendAsList(html), try SignatureFixtures.answer(status, to: request))
        }
    }

    private static func pictures(_ bytes: Data?, status: Int = 200, seen: SeenRequests) -> OvationGmail.Fetch {
        { request in
            seen.record(request)
            return (bytes ?? Data("not a picture".utf8), try SignatureFixtures.answer(status, to: request))
        }
    }

    private static func load(_ html: String, mayAskToSignIn: Bool = false,
                             connection: FakeConnection? = FakeConnection(connected: true, connectFails: false),
                             gmailStatus: Int = 200, picture: Data? = nil, pictureStatus: Int = 200,
                             network: Network = Network()) async throws
        -> Result<ReviewSignature, SignatureUnavailable> {
        let bytes = try picture ?? SignatureFixtures.png()
        return await OvationGmail.signature(
            mayAskToSignIn: mayAskToSignIn, connection: { connection },
            gmail: gmail(answering: html, status: gmailStatus, seen: network.gmail),
            pictures: pictures(bytes, status: pictureStatus, seen: network.pictures))
    }

    private static func failure(_ result: Result<ReviewSignature, SignatureUnavailable>) -> SignatureUnavailable? {
        if case .failure(let why) = result { return why }
        return nil
    }

    @Test("the signature Gmail holds comes back with its HTML untouched, its words, and what the sheet draws")
    func aSignatureLoads() async throws {
        let stored = "  \(SignatureFixtures.html)\n"
        let network = Network()
        let loaded = try await Self.load(stored, network: network).get()

        #expect(loaded.message.html == stored, "what the mail carries is Gmail's HTML, byte for byte")
        #expect(try loaded.message == GmailSignature.messageSignature(fromHTML: stored))
        #expect(loaded.message.plainText.hasPrefix("Ada Marsh\nMarsh Studio\n"))
        #expect(loaded.drawn == SignatureMarkup(html: stored))
        #expect(network.gmail.all.map(\.url?.absoluteString)
            == ["https://gmail.googleapis.com/gmail/v1/users/me/settings/sendAs"])
        #expect(network.gmail.all.first?.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(network.pictures.all.isEmpty, "a signature naming no picture fetches none")
    }

    @Test("a signature written with Windows line breaks reaches the sheet and the email as ordinary spacing, its HTML untouched")
    func windowsLineBreaksLoad() async throws {
        let stored = "<div dir=\"ltr\"><b>Ada\r\nMarsh</b>\r\n<div>Marsh\r\nStudio</div>\r\n</div>\r\n"
        let loaded = try await Self.load(stored).get()

        #expect(loaded.drawn.blocks == [
            .line([.words("Ada Marsh", SignatureMarkup.Style(bold: true))]),
            .line([.words("Marsh Studio", SignatureMarkup.Style())]),
        ])
        #expect(loaded.message.html == stored, "what the mail carries is Gmail's HTML, byte for byte")
        #expect(loaded.message.plainText == "Ada Marsh\nMarsh Studio")
        #expect(!loaded.message.plainText.unicodeScalars.contains("\r"))
    }

    @Test("a picture the signature names is fetched once while it loads, from its own address, without the Gmail token")
    func picturesAreFetchedAtTheLoad() async throws {
        let twice = SignatureFixtures.htmlWithMark + #"<img src="\#(SignatureFixtures.mark)">"#
        let network = Network()
        let bytes = try SignatureFixtures.png()
        let loaded = try await Self.load(twice, picture: bytes, network: network).get()

        #expect(network.pictures.all.map(\.url?.absoluteString) == [SignatureFixtures.mark])
        #expect(network.pictures.all.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil },
                "the Gmail token went to wherever a picture lives")
        #expect(loaded.pictures[SignatureFixtures.mark]?.bytes == bytes)
        #expect(loaded.pictures[SignatureFixtures.mark]?.image.width == 4)
    }

    @Test("a picture written into the markup itself is read in place and nothing is fetched for it")
    func anInlinePictureIsNotFetched() async throws {
        let source = "data:image/png;base64," + (try SignatureFixtures.png()).base64EncodedString()
        let network = Network()
        let loaded = try await Self.load(#"<img src="\#(source)">"#, network: network).get()

        #expect(loaded.pictures[source] != nil)
        #expect(network.pictures.all.isEmpty)
    }

    @Test("a build that does not reach Gmail has no signature, and asks nothing of the network")
    func aBuildWithoutGmail() async throws {
        let network = Network()
        let result = try await Self.load(SignatureFixtures.html, connection: nil, network: network)
        #expect(Self.failure(result) == .thisBuildDoesNotReachGmail)
        #expect(network.gmail.all.isEmpty)
    }

    @Test("a sign in that cannot be set up says so")
    func aSetupFailure() async {
        let result = await OvationGmail.signature(
            mayAskToSignIn: true, connection: { throw FakeConnection.Failure.broken },
            gmail: { _ in throw URLError(.badURL) }, pictures: { _ in throw URLError(.badURL) })
        guard case .couldNotSetUp = Self.failure(result) else {
            Issue.record("got \(result)")
            return
        }
    }

    @Test("opening a sheet never signs in: with nobody signed in there is no signature and no browser")
    func notSignedInAtTheOpen() async throws {
        let connection = FakeConnection(connected: false, connectFails: false)
        let network = Network()
        let result = try await Self.load(SignatureFixtures.html, mayAskToSignIn: false,
                                         connection: connection, network: network)
        #expect(Self.failure(result) == .notSignedIn)
        #expect(connection.connects == 0)
        #expect(network.gmail.all.isEmpty)
    }

    @Test("a load Dan asked for signs in once, then reads the signature")
    func tryAgainSignsIn() async throws {
        let connection = FakeConnection(connected: false, connectFails: false)
        let loaded = try await Self.load(SignatureFixtures.html, mayAskToSignIn: true, connection: connection).get()
        #expect(connection.connects == 1)
        #expect(loaded.message.html == SignatureFixtures.html)
    }

    @Test("a sign in that does not finish says so, and Gmail is not asked")
    func aFailedSignIn() async throws {
        let connection = FakeConnection(connected: false, connectFails: true)
        let network = Network()
        let result = try await Self.load(SignatureFixtures.html, mayAskToSignIn: true,
                                         connection: connection, network: network)
        guard case .couldNotSignIn = Self.failure(result) else {
            Issue.record("got \(result)")
            return
        }
        #expect(network.gmail.all.isEmpty)
    }

    @Test("access Gmail no longer honors is its own answer, and the sign in is told so the next try signs in again")
    func expiredAccess() async throws {
        let connection = FakeConnection(connected: true, connectFails: false)
        let result = try await Self.load(SignatureFixtures.html, connection: connection, gmailStatus: 401)
        #expect(Self.failure(result) == .gmail(.authExpired))
        #expect(connection.expirySignals == 1)
    }

    @Test("a refusal from Gmail is passed on with its status, and the sign in is left alone")
    func aRefusal() async throws {
        let connection = FakeConnection(connected: true, connectFails: false)
        let result = try await Self.load(SignatureFixtures.html, connection: connection, gmailStatus: 500)
        guard case .gmail(.refused(status: 500, detail: _)) = Self.failure(result) else {
            Issue.record("got \(result)")
            return
        }
        #expect(connection.expirySignals == 0)
    }

    @Test("an account with no signature set has no signature: nothing is sent unsigned")
    func noSignatureSet() async throws {
        let result = try await Self.load("<div><br></div>")
        #expect(Self.failure(result) == .gmail(.noSignature))
    }

    @Test("a read stopped before Gmail answered is canceled, in both shapes a stopped request takes, and a request that died is no answer",
          arguments: [0, 1, 2])
    func stoppedAndDeadRequests(which: Int) async {
        let thrown: any Error = [CancellationError(), URLError(.cancelled), URLError(.timedOut)][which]
        let result = await OvationGmail.signature(
            mayAskToSignIn: false, connection: { FakeConnection(connected: true, connectFails: false) },
            gmail: { _ in throw thrown }, pictures: { _ in throw URLError(.badURL) })
        if which < 2 {
            #expect(Self.failure(result) == .gmail(.canceled))
        } else {
            guard case .gmail(.noAnswer) = Self.failure(result) else {
                Issue.record("got \(result)")
                return
            }
        }
    }

    @Test("a picture that does not arrive is no signature at all, never the signature without its mark",
          arguments: [404, 500])
    func aPictureRefused(status: Int) async throws {
        let result = try await Self.load(SignatureFixtures.htmlWithMark, pictureStatus: status)
        #expect(Self.failure(result)
            == .pictureDidNotLoad(source: SignatureFixtures.mark, why: "HTTP \(status)"))
    }

    @Test("bytes that are not a picture are no signature")
    func notAPicture() async throws {
        let result = try await Self.load(SignatureFixtures.htmlWithMark, picture: Data("<html>".utf8))
        #expect(Self.failure(result)
            == .pictureDidNotLoad(source: SignatureFixtures.mark, why: "what arrived is not a picture"))
    }

    @Test("a picture whose request dies is no signature")
    func aPictureRequestDies() async throws {
        let result = await OvationGmail.signature(
            mayAskToSignIn: false, connection: { FakeConnection(connected: true, connectFails: false) },
            gmail: Self.gmail(answering: SignatureFixtures.htmlWithMark, seen: SeenRequests()),
            pictures: { _ in throw URLError(.timedOut) })
        guard case .pictureDidNotLoad(source: SignatureFixtures.mark, why: _) = Self.failure(result) else {
            Issue.record("got \(result)")
            return
        }
    }

    @Test("a picture fetch stopped because its sheet closed is a stopped read, in both shapes a stopped request takes, and is not logged as a fault",
          arguments: [0, 1])
    func aPictureFetchStopped(which: Int) async {
        let thrown: any Error = [CancellationError(), URLError(.cancelled)][which]
        let result = await OvationGmail.signature(
            mayAskToSignIn: false, connection: { FakeConnection(connected: true, connectFails: false) },
            gmail: Self.gmail(answering: SignatureFixtures.htmlWithMark, seen: SeenRequests()),
            pictures: { _ in throw thrown })
        #expect(Self.failure(result) == .pictureStopped(source: SignatureFixtures.mark))
        #expect(Self.failure(result)?.isLoggedAsFault == false)
    }

    @Test("a load stopped while signing in or asking for access is a stopped read, in both shapes a stopped request takes, and is not logged as a fault",
          arguments: [(false, 0), (false, 1), (true, 0), (true, 1)])
    func aSignInStopped(atConnect: Bool, which: Int) async {
        let thrown: any Error = [CancellationError(), URLError(.cancelled)][which]
        let connection = FakeConnection(connected: !atConnect, connectFails: false)
        if atConnect { connection.connectThrows = thrown } else { connection.tokenThrows = thrown }
        let gmail = SeenRequests()
        let result = await OvationGmail.signature(
            mayAskToSignIn: true, connection: { connection },
            gmail: Self.gmail(answering: SignatureFixtures.html, seen: gmail),
            pictures: { _ in throw URLError(.badURL) })
        #expect(Self.failure(result) == .signInStopped)
        #expect(Self.failure(result)?.isLoggedAsFault == false)
        #expect(gmail.all.isEmpty)
    }

    @Test("a sign in or access request that fails for any other reason is still a failed sign in, logged as a fault")
    func aSignInThatFailsIsNotStopped() async {
        let connection = FakeConnection(connected: true, connectFails: false)
        connection.tokenThrows = URLError(.notConnectedToInternet)
        let result = await OvationGmail.signature(
            mayAskToSignIn: false, connection: { connection },
            gmail: Self.gmail(answering: SignatureFixtures.html, seen: SeenRequests()),
            pictures: { _ in throw URLError(.badURL) })
        guard case .couldNotSignIn = Self.failure(result) else {
            Issue.record("got \(result)")
            return
        }
        #expect(Self.failure(result)?.isLoggedAsFault == true)
    }

    @Test("only a read that was stopped is kept out of the fault log")
    func whatIsLoggedAsAFault() {
        #expect(SignatureUnavailable.signInStopped.isLoggedAsFault == false)
        #expect(SignatureUnavailable.couldNotSignIn("a").isLoggedAsFault)
        #expect(SignatureUnavailable.pictureStopped(source: "a").isLoggedAsFault == false)
        #expect(SignatureUnavailable.gmail(.canceled).isLoggedAsFault == false)
        #expect(SignatureUnavailable.pictureDidNotLoad(source: "a", why: "HTTP 500").isLoggedAsFault)
        #expect(SignatureUnavailable.gmail(.noAnswer("a")).isLoggedAsFault)
        #expect(SignatureUnavailable.notSignedIn.isLoggedAsFault)
    }

    @Test("a picture is fetched only over https: any other address is no signature and is never asked for",
          arguments: ["http://pictures.example/mark.png", "file:///etc/hosts", "cid:mark", "mark.png"])
    func onlyHTTPS(source: String) async throws {
        let network = Network()
        let result = try await Self.load(#"<div>Ada Marsh</div><img src="\#(source)">"#, network: network)
        #expect(Self.failure(result) == .pictureDidNotLoad(source: source, why: "it is not an https address"))
        #expect(network.pictures.all.isEmpty)
    }

    @Test("every cause has its own words for the log")
    func everyCauseIsWorded() {
        let causes: [SignatureUnavailable] = [
            .thisBuildDoesNotReachGmail, .couldNotSetUp("a"), .notSignedIn, .couldNotSignIn("b"), .signInStopped,
            .pictureDidNotLoad(source: "c", why: "d"), .pictureStopped(source: "c"),
            .gmail(.noAnswer("e")), .gmail(.canceled), .gmail(.authExpired), .gmail(.grantCannotRead("f")),
            .gmail(.refused(status: 500, detail: "g")), .gmail(.unreadable(reason: "h")),
            .gmail(.noPrimaryAddress), .gmail(.noSignature), .gmail(.damaged(octalEscape: "i")),
        ]
        let reasons = causes.map(\.reason)
        #expect(Set(reasons).count == causes.count)
        #expect(reasons.allSatisfy { $0.hasSuffix(".") })
    }

    @Test("a signature value is whole or it is not one: it cannot be made without a picture it names")
    func aSignatureIsWhole() throws {
        #expect(ReviewSignature(html: SignatureFixtures.htmlWithMark) == nil)
        #expect(ReviewSignature(html: "<div><br></div>") == nil)
        #expect(ReviewSignature(html: #"<div>Ada\240Marsh</div>"#) == nil)
        let picture = try #require(SignaturePicture(bytes: try SignatureFixtures.png()))
        #expect(ReviewSignature(html: SignatureFixtures.htmlWithMark,
                                pictures: [SignatureFixtures.mark: picture]) != nil)
    }
}
