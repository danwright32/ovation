#!/bin/bash
# Whether anything below the app root reads the real clock for itself.
#
# ovation#1176. The review sheet for a correction judged its due date band by the
# real clock, because `InvoiceReviewer.openCorrection` built its presenter without
# the reviewer's clock and the presenter quietly fell back to `Date.init`. A test
# at a fixed clock then saw "201 days past its due date" on a $0.00 correction,
# and an ordinary review had the same fault. Nothing failed: a default parameter
# lets every call site forget the wiring and still compile (L74, L290).
#
# THE RULE: only `Ovation/App/OvationApp.swift`, the app root, reads the real
# clock, and it hands that clock to everything below it. A screen, a presenter, a
# writer or a command takes its clock as a parameter WITH NO DEFAULT, so a call
# site that hands it none fails to build, and a test hands it a fixed one.
#
# WHAT IS REFUSED, on any line outside the root. A `//` comment is not read, since
# a comment naming the defect is not the defect, but a `//` inside a string is
# string, so a URL does not hide the rest of its line:
#
#   Date()  NSDate()         a read of the clock, a default or a `?? Date()` alike
#   Date.init                passed as a function, which is the clock itself;
#                            `Date.init(timeIntervalSince1970:)` and the like
#                            build a fixed date and pass
#   .init()                  an inferred empty init, which for a Date is the
#                            clock. The scan cannot infer a type, and no app
#                            file wrote one when this was added, so any type is
#                            refused: write the type's name, `Foo()`
#   Date.now  .now           the clock by name, written out or inferred, in any
#                            position: `?? .now`, `{ .now }`, `return .now`,
#                            `[.now`, `? .now :`. A `.now` on a name, such as
#                            `ContinuousClock.now` or `hand.now`, is not this one
#   timeIntervalSinceNow     an interval from the clock, on either side
#   Date.timeIntervalSinceReferenceDate  CFAbsoluteTimeGetCurrent
#                            the clock as a number
#   isDateInToday  isDateInYesterday  isDateInTomorrow
#                            Calendar's own read of today
#   style: .relative  .timer  .offset   .relative(
#                            a Text or a format style that counts from now
#   localizedString(for:     without `relativeTo:` on the line, which is now
#   Timer.publish            each value it sends is the clock
#   TimelineView             its context's date is the real clock; a screen that
#                            needs a tick uses `EverySecond`, which hands its
#                            content no date at all
#
# ALLOWED, EACH FOR A WRITTEN REASON (L129, L233):
#
#   App/OvationApp.swift     the app root, the one place the real clock is read
#   App/EverySecond.swift    TimelineView only: the one tick, which redraws its
#                            content every second and passes it no date, so the
#                            screen still reads the clock it was handed. Held to
#                            that here: in this file a named closure parameter,
#                            `$0` or a `.date` read is refused, so the context
#                            cannot reach the content
#
# OUT OF SCOPE, on purpose: `ContinuousClock` and `DispatchTime` measure how long
# something took and never a date, so no band, deadline or stamp can age by them.
#
# COMMENTS ARE NOT READ. Each file is read through scripts/lib/swift_code.py
# first, which blanks its comments and keeps its strings and its line numbers.
#
# ONE PASS OF AWK OVER EVERY FILE (L297), and its own count of the files it read
# must match the files found, or the answer is CANNOT MEASURE: a scanner that
# crashed, or one that printed nothing and exited 0, would otherwise pass every
# tree (L98, L404). The suite plants both.
#
# Seam, so the suite drives it over a staged tree rather than this repository
# (L2): OVATION_REPO_ROOT.
set -uo pipefail

REPO_ROOT="${OVATION_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SOURCE_DIR="$REPO_ROOT/Ovation"
ROOT_FILE="App/OvationApp.swift"
TICK_FILE="App/EverySecond.swift"

if [ ! -d "$SOURCE_DIR" ]; then
    echo "CANNOT MEASURE: there is no source directory at $SOURCE_DIR."
    echo "    Nothing was scanned, which is not the same as nothing being wrong (L98)."
    exit 2
fi

found="$(find "$SOURCE_DIR" -name '*.swift' -type f)"
find_status=$?
if [ "$find_status" -ne 0 ]; then
    echo "CANNOT MEASURE: listing the Swift files under $SOURCE_DIR failed (exit $find_status)."
    exit 2
fi

READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/swift_code.py"
if ! CODE="$(mktemp -d)" || [ -z "$CODE" ]; then
    echo "CANNOT MEASURE: no temporary folder could be made to read the Swift files in."
    exit 2
