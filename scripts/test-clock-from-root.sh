#!/bin/bash
# Whether the clock from root check can tell a real clock read from a fixed date.
#
# ovation#1176. Every case drives the check over a STAGED tree rather than this
# repository, because a guard verified only against the current tree passes for as
# long as that tree happens to be clean and says nothing about what it would catch
# (L1, L2). Each bad form is planted on its own, and the scanner itself is made to
# crash and to fall silent, because a check whose scanner failed must not read as a
# clean tree (L98, L404).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "clock from root tests" 86

TARGET="scripts/check-clock-from-root.sh"
require_target "$TARGET"
harness_temp_dir WORK

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/Ovation/App" "$root/Ovation/Document"
    printf 'let progress = LaunchProgress(now: Date.init)\nstore.load(now: Date())\n' \
        > "$root/Ovation/App/OvationApp.swift"
    printf 'struct EverySecond<Content: View>: View {\n    var body: some View { TimelineView(.periodic(from: .distantPast, by: 1)) { _ in content() } }\n}\n' \
        > "$root/Ovation/App/EverySecond.swift"
    cat > "$root/Ovation/Document/Fixed.swift" <<'SWIFT'
let day = Date(timeIntervalSince1970: 1_790_000_000)
let built = Date.init(timeIntervalSince1970: 0)
let later = day.addingTimeInterval(86_400)
let started = ContinuousClock.now
let deadline = DispatchTime.now() + 1
let business = BusinessDate.stamping(day)
let updated = BusinessDate()
// comparing stored dates against Date() could never be tested
init(now: @escaping () -> Date) { self.now = now }
let link = "https://example.com" // Date() named in a comment after a string
let handed = hand.now
let said = RelativeDateTimeFormatter().localizedString(for: due, relativeTo: now())
var face: some View { Text(due, style: .date) }
SWIFT
    printf '%s' "$root"
}

run_check() {
    OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1
}
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }

CLEAN="$(stage clean)"
OUT_CLEAN="$(run_check "$CLEAN")"; ST_CLEAN=$?
check "a tree where only the root reads the clock and the tick draws a timeline passes" "$ST_CLEAN" "0" "$OUT_CLEAN"
check "and it says how many files it scanned, so a scan of nothing is visible" \
    "$(says "$OUT_CLEAN" "3 Swift file(s) scanned")" "yes"

BLOCK="$(stage "a clock read in a block comment")"
printf 'struct Planted {\n    /* let stamped = Date()\n       and Date.now /* or Timer.publish */ too */\n    let handed: () -> Date\n}\n' \
    > "$BLOCK/Ovation/Document/Planted.swift"
OUT_BLOCK="$(run_check "$BLOCK")"; ST_BLOCK=$?
check "a clock read named only inside a block comment, with another nested in it, is not refused" "$ST_BLOCK" "0" "$OUT_BLOCK"
check "and the file holding it is counted as scanned" "$(says "$OUT_BLOCK" "4 Swift file(s) scanned")" "yes"

plant() {
    local name="$1" line="$2" form="$3" tree out status
    tree="$(stage "$name")"
    printf 'struct Planted {\n%s\n}\n' "$line" > "$tree/Ovation/Document/Planted.swift"
    out="$(run_check "$tree")"; status=$?
    check "$name is refused" "$status" "1" "$out"
    check "and the refusal names the file, the line and the form: $form" \
        "$(says "$out" "Document/Planted.swift:2: $form")" "yes"
}

plant "a parameter defaulting to the clock" \
    '    init(now: @escaping () -> Date = Date.init) {}' "Date.init"
plant "a property defaulting to the clock" \
    '    var now: () -> Date = Date.init' "Date.init"
plant "a closure default reading the clock" \
    '    var now: () -> Date = { Date() }' "Date()"
plant "a fallback to the clock" \
    '    let when = stamped ?? Date()' "Date()"
plant "a business day stamped from the clock by default" \
    '    func add(on day: BusinessDate = BusinessDate.stamping(Date())) {}' "Date()"
plant "a plain read of the clock" \
    '    let finished = Date()' "Date()"
