#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "window hold report tests" 58

TARGET="scripts/report-window-holds.sh"
require_target "$TARGET"
harness_temp_dir WORK
FIX="$WORK/fixtures"
mkdir -p "$FIX"

cat > "$WORK/gh" <<'SH'
#!/bin/bash
    all="$*"
    printf '%s\n' "$all" >> "$FIX/calls"
    answer() { if [ -f "$FIX/$1" ]; then cat "$FIX/$1"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi; }
    case "$all" in
        *"/actions/workflows/ci.yml/runs?"*) page="${all##*page=}"; answer "page-$page.json"
            for later in "$FIX/then-$page-"*; do if [ -f "$later" ]; then mv "$later" "$FIX/${later##*/then-"$page"-}"; fi; done ;;
        *"/actions/jobs/"*"/logs")
            id="${all##*/jobs/}"; id="${id%/logs}"
            if [ -f "$FIX/gone-$id" ]; then echo "gh: Gone (HTTP 410)" >&2; exit 1; fi
            answer "log-$id.txt" ;;
        *"/actions/runs/"*"/jobs?"*) id="${all##*/runs/}"; answer "jobs-${id%%/*}.json" ;;
        *) echo "stub gh: unexpected call: $all" >&2; exit 1 ;;
    esac
SH
chmod +x "$WORK/gh"

