import SwiftData
import SwiftUI
import Testing
import ViewInspector
@testable import Ovation

@MainActor
enum SpokenNames {

    struct Named: CustomStringConvertible {
        let name: String
        let visible: [String]

        var missing: [String] {
            let spoken = Self.words(name)
            return visible.filter { !Self.words($0).isEmpty && !Self.holds(Self.words($0), in: spoken) }
        }

        var description: String { "\"\(name)\" is missing \(missing), where the screen shows \(visible)" }

        private static func words(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }

        private static func holds(_ part: [String], in whole: [String]) -> Bool {
            guard part.count <= whole.count else { return false }
            return (0...(whole.count - part.count)).contains { Array(whole[$0..<($0 + part.count)]) == part }
        }
    }

    static let groupsReadPartByPart: Set<String> = ["Signature"]

    static func named(in view: some View) throws -> [Named] {
        try view.inspect().findAll(where: { (try? $0.accessibilityLabel().string()) != nil }).compactMap { node in
            let name = try node.accessibilityLabel().string()
            let value = (try? node.accessibilityValue().string()) ?? ""
            let isARow = name.hasPrefix("Open invoice")
            let holdsControls = node.findAll(ViewType.Button.self).count > 1
            let saidByAControlInside = node.findAll(ViewType.Button.self)
                .filter { $0.pathToRoot != node.pathToRoot && (try? $0.accessibilityLabel().string()) != nil }
                .flatMap { $0.findAll(ViewType.Text.self).compactMap { try? $0.string() } }
            let isADigit = (try? node.accessibilityIdentifier())?.hasPrefix("digits-field-") == true
            guard !holdsControls, !isADigit, !groupsReadPartByPart.contains(name) else { return nil }
            let visible = node.findAll(ViewType.Text.self).filter { (try? $0.accessibilityHidden()) != true }
                .compactMap { try? $0.string() }.filter { !saidByAControlInside.contains($0) }
            return Named(name: isARow ? "\(name), \(value)" : name, visible: visible)
        }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)), .leavesNoWindow)
struct SpokenNameTests {

    private static let noon = Date(timeIntervalSince1970: 1_794_531_600)
    private static let today = BusinessDate.stamping(noon)

    enum Place: String, CaseIterable, Sendable {
        case footOfTheRail, readEverything, clientPage, draftAgain, usedBefore, sharedAddress, newInvoiceHeading
        case typeNotChosen, typeChosen, more, invoiceList, sentInvoice, draftInvoice, draftWithNoEnd, draftToAddTo
        case list, copyTo, whichSend, calendar, dueDateHeld, invoiceSettings
    }

    static let namesSetIn: [String: [Place]] = [
        "App/InvoiceSettingsView.swift": [.invoiceSettings],
        "Clients/ClientUsedBefore.swift": [.usedBefore],
        "Clients/ClientsView.swift": [.clientPage, .draftAgain, .sharedAddress],
        "Document/CopyToRow.swift": [.copyTo],
        "Document/ReviewSend.swift": [.copyTo],
        "Document/ReviewSheet.swift": [.copyTo],
        "Document/ReviewSignatureView.swift": [.copyTo],
        "Invoices/ActionWord.swift": [.footOfTheRail],
        "Invoices/AddingLineRow.swift": [.typeNotChosen, .typeChosen],
        "Invoices/DateCalendar.swift": [.calendar],
        "Invoices/DueDateControl.swift": [.dueDateHeld],
        "Invoices/FootMenuWords.swift": [.more],
        "Invoices/FromScratchHeading.swift": [.newInvoiceHeading],
        "Invoices/InvoiceLines.swift": [.draftInvoice, .sentInvoice],
        "Invoices/InvoiceListView.swift": [.invoiceList],
        "Invoices/InvoiceScreenView.swift": [.sentInvoice, .draftInvoice, .draftWithNoEnd],
        "Invoices/InvoiceTotals.swift": [.sentInvoice, .draftInvoice],
        "Invoices/PopupList.swift": [.list],
        "Invoices/WhichSendAsking.swift": [.whichSend],
        "Roster/ShellView.swift": [.footOfTheRail, .readEverything],
        "Roster/SignInWords.swift": [.readEverything],
    ]