plant "the clock by its name" \
    '    let finished = Date.now' "Date.now"
plant "the clock by its inferred name" \
    '    func stamp(at instant: Date = .now) {}' ".now"
plant "an interval from the clock" \
    '    let age = stamped.timeIntervalSinceNow' "timeIntervalSinceNow"
plant "the Foundation object clock" \
    '    let finished = NSDate()' "Date()"
plant "the clock as a number" \
    '    let at = CFAbsoluteTimeGetCurrent()' "the clock as a number"
plant "the clock as a reference date number" \
    '    let at = Date.timeIntervalSinceReferenceDate' "the clock as a number"
plant "a timeline outside the tick" \
    '    var body: some View { TimelineView(.periodic(from: since, by: 1)) { context in Text("\(context.date)") } }' \
    "TimelineView"

plant "a fallback to the inferred clock" \
    '    let when = stamped ?? .now' ".now"
plant "a closure default returning the inferred clock" \
    '    var now: () -> Date = { .now }' ".now"
plant "a function returning the inferred clock" \
    '    func at() -> Date { return .now }' ".now"
plant "the inferred clock in a list" \
    '    let days = [.now, due]' ".now"
plant "the inferred clock in a choice" \
    '    let day = late ? .now : due' ".now"
plant "an inferred empty init of a date" \
    '    let day: Date = .init()' ".init()"
plant "today by the calendar" \
    '    let today = Calendar.current.isDateInToday(due)' "today by the calendar"
plant "yesterday by the calendar" \
    '    let past = Calendar.current.isDateInYesterday(due)' "today by the calendar"
plant "tomorrow by the calendar" \
    '    let soon = Calendar.current.isDateInTomorrow(due)' "today by the calendar"
plant "a relative text" \
    '    var body: some View { Text(due, style: .relative) }' "a time counted from now"
plant "a timer text" \
    '    var body: some View { Text(due, style: .timer) }' "a time counted from now"
plant "an offset text" \
    '    var body: some View { Text(due, style: .offset) }' "a time counted from now"
plant "a relative format style" \
    '    let said = due.formatted(.relative(presentation: .named))' "a time counted from now"
plant "a relative formatter with no reference date" \
    '    let said = RelativeDateTimeFormatter().localizedString(for: due)' "a time counted from now"
plant "a timer publisher" \
    '    let ticks = Timer.publish(every: 1, on: .main, in: .common).autoconnect()' "Timer.publish"
plant "a read after a string holding two slashes" \
    '    let url = "https://example.com"; let finished = Date()' "Date()"

tick_case() {
    local name="$1" body="$2" tree out status
    tree="$(stage "$name")"
    printf 'struct EverySecond<Content: View>: View {\n%s\n}\n' "$body" > "$tree/Ovation/App/EverySecond.swift"
    out="$(run_check "$tree")"; status=$?
    check "$name is refused" "$status" "1" "$out"
    check "and the refusal names the tick's line" \
        "$(says "$out" "App/EverySecond.swift:2: the tick handing on its date")" "yes"
}

tick_case "a tick handing its context's date to its content" \
    '    var body: some View { TimelineView(.periodic(from: .distantPast, by: 1)) { context in content(context.date) } }'
tick_case "a tick handing on its date through the shorthand" \
    '    var body: some View { TimelineView(.periodic(from: .distantPast, by: 1)) { content($0.date) } }'
tick_case "a tick handing its whole context to its content" \
    '    var body: some View { TimelineView(.periodic(from: .distantPast, by: 1)) { ctx in content(ctx) } }'

TICK="$(stage tick-reads-clock)"
printf 'let now = Date()\n' >> "$TICK/Ovation/App/EverySecond.swift"
OUT_TICK="$(run_check "$TICK")"; ST_TICK=$?
check "the tick may draw a timeline but may not read the clock itself" "$ST_TICK" "1" "$OUT_TICK"
check "and that refusal names the tick's own line" \
    "$(says "$OUT_TICK" "App/EverySecond.swift:4: Date()")" "yes"

