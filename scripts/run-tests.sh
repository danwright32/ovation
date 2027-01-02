#!/usr/bin/env bash
# Ported-From: danwright32/downbeat scripts/run-tests.sh @ 563865a7e8a93c678e6eed38c86281c8d9a730d0
#
# Run Ovation's tests while genuinely excluding BOTH sibling apps.
#
# THE DECISION, MADE BY DAN ON 2026-09-05 (ovation#12, option A). Three macOS
# apps share this Mac and running two xcodebuild suites at once corrupts both
# runs, which teaches Dan to distrust a red suite. That is the exact failure
# Downbeat's own runner says its lock exists to prevent, and its header asserts
# the lock "is shared with Overture deliberately". That is NOT TRUE:
# xcodebuild-tests.lock appears nowhere in Overture's tree, so the two have never
# excluded each other. Filed as overture#3571.
#
# Ovation takes BOTH existing locks, by the mechanism each one uses, in a FIXED
# ORDER, and changes nothing in either sibling.
#
#   1. mkdir on /tmp/xcodebuild-tests.lock       Downbeat's, a DIRECTORY
#   2. flock on /tmp/overture-mac-tests.lock     Overture's, a FILE
#
# They cannot be merged into one path. flock opens with O_CREAT and cannot open
# an existing directory that way; mkdir on a path already holding a regular file
# returns EEXIST, which Downbeat's loop reads as "lock held" and then waits out
# its thirty minute timeout. So each is taken by its own means.
#
# THE ORDER IS FIXED AND THAT IS WHAT MAKES DEADLOCK IMPOSSIBLE. Every runner
# that takes both takes them in THIS order, so nothing can hold Overture's while
# waiting for Downbeat's. A future version taking them in the opposite order
# reintroduces the classic deadlock, which is why the order is asserted by the
# suite.
#
# WHY THAT SENTENCE CHANGED, 2026-09-14. It used to say deadlock was impossible
# because "neither sibling takes two locks", and that stopped being true the day
# it was written about: overture#3571 made Overture's runner take Downbeat's
# directory lock as well as its own, because the two had never actually excluded
# each other despite Downbeat's own comment saying they did. So the safety no
# longer rests on Ovation being the only runner holding two. It rests on the
# ORDER, and on every runner that takes both agreeing about it, which is now
# Ovation and Overture. Downbeat takes only the directory lock and so cannot
# deadlock either way.
#
# WHY NOT CONVERT OVERTURE TO ONE MECHANISM (option B, declined): flock is
# released by the kernel when its holder dies and a mkdir lock is NOT, which is
# why Downbeat carries claim-stale-lock.sh and a 1800 second timeout. Converting
# Overture without bringing that across would trade a crash safe lock for one
# that parks a stuck lock for half an hour (L409).
#
# WAITERS ON THE DIRECTORY LOCK ARE SERVED IN ARRIVAL ORDER (downbeat#524),
# through a queue beside it, "<lock>.queue", that all three apps read. Before it,
# whoever looked first after a release won, and on 2026-09-24 a Downbeat push
# failed on its deadline behind newer runs having run nothing. mkdir is still the
# only exclusion; the queue only orders who may try. The protocol is written in
# lib/lock-queue.sh, and where this joins and leaves it is beside the wait below.
#
# Because the directory lock does not self clear, THE TRAP IS THE WHOLE OF
# OVATION'S CRASH SAFETY on that half, and it runs on every exit path rather than
# only the tidy one (L515, L514).
#
# THE LOCKS ARE SCOPED TO THE WORK THAT ACTUALLY NEEDS THEM, and that was learned
# on the first real use rather than reasoned out. Minutes after this shipped, a
# push ran the hook, which ran this runner, which took Downbeat's lock and then
# waited on Overture's, which a real Overture suite had held for four minutes.
# The lock was working exactly as intended. What was wrong is that it made the
# SHELL suites wait too, and they run no xcodebuild and share nothing with either
# sibling. A gate that queues its cheap checks behind another app's build is a
# gate people learn to skip (L378, L299).
#
# So: the unlocked work runs FIRST and fails fast, and the locks are taken only
# around the work that needs them.
#
# AND THAT IS NOW THE HOSTED SUITE, MEASURED RATHER THAN INHERITED, AND A
# NARROWED RUN'S BUILD OF THE APP (ovation#271, ovation#1240). ovation#12 decided HOW to share the siblings' locks, never
# whether every xcodebuild run needed them. On 2026-09-13, 516 Ovation runs were
# measured, 406 of them beside real Overture and Downbeat suites, and:
#
#   - Ovation's own suites never failed because a sibling was running. Two of its
#     tests failed under load from anything, which is those tests (ovation#272).
#   - An Overture test that counts rows while key focus can move failed 21 times,
#     every one while Ovation's HOSTED suite was testing and ordering its own
#     windows front, and never with nothing beside it (overture#3876).
#   - No sibling failure ever coincided with the PURE suite, which opens no
#     windows, and two Ovation pure suites run at once passed 40 of 40.
#
# So the pure suite runs without waiting for either sibling, and both locks are
# taken, in the same fixed order, around the hosted suite and the app build of a
# narrowed run (ovation#1240). The lock does not
# make that Overture test safe from focus changes in general (anything taking
# focus trips it, which is overture#3876's to fix); it stops Ovation being one.
#
# HOW TO RUN IT, AND HOW TO RUN ONE SUITE (ovation#321):
#
#     scripts/run-tests.sh
#         Everything: the shell suites, likeliest to break first, then the pure
#         Swift suite, then the hosted suite under both sibling locks. The pure
#         suite runs before the shell suites when a Swift file differs from main.
#
#     scripts/run-tests.sh --only OvationTests/<Suite>[/<testFunction>]
#     scripts/run-tests.sh --only OvationHostedTests/<Suite>[/<testFunction>]
#         One Swift suite, or one test in it, through everything below that
#         protects a run: the project is made current, the live data and
#         preference domain brackets are held, the hosted half takes both sibling
#         locks, and a filter that matched NOTHING is refused rather than reported
#         as a pass. The shell suites are skipped, and so is the half of the Swift
#         suite the filter is not in, and each skip is said out loud. A run
#         narrowed to OvationTests also builds the app first when a file the pure
#         target leaves out, OvationApp.swift above all, differs from main
#         (ovation#515, beside the project check below), and holds both sibling
#         locks for that build and the suite after it (ovation#1240).
#
#     OVATION_TEST_LOCK_PRIORITY=merge scripts/run-tests.sh
#         The same run, queued as a merge verification (ovation#598): ahead of
#         routine runs waiting for Downbeat's lock, still behind whoever holds it.
#         NOTHING SETS IT AUTOMATICALLY, because nothing local runs before a merge
#         here: a pull request is merged with `gh pr merge` once CI is green, and
#         CI runs on GitHub's machines, outside this Mac's lock. So it is a manual
#         lever, for the run that re-verifies a branch after rebasing it onto main
#         just before merging it, and it reaches the push gate the same way
#         (`OVATION_TEST_LOCK_PRIORITY=merge git push`). Only `merge` means
#         anything; any other value is refused before anything runs.
#
# WHY THE NARROWED RUN EXISTS AT ALL. Without it a test first cycle called
# xcodebuild by hand, which is outside the lock protocol the three apps on this
# Mac share and outside the project checks: on 2026-09-14 a hand written wait loop
# nearly reported a false failure, because the regeneration a new test file needs
# refuses WITHOUT waiting while a build holds the lock, and the loop kept only the
# last line of that refusal (ovation#321). A red and a green run happen many times
# in a feature, so the cheap path is the one that has to be the safe one (L378).
set -uo pipefail
# ovation#399: every library is checked by require_lib, which refuses by name,
# rather than carrying on without it. See scripts/lib/require.sh.
. "$(dirname "${BASH_SOURCE[0]}")/lib/require.sh" || exit 70

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DIR_LOCK="${OVATION_DIR_LOCK:-/tmp/xcodebuild-tests.lock}"
FILE_LOCK="${OVATION_FILE_LOCK:-/tmp/overture-mac-tests.lock}"
TIMEOUT="${OVATION_LOCK_TIMEOUT:-1800}"
# The poll interval is a seam from the day it is written, not a retrofit. A hard
# coded delay makes every test that crosses this loop wait for real, and this
# loop is crossed by every case that stages a held lock (L524, L290). The default
# is what a person waiting on a sibling's build should pay; a test sets it low
# and exercises the same code instantly.
POLL="${OVATION_LOCK_POLL_INTERVAL:-1}"
FLOCK_BIN="${OVATION_FLOCK_BIN:-/opt/homebrew/bin/flock}"
XCODE_PROJECT="${OVATION_XCODE_PROJECT:-${REPO_ROOT}/Ovation.xcodeproj}"
XCODEGEN="${OVATION_XCODEGEN:-$(command -v xcodegen || echo /opt/homebrew/bin/xcodegen)}"
TEST_COMMAND="${OVATION_TEST_COMMAND:-}"
HOSTED_TEST_COMMAND="${OVATION_HOSTED_TEST_COMMAND:-}"
UNLOCKED_COMMAND="${OVATION_UNLOCKED_COMMAND:-}"
SKIP_XCODE_PHASE="${OVATION_SKIP_XCODE_PHASE:-}"
# What lists this Mac's preference domains (ovation#263). A seam, because the
# real list is the whole Mac's and another checkout's run can add to it, so the
# runner's own suite must judge a list it controls (L375).
DOMAINS_COMMAND="${OVATION_DEFAULTS_DOMAINS_COMMAND:-defaults domains}"
DOMAINS_BRACKETED=""
# What answers whether the project lists every Swift file on disk, and what makes
# it list them again. Seams for the same reason every other command here is one:
# a narrowed run over a stale project has to be measured without a real xcodegen
# and without a real project to rewrite (L2, L291). The defaults are the scripts
# the push gate runs, so nothing here has a second opinion about "current" (L70).
PROJECT_CURRENT_COMMAND="${OVATION_PROJECT_CURRENT_COMMAND:-}"
REGENERATE_COMMAND="${OVATION_REGENERATE_COMMAND:-}"
# What a narrowed pure run asks about the app only files, and what builds the app
# when one changed (ovation#515). Seams for the reason every command here is one:
# on a branch that edits OvationApp.swift, the runner's own suite would otherwise
# start a real app build from every narrowed case (L2, L291). The defaults are
# this checkout, main as the push gate sees it, and the one place the app build
# is written, scripts/lib/build-one-configuration.sh.
APP_CHANGES_ROOT="${OVATION_APP_CHANGES_ROOT:-${REPO_ROOT}}"
APP_CHANGES_BASE="${OVATION_APP_CHANGES_BASE:-origin/main}"
APP_BUILD_COMMAND="${OVATION_APP_BUILD_COMMAND:-}"
unset OVATION_APP_CHANGES_ROOT OVATION_APP_CHANGES_BASE
# The tree whose project.yml and sources say how many tests a whole pure run must
# execute (ovation#579). A seam so the runner's own suite can judge a tree whose
# declarations it chose; the default is this checkout.
PURE_TESTS_ROOT="${OVATION_PURE_TESTS_ROOT:-${REPO_ROOT}}"

# ---------------------------------------------------------------------------
# THE ARGUMENTS, READ BEFORE ANYTHING RUNS (ovation#321).
#
# No argument is exactly what it always was. `--only <Target>/<Suite>` narrows the
# run to one Swift suite, or to one test in it.
#
# EVERYTHING ELSE IS REFUSED, BY NAME, WITH THE FORMS THAT ARE ACCEPTED. A runner
# that ignored an argument it did not understand would run the whole suite while
# the person watching believed it was running one file, and the only symptom would
# be how long it took (L98, L320). The refusal happens before the shell suites,
# before any lock and before anything is built, so a mistyped invocation costs
# nothing.
# ---------------------------------------------------------------------------
ONLY_TESTING=""
ONLY_TARGET=""
# A suite name, and optionally one test in it. Swift Testing writes a function
# with parentheses and XCTest without, so both are accepted; a target other than
# the two this repository has is not, because -only-testing with an unknown target
# is precisely the filter that matches nothing (L98).
ONLY_PATTERN='^(OvationTests|OvationHostedTests)/[A-Za-z_][A-Za-z0-9_]*(/[A-Za-z_][A-Za-z0-9_]*(\(\))?)?$'

only_usage() {
  echo "Usage: scripts/run-tests.sh" >&2
  echo "       scripts/run-tests.sh --only OvationTests/<Suite>[/<testFunction>]" >&2
  echo "       scripts/run-tests.sh --only OvationHostedTests/<Suite>[/<testFunction>]" >&2
  echo "       With no argument every suite runs. With --only, one Swift suite runs," >&2
  echo "       under the same project checks and sibling locks as the whole run, and" >&2
  echo "       the rest is skipped and said out loud." >&2
}
refuse_usage() {
  echo "Error: $1" >&2
  only_usage
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --only)
      [ -z "${ONLY_TESTING}" ] || refuse_usage "--only was given twice, and a narrowed run runs one thing."
      [ "$#" -ge 2 ] || refuse_usage "--only needs a suite to run."
      [[ "${2:-}" =~ ${ONLY_PATTERN} ]] \
        || refuse_usage "'${2:-}' is not a suite in OvationTests or OvationHostedTests."
      ONLY_TESTING="$2"
      shift 2
      ;;
    *)
      refuse_usage "unknown argument '$1'."
      ;;
  esac
done

if [ -n "${ONLY_TESTING}" ]; then
  ONLY_TARGET="${ONLY_TESTING%%/*}"
  # THE COMMANDS CAN SEE THE FILTER. The injected seams are what the runner's own
  # suite measures, and a filter that reached xcodebuild but not the seam could
  # not be asserted on at all (L52). It is EXPORTED, so it also reaches a real
  # xcodebuild's environment, and it is the one place the value lives.
  export OVATION_ONLY_TESTING="${ONLY_TESTING}"
  if [ -n "${SKIP_XCODE_PHASE}" ]; then
    echo "Error: --only runs a Swift suite and OVATION_SKIP_XCODE_PHASE skips the Swift" >&2
    echo "       suites, so this run would test nothing at all. Refusing rather than" >&2
    echo "       printing a pass over a run that did nothing." >&2
    exit 2
  fi
else
  # A FULL RUN NARROWS NOTHING, whatever the shell that started it holds. The
  # variable is exported to every child, so a value left over from a narrowed run
  # in the same shell would otherwise reach the commands below and quietly run a
  # fraction of the suite (L169, L439).
  unset OVATION_ONLY_TESTING
fi

# THE QUEUE CLASS, READ BEFORE ANYTHING RUNS (ovation#598, from Overture #4244).
# `merge` joins Downbeat's lock queue as a priority waiter; empty is a routine run.
# Anything else is refused here rather than at the join, because a misspelt marker
# would otherwise wait as a routine run while its caller believed it had asked for
# priority, and the shell suites would already have run by then (L320).
#
# UNSET ONCE READ. The class belongs to this run's own ticket. Every suite this run
# starts inherits its environment, and a suite that runs a runner of its own against
# a throwaway lock would join that queue as a merge verification too (L169, L439).
LOCK_QUEUE_CLASS_WANTED=""
case "${OVATION_TEST_LOCK_PRIORITY:-}" in
  "") ;;
  merge) LOCK_QUEUE_CLASS_WANTED="priority" ;;
  *)
    echo "Error: OVATION_TEST_LOCK_PRIORITY is '${OVATION_TEST_LOCK_PRIORITY}', and only 'merge' means anything." >&2
    echo "       Refusing rather than guessing which queue this run belongs in. Nothing ran." >&2
    exit 2
    ;;
esac
unset OVATION_TEST_LOCK_PRIORITY

# STATUS IS THE RUN'S VERDICT AND IT EXISTS FROM THE TOP. The locked phase used to
# be the only thing that set it, so the skip path above reached the exit with it
# unbound and, under `set -u`, the runner died with a shell error where a verdict
# should have been.
STATUS=0

