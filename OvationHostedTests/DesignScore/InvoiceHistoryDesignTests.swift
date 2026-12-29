import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceHistoryDesignTests {

    private static let size = CGSize(width: 856, height: 522)
    private static let paneStarts = size.width - InvoiceScreenView.historyWidth
    private static let betweenTheDaysAndTheWords = (paneStarts + 66)...(paneStarts + 88)
    private static let belowTheHeading: CGFloat = 30
    private static let rules: [String: [CGFloat]] = [
        "applied": [39.3, 105.3, 191.6, 251.7, 293.9],
        "again": [39.3, 105.3, 191.6, 251.7, 293.9, 398.1],
    ]

    private static func fixture() throws -> AcceptedNotAppliedFixture {
        try DesignScoreSpec(AcceptedNotAppliedDesignScoreTests.specPath).fixture(AcceptedNotAppliedFixture.self)
    }

    private static func entries(_ draws: String) throws -> [AcceptedNotAppliedFixture.HistoryEntry] {
        draws == "again" ? try fixture().again.history : try fixture().history
    }

    @Test("the History pane's rows are as tall as the design draws them, and a rule stands under each but the last",
          arguments: ["applied", "again"])
    func theRowsStandWhereTheDesignDrawsThem(_ draws: String) async throws {
        let screens = try await AcceptedNotAppliedDesignScoreTests.screens()
        let view = try #require(try AcceptedNotAppliedDesignScoreTests.built(draws, now: screens))
        let between = Self.betweenTheDaysAndTheWords
        let drawn = try DesignLineTests.marks(
            in: CGRect(x: between.lowerBound, y: Self.belowTheHeading, width: between.upperBound - between.lowerBound,
                       height: Self.size.height - Self.belowTheHeading),
            of: view.frame(width: Self.size.width, height: Self.size.height), size: Self.size, by: 4)
        let wanted = try #require(Self.rules[draws])

        #expect(drawn.count == wanted.count && zip(drawn, wanted).allSatisfy { abs($0.lowerBound - $1) <= 1 },
                "the rules stand at \(drawn), where the design draws them at \(wanted)")
    }

    @Test("the History pane lists the design's own entries, each send with Open PDF under who it went to",
          arguments: ["applied", "again"])
    func thePaneListsTheDesignsEntries(_ draws: String) async throws {
        let screens = try await AcceptedNotAppliedDesignScoreTests.screens()
        let view = try #require(try AcceptedNotAppliedDesignScoreTests.built(draws, now: screens))
        let wanted = try Self.entries(draws).map { entry in
            [entry.when, entry.what] + [entry.more, entry.was].compactMap { $0 }
                + (entry.pdf == "kept" ? [InvoiceHistory.openPDFWord] : [])
        }

        #expect(try EditAndResendSent.rows(ofTheHistoryIn: view) == wanted)
        #expect(view.presenter.history.unrecorded.isEmpty, "the pane says \(view.presenter.history.unrecorded)")
    }
}
