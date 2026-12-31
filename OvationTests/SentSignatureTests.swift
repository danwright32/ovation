import BackstageGoogle
import Foundation
import SwiftData
import Testing

@MainActor
struct SentSignatureTests {

    typealias Email = ReviewedEmail.Kind

    private static func signature(outer: String, middle: String, inner: String) -> String {
        #"<div dir="ltr" style="\#(outer)color:rgb(31,24,18)"><div style="\#(middle)padding:4px">"#
            + #"<table style="\#(inner)width:240px"><tbody><tr>"#
            + #"<td style="border-top:2px solid rgb(31,24,18)"><b>Ada Marsh</b><div>Marsh Studio</div></td>"#
            + "</tr></tbody></table></div></div>"
    }

    private static let whiteBorders = signature(outer: "border:1px solid rgb(255,255,255);",
                                                middle: "border:1px solid #fefefe;",
                                                inner: "border:1px solid white;")
    private static let withoutThem = signature(outer: "", middle: "", inner: "")
    private static let damaged = #"<div dir="ltr"><b>Ada\240Marsh</b><div>Marsh Studio</div></div>"#

    private static func load(_ stored: String) async -> Result<ReviewSignature, SignatureUnavailable> {
        await OvationGmail.signature(
            mayAskToSignIn: false,
            connection: { FakeConnection(connected: true, connectFails: false) },
            gmail: { (try SignatureFixtures.sendAsList(stored), try SignatureFixtures.answer(200, to: $0)) },
            pictures: { _ in throw URLError(.badURL) })
    }

    private static func review(_ email: Email, signedWith stored: String, settings: URL,
                               posting posted: SeenRequests) async throws -> InvoiceReview {
        try await ReviewedEmail.open(email, settings: settings, signature: { _ in await load(stored) }) { request in
            posted.record(request)
            return (Data(#"{"id":"m1","threadId":"t1"}"#.utf8), try SignatureFixtures.answer(200, to: request))
        }.review
    }

    @Test("an email signed with three nested near white borders carries none of them and the rest exactly as Gmail holds it, which is what the sheet drew",
          arguments: Email.allCases)
    func noWhiteBoxIsSent(email: Email) async throws {
        let posted = SeenRequests()
        let settings = try ReviewedEmail.settingsFile()
        defer { try? FileManager.default.removeItem(at: settings.deletingLastPathComponent()) }
        let review = try await Self.review(email, signedWith: Self.whiteBorders, settings: settings, posting: posted)
        guard case .loaded(let shown) = review.signature else {
            Issue.record("the signature is \(review.signature)")
            return
        }

        await review.send()

        let posts = posted.all.filter { $0.httpMethod == "POST" }
        #expect(posts.count == 1, "the send ended \(review.state)")
        let mail = try GmailSenderSetupTests.rawMessage(posts.first)
        let start = try #require(mail.range(of: #"<div dir="ltr" style=""#)?.lowerBound)
        let end = try #require(mail.range(of: "</table></div></div>")?.upperBound)
        let sent = String(mail[start..<end])
        #expect(sent == Self.withoutThem)
        for border in ["rgb(255,255,255)", "#fefefe", "solid white"] {
            #expect(!mail.contains(border), "the \(email) went out with a border of \(border)")
        }
        #expect(shown.message.html == sent, "the sheet was handed other HTML than the client got")
        #expect(shown.drawn == SignatureMarkup(html: sent), "the sheet drew other HTML than the client got")
    }

    @Test("a signature holding a character's bytes typed out is refused as damaged, saying what it holds and what to do")
    func aDamagedSignatureSaysSo() async {
        guard case .failure(let why) = await Self.load(Self.damaged) else {
            Issue.record("a damaged signature loaded")
            return
        }
        #expect(why.reason == #"The signature in Gmail is damaged (it holds \240 where a character should be). "#
            + "Write it again in Gmail's settings, then try again.")
        #expect(why.isLoggedAsFault)
    }

    @Test("a damaged signature leaves the sheet saying it is damaged, and no email goes, with it or without it",
          arguments: Email.allCases)
    func nothingGoesWithADamagedSignature(email: Email) async throws {
        let posted = SeenRequests()
        let settings = try ReviewedEmail.settingsFile()
        defer { try? FileManager.default.removeItem(at: settings.deletingLastPathComponent()) }
        let review = try await Self.review(email, signedWith: Self.damaged, settings: settings, posting: posted)

        let sentence = #"Your signature in Gmail is damaged: it shows \240 where a character should be. "#
            + "Write it again in Gmail's settings."
        #expect(review.signature == .damaged(octalEscape: #"\240"#))
        #expect(review.whySendIsWaiting == sentence)

        await review.send()

        #expect(review.state == .refused(sentence))
        #expect(posted.all.isEmpty, "the \(email) was handed to Gmail")
    }
}