# THIS REPOSITORY'S OWN HOOKS ARE PUT BACK IN THE RELATIVE FORM BEFORE ANYTHING
# RUNS. Claude Code writes core.hooksPath as an absolute path into the main
# checkout whenever it makes an agent worktree (claude-config#5608), and the push
# gate refuses that form. The check's own --repair takes exactly the form the gate refuses and
# nothing else, so a run leaves the machine as the installer would. Its words are
# shown unless it found nothing to do. It does NOT decide this run's verdict: the
# suites are what a run measures, and a repair that could not land is refused by
# the push gate, which runs the same check plainly. A seam, because the runner's
# own suite starts hundreds of inner runs in this checkout and none of them may
# write its shared config (L375). A tree without the check, which is how other
# suites stage this runner, has nothing to repair with, and the push gate refuses
# a tree missing a check it names.
HOOKS_PATH_CHECK="${OVATION_HOOKS_PATH_CHECK:-${REPO_ROOT}/scripts/check-hooks-path.sh}"
if [ -x "${HOOKS_PATH_CHECK}" ]; then
  HOOKS_PATH_SAID="$(cd "${REPO_ROOT}" && "${HOOKS_PATH_CHECK}" --repair 2>&1)"
  case "${HOOKS_PATH_SAID}" in
    OK:*) ;;
    *) printf '==> Hooks path: %s\n' "${HOOKS_PATH_SAID}" ;;
  esac
fi

# Same reason: the bracket is opened inside the locked phase, so the compare at
# the end has to be able to see that it never was, and, when it was TRIED and
# could not be opened, why (ovation#581).
LIVE_DATA_FINGERPRINT=""
LIVE_DATA_UNMEASURED=""

DIR_LOCK_HELD=""
FLOCK_FD=""
# The pid this run registered as reading the project under, while it is
# registered (ovation#299). Empty otherwise, so the trap removes nothing it did
# not write.
PROJECT_READER_PID=""

# The `ovation.tests.` preference domains on this Mac, one per line, sorted
# (ovation#263). `defaults domains` prints one comma separated line, so it is
# split and trimmed here. It FAILS rather than answering with nothing when the
# list cannot be read: an empty list and an unreadable one are different facts,
# and only the first is clean (L98, L215).
test_domains() {
  local listed
  listed="$(bash -c "${DOMAINS_COMMAND}" 2>/dev/null)" || return 1
  [ -n "${listed}" ] || return 1
  printf '%s\n' "${listed}" | tr ',' '\n' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | grep '^ovation\.tests\.' | sort -u
  return 0
}

count_lines() { printf '%s' "$1" | grep -c . || true; }

# ---------------------------------------------------------------------------
# A HOSTED SUITE RUN WITH THE DISPLAY OFF IS UNMEASURED (ovation#972).
#
# A window opened while the display is off never finishes its animation, so the
# hosted suite hangs or fails there for a reason that is not in the code. The
# measurement, and how the display is read, are in lib/display-state.sh.
#
# THE DISPLAY IS READ TWICE: before the wait for the sibling locks, so a display
# that cannot be brought on costs no wait and no hosted run, and again when the
# suite ends, because in the hang this was written against the display went off
# half an hour into the run.
#
# A DISPLAY FOUND OFF BEFORE THE SUITE IS WOKEN FOR THE RUN, and held on until
# the suite has been read, because pushes are made overnight while the display
# sleeps and a refusal there would stop every one of them. Only a display that
# stayed off after the wake, or one that went off during the run although it was
# held, makes the run UNMEASURED: exit 8, its own code, never a pass and never
# the suite's own failure. What the suite did to this Mac is still judged, so a
# deleted live store or a write to live data stays a refusal. The rest of the
# run is not stopped for it: the shell and pure suites open no windows, and
# what they found stands.
#
# NOTHING IS READ, WOKEN OR HELD FOR A RUN WHOSE HOSTED COMMAND WAS INJECTED AND
# THAT NAMES NO LOG. Such a run opens no window, and the runner's own suite
# stages many of them: reading this Mac's real display there would fail that
# suite whenever Dan's screen was asleep, and waking it would light his screen
# once a case. OVATION_DISPLAY_LOG_COMMAND names a stand-in log, and
# OVATION_DISPLAY_WAKE_COMMAND and OVATION_DISPLAY_HOLD_COMMAND stand-ins for
# the two caffeinate commands. A run that names a log and no wake or hold has
# neither. A staged run that leaves the hosted command as it is gets the real
# commands below, so a suite that stages one puts stand-ins for pmset and
# caffeinate on its path.
# ---------------------------------------------------------------------------
DISPLAY_LOG_COMMAND="${OVATION_DISPLAY_LOG_COMMAND:-}"
DISPLAY_WAKE_COMMAND="${OVATION_DISPLAY_WAKE_COMMAND:-}"
DISPLAY_HOLD_COMMAND="${OVATION_DISPLAY_HOLD_COMMAND:-}"
# Slept between two readings of the power log after the wake.
DISPLAY_WAKE_POLL_SECONDS="${OVATION_DISPLAY_WAKE_POLL_SECONDS:-2}"
if [ -z "${DISPLAY_LOG_COMMAND}" ] && [ -z "${HOSTED_TEST_COMMAND}" ]; then
  DISPLAY_LOG_COMMAND="pmset -g log"
  # `-u` declares user activity, which turns the display on. `-d -w` holds it on
  # until the process named after it ends, and the runner's own id is added
  # where the hold is started.
  [ -n "${DISPLAY_WAKE_COMMAND}" ] || DISPLAY_WAKE_COMMAND="caffeinate -u -t 3"
  [ -n "${DISPLAY_HOLD_COMMAND}" ] || DISPLAY_HOLD_COMMAND="caffeinate -d -w"
fi
# Empty while every reading said on or could not tell; `before` or `after` once
# one said off and nothing brought it back.
DISPLAY_OFF=""
DISPLAY_OFF_SINCE=""
DISPLAY_WAKE_TRIED=""
DISPLAY_HELD=""
DISPLAY_HOLD_PID=""

# ---------------------------------------------------------------------------
# A LOCKED SCREEN LEAVES THE CLICK TESTS UNMEASURED (ovation#922).
#
# A locked screen takes no real click, so the screen lock is read before the
# hosted suite, and while it is locked the suites that send real clicks are left
# out, named, and end the run with exit 9: never a pass for them and never a
# failure. Why, what is read and how those suites are found are in
# lib/screen-lock.sh.
#
# NOTHING IS READ FOR A RUN WHOSE HOSTED COMMAND WAS INJECTED AND THAT NAMES NO
# READING, for the reason given for the display above. OVATION_SCREEN_LOCK_COMMAND
# names a stand-in reading and OVATION_HOSTED_TESTS_ROOT a stand-in tree, and an
# injected hosted command sees what was left out in OVATION_HOSTED_SKIP_TESTING.
# ---------------------------------------------------------------------------
SCREEN_LOCK_COMMAND="${OVATION_SCREEN_LOCK_COMMAND:-}"
if [ -z "${SCREEN_LOCK_COMMAND}" ] && [ -z "${HOSTED_TEST_COMMAND}" ]; then
  SCREEN_LOCK_COMMAND="ioreg -n Root -d1"
fi
HOSTED_TESTS_ROOT="${OVATION_HOSTED_TESTS_ROOT:-${REPO_ROOT}}"
HOSTED_SKIP_ARGS=""
CLICKS_UNMEASURED=""

# A STORE DELETED WHILE STILL OPEN FAILS THE RUN (ovation#632). SQLite prints
# "vnode unlinked while in use" when a test removes a store that a container
# still holds, and every case still passes, so the line scrolled by on every run
# for weeks in two suites, for two different reasons. The first of those kept a
# container alive for the rest of the process, which is what the migration crash
# needed. Read from standard input; names each store once.
VNODE_MARKER="vnode unlinked while in use"
refuse_deleted_live_store() {
  echo "Error: a test deleted a store that was still open, which SQLite reports as" >&2
  echo "       '${VNODE_MARKER}'. Every case can pass while this happens, so the run" >&2
  echo "       is refused. Release the container before removing its directory:" >&2
  grep -F "${VNODE_MARKER}" | sed 's/.*while in use: //' | sort -u | sed 's/^/           /' >&2
}

# A VALUE THAT IS NOT A NUMBER HANDED TO COREGRAPHICS, in either suite (ovation#647). CoreGraphics
# logs one line, substitutes a value of its own and carries on, so every case
# passes while something was drawn from an undefined size or position. It appeared
# in five of the twenty six CI runs read on 2026-10-08 and nothing read it, so it
# is judged rather than scrolled past (L98), like the store above.
#
# WHICH TEST, READ FROM THE OUTPUT'S ORDER. The hosted run prints everything when
# it ends, but in the order it happened, and the line sits after the start of the
# test that was running (measured against the CI clock: the warning's own time
# stamp fell inside that test's span).
NAN_MARKER="passed an invalid numeric value (NaN"
nan_warning_tests() {
  awk -v marker="${NAN_MARKER}" '
    index($0, marker) { print (last == "" ? "(no test had started)" : last); next }
    match($0, /Test "[^"]*" started\.$/) { last = substr($0, RSTART + 6, RLENGTH - 16); next }
    match($0, /Test [A-Za-z_][A-Za-z0-9_]*\([^)]*\) started\.$/) { last = substr($0, RSTART + 5, RLENGTH - 14) }
  '
}
judge_nan_warnings() {
  local tests
  tests="$(nan_warning_tests)"
  [ -n "${tests}" ] || return 0
  echo "Error: a test handed CoreGraphics a value that is not a number (its own" >&2
  echo "       NaN warning). Every case can pass while this happens, so the run is" >&2
  echo "       refused. The stack CoreGraphics printed is in the output above. It" >&2
  echo "       happened during:" >&2
  sort -u <<<"${tests}" | sed 's/^/           /' >&2
  return 1
}

# Released on EVERY exit path, not only the tidy one. A directory lock left
# planted blocks the next run of a DIFFERENT app, which is the failure this
# whole thing exists to prevent.
release_locks() {
  # The lock is only ever taken on descriptor 9, so it is closed by that number
  # rather than through eval, which the Slack drafts gate cannot follow
  # (claude-config#5056). A bare close, with no redirection that exec would make
  # permanent (ovation#281).
  [ -n "${FLOCK_FD}" ] && exec 9>&- || true
  [ -n "${DIR_LOCK_HELD}" ] && rm -rf "${DIR_LOCK}" 2>/dev/null || true
  DIR_LOCK_HELD=""
  FLOCK_FD=""
  # AND A PLACE IN THE QUEUE FOR THAT LOCK (downbeat#524). A ticket left standing
  # by a run that gave up or was stopped would hold every later waiter back until
  # somebody judged this pid dead. Set only once lib/lock-queue.sh is loaded, so
  # an exit before then has nothing to leave.
  if [ -n "${LOCK_QUEUE_TICKET:-}" ]; then
    lock_queue_leave
  fi
}
stop_reading_the_project() {
  [ -n "${PROJECT_READER_PID}" ] || return 0
  xcode_project_read_end "${XCODE_PROJECT}" "${PROJECT_READER_PID}"
  PROJECT_READER_PID=""
}
# AND A RUN TOLD TO STOP, STOPS (ovation#274). This was one trap for EXIT, INT
# and TERM, and a trap on INT or TERM that only cleans up RETURNS to the script:
# a runner told to stop let go of its locks and carried on, back to waiting for
# them or on into xcodebuild, and reported whatever that reached as its verdict.
# Seen 2026-09-13: two push gate runs stopped with an ordinary signal were still
# alive and still waiting seconds later. Stopping one for real then needed
# `kill -9`, which skips every trap, and the directory lock is the half that does
# not clear when its holder dies (L473).
#
# WHAT A SIGNAL CANNOT DO, said so it is not expected: bash runs the trap when
# the command in front of it returns, so a signal sent to this pid alone while
# xcodebuild is running takes effect when that build finishes. Ctrl+C reaches
# the whole foreground group, the build included, and is the prompt way to stop.
# And an INT sent to this pid ALONE can be absorbed outright by bash 5: when a
# foreground command exits normally after the shell got INT, bash takes that
# command as having handled it and does not run this trap. Ctrl+C, and `kill`
# (TERM) to this pid, both stop the run.
#
# THE HOLD ON THE DISPLAY ENDS WITH THE RUN, NEVER WITH A LOCK (ovation#972).
# release_locks is also called in the middle of the wait, each time this run
# takes Downbeat's lock and finds Overture's busy, and a hold let go there left
# the rest of the wait and the whole hosted suite unheld. So the hold is let go
# only here, on the way out, and by lib/display-state.sh once the suite has been
# read. DISPLAY_HOLD_PID is set only once that library has started one.
run_scope() {
  local part said=""
  for part in "${ONLY_TESTING}" "${SHELL_SUITE_PART:+part ${SHELL_SUITE_PART} of the shell suites}" \
    "$([ "${SHELL_SUITES_MODE:-}" != "macos-only" ] || echo "everything but the script suites Linux runs")" \
    "${SKIP_XCODE_PHASE:+the script suites alone}"; do
    [ -z "${part}" ] || said="${said:+${said}, }${part}"
  done
  printf '%s' "${said}"
}
release_on_the_way_out() {
  release_locks
  stop_reading_the_project
  if [ -n "${DISPLAY_HOLD_PID:-}" ]; then
    display_release
  fi
  run_record "${REPO_ROOT}" "${1:-}" "${TEST_COMMAND}${HOSTED_TEST_COMMAND}${UNLOCKED_COMMAND}${SUITE_DIR+${SUITE_DIR#"${REPO_ROOT}/scripts"}}" \
    "$(run_scope)" \
    "${suites_passed:-}" "${suites_ran:-}" "${PURE_RAN:-}" "$(run_record_counted <<< "${HOSTED_OUTPUT:-}")" \
    "${RUN_BEGAN_ON:-}"
}
for record_needs in repo-git pushed-commits durable-record run-record; do
  require_lib "${REPO_ROOT}/scripts/lib/${record_needs}.sh"
  . "${REPO_ROOT}/scripts/lib/${record_needs}.sh"
done
RUN_BEGAN_ON="$(run_record_commit "${REPO_ROOT}" || true)"
# shellcheck source=lib/stop-cleanly.sh
require_lib "${REPO_ROOT}/scripts/lib/stop-cleanly.sh"
. "${REPO_ROOT}/scripts/lib/stop-cleanly.sh"
stop_cleanly_with release_on_the_way_out

# shellcheck source=lib/clock.sh
require_lib "${REPO_ROOT}/scripts/lib/clock.sh"
. "${REPO_ROOT}/scripts/lib/clock.sh"

