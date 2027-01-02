#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "test run record tests" 36

TARGET="scripts/report-test-run.sh"
require_target "$TARGET"
require_target "scripts/lib/run-record.sh"
harness_temp_dir WORK
unset OVATION_TEST_RUN_RECORD_STAGED OVATION_TEST_RUN_RECORD_DIR OVATION_REPO_ROOT

REPO="$WORK/repo"
mkdir -p "$REPO" "$WORK/plain"
( cd "$REPO" && git init -q -b main && git config user.email builder@fixture.invalid \
  && git config user.name "Fixture Builder" && printf 'one\n' > tracked.txt && git add tracked.txt \
  && git commit -q -m start ) >/dev/null 2>&1
FIRST="$(git -C "$REPO" rev-parse HEAD)"
RUNS="$REPO/.git/ovation-test-runs"
TAB=$'\t'

. scripts/lib/repo-git.sh
. scripts/lib/pushed-commits.sh
. scripts/lib/durable-record.sh
. scripts/lib/run-record.sh
record() { ( run_record "$@" ) 2>&1; }
line() { sed -n "${1}p" "$RUNS/$FIRST" 2>/dev/null; }
lines_of() { [ -f "$1" ] && wc -l < "$1" | tr -d ' ' || echo "no file"; }

SAID="$(record "$REPO" 0 "" "" 121 121 1480 212)"
check "a real run that passed is kept in the git folder, in a file named by its commit" "$(lines_of "$RUNS/$FIRST")" "1" "$SAID"
LINE="$(line 1)"
check "with the commit and the verdict" "$(grep -c "${TAB}commit ${FIRST}${TAB}exit 0, passed${TAB}" <<< "$LINE")" "1" "$LINE"
check "the shell, unit and hosted counts" \
    "$(grep -c "${TAB}shell suites 121 of 121 passed${TAB}unit tests 1480${TAB}hosted tests 212${TAB}" <<< "$LINE")" "1" "$LINE"
check "that it was the whole run, on a folder that was its commit" \
    "$(grep -c "${TAB}the whole run${TAB}" <<< "$LINE"):$(grep -c "${TAB}the folder was the commit\$" <<< "$LINE")" "1:1" "$LINE"
check "and when it ended" \
    "$(grep -cE "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} [+-][0-9]{4}${TAB}" <<< "$LINE")" "1" "$LINE"
check "the run says where its counts are kept" "$(grep -cF "ovation-test-runs/$FIRST" <<< "$SAID")" "1" "$SAID"

record "$REPO" 7 "" "" 120 121 "" "" >/dev/null
check "a second run on the same commit is added beneath the first, which is kept" \
    "$(lines_of "$RUNS/$FIRST"):$(line 1 | grep -c 'exit 0, passed')" "2:1"
check "a run that failed says so with its exit code, and says what did not run" \
    "$(line 2 | grep -c "${TAB}exit 7, not a pass${TAB}the whole run${TAB}shell suites 120 of 121 passed${TAB}unit tests not run${TAB}hosted tests not run${TAB}")" \
    "1" "$(line 2)"
record "$REPO" 0 "" "OvationTests/MoneyTests" "" "" 12 "" >/dev/null
check "a narrowed run names what it was narrowed to, so its count is not read as the whole suite" \
    "$(line 3 | grep -c "${TAB}narrowed to OvationTests/MoneyTests${TAB}shell suites not run${TAB}unit tests 12${TAB}")" "1" "$(line 3)"
record "$REPO" "" "" "" "" "" "" "" >/dev/null
check "a run that ended with no status is not a pass" "$(line 4 | grep -c "${TAB}no exit status, not a pass${TAB}")" "1" "$(line 4)"

printf 'two\n' >> "$REPO/tracked.txt"
printf 'new\n' > "$REPO/untracked.txt"
record "$REPO" 0 "" "" 121 121 1480 212 >/dev/null
check "a run on a folder that differed from its commit says how many tracked files differed" \
    "$(line 5 | grep -c "${TAB}1 tracked file(s) differed from the commit\$")" "1" "$(line 5)"
( cd "$REPO" && rm untracked.txt && git commit -q -am second ) >/dev/null 2>&1
SECOND="$(git -C "$REPO" rev-parse HEAD)"
printf 'new\n' > "$REPO/untracked.txt"
check "a folder holding a file its commit lacks is not called the commit" \
    "$(run_record_folder_state "$REPO" "$SECOND")" "no tracked file differed from the commit, which lacks 1 file(s) the folder holds"
rm "$REPO/untracked.txt"

( cd "$REPO" && git worktree add -q -b side "$WORK/tree" && cd "$WORK/tree" \
  && git commit -q --allow-empty -m "on the side" ) >/dev/null 2>&1
SIDE="$(git -C "$WORK/tree" rev-parse HEAD)"
record "$WORK/tree" 0 "" "" 121 121 1480 212 >/dev/null
check "a run in a linked worktree is kept in the one folder every worktree shares" "$(lines_of "$RUNS/$SIDE")" "1"

SAID="$(record "$REPO" 0 "echo a stand in" "" 1 1 5 5)"
check "a run whose commands were injected writes nothing and says nothing" \
    "$(lines_of "$RUNS/$SECOND"):${SAID:-silent}" "no file:silent"
SAID="$(OVATION_TEST_RUN_RECORD_STAGED=1 OVATION_TEST_RUN_RECORD_DIR="$WORK/named-runs" record "$REPO" 0 "echo a stand in" "" 1 1 5 5)"
check "unless it declares the record is what it measures, and then it writes where it was told" \
    "$(lines_of "$WORK/named-runs/$SECOND"):$(lines_of "$RUNS/$SECOND")" "1:no file" "$SAID"