fi
trap 'rm -rf "$CODE"' EXIT
read_as_code="$(python3 "$READER" --mirror "$SOURCE_DIR" "$CODE" 2>&1)"
reader_status=$?

files=()
while IFS= read -r file; do
    [ -n "$file" ] && files+=("$CODE/${file#"$SOURCE_DIR"/}")
done <<< "$found"

if [ "${#files[@]}" -eq 0 ]; then
    echo "CANNOT MEASURE: no Swift files were found under $SOURCE_DIR."
    echo "    A scan that examined nothing is not a clean scan (L98)."
    exit 2
fi

if [ "$reader_status" -ne 0 ] || [ "$read_as_code" != "${#files[@]}" ]; then
    echo "CANNOT MEASURE: the ${#files[@]} Swift file(s) found could not be read without their comments, so nothing was judged."
    echo "    scripts/lib/swift_code.py said: $read_as_code"
    exit 4
fi

said="$(awk -v source="$CODE/" -v root="$ROOT_FILE" -v tick="$TICK_FILE" '
    function refuse(form) { print relative ":" FNR ": " form }
    FNR == 1 {
        read++
        relative = substr(FILENAME, length(source) + 1)
    }
    relative != root {
        line = $0
        if (line ~ /(^|[^A-Za-z0-9_])(NS)?Date\(\)/) refuse("Date()")
        if (line ~ /(^|[^A-Za-z0-9_])Date\.init([^A-Za-z0-9_(]|\(\)|$)/) refuse("Date.init")
        if (line ~ /(^|[^A-Za-z0-9_])\.init\(\)/) refuse(".init()")
        if (line ~ /(^|[^A-Za-z0-9_])Date\.now([^A-Za-z0-9_]|$)/) refuse("Date.now")
        if (line ~ /(^|[^A-Za-z0-9_])\.now([^A-Za-z0-9_(]|$)/) refuse(".now")
        if (line ~ /timeIntervalSinceNow/) refuse("timeIntervalSinceNow")
        if (line ~ /Date\.timeIntervalSinceReferenceDate|CFAbsoluteTimeGetCurrent/) refuse("the clock as a number")
        if (line ~ /isDateIn(Today|Yesterday|Tomorrow)/) refuse("today by the calendar")
        if (line ~ /style:[[:space:]]*\.(relative|timer|offset)([^A-Za-z0-9_]|$)|\.relative\(/) refuse("a time counted from now")
        if (line ~ /localizedString\(for:/ && line !~ /relativeTo:/) refuse("a time counted from now")
        if (line ~ /Timer\.publish/) refuse("Timer.publish")
        if (relative != tick && line ~ /(^|[^A-Za-z0-9_])TimelineView([^A-Za-z0-9_]|$)/) refuse("TimelineView")
        if (relative == tick && line ~ /\{[[:space:]]*[A-Za-z][A-Za-z0-9_]*[[:space:]]+in([^A-Za-z0-9_]|$)|\$0|\.date([^A-Za-z0-9_]|$)/) refuse("the tick handing on its date")
    }
    END { print "SCANNED " read }
' "${files[@]+"${files[@]}"}")"
awk_status=$?

if [ "$awk_status" -ne 0 ]; then
    echo "CANNOT MEASURE: the scanner failed (exit $awk_status), so nothing was judged."
    exit 2
fi

case "$said" in
    *$'\n'*) last="${said##*$'\n'}"; offenders="${said%$'\n'*}" ;;
    *) last="$said"; offenders="" ;;
esac
scanned="${last#SCANNED }"
if [ "$last" != "SCANNED ${#files[@]}" ]; then
    case "$last" in SCANNED\ *) ;; *) scanned="no" ;; esac
    echo "CANNOT MEASURE: the scanner read $scanned file(s) of the ${#files[@]} found, so its silence means nothing."
    exit 2
fi

if [ -n "$offenders" ]; then
    echo "REFUSED: the real clock is read below the app root."
    printf '%s\n' "$offenders" | sed 's/^/        /'
    echo "    Only $ROOT_FILE reads the real clock (ovation#1176). Take the clock as a"
    echo "    parameter with no default, \`now: @escaping () -> Date\`, have the app root"
    echo "    hand it Date.init and every test a fixed moment. A screen that needs a tick"
    echo "    uses EverySecond and reads the clock it was handed."
    exit 1
fi

echo "OK: $scanned Swift file(s) scanned, and only the app root reads the real clock."
echo "        $ROOT_FILE"
echo "        $TICK_FILE (TimelineView only)"
exit 0