# Ovation does not own flock, it inherits the dependency from Overture, so this
# is the one that will be absent on a fresh machine. Say so BY NAME with the
# remedy rather than failing obscurely: a refusal whose message does not say what
# to do leaves the reader facing the same command with no way to learn why (L148).
# ---------------------------------------------------------------------------
# PHASE ONE, unlocked. Nothing here touches xcodebuild or any shared state, so
# it must not wait behind a sibling's build.
# ---------------------------------------------------------------------------
# EVERY SUITE IS ASKED, AND EACH ANSWER IS KEPT (ovation#139).
#
# This loop was `"$s" || exit $?`, so the FIRST suite that did not exit 0 ended
# the whole run. Two of them correctly answer CANNOT MEASURE (exit 2) when there
# is no compiled product, which is the normal state of a fresh checkout or
# worktree, and they sort early in the glob. Measured on 2026-09-08 in a fresh
# worktree: every shell suite passed when invoked on its own, and this reported
# four of the thirty three.
#
# THREE VERDICTS, AND THE LOCKED PHASE TREATS TWO OF THEM DIFFERENTLY:
#
#   pass            nothing to say.
#   fail            something is actually broken, so nothing after it is worth
#                   the sibling locks. The run stops here, as it always did, and
#                   keeps the suite's own status.
#   cannot measure  the suite proved nothing either way, which is a reason to
#                   refuse the run at the END and no reason at all to stop
#                   asking the other suites or to skip xcodebuild. The verdict is
#                   carried to the exit and the run continues.
#
# A stop and a real failure both used to come out as "non-zero" with the reader
# left to work out which by looking at where it stopped (L11). The summary below
# is what tells them apart, so it prints on every path including the green one.
#
# THE COUNT IS JUDGED, NOT ONLY THE VERDICTS (L288). `[ -x "$s" ] || continue`
# drops a suite that lost its executable bit in silence, and a glob that matches
# fewer files reads as a full green run. The floor is a committed number because
# refusing only an empty run would catch the total loss and miss every partial
# one. (The pure suite's count stopped being a committed number in ovation#579,
# because a test declares itself in its source; nothing here counts a suite that
# lost its executable bit except this floor.)
SUITE_DIR="${OVATION_SHELL_SUITE_DIR:-${REPO_ROOT}/scripts}"
SUITE_FLOOR="${OVATION_SHELL_SUITE_FLOOR:-}"
SHELL_UNMEASURED=""

SHELL_SUITES_MODE="${OVATION_SHELL_SUITES:-}"
SHELL_SUITE_MARKER='# ovation-runs-on: macos'
case "${SHELL_SUITES_MODE}" in
  ""|macos-only|must-measure) ;;
  *)
    echo "Error: OVATION_SHELL_SUITES is '${SHELL_SUITES_MODE}', which is not a mode this runner has." >&2
    echo "       It takes macos-only or must-measure, or nothing for every suite." >&2
    exit 64
    ;;
esac
suite_needs_a_mac() { grep -qxF -- "${SHELL_SUITE_MARKER}" "$1" 2>/dev/null; }
SHELL_SUITE_PART="${OVATION_SHELL_SUITE_PART:-}"
SHELL_SUITE_PARTS_FILE="${OVATION_SHELL_SUITE_PARTS:-}"
# shellcheck source=lib/durable-record.sh
require_lib "${REPO_ROOT}/scripts/lib/durable-record.sh"
. "${REPO_ROOT}/scripts/lib/durable-record.sh"
SUITES_SUBJECT="real"
[ -z "${OVATION_SHELL_SUITE_DIR:-}" ] || SUITES_SUBJECT="staged"
SHELL_SUITE_RECORD="$(durable_record_path "${SUITES_SUBJECT}" OVATION_SHELL_SUITE_RECORD_STAGED \
    "${OVATION_SHELL_SUITE_RECORD:-}" /dev/null)" || exit 7
unset OVATION_SHELL_SUITE_PART OVATION_SHELL_SUITE_PARTS OVATION_SHELL_SUITE_RECORD OVATION_SHELL_SUITE_RECORD_STAGED
PART_SUITES=""
if [ -n "${SHELL_SUITE_PART}" ]; then
  if [ "${SHELL_SUITES_MODE}" != "must-measure" ]; then
    echo "Error: OVATION_SHELL_SUITE_PART is '${SHELL_SUITE_PART}', and only OVATION_SHELL_SUITES=must-measure runs one part." >&2
    exit 64
  fi
  SHELL_SUITE_PARTS_FILE="${SHELL_SUITE_PARTS_FILE:-${REPO_ROOT}/scripts/shell-suite-parts.tsv}"
  PART_SUITES="$(awk -F'\t' -v part="${SHELL_SUITE_PART}" '$2 == part && $1 ~ /^test-/ { print $1 }' "${SHELL_SUITE_PARTS_FILE}")"
  if [ -z "${PART_SUITES}" ]; then
    echo "Error: ${SHELL_SUITE_PARTS_FILE} gives part '${SHELL_SUITE_PART}' no suite, so this run would measure nothing." >&2
    exit 7
  fi
fi
suite_is_in_this_part() { [ -z "${SHELL_SUITE_PART}" ] || grep -qxF -- "$(basename "$1")" <<< "${PART_SUITES}"; }

on_github() { [ "${GITHUB_ACTIONS:-}" = "true" ]; }

FIRST_FAILURE=0
FAILURES=""
note_failure() {
  [ "${FIRST_FAILURE}" -ne 0 ] || FIRST_FAILURE="$2"
  FAILURES="${FAILURES:+${FAILURES}, then }$1 (exit $2)"
}

NO_COMMON_COMMIT=3
changed_since_main() {
  local base changed untracked
  base="$(git -C "${APP_CHANGES_ROOT}" merge-base HEAD "${APP_CHANGES_BASE}" 2>/dev/null)" || return "${NO_COMMON_COMMIT}"
  changed="$(git -C "${APP_CHANGES_ROOT}" -c core.quotePath=false diff --name-only --no-renames "${base}" -- "$@" 2>/dev/null)" || return 1
  untracked="$(git -C "${APP_CHANGES_ROOT}" -c core.quotePath=false ls-files --others --exclude-standard -- "$@" 2>/dev/null)" || return 1
  printf '%s\n%s\n' "${changed}" "${untracked}" | sed '/^$/d' | sort -u
}

CHANGED_FILES=""
CHANGES_UNKNOWN=""
PURE_FIRST=""
SUITES_IN_ORDER=()
order_the_suites() {
  local path grouped="" by_name=()
  for path in "${SUITE_DIR}"/test-*.sh; do
    by_name+=("${path##*/}")
  done
  SUITES_IN_ORDER=(${by_name[@]+"${by_name[@]}"})
  if [ -z "${CHANGES_UNKNOWN}" ] && [ -z "${CHANGED_FILES}" ]; then
    echo "    Nothing differs from ${APP_CHANGES_BASE}, so they run in the order of their names."
    return 0
  fi
  if [ -n "${CHANGES_UNKNOWN}" ] \
      || ! grouped="$(python3 "${REPO_ROOT}/scripts/lib/suite_order.py" "${APP_CHANGES_ROOT}" "${SUITE_DIR}" <<< "${CHANGED_FILES}")" \
      || [ "$(cut -f2 <<< "${grouped}" | sort)" != "$(printf '%s\n' ${by_name[@]+"${by_name[@]}"} | sort)" ]; then
    echo "    Which of them this change can break could not be worked out, so all of them run in the order of their names."
    return 0
  fi
  SUITES_IN_ORDER=()
  while IFS=$'\t' read -r _ path; do
    SUITES_IN_ORDER+=("${path}")
  done <<< "${grouped}"
  in_group() { grep -c "^$1"$'\t' <<< "${grouped}"; }
  echo "    $(in_group changed) changed here, $(in_group reads) reading a file changed here, $(in_group rules) with a rule over every file like one changed here, $(in_group through) reaching one through a script, then the other $(in_group rest)."
}

run_the_shell_suites() {
  echo "==> Running the shell suites (no lock needed)"
  suites_ran=0
  suites_passed=0
  failed_status=0
  failed_names=""
  unmeasured_names=""
  unmarked_unmeasured=""
  left_to_linux=0
  left_to_others=0
  [ -z "${SHELL_SUITE_RECORD}" ] || : > "${SHELL_SUITE_RECORD}" || return 7
  order_the_suites
  for suite_name in ${SUITES_IN_ORDER[@]+"${SUITES_IN_ORDER[@]}"}; do
    s="${SUITE_DIR}/${suite_name}"
    [ -x "$s" ] || continue
    if [ "${SHELL_SUITES_MODE}" = "macos-only" ] && ! suite_needs_a_mac "$s"; then
      left_to_linux=$((left_to_linux+1))
      continue
    fi
    if ! suite_is_in_this_part "$s"; then
      left_to_others=$((left_to_others+1))
      continue
    fi
    suites_ran=$((suites_ran+1))
    # NAMED BEFORE IT RUNS, NEVER AFTER (ovation#337). A suite says nothing until
    # it finishes, so a job killed part way through ends after the last suite that
    # COMPLETED and says nothing about the one that was running: the reader is left
    # working out what comes next in a glob they do not have in front of them.
    # Twice on 2026-09-15 that cost an hour, and the first diagnosis was wrong.
    # A name printed first cannot be lost, because it is already out when the kill
    # arrives.
    echo "==> ${suite_name}"
    suite_began="$(clock_now)"
    "$s"
    suite_status=$?
    [ -z "${SHELL_SUITE_RECORD}" ] || printf '%s\t%s\t%s\n' "${suite_name}" "${suite_status}" "$(( $(clock_now) - suite_began ))" >> "${SHELL_SUITE_RECORD}"
    if [ "${suite_status}" -eq 0 ]; then
      suites_passed=$((suites_passed+1))
    elif [ "${suite_status}" -eq 2 ]; then
      unmeasured_names="${unmeasured_names}${suite_name} "
      if [ "${SHELL_SUITES_MODE}" = "must-measure" ] && ! suite_needs_a_mac "$s"; then
        unmarked_unmeasured="${unmarked_unmeasured}${suite_name} "
      fi
    else
      failed_names="${failed_names}${suite_name} "
      failed_status="${suite_status}"
      break
    fi
  done

  # ONE SUMMARY, WHATEVER HAPPENED, so a green run and a short run do not look
  # alike and neither outcome is readable only by scrolling back through
  # thirty three suites' output.
  echo "==> Shell suites: ${suites_ran} ran, ${suites_passed} passed, verdicts below"
  [ -n "${failed_names}" ] && echo "    failed: ${failed_names% }"
  [ -n "${unmeasured_names}" ] && echo "    could not measure: ${unmeasured_names% }"
  if [ "${SHELL_SUITES_MODE}" = "macos-only" ]; then
    echo "    ${left_to_linux} suite(s) carrying no '${SHELL_SUITE_MARKER}' line were left to the Linux job (ovation#161)."
    if [ "${suites_ran}" -eq 0 ]; then
      echo "Error: no suite carries '${SHELL_SUITE_MARKER}', so the macOS run measured nothing at all." >&2
      return 7
    fi
  fi
  if [ -n "${unmarked_unmeasured}" ]; then
    for name in ${unmarked_unmeasured}; do
      echo "Error: ${name} could not measure here and carries no '${SHELL_SUITE_MARKER}' line," >&2
      echo "       so no CI job would ever measure it. Make it measure on Linux, or mark it as" >&2
      echo "       needing a Mac so the macOS build job runs it (ovation#161)." >&2
    done
    failed_status=1
  fi

  if [ "${failed_status}" -ne 0 ]; then
    echo "    the run stops here: a failing suite means nothing after it is worth" >&2
    echo "    taking the sibling locks for." >&2
    [ "${failed_status}" -ne 70 ] || failed_status=65
    return "${failed_status}"
  fi

  # The floor is checked only when nothing FAILED, because a failure breaks out
  # of the loop and the short count is then a consequence of the failure rather
  # than a fact about the tree. Reporting both would name the wrong cause (L11).
  if [ "${SHELL_SUITES_MODE}" = "macos-only" ]; then
    echo "==> Shell suite count check left to the Linux job: this run is the macOS subset (ovation#161)."
  elif [ -n "${SHELL_SUITE_PART}" ]; then
    part_expected="$(grep -c . <<< "${PART_SUITES}")"
    echo "==> Part ${SHELL_SUITE_PART}: ${suites_ran} of its ${part_expected} suites ran, and ${left_to_others} were left to another part or to the Mac job (ovation#649)."
    if [ "${suites_ran}" -ne "${part_expected}" ]; then
      echo "Error: part ${SHELL_SUITE_PART} ran ${suites_ran} of the ${part_expected} suites it was given. One of them is" >&2
      echo "       missing or lost its executable bit, so nothing about it was judged." >&2
      return 7
    fi
  elif [ -n "${OVATION_SHELL_SUITE_DIR:-}" ] && [ -z "${SUITE_FLOOR}" ]; then
    # Said out loud rather than skipped silently, the same way the pure count
    # skip is: a run driven with throwaway suites cannot be judged against the
    # real floor, and a skip nobody is told about is indistinguishable from a
    # check that passed (L98, L320).
    echo "==> Shell suite count check skipped: the suite directory was injected and no floor was given."
  else
    SHELL_FLOOR_FILE="${REPO_ROOT}/scripts/shell-suite-floor.txt"
    SUITE_FLOOR="${SUITE_FLOOR:-$(cat "${SHELL_FLOOR_FILE}" 2>/dev/null || echo 0)}"
    if [ "${SUITE_FLOOR}" -eq 0 ]; then
      echo "Error: no shell suite floor to judge the run against (${SHELL_FLOOR_FILE})." >&2
      echo "       A run nothing can be compared to is not a green run." >&2
      return 7
    elif [ "${suites_ran}" -lt "${SUITE_FLOOR}" ]; then
      echo "Error: the shell suites ran ${suites_ran} of a floor of ${SUITE_FLOOR}." >&2
      echo "       Suites are found by glob and skipped when not executable, so" >&2
      echo "       this is a suite that lost its executable bit, was renamed, or" >&2
      echo "       was deleted. Nothing about the missing ones was judged." >&2
      echo "       If suites were deliberately removed, lower ${SHELL_FLOOR_FILE}." >&2
      return 7
    elif [ "${suites_ran}" -gt "${SUITE_FLOOR}" ]; then
      # AND A FLOOR THAT DOES NOT MOVE STOPS BEING A FLOOR (ovation#329), which
      # is the same reversal ovation#157 made to the pure floor, and this one
      # never got it. It said 59 on 2026-09-15 with 65 suites in scripts/: six
      # could lose their executable bit, be renamed or be deleted and the count
      # would still clear a floor six beneath it, which is exactly the partial
      # run it exists to refuse, and it passed the whole time (L63, L182, L354).
      # Nothing made the number move, so it was a rule living in whoever
      # remembered it (L27).
      #
      # REFUSED RATHER THAN PRINTED, for the pure floor's reason: a notice on a
      # green run is one nobody reads, and this is the only moment both numbers
      # are in front of anybody. The message is the command that fixes it rather
      # than a description of it (L399).
      #
      # AND IT SAYS THE NUMBER COMES FROM THIS RUN (ovation#351), which is what
      # ovation#346 settled for a suite's declared assertion count: one problem
      # in two files. The floor is one number committed beside the suites it
      # counts, so any two branches that each add a suite conflict on it and
      # NEITHER side's number is right (L554); it happened three times on
      # 2026-09-15. Arithmetic over two diffs is how a wrong number gets
      # committed. The short direction above is deliberately handed no number,
      # because writing what a short run counted is how the floor stops seeing
      # a suite that dropped out.
      echo "Error: the shell suites ran ${suites_ran} and the floor says ${SUITE_FLOOR}." >&2
      echo "       That is suites being ADDED, which is good, and the floor has to" >&2
      echo "       move with them or it stops being able to see a run that loses" >&2
      echo "       some. Write the number THIS RUN counted, never one worked out" >&2
      echo "       from two diffs, which is how a wrong one gets committed." >&2
      echo "       Run this, then push:" >&2
      echo "" >&2
      echo "       printf '%s\\n' ${suites_ran} > ${SHELL_FLOOR_FILE}" >&2
      echo "" >&2
      return 7
    fi
  fi

  # Carried to the exit rather than acted on here. It is not a reason to skip
  # xcodebuild, and it IS a reason for the run to end non-zero.
  [ -n "${unmeasured_names}" ] && SHELL_UNMEASURED=1
  return 0
}

refuse_without_flock() {
  if [ ! -x "${FLOCK_BIN}" ]; then
    echo "Error: flock was not found at ${FLOCK_BIN}." >&2
    echo "       Ovation's test runner takes Overture's lock, which uses it." >&2
    echo "       Install it with: brew install flock" >&2
    echo "       Refusing to run the tests without excluding the sibling apps." >&2
    exit 2
  fi
}
[ -n "${ONLY_TESTING}${SKIP_XCODE_PHASE}" ] || refuse_without_flock