SAID="$(record "$REPO" 0 "" "" 121 121 1480 212 "$SIDE")"
check "a run whose folder moved to another commit is filed under the one it began on" \
    "$(lines_of "$RUNS/$SIDE"):$(lines_of "$RUNS/$SECOND")" "2:no file" "$SAID"
check "and says the folder moved, and where to" \
    "$(sed -n 2p "$RUNS/$SIDE" | grep -c "${TAB}the folder moved to ${SECOND:0:9} during the run\$")" "1" "$(cat "$RUNS/$SIDE")"

SAID="$(record "$WORK/plain" 0 "" "" 1 1 1 1)"; ST=$?
check "a folder that is no git checkout is not recorded, with the reason, and the run is not failed for it" \
    "$ST:$(grep -c 'is not recorded' <<< "$SAID")" "0:1" "$SAID"
SAID="$(OVATION_TEST_RUN_RECORD_STAGED=1 OVATION_TEST_RUN_RECORD_DIR="$REPO/tracked.txt" record "$REPO" 0 "echo a stand in" "" 1 1 1 1)"; ST=$?
check "a record that cannot be written is said, and does not fail the run" \
    "$ST:$(grep -c 'could not be written' <<< "$SAID")" "0:1" "$SAID"

counted() { run_record_counted; }
check "the count of a suite is the largest its output reports" \
    "$(printf 'Test run with 3 tests in 1 suite passed\nTest run with 212 tests in 9 suites passed\n' | counted)" "212"
check "and nothing when its output reports none" "$(printf 'nothing ran\n' | counted)" ""

report() {
    local root="$1"
    shift
    OVATION_REPO_ROOT="$root" "./$TARGET" "$@" 2>&1
}
OUT="$(report "$REPO" "$FIRST")"; ST=$?
check "the reader prints every run recorded for a commit" "$ST:$(grep -c "commit $FIRST" <<< "$OUT")" "0:5" "$OUT"
check "oldest first" "$(grep "commit $FIRST" <<< "$OUT" | sed -n 1p | grep -c 'exit 0, passed.*shell suites 121 of 121')" "1" "$OUT"
OUT="$(report "$WORK/tree" "$FIRST")"
check "from a linked worktree it finds a run made in the main folder" "$(grep -c "commit $FIRST" <<< "$OUT")" "5" "$OUT"
OUT="$(report "$WORK/tree")"; ST=$?
check "with no commit named it reads the one checked out where it was run" "$ST:$(grep -c "commit $SIDE" <<< "$OUT")" "0:2" "$OUT"
OUT="$(report "$REPO")"; ST=$?
check "a commit with no run recorded is an answer of its own, not an empty list" \
    "$ST:$(grep -c "No run of scripts/run-tests.sh is recorded for commit $SECOND" <<< "$OUT")" "1:1" "$OUT"
OUT="$(OVATION_TEST_RUN_RECORD_DIR="$WORK/named-runs" report "$REPO")"; ST=$?
check "pointed at a named folder, it reads what the writer was told to write there" \
    "$ST:$(grep -c "commit $SECOND" <<< "$OUT")" "0:1" "$OUT"
OUT="$(report "$REPO" no-such-commit)"; ST=$?
check "a commit git cannot find is unreadable, which is not the same as no run" "$ST:$(grep -c '^CANNOT READ' <<< "$OUT")" "2:1" "$OUT"
OUT="$(report "$WORK/plain")"; ST=$?
check "and so is a folder that is no git checkout" "$ST:$(grep -c '^CANNOT READ' <<< "$OUT")" "2:1" "$OUT"

RUNNER_TEXT="$(cat scripts/run-tests.sh)"
check "the runner loads the record's library and the three it asks through, and refuses by name without one" \
    "$(grep -A2 '^for record_needs in repo-git pushed-commits durable-record run-record; do$' <<< "$RUNNER_TEXT" | grep -c '^  \(require_lib\|\.\) "${REPO_ROOT}/scripts/lib/${record_needs}.sh"$')" "2"
check "it hands the record the status its cleanup was told, and whether its commands were injected" \
    "$(grep -c '^  run_record "${REPO_ROOT}" "${1:-}" "${TEST_COMMAND}${HOSTED_TEST_COMMAND}${UNLOCKED_COMMAND}' <<< "$RUNNER_TEXT")" "1"
check "it reads the commit before any suite runs, and hands that one over" \
    "$(awk '/^RUN_BEGAN_ON=/{at=NR} /^stop_cleanly_with release_on_the_way_out/{print (at && at<NR) ? "before" : "not before"; exit}' <<< "$RUNNER_TEXT"):$(grep -c ' "${RUN_BEGAN_ON:-}"$' <<< "$RUNNER_TEXT")" \
    "before:1"
check "and names a run that left out the Swift suites or the ones a Mac does not need" \
    "$(grep -c 'SKIP_XCODE_PHASE:+the script suites alone' <<< "$RUNNER_TEXT"):$(grep -c 'everything but the script suites Linux runs' <<< "$RUNNER_TEXT")" "1:1"
check "it names no seam of the record's, so its own suite has none to clear" \
    "$(grep -c 'OVATION_TEST_RUN_RECORD' <<< "$RUNNER_TEXT")" "0"
check "the runner writes its record in one place" "$(grep -c '^ *run_record ' scripts/run-tests.sh)" "1"
check "and that place is what it does on the way out, whatever way that is" \
    "$(awk '/^release_on_the_way_out\(\) \{/{inside=1} inside && /^ *run_record /{found=1} inside && /^}/{exit} END{print found+0}' scripts/run-tests.sh)" "1"

harness_end
