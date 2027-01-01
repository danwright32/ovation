#!/bin/bash
# Every scheduled workflow is still RUNNING, judged by its newest scheduled run, and
# GitHub starts every workflow, judged by its newest run for each event it names.
#
# ovation#387. A failing scheduled run is loud; a schedule that stopped is silent,
# and GitHub disables every schedule in a repository after 60 days of no activity
# without failing anything. A watcher whose silence also means "all is well"
# cannot be told from one that stopped (L13, L98). Judged on whether it RAN, never
# on whether it passed, or a watchdog could never clear its own correct alarm (L71).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "scheduled run tests" 50

TARGET="scripts/check-scheduled-runs.sh"
require_target "$TARGET"
harness_temp_dir WORK

WF="$WORK/workflows"; mkdir -p "$WF"
daily() { printf 'name: %s\non:\n  schedule:\n    - cron: %s\n' "$1" "'17 13 * * *'" > "$WF/$1.yml"; }
printf 'name: pushed\non:\n  push:\n    branches: [main]\n' > "$WF/pushed.yml"

# A STAND IN FOR gh, answering from files by workflow file name (L2). A missing
# file is an EMPTY answer with exit 0, which is what the real gh gives for a
# workflow with no runs; only a `fail-` marker makes it fail, as an outage does. `last-<f>`
# holds the newest scheduled run's time, `state-<f>` the workflow's state, and
# `created-<f>` when GitHub first saw the workflow, in the shape its API gives it.
cat > "$WORK/gh" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE/asked"
for a in "$@"; do case "$a" in *.yml|*.yaml) f="${a##*/}" ;; esac; done
case "$1" in
  run) case " $* " in *conclusion*)
         [ -e "$FAKE/fail-starts-$f" ] && { echo "HTTP 502" >&2; exit 1; }
         while [ $# -gt 0 ]; do [ "$1" = --event ] && e="$2"; [ "$1" = --branch ] && b="$2"; shift; done
         awk -F'\t' -v e="$e" -v b="${b:-}" '{ on = ($5 == "" ? "main" : $5) } $1 == e && (b == "" || b == on) { print $2 "\t" $3 "\t" $4 "\t" on; exit }' "$FAKE/starts-$f" 2>/dev/null; exit 0 ;;
       esac
       [ -e "$FAKE/fail-run-$f" ] && { echo "HTTP 502" >&2; exit 1; }
       cat "$FAKE/last-$f" 2>/dev/null; exit 0 ;;
  api)
    case " $* " in
      *created_at*) [ -e "$FAKE/fail-created-$f" ] && { echo "HTTP 401" >&2; exit 1; }
                    cat "$FAKE/created-$f" 2>/dev/null; exit 0 ;;
      *updated_at*) [ -e "$FAKE/fail-changed-$f" ] && { echo "HTTP 401" >&2; exit 1; }
                    cat "$FAKE/changed-$f" 2>/dev/null; exit 0 ;;
      *) [ -e "$FAKE/fail-state-$f" ] && { echo "HTTP 401" >&2; exit 1; }
         cat "$FAKE/state-$f" 2>/dev/null || echo active ;;
    esac ;;
esac
SH
chmod +x "$WORK/gh"
NOW=1790000000   # a fixed instant, so no case depends on the real clock (L130)
iso() { python3 -c 'import sys,datetime; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
run_check() { FAKE="$WORK" OVATION_GH="$WORK/gh" OVATION_NOW="$NOW" OVATION_WORKFLOW_DIR="$WF" \
    OVATION_REPO=danwright32/ovation bash "$TARGET" 2>&1; }
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }

# 1. EVERY DAILY SCHEDULE RAN IN THE LAST DAY: pass, and a push-only workflow is
#    not a schedule and is not asked about.
daily watcher; daily recorder
iso $((NOW - 3600)) > "$WORK/last-watcher.yml"; iso $((NOW - 20 * 3600)) > "$WORK/last-recorder.yml"
OUT="$(run_check)"; ST=$?
check "every daily schedule that ran within its day passes" "$ST" "0" "$OUT"
check "and it names how many schedules it judged" "$(says "$OUT" "2 scheduled workflow(s)")" "yes"