report() {
    FIX="$FIX" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" python3 "$TARGET" --until 2026-12-30 "$@" 2>&1
}
reset() { rm -f "$FIX"/*; }

runs() {
    local total="${1}" page="${2}"; shift 2
    local IFS=,
    printf '{"total_count":%s,"workflow_runs":[%s]}' "$total" "$*" > "$FIX/page-$page.json"
}
run_row() { printf '{"id":%s,"status":"%s","created_at":"%s","display_title":"SECRET TITLE"}' "${1}" "${3:-completed}" "${2}"; }
jobs() {
    printf '{"total_count":2,"jobs":[{"id":%s1,"name":"Linux","labels":["ubuntu-24.04"]},{"id":%s2,"name":"Mac","labels":["macos-26"]}]}' \
        "${1}" "${1}" > "$FIX/jobs-${1}.json"
}
NO_KEY=' For a window that was key: sent before it closed: not measured; sent after it closed: not measured; taken off the queue unsent: not measured.'
MORE_FOR_KEY=' For a window that was key: sent before it closed: 41 (3 controls agree); sent after it closed: unsteady (26, 38, 38); taken off the queue unsent: 37 (3 controls agree).'
BASELINE='Window hold baseline, window moved event sent before it closed: 5 (3 controls agree); sent after it closed: 3 (3 controls agree); taken off the queue unsent: 3 (3 controls agree).'"$NO_KEY"
PARTIAL='Window hold baseline, window moved event sent before it closed: 5 (3 controls agree); sent after it closed: unsteady (3, 3, 4); taken off the queue unsent: not measured.'"$NO_KEY"
BLIND='Window hold baseline, window moved event sent before it closed: unsteady (5, 6); sent after it closed: not measured; taken off the queue unsent: not measured.'"$NO_KEY"
END='Test run with 612 tests in 70 suites passed after 321.700 seconds.'
held() { printf 'Window held above the baseline, not failed: the case "%s" made a window still counted %s, where macOS alone counts 5 (window moved event sent before it closed).' "${1}" "${2}"; }
RUNNER="${BASELINE%"$NO_KEY"}$MORE_FOR_KEY"
alive() { printf 'Held by macOS, not failed: the case "%s" made a window still alive 0.0 seconds after it ended: HostedWindow 7 holding NSView.' "${1}"; }
was_key() { printf 'Window hold not judged: the case "%s" made a window macOS may hold, and it was key, and here macOS holds a window that was key a different number of times, so one hold more could not be told apart.' "${1}"; }
unjudged() { printf 'Window hold not judged: the case "%s" made a window macOS may hold, and the baseline for a window moved event sent after it closed is unsteady.' "${1}"; }
log() {
    local id="${1}"; shift
    jobs "$id"
    printf '2026-12-29T00:12:57.1369780Z %s\n' "Test run with 3057 tests in 220 suites passed after 101.433 seconds." "$@" > "$FIX/log-${id}2.txt"
    printf '2026-12-29T00:12:57.1369780Z shell suites only\n' > "$FIX/log-${id}1.txt"
}

reset
runs 3 1 "$(run_row 7 2026-12-29T18:00:00Z)" "$(run_row 8 2026-12-29T03:30:00Z)" "$(run_row 9 2026-12-26T18:00:00Z)"
log 7 "$BASELINE" "$(held 'a "quoted" click, kept' 6)" "$(held 'a "quoted" click, kept' 7)" "$(held 'another case' 6)" "$END"
log 8 "$BASELINE" "$(held 'a "quoted" click, kept' 6)" "$END"
log 9 "$BASELINE" "$END"
SAID="$(report)"
check "it leaves a log it has no need of unread" "$(grep -c 'jobs/71/logs' "$FIX/calls")" "0"
check "it asks for main alone, from midnight Eastern to the last second of the last day" \
    "$(grep -c 'branch=main&created=2026-12-24T00:00:00-05:00..2026-12-30T23:59:59-05:00' "$FIX/calls")" "1"
check_exit "a week with windows held is a report, not a failure" 0 report
check "it states its window of dates" "$(grep -c '2026-12-24 to 2026-12-30' <<<"$SAID")" "1"
check "a case is one row, in how many runs of how many read, with its most over and its days" \
    "$(grep -Ec '^2 of 3 +\+2 +Dec 28, Dec 29 +0 +a "quoted" click, kept$' <<<"$SAID")" "1"
check "a case held in one run is its own row" \
    "$(grep -Ec '^1 of 3 +\+1 +Dec 29 +0 +another case$' <<<"$SAID")" "1"
check "there is one table" "$(grep -c '^RUNS ' <<<"$SAID")" "1"
check "the case in the most runs comes first" "$(grep -E '^[0-9]+ of' <<<"$SAID" | sed -n 1p | grep -c quoted)" "1"
check "it says every run was read" "$(grep -c '3 run(s) of CI on main: 3 read, 0 not read' <<<"$SAID")" "1"
check "it never prints a run's title" "$(grep -c SECRET <<<"$SAID")" "0"

reset
runs 7 1 "$(run_row 1 2026-12-29T18:00:00Z)" "$(run_row 2 2026-12-29T18:00:00Z)" "$(run_row 3 2026-12-29T18:00:00Z)" \
    "$(run_row 4 2026-12-29T18:00:00Z in_progress)" "$(run_row 5 2026-12-29T18:00:00Z)" "$(run_row 6 2026-12-29T18:00:00Z)" \
    "$(run_row 12 2026-12-29T18:00:00Z)"
log 1 "$PARTIAL" "$(unjudged 'a slow case')" "$(unjudged 'a slow case')" "$END"
log 2 "$END"
jobs 3; touch "$FIX/gone-31" "$FIX/gone-32"
log 5 "$BASELINE" "$(held 'cut short' 6)"
log 6 "$BLIND" "$(unjudged 'a blind case')" "$END"
log 12 "$BASELINE" 'Window held above the baseline, not failed: the case "torn' "$END"
SAID="$(report)"
check "runs that could not be read are counted apart" "$(grep -c '7 run(s) of CI on main: 1 read, 6 not read' <<<"$SAID")" "1"
check "an expired log is said as expired" "$(grep -c '^  1  its log had expired$' <<<"$SAID")" "1"
check "a run with no baseline is said as such" "$(grep -c '^  1  its log holds no window hold baseline$' <<<"$SAID")" "1"
check "a run still going is said as such" "$(grep -c '^  1  it had not finished$' <<<"$SAID")" "1"
check "a hosted suite that never ended is not read" "$(grep -c '^  1  its hosted suite never reported an end$' <<<"$SAID")" "1"
check "a run whose baseline was never steady is not read" "$(grep -c '^  1  none of its baselines was steady$' <<<"$SAID")" "1"
check "a line torn in the log is not read as nothing held" "$(grep -c '^  1  it holds a window hold line that could not be parsed$' <<<"$SAID")" "1"
check "a run whose baseline was unsteady or missing for some windows is counted apart" \
    "$(grep -c '^1 of the runs read had a baseline that was unsteady or not measured for some windows' <<<"$SAID")" "1"
check "windows not judged are said" "$(grep -c '^2 of the 2 window(s) macOS held could not be judged' <<<"$SAID")" "1"
check "with why" "$(grep -c '^  2  the baseline for a window moved event sent after it closed is unsteady$' <<<"$SAID")" "1"
check "a case whose window was not judged has its own row, never read as clean" \
    "$(grep -Ec '^0 of 1 +none seen +none +1 +a slow case$' <<<"$SAID")" "1"
check "and no all clear is printed beside it" "$(grep -c 'No case held' <<<"$SAID")" "0"

reset
runs 2 1 "$(run_row 7 2026-12-29T18:00:00Z)" "$(run_row 8 2026-12-28T18:00:00Z)"
log 7 "$BASELINE" "$END"
log 8 'Window hold baseline, window moved event sent before it closed: 5 (3 cont' "$END"
SAID="$(report)"
check "nothing held says in how many runs read, with no table" \
    "$(grep -c 'No case held a window above the baseline in the 1 run(s) read' <<<"$SAID")/$(grep -c '^RUNS ' <<<"$SAID")" "1/0"
check "a torn baseline is not read" "$(grep -c '^  1  it holds a window hold line that could not be parsed$' <<<"$SAID")" "1"
log 8 "$PARTIAL" "$(held 'both ways' 6)" "$(unjudged 'both ways')" "$END"
check "a case held in a run and not judged for another window says both" \
    "$(report | grep -Ec '^1 of 2 +\+1 +Dec 28 +1 +both ways$')" "1"
log 8 "$BASELINE" 'Window hold not judged: the case "torn' "$END"
check "a torn not judged line is not read as judged" \
    "$(report | grep -c '^  1  it holds a window hold line that could not be parsed$')" "1"

reset
runs 2 1 "$(run_row 7 2026-12-29T18:00:00Z)" "$(run_row 8 2026-12-28T18:00:00Z)"
log 7 "$RUNNER" "$(alive 'a click')" "$(was_key 'a click')" "$(alive 'a picture')" "$(alive 'a picture')" "$END"
log 8 "$RUNNER" "$(alive 'a click')" "$(was_key 'a click')" "$(alive 'a picture')" "$(alive 'a picture')" "$END"
SAID="$(report)"
check_exit "a week that judged most windows is a report" 0 report
check "it counts the windows not judged for having been key, out of those macOS held, with why" \
    "$(grep -c '^2 of the 6 window(s) macOS held could not be judged' <<<"$SAID")/$(grep -c '^  2  it was key, and here macOS holds a window that was key a different number of times, so one hold more could not be told apart$' <<<"$SAID")" "1/1"
check "such a case has its own row" "$(grep -Ec '^0 of 2 +none seen +none +2 +a click$' <<<"$SAID")" "1"
check "a key baseline that differs or is unsteady does not make the run's own baseline partial" \
    "$(grep -c 'had a baseline that was unsteady' <<<"$SAID")" "0"
log 8 "$RUNNER" "$(alive 'a click')" "$(was_key 'a click')" "$(alive 'a sheet')" "$(was_key 'a sheet')" "$(alive 'a picture')" "$END"
check "a run that could not judge most of its windows is counted apart" \
    "$(report | grep -c '^1 of the runs read could not judge most of the windows macOS held')" "1"
check_exit "and beside a run that could, the week is still a report" 0 report
log 7 "$RUNNER" "$(alive 'a click')" "$(was_key 'a click')" "$END"
check_exit "a week whose runs mostly judged nothing is not healthy" 2 report
SAID="$(report)"
check "and says so, beside how many could not be judged" \
    "$(grep -c 'CANNOT MEASURE: every run read' <<<"$SAID")/$(grep -c '^3 of the 4 window(s) macOS held could not be judged' <<<"$SAID")" "1/1"
log 7 "$RUNNER" "$(alive 'a click')" "$(was_key 'a click')" "$(held 'a leak' 6)" "$END"
check_exit "but a week that named a held window reports it" 0 report
log 7 "${BASELINE%"$NO_KEY"}" "$END"
check "a baseline line with no reading for key windows is torn, not read" \
    "$(report | grep -c '^  1  it holds a window hold line that could not be parsed$')" "1"

reset
runs 1 1 "$(run_row 3 2026-12-29T18:00:00Z)"
jobs 3; touch "$FIX/gone-31" "$FIX/gone-32"
check_exit "a week in which no run could be read is not healthy" 2 report
check "and says no run was read, and why" \
    "$(report | grep -c 'CANNOT MEASURE: none of the 1 run(s)')/$(report | grep -c 'its log had expired')" "1/1"
check "and prints no all clear" "$(report | grep -c 'No case held')" "0"
runs 0 1
check_exit "a week with no run at all is not healthy" 2 report

reset
rows=()
for n in $(seq 1 100); do rows+=("$(run_row "$n" 2026-12-29T18:00:00Z in_progress)"); done
runs 101 1 ${rows[@]+"${rows[@]}"}
runs 101 2 "$(run_row 200 2026-12-29T18:00:00Z)"
log 200 "$BASELINE" "$(held 'on the second page' 6)" "$END"
check "a run on the second page is read" "$(report | grep -c 'on the second page$')" "1"
rm "$FIX/page-2.json"
check_exit "a page that could not be read refuses the whole table" 2 report
runs 101 2
check_exit "fewer runs than GitHub counted refuses the whole table" 2 report
check "and says how many were returned" "$(report | grep -c 'counted 101 row(s) and returned 100 different ones')" "1"
arrives_between_pages() {
    runs 102 1 "$(run_row 300 2026-12-29T19:00:00Z)" ${rows[@]+"${rows[@]:0:99}"}
    mv "$FIX/page-1.json" "$FIX/then-2-page-1.json"
    runs 101 1 ${rows[@]+"${rows[@]}"}
    runs 102 2 "$(run_row 100 2026-12-29T18:00:00Z in_progress)" "$(run_row 200 2026-12-29T18:00:00Z in_progress)"
    log 300 "$BASELINE" "$(held 'started between two pages' 6)" "$END"
}
arrives_between_pages
SAID="$(report)"
check "a run that starts between two page reads is read, and none is counted twice" \
    "$(grep -c '102 run(s) of CI on main: 1 read, 101 not read' <<<"$SAID")/$(grep -c 'started between two pages$' <<<"$SAID")" "1/1"
runs 1001 1 ${rows[@]+"${rows[@]}"}
check_exit "more runs than GitHub will list refuses the whole table" 2 report
check "and says to ask for fewer days" "$(report | grep -c 'ask for fewer days')" "1"

reset
runs 1 1 "$(run_row 7 2026-12-29T18:00:00Z)"
jobs 7
check "a log refused for another reason is not called expired" \
    "$(report | grep -c '^  1  its log could not be read$')" "1"

reset
runs 1 1 "$(run_row 7 2026-07-01T03:30:00Z)"
log 7 "$BASELINE" "$(held 'a summer case' 6)" "$END"
SAID="$(FIX="$FIX" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" python3 "$TARGET" --until 2026-07-01 --days 3 2>&1)"
check "a summer run's day is read in Eastern daylight time" \
    "$(grep -Ec '^1 of 1 +\+1 +Jun 30 +0 +a summer case$' <<<"$SAID")" "1"
check "and its window was asked for in that time" \
    "$(grep -c '2026-06-29T00:00:00-04:00..2026-07-01T23:59:59-04:00' "$FIX/calls")" "1"

check_exit "a day that is not a day is refused as used wrongly" 3 report --until yesterday
check_exit "a window of no days is refused as used wrongly" 3 report --days 0

phrases_written_by() {
    local writer="$1" phrase
    shift
    for phrase in "$@"; do
        grep -qF "$phrase" "$TARGET" || echo "report lacks: $phrase"
        grep -qF "$phrase" "$writer" || echo "$writer lacks: $phrase"
    done
}
check "every phrase it reads is one the hosted suite writes" \
    "$(phrases_written_by OvationHostedTests/WindowHolds.swift \
        'Window hold baseline, window moved event ' 'Window held above the baseline, not failed: ' \
        'made a window still counted ' 'where macOS alone counts ' 'Window hold not judged: ' \
        ' made a window macOS may hold, and ' ' controls agree' 'unsteady' 'not measured' \
        'sent before it closed' 'sent after it closed' 'taken off the queue unsent' \
        'For a window that was key: ')" ""
check "and it reads a case by the name the hosted suite gives it" \
    "$(phrases_written_by OvationHostedTests/HostedWindows.swift 'the case ' 'Held by macOS, not failed: ')$(
        grep -cF 'HostedWindows.run("the case \(name)"' OvationHostedTests/HostedWindows.swift)$(
        grep -cE '^(HELD|NOT_JUDGED)_MARK = ".*: the case "$' "$TARGET")" "12"

reset
repository_asked() {
    rm -f "$FIX/calls"
    env -u OVATION_REPO -u GITHUB_REPOSITORY FIX="$FIX" OVATION_GH="$WORK/gh" "$@" \
        python3 "$TARGET" --until 2026-12-30 >/dev/null 2>&1
    sed -nE 's|.*repos/([^/]+/[^/]+)/actions/workflows/.*|\1|p' "$FIX/calls" | sort -u
}
check "it asks about the repository OVATION_REPO names, before the workflow's own" \
    "$(repository_asked OVATION_REPO=named/first GITHUB_REPOSITORY=named/second)" "named/first"
check "with no OVATION_REPO it asks about the workflow's own repository" \
    "$(repository_asked GITHUB_REPOSITORY=named/second)" "named/second"
check "with neither it asks about Ovation's" "$(repository_asked)" "danwright32/ovation"
check "and it spells that name nowhere itself, since lib/github_repo.py holds it" \
    "$(grep -c 'danwright32/ovation' "$TARGET")" "0"

harness_end
