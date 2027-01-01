#!/bin/bash
# The suite for scripts/check-flaky-jobs.sh.
#
# ovation#493. Nothing recorded that a job went red and then green on a re-run
# of the same commit: ovation#433 and ovation#279 were found by a person being
# there at the time. The check counts them over the last 30 days so a flaky suite
# has a number, and every outcome it can give is produced here (L151).
#
# THE TRACKER IS A STUB. `gh` is replaced by a script answering from fixture
# files, so nothing reaches GitHub and a case names the runs it is about rather
# than depending on what happened to fail this month (L2, L291).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "flaky job count tests" 38

TARGET="scripts/check-flaky-jobs.sh"
require_target "$TARGET"
harness_temp_dir WORK

FIX="$WORK/fixtures"
mkdir -p "$FIX"
# The stub. `api .../actions/runs?created=DAY` answers runs-DAY.json, or an empty
# list for a day with no fixture; `api .../runs/ID/attempts/N/jobs` answers
# jobs-ID-N.json. FAIL_ON makes any call whose arguments contain it fail, the
# way a gh with no network does.
cat > "$WORK/gh" <<'SH'
#!/bin/bash
all="$*"
if [ -n "${FAIL_ON:-}" ] && [[ "$all" == *"$FAIL_ON"* ]]; then
  echo "HTTP 502: bad gateway" >&2; exit 1
fi
printf '%s\n' "$all" >> "$FIX/calls"
if [ "$1" = "api" ] && [[ "$2" == *"/actions/runs?created="* ]]; then
  day="${2##*created=}"; day="${day%%&*}"
  if [ -f "$FIX/runs-$day.json" ]; then cat "$FIX/runs-$day.json"; else echo '{"total_count":0,"workflow_runs":[]}'; fi
  exit 0
