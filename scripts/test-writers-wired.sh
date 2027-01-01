#!/bin/bash
# Every writer the app declares is used by the app, or is listed with the issue that wires it,
# and every closure RootView takes is passed by the app and every Edit menu action read.
#
# ovation#441. InvoiceNumberAllocator, InvoiceCloser and PaymentAllocator were each
# built with their own tests and called by nothing in the app, so each read as done
# from every angle but the one that counts (L3), and a backlog read through the
# domain layer said the milestone was further along than it is.
#
# ovation#485. The second half: a writer the app constructs reaches Dan only if the
# closure built around it is passed down, and a layer that drops one draws the same
# screen as a launch with no store. Cases 6 to 16 are that judgement, against a
# fixture shaped like the app's own RootView, App and InvoiceEditCommand.
#
# ovation#949. A closure that is not a write is passed down the same way and lost
# the same way: the opener behind Open PDF, and the reading of an invoice's screen,
# which must be given the folder the sent PDFs are kept in. Cases 13 to 16.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "writers wired tests" 64

TARGET="scripts/check-writers-wired.sh"
require_target "$TARGET"
harness_temp_dir WORK

TREE="$WORK/tree"
actor() { printf '@ModelActor\nactor %s {\n    func write() {}\n}\n' "$1" > "$TREE/App/$1.swift"; }
caller() { printf 'let w = UsedWriter(modelContainer: c)\nawait w.write()\n' > "$TREE/App/Caller.swift"; }
writer_with() { printf '@ModelActor\nactor UsedWriter%s {\n    func write() {}\n%s\n}\n%s\n' "${3:-}" "$1" "${2:-}" > "$TREE/App/UsedWriter.swift"; }
listing() { printf '%s\n' "$@" > "$TREE/scripts/unwired-writers.tsv"; }
# THE WIRED SHAPE OF THE APP, which every case starts from: RootView takes two write
# closures, the reading of an invoice's screen, the opener and the menu's command,
# the app passes all five, reads the screen with the documents folder, and reads the
# menu's one action back through the object it passed.
root_view() { printf 'struct RootView: View {\n    var now: () -> Date = Date.init\n    var openInvoice: ((Int) -> Screen?)?\n    var writeTime: (() async -> String?)?\n    var writeDiscount: (() async -> String?)?\n    var edits: InvoiceEditCommand?\n    var openFile: ((URL) async -> String?)?\n}\n' > "$TREE/App/RootView.swift"; }
menu_command() { printf 'final class InvoiceEditCommand {\n    var open: Open?\n    var addDiscount: ((Int) -> Void)?\n}\n' > "$TREE/App/InvoiceEditCommand.swift"; }
the_app() { printf 'struct TheApp: App {\n    var body: some Scene {\n        RootView(%s)\n    }\n    func add() { %s }\n}\n' "$1" "$2" > "$TREE/App/TheApp.swift"; }
WIRED_WRITES='writeTime: opened.map { c in { nil } }, writeDiscount: opened.map { c in { nil } }, edits: edits'
WIRED_SCREEN='openInvoice: { id in list?.screen(for: id, documentsRoot: DocumentStore.liveRoot()) }'
WIRED_ARGS="$WIRED_SCREEN, $WIRED_WRITES, openFile: { file in await open(file) }"
WIRED_READ='guard let add = edits.addDiscount else { return }; add(1)'
reset_tree() { [ -n "$WORK" ] || exit 1; rm -rf "$TREE"; mkdir -p "$TREE/App" "$TREE/scripts"; : > "$TREE/scripts/unwired-writers.tsv"; root_view; menu_command; the_app "$WIRED_ARGS" "$WIRED_READ"; }
run_check() { OVATION_WRITERS_ROOT="$TREE" bash "$TARGET" 2>&1; }
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }

# 1. A writer the app constructs elsewhere is wired.
reset_tree; actor UsedWriter
caller
OUT="$(run_check)"; ST=$?
check "a writer the app constructs is wired" "$ST" "0" "$OUT"
check "and it says how many writers it judged" "$(says "$OUT" "1 writer(s)")" "yes"

# 2. The defect: declared, tested, and called by nothing in the app.
reset_tree; actor OrphanWriter
OUT="$(run_check)"; ST=$?
check "a writer nothing in the app uses is refused" "$ST" "1" "$OUT"
check "and it is named" "$(says "$OUT" "OrphanWriter")" "yes"

# 2b. A COMMENT IS NOT A CALLER: a header naming `OrphanWriter.write` elsewhere
#     passed the very writers this exists to find.
printf '// OrphanWriter.write is what ovation#999 will call.\n/* OrphanWriter(modelContainer:) */\n' > "$TREE/App/Mentions.swift"
OUT="$(run_check)"; ST=$?
check "a writer only named in comments elsewhere is still unwired" "$ST" "1" "$OUT"