if [ -n "${ONLY_TESTING}" ]; then
  # A NARROWED RUN IS ABOUT ONE SWIFT SUITE, and the shell suites take minutes and
  # answer a different question. Said in one line rather than simply not happening,
  # because a skip nobody is told about reads as a check that passed (L98, L320).
  echo "==> Shell suites SKIPPED: this run is narrowed to ${ONLY_TESTING}, so only that Swift suite runs. Run scripts/run-tests.sh with no argument for the whole gate."
elif [ -n "${UNLOCKED_COMMAND}" ]; then
  bash -c "${UNLOCKED_COMMAND}" || exit $?
else
  CHANGED_FILES="$(changed_since_main)" || CHANGES_UNKNOWN=1
  if [ -z "${SKIP_XCODE_PHASE}" ] && grep -q '\.swift$' <<< "${CHANGED_FILES}"; then
    PURE_FIRST=1
    echo "==> A Swift file differs from ${APP_CHANGES_BASE}, so the pure suite runs first and the shell suites after it."
  else
    run_the_shell_suites || exit $?
  fi
fi

# THE LOCKED PHASE CAN BE SKIPPED WHEN THE PUSH CANNOT HAVE CHANGED IT
# (ovation#22).
#
# Measured twice on 2026-09-05, four minutes each time: a push ran the hook, ran
# this runner, and waited on Overture's lock while a real Overture suite ran.
# Overture runs its suite constantly, so that is the normal case rather than bad
# luck, and most pushes in this phase change only documentation or shell scripts,
# which no xcodebuild run can be affected by.
#
# THE DECISION IS NOT MADE HERE. Only the caller knows what is being pushed, so
# this is the seam it acts through, and the run SAYS which of the two happened,
# because a run that skipped the Xcode suite must never look like one that passed
# it (L98, L11). The shell suites above are unaffected: a skip that also swallowed
# the cheap checks would switch the gate off on the pushes it is cheapest to run.
if [ -n "${SKIP_XCODE_PHASE}" ]; then
  echo "==> Xcode phase SKIPPED: the caller says this change cannot affect it."
  echo "    The shell suites above are the whole of this run. Nothing was built,"
  echo "    no sibling lock was taken, and the Swift suites did not run."
