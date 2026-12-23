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
# WHAT IS REFUSED, on any line outside the root, comments excepted (anything after
# `//` on a line is not read, because a comment naming the defect is not the
# defect):
#
#   Date()  NSDate()         a read of the clock, a default or a `?? Date()` alike
#   Date.init                passed as a function, which is the clock itself;
#                            `Date.init(timeIntervalSince1970:)` and the like
#                            build a fixed date and pass
#   Date.now  `: .now`  `= .now`  `(.now`
#                            the clock by name, written out or inferred
#   timeIntervalSinceNow     an interval from the clock, on either side
#   Date.timeIntervalSinceReferenceDate  CFAbsoluteTimeGetCurrent
#                            the clock as a number
#   TimelineView             its context's date is the real clock; a screen that
#                            needs a tick uses `EverySecond`, which hands its
#                            content no date at all
#
# ALLOWED, EACH FOR A WRITTEN REASON (L129, L233):
#
#   App/OvationApp.swift     the app root, the one place the real clock is read
#   App/EverySecond.swift    TimelineView only: the one tick, which redraws its
#                            content every second and passes it no date, so the
#                            screen still reads the clock it was handed
#
# OUT OF SCOPE, on purpose: `ContinuousClock` measures how long something took and
# never a date, so no band, deadline or stamp can age by it.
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

files=()
while IFS= read -r file; do
    [ -n "$file" ] && files+=("$file")
done <<< "$found"

if [ "${#files[@]}" -eq 0 ]; then
    echo "CANNOT MEASURE: no Swift files were found under $SOURCE_DIR."
    echo "    A scan that examined nothing is not a clean scan (L98)."
    exit 2
fi

said="$(awk -v source="$SOURCE_DIR/" -v root="$ROOT_FILE" -v tick="$TICK_FILE" '
    FNR == 1 {
        read++
        relative = substr(FILENAME, length(source) + 1)
    }
    {
        line = $0
        cut = index(line, "//")
        if (cut > 0) line = substr(line, 1, cut - 1)
        if (relative != root) {
            if (line ~ /(^|[^A-Za-z0-9_])(NS)?Date\(\)/) print relative ":" FNR ": Date()"
            if (line ~ /(^|[^A-Za-z0-9_])Date\.init([^A-Za-z0-9_(]|\(\)|$)/) print relative ":" FNR ": Date.init"
            if (line ~ /(^|[^A-Za-z0-9_])Date\.now([^A-Za-z0-9_]|$)/) print relative ":" FNR ": Date.now"
            if (line ~ /[(:,=][[:space:]]*\.now([^A-Za-z0-9_(]|$)/) print relative ":" FNR ": .now"
            if (line ~ /timeIntervalSinceNow/) print relative ":" FNR ": timeIntervalSinceNow"
            if (line ~ /Date\.timeIntervalSinceReferenceDate|CFAbsoluteTimeGetCurrent/) print relative ":" FNR ": the clock as a number"
            if (relative != tick && line ~ /(^|[^A-Za-z0-9_])TimelineView([^A-Za-z0-9_]|$)/) print relative ":" FNR ": TimelineView"
        }
    }
    END { print "SCANNED " read }
' "${files[@]}")"  # never empty: an empty list answered CANNOT MEASURE above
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