# 3. LISTED WITH ITS ISSUE, it is allowed, because a writer landing one commit
#    before its screen is legitimate and common. The listing is the record.
printf 'OrphanWriter\tovation#999\tits screen is not built yet\n' > "$TREE/scripts/unwired-writers.tsv"
OUT="$(run_check)"; ST=$?
check "an unwired writer listed with the issue that wires it passes" "$ST" "0" "$OUT"
check "and it is still said, with its issue, rather than going quiet" "$(says "$OUT" "ovation#999")" "yes"

# 4. A LISTING WITH NO ISSUE is refused: an exemption must say what ends it (L129, L233).
printf 'OrphanWriter\t\tlater\n' > "$TREE/scripts/unwired-writers.tsv"
OUT="$(run_check)"; ST=$?
check "a listing that names no issue is refused" "$ST" "1" "$OUT"

# 5. A STALE LISTING: the writer is wired now, so its entry is refused, or the list
#    would go on excusing writers that no longer need it (L346).
reset_tree; actor UsedWriter
caller
printf 'UsedWriter\tovation#999\tits screen is not built yet\n' > "$TREE/scripts/unwired-writers.tsv"
OUT="$(run_check)"; ST=$?
check "a listing for a writer that is now wired is refused as stale" "$ST" "1" "$OUT"
check "and it says to remove that line" "$(says "$OUT" "remove it from")" "yes"

printf 'GoneWriter\tovation#999\tits screen is not built yet\n' > "$TREE/scripts/unwired-writers.tsv"
OUT="$(run_check)"; ST=$?
check "a listing for a writer the app no longer declares is refused as stale" "$ST" "1" "$OUT"
check "and it names the writer that is gone" \
    "$(says "$OUT" "GoneWriter is not a writer the app declares, so remove GoneWriter from")" "yes" "$OUT"

# 6. The wired shape passes, and says it judged the passing down, not only the types.
reset_tree; actor UsedWriter
caller
OUT="$(run_check)"; ST=$?
check "an app passing every closure and reading every action passes" "$ST" "0" "$OUT"
check "and it says the closures were judged" "$(says "$OUT" "every closure RootView is given")" "yes"

# 7. THE DEFECT, ovation#485: a layer drops a write, and the screen it feeds is the
#    screen of a launch with no store.
the_app 'writeTime: opened.map { c in { nil } }, edits: edits' "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "an app that does not pass a write closure is refused" "$ST" "1" "$OUT"
check "and the dropped closure is named" "$(says "$OUT" "without passing writeDiscount")" "yes"

# 8. PASSED AS A LITERAL NIL is the same defect spelled differently.
the_app 'writeTime: nil, writeDiscount: opened.map { c in { nil } }, edits: edits' "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "a write closure passed as nil is refused" "$ST" "1" "$OUT"
check "and it is named" "$(says "$OUT" "without passing writeTime")" "yes"

# 9. A COMMENT IS NOT AN ARGUMENT.
the_app 'writeTime: opened.map { c in { nil } }, // writeDiscount: later
                 edits: edits' "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "a write closure only named in a comment is still refused" "$ST" "1" "$OUT"

# 10. THE MENU: an action nothing reads is an entry present, enabled and doing nothing.
#     A writer's own method of the same name is not a read of the menu's action.
the_app "$WIRED_ARGS" 'try await writer.addDiscount(1)'
OUT="$(run_check)"; ST=$?
check "a menu action the app never reads through its command is refused" "$ST" "1" "$OUT"
check "and it is named" "$(says "$OUT" "never reads edits.addDiscount")" "yes"

# 11. SETTING IT IS NOT READING IT.
the_app "$WIRED_ARGS" 'edits.addDiscount = nil'
OUT="$(run_check)"; ST=$?
check "an action only ever assigned is refused as unread" "$ST" "1" "$OUT"

# 12. NOTHING TO JUDGE IS NOT A PASS (L98): with no RootView declared the check says
#     it could not measure, rather than finding every closure passed.
rm -f "$TREE/App/RootView.swift"; the_app "$WIRED_ARGS" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "with no RootView to read the closures from, it cannot measure" "$ST" "2" "$OUT"

# 13. NOT ONLY THE WRITES, ovation#949: the opener behind Open PDF is a closure passed
#     down by name like any write, and dropped it leaves the words drawn and dead.
reset_tree; actor UsedWriter
caller
the_app "$WIRED_SCREEN, $WIRED_WRITES" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "an app that does not pass a closure that is not a write is refused" "$ST" "1" "$OUT"
check "and the dropped closure is named" "$(says "$OUT" "without passing openFile")" "yes"