else
  # ---------------------------------------------------------------------------
  # PHASE TWO. Only the hosted suite and a narrowed run's build of the app take
  # the siblings' locks (ovation#271, ovation#1240; see the header).
  # ---------------------------------------------------------------------------
  # THE PROJECT IS GENERATED WHEN IT IS ABSENT, AND ONLY THEN (ovation#151).
  # The rule and the reasoning live in the shared helper, because build-install.sh
  # reaches xcodebuild by its own route and needs the same thing (L613).
  #
  # It happens BEFORE the locks, and that is now a scoped claim rather than the
  # blanket one it used to be. This CREATES a project where there is none, so a
  # fresh checkout does not queue behind a sibling's build for a file nothing can
  # be reading. REGENERATING an existing one is a different act and does take the
  # lock, in regenerate-xcode-project.sh: it rewrites a file a running build is
  # reading, which happened on 2026-09-10 and survived on luck (ovation#202).
  # A create does take a lock of its own, scoped to the project path, so a second
  # run creating the same project waits for the first's result instead of
  # generating over it, and nothing about a sibling's build can hold it
  # (ovation#207). The create itself is the xcode_project_read_begin call below
  # the Xcode version note.
  #
  # AND THE PURE SUITE REGISTERS AS READING THE PROJECT (ovation#299). It builds
  # outside the directory build lock since ovation#271, unless this run builds the
  # app, so that lock no longer
  # tells a regeneration whether anything is reading the project. The same call
  # that makes sure a project exists registers this run against it, and a
  # regeneration refuses by name while the registration stands. Nothing a sibling
  # does can hold it.
  #
  # WHICH XCODE THIS RUN BUILDS WITH, AGAINST THE ONE CI BUILDS WITH (ovation#270).
  #
  # The push gate is meant to predict CI, and it can only do that while both
  # compile with the same Xcode. CI selects the version .xcode-version names; this
  # Mac builds with whatever is selected here. A green run on a different compiler
  # is not evidence the merge will build (L376), so every run that builds says
  # which of the three it found, the matching case included, so its silence can
  # never be read as a comparison that passed (L98).
  #
  # IT NEVER CHANGES THE VERDICT. Somebody partway through an Xcode upgrade must
  # still be able to run the suite, and a refusal here would be a gate people
  # learn to skip (L378). It sits here, inside the phase that builds, because a
  # shell only run compiles nothing and a note about a compiler there would be
  # one every Linux log carried and nobody read (L36).
  #
  # THE PAIR IS NAMED EVERY RUN, THE EXPLANATION SAID ONCE PER PAIR (ovation#320).
  # The mismatch became a state that lasts months rather than an afternoon: Xcode
  # updated itself here to 27.0, and macos-26, the image CI builds on, offers
  # 26.0.1 up to 26.6 and nothing newer (measured 2026-09-16), so there is no
  # version both sides can hold. A three line note on every build run is the note
  # people stop reading (L36). What is dropped is the PARAGRAPH; the versions
  # themselves stay on every run, because silence must never come to mean the bad
  # state, which is the same reason the matching case speaks at all.
  #
  # THE STAMP IS KEYED ON BOTH VERSIONS, not on the fact that they differ. A
  # message naming two things and deduplicated on one of them goes stale without
  # a symptom (L641): either half moving is a new pair and is explained again.
  # It is written on every measured run, matching or not, so that a mismatch
  # returning after a matching run is a change and is explained.
  #
  # IT IS A CACHE, and lives in one on purpose. Losing it costs one repeated
  # paragraph, it is not Dan's data and must not sit in the directory that holds
  # it, and a machine that has never run this is indistinguishable from one whose
  # cache was cleared, which is the harmless direction.
  # shellcheck source=lib/xcode-pin.sh
  require_lib "${REPO_ROOT}/scripts/lib/xcode-pin.sh"
  . "${REPO_ROOT}/scripts/lib/xcode-pin.sh"
  XCODE_PIN_FILE="${OVATION_XCODE_VERSION_FILE:-${REPO_ROOT}/.xcode-version}"
  XCODEBUILD_FOR_VERSION="${OVATION_XCODEBUILD:-xcodebuild}"
  XCODE_NOTICE_STATE="${OVATION_XCODE_NOTICE_STATE:-${HOME}/Library/Caches/Ovation/xcode-notice-state}"

  # ALREADY EXPLAINED <pair>: true when this machine was last told about exactly
  # this pair. An unreadable or absent stamp answers false, which repeats the
  # paragraph rather than dropping it: of the two ways to be wrong, saying it
  # twice is the one that loses nothing (L93).
  xcode_pair_already_explained() {
    [ -f "${XCODE_NOTICE_STATE}" ] || return 1
    [ "$(head -n 1 "${XCODE_NOTICE_STATE}" 2>/dev/null)" = "$1" ] || return 1
  }
  # REMEMBERING IS BEST EFFORT AND NEVER THE VERDICT. A read only home directory
  # must not fail a test run, and the failure is not silent: not remembering is
  # exactly the old behaviour, so the next run explains again.
  xcode_remember_pair() {
    mkdir -p "$(dirname "${XCODE_NOTICE_STATE}")" 2>/dev/null \
      && printf '%s\n' "$1" > "${XCODE_NOTICE_STATE}" 2>/dev/null || true
  }

  if ! CI_XCODE="$(xcode_pin_read "${XCODE_PIN_FILE}")"; then
    echo "==> NOTE: could not read the Xcode CI builds with from ${XCODE_PIN_FILE}"
    echo "    (it should hold one version number, like 26.6), so this Mac's Xcode was"
    echo "    not compared with CI's. The run continues."
  elif ! LOCAL_XCODE="$(xcode_active_version "${XCODEBUILD_FOR_VERSION}")"; then
    echo "==> NOTE: could not tell which Xcode this Mac builds with, so it was not"
    echo "    compared with Xcode ${CI_XCODE}, the version CI builds with. The run continues."
  elif [ "${LOCAL_XCODE}" = "${CI_XCODE}" ]; then
    echo "==> Building with Xcode ${LOCAL_XCODE}, the version CI builds with (.xcode-version)."
    xcode_remember_pair "${LOCAL_XCODE}|${CI_XCODE}"
  else
    echo "==> NOTE: this Mac builds with Xcode ${LOCAL_XCODE} and CI builds with Xcode ${CI_XCODE} (.xcode-version)."
    if ! xcode_pair_already_explained "${LOCAL_XCODE}|${CI_XCODE}"; then
      echo "    A green run here does not show CI's compiler will agree, so a push can"
      echo "    pass this gate and still fail to build in CI (ovation#270). The run continues."
      echo "    Said once for this pair of versions. It is said again whenever either"
      echo "    moves, and scripts/check-runner-xcode.sh watches for the day CI's image"
      echo "    can hold the version this Mac has."
    fi
    xcode_remember_pair "${LOCAL_XCODE}|${CI_XCODE}"
  fi

  # THE TWO COMMANDS THAT JUDGE AND REPAIR THE PROJECT, in one place each, so the
  # narrowed run below and the check further down cannot come to mean different
  # things by "current" (L70, L613).
  project_current() {
    if [ -n "${PROJECT_CURRENT_COMMAND}" ]; then
      OVATION_REPO_ROOT="${REPO_ROOT}" OVATION_XCODE_PROJECT="${XCODE_PROJECT}" \
        bash -c "${PROJECT_CURRENT_COMMAND}"
    else
      OVATION_REPO_ROOT="${REPO_ROOT}" OVATION_XCODE_PROJECT="${XCODE_PROJECT}" \
        "${REPO_ROOT}/scripts/check-xcode-project-current.sh"
    fi
  }
  # $1 is how long the regeneration may wait for its turn at the build lock,
  # holding its place in the queue meanwhile (ovation#542).
  regenerate_project() {
    if [ -n "${REGENERATE_COMMAND}" ]; then
      OVATION_REPO_ROOT="${REPO_ROOT}" OVATION_XCODE_PROJECT="${XCODE_PROJECT}" \
      OVATION_DIR_LOCK="${DIR_LOCK}" OVATION_XCODEGEN="${XCODEGEN}" \
      OVATION_REGENERATE_WAIT="$1" \
        bash -c "${REGENERATE_COMMAND}"
    else
      OVATION_REPO_ROOT="${REPO_ROOT}" OVATION_XCODE_PROJECT="${XCODE_PROJECT}" \
      OVATION_DIR_LOCK="${DIR_LOCK}" OVATION_XCODEGEN="${XCODEGEN}" \
      OVATION_REGENERATE_WAIT="$1" \
        "${REPO_ROOT}/scripts/regenerate-xcode-project.sh"
    fi
  }

  # ---------------------------------------------------------------------------
  # A NARROWED RUN REGENERATES A STALE PROJECT RATHER THAN STOPPING (ovation#321).
  #
  # A Swift file the project does not list is the NORMAL state of test first work:
  # the test file was written a minute ago, project.yml lists directories and the
  # generated project lists files. A full run stops and names the command, which is
  # right for a push gate; stopping a red-then-green cycle to run one command by
  # hand is what sent every such cycle around this runner in the first place.
  #
  # AND IT WAITS, WHERE THE REGENERATOR ITSELF REFUSES. regenerate-xcode-project.sh
  # refuses WITHOUT waiting while a build holds the lock or a run is reading the
  # project, deliberately, because it is normally a person at a keyboard who can
  # try again (scripts/regenerate-xcode-project.sh). Nobody is at the keyboard
  # inside this run, so this waits for it, at the same poll and deadline as the
  # sibling locks, SAYING the refusal's own words the first time and how long it
  # has been waiting as it goes: a wait that cannot be told from a hang is the
  # worse of the two (L110, L148).
  #
  # AND EACH ATTEMPT HOLDS ITS PLACE (ovation#542). Called again after a refusal,
  # the regeneration joined the arrival queue at the back every time, and while
  # siblings kept queueing it never reached the front. So each attempt is given
  # what is left of this run's deadline to wait in the queue itself; this loop
  # remains for the refusals that wait does not cover, a build reading the
  # project outside the lock.
  #
  # IT HAPPENS BEFORE THIS RUN REGISTERS AS A READER, because a regeneration
  # refuses while any live registration stands, and this run's own would be one
  # (ovation#299).
  if [ -n "${ONLY_TESTING}" ]; then
    CURRENT_WORDS="$(project_current 2>&1)"
    CURRENT_STATUS=$?
    if [ "${CURRENT_STATUS}" -eq 1 ]; then
      printf '%s\n' "${CURRENT_WORDS}"
      echo "==> The project does not list every Swift file on disk, which a new test file is."
      echo "    Regenerating ${XCODE_PROJECT} for this narrowed run, waiting up to ${TIMEOUT}s if"
      echo "    another run is using it."
      # The regeneration's own progress lines (regenerate-xcode-project.sh --wait).
      REGEN_WAIT_LINES='^(WAITING:|[[:space:]]+(Holding this run|still waiting after))'
      regen_started="$(clock_now)"
      regen_announced=0
      regen_refused=""
      while :; do
        regen_left=$(( TIMEOUT - ($(clock_now) - regen_started) ))
        [ "${regen_left}" -gt 0 ] || regen_left=0
        # ITS WAITING IS SHOWN AS IT HAPPENS. The attempt can wait inside the
        # regeneration for most of this run's deadline, and words captured until
        # it returns would leave that whole wait silent (L110). So its WAITING
        # and "still waiting" lines pass straight through as they arrive, and
        # everything it said is kept for the decisions below, where those lines
        # are left out so nothing is said twice.
        regen_log="$(mktemp)"
        regenerate_project "${regen_left}" 2>&1 | tee "${regen_log}" \
          | { grep --line-buffered -E "${REGEN_WAIT_LINES}" || true; } \
          | while IFS= read -r regen_line; do printf '    %s\n' "${regen_line}"; done
        REGEN_STATUS=${PIPESTATUS[0]}
        REGEN_WORDS="$(grep -v -E "${REGEN_WAIT_LINES}" "${regen_log}")"
        rm -f "${regen_log}"
        # 1 is the regenerator's "a lock is held, or a build is reading it", the
        # one outcome worth waiting on. Anything else is a fault in the tree that
        # waiting cannot mend, and it keeps its own status and its own words.
        [ "${REGEN_STATUS}" -eq 1 ] || break
        if [ -z "${regen_refused}" ]; then
          regen_refused=1
          echo "    The regeneration refused, so this run waits for it rather than stopping. It said:"
          printf '%s\n' "${REGEN_WORDS}" | sed 's/^/    /'
        fi
        regen_elapsed=$(( $(clock_now) - regen_started ))
        if [ "$((regen_elapsed / 30))" -gt "${regen_announced}" ]; then
          regen_announced=$((regen_elapsed / 30))
          echo "    still waiting to regenerate after ${regen_elapsed}s of ${TIMEOUT}s: ${REGEN_WORDS%%$'\n'*}"
        fi
        if [ "${regen_elapsed}" -gt "${TIMEOUT}" ]; then
          echo "Error: gave up waiting to regenerate ${XCODE_PROJECT} after ${TIMEOUT}s." >&2
          echo "       Nothing was built, and the project still does not list every Swift" >&2
          echo "       file on disk. The last refusal said:" >&2
          printf '%s\n' "${REGEN_WORDS}" | sed 's/^/       /' >&2
          exit 3
        fi
        clock_pause "${POLL}"
      done
      if [ "${REGEN_STATUS}" -ne 0 ]; then
        echo "Error: ${XCODE_PROJECT} could not be regenerated (the regenerator exited ${REGEN_STATUS})," >&2
        echo "       so this narrowed run stops rather than building the old set of files." >&2
        printf '%s\n' "${REGEN_WORDS}" | sed 's/^/       /' >&2
        exit "${REGEN_STATUS}"
      fi
      printf '%s\n' "${REGEN_WORDS}"
      # ASKED AGAIN AFTERWARDS. A regeneration that reported success and left the
      # project still missing a file is a run that would fail as a compiler error
      # about the code rather than about the project (ovation#206, L100).
      CURRENT_WORDS="$(project_current 2>&1)"
      CURRENT_STATUS=$?
      if [ "${CURRENT_STATUS}" -ne 0 ]; then
        printf '%s\n' "${CURRENT_WORDS}" >&2
        if [ "${CURRENT_STATUS}" -eq 1 ]; then
          echo "Error: ${XCODE_PROJECT} was regenerated and still does not list every Swift file" >&2
          echo "       on disk, so nothing here would be built from the tree as it is." >&2
        else
          echo "Error: ${XCODE_PROJECT} was regenerated and then could not be judged current" >&2
          echo "       (the check exited ${CURRENT_STATUS}), which is not a verdict that it is." >&2
        fi
        exit "${CURRENT_STATUS}"
      fi
    fi
  fi

  # shellcheck source=lib/ensure-xcode-project.sh
  require_lib "${REPO_ROOT}/scripts/lib/ensure-xcode-project.sh"
  . "${REPO_ROOT}/scripts/lib/ensure-xcode-project.sh"
  xcode_project_read_begin "${REPO_ROOT}" "${XCODE_PROJECT}" "${XCODEGEN}" \
    "$(basename "${REPO_ROOT}") pure suite" "$$" || exit 2
  PROJECT_READER_PID="$$"

  # AND THE PROJECT THAT IS THERE LISTS THE SWIFT FILES THAT ARE THERE
  # (ovation#206). The helper above deliberately never regenerates, so a Swift
  # file added after the project was made is invisible to both suites, and the
  # build then fails with `cannot find ... in scope`, naming the code rather than
  # the project. Asked here, before anything is built from it, through the same
  # script the push gate runs, so the two cannot disagree about "current" (L70).
  #
  # 0 is current and 2 is nothing to compare (no project file to read), and both
  # go on: xcodebuild says plainly when a project is absent. Anything else stops
  # the run with the check's own words and status, which is a real fault in the
  # tree rather than something that went unmeasured.
  project_current
  PROJECT_CURRENT_STATUS=$?
  case "${PROJECT_CURRENT_STATUS}" in
    0|2) ;;
    *) exit "${PROJECT_CURRENT_STATUS}" ;;
  esac

  # ---------------------------------------------------------------------------
  # A NARROWED PURE RUN BUILDS THE APP WHEN A FILE THE PURE TARGET LEAVES OUT HAS
  # CHANGED (ovation#515).
  #
  # OvationTests compiles the app's sources in, and project.yml excludes
  # App/OvationApp.swift from it because that file carries @main. So a run
  # narrowed to OvationTests never compiled it, and a break there first showed up
  # at the push gate's hosted phase. Measured 2026-09-24 on ovation#42: removing
  # an import OvationApp.swift still needed passed every narrowed run and failed
  # the gate about ten minutes in with "cannot find type 'MailSender' in scope".
  #
  # IT BUILDS RATHER THAN REFUSING, and that is the choice between making the
  # omission impossible and warning about it. A refusal naming
  # scripts/build-products.sh is a message somebody in a red-green cycle reads,
  # skips and runs the narrowed suite again past; a build cannot be read past. It
  # costs one incremental Debug build, and only on runs where one of those files
  # differs, which is the only time the run could be wrong without it.
  #
  # "CHANGED" IS AGAINST WHERE THIS BRANCH LEFT MAIN, working tree included:
  # the merge base with origin/main, compared with the files on disk, so a
  # committed edit and an uncommitted one both count, and so does an untracked
  # file a left out pattern matches. A branch far behind main is not accused of
  # main's own edits.
  #
  # THE FILES ARE READ FROM project.yml, the OvationTests target's excludes, never
  # listed here: a second list would stop covering the next exclusion the day it
  # is added (L41). Info.plist is on it today and is built for the same reason.
  #
  # WHEN THE QUESTION CANNOT BE ANSWERED, IT BUILDS. An unreadable exclusion list,
  # a missing origin/main or a git that fails would otherwise read as "nothing
  # changed", which is the defect itself (L93, L215). Each says why it built.
  #
  # ONLY THE NARROWED PURE RUN. A narrowed hosted run and a full run both build
  # the Ovation scheme for the hosted suite, so they already compile it. It
  # happens here, registered as reading the project and before the suite, so a
  # broken app stops the run with the build's own status and the suite is not
  # reported over it.
  # ---------------------------------------------------------------------------
  # The OvationTests target's sources in <tree>/project.yml, one per line, as
  # "source<TAB>path" for each source path and "exclude<TAB>path/item" for each
  # exclude of one, relative to the tree. Empty when the target cannot be found.
  # ONE READER of the target, for the left out files here and the declared test
  # count below, so the two cannot come to disagree about what it compiles (L263).
  pure_target_paths() {
    awk '
      /^  OvationTests:[[:space:]]*$/ { in_target = 1; next }
      in_target && /^  [^ #]/ { exit }
      in_target && /^[^ #]/ { exit }
      !in_target { next }
      /^[[:space:]]*- path:/ {
        path = $0; sub(/^[[:space:]]*- path:[[:space:]]*/, "", path); gsub(/"/, "", path); in_excludes = 0
        if (path != "") print "source\t" path
        next
      }
      /^[[:space:]]*excludes:[[:space:]]*$/ { in_excludes = 1; next }
      in_excludes && /^[[:space:]]*- / {
        item = $0; sub(/^[[:space:]]*-[[:space:]]*/, "", item); gsub(/"/, "", item)
        if (path != "" && item != "") print "exclude\t" path "/" item
        next
      }
      { in_excludes = 0 }
    ' "$1/project.yml" 2>/dev/null
  }
  # The left out paths, one per line, relative to the checkout: each exclude of
  # a source path in the OvationTests target, joined to that path. Empty when the
  # target or its excludes cannot be found.
  pure_target_left_out() {
    pure_target_paths "${APP_CHANGES_ROOT}" | awk -F'\t' '$1 == "exclude" { print $2 }'
  }
  # How many tests a whole pure run of <tree> must execute (ovation#579): the
  # lines of code beginning `@Test` in the Swift files under each source path of
  # the OvationTests target, less those in the files it excludes. FAILS rather than
  # answering 0 when the target, a source path, or a read cannot be had, because
  # an unreadable count and an empty suite are different facts (L98, L215).
  PURE_TEST_DECLARATION='^[[:space:]]*@Test([^A-Za-z0-9_]|$)'
  declared_in() {
    local found code could_read=1
    code="$(mktemp -d)" || return 1
    if [ -d "$1" ]; then
      python3 "${REPO_ROOT}/scripts/lib/swift_code.py" --code-only --mirror "$1" "${code}" > /dev/null || could_read=""
    elif [ "${1%.swift}" != "$1" ]; then
      python3 "${REPO_ROOT}/scripts/lib/swift_code.py" --code-only "$1" > "${code}/one.swift" || could_read=""
    fi
    found="$(grep -rhE --include='*.swift' "${PURE_TEST_DECLARATION}" "${code}" 2>/dev/null)"
    [ $? -le 1 ] || could_read=""
    rm -rf "${code}"
    [ -n "${could_read}" ] || return 1
    count_lines "${found}"
  }
  pure_tests_declared() {
    local tree="$1" listed kind path n total=0 sources=0
    listed="$(pure_target_paths "${tree}")"
    while IFS=$'\t' read -r kind path; do
      [ -n "${path}" ] || continue
      if [ "${kind}" = source ]; then
        [ -d "${tree}/${path}" ] || return 1
        n="$(declared_in "${tree}/${path}")" || return 1
        total=$((total + n))
        sources=$((sources + 1))
      elif [ -e "${tree}/${path}" ]; then
        n="$(declared_in "${tree}/${path}")" || return 1
        total=$((total - n))
      fi
    done <<< "${listed}"
    [ "${sources}" -gt 0 ] || return 1
    printf '%s\n' "${total}"
  }

  wait_for_both_locks() {
    refuse_without_flock

    # shellcheck source=lib/dir-lock.sh
    require_lib "${REPO_ROOT}/scripts/lib/dir-lock.sh"
    . "${REPO_ROOT}/scripts/lib/dir-lock.sh"
    describe_dir_holder() { dir_lock_describe "${DIR_LOCK}"; }
    # shellcheck source=lib/lock-queue.sh
    require_lib "${REPO_ROOT}/scripts/lib/lock-queue.sh"
    . "${REPO_ROOT}/scripts/lib/lock-queue.sh"
    # shellcheck source=lib/file-lock.sh
    require_lib "${REPO_ROOT}/scripts/lib/file-lock.sh"
    . "${REPO_ROOT}/scripts/lib/file-lock.sh"
    describe_file_holder() { file_lock_describe "${FILE_LOCK}"; }
    require_lib "${REPO_ROOT}/scripts/lib/durable-record.sh"
    . "${REPO_ROOT}/scripts/lib/durable-record.sh"
    WAIT_SUBJECT="real"
    [ -n "${TEST_COMMAND}${HOSTED_TEST_COMMAND}" ] && WAIT_SUBJECT="staged"
    WAIT_LOG="$(durable_record_path "${WAIT_SUBJECT}" OVATION_LOCK_WAIT_RECORD_STAGED \
      "${OVATION_LOCK_WAIT_LOG:-}" "${HOME}/Library/Logs/Ovation/lock-waits.tsv")" \
      || echo "    (whether this wait may be recorded could not be decided, so it is not recorded)" >&2
    holders_seen=0
    last_dir_holder=""
    last_dir_id=""
    last_dir_owner=""
    last_file_holder=""
    last_file_id=""
    WAIT_OUTCOME=""
    note_holders() {
      local d d_id d_owner f f_id
      d_id="$(dir_lock_identity "${DIR_LOCK}")"
      d_owner="$(dir_lock_owner "${DIR_LOCK}")"
      d="$(dir_lock_words "${DIR_LOCK}" "${d_owner}")"
      f="$(describe_file_holder)"
      f_id="$(printf '%s' "${f}" | grep -oE '[0-9]+ \(' | grep -oE '[0-9]+' | sort -n | head -1)"
      if [ -n "${d_id}" ]; then
        if [ "${d_id}" != "${last_dir_id}" ]; then
          holders_seen=$((holders_seen + 1))
          last_dir_owner="${d_owner}"
        elif [ -n "${d_owner}" ]; then
          if [ -n "${last_dir_owner}" ] && [ "${d_owner}" != "${last_dir_owner}" ]; then
            holders_seen=$((holders_seen + 1))
          fi
          last_dir_owner="${d_owner}"
        fi
      else
        last_dir_owner=""
      fi
      if [ -n "${f_id}" ] && [ "${f_id}" != "${last_file_id}" ]; then
        holders_seen=$((holders_seen + 1))
      fi
      last_dir_id="${d_id}"
      last_dir_holder="${d}"
      last_file_holder="${f}"
      last_file_id="${f_id}"
    }
    queued_behind_phrase() {
      if [ "${LOCK_QUEUE_AHEAD_LATER:-0}" -eq 0 ]; then
        printf 'queued behind %s earlier run(s)' "${LOCK_QUEUE_AHEAD}"
      else
        printf 'queued behind %s run(s), %s of them a merge verification that arrived later' \
          "${LOCK_QUEUE_AHEAD}" "${LOCK_QUEUE_AHEAD_LATER}"
      fi
    }
    holders_sentence() {
      case "${holders_seen}" in
        0) printf 'no holder this run could see' ;;
        1) printf '1 different holder' ;;
        *) printf '%s different holders' "${holders_seen}" ;;
      esac
    }
    take_dir_lock() {
      dir_lock_take "${DIR_LOCK}" "$(basename "${REPO_ROOT}")" "$$" || return 1
      DIR_LOCK_HELD=1
    }
    record_wait() {
      [ -n "${WAIT_LOG}" ] || return 0
      mkdir -p "$(dirname "${WAIT_LOG}")" 2>/dev/null || true
      printf '%s\t%s\t%s\t%s\n' "${wait_began}" "${waited_for}" "${WAIT_OUTCOME}" \
        "${holders_seen}" >> "${WAIT_LOG}" 2>/dev/null \
        || echo "    (the lock wait record at ${WAIT_LOG} could not be written)" >&2
    }

    echo "==> Waiting for both test locks, up to ${TIMEOUT}s"
    if [ -n "${WAIT_LOG}" ] && [ -s "${WAIT_LOG}" ]; then
      wait_history="$(tail -n 20 "${WAIT_LOG}" | awk -F'\t' 'NF >= 3 { n++; s = $2 + 0; if (s > 0) waited++; if (s > longest) longest = s } END { if (n) printf "%d recorded, %d waited at all, longest %ds", n, waited, longest }')"
      [ -n "${wait_history}" ] && echo "    recent waits on this Mac: ${wait_history}"
    fi
    note_holders
    echo "    ${DIR_LOCK}: ${last_dir_holder}"
    echo "    ${FILE_LOCK}: ${last_file_holder}"
    : > "${FILE_LOCK}" 2>/dev/null || true
    wait_began="$(date +%s)"
    wait_started="$(clock_now)"
    announced=0
    if [ -n "${LOCK_QUEUE_CLASS_WANTED}" ]; then
      echo "    this run verifies a merge, so it queues ahead of routine runs, still behind the run holding ${DIR_LOCK}"
    fi
    if ! lock_queue_join "${DIR_LOCK}" "$$" "${LOCK_QUEUE_CLASS_WANTED}"; then
      echo "    could not join the queue at ${DIR_LOCK}.queue, so this run waits unordered, as every run did before downbeat#524"
    fi
    queue_said=""
    while :; do
      lock_queue_ahead
      if [ "${LOCK_QUEUE_AHEAD}" -gt 0 ]; then
        if [ "${queue_said}" != "${LOCK_QUEUE_AHEAD}.${LOCK_QUEUE_AHEAD_LATER}" ]; then
          echo "    $(queued_behind_phrase), waiting for ${DIR_LOCK}; they are served first"
          queue_said="${LOCK_QUEUE_AHEAD}.${LOCK_QUEUE_AHEAD_LATER}"
        fi
      elif finish_before_stopping take_dir_lock; then
        lock_queue_leave
        exec 9>"${FILE_LOCK}" || { echo "Error: cannot open ${FILE_LOCK}" >&2; exit 3; }
        if "${FLOCK_BIN}" -n 9; then
          FLOCK_FD=9
          break
        fi
        exec 9>&-
        release_locks
        if ! lock_queue_join "${DIR_LOCK}" "$$" "${LOCK_QUEUE_CLASS_WANTED}"; then
          echo "    could not rejoin the queue at ${DIR_LOCK}.queue, so this run waits unordered"
        fi
        queue_said=""
      fi
      note_holders
      elapsed=$(( $(clock_now) - wait_started ))
      if [ "$((elapsed / 30))" -gt "${announced}" ]; then
        announced=$((elapsed / 30))
        echo "    still waiting after ${elapsed}s of ${TIMEOUT}s: ${DIR_LOCK} ${last_dir_holder}, ${FILE_LOCK} ${last_file_holder}; $(holders_sentence) so far"
      fi
      if [ "${elapsed}" -gt "${TIMEOUT}" ]; then
        echo "Error: gave up waiting for the test locks after ${TIMEOUT}s." >&2
        echo "       Downbeat's lock ${DIR_LOCK}: ${last_dir_holder}" >&2
        echo "       Overture's lock ${FILE_LOCK}: ${last_file_holder}" >&2
        echo "       $(holders_sentence) went ahead of this run while it waited." >&2
        echo "       Several holders is a busy sibling. ONE holder the whole time is either" >&2
        echo "       a long run or one that died holding it, and the remedy depends on which" >&2
        echo "       lock (ovation#492): Downbeat's is a folder, so remove ${DIR_LOCK} if its" >&2
        echo "       named run has ended; Overture's is held by a live process, so removing a" >&2
        echo "       file frees nothing, and the fix is to stop the pid named above once you" >&2
        echo "       have checked its run has ended." >&2
        if [ "${LOCK_QUEUE_AHEAD}" -gt 0 ]; then
          echo "       It was still $(queued_behind_phrase) for Downbeat's lock," >&2
          echo "       served merge verifications first, then in arrival order; the queue is ${DIR_LOCK}.queue." >&2
        fi
        STATUS=3
        WAIT_OUTCOME=gave-up
        break
      fi
      clock_pause "${POLL}"
    done
    lock_queue_leave
    waited_for=$(( $(clock_now) - wait_started ))
    WAIT_OUTCOME="${WAIT_OUTCOME:-acquired}"
    if [ "${WAIT_OUTCOME}" = acquired ] && { [ "${waited_for}" -gt 0 ] || [ "${holders_seen}" -gt 0 ]; }; then
      echo "==> Waited ${waited_for}s for the test locks; $(holders_sentence) went ahead of this run."
    fi
    record_wait
    [ "${WAIT_OUTCOME}" = acquired ]
  }

  found_another_build() { grep -q 'accessing build database.*database is locked'; }
  say_another_build_was_running() {
    echo "Error: another build was running in this checkout and held its build database, so" >&2
    echo "       $1. That is not a fault in the code." >&2
    echo "       Run the same command again once the other build has ended." >&2
  }

  HELD_FOR_APP_BUILD=""
  if [ "${ONLY_TARGET}" = "OvationTests" ]; then
    APP_BUILD_REASON=""
    LEFT_OUT="$(pure_target_left_out)"
    if [ -z "${LEFT_OUT}" ]; then
      APP_BUILD_REASON="this run could not read which files the pure target leaves out from ${APP_CHANGES_ROOT}/project.yml, so it cannot tell whether OvationApp.swift changed"
    else
      LEFT_OUT_ARGS=()
      while IFS= read -r left_out_path; do
        [ -n "${left_out_path}" ] && LEFT_OUT_ARGS+=("${left_out_path}")
      done <<< "${LEFT_OUT}"
      APP_CHANGED="$(changed_since_main ${LEFT_OUT_ARGS[@]+"${LEFT_OUT_ARGS[@]}"})"
      case $? in
        0)
          APP_CHANGED="$(printf '%s' "${APP_CHANGED}" | tr '\n' ' ')"
          [ -z "${APP_CHANGED}" ] \
            || APP_BUILD_REASON="${APP_CHANGED} differs from ${APP_CHANGES_BASE}, and the pure target never compiles it"
          ;;
        "${NO_COMMON_COMMIT}")
          APP_BUILD_REASON="this run could not compare the files the pure target leaves out with ${APP_CHANGES_BASE}, which this checkout has no common commit with"
          ;;
        *)
          APP_BUILD_REASON="this run could not compare the files the pure target leaves out with ${APP_CHANGES_BASE}, because git failed to"
          ;;
      esac
    fi

    if [ -z "${APP_BUILD_REASON}" ]; then
      echo "==> App build not needed: nothing the pure target leaves out ($(printf '%s' "${LEFT_OUT}" | tr '\n' ' ' | sed 's/ $//')) differs from ${APP_CHANGES_BASE} (ovation#515)."
    elif [ -n "${TEST_COMMAND}" ] && [ -z "${APP_BUILD_COMMAND}" ]; then
      # Said out loud rather than skipped silently, as the hosted skip is: the
      # runner is being measured with an injected command, and a real app build
      # beside it would be the slow and real thing that seam exists to avoid.
      echo "==> App build skipped: the pure command was injected and no app build was. It would have built because ${APP_BUILD_REASON}."
    else
      echo "==> The app is built before this narrowed run (ovation#515), under both test locks: ${APP_BUILD_REASON}."
      if ! wait_for_both_locks; then
        echo "Error: the test locks never came free, so nothing was built and nothing was tested." >&2
        exit 3
      fi
      HELD_FOR_APP_BUILD=1
      echo "==> Building the app (Debug)."
      APP_BUILD_OUTPUT="$(mktemp)"
      if [ -n "${APP_BUILD_COMMAND}" ]; then
        bash -c "${APP_BUILD_COMMAND}" 2>&1 9>&- | tee "${APP_BUILD_OUTPUT}"
      else
        "${REPO_ROOT}/scripts/lib/build-one-configuration.sh" Debug 2>&1 9>&- | tee "${APP_BUILD_OUTPUT}"
      fi
      APP_BUILD_STATUS="${PIPESTATUS[0]}"
      [ "${APP_BUILD_STATUS}" -ne 70 ] || APP_BUILD_STATUS=65
      APP_BUILD_MET_ANOTHER=""
      found_another_build < "${APP_BUILD_OUTPUT}" && APP_BUILD_MET_ANOTHER=1
      rm -f "${APP_BUILD_OUTPUT}"
      if [ "${APP_BUILD_STATUS}" -ne 0 ] && [ -n "${APP_BUILD_MET_ANOTHER}" ]; then
        say_another_build_was_running "the app was not built and nothing was tested"
        exit "${APP_BUILD_STATUS}"
      elif [ "${APP_BUILD_STATUS}" -ne 0 ]; then
        echo "Error: the app did not build (exit ${APP_BUILD_STATUS}), and the pure target never compiles OvationApp.swift," >&2
        echo "       so ${ONLY_TESTING} was not run: it would have passed over an app that cannot" >&2
        echo "       build, which the push gate then refuses. Fix the build error above and run the" >&2
        echo "       same command again; scripts/build-products.sh builds both configurations." >&2
        exit "${APP_BUILD_STATUS}"
      fi
    fi
  fi

  # ---------------------------------------------------------------------------
  # BRACKET THE RUN AGAINST LIVE DATA (ovation#58, plan 1.9).
  #
  # Taken BEFORE the pure suite, so the bracket spans everything that builds and
  # tests (ovation#271).
  #
  # The resolvers refuse, and scripts/check-isolation-floor.sh refuses one that is
  # not registered. Both of those read the CODE. This measures the DISK, because
  # the thing being protected is that nothing lands in Dan's real store, not that a
  # particular function returns nil (L63). A test that builds its own path reaches
  # the folder without going through any resolver at all.
  #
  # A BRACKET THAT COULD NOT BE OPENED IS SAID, AND THE RUN IS CANNOT MEASURE
  # (ovation#581). A failed snapshot, or a guard that is missing, used to empty
  # the fingerprint and carry on without a word, so a run that never measured
  # Dan's live data read exactly like one that measured it clean (L98, L411). Why
  # it could not measure is kept, and said at the end beside the verdict.
  # ---------------------------------------------------------------------------
  LIVE_DATA_GUARD="${REPO_ROOT}/scripts/check-live-data-untouched.sh"
  LIVE_DATA_FINGERPRINT=""
  if [ ! -x "${LIVE_DATA_GUARD}" ]; then
    LIVE_DATA_UNMEASURED="${LIVE_DATA_GUARD} is missing or not executable."
  elif ! LIVE_DATA_FINGERPRINT="$(mktemp)" || [ -z "${LIVE_DATA_FINGERPRINT}" ]; then
    LIVE_DATA_FINGERPRINT=""
    LIVE_DATA_UNMEASURED="no file could be made to hold its fingerprint."
  elif ! LIVE_DATA_SNAPSHOT_SAID="$("${LIVE_DATA_GUARD}" snapshot "${LIVE_DATA_FINGERPRINT}" 2>&1)"; then
    rm -f "${LIVE_DATA_FINGERPRINT}"
    LIVE_DATA_FINGERPRINT=""
    LIVE_DATA_UNMEASURED="its snapshot failed: ${LIVE_DATA_SNAPSHOT_SAID}"
  fi

  # ---------------------------------------------------------------------------
  # AND AGAINST PREFERENCE DOMAINS LEFT BEHIND (ovation#263).
  #
  # Two fixtures made a UserDefaults suite by name and never removed it, so every
  # run left one more `ovation.tests.<uuid>` domain on the Mac: 426 when the
  # issue was filed on 2026-09-13 and 4692 by that night, each a plist in
  # ~/Library/Preferences. OvationTests/ThrowawayDefaultsTests.swift is the fix;
  # this is what notices the next test that goes around it, by measuring the
  # list itself rather than reading the test sources (L63).
  #
  # BY NAME, NOT BY COUNT, so a run that clears one old leftover while making a
  # new one cannot read as clean (L367). A leftover already there before the run
  # is not this run's.
  # ---------------------------------------------------------------------------
  DOMAINS_BRACKETED=1
  DOMAINS_UNMEASURED=""
  DOMAINS_BEFORE="$(test_domains)" || DOMAINS_UNMEASURED=1

  # A SUITE RUN THAT RECORDED AN ISSUE COSTS A SYMBOL ARCHIVE (ovation#552).
  #
  # macOS's symbolication service keeps an archive of every binary a client asks
  # it to symbolicate, in /System/Library/Caches/com.apple.coresymbolicationd,
  # and nothing prunes it: the folder reached 168 GB, written on behalf of xctest.
  # Measured 2026-09-29 on a probe with a 57 MB test binary, by how long each
  # client held the service's connection: a run recording any issue, a known one
  # on a green run included, held it about five seconds on a build it had not
  # seen and under one on the same build again, and a clean run never opened it.
  # One issue and four cost the same, so the unit is a suite run with an issue.
  #
  # NO SWITCH STOPS IT, and what was tried is on the issue so nobody looks again.
  # XCTDisableAggressiveSymbolication (the one setting XCTest has) stops XCTest
  # doing it and xcodebuild then does exactly the same work itself;
  # DeferSymbolicationToHarness, XCT_IMAGE_NAMES_FOR_SYMBOLICATION and
  # -collect-test-diagnostics never changed nothing. So the run says what it cost
  # and keeps a count a later session is shown, rather than the cache growing
  # unseen until the disk fills. Dan clears the folder by hand; there is no
  # cleanup job, by his decision.
  #
  # The record goes through lib/durable-record.sh like every durable record here
  # (ovation#368), so a run with injected commands says what a real one would
  # cost and writes nothing unless OVATION_SYMBOL_ARCHIVE_RECORD_STAGED declares
  # the staging is its subject.
  # shellcheck source=lib/durable-record.sh
  require_lib "${REPO_ROOT}/scripts/lib/durable-record.sh"
  . "${REPO_ROOT}/scripts/lib/durable-record.sh"
  report_symbol_archive() {
    # report_symbol_archive <suite> < that suite's output
    #
    # ON STDIN, NOT A PATH, so the hosted half needs no temporary file of its
    # own: one made for it was unchecked and outlived a run stopped by INT or
    # TERM, which the trap had no way to know about (lessons review of #624).
    local suite="$1" issues subject record now recent noun
    issues="$(grep -oE 'Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed) after [0-9.]+ seconds with [0-9]+ (known )?issues?' 2>/dev/null \
      | sed -E 's/.* with ([0-9]+) .*/\1/' | sort -rn | head -1)"
    [ -n "${issues}" ] && [ "${issues}" -gt 0 ] || return 0
    noun="issues"; [ "${issues}" -eq 1 ] && noun="issue"
    echo "==> Symbol archive: ${suite} recorded ${issues} ${noun}, so macOS's symbolication service"
    echo "    saved an archive of this build's test binary, unless this same build already"
    echo "    recorded one. Nothing prunes those archives (ovation#552)."
    subject="real"
    [ -n "${TEST_COMMAND}${HOSTED_TEST_COMMAND}" ] && subject="staged"
    if ! record="$(durable_record_path "${subject}" OVATION_SYMBOL_ARCHIVE_RECORD_STAGED \
        "${OVATION_SYMBOL_ARCHIVE_LOG:-}" "${HOME}/Library/Logs/Ovation/symbol-archives.tsv")"; then
      echo "    Whether this run may be recorded could not be decided, so it is not recorded."
      return 0
    fi
    if [ -z "${record}" ]; then
      echo "    This run's commands were injected, so it is not recorded."
      return 0
    fi
    now="$(date +%s)"
    mkdir -p "$(dirname "${record}")" 2>/dev/null || true
    # Said, never a reason to change the verdict: the record measures a cost, it
    # is not part of whether the tests passed.
    if ! printf '%s\t%s\t%s\n' "${now}" "${suite}" "${issues}" >> "${record}" 2>/dev/null; then
      echo "    The record at ${record} could not be written, so this run is not recorded."
      return 0
    fi
    # REAL TIME, NOT THE WHOLE FILE: a line from last month is history, not what
    # the cache is growing by now.
    recent="$(awk -F'\t' -v since="$((now - 7 * 86400))" '$1 + 0 >= since { n++ } END { print n + 0 }' "${record}")"
    if [ "${recent}" -eq 1 ]; then
      echo "    1 run on this Mac in the last 7 days has done this, recorded in ${record}."
    else
      echo "    ${recent} runs on this Mac in the last 7 days have done this, recorded in ${record}."
    fi
  }

  # The command is injectable so the suite can measure the LOCKING without paying
  # for a three minute xcodebuild (L2, L291). The default is the real thing.
  #
  # THE OUTPUT IS TEED, NOT CAPTURED. The count has to be read back (below), and a
  # plain $(...) would hold three minutes of a real xcodebuild in a variable with
  # the terminal silent, so a person watching could not tell a slow run from a hung
  # one. PIPESTATUS[0] is the run's own status: the pipe's is tee's (L183, L184).
  # COREGRAPHICS IS ASKED FOR THE STACK OF ANY VALUE THAT IS NOT A NUMBER
  # (ovation#647), in both suites, since both draw. Without it the warning names
  # nothing but itself, and the fault appeared on CI only, a few runs in twenty, so
  # a run that meets it has to say where then rather than be reproduced later.
  # TEST_RUNNER_ is the prefix xcodebuild passes into the test process.
  export TEST_RUNNER_CG_NUMERICS_SHOW_BACKTRACE=1
  PURE_OUTPUT="$(mktemp)"
  if [ "${ONLY_TARGET}" = "OvationHostedTests" ]; then
    # A run narrowed to the hosted suite builds the pure scheme for nothing, so it
    # is skipped, and said: a suite that did not run must never look like one that
    # passed (L98).
    echo "==> Pure suite SKIPPED: this run is narrowed to ${ONLY_TESTING}, which is in the hosted suite."
    STATUS=0
  else
    # THE FILTER IS ONE WORD OR NOTHING. `${X:+...}` expands to a single argument
    # when the filter is set and to NO argument at all when it is not, so the full
    # run's command line is exactly what it was.
    if [ -z "${TEST_COMMAND}" ]; then
      xcodebuild -project "${XCODE_PROJECT}" -scheme OvationCore \
        -destination 'platform=macOS' ${ONLY_TESTING:+"-only-testing:${ONLY_TESTING}"} \
        test 2>&1 9>&- | tee "${PURE_OUTPUT}"
    else
      bash -c "${TEST_COMMAND}" 2>&1 9>&- | tee "${PURE_OUTPUT}"
    fi
    STATUS="${PIPESTATUS[0]}"
    [ "${STATUS}" -ne 70 ] || STATUS=65
    [ -z "${HELD_FOR_APP_BUILD}" ] || release_locks
    PURE_RAN="$(run_record_counted < "${PURE_OUTPUT}" || true)"
    report_symbol_archive OvationTests < "${PURE_OUTPUT}"
    if [ "${STATUS}" -ne 0 ] && found_another_build < "${PURE_OUTPUT}"; then
      say_another_build_was_running "the pure suite was not built and nothing was tested in it"
    fi
  fi

  # THE RULE BESIDE THE SYMPTOM (ovation#373). OvationTests compiles the app's
  # sources in and has no host (ovation#164), so `@testable import Ovation` in one
  # of its files names a module nothing builds, and the compiler says only
  # "Unable to resolve module dependency: 'Ovation'", which names the symptom and
  # not the step. Twenty minutes and a full rebuild went on the wrong cause. The
  # rule is still enforced at push time by test-project-configuration.sh; this
  # says it at the moment the error appears, with the remedy rather than a
  # description of the fault (L399).
  if [ "${STATUS}" -ne 0 ] && grep -qF "Unable to resolve module dependency: 'Ovation'" "${PURE_OUTPUT}"; then
    echo "Error: an OvationTests file imports the app module, which OvationTests never builds:" >&2
    grep -oE "[^ :]*OvationTests/[^ :]+\.swift" "${PURE_OUTPUT}" | sort -u | sed 's/^/           /' >&2
    echo "       The app's code is already compiled into OvationTests," >&2
    echo "       so delete the line @testable import Ovation from that file." >&2
    echo "       OvationHostedTests is the target that imports the app." >&2
  fi

  # THE PURE SUITE HAS STOPPED READING THE PROJECT, so a regeneration may go ahead
  # (ovation#299). The hosted suite reads it under the directory build lock, which
  # a regeneration also takes, so the registration is not needed past here.
  stop_reading_the_project

  # ---------------------------------------------------------------------------
  # THE PURE SUITE IS JUDGED BY WHAT IT EXECUTED, NOT ONLY BY ITS EXIT CODE.
  #
  # ovation#106. The hosted run's count has been read back since ovation#59; the
  # pure suite, which is the overwhelming majority of the tests, was judged by exit
  # code alone. A run is judged first by the count it EXECUTED against the count
  # expected, and only then by its failures (L288). A renamed target, a changed
  # scheme, a filter, or a move to parallel workers or sharding can lose most of
  # the suite and still print a verdict, and the push gate stands on this suite
  # being green, so a half run is a gate that passed without judging the change.
  #
  # THE FLOOR IS A COMMITTED NUMBER, not zero. Refusing only an empty run would
  # catch the total loss and miss every partial one, which is the likelier and
  # quieter failure. A change that adds tests bumps the file, which is what makes
  # a DROP visible rather than a matter of somebody noticing.
  if [ "${STATUS}" -eq 0 ] && [ -n "${ONLY_TESTING}" ]; then
    # THE FLOOR IS NOT APPLIED TO ANY NARROWED RUN, the hosted one included, where
    # the pure suite did not run at all and its skip is said above.
    #
    # A NARROWED RUN IS PART OF THE SUITE BY DESIGN, so the floor cannot judge it,
    # and that is said rather than silently not done (L98, L320).
    #
    # WHAT REPLACES IT IS THE ONE THING STILL WORTH REFUSING: that the filter
    # matched SOMETHING. `-only-testing:` with a path that resolves to no tests
    # makes xcodebuild print ** TEST SUCCEEDED ** and exit 0, so a misspelled suite
    # name reads as a passing test file, which is the exact failure a hand run of
    # one file produced and this option exists to end (L98, L288).
    #
    # THE COUNT IS ONLY READ WHEN THE PURE SUITE ACTUALLY RAN. A run narrowed to
    # the hosted suite skipped it, and reading an empty output there would refuse
    # every hosted narrowed run for having matched nothing, which was true of a
    # suite nobody asked to run (L11, L530). The hosted half reads its own count.
    if [ "${ONLY_TARGET}" = "OvationTests" ]; then
      echo "==> Pure test floor NOT APPLIED: this run is narrowed to ${ONLY_TESTING}, so it runs part"
      echo "    of the suite on purpose. It must still have executed at least one test."
      if ! grep -qE 'Test run with [1-9][0-9]* test' "${PURE_OUTPUT}"; then
        echo "Error: the filter ${ONLY_TESTING} matched nothing: the run reported success and" >&2
        echo "       executed NO tests. Check the suite and test names against the source," >&2
        echo "       and note that the suite name is the TYPE's name, not its display name." >&2
        STATUS=6
      fi
    fi
  elif [ "${STATUS}" -eq 0 ] && [ -n "${TEST_COMMAND}" ] && [ -z "${OVATION_TEST_FLOOR:-}" ] \
      && [ -z "${OVATION_PURE_TESTS_ROOT:-}" ]; then
    # Said out loud rather than skipped silently, the same way the hosted skip is:
    # the runner is being measured with an injected command, which prints no count,
    # so an expected count would refuse every test of the locking. A skip nobody is
    # told about is indistinguishable from a check that passed (L98, L320).
    echo "==> Pure count check skipped: the command was injected and no floor was given."
  elif [ "${STATUS}" -eq 0 ]; then
    # THE EXPECTED COUNT IS WHAT THE BRANCH'S OWN SOURCES DECLARE (ovation#579).
    #
    # It was scripts/pure-test-floor.txt, one committed number that every branch
    # adding a test had to change, so any two such branches conflicted on it and
    # neither side's number was right (L554). On 2026-09-26 four parallel
    # batches merged one after another and each later one conflicted there,
    # paying a rebase, a regeneration and a fresh full run per merge. ovation#351
    # and ovation#346 met the same collision in the shell floor and the assertion
    # counts and answered it with a sentence in the refusal; here the number
    # itself can go, because every test already declares itself. Swift Testing
    # counts one test per `@Test` function, a parameterised one included: 1431
    # lines and 1431 executed, measured on the day this was written. So a branch
    # that adds a test adds its own line to its own file, and two branches adding
    # tests in different places touch nothing in common.
    #
    # EXACT, BOTH WAYS. FEWER executed than declared is the run that lost part of
    # itself, which is what this check exists for (L288, ovation#106). MORE is a
    # count that missed a form of test, and a count that misses tests cannot see
    # a run that loses them, so it is refused too, naming the count as the fault.
    # The floor used to refuse the run above it for the same reason (ovation#157):
    # an expectation that does not move with the suite stops being one.
    #
    # OVATION_TEST_FLOOR still gives the expected count directly, for the
    # runner's own suite.
    PURE_COUNT="$(grep -oE 'Test run with [0-9]+ test' "${PURE_OUTPUT}" \
      | grep -oE '[0-9]+' | sort -rn | head -1)"
    PURE_COUNT="${PURE_COUNT:-0}"
    if [ -n "${OVATION_TEST_FLOOR:-}" ]; then
      PURE_EXPECTED="${OVATION_TEST_FLOOR}"
      PURE_EXPECTED_IS="the floor this run was given is"
      PURE_EXPECTED_IS_ONLY="the floor this run was given is only"
      PURE_EXPECTED_ALL="of the floor this run was given"
    elif PURE_EXPECTED="$(pure_tests_declared "${PURE_TESTS_ROOT}")"; then
      PURE_EXPECTED_IS="the OvationTests target declares"
      PURE_EXPECTED_IS_ONLY="the OvationTests target declares only"
      PURE_EXPECTED_ALL="the OvationTests target declares"
    else
      PURE_EXPECTED=0
    fi
    if [ "${PURE_EXPECTED}" -eq 0 ]; then
      echo "Error: could not count the tests the OvationTests target declares, from the" >&2
      echo "       sources ${PURE_TESTS_ROOT}/project.yml lists for it. A run nothing can be" >&2
      echo "       compared to is not a green run, so this one is refused." >&2
      STATUS=7
    elif [ "${PURE_COUNT}" -lt "${PURE_EXPECTED}" ]; then
      echo "Error: the suite executed ${PURE_COUNT} tests and ${PURE_EXPECTED_IS} ${PURE_EXPECTED}." >&2
      echo "       It exited 0, so this is a run that lost part of itself and still" >&2
      echo "       reported success. Nothing about the missing tests was judged. A test" >&2
      echo "       that was declared was not built, not found, or filtered out." >&2
      STATUS=7
    elif [ "${PURE_COUNT}" -gt "${PURE_EXPECTED}" ] && [ -n "${OVATION_TEST_FLOOR:-}" ]; then
      # A FORCED COUNT IS NOT THE COUNTER'S (ovation#588). The expected number
      # was handed in, so no declared test was counted and the counter cannot be
      # the fault; the refusal names the value it was given instead (L11).
      echo "Error: the suite executed ${PURE_COUNT} tests and ${PURE_EXPECTED_IS_ONLY} ${PURE_EXPECTED}." >&2
      echo "       That number was forced with OVATION_TEST_FLOOR=${OVATION_TEST_FLOOR}, so no declared" >&2
      echo "       tests were counted for this run. Either the forced value is wrong for" >&2
      echo "       this suite or the run executed tests it was not meant to; unset it to" >&2
      echo "       compare against what the sources declare." >&2
      STATUS=7
    elif [ "${PURE_COUNT}" -gt "${PURE_EXPECTED}" ]; then
      echo "Error: the suite executed ${PURE_COUNT} tests and ${PURE_EXPECTED_IS_ONLY} ${PURE_EXPECTED}." >&2
      echo "       The run is not at fault: the count of declared tests missed some, so it" >&2
      echo "       could not see a run that lost them either. It counts lines beginning" >&2
      echo "       with @Test in the target's sources; teach pure_tests_declared in" >&2
      echo "       scripts/run-tests.sh the form it missed. There is no number to write" >&2
      echo "       down anywhere, which is the point (ovation#579)." >&2
      STATUS=7
    else
      # SAID ON THE GREEN RUN TOO, so its silence can never mean the count was
      # not judged (L98).
      echo "==> The pure suite executed all ${PURE_COUNT} tests ${PURE_EXPECTED_ALL}."
    fi
  fi
  if [ "${STATUS}" -eq 0 ] && grep -qF "${VNODE_MARKER}" "${PURE_OUTPUT}"; then
    refuse_deleted_live_store < "${PURE_OUTPUT}"
    STATUS=7
  fi
  if [ "${STATUS}" -eq 0 ] && ! judge_nan_warnings < "${PURE_OUTPUT}"; then
    STATUS=7
  fi
  rm -f "${PURE_OUTPUT}"

  [ "${STATUS}" -eq 0 ] || note_failure "the pure suite" "${STATUS}"
  SHELL_SUITES_FAILED=""
  if [ -n "${PURE_FIRST}" ] && [ "${STATUS}" -ne 0 ] && ! on_github; then
    echo "==> Shell suites NOT RUN: the pure suite failed first, and this run stops at the first failure."
  elif [ -n "${PURE_FIRST}" ]; then
    run_the_shell_suites
    SHELL_SUITES_STATUS=$?
    if [ "${SHELL_SUITES_STATUS}" -ne 0 ]; then
      note_failure "the shell suites" "${SHELL_SUITES_STATUS}"
      SHELL_SUITES_FAILED=1
      STATUS="${SHELL_SUITES_STATUS}"
    fi
  fi
  if [ "${STATUS}" -ne 0 ] && [ -z "${SHELL_SUITES_FAILED}" ] && on_github; then
    echo "==> The pure suite failed with exit ${STATUS}. On GitHub the hosted suite is asked as well, and the run still ends with that code (ovation#1230)."
    STATUS=0
  fi
  HOSTED_ASKED=""
  HOSTED_OUTPUT=""
  [ "${STATUS}" -ne 0 ] || HOSTED_ASKED=1

  # ---------------------------------------------------------------------------
  # THE HOSTED SUITE, UNDER BOTH LOCKS (ovation#271).
  #
  # ovation#59 added OvationHostedTests, which renders real SwiftUI views and
  # therefore launches the app. It is a SECOND xcodebuild invocation rather than a
  # wider scheme, because the pure suite must stay in a scheme the app is not part
  # of: a broken app cannot then fail, slow, or even be needed by the run that
  # reports on 100+ domain tests. That split is also what lets the locks wrap this
  # half alone: it is the half that orders windows front and moves key focus.
  #
  # A NARROWED RUN THAT MATCHES NOTHING PRINTS SUCCESS. `-only-testing:` with a
  # path that resolves to no tests makes xcodebuild print ** TEST SUCCEEDED ** and
  # exit 0, so a renamed target would silently stop running these while the gate
  # stayed green (L98, L288). The count is read back and a run that executed no
  # tests is refused.
  # Sourced here and not at the top: what the push gate counts as read by the
  # Xcode phase is derived from this region, and a change to how the display is
  # read is a change to whether the hosted suite runs.
  # shellcheck source=lib/display-state.sh
  require_lib "${REPO_ROOT}/scripts/lib/display-state.sh"
  . "${REPO_ROOT}/scripts/lib/display-state.sh"
  # shellcheck source=lib/screen-lock.sh
  require_lib "${REPO_ROOT}/scripts/lib/screen-lock.sh"
  . "${REPO_ROOT}/scripts/lib/screen-lock.sh"
  if [ "${STATUS}" -eq 0 ]; then
    if [ "${ONLY_TARGET}" = "OvationTests" ]; then
      # The filter is in the pure suite, so the hosted half has nothing to run and
      # NEITHER SIBLING LOCK IS TAKEN for it (ovation#271).
      if [ -n "${HELD_FOR_APP_BUILD}" ]; then
        echo "==> Hosted suite SKIPPED: this run is narrowed to ${ONLY_TESTING}, which is in the pure suite. The sibling locks it held while it built are free again."
      else
        echo "==> Hosted suite SKIPPED: this run is narrowed to ${ONLY_TESTING}, which is in the pure suite, so no sibling lock was taken."
      fi
    elif [ -n "${TEST_COMMAND}" ] && [ -z "${HOSTED_TEST_COMMAND}" ]; then
      # Said out loud rather than skipped silently: the runner is being measured
      # with an injected command, so the real hosted run would be meaningless here.
      # No lock is taken for a suite that does not run.
      echo "==> Hosted suite skipped: the pure command was injected and no hosted one was."
    elif display_is_off before; then
      # Asked before the wait for the sibling locks, so neither is taken for a
      # suite that will not run. A display found off has been woken by here, and
      # this is the one that stayed off.
      echo "==> UNMEASURED: the display is off (the power log's last display event: off at ${DISPLAY_OFF_SINCE}),"
      echo "    so the hosted suite was NOT run and neither test lock was taken (ovation#972)."
      echo "    A window opened while the display is off never finishes its animation, so the"
      echo "    suite hangs or fails for a reason that is not in the code."
    elif screen_lock_leaves_nothing; then
      # A run narrowed to a click suite on a locked screen, said by the reading,
      # and asked before the wait for the sibling locks for the same reason.
      :
    else
      wait_for_both_locks
    fi
  fi

  if [ -n "${FLOCK_FD}" ]; then
    echo "==> Holding both locks. Running the hosted suite (it launches the app)."

    # AND IF SOMETHING IS ALREADY BUILDING, IT IS BUILDING OUTSIDE THE LOCK
    # (ovation#156). The lock is voluntary: it lives in this script and in
    # build-products.sh, so any invocation that reaches xcodebuild another way goes
    # around it and neither run can tell. A rule that lives only in a comment plus
    # whoever remembers is a hope (L27).
    #
    # THIS IS THE ONE MOMENT THE QUESTION IS CHEAP AND UNAMBIGUOUS. Both locks are
    # held right now and the hosted suite has not started building yet, so any
    # xcodebuild already running belongs to nobody's lock. No polling, no
    # background watcher, and no window in which a legitimate run looks guilty.
    #
    # EXCEPT AN OVATION PURE SUITE, which takes no lock by design (ovation#271).
    # Another worktree's pure run is outside the locks legitimately, and a warning
    # that fires on the designed case is one people learn to read past (L36). It
    # is recognised by what `ps` says it is running, so a pid that cannot be read
    # is still reported rather than excused.
    #
    # IT REPORTS AND DOES NOT REFUSE. A false positive that blocked a push would be
    # a gate people learn to skip, and the honest remedy is Dan's: stop the other
    # build, or let both run and distrust the result. What it removes is the part
    # that made this invisible.
    #
    # Xcode.app itself does NOT show up here: it builds through XCBBuildService
    # rather than the xcodebuild binary, so a person working in the IDE is not
    # accused. The lister is injectable so the suite can stage the finding without
    # starting a real build (L196).
    BUILDER_LISTER="${OVATION_XCODEBUILD_LISTER:-pgrep -x xcodebuild}"
    OTHER_BUILDERS=""
    for builder in $(bash -c "${BUILDER_LISTER}" 2>/dev/null | grep -v "^$$\$"); do
      case "$(ps -o command= -p "${builder}" 2>/dev/null)" in
        *"-scheme OvationCore"*) continue ;;
      esac
      OTHER_BUILDERS="${OTHER_BUILDERS}${builder}"$'\n'
    done
    OTHER_BUILDER_COUNT="$(printf '%s' "${OTHER_BUILDERS}" | grep -c . || true)"
    if [ "${OTHER_BUILDER_COUNT}" -gt 0 ]; then
      echo "==> WARNING: ${OTHER_BUILDER_COUNT} xcodebuild process(es) are running while"
      echo "    this run holds BOTH test locks, so they were started outside them:"
      printf '%s' "${OTHER_BUILDERS}" | sed 's/^/        pid /'
      echo "    One of them landing beside the hosted suite is what the locks exist to"
      echo "    prevent (ovation#12, ovation#271). This run continues; the result it"
      echo "    reports is worth less than usual."
    fi

    # THE SCREENSHOT SUITES RUN ON EVERY RUN (ovation#383). They capture only when a
    # folder is named for them, and nothing named one, so every run and every CI run
    # executed nothing while reporting a pass: a capture that crashed the test process
    # shipped unseen, and a pane could render wrongly with no run saying so (L98, L606).
    # So a folder is always named: the caller's, or a fresh temporary one, and the
    # suites' own count assertions then hold every run. TEST_RUNNER_ is the prefix
    # xcodebuild passes into the test process; the bare name does not arrive.
    if [ -n "${OVATION_SHOT_DIR:-}" ]; then
      SHOT_DIR="${OVATION_SHOT_DIR}"
      SHOT_DIR_IS_TEMPORARY=""
      mkdir -p "${SHOT_DIR}" 2>/dev/null || true
    else
      SHOT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ovation-shots.XXXXXX")"
      SHOT_DIR_IS_TEMPORARY=1
    fi
    export TEST_RUNNER_OVATION_SHOT_DIR="${SHOT_DIR}"

    # THE HOSTED SUITE IS STARTED WITH THE LOCK'S DESCRIPTOR CLOSED (ovation#492).
    # The lock IS descriptor 9, and a numbered descriptor opened by `exec` is
    # inherited by every process started while it is held (L441). xcodebuild
    # starts many processes of its own, and one that outlived this run kept
    # Overture's lock held after the run that took it had gone: every later run on
    # this Mac, in all three apps, then waited out its timeout. `9>&-` closes it in
    # the child only, so this run still holds the lock and nothing it starts can.
    if [ -n "${HOSTED_TEST_COMMAND}" ]; then
      HOSTED_OUTPUT="$(bash -c "${HOSTED_TEST_COMMAND}" 2>&1 9>&-)"
    else
      # NARROWED IN PLACE OF THE WHOLE HOSTED TARGET, never beside it: two
      # -only-testing arguments are a union, so a filter added beside the target
      # would run the whole hosted suite while reading as one test (ovation#321).
      # HOSTED_SKIP_ARGS is split into its words on purpose: each is one
      # -skip-testing argument, and a suite name holds no space or glob.
      # shellcheck disable=SC2086
      HOSTED_OUTPUT="$(xcodebuild -project "${XCODE_PROJECT}" -scheme Ovation \
        -destination 'platform=macOS' \
        "-only-testing:${ONLY_TESTING:-OvationHostedTests}" ${HOSTED_SKIP_ARGS} test 2>&1 9>&-)"
    fi
    HOSTED_STATUS=$?
    [ "${HOSTED_STATUS}" -ne 70 ] || HOSTED_STATUS=65
    printf '%s\n' "${HOSTED_OUTPUT}"
    report_symbol_archive OvationHostedTests <<<"${HOSTED_OUTPUT}"
    SHOT_COUNT="$(find "${SHOT_DIR}" -name '*.png' -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ -n "${SHOT_DIR_IS_TEMPORARY}" ]; then
      echo "==> ${SHOT_COUNT} screenshots captured, in a temporary folder removed now; set OVATION_SHOT_DIR to keep them."
      rm -rf "${SHOT_DIR}"
    else
      echo "==> ${SHOT_COUNT} screenshots captured into ${SHOT_DIR}."
    fi

    if display_is_off after; then
      # The suite's own verdict is set aside, passing or failing: neither was
      # measured. What it did to this Mac is still judged.
      echo "==> UNMEASURED: the display was off when the hosted suite ended (the power log's last"
      echo "    display event: off at ${DISPLAY_OFF_SINCE}). What the suite reported, exit ${HOSTED_STATUS}, is not a"
      echo "    measurement of the code: a window opened while the display is off never finishes"
      echo "    its animation (ovation#972)."
      if grep -qF "${VNODE_MARKER}" <<<"${HOSTED_OUTPUT}"; then
        refuse_deleted_live_store <<<"${HOSTED_OUTPUT}"
        STATUS=7
      fi
    elif [ "${HOSTED_STATUS}" -ne 0 ]; then
      STATUS="${HOSTED_STATUS}"
      if found_another_build <<< "${HOSTED_OUTPUT}"; then
        say_another_build_was_running "the hosted suite was not built and nothing was tested in it"
      fi
    # A HERE STRING, NOT A PIPE (ovation#241). This asked
    # `printf ... | grep -qE ...`, and under the `set -o pipefail` at the top of
    # this file that is a false failure waiting for a big enough output:
    # `grep -q` exits at the first match and closes the pipe, `printf` is killed
    # writing the rest, and the pipeline takes printf's status, so the negation
    # reports "executed NO tests" about a run that executed plenty (L183).
    #
    # Measured 2026-09-12 on CI: one of two identical jobs failed with
    # `printf: write error: Broken pipe` straight after `** TEST SUCCEEDED **`
    # and a hosted run of 26 tests. A here string is a file rather than a pipe,
    # so there is no producer left to kill.
    elif ! grep -qE 'Test run with [1-9][0-9]* test' <<<"${HOSTED_OUTPUT}"; then
      if [ -n "${ONLY_TESTING}" ]; then
        echo "Error: the filter ${ONLY_TESTING} matched nothing: the run reported success and" >&2
        echo "       executed NO tests. Check the suite and test names against the source." >&2
      else
        echo "Error: the hosted run reported success and executed NO tests." >&2
        echo "       A -only-testing: path that matches nothing does exactly this." >&2
        echo "       Nothing about the launch surface was verified." >&2
      fi
      STATUS=6
    elif grep -qF "${VNODE_MARKER}" <<<"${HOSTED_OUTPUT}"; then
      refuse_deleted_live_store <<<"${HOSTED_OUTPUT}"
      STATUS=7
    elif ! judge_nan_warnings <<<"${HOSTED_OUTPUT}"; then
      STATUS=7
    fi

    # LET GO THE MOMENT THE HOSTED SUITE IS DONE, rather than at exit: the live
    # data compare below needs neither lock, and a sibling should not wait on it
    # (L366). The trap still covers every path that never reaches this line.
    release_locks
  fi

  if [ -n "${HOSTED_ASKED}" ] && [ "${STATUS}" -ne 0 ]; then
    if grep -qE 'Test run with [1-9][0-9]* test' <<< "${HOSTED_OUTPUT}"; then
      note_failure "the hosted suite" "${STATUS}"
    elif [ "${WAIT_OUTCOME:-}" = gave-up ]; then
      note_failure "the wait for the test locks, so the hosted suite never started" "${STATUS}"
    else
      note_failure "the hosted suite, which reported no test run" "${STATUS}"
    fi
  fi
  [ "${FIRST_FAILURE}" -eq 0 ] || STATUS="${FIRST_FAILURE}"
