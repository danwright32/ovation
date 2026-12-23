import AppKit
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

/// ovation#40, PRD 44a. The rail that ships with the first screen, rendered.
///
/// THE RAIL IS WHERE TWO SETTLED RULES LIVE, so it is asserted here rather than
/// only in the presenter: what a rule COMPUTES and what a person SEES are two
/// testable surfaces and a screen can be wrong while the value is right (L442).
@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct ShellViewTests {

    private static func noProblems() -> ProblemsStore {
        ProblemsStore(journal: InMemoryProblemsJournal())
    }

    private static func roster(blocking: Int) -> RosterPresenter {
        var clients: [Client] = []
        for i in 0..<blocking {
            let c = Client(name: "Client \(i)", taxStatus: .neverRecorded)
            c.setEmail("c\(i)@example.example")
            clients.append(c)
        }
        return RosterPresenter(clients: clients, write: { _, _ in })
    }

    @Test("the rail draws the three destinations that are not built yet")
    func theRailDrawsTheUnbuiltThree() throws {
        let view = ShellView(shell: ShellPresenter(selected: .roster, rosterHasWork: { true }),
                             roster: Self.roster(blocking: 25),
                             problems: Self.noProblems(), now: { Self.at(0) })

        for name in ["Invoices", "Expenses", "Clients"] {
            #expect(throws: Never.self) {
                try view.inspect().find(text: name)
            }
        }
    }

    /// PRD 44a. Present AND marked. A destination present and silent is a dead
    /// control nobody can ask about (L49, L109).
    ///
    /// TWO, NOT THREE, SINCE ovation#49. The invoice list is built, so it no
    /// longer carries the mark, and the count is asserted against the destinations
    /// that are actually unbuilt rather than against a number typed here, which
    /// would have to be edited again for every screen and says nothing about which
    /// ones it counted (L41, L96).
    @Test("each unbuilt destination carries the mark that says so")
    func eachUnbuiltDestinationIsMarked() throws {
        let view = ShellView(shell: ShellPresenter(selected: .roster, rosterHasWork: { true }),
                             roster: Self.roster(blocking: 25),
                             problems: Self.noProblems(), now: { Self.at(0) })

        let marks = try view.inspect().findAll(ViewType.Text.self).filter {
            (try? $0.string()) == ShellView.notBuiltMark
        }
        let unbuilt = ShellPresenter(selected: .roster, rosterHasWork: { true })
            .destinations.filter { !$0.isBuilt }
        #expect(marks.count == unbuilt.count)
        #expect(unbuilt == [.expenses])
    }

    @Test("the roster is in the rail while something blocks")
    func rosterIsInTheRailWhileSomethingBlocks() throws {
        let view = ShellView(shell: ShellPresenter(selected: .invoices, rosterHasWork: { true }),
                             roster: Self.roster(blocking: 25),
                             problems: Self.noProblems(), now: { Self.at(0) })

        #expect(throws: Never.self) {
            try view.inspect().find(text: Destination.roster.title)
        }
    }

    @Test("and it is not drawn once nothing blocks and you are elsewhere")
    func rosterIsNotDrawnWhenEmptyAndElsewhere() throws {
        let view = ShellView(shell: ShellPresenter(selected: .invoices, rosterHasWork: { false }),
                             roster: Self.roster(blocking: 0),
                             problems: Self.noProblems(), now: { Self.at(0) })

        #expect(throws: (any Error).self) {
            try view.inspect().find(text: Destination.roster.title)
        }
        // The rail really is drawn, so the absence above means something (L98).
        #expect(throws: Never.self) {
            try view.inspect().find(text: "Invoices")
        }
    }

    /// PRD 46b. The card's promise is that a number in it means this many things
    /// need you, and on day one nothing does, so it says that rather than
    /// borrowing another screen's fixture counts.
    @Test("the card says nothing is waiting rather than drawing counts nothing can produce")
    func theCardSaysNothingIsWaiting() throws {
        let view = ShellView(shell: ShellPresenter(selected: .roster, rosterHasWork: { true }),
                             roster: Self.roster(blocking: 25),
                             problems: Self.noProblems(), now: { Self.at(0) })

        #expect(throws: Never.self) {
            try view.inspect().find(text: "Nothing waiting")
        }
    }

    // MARK: the foot of the rail, where every notice and problem is named (ovation#99, #566)

    /// THE SHELL IS THE WINDOW, so anything the old notice window carried has to be
    /// here or it is simply gone (L242, L98). Dan settled its form on 2026-09-26: each
    /// open thing on its own line, a short name with Read beside it, newest first, at
    /// most two, then "and N more". The whole sentence is behind Read.
    private static func shell(_ problems: ProblemsStore,
                              presenter: ShellPresenter = ShellPresenter(
                                  selected: .roster, rosterHasWork: { true })) -> ShellView {
        ShellView(shell: presenter, roster: Self.roster(blocking: 25), problems: problems,
                  now: { Date(timeIntervalSinceReferenceDate: 99) })
    }

    private static func at(_ second: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(second))
    }

    private static func texts(in view: ShellView) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    @Test("an open problem is named at the foot by its short name, with Read beside it")
    func anOpenProblemIsNamedWithRead() throws {
        let problems = Self.noProblems()
        _ = problems.raise(kind: .backupsAreStale, subject: "b",
                           sentence: "Your work on 2026-09-23 is in no backup.", now: Self.at(1), ifOpenAndRead: .showAgain)

        let view = Self.shell(problems)

        #expect(throws: Never.self) { try view.inspect().find(text: "Backups are behind") }
        #expect(try view.inspect().findAll(ViewType.Button.self)
                    .filter { (try? $0.labelView().text().string()) == RailFoot.readWord }.count == 1)
        // The sentence is behind Read, not in the rail: that is the decision.
        #expect(throws: (any Error).self) {
            try view.inspect().find(text: "Your work on 2026-09-23 is in no backup.")
        }
    }

    @Test("two open things are each named with their own Read, newest first, and nothing counts them")
    func twoAreEachNamed() throws {
        let problems = Self.noProblems()
        _ = problems.raise(kind: .backupsAreStale, subject: "b", sentence: "older", now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .exportWritten, subject: "year-end-export-2026",
                           sentence: "newer", now: Self.at(2), ifOpenAndRead: .showAgain)

        let view = Self.shell(problems)
        let words = try Self.texts(in: view)

        let newer = try #require(words.firstIndex(of: "2026 export written"))
        let older = try #require(words.firstIndex(of: "Backups are behind"))
        #expect(newer < older, "newest first")
        #expect(words.filter { $0 == RailFoot.readWord }.count == 2)
        // The retired counts (Dan, 2026-09-26): neither vocabulary survives.
        #expect(!words.contains { $0.contains("other problem") || $0.contains("more to read") })
    }

    @Test("a third open thing is not named, and the foot says and 1 more")
    func aThirdIsCountedAsMore() throws {
        let problems = Self.noProblems()
        _ = problems.raise(kind: .backupsAreStale, subject: "b", sentence: "one", now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .rosterUnreadable, subject: "r", sentence: "two", now: Self.at(2), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .exportFailed, subject: "year-end-export-2026",
                           sentence: "three", now: Self.at(3), ifOpenAndRead: .showAgain)

        let words = try Self.texts(in: Self.shell(problems))

        #expect(words.contains("2026 export failed"))
        #expect(words.contains("Clients unreadable"))
        #expect(!words.contains("Backups are behind"))
        #expect(words.contains("and 1 more"))
        #expect(words.filter { $0 == RailFoot.readWord }.count == 2)
    }

    /// The zero rule removes only the problem and notice lines. The line saying
    /// Ovation only looks while it is open stays every day (Dan, 2026-09-27, on
    /// ovation#566, "Keep that line"), so a quiet foot still says Ovation is
    /// checking. This reverses "no foot at all", and the test that held it (L252).
    @Test("with nothing open, no problem lines, and the line about when Ovation looks stays")
    func nothingOpenKeepsTheLookingLine() throws {
        let problems = Self.noProblems()
        let read = problems.raise(kind: .exportWritten, subject: "year-end-export-2026",
                                  sentence: "done", now: Self.at(1), ifOpenAndRead: .showAgain)
        problems.acknowledge(read.id, now: Self.at(2))

        let words = try Self.texts(in: Self.shell(problems))

        #expect(!words.contains(RailFoot.readWord))
        #expect(!words.contains("2026 export written"))
        #expect(!words.contains { $0.hasPrefix("and ") && $0.hasSuffix(" more") })
        #expect(words.contains(RailFoot.onlyWhileOpen))
    }

    @Test("pressing Read opens that thing's sentence, and only that one")
    func pressingReadOpensThatOne() throws {
        let problems = Self.noProblems()
        let older = problems.raise(kind: .backupsAreStale, subject: "b", sentence: "older",
                                   now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .exportWritten, subject: "year-end-export-2026",
                           sentence: "newer", now: Self.at(2), ifOpenAndRead: .showAgain)
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        let view = Self.shell(problems, presenter: presenter)

        let reads = try view.inspect().findAll(ViewType.Button.self)
            .filter { (try? $0.labelView().text().string()) == RailFoot.readWord }
        try #require(reads.count == 2)
        try reads[1].tap()

        #expect(presenter.reading == older.id)
        // Nothing else moved: still on the invoice list.
        #expect(presenter.selected == .invoices)
    }

    @Test("what Read opens holds the whole sentence and I have read this, looking like a control")
    func theReadingHoldsTheSentence() throws {
        var done = 0
        let reading = FootReading(sentence: "The 2026 export is written.", done: { done += 1 })

        #expect(throws: Never.self) { try reading.inspect().find(text: "The 2026 export is written.") }
        // Drawn by the product's one control word, so it is underlined at rest (L49).
        let control = try reading.inspect().find(ActionWord.self).actualView()
        #expect(control.word == RailFoot.readIt)
        try reading.inspect().find(button: RailFoot.readIt).tap()
        #expect(done == 1)
    }

    /// The popover is its own window, so the reading it shows is taken from the one
    /// function the popover itself is built from, and its done is pressed.
    @Test("I have read this marks it read and closes the popover; a notice leaves the foot")
    func readingANoticeClosesIt() throws {
        let problems = Self.noProblems()
        let notice = problems.raise(kind: .exportWritten, subject: "year-end-export-2026",
                                    sentence: "The 2026 export is written.", now: Self.at(1), ifOpenAndRead: .showAgain)
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        presenter.read(notice.id)
        let view = Self.shell(problems, presenter: presenter)

        let reading = view.reading(for: notice)
        #expect(reading.sentence == "The 2026 export is written.")
        reading.done()

        #expect(presenter.reading == nil)
        #expect(problems.all.first?.acknowledgedAt == Date(timeIntervalSinceReferenceDate: 99))
        #expect(!(try Self.texts(in: Self.shell(problems))).contains("2026 export written"))
    }

    @Test("a standing problem, once read, is still named with its Read")
    func aReadStandingProblemStays() throws {
        let problems = Self.noProblems()
        let standing = problems.raise(kind: .backupsAreStale, subject: "b", sentence: "behind",
                                      now: Self.at(1), ifOpenAndRead: .showAgain)
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        presenter.read(standing.id)
        let view = Self.shell(problems, presenter: presenter)

        view.reading(for: standing).done()

        let words = try Self.texts(in: Self.shell(problems))
        #expect(words.contains("Backups are behind"))
        #expect(words.contains(RailFoot.readWord))
    }

    /// ARITHMETIC OVER THE NAME'S WIDTH IS NOT THE LINE'S WIDTH. The first build
    /// passed `RailFootTests`' sum and still cut "2026 export written" short on
    /// screen, because the line spent its gap twice. So each name is laid out in the
    /// line the foot really draws, at its natural width, and held to the column.
    @Test("every short name, laid out in its own line with Read, fits the foot's column")
    func everyLineFitsTheColumn() throws {
        var names = Array(ProblemKind.shortNames.values)
        for yearly in ProblemKind.yearlyShortNames.values {
            names += (2000...2099).map(yearly)
        }
        // A broken backup named for its archive's day, every day of a leap year
        // (ovation#609), so the widest month and day are laid out, not guessed.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BusinessCalendar.timeZone
        let start = calendar.date(from: DateComponents(year: 2028, month: 1, day: 1, hour: 21))!
        for offset in 0..<366 {
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let subject = String(format: "Ovation-backup-%04d-%02d-%02d-210000",
                                 parts.year!, parts.month!, parts.day!)
            if let dated = ProblemKind.archiveNoLongerVerifies.shortName(subject: subject,
                                                                          sharingKind: true) {
                names.append(dated)
            }
        }
        #expect(names.filter { $0.hasPrefix("Bad backup, ") }.count == 366)
        #expect(names.count > 400)
        let reading = FootReading(sentence: "", done: {})
        let tooWide = names.filter { name in
            let line = RailFootLine(name: name, read: {}, isReading: .constant(false),
                                    reading: reading)
            return NSHostingView(rootView: line.fixedSize()).fittingSize.width > RailFoot.column
        }
        #expect(tooWide.isEmpty, "wider than the \(Int(RailFoot.column)) point column: \(tooWide.sorted())")
    }

    /// ovation#609, Dan 2026-09-29. Two broken backups open at once are told apart in
    /// the foot by their archive's day, and the list behind "and N more" heads each
    /// with the same name the foot gives it.
    @Test("two broken backups are drawn in the foot, and behind and N more, by their days")
    func twoBrokenBackupsAreDrawnByTheirDays() throws {
        let problems = Self.noProblems()
        _ = problems.raise(kind: .archiveNoLongerVerifies,
                           subject: "Ovation-backup-2026-05-30-210000",
                           sentence: "the May backup", now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .archiveNoLongerVerifies,
                           subject: "Ovation-backup-2026-09-17-210000",
                           sentence: "the September backup", now: Self.at(2), ifOpenAndRead: .showAgain)

        let words = try Self.texts(in: Self.shell(problems))
        #expect(words.contains("Bad backup, 30 May"))
        #expect(words.contains("Bad backup, 17 Sep"))
        #expect(!words.contains("Old backup broken"))

        let list = FootReadingList(problems: problems, read: { _ in })
        let listed = try list.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
        #expect(listed.contains("Bad backup, 30 May"))
        #expect(listed.contains("Bad backup, 17 Sep"))
    }

    /// ovation#609, Dan 2026-09-30. Two backups broken on one day are one line, Read
    /// on it lists each with its time, and "I have read this" marks each read.
    @Test("reading a shared line lists every backup on it and marks each read")
    func readingASharedLineReadsEveryMember() throws {
        let problems = Self.noProblems()
        _ = problems.raise(kind: .archiveNoLongerVerifies, subject: "Ovation-backup-2026-05-30-090000",
                           sentence: "The morning one.", now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .archiveNoLongerVerifies, subject: "Ovation-backup-2026-05-30-210000",
                           sentence: "The evening one.", now: Self.at(2), ifOpenAndRead: .showAgain)
        let words = try Self.texts(in: Self.shell(problems))
        #expect(words.filter { $0 == "Bad backup, 30 May" }.count == 1)

        let line = try #require(RailFoot.lines(for: problems.open).shown.first)
        let reading = Self.shell(problems).reading(for: line)
        #expect(reading.sentence.contains("Taken at 09:00. The morning one."))
        #expect(reading.sentence.contains("Taken at 21:00. The evening one."))
        reading.done()
        #expect(problems.all.allSatisfy { $0.acknowledgedAt != nil })
    }

    /// ovation#609. The list behind "and N more" groups as the foot does: two backups
    /// broken on one day are one entry, reading each with its time, and its "I have
    /// read this" marks both read.
    @Test("the list behind and N more shows two same day backups as one entry with both times")
    func theMoreListGroupsLikeTheFoot() throws {
        let problems = Self.noProblems()
        _ = problems.raise(kind: .archiveNoLongerVerifies, subject: "Ovation-backup-2026-05-30-090000",
                           sentence: "The morning one.", now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .archiveNoLongerVerifies, subject: "Ovation-backup-2026-05-30-210000",
                           sentence: "The evening one.", now: Self.at(2), ifOpenAndRead: .showAgain)
        final class Read { var ids: [Problem.ID] = [] }
        let read = Read()
        let list = FootReadingList(problems: problems, read: { read.ids.append($0.id) })
        let texts = try list.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }

        #expect(texts.filter { $0 == "Bad backup, 30 May" }.count == 1)
        #expect(texts.contains { $0.contains("Taken at 09:00.") && $0.contains("Taken at 21:00.") })
        try list.inspect().find(button: RailFoot.readIt).tap()
        #expect(Set(read.ids) == Set(problems.open.map(\.id)))
    }

    /// ovation#566, Dan 2026-09-26. "and N more" is a control like Read, and what it
    /// opens lists EVERY open thing with its sentence and its own "I have read this",
    /// so nothing open is out of reach from the shell. Before, the third thing's
    /// sentence was reachable nowhere once the shell owned the window.
    @Test("with three open, the third's sentence is reachable only through and N more")
    func theThirdIsReachableThroughMore() throws {
        let problems = Self.noProblems()
        let oldest = problems.raise(kind: .backupsAreStale, subject: "b",
                                    sentence: "the oldest sentence", now: Self.at(1), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .rosterUnreadable, subject: "r", sentence: "the middle sentence",
                           now: Self.at(2), ifOpenAndRead: .showAgain)
        _ = problems.raise(kind: .exportFailed, subject: "year-end-export-2026",
                           sentence: "the newest sentence", now: Self.at(3), ifOpenAndRead: .showAgain)
        let presenter = ShellPresenter(selected: .invoices, rosterHasWork: { false })
        let view = Self.shell(problems, presenter: presenter)

        // Not in the rail, and not behind either Read that is drawn.
        #expect(!(try Self.texts(in: view)).contains("the oldest sentence"))
        let shown = RailFoot.lines(for: problems.open).shown
        #expect(!shown.map { view.reading(for: $0).sentence }.contains("the oldest sentence"))

        // "and 1 more" is a control, drawn by the product's one control word.
        let more = try view.inspect().find(button: "and 1 more")
        try more.tap()
        #expect(presenter.readingEverything)

        // What it opens holds every open thing, the third included, each readable.
        let list = view.everything()
        #expect(throws: Never.self) { try list.inspect().find(text: "the oldest sentence") }
        #expect(throws: Never.self) { try list.inspect().find(text: "the newest sentence") }
        // Each entry is headed by the name the foot calls it, as the design record
        // draws the list (docs/design/rules/rail-foot.js, PRD 44f).
        #expect(throws: Never.self) { try list.inspect().find(text: "Backups are behind") }
        #expect(throws: Never.self) { try list.inspect().find(text: "2026 export failed") }
        let reads = try list.inspect().findAll(ViewType.Button.self)
            .filter { (try? $0.labelView().text().string()) == RailFoot.readIt }
        #expect(reads.count == 3)
        // The last row is the oldest, newest first as the foot is; reading it marks it read.
        try #require(reads.count == 3)
        try reads[2].tap()
        #expect(problems.all.first { $0.id == oldest.id }?.acknowledgedAt
                    == Date(timeIntervalSinceReferenceDate: 99))
    }
}