# 14. And passed as a literal nil.
the_app "$WIRED_SCREEN, $WIRED_WRITES, openFile: nil" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "the opener passed as nil is refused" "$ST" "1" "$OUT"

# 14b. A PROPERTY WITH A DEFAULT IS NOT ONE THE APP MUST PASS: `now` is a closure too,
#      and the wired shape, which never passes it, still passes.
the_app "$WIRED_ARGS" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "a closure RootView gives a default is not demanded of the app" "$ST" "0" "$OUT"

# 15. THE DOCUMENTS FOLDER: a screen read with nil has every kept PDF say this copy of
#     Ovation has no documents folder, which is the screen of a launch that may touch
#     nothing real.
the_app "openInvoice: { id in list?.screen(for: id, documentsRoot: nil) }, $WIRED_WRITES, openFile: { file in await open(file) }" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "an invoice's screen read with no documents folder is refused" "$ST" "1" "$OUT"
check "and it says what was not passed" "$(says "$OUT" "documentsRoot")" "yes"

# 15b. Left out altogether is the same defect.
the_app "openInvoice: { id in list?.screen(for: id) }, $WIRED_WRITES, openFile: { file in await open(file) }" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "an invoice's screen read without naming the documents folder is refused" "$ST" "1" "$OUT"

# 16. NOTHING TO JUDGE IS NOT A PASS (L98): where the app reads no invoice's screen
#     while building RootView, the folder it would have been given was never judged.
the_app "openInvoice: { id in somewhere(id) }, $WIRED_WRITES, openFile: { file in await open(file) }" "$WIRED_READ"
OUT="$(run_check)"; ST=$?
check "an app that reads no invoice's screen where it builds RootView is refused" "$ST" "1" "$OUT"
check "and it says the folder was not judged" "$(says "$OUT" "was not judged")" "yes"

reset_tree; caller; writer_with '    func moveShoot() {}'
OUT="$(run_check)"; ST=$?
check "a method nothing calls on a writer the app uses is refused (ovation#957)" "$ST" "1" "$OUT"
check "and it is named with its writer" "$(says "$OUT" "UsedWriter.moveShoot is a writer method nothing in the app calls")" "yes"
check "and the method the app calls is not" "$(says "$OUT" "UsedWriter.write")" "no"

listing $'UsedWriter.moveShoot\tovation#948\tits screen is not built yet'
OUT="$(run_check)"; ST=$?
check "an uncalled method listed with the issue that will call it passes" "$ST" "0" "$OUT"
check "and it is still said, with its issue" "$(says "$OUT" "UNCALLED, LISTED  UsedWriter.moveShoot: ovation#948")" "yes"
check "and the count of methods judged is said" "$(says "$OUT" "2 method(s)")" "yes"

listing $'UsedWriter.moveShoot\t\tlater'
OUT="$(run_check)"; ST=$?
check "a method listed with no issue is refused" "$ST" "1" "$OUT"

listing
printf '// w.moveShoot() is what ovation#948 will call.\n/* w.moveShoot() */\nlet w = UsedWriter(modelContainer: c)\nlet said = "w.moveShoot()"\n' > "$TREE/App/Mentions.swift"
OUT="$(run_check)"; ST=$?
check "a call only in a comment or a string is not a call" "$ST" "1" "$OUT"

printf 'let task = Task {}\ntask.moveShoot()\n' > "$TREE/App/Mentions.swift"
OUT="$(run_check)"; ST=$?
check "a call of the same name in a file that never names the writer is not a call" "$ST" "1" "$OUT"

rm -f "$TREE/App/Mentions.swift"; mkdir -p "$TREE/OvationTestSupport"
printf 'extension UsedWriter {\n    func moveForTests() async { await moveShoot() }\n}\n' > "$TREE/OvationTestSupport/Moves.swift"
OUT="$(run_check)"; ST=$?
check "a call from the folder only the tests compile is not a call, and its extension is not judged" \
    "$ST $(says "$OUT" "UsedWriter.moveShoot is a writer method") $(says "$OUT" "moveForTests")" "1 yes no" "$OUT"
rm -rf "$TREE/OvationTestSupport"

printf 'let w = UsedWriter(modelContainer: c)\nawait w\n    .moveShoot()\n' > "$TREE/App/Mentions.swift"
OUT="$(run_check)"; ST=$?
check "a call in another file that names the writer is a call" "$ST" "0" "$OUT"

printf 'let w = UsedWriter(modelContainer: c)\nawait w.moveShoot { later() }\n' > "$TREE/App/Mentions.swift"
OUT="$(run_check)"; ST=$?
check "a call that hands over only a trailing closure is a call" "$ST" "0" "$OUT"