fi

# The other end of the bracket. A run that wrote to live data FAILS, whatever
# the tests said, because a green suite that reached Dan's store is the worst of
# both.
#
# THE GUARD'S OWN VERDICTS, READ BY CODE (L11). 0 is untouched. 3 is a change the
# installed app explains, Dan's own use of Ovation during the run, which passes
# with the guard's note above it (ovation#591): on 2026-09-27 it failed two
# pushes for nothing else. 2 measured nothing and keeps CANNOT MEASURE's code.
# Anything else, 1 above all, is a leak.
if [ -n "${LIVE_DATA_FINGERPRINT}" ]; then
  "${LIVE_DATA_GUARD}" compare "${LIVE_DATA_FINGERPRINT}"
  case $? in
    0|3) ;;
    2) [ "${STATUS}" -eq 0 ] && STATUS=2 ;;
    *) [ "${STATUS}" -eq 0 ] && STATUS=7 ;;
  esac
  rm -f "${LIVE_DATA_FINGERPRINT}"
elif [ -n "${LIVE_DATA_UNMEASURED}" ]; then
  # Never overwrites a real failure, and never reads as a pass (ovation#581).
  echo "Error: the live data guard could not measure this run, so whether it wrote" >&2
  echo "       to Dan's live data is not known. That is not a pass." >&2
  printf '       %s\n' "${LIVE_DATA_UNMEASURED}" >&2
  [ "${STATUS}" -eq 0 ] && STATUS=2