# 2. STOPPED: a daily schedule whose newest run is three days old.
iso $((NOW - 3 * 86400)) > "$WORK/last-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a daily schedule with no run for three days is reported as stopped" "$ST" "1" "$OUT"
check "and it names that workflow" "$(says "$OUT" "recorder.yml")" "yes"

# 3. DISABLED BY GITHUB, said by name, because its remedy is re-enabling it.
iso $((NOW - 3600)) > "$WORK/last-recorder.yml"
echo disabled_inactivity > "$WORK/state-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a schedule GitHub disabled is reported" "$ST" "1" "$OUT"
check "and it says GitHub disabled it" "$(says "$OUT" "disabled_inactivity")" "yes"
rm -f "$WORK/state-recorder.yml"

# THE SHAPE GITHUB'S WORKFLOW API RETURNS, measured 2026-10-08: milliseconds and
# an offset, not the Z form runs carry, so the parse is driven by the real one.
api_time() { python3 -c 'import sys,datetime; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone(datetime.timedelta(hours=-4))).strftime("%Y-%m-%dT%H:%M:%S.000-04:00"))' "$1"; }

# 4. NEVER RAN AT ALL is stopped too, never "nothing to judge" (L557), once it
#    has been there long enough that it should have run: here, added a month
#    ago, so it is the old schedule that is judged and not an unreadable date
#    (4c covers that path).
rm -f "$WORK/last-recorder.yml"
api_time $((NOW - 30 * 86400)) > "$WORK/created-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a schedule added a month ago with no run on record is reported" "$ST" "1" "$OUT"
check "and it is stopped for having been added long ago, not for an unreadable date" \
    "$(says "$OUT" "could not be read")" "no"

# 4b. A SCHEDULE TOO NEW TO HAVE RUN YET (ovation#661). On 2026-09-29 two new
#     daily workflows each turned CI liveness red for most of a day before their
#     first scheduled run, which is the alarm firing on a normal event. Until the
#     workflow is older than one period plus the grace for GitHub's lateness, no
#     run on record is NOT YET DUE, its own outcome. The window is read from the
#     script rather than written here, so moving the grace moves both sides of
#     these fixtures with it (L401).
GRACE_HOURS="$(sed -nE 's/^GRACE_SECONDS=\$\(\(([0-9]+) \* 3600\)\)$/\1/p' "$TARGET")"
check "the grace this reads from the script is a number of hours" \
    "$(grep -cE '^[0-9]+$' <<< "${GRACE_HOURS:-}")" "1"
WINDOW=$((86400 + ${GRACE_HOURS:-0} * 3600))
api_time $((NOW - WINDOW + 3600)) > "$WORK/created-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a schedule added inside its first window with no run yet does not fail the check" "$ST" "0" "$OUT"
check "and it is reported as not yet due, its own outcome" "$(says "$OUT" "NOT YET DUE")" "yes"
check "and not as stopped" "$(says "$OUT" "STOPPED")" "no"
check "and the summary does not claim every schedule ran" "$(says "$OUT" "not yet due")" "yes"

api_time $((NOW - WINDOW - 3600)) > "$WORK/created-recorder.yml"
OUT="$(run_check)"; ST=$?
check "the same schedule an hour past its first window with still no run is stopped" "$ST" "1" "$OUT"
check "and it says how long ago it was added" "$(says "$OUT" "added")" "yes"

# 4d. GH COULD NOT ANSWER is not "no run on record" (L215). A failed run list
#     read as empty made a schedule added in the last day and a half NOT YET
#     DUE, so an outage or an expired token passed as healthy; and a failed read
#     of when it was added read as an unreadable date. Both are CANNOT MEASURE.
api_time $((NOW - WINDOW + 3600)) > "$WORK/created-recorder.yml"
touch "$WORK/fail-run-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a run list gh could not answer cannot be measured" "$ST" "2" "$OUT"
check "and it is not reported as not yet due" "$(says "$OUT" "NOT YET DUE")" "no"
check "and it says gh could not answer" "$(says "$OUT" "could not answer")" "yes"
rm -f "$WORK/fail-run-recorder.yml"
touch "$WORK/fail-created-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a creation date gh could not answer for cannot be measured, not stopped" "$ST" "2" "$OUT"
check "and it says gh could not answer" "$(says "$OUT" "could not answer")" "yes"
rm -f "$WORK/fail-created-recorder.yml" "$WORK/created-recorder.yml"
# And whether GitHub disabled the schedule: a failed read is not "active", or a
# disabled schedule passes during an outage (L215).
iso $((NOW - 3600)) > "$WORK/last-recorder.yml"
touch "$WORK/fail-state-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a workflow state gh could not answer cannot be measured, not read as active" "$ST" "2" "$OUT"
check "and it says gh could not answer for its state" "$(says "$OUT" "could not answer")" "yes"
rm -f "$WORK/fail-state-recorder.yml" "$WORK/last-recorder.yml"