listing $'UsedWriter.moveShoot\tovation#948\tits screen is not built yet'
OUT="$(run_check)"; ST=$?
check "a listing for a method the app now calls is refused as stale" "$ST" "1" "$OUT"
check "and it says to remove that line" "$(says "$OUT" "UsedWriter.moveShoot is called by the app now, so remove it from")" "yes"

rm -f "$TREE/App/Mentions.swift"; writer_with ''
OUT="$(run_check)"; ST=$?
check "a listing for a method its writer no longer declares is refused as stale" "$ST" "1" "$OUT"
check "and it says the method is gone" "$(says "$OUT" "UsedWriter declares no moveShoot")" "yes"

listing; writer_with $'    func save() { stamp() }\n    func stamp() {}'
printf 'let w = UsedWriter(modelContainer: c)\nawait w.write()\nawait w.save()\n' > "$TREE/App/Caller.swift"
OUT="$(run_check)"; ST=$?
check "a method another method of its writer calls is called" "$ST" "0" "$OUT"

caller; writer_with $'    func write() { context.delete(row); ModelContext(c).delete(row); made().delete(row) }\n    func delete() {}'
OUT="$(run_check)"; ST=$?
check "a call of the same name on something else in the writer's file is not a call to it" \
    "$ST $(says "$OUT" "UsedWriter.delete is a writer method nothing in the app calls")" "1 yes" "$OUT"

writer_with $'    func write() { Self.named(1); self.also(); UsedWriter.third() }\n    static func named(_ n: Int) {}\n    func also() {}\n    static func third() {}\n    func fourth() {}' \
    $'func start() async { await UsedWriter(modelContainer: c)\n    .fourth() }'
OUT="$(run_check)"; ST=$?
check "one on self, on the type or on a new writer there is" "$ST" "0" "$OUT"

caller; writer_with $'    private func stamp() {}\n    fileprivate func mark() {}'
OUT="$(run_check)"; ST=$?
check "a private method is not judged" "$ST" "0" "$OUT"

writer_with '' $'extension UsedWriter {\n    func later() {}\n}'
OUT="$(run_check)"; ST=$?
check "a method declared in an extension of the writer is judged" "$ST" "1" "$OUT"
check "and it is named" "$(says "$OUT" "UsedWriter.later")" "yes"

writer_with '    func record() {}' '' ': Recording'
printf 'func look(_ recorder: any Recording) async { await recorder.record() }\n' > "$TREE/App/Looks.swift"
OUT="$(run_check)"; ST=$?
check "a method called through the protocol its writer adopts is called" "$ST" "0" "$OUT"
rm -f "$TREE/App/Looks.swift"

reset_tree; caller; writer_with '    func setBeforeWriting() {}'; mkdir -p "$TREE/AppTests"
listing $'UsedWriter.setBeforeWriting\ttests\tthe seam a suite opens a race through'
printf 'let w = UsedWriter(modelContainer: c)\nawait w.setBeforeWriting()\n' > "$TREE/AppTests/Races.swift"
OUT="$(run_check)"; ST=$?
check "a method listed as a seam for the tests passes while a test calls it" "$ST" "0" "$OUT"
check "and it is still said" "$(says "$OUT" "UNCALLED, LISTED  UsedWriter.setBeforeWriting: tests")" "yes"
printf '// await w.setBeforeWriting()\n' > "$TREE/AppTests/Races.swift"
OUT="$(run_check)"; ST=$?
check "a seam no test calls is refused, since nothing calls it at all" \
    "$ST $(says "$OUT" "no test calls it")" "1 yes" "$OUT"
printf 'let w = UsedWriter(modelContainer: c)\nawait w.setBeforeWriting()\n' > "$TREE/AppTests/Races.swift"
cp "$TREE/AppTests/Races.swift" "$TREE/App/Races.swift"
OUT="$(run_check)"; ST=$?
check "a seam the app now calls is refused as stale" "$ST $(says "$OUT" "is called by the app now")" "1 yes" "$OUT"

reset_tree; actor OrphanWriter; listing $'OrphanWriter\tovation#999\tits screen is not built yet'
OUT="$(run_check)"; ST=$?
check "a writer listed whole owes no listing for each of its methods" "$ST" "0" "$OUT"

listing $'OrphanWriter\tovation#999\tits screen is not built yet' $'OrphanWriter.vanished\tovation#999\tits screen is not built yet'
OUT="$(run_check)"; ST=$?
check "a method listed for a writer that is listed whole is refused" "$ST" "1" "$OUT"
check "and it says the writer's own line covers it" "$(says "$OUT" "OrphanWriter is listed whole, so remove OrphanWriter.vanished")" "yes"

# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