fi

# The other end of the preference domain bracket (ovation#263).
if [ -n "${DOMAINS_BRACKETED}" ]; then
  if [ -n "${DOMAINS_UNMEASURED}" ] || ! DOMAINS_AFTER="$(test_domains)"; then
    # A run whose list could not be read is not a run that left nothing behind,
    # and it keeps CANNOT MEASURE's own code rather than reading as a failure or
    # a pass (L11, L98). It never overwrites a real failure.
    echo "Error: could not list this Mac's preference domains (${DOMAINS_COMMAND})," >&2
    echo "       so whether this run left an ovation.tests. domain behind was not measured." >&2
    [ "${STATUS}" -eq 0 ] && STATUS=2
  else
    DOMAINS_LEFT="$(comm -13 <(printf '%s\n' "${DOMAINS_BEFORE}" | sed '/^$/d') \
                             <(printf '%s\n' "${DOMAINS_AFTER}" | sed '/^$/d'))"
    if [ -n "${DOMAINS_LEFT}" ]; then
      left_count="$(count_lines "${DOMAINS_LEFT}")"
      echo "Error: this run left ${left_count} ovation.tests. preference domain(s) on this Mac:" >&2
      printf '%s\n' "${DOMAINS_LEFT}" | sed -n '1,10p' | sed 's/^/    /' >&2
      [ "${left_count}" -gt 10 ] && echo "    and $((left_count - 10)) more" >&2
      echo "       A test made a UserDefaults suite by name and did not remove it. Use" >&2
      echo "       ThrowawayDefaults, which keeps its settings out of ~/Library/Preferences." >&2
      echo "       If another checkout was running tests from before ovation#263 at the" >&2
      echo "       same time, it made them instead, and this run is not at fault." >&2
      [ "${STATUS}" -eq 0 ] && STATUS=7
    else
      echo "==> No ovation.tests. preference domain was left behind ($(count_lines "${DOMAINS_BEFORE}") before, $(count_lines "${DOMAINS_AFTER}") after)."
    fi
  fi