fi
if [ "$1" = "api" ] && [[ "$2" == */check-runs/*/annotations* ]]; then
  id="${2##*/check-runs/}"; id="${id%%/*}"
  if [ -f "$FIX/notes-$id.json" ]; then cat "$FIX/notes-$id.json"; else echo '[]'; fi
  exit 0
fi
if [ "$1" = "api" ]; then
  id="$(sed -E 's|.*/runs/([0-9]+)/attempts/([0-9]+)/jobs.*|\1-\2|' <<< "$2")"
  if [ -f "$FIX/jobs-$id.json" ]; then cat "$FIX/jobs-$id.json"; exit 0; fi
  echo "HTTP 404: Not Found" >&2; exit 1
fi
echo "stub gh: unexpected call: $all" >&2
exit 1
SH
chmod +x "$WORK/gh"

run_it() {
    FIX="$FIX" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" \
        OVATION_FLAKY_TODAY="2026-09-29" python3 "$TARGET" "$@" 2>&1
}
failing_on() {
    FIX="$FIX" FAIL_ON="$1" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" \
        OVATION_FLAKY_TODAY="2026-09-29" python3 "$TARGET" 2>&1
}

runs() {
    # day, then one JSON object per remaining argument
    local day="$1"; shift
    local IFS=,
    printf '{"total_count":%d,"workflow_runs":[%s]}' "$#" "$*" > "$FIX/runs-$day.json"
}
run_row() {
    # id, attempt, workflow id, workflow name, sha
    printf '{"id":%s,"run_attempt":%s,"workflow_id":%s,"name":"%s","head_sha":"%s"}' \
        "$1" "$2" "$3" "$4" "$5"
}
jobs() {
    # run id, attempt, then name=conclusion pairs
    local id="$1" attempt="$2" first=1 job=0 pair; shift 2
    { printf '{"total_count":%d,"jobs":[' "$#"
      for pair in "$@"; do
        [ "$first" = 1 ] || printf ','
        first=0
        job=$((job + 1))
        printf '{"id":%s%s%s,"name":"%s","conclusion":"%s"}' "$id" "$attempt" "$job" "${pair%%=*}" "${pair#*=}"
      done
      printf ']}'; } > "$FIX/jobs-$id-$attempt.json"
}
reset() { rm -f "$FIX"/*; }

# ---------------------------------------------------------------------------
# Nothing re-run in the window.
# ---------------------------------------------------------------------------
reset
runs 2026-09-20 "$(run_row 1 1 10 CI aaaaaaaa11111111)" "$(run_row 2 1 10 CI bbbbbbbb22222222)"
check_exit "a window where nothing was re-run is clear" 0 run_it
check "and says how many runs it read over how many days" \
    "$(run_it | grep -c 'CLEAR: 2 run(s) over the last 30 days, 0 re-run')" "1"
check "and it asked about every day of the window, today included" \
    "$(grep -c 'created=' "$FIX/calls")" "$((30 * 2))"
check "and it never asked for the jobs of a run that was not re-run" \
    "$(grep -c 'attempts' "$FIX/calls")" "0"

# ---------------------------------------------------------------------------
# THE CASE THIS EXISTS FOR: a job red on the first attempt and green on the re-run.
# ---------------------------------------------------------------------------
reset
runs 2026-09-20 "$(run_row 7 2 10 CI 94b195b2aaaaaaaa)"
jobs 7 1 "Shell suites on Linux=failure" "Build both configurations=success"
jobs 7 2 "Shell suites on Linux=success" "Build both configurations=success"
check_exit "a job that failed then passed on a re-run of the same run is found" 1 run_it
check "and it is named with its workflow, its count and the commit" \
    "$(run_it | grep -c 'FLAKY  CI: Shell suites on Linux, 1 time(s): run 7 on 94b195b2')" "1"
check "and the job that passed both times is not accused" \
    "$(run_it | grep -c 'Build both configurations')" "0"
check "and the verdict counts it" \
    "$(run_it | grep -c 'FOUND: 1 job(s) went red then green on a re-run of the same commit, 1 time(s) in all, over the last 30 days.$')" "1"

reset
runs 2026-09-20 "$(run_row 7 2 10 CI 94b195b2aaaaaaaa)"
jobs 7 1 "Shell suites part 2 of 4=failure" "Shell suites part 1 of 4=success" "Shell suites on Linux=failure"
jobs 7 2 "Shell suites part 2 of 4=success" "Shell suites part 1 of 4=success" "Shell suites on Linux=success"
check "a part that flaked is counted once, and the check that only repeats its verdict is not" \
    "$(run_it | grep -c 'FLAKY'):$(run_it | grep -c 'FLAKY  CI: Shell suites part 2 of 4, 1 time(s)')" "1:1"
jobs 7 1 "Shell suites part 2 of 4=success" "Shell suites on Linux=failure"
jobs 7 2 "Shell suites part 2 of 4=success" "Shell suites on Linux=success"
check "and that check flaking by itself is still counted" \
    "$(run_it | grep -c 'FLAKY  CI: Shell suites on Linux, 1 time(s)')" "1"
reset
runs 2026-09-20 "$(run_row 7 2 10 CI 94b195b2aaaaaaaa)"
jobs 7 1 "Shell suites on Linux=failure" "Build both configurations=success"
jobs 7 2 "Shell suites on Linux=success" "Build both configurations=success"

# THE VERDICT CHANGES ONLY WHEN THE FINDING DOES. What the check prints on
# stdout is what the workflow hands report-finding.sh as --verdict-file, and a
# new comment is written whenever that text differs. The window slides every
# day, so the number of runs in it moves while the flaky set stays put; a
# verdict carrying that number would comment on the finding daily (ovation#512).
# So two windows with different run totals and the same flake must say the same
# thing, and the totals go to stderr, which reaches the log and not the verdict.
verdict_only() {
    FIX="$FIX" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" \
        OVATION_FLAKY_TODAY="2026-09-29" python3 "$TARGET" 2>/dev/null
}
FIRST_VERDICT="$(verdict_only)"
runs 2026-09-22 "$(run_row 30 1 10 CI dddddddd33333333)" "$(run_row 31 1 12 Other eeeeeeee44444444)"
SECOND_VERDICT="$(verdict_only)"
check "more runs in the window with the same flake give an identical verdict" \
    "$([ "$FIRST_VERDICT" = "$SECOND_VERDICT" ] && echo same || printf 'differs:\n%s\n---\n%s' "$FIRST_VERDICT" "$SECOND_VERDICT")" "same"
check "and the totals still reach the log, on stderr" \
    "$(FIX="$FIX" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" OVATION_FLAKY_TODAY="2026-09-29" \
        python3 "$TARGET" 2>&1 >/dev/null | grep -c 'Read 3 run(s) over the last 30 days, 1 re-run')" "1"
rm -f "$FIX/runs-2026-09-22.json"

# COUNTED PER JOB ACROSS RUNS, keyed on the workflow's id rather than its name,
# and the name shown is the one the newest run carried.
reset
runs 2026-09-20 "$(run_row 7 2 10 CI aaaaaaaa00000001)"
runs 2026-09-25 "$(run_row 8 3 10 'CI renamed' bbbbbbbb00000002)" "$(run_row 9 2 11 Other cccccccc00000003)"
jobs 7 1 "Shell=failure"; jobs 7 2 "Shell=success"
jobs 8 1 "Shell=failure"; jobs 8 2 "Shell=failure"; jobs 8 3 "Shell=success"
jobs 9 1 "Shell=failure"; jobs 9 2 "Shell=success"
check "two flakes of one job in one workflow are one line counting two" \
    "$(run_it | grep -c 'FLAKY  CI renamed: Shell, 2 time(s): run 7 on aaaaaaaa, run 8 on bbbbbbbb')" "1"
check "and a job of the same name in another workflow is its own line" \
    "$(run_it | grep -c 'FLAKY  Other: Shell, 1 time(s)')" "1"

# FAILED THEN PASSED, IN THAT ORDER. Passed then failed is a regression or a
# change in the world, not a flake, and a job that only failed is just red.
reset
runs 2026-09-20 "$(run_row 7 2 10 CI aaaaaaaa11111111)" "$(run_row 8 2 10 CI bbbbbbbb22222222)"
jobs 7 1 "Shell=success"; jobs 7 2 "Shell=failure"
jobs 8 1 "Shell=failure"; jobs 8 2 "Shell=failure"
check_exit "passed then failed, or failed twice, is not a flake" 0 run_it
check "and the re-runs were still counted" \
    "$(run_it | grep -c 'CLEAR: 2 run(s) over the last 30 days, 2 re-run')" "1"

reset
runs 2026-09-20 "$(run_row 7 2 10 CI aaaaaaaa11111111)"
jobs 7 1 "Shell=cancelled"; jobs 7 2 "Shell=success"
check_exit "a cancelled attempt followed by a pass is not a flake" 0 run_it

printf '[{"id":1,"message":"The job has exceeded the maximum execution time of 30m0s"},{"id":2,"message":"The operation was canceled."}]' > "$FIX/notes-711.json"
check_exit "an attempt stopped by its own time limit and then a pass is a flake, though GitHub calls both cancelled" 1 run_it
check "and it is named" "$(run_it | grep -c 'FLAKY  CI: Shell, 1 time(s): run 7 on aaaaaaaa')" "1"

reset
runs 2026-09-20 "$(run_row 7 2 10 CI aaaaaaaa11111111)"
jobs 7 1 "Shell=timed_out"; jobs 7 2 "Shell=success"
OUT="$(run_it)"; ST=$?
check "and so is one GitHub itself says timed out" \
    "$ST:$(grep -c 'FLAKY  CI: Shell, 1 time(s): run 7 on aaaaaaaa' <<< "$OUT")" "1:1" "$OUT"

# SEPARATE RUNS ON ONE COMMIT ARE NOT RE-RUNS. A new run exists because a new
# event arrived, a schedule, an edited pull request or a finished workflow, and
# that event is an input besides the commit: a monitor going green when the
# world changed is the monitor working (L144).
reset
runs 2026-09-20 "$(run_row 7 1 10 CI aaaaaaaa11111111)" "$(run_row 8 1 10 CI aaaaaaaa11111111)"
check_exit "two single attempt runs on one commit are not asked about" 0 run_it
check "and no jobs were fetched for them" "$(grep -c 'attempts' "$FIX/calls")" "0"

# ---------------------------------------------------------------------------
# NOTHING MEASURED IS NOT A PASS, and each way of measuring nothing is its own
# sentence (L98, L11).
# ---------------------------------------------------------------------------
reset
runs 2026-09-20 "$(run_row 7 2 10 CI aaaaaaaa11111111)"
jobs 7 1 "Shell=failure"; jobs 7 2 "Shell=success"
check_exit "a day that could not be listed cannot measure" 2 failing_on "created=2026-09-11"
check "and names the day" \
    "$(failing_on "created=2026-09-11" | grep -c 'the runs created on 2026-09-11 could not be listed')" "1"
check_exit "an attempt whose jobs could not be read cannot measure" 2 failing_on "attempts/1/jobs"
check "and names the run" \
    "$(failing_on "attempts/1/jobs" | grep -c 'the jobs of run 7 attempt 1 could not be read')" "1"

printf 'HTTP 504\n' > "$FIX/runs-2026-09-21.json"
check_exit "a day listed as something that is not JSON cannot measure" 2 run_it
rm -f "$FIX/runs-2026-09-21.json"

# A DAY AS LONG AS THE LIST'S LIMIT may have been cut short, and the runs past
# it are exactly the ones this cannot see (L211).
limited() {
    FIX="$FIX" OVATION_GH="$WORK/gh" OVATION_REPO="owner/repo" OVATION_FLAKY_TODAY="2026-09-29" \
        OVATION_FLAKY_DAY_LIMIT=1 python3 "$TARGET" 2>&1
}
check_exit "a day as long as its limit cannot measure" 2 limited
check "and says it may have been cut short" \
    "$(limited | grep -c 'may have been cut short')" "1"

jobs 7 1 "Shell=failure"
python3 -c 'import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["total_count"]=150; json.dump(d,open(p,"w"))' "$FIX/jobs-7-1.json"
check_exit "an attempt holding more jobs than were returned cannot measure" 2 run_it
check "and says the jobs were not all read" \
    "$(run_it | grep -c 'the jobs of run 7 attempt 1 could not be read: GitHub counted 150 row(s) and returned 1 different')" "1"

# A WINDOW WITH NO RUNS AT ALL is a lookup that went wrong: this repository runs
# something every day, and an empty month reads exactly like a clean one.
reset
check_exit "a window with no runs at all cannot measure" 2 run_it
check "and says why an empty month is not a pass" \
    "$(run_it | grep -c 'no run at all in the last 30 days')" "1"

check_exit "an argument it does not take is refused as used wrongly" 3 run_it --days 7

reset
repository_asked() {
    rm -f "$FIX/calls"
    env -u OVATION_REPO -u GITHUB_REPOSITORY FIX="$FIX" OVATION_GH="$WORK/gh" "$@" \
        python3 "$TARGET" >/dev/null 2>&1
    sed -nE 's|^api repos/([^/]+/[^/]+)/actions/runs[?].*|\1|p' "$FIX/calls" | sort -u
}
check "it asks about the repository OVATION_REPO names, before the workflow's own" \
    "$(repository_asked OVATION_REPO=named/first GITHUB_REPOSITORY=named/second)" "named/first"
check "with no OVATION_REPO it asks about the workflow's own repository" \
    "$(repository_asked GITHUB_REPOSITORY=named/second)" "named/second"
check "with neither it asks about Ovation's" "$(repository_asked)" "danwright32/ovation"
check "and it spells that name nowhere itself, since lib/github_repo.py holds it" \
    "$(grep -c 'danwright32/ovation' "$TARGET")" "0"

harness_end
