import AppKit
import SwiftUI
import Testing
@testable import Ovation

/// ovation#318 B7. Pictures of the real sheet, for Dan to judge before it merges.
///
/// LIGHT ONLY, SINCE ovation#479. This suite used to file a dark picture beside
/// two of the light ones, as separate deliverables that nothing compared. The sheet
/// is pinned to light like every other screen, and `AppearanceParityTests` now
/// refuses any difference between the two, so a dark picture here would be a
/// second copy of one already required to match, reading as a comparison somebody
/// made. The numbers the dark pictures held are left unused rather than renumbered,
/// so a picture keeps its name from one run to the next.
///
/// WHY A REAL WINDOW AND NOT A PREVIEW RENDERER. The page is a PDFKit view inside
/// an NSViewRepresentable, and SwiftUI's ImageRenderer does not draw those: the one
/// thing worth looking at would come out blank, and a blank page area in a
/// screenshot reads as a layout fault rather than as a limitation of the camera
/// (L115). So the sheet is hosted in an NSWindow that is never ordered front, laid
/// out, and captured from its own layer.
///
/// THE PAGE IN EACH PICTURE IS THE CAMERA'S DRAWING (ovation#374). PDFKit does not
/// draw into that capture either, so `OffscreenShot` draws the page the sheet's PDF
/// view holds into the area it occupies and marks it, in magenta, as not the live
/// view. `OffscreenShotPageTests` below reads the ink and the mark back out of the
/// picture.
///
/// IT RUNS ON EVERY RUN (ovation#383): scripts/run-tests.sh always names a folder,
/// and CI keeps the pictures as an artifact. Run some other way, it still SAYS WHEN IT
/// DID NOTHING. With no directory named it writes
/// nothing and reports that, because a capture run that quietly produced no files
/// is indistinguishable from one whose pictures were never looked at (L98). The
/// variable carries the TEST_RUNNER_ prefix because the shell's environment does
/// not otherwise reach the test process.
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ReviewSheetShotTests {

    /// BOTH SPELLINGS, and that is not belt and braces. `xcodebuild` forwards only
    /// variables named TEST_RUNNER_<NAME> into the test process, and it STRIPS the
    /// prefix on the way in, so the name here is the bare one; a test run directly
    /// from a shell sees the name it was given. Reading one of the two would work
    /// on one route and silently capture nothing on the other, which is the state
    /// this suite exists to make impossible to mistake for success (L98).
    private static var outputDirectory: URL? {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["OVATION_SHOT_DIR"]
            ?? environment["TEST_RUNNER_OVATION_SHOT_DIR"] ?? ""
        return named.isEmpty ? nil : URL(fileURLWithPath: named)
    }

    @Test("the sheet is captured, or it says it captured nothing")
    func captureTheSheet() throws {
        guard let directory = Self.outputDirectory else {
            print("REVIEW SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var written: [String] = []
        for shot in Shot.all {
            let presenter = try ReviewSampleWorld.presenter(for: shot.sample)
            let page = InvoicePage()
            try presenter.show(on: page)
            let sheet = ReviewSheet(presenter: presenter, page: page, close: {})
                .environment(\.colorScheme, shot.scheme)
            let url = directory.appending(path: shot.fileName)
            try OffscreenShot.capture(sheet, size: shot.size, scheme: shot.scheme, to: url)
            written.append(shot.fileName)
        }

        // AND THE PAGE ITSELF, as a PDF beside the pictures. The page in each
        // picture above is the camera's drawing of it, at the sheet's size, and is
        // marked as such (ovation#374); this is the page at full resolution, to be
        // judged on its own. The bytes written here are the ones the sheet was
        // handed, which are the ones a send would attach (PRD 10c).
        let pagePresenter = try ReviewSampleWorld.presenter(for: .ordinary)
        let page = InvoicePage()
        try pagePresenter.show(on: page)
        let bytes = try #require(page.bytes)
        try bytes.write(to: directory.appending(path: "00-the-page-itself.pdf"))
        written.append("00-the-page-itself.pdf")

        #expect(written.count == Shot.all.count + 1)
        print("REVIEW SHOTS: wrote \(written.count) file(s) to \(directory.path)")
    }

    // MARK: floating over the window (ovation#547)

    /// THE SHEET AS IT SITS IN THE WINDOW, floating centred below the title bar with
    /// every corner rounded (PRD 48a), at the smallest window, where it gives up height,
    /// and a roomy one, in both appearances as the issue asked; the sheet is pinned to
    /// light, so the two are expected to match.
    @Test("the sheet floating in the window is captured, or it says it captured nothing")
    func captureTheSheetFloating() throws {
        guard let directory = Self.outputDirectory else {
            print("REVIEW FLOATING SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written = 0
        for size in [CGSize(width: OvationWindow.minimumWidth, height: OvationWindow.minimumHeight),
                     CGSize(width: 1064, height: 900)] {
            for scheme in [ColorScheme.light, .dark] {
                let presenter = try ReviewSampleWorld.presenter(for: .ordinary)
                let page = InvoicePage()
                try presenter.show(on: page)
                let floating = FloatingSheet(below: ShellView.titleBarHeight, dim: .deep, reach: .container,
                                             place: .centered, lift: .sheet) {
                    ReviewSheet(presenter: presenter, page: page, close: {})
                }
                let name = "20-floating-\(Int(size.width))x\(Int(size.height))-"
                    + (scheme == .light ? "light" : "dark") + ".png"
                try OffscreenShot.capture(floating, size: size, scheme: scheme,
                                          to: directory.appending(path: name))
                written += 1
            }
        }
        #expect(written == 4)
        print("REVIEW FLOATING SHOTS: wrote \(written) file(s) to \(directory.path)")
    }

    @Test("the opened page is captured over the whole window at three sizes, or it says it captured nothing")
    func captureTheOpenedPage() throws {
        guard let directory = Self.outputDirectory else {
            print("OPENED PAGE SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for size in [CGSize(width: 868, height: 620), CGSize(width: 1064, height: 621), CGSize(width: 1180, height: 820)] {
            let presenter = try ReviewSampleWorld.presenter(for: .ordinary)
            let page = InvoicePage()
            try presenter.show(on: page)
            try presenter.openPage()
            let shell = ShellView(shell: ShellPresenter(selected: .invoices, rosterHasWork: { false }),
                                  roster: RosterPresenter(clients: [], write: { _, _ in }),
                                  problems: ProblemsStore(journal: InMemoryProblemsJournal()),
                                  now: { Date(timeIntervalSince1970: 1_790_000_000) })
                .overlay { ReviewOverWindow(presenter: presenter, page: page, close: {}) }
            try OffscreenShot.capture(shell, size: size, scheme: .light, onlyTheFrontPage: true,
                                      to: directory.appending(path: "opened-\(Int(size.width)).png"))
        }
        print("OPENED PAGE SHOTS: wrote 3 file(s) to \(directory.path)")
    }

    // MARK: the send (ovation#42)

    /// THE SHEET OVER A REAL REVIEW, in every state the send can put it in, so the
    /// Send half is judged by being looked at like the rest (L606). The review is
    /// built the way the app builds one, over an in-memory store, and each state is
    /// set on it; a stand in Gmail is never asked, because no picture presses Send.
    @Test("the send states are captured, or it says it captured nothing")
    func captureTheSendStates() async throws {
        guard let directory = Self.outputDirectory else {
            print("REVIEW SEND SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        var written = 0
        for state in SendShot.all {
            let hand = state.signatureWaited > 0 ? SecondHand(from: day) : nil
            defer { hand?.stop() }
            let review = try await Self.review(redirected: state.redirected, dueToday: state.dueToday, day: day,
                                               signature: state.signature,
                                               awaitingSignature: !state.signatureStillLoading,
                                               hand: hand)
            // A picture of the signature still being asked for holds its ask open,
            // and letting go of it here is what ends that ask.
            defer { review.stopLoadingSignature() }
            try await hand?.pass(seconds: state.signatureWaited)
            review.state = state.state(day)
            let presenter = review.presenter
            let page = InvoicePage()
            try presenter.show(on: page)
            let sheet = ReviewSheet(presenter: presenter, review: review, page: page, close: {})
            try OffscreenShot.capture(sheet, size: CGSize(width: 1352, height: 878), scheme: .light,
                                      to: directory.appending(path: state.fileName))
            written += 1
        }
        #expect(written == SendShot.all.count)
        print("REVIEW SEND SHOTS: wrote \(written) file(s) to \(directory.path)")
    }

    private struct CopyToShot {
        let name: String
        var redirected = false
        var copied = 0
        var typed: String?
        var state = ReviewSendState.ready
    }

    private static let copyToShots: [CopyToShot] = {
        let sent = ReviewSendState.sent(at: Date(timeIntervalSince1970: 1_790_000_000), to: ["booker@example.com"],
                                        copied: ["person1@example.com", "person2@example.com"])
        return [
            CopyToShot(name: "nobody"), CopyToShot(name: "typing", copied: 1, typed: "treasurer@cedarhillyo.example"),
            CopyToShot(name: "two", copied: 2), CopyToShot(name: "unreadable", typed: "treasurer@cedarhillyo"),
            CopyToShot(name: "many", copied: 12), CopyToShot(name: "test-address", redirected: true, copied: 2),
            CopyToShot(name: "sent", copied: 2, state: sent),
        ]
    }()

    private static func copying(_ shot: CopyToShot) async throws -> InvoiceReview {
        let review = try await review(redirected: shot.redirected, dueToday: false,
                                      day: Date(timeIntervalSince1970: 1_790_000_000))
        for person in 0..<shot.copied {
            review.copyTo.addSomeone()
            review.copyTo.type("person\(person + 1)@example.com")
            review.finishCopyingTo()
        }
        if let typed = shot.typed {
            review.copyTo.addSomeone()
            review.copyTo.type(typed)
        }
        if shot.name == "unreadable" { review.finishCopyingTo() }
        review.state = shot.state
        return review
    }

    @Test("each state of the Copy to row is captured at two window sizes in both appearances, or it says it captured nothing")
    func captureTheCopyToRow() async throws {
        guard let directory = Self.outputDirectory else {
            print("COPY TO SHOTS: no TEST_RUNNER_OVATION_SHOT_DIR, so nothing was captured.")
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let smallest = CGSize(width: OvationWindow.minimumWidth, height: OvationWindow.minimumHeight)
        for shot in Self.copyToShots {
            for size in [smallest, CGSize(width: 1180, height: 820)] {
                for scheme in [ColorScheme.light, .dark] {
                    let review = try await Self.copying(shot)
                    let page = InvoicePage()
                    try review.presenter.show(on: page)
                    let floating = FloatingSheet(below: ShellView.titleBarHeight, dim: .deep, reach: .container,
                                                 place: .centered, lift: .sheet) {
                        ReviewSheet(presenter: review.presenter, review: review, page: page, close: {})
                    }
                    let name = "21-copy-to-\(shot.name)-\(Int(size.width))x\(Int(size.height))-\(scheme == .light ? "light" : "dark").png"
                    try OffscreenShot.capture(floating, size: size, scheme: scheme, to: directory.appending(path: name))
                }
            }
        }
        print("COPY TO SHOTS: wrote \(Self.copyToShots.count * 4) file(s) to \(directory.path)")
    }

    @MainActor
    private struct SendShot {
        let fileName: String
        let redirected: Bool
        var dueToday = false
        /// How the signature answers, and whether the picture is of the sheet while
        /// it has not (ovation#1012).
        var signature: SignatureLoad = HostedSignatures.loads
        var signatureStillLoading = false
        /// How many seconds the signature has been asked for when the picture is
        /// taken, on a clock the picture moves itself.
        var signatureWaited = 0
        let state: (Date) -> ReviewSendState

        /// COMPUTED, not stored: each carries a closure, which a shared constant may not.
        static var all: [SendShot] { [
            SendShot(fileName: "09-send-ready-light.png", redirected: false, state: { _ in .ready }),
            SendShot(fileName: "10-send-ready-to-test-address-light.png", redirected: true, state: { _ in .ready }),
            SendShot(fileName: "11-sending-light.png", redirected: false,
                     state: { .working(since: $0.addingTimeInterval(-3)) }),
            SendShot(fileName: "12-sent-light.png", redirected: false,
                     state: { .sent(at: $0, to: ["booker@example.com"], copied: []) }),
            SendShot(fileName: "13-not-sent-light.png", redirected: false,
                     state: { _ in .refused("Gmail refused it: invalid recipient. Nothing was sent, and this is still a draft.") }),
            SendShot(fileName: "14-could-not-tell-light.png", redirected: false,
                     state: { _ in .couldNotTell("Gmail did not answer (the request timed out), so Ovation cannot tell whether it went. It will not be sent again until that is settled.") }),
            // BOTH BANDS AT ONCE, so the order is judged by being seen: the send that
            // will not reach the client is said first, above the due date.
            SendShot(fileName: "15-test-address-and-due-today-light.png", redirected: true,
                     dueToday: true, state: { _ in .ready }),
            // THE SIGNATURE'S OTHER STATES (PRD 52i to 52k). Every picture above has
            // one that loaded; these are it being asked for, not loading, drawn with
            // its picture, and too long for its place.
            SendShot(fileName: "16-signature-loading-light.png", redirected: false,
                     signature: HostedSignatures.neverAnswers, signatureStillLoading: true,
                     state: { _ in .ready }),
            SendShot(fileName: "17-signature-did-not-load-light.png", redirected: false,
                     signature: HostedSignatures.doesNotLoad, state: { _ in .ready }),
            SendShot(fileName: "18-signature-with-a-picture-light.png", redirected: false,
                     signature: HostedSignatures.loadsWithAMark, state: { _ in .ready }),
            SendShot(fileName: "19-signature-too-long-light.png", redirected: true,
                     dueToday: true, signature: HostedSignatures.loadsALongOne, state: { _ in .ready }),
            // A LOAD THAT HAS RUN LONG says so under the bars (PRD 52j).
            SendShot(fileName: "16b-signature-still-loading-light.png", redirected: false,
                     signature: HostedSignatures.neverAnswers, signatureStillLoading: true,
                     signatureWaited: 4, state: { _ in .ready }),
        ] }
    }

    /// A review of a real invoice over an in-memory store, as the app opens one.
    /// Not private: AppearanceParityTests opens the same one (ovation#479).
    ///
    /// `awaitingSignature` is false only for a case about the sheet while the
    /// signature is still being asked for, which must then stop that ask itself.
    static func review(redirected: Bool, dueToday: Bool, day: Date,
                       overrideAddress: String? = nil,
                       signature: @escaping SignatureLoad = HostedSignatures.loads,
                       awaitingSignature: Bool = true,
                       hand: SecondHand? = nil) async throws -> InvoiceReview {
        let container = try OvationSchema.container(inMemory: true)
        let context = container.mainContext
        let client = Client(name: "A Client", taxStatus: .notExempt)
        client.setEmail("booker@example.com")
        // A GENUINE OVERRIDE, where a caller asks for one, which is what makes the rail
        // name who booked it (FixedSurfaceHeightTests, ovation#393).
        client.setContractEmail(overrideAddress)
        context.insert(client)
        let issued = BusinessDate.stamping(day)
        let invoice = Invoice(client: client, kind: .fromABooking, invoiceDate: issued,
                              hourlyRate: Money(dollars: 250), taxRate: .newYorkCity, createdOn: nil)
        context.insert(invoice)
        invoice.dueDate = BusinessDate.stamping(dueToday ? day : day.addingTimeInterval(14 * 86_400))
        let shoot = Shoot(name: "Autumn Concert", when: .dayOnly(issued), venue: "Calder Street Theatre")
        shoot.shotFrom = ClockTime("19:00")
        shoot.shotUntil = ClockTime("21:30")
        invoice.add(shoot)
        invoice.add(LineItem.hourly(hours: Hours(quarters: 10), at: Money(dollars: 250),
                                    describedAs: "Concert photography", for: shoot))
        try context.save()
        let settings = URL.temporaryDirectory.appending(path: "ovation-shot-sending-\(UUID().uuidString).json")
        let destination = redirected
            ? #""destination":"test","testAddress":"second@example.com""#
            : #""destination":"clients""#
        try Data(#"{"fromName":"Dan Wright","fromEmail":"dan@example.com",\#(destination)}"#.utf8).write(to: settings)
        var everySecond = InvoiceReview.everyRealSecond
        var clock: @Sendable () -> Date = { day }
        if let hand {
            everySecond = { try await hand.tick() }
            clock = hand.now
        }
        let reviewer = InvoiceReviewer(container: container, footer: { .fixed }, launch: { .beforeAnyFixture }, foundNotRecorded: { _, _ in nil }, sentMatch: .allPassed, settingsFile: settings,
                                       makeSender: { _, _ in .failure(SenderUnavailable(sentence: "not in a picture")) },
                                       loadSignature: signature,
                                       everySecond: everySecond,
                                       documentsRoot: nil,
                                       clock: clock)
        let review = try await reviewer.open(invoice.persistentModelID).get()
        if awaitingSignature { await review.signatureSettled() }
        return review
    }

    /// One picture to take.
    private struct Shot {
        let sample: ReviewSample
        let scheme: ColorScheme
        let size: CGSize
        let fileName: String

        /// BOTH SIZES, because a surface looked at in one is a surface half seen
        /// (L606). The window sizes are Dan's smallest (1352 by 878) and a wide one.
        /// One theme, for the reason in the header.
        static let all: [Shot] = [
            Shot(sample: .ordinary, scheme: .light,
                 size: CGSize(width: 1352, height: 878), fileName: "01-ordinary-light.png"),
            Shot(sample: .pastDue, scheme: .light,
                 size: CGSize(width: 1352, height: 878), fileName: "04-past-due-light.png"),
            Shot(sample: .dueSoon, scheme: .light,
                 size: CGSize(width: 1352, height: 878), fileName: "05-due-soon-light.png"),
            Shot(sample: .genuineOverride, scheme: .light,
                 size: CGSize(width: 1352, height: 878), fileName: "07-override-light.png"),
            Shot(sample: .nowhereToSend, scheme: .light,
                 size: CGSize(width: 1352, height: 878), fileName: "08-nowhere-to-send-light.png"),
        ]
    }

}

// MARK: the page in the picture (ovation#374)
//
// PDFKit does not draw into the camera's snapshot, so every picture of the sheet
// used to hold an empty rectangle where the page sits, and a reviewer handed that
// reads it as a layout fault or stops looking (L115). The camera now draws the
// page itself, from the PDF the page view holds, and marks the whole area as its
// own drawing so the substitute cannot be mistaken for the live view (L472).
//
// WHAT THIS MEASURES IS THE PICTURE, not the camera's report about it. The rect
// the camera returns only says where to look; the ink, the paper and the mark are
// read back out of the PNG that was written, because a camera that reported a
// substitution it never drew would otherwise pass (L63).
//
// IN THIS FILE RATHER THAN ITS OWN, so the capture it guards and the picture
// suite that depends on it are read together.

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct OffscreenShotPageTests {

    @Test("the review sheet's picture shows the page, marked as the camera's drawing")
    func thePageIsInThePicture() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "ovation-page-shot-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let presenter = try ReviewSampleWorld.presenter(for: .ordinary)
        let page = InvoicePage()
        try presenter.show(on: page)
        let sheet = ReviewSheet(presenter: presenter, page: page, close: {})
        let url = directory.appending(path: "sheet.png")
        let shot = try OffscreenShot.capture(sheet, size: CGSize(width: 1352, height: 878),
                                             scheme: .light, to: url)

        // ONE PAGE, because the sheet shows one. Zero would mean the camera never
        // found the page view, and the checks below would then have nothing to read.
        try #require(shot.substitutedPages.count == 1)
        let area = shot.substitutedPages[0]
        let picture = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))

        var type = 0, paper = 0, mark = 0
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) {
                // THE PICTURE'S OWN COMPONENTS, unconverted. The bitmap is calibrated
                // RGB, and the camera's magenta reads back as about (0.97, 0.2, 0.96)
                // in it (measured 2026-09-25), so the mark is recognised as magenta
                // by shape rather than matched to a value a conversion would move.
                guard let colour = picture.colorAt(x: x, y: y) else { continue }
                let (r, g, b) = (colour.redComponent, colour.greenComponent, colour.blueComponent)
                if r > 0.85, g < 0.4, b > 0.85 {
                    mark += 1
                } else if r > 0.97, g > 0.97, b > 0.97 {
                    paper += 1
                } else if max(r, g, b) < 0.9 {
                    type += 1
                }
            }
        }
        let total = Int(area.width) * Int(area.height)
        // SHARES OF THE AREA, NEVER COUNTS OF PIXELS. The area is measured in the
        // picture's own pixels, and how many of those a point takes is the
        // machine's backing scale: this Mac captures at 2x and CI at 1x, so a count
        // calibrated here was a quarter the size there. And at 1x the invoice's
        // small type is anti-aliased to grey rather than drawn black, so "type" is
        // anything visibly darker than paper, not only near black. Measured
        // 2026-09-25 on the ordinary sheet: type is 2.5% of the area here and 3.7%
        // on CI, paper 87% and 85%, the mark 9.5% and 9.2%. The blank area this
        // replaces measured 0 on type and on the mark, so each floor sits far
        // below every real reading and far above the empty one (L172, L376).
        //
        // THE PAGE: mostly white paper with the invoice's type on it.
        #expect(paper > total / 3, "only \(paper) of \(total) pixels in the page area are paper, so the page was not drawn")
        #expect(type * 200 > total, "only \(type) of \(total) pixels in the page area are type, under half a percent, so there is no invoice on the page")
        // THE MARK, in a colour the app uses nowhere, so the drawing says whose it is.
        #expect(mark * 50 > total, "only \(mark) of \(total) pixels carry the substitute's mark, under 2%, so it could be read as the live view")
    }
}