MANY="$(stage two-forms)"
printf 'let a = Date()\nlet b = Date.now\n' > "$MANY/Ovation/Document/Two.swift"
OUT_MANY="$(run_check "$MANY")"; ST_MANY=$?
check "every read in a file is named, not only the first" "$ST_MANY" "1" "$OUT_MANY"
check "the first read is named" "$(says "$OUT_MANY" "Document/Two.swift:1: Date()")" "yes"
check "and the second" "$(says "$OUT_MANY" "Document/Two.swift:2: Date.now")" "yes"
check "and the refusal names the remedy rather than only the fault" \
    "$(says "$OUT_MANY" "with no default")" "yes"

FAKES="$WORK/fakes"
mkdir -p "$FAKES/crashing" "$FAKES/silent" "$FAKES/find"
printf '#!/bin/sh\nexit 2\n' > "$FAKES/crashing/awk"
printf '#!/bin/sh\nexit 0\n' > "$FAKES/silent/awk"
printf '#!/bin/sh\nexit 1\n' > "$FAKES/find/find"
chmod +x "$FAKES/crashing/awk" "$FAKES/silent/awk" "$FAKES/find/find"
DIRTY="$(stage dirty-under-fakes)"
printf 'let finished = Date()\n' > "$DIRTY/Ovation/Document/Dirty.swift"

OUT_CRASH="$(PATH="$FAKES/crashing:$PATH" run_check "$DIRTY")"; ST_CRASH=$?
check "a scanner that crashes cannot measure, rather than passing a dirty tree" "$ST_CRASH" "2" "$OUT_CRASH"
check "and it says the scanner failed" "$(says "$OUT_CRASH" "the scanner failed (exit 2)")" "yes"

OUT_SILENT="$(PATH="$FAKES/silent:$PATH" run_check "$DIRTY")"; ST_SILENT=$?
check "a scanner that prints nothing and exits 0 cannot measure either" "$ST_SILENT" "2" "$OUT_SILENT"
check "and it says the scanner read no file" "$(says "$OUT_SILENT" "read no file(s)")" "yes"

OUT_FIND="$(PATH="$FAKES/find:$PATH" run_check "$DIRTY")"; ST_FIND=$?
check "a listing that fails cannot measure" "$ST_FIND" "2" "$OUT_FIND"

mkdir -p "$FAKES/mktemp" "$WORK/away"
printf '#!/bin/bash\nexit 1\n' > "$FAKES/mktemp/mktemp"
chmod +x "$FAKES/mktemp/mktemp"
CHECK_FROM_AWAY="$PWD/$TARGET"
OUT_NOROOM="$(cd "$WORK/away" && PATH="$FAKES/mktemp:$PATH" OVATION_REPO_ROOT="$DIRTY" bash "$CHECK_FROM_AWAY" 2>&1)"; ST_NOROOM=$?
check "no folder to copy the files into cannot measure" "$ST_NOROOM" "2" "$OUT_NOROOM"
check "and nothing is written where the check was run from" "$(ls -A "$WORK/away")" "" "$OUT_NOROOM"

OUT_REAL="$(run_check "$DIRTY")"; ST_REAL=$?
check "and the same tree with the real tools is refused, so the fakes were what changed" "$ST_REAL" "1" "$OUT_REAL"

OUT_ABSENT="$(run_check "$WORK/no-such-tree")"; ST_ABSENT=$?
check "a missing source directory cannot be measured" "$ST_ABSENT" "2" "$OUT_ABSENT"
check "and it says nothing was scanned" "$(says "$OUT_ABSENT" "CANNOT MEASURE")" "yes"

EMPTY="$WORK/empty-tree"
mkdir -p "$EMPTY/Ovation"
OUT_EMPTY="$(run_check "$EMPTY")"; ST_EMPTY=$?
check "a source directory holding no Swift files cannot be measured either" "$ST_EMPTY" "2" "$OUT_EMPTY"

OUT_REPO="$(./"$TARGET" 2>&1)"; ST_REPO=$?
check "this repository passes: only the app root reads the real clock" "$ST_REPO" "0" "$OUT_REPO"
[ "$ST_REPO" = "0" ] || printf '%s\n' "$OUT_REPO" | head -n 30 | sed 's/^/        /'

harness_end
