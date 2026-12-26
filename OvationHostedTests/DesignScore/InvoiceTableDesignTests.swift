import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct InvoiceTableDesignTests {

    private static let size = CGSize(width: 856, height: 522)
    private static let margin: CGFloat = 24
    private static let besideTheFigures: ClosedRange<CGFloat> = 725...745
    private static let besideTheTotals: ClosedRange<CGFloat> = 300...400
    private static let belowTheHead: CGFloat = 107
    private static let aboveTheFoot: CGFloat = 466

    private static let rowRules: [CGFloat] = [143, 200, 239, 279]
    private static let totalsRules: [CGFloat] = [350, 415]

    private static func sent() throws -> InvoiceScreenView {
        let spec = try DesignScoreSpec(SentInvoiceActionsDesignScoreTests.specPath)
        return SentInvoiceActionsDesignScoreTests.screen(try SentInvoiceActionsDesignScoreTests.presented(
            try spec.fixture(SentInvoiceActionsFixture.self), as: .sentWithMoneyOwed))
    }

    private static func marks(across columns: ClosedRange<CGFloat>, by levels: Int = 8) throws -> [ClosedRange<CGFloat>] {
        try DesignLineTests.marks(
            in: CGRect(x: columns.lowerBound, y: belowTheHead, width: columns.upperBound - columns.lowerBound,
                       height: aboveTheFoot - belowTheHead),
            of: try sent().frame(width: size.width, height: size.height), size: size, by: levels)
    }

    private static func stand(_ rules: [ClosedRange<CGFloat>], at designs: [CGFloat]) -> Bool {
        rules.count == designs.count && zip(rules, designs).allSatisfy { abs($0.lowerBound - $1) <= 1 }
    }

    @Test("the lines under the column heads, each row and each total stand where the design draws them, as long as it draws them")
    func theRulesStandWhereTheDesignDrawsThem() throws {
        let rows = try Self.marks(across: Self.besideTheTotals)
        let all = try Self.marks(across: Self.besideTheFigures)
        let inTheMargin = try Self.marks(across: 4...(Self.margin - 4))

        #expect(Self.stand(rows, at: Self.rowRules), "left of the totals the lines stand at \(rows)")
        #expect(Self.stand(all, at: Self.rowRules + Self.totalsRules), "beside the figures the lines stand at \(all)")
        #expect(inTheMargin.isEmpty, "lines run into the left margin at \(inTheMargin)")
    }

    @Test("the totals' words start at the left edge of their own block, not against the figures")
    func theTotalsReadFromTheirLeftEdge() throws {
        let block = Self.size.width - Self.margin - InvoiceScreenView.Column.totals
        let words = try Self.marks(across: block...(block + 20), by: 60)
        let before = try Self.marks(across: (block - 60)...(block - 2), by: 60)

        #expect(words.filter { $0.lowerBound > 280 }.count == 5, "five totals start at \(block), and \(words) do")
        #expect(before.allSatisfy { $0.lowerBound < 280 }, "words stand left of the totals at \(before)")
    }

    @Test("a sent invoice says when the shoot ran as a person says a time, with the billed hours in bold")
    func theTimesReadAsWords() throws {
        let texts = try Self.sent().inspect().findAll(ViewType.Text.self)
        let said = texts.compactMap { try? $0.string() }

        #expect(said.contains("Ran 7:00 PM to 9:00 PM"), "the head reads \(said)")
        #expect(said.contains("2h, billed as 2.0 hours, rounded to the nearest quarter"), "the head reads \(said)")
        #expect(!said.contains { $0.contains("hrs") }, "the unit is written on a row headed Hours: \(said)")
    }

    @Test("the foot's own action is heavier than the words beside it, in the accent, with no line under it")
    func theFootsActionStandsOut() throws {
        let main = try #require(try Self.sent().inspect().findAll(ActionWord.self).map { try $0.actualView() }
            .first { $0.word == "Record a payment" })

        #expect(main.treatment == .main)
        #expect(main.drawn == .prominentAction)
        #expect(main.ink == OvationPalette.accent)
    }
}