# 4c. WHEN IT WAS ADDED CANNOT BE READ: stopped, as before, and said so, because
#     an unreadable date is no evidence the schedule is new (L42, L11).
echo "not a date" > "$WORK/created-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a schedule with no run whose added date cannot be read is still stopped" "$ST" "1" "$OUT"
check "and it says the date could not be read" "$(says "$OUT" "could not be read")" "yes"
rm -f "$WORK/created-recorder.yml"
iso $((NOW - 3600)) > "$WORK/last-recorder.yml"

iso $((NOW - 9 * 86400)) > "$WORK/last-recorder.yml"
api_time $((NOW - 3600)) > "$WORK/changed-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a schedule switched back on an hour ago is not yet due, however long ago it last ran" \
    "$ST:$(says "$OUT" "NOT YET DUE     recorder.yml: switched on or changed 1 hours ago")" "0:yes" "$OUT"
api_time $((NOW - WINDOW - 3600)) > "$WORK/changed-recorder.yml"
OUT="$(run_check)"; ST=$?
check "and one that has not run a full window after that is stopped" "$ST:$(says "$OUT" "STOPPED         recorder.yml")" "1:yes" \
    "$OUT"
touch "$WORK/fail-changed-recorder.yml"
OUT="$(run_check)"; ST=$?
check "when GitHub does not say when it changed, an old last run is could not measure" \
    "$ST:$(says "$OUT" "gh could not answer for when it was last changed")" "2:yes" "$OUT"
rm -f "$WORK/fail-changed-recorder.yml" "$WORK/changed-recorder.yml"
iso $((NOW - 3600)) > "$WORK/last-recorder.yml"

# 5. A SCHEDULE THIS CANNOT READ is refused rather than guessed at.
printf 'name: odd\non:\n  schedule:\n    - cron: %s\n' "'0 */6 * * *'" > "$WF/odd.yml"
OUT="$(run_check)"; ST=$?
check "a cron this cannot turn into a period cannot be measured" "$ST" "2" "$OUT"
check "and it names the cron" "$(says "$OUT" "0 */6 * * *")" "yes"
rm -f "$WF/odd.yml"

printf 'name: asker\non:\n  pull_request:\n    types: [opened]\n  push:\n    branches: [main]\n' > "$WF/asker.yml"
printf 'pull_request\tstartup_failure\t2026-12-17T14:00:00Z\thttps://runs.test/1\npush\tsuccess\t2026-12-17T15:00:00Z\n' > "$WORK/starts-asker.yml"
OUT="$(run_check)"; ST=$?
check "a workflow whose newest run for an event was refused at the start is reported" "$ST" "1" "$OUT"
check "and it names the workflow, the event and the day" \
    "$(says "$OUT" "NOT STARTED     asker.yml: GitHub refused to start its newest pull_request run, on 2026-12-17.")" "yes"
check "and it gives the address of the run that says why" "$(says "$OUT" "https://runs.test/1")" "yes"
check "and the schedules that ran are not called stopped" "$(says "$OUT" "STOPPED")" "no"
check "and the summary counts it apart from a stopped schedule" \
    "$(says "$OUT" "REFUSED: GitHub refuses to start 1 workflow(s).")" "yes"

printf 'pull_request\tfailure\t2026-12-17T14:00:00Z\npush\tsuccess\t2026-12-17T15:00:00Z\n' > "$WORK/starts-asker.yml"
OUT="$(run_check)"; ST=$?
check "a run that started and failed is not this check's to report" "$ST" "0" "$OUT"