    static let holdNoWordsOfTheirOwn: [String: String] = [
        "App/RootView.swift": "names the wait under way with the very sentence it draws",
        "App/LaunchDaySettingsView.swift": "names a date field, whose parts say what they hold as their value",
        "Invoices/CorrectionLinePanel.swift": "names typing boxes, which show what was typed",
        "Invoices/DateDigitsField.swift": "names a date field, whose parts say what they hold as their value",
        "Invoices/DeleteDraftPanel.swift": "names a panel and its fields, each holding controls of its own",
        "Invoices/DigitsField.swift": "names each part of a date or a time, which says what it holds as its value",
        "Invoices/DiscountLine.swift": "names a typing box, and says a state the mark on a chip draws",
        "Invoices/NewServiceTypePanel.swift": "names typing boxes, which show what was typed",
        "Invoices/PanelBox.swift": "names a typing box, which shows what was typed",
        "Invoices/PaymentFields.swift": "names typing boxes and the group the methods stand in",
        "Invoices/PaymentSheet.swift": "names a sheet and its fields, each holding controls of its own",
        "Invoices/TimeDigitsField.swift": "names a time field, whose parts say what they hold as their value",
    ]

    private static func client(_ name: String, in clients: [Client]) throws -> UUID {
        try #require(clients.first { $0.name == name }).id
    }

    private static func view(_ place: Place) async throws -> AnyView {
        switch place {
        case .footOfTheRail, .readEverything:
            let problems = ProblemsStore(journal: InMemoryProblemsJournal())
            for (kind, subject) in [(ProblemKind.backupsAreStale, "b" as String?), (.rosterUnreadable, "r"),
                                    (.exportFailed, "year-end-export-2026"), (.signedOutOfGmail, nil)] {
                _ = problems.raise(kind: kind, subject: subject, sentence: "Something is wrong.", now: noon,
                                   ifOpenAndRead: .showAgain)
            }
            return place == .footOfTheRail
                ? AnyView(ShellViewTests.shell(problems))
                : AnyView(FootReadingList(problems: problems, read: { _ in }, signIn: SignInStage().signIn))
        case .clientPage:
            let (clients, _) = try ClientsViewTests.population()
            return AnyView(ClientsView(
                presenter: ClientsPresenter(clients: clients),
                selected: .constant(try client("Harborlight Ballet", in: clients)),
                writeTax: { _, _ in nil }, writeTerm: { _, _ in nil }, open: { _ in }))
        case .draftAgain:
            let world = try ClientPageMoneyTests.world()
            return AnyView(ClientsView(presenter: try world.presenter(),
                                       selected: .constant(world.names["Gallowmere Brass Band"]),
                                       open: { _ in }, draftAgain: { _ in nil }))
        case .usedBefore:
            let (presenter, id) = try ClientPastAddressesViewTests.drayton()
            let lines = try #require(presenter.pages[id]).usedBefore
            return AnyView(VStack {
                ClientUsedBefore(lines: lines, pressRemove: { _ in })
                ClientUsedBefore(lines: lines, removing: lines.first?.address, pressRemove: { _ in }, confirm: {})
            })
        case .sharedAddress:
            return AnyView(SharedAddressNoticeLayoutTests.notice(try SharedAddressNoticeLayoutTests.page()))
        case .newInvoiceHeading:
            func head(_ day: String?) -> FromScratchHeading {
                FromScratchHeading(client: "Cedar Hill Youth Orchestra",
                                   head: .init(clients: [], clientIsChosen: day != nil, clientIsFixed: false,
                                               workDay: day, today: today),
                                   change: { _ in }, askForTheDate: {})
            }
            return AnyView(VStack { head(nil); head("12 Nov 2026") })
        case .typeNotChosen, .typeChosen:
            return AnyView(TypeChooser(chosen: place == .typeChosen ? "Rush turnaround" : nil,
                                       listIsOpen: .constant(false), types: [], askNewType: {}, choose: { _ in }))
        case .more:
            let presenter = InvoiceFootAndHistoryViewTests.present(
                InvoiceFootAndHistoryViewTests.sent(try InvoiceFootAndHistoryViewTests.context()))
            return AnyView(FootMoreWord(entries: presenter.footMenuEntries, open: presenter.editMenuFacts,
                                        actions: [.editAndResend: {}, .cancel: {}]))
        case .invoiceList:
            let population = InvoiceListShotTests.population(ModelContext(try OvationSchema.container(inMemory: true)))
            return AnyView(InvoiceListView(
                presenter: InvoiceListPresenter(invoices: population.invoices, heldMoney: population.held,
                                                today: InvoiceListShotTests.today, sendsUnderWay: [],
                                                foundNotRecorded: []),
                heldMoney: "500.00", selected: .constant(nil), open: { _ in }, review: { _ in }, remind: { _ in }))
        case .sentInvoice:
            let documents = InvoiceFootAndHistoryViewTests.Documents()
            let presenter = try InvoiceFootAndHistoryViewTests.corrected(
                first: try documents.keep("as first sent"), correction: try documents.keep("as corrected"),
                keptIn: documents)
            return AnyView(InvoiceScreenView(
                presenter: presenter, close: {},
                history: InvoiceFootAndHistoryViewTests.history(isOpen: true, asked: .init())))
        case .draftInvoice:
            return AnyView(DraftShootScreenTests.screen(try DraftShootScreenTests.World()))
        case .draftWithNoEnd:
            return AnyView(InvoiceScreenView(presenter: try InvoiceScreenViewTests.draft(), close: {},
                                             setTime: { _, _, _ in }))
        case .draftToAddTo:
            return AnyView(InvoiceScreenView(presenter: try InvoiceScreenViewTests.draft(offering: true), close: {},
                                             setTime: { _, _, _ in }, addLine: { _, _ in }, createType: { _, _ in }))
        case .list:
            return AnyView(PopupList(
                choices: [.init(id: "a", says: "Cedar Hill Youth Orchestra", beside: "2 shoots"),
                          .init(id: "b", says: "14 days", isCurrent: true)],
                whenEmpty: .init(says: "Nothing."), choose: { _ in }))
        case .copyTo:
            let review = try await CopyToRowTests.review()
            CopyToRowTests.copy([CopyToRowTests.first], on: review)
            return AnyView(CopyToRowTests.sheet(review))
        case .whichSend:
            let fixture = try WhichSendWentDesignScoreTests.fixture()
            let two = try TwoSendsMarkedUnsent(fixture, documents: nil)
            let which = try #require(WhichSend(try two.stored(), found: two.found, readOn: today))
            return AnyView(ForEach(Array(which.sends.enumerated()), id: \.offset) { _, send in
                WhichSendRow(send: send, line: .openPDF, open: {}, choose: {})
            })
        case .calendar:
            return AnyView(DateCalendar(showing: try #require(CalendarMonth(holding: today)), picked: today,
                                        booked: [today.dayKey], pick: { _ in }, show: { _ in }))
        case .dueDateHeld:
            return AnyView(DueDateControl(issued: "", due: "", choices: []))
        case .invoiceSettings:
            var footer = InvoiceFooter.fixed
            footer.contact = ""
            return AnyView(InvoiceSettingsView(footer: .constant(footer)))
        }
    }