fi

# A DISPLAY THAT WAS OFF ENDS THE RUN UNMEASURED, with its own code (ovation#972).
# It never overwrites a real failure: a red shell or pure suite, a leak into live
# data and a preference domain left behind have each set their own code by here.
#
# THE CODE IS ONE THING AND WHAT THE END SAYS IS ANOTHER. The run ends with one
# code, the first of a failure, the display's 8 and the shell suites' 2. Every
# part that was not measured is still said here whichever of them that is, and
# the display's lines claim that nothing else went wrong only when nothing did:
# a reader of the end of a run takes what it does not mention as measured.
FAILED_WITH="${STATUS}"
if [ -n "${DISPLAY_OFF}" ]; then
  if [ "${FAILED_WITH}" -eq 0 ]; then
    DISPLAY_VERDICT="==> The run is UNMEASURED:"
  else
    DISPLAY_VERDICT="==> ALSO UNMEASURED:"
  fi
  if [ "${DISPLAY_OFF}" = before ] && [ -n "${DISPLAY_WAKE_TRIED}" ]; then
    echo "${DISPLAY_VERDICT} the display was off and stayed off after the runner tried to wake it, so the hosted suite did not run." >&2
  elif [ "${DISPLAY_OFF}" = before ]; then
    echo "${DISPLAY_VERDICT} the display was off, so the hosted suite did not run." >&2
  else
    echo "${DISPLAY_VERDICT} the display was off by the time the hosted suite ended." >&2
    if [ -n "${DISPLAY_HELD}" ]; then
      echo "    The runner asked macOS to keep the display on for the run, and the power log says it went off all the same." >&2
    fi
  fi
  if [ "${FAILED_WITH}" -ne 0 ]; then
    echo "    The run had already failed with exit ${FAILED_WITH}, and that stands." >&2
  else
    if [ -n "${SHELL_UNMEASURED}" ]; then
      echo "    That is not a pass and not a failure. Nothing in the run failed, and the shell suites could not all measure either (below)." >&2
    else
      echo "    That is not a pass and not a failure. Nothing else in the run failed." >&2
    fi
    echo "    Run this again once the display is on." >&2
    STATUS=8
  fi
fi

# A SHELL SUITE THAT COULD NOT MEASURE ENDS THE RUN NON-ZERO, at the END rather
# than where it was found (ovation#139). It keeps its own code, 2, so a caller
# can tell "something is broken" from "something went unchecked", which is the
# distinction the suites themselves went to trouble to draw and which this
# runner used to collapse (L11, L260). It never overwrites a real failure, nor
# the display's code, and it is said beside either.
if [ -n "${SHELL_UNMEASURED}" ]; then
  if [ "${STATUS}" -eq 0 ]; then
    echo "==> The run is CANNOT MEASURE: every suite that could run passed, and at" >&2
    echo "    least one could not measure. Nothing is known about what it covers." >&2
    STATUS=2
  elif [ "${FAILED_WITH}" -eq 0 ]; then
    echo "==> AND CANNOT MEASURE: every shell suite that could run passed, and at least" >&2
    echo "    one could not measure. Nothing is known about what it covers. The run" >&2
    echo "    still ends with the display's code, ${STATUS}." >&2
  else
    echo "==> ALSO CANNOT MEASURE: at least one shell suite could not measure. Nothing" >&2
    echo "    is known about what it covers. The run still ends with its failure, exit ${STATUS}." >&2
  fi
fi

# THE CLICK TESTS A LOCKED SCREEN LEFT OUT END THE RUN WITH 9 (ovation#922), the
# last of the codes: a failure, the display's 8 and the shell suites' 2 each keep
# theirs, since the push gate refuses on every one of them and lets some 9s
# through. Said whichever code the run ends with.
if [ -n "${CLICKS_UNMEASURED}" ]; then
  if [ "${STATUS}" -eq 0 ]; then
    echo "==> The click tests are NOT MEASURED: the screen was locked, so ${CLICKS_UNMEASURED} did not run." >&2
    echo "    That is not a pass and not a failure. Everything else that ran passed." >&2
    echo "    Run them again on an unlocked screen." >&2
    STATUS=9
  else
    echo "==> ALSO NOT MEASURED: the click tests, ${CLICKS_UNMEASURED}, which did not run because the" >&2
    echo "    screen was locked. The run still ends with exit ${STATUS}." >&2
  fi
fi

if [ -n "${FAILURES}" ]; then
  echo "==> FAILED: ${FAILURES}. The run ends with the first failure's code, ${FIRST_FAILURE}." >&2
fi

# Judge by the EXIT CODE, never by a line of output: a tool's final line is
# routinely a different measurement than its verdict, and usually the more
# reassuring of the two (L184).
exit "${STATUS}"