printf 'pull_request_target\tstartup_failure\t2026-12-17T14:00:00Z\npush\tsuccess\t2026-12-17T15:00:00Z\n' > "$WORK/starts-asker.yml"
OUT="$(run_check)"; ST=$?
check "a refused run for an event the file no longer names is history, not a fault" "$ST" "0" "$OUT"

touch "$WORK/fail-starts-asker.yml"
OUT="$(run_check)"; ST=$?
check "a run list gh could not answer is could not measure, never started" "$ST" "2" "$OUT"
check "and it says which workflow" "$(says "$OUT" "asker.yml: gh could not answer for its newest runs")" "yes"
rm -f "$WORK/fail-starts-asker.yml"

printf 'pull_request\tstartup_failure\t2026-12-17T14:00:00Z\n' > "$WORK/starts-asker.yml"
iso $((NOW - 3 * 86400)) > "$WORK/last-recorder.yml"
OUT="$(run_check)"; ST=$?
check "a refused start and a stopped schedule are both said" \
    "$(says "$OUT" "NOT STARTED")$(says "$OUT" "STOPPED")" "yesyes"
check "and the run is refused" "$ST" "1" "$OUT"
rm -f "$WF/asker.yml" "$WORK/starts-asker.yml"
iso $((NOW - 3600)) > "$WORK/last-recorder.yml"

printf 'name: asker\non:\n  pull_request:\n  push:\n' > "$WF/asker.yml"
printf 'push\tstartup_failure\t2026-12-17T16:00:00Z\thttps://runs.test/2\tside-branch\npush\tsuccess\t2026-12-17T15:00:00Z\thttps://runs.test/1\tmain\n' > "$WORK/starts-asker.yml"
OUT="$(run_check)"; ST=$?
check "a side branch's own broken copy of a workflow is not a fault of main's" "$ST:$(says "$OUT" "NOT STARTED")" "0:no" \
    "$OUT"
printf 'pull_request\tstartup_failure\t2026-12-17T16:00:00Z\thttps://runs.test/2\tside-branch\n' > "$WORK/starts-asker.yml"
OUT="$(run_check)"; ST=$?
check "a refused start of an event only other branches have names the branch" \
    "$ST:$(says "$OUT" "NOT STARTED     asker.yml: GitHub refused to start its newest pull_request run, of side-branch, on 2026-12-17.")" "1:yes" \
    "$OUT"
rm -f "$WF/asker.yml" "$WORK/starts-asker.yml"
printf "name: level\non:\n  schedule:\n  - cron: '17 13 * * *'\n  push:\n" > "$WF/level.yml"
iso $((NOW - 3600)) > "$WORK/last-level.yml"
: > "$WORK/asked"
OUT="$(run_check)"; ST=$?
check "a schedule whose times sit level with its name is read as one" "$ST:$(says "$OUT" "OK              level.yml")" "0:yes" \
    "$OUT"
check "and none of its words is asked about as an event" \
    "$(grep -oE -- '--workflow level.yml .*--event [^ ]+' "$WORK/asked" | sed 's/.*--event //' | sort -u | tr '\n' ' ')" "push schedule "
rm -f "$WF/level.yml" "$WORK/last-level.yml"

printf 'push\tstartup_failure\t2026-12-17T14:00:00Z\n' > "$WORK/starts-short.yaml"
for form in 'on: push' 'on: [pull_request, push]' '"on": [push]  # a note' $'on:\n  - push'; do
    printf 'name: short\n%s\njobs:\n  one:\n' "$form" > "$WF/short.yaml"
    check "a refused start is found where the file says ${form//$'\n'/ }" \
        "$(says "$(run_check)" "NOT STARTED     short.yaml")" "yes"
done
printf 'name: short\njobs:\n  one:\n' > "$WF/short.yaml"
OUT="$(run_check)"; ST=$?
check "a file whose events cannot be read is could not measure" \
    "$ST:$(says "$OUT" "short.yaml: the events that start it could not be read")" "2:yes" "$OUT"
rm -f "$WF/short.yaml" "$WORK/starts-short.yaml"

# 6. NO SCHEDULES AT ALL is CANNOT MEASURE, never a pass over nothing.
rm -f "$WF/watcher.yml" "$WF/recorder.yml"
OUT="$(run_check)"; ST=$?
check "a tree with no scheduled workflow cannot be measured" "$ST" "2" "$OUT"

harness_end