    @Test("every spoken name holds the words the screen shows for it", arguments: Place.allCases)
    func aSpokenNameHoldsTheVisibleWords(_ place: Place) async throws {
        let named = try SpokenNames.named(in: try await Self.view(place))

        #expect(!named.filter { !$0.visible.isEmpty }.isEmpty, "\(place) shows nothing with a name of its own, so it proves nothing")
        withKnownIssue("two names wait on Dan: https://github.com/danwright32/ovation/issues/754") {
            #expect(named.filter { !$0.missing.isEmpty }.map(\.description) == [])
        } when: {
            Self.waitingOnDan.contains(place)
        }
    }

    @Test("a name that leaves out the words on the screen is caught, and one that adds to them is not")
    func theCheckCatchesAName() throws {
        let view = VStack {
            Button("and 3 more") {}.accessibilityLabel("Read all 5 open")
            Button("Remove") {}.accessibilityLabel("Remove Gallery prints")
            Button("Type") {}
        }
        #expect(try SpokenNames.named(in: view).map(\.missing) == [["and 3 more"], []])
    }

    @Test("a chosen type is said first, then what it is, and the rail's last line says its own words, then how many it reads")
    func theTwoNames() async throws {
        let chosen = try SpokenNames.named(in: try await Self.view(.typeChosen)).map(\.name)
        let foot = try SpokenNames.named(in: try await Self.view(.footOfTheRail)).map(\.name)
        withKnownIssue("two names wait on Dan: https://github.com/danwright32/ovation/issues/754") {
            #expect(chosen == ["Rush turnaround, type"])
        }
        withKnownIssue("two names wait on Dan: https://github.com/danwright32/ovation/issues/754") {
            #expect(foot.contains("and 2 more, read all 4 open"), "\(foot)")
        }
    }

    private static let waitingOnDan: Set<Place> = [.footOfTheRail, .typeChosen]

    @Test("every app file that gives something a spoken name is read here, or says why it has no words to hold")
    func everyFileIsRead() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Ovation")
        var naming: Set<String> = []
        var read = 0
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            read += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains(#/\.accessibilityLabel\(|[(\s]spoken:\s*(?!String\b|\()["\w.]/#) {
                naming.insert(String(url.path.dropFirst(root.path.count + 1)))
            }
        }
        #expect(read > 100, "the scan read \(read) files, so it proves nothing")
        let known = Set(Self.namesSetIn.keys).union(Self.holdNoWordsOfTheirOwn.keys)
        #expect(naming.subtracting(known).sorted() == [], "read each of these places for the words it shows")
        #expect(known.subtracting(naming).sorted() == [], "these no longer give anything a spoken name")
    }
}
