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
# AND THAT IS NOW THE HOSTED SUITE ALONE, MEASURED RATHER THAN INHERITED
# (ovation#271). ovation#12 decided HOW to share the siblings' locks, never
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
# taken, in the same fixed order, around the hosted suite only. The lock does not
# make that Overture test safe from focus changes in general (anything taking
# focus trips it, which is overture#3876's to fix); it stops Ovation being one.
#
# HOW TO RUN IT, AND HOW TO RUN ONE SUITE (ovation#321):
#
#     scripts/run-tests.sh
#         Everything: the shell suites, then the pure Swift suite, then the hosted
#         suite under both sibling locks.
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
#         (ovation#515, beside the project check below).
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
. "$(dirname "${BASH_SOURCE[0]}")/lib/require.sh" 2>/dev/null || { echo "REFUSED: scripts/lib/require.sh is missing, so nothing was checked." >&2; exit 2; }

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
# RUNS (ovation#1157). Something on this machine keeps writing core.hooksPath as
# an absolute path into the main checkout while a worktree is made
# (ovation#1145), and the push gate refused every push until somebody set it
# back. The check's own --repair takes exactly the form the gate refuses and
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
# stamp fell inside that test's span). So each refused warning is named by the last
# test that had started before it, by its display name when it has one and by its
# function when it has none, which Swift Testing prints unquoted. The stack, printed
# because the run asks for it (CG_NUMERICS_SHOW_BACKTRACE, below), is what names
# the code, and each warning is judged by its own stack.
#
# ONE STACK IS LET THROUGH, AND SAID (Dan, 2026-10-08, option C on #702): a stack
# lying wholly inside PDFKit's own background tile renderer. CI met the warning in
# about one run in four, only on the macOS runner image 20260828.587, every time
# with PDFKit's tile pool (`PDFTilePool _renderTileForRequest:`) drawing a tile of
# the review sheet's page (`PDFPage drawWithBox:toContext:`) through a transform it
# had computed itself, on one of its own dispatch worker threads, with no Ovation
# frame anywhere; the values Ovation hands the page view are constants. It never
# happened on this Mac in about 150 captures, so no change here can be seen to
# fix it, and refusing it would make CI red for a fault in Apple's framework.
#
# WHAT STILL REFUSES, so the exemption is no broader than its reason (L324, L362):
# a warning with ANY frame naming Ovation, whatever else is on the stack; ANY frame
# that is not Apple's PDF and drawing code or its worker thread plumbing; a stack
# that does not run from a dispatch worker through the tile pool to the page's
# draw; and a warning with no readable stack at all, which is what a run without
# the variable, or an output that cut the stack off, looks like. Unreadable is a
# refusal, never a pass (L42).
NAN_MARKER="passed an invalid numeric value (NaN"
# Reads a run's output; prints one line per refused warning, "<test>\t<why>", and
# a last line "LET_THROUGH\t<count>".
nan_warnings_judged() {
  awk -v marker="${NAN_MARKER}" '
    function judge() {
      if (!open) return
      open = 0
      if (frames == 0) why = "no readable stack"
      else if (ovation) why = "an Ovation frame on its stack"
      else if (!(tile && draw && worker)) why = "a stack outside PDFKit'"'"'s tile renderer"
      else if (stranger) why = "a frame outside PDFKit'"'"'s tile renderer"
      else { let_through++; return }
      print (owner == "" ? "(no test had started)" : owner) "\t" why
    }
    index($0, marker) {
      judge(); open = 1; header = 0; frames = 0; ovation = 0; tile = 0; draw = 0; worker = 0; stranger = 0
      owner = last; next
    }
    open && !header && frames == 0 && index($0, "] Backtrace:") { header = 1; next }
    open && header && /^[ \t]*</ {
      rest = $0
      while (match(rest, /<[^>]*>/)) {
        frame = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
        frames++
        if (frame ~ /Ovation/) ovation = 1
        # EVERY FRAME MUST BE PDFKIT, COREGRAPHICS OR THE SYSTEM WORKER THREAD
        # PLUMBING, by name with the offset stripped, or the stack belongs to
        # other code: the 50 warnings measured on run 37862426891 all match this.
        sym = substr(frame, 2, length(frame) - 2); sub(/\+[0-9]+$/, "", sym)
        if (sym !~ /^([-+]\[PDF[A-Za-z]* .*\]|__[0-9]+[-+]\[PDF[A-Za-z]* .*\]_block_invoke(_[0-9]+)?|CG[A-Za-z]+|pdf_[A-Za-z0-9_.]+|op_[A-Za-z0-9_.]+|_ZN12_GLOBAL__N_1[0-9]+transform_is_valid.*|_dispatch_[A-Za-z0-9_]+|_pthread_[A-Za-z0-9_]+|start_wqthread)$/) stranger = 1
        if (index(frame, "PDFTilePool _renderTileForRequest:")) tile = 1
        if (index(frame, "PDFPage drawWithBox:toContext:")) draw = 1
        if (index(frame, "start_wqthread")) worker = 1
      }
      next
    }
    { judge() }
    match($0, /Test "[^"]*" started\.$/) { last = substr($0, RSTART + 6, RLENGTH - 16); next }
    match($0, /Test [A-Za-z_][A-Za-z0-9_]*\([^)]*\) started\.$/) { last = substr($0, RSTART + 5, RLENGTH - 14) }
    END { judge(); print "LET_THROUGH\t" (let_through + 0) }
  '
}
# Judges a run's output on standard input. Returns 1 when the run must be refused,
# after saying why; says how many warnings it let through when it let any.
judge_nan_warnings() {
  local judged refused let_through
  judged="$(nan_warnings_judged)"
  refused="$(grep -v '^LET_THROUGH' <<<"${judged}")"
  let_through="$(awk -F'\t' '/^LET_THROUGH/ { print $2 }' <<<"${judged}")"
  if [ -n "${refused}" ]; then
    # NOT QUOTING THE MARKER, so this refusal is never itself read as a warning by
    # anything that judges this run's output afterwards (L245).
    echo "Error: a test handed CoreGraphics a value that is not a number (its own" >&2
    echo "       NaN warning). Every case can pass while this happens, so the run is" >&2
    echo "       refused. The stack CoreGraphics printed is in the output above. It" >&2
    echo "       happened during:" >&2
    awk -F'\t' '{ print "           " $1 ": " $2 }' <<<"${refused}" | sort -u >&2
    return 1
  fi
  if [ "${let_through:-0}" -gt 0 ]; then
    echo "==> ${let_through} CoreGraphics NaN warning(s) let through: each stack lies wholly in"
    echo "    PDFKit's own tile renderer, with no Ovation frame (ovation#647, see run-tests.sh)."
  fi
  return 0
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
  # A registration left standing would refuse every regeneration of this tree
  # until a later one noticed this pid was gone (ovation#299).
  if [ -n "${PROJECT_READER_PID}" ]; then
    xcode_project_read_end "${XCODE_PROJECT}" "${PROJECT_READER_PID}"
    PROJECT_READER_PID=""
  fi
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
# So EXIT keeps the cleanup, and INT and TERM release and then EXIT with the
# conventional status, 128 plus the signal, so a caller can tell a stopped run
# from a red one. The EXIT trap runs again on the way out and finds nothing held.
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
release_on_the_way_out() {
  release_locks
  if [ -n "${DISPLAY_HOLD_PID:-}" ]; then
    display_release
  fi
}
trap release_on_the_way_out EXIT
trap 'release_on_the_way_out; exit 130' INT
trap 'release_on_the_way_out; exit 143' TERM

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

# WHICH SHELL SUITES, and it is CI's question, never Dan's (ovation#161, Dan's
# decision 2026-09-23). The shell suites ran three times per push: the macOS
# shell job, the Linux one, and again inside the macOS build job. They now run
# ONCE on Linux, and the macOS build job runs only the suites that cannot measure
# anywhere else, which today are the four that read a built product or
# xcodebuild's settings.
#
# A SUITE DECLARES THAT ITSELF, with the line `# ovation-runs-on: macos`, so the
# set is derived from the suites rather than listed in the workflow or here, where
# a new one would be missing until somebody remembered (L41, L96). And the Linux
# run REFUSES a suite that could not measure and carries no marker: without that,
# a new suite that needs a Mac would answer CANNOT MEASURE on Linux, be skipped by
# the macOS job, and be measured by CI nowhere, with every run still green (L98).
#
#     (unset)       every suite: the push gate on Dan's Mac, unchanged
#     macos-only    only suites carrying the marker, for the macOS build job
#     must-measure  every suite, and an unmarked CANNOT MEASURE fails the run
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

if [ -n "${ONLY_TESTING}" ]; then
  # A NARROWED RUN IS ABOUT ONE SWIFT SUITE, and the shell suites take minutes and
  # answer a different question. Said in one line rather than simply not happening,
  # because a skip nobody is told about reads as a check that passed (L98, L320).
  echo "==> Shell suites SKIPPED: this run is narrowed to ${ONLY_TESTING}, so only that Swift suite runs. Run scripts/run-tests.sh with no argument for the whole gate."
elif [ -n "${UNLOCKED_COMMAND}" ]; then
  bash -c "${UNLOCKED_COMMAND}" || exit $?
else
  echo "==> Running the shell suites (no lock needed)"
  suites_ran=0
  suites_passed=0
  failed_status=0
  failed_names=""
  unmeasured_names=""
  unmarked_unmeasured=""
  left_to_linux=0
  for s in "${SUITE_DIR}"/test-*.sh; do
    [ -x "$s" ] || continue
    if [ "${SHELL_SUITES_MODE}" = "macos-only" ] && ! suite_needs_a_mac "$s"; then
      left_to_linux=$((left_to_linux+1))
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
    echo "==> $(basename "$s")"
    "$s"
    suite_status=$?
    suite_name="$(basename "$s")"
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
      exit 7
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
    exit "${failed_status}"
  fi

  # The floor is checked only when nothing FAILED, because a failure breaks out
  # of the loop and the short count is then a consequence of the failure rather
  # than a fact about the tree. Reporting both would name the wrong cause (L11).
  if [ "${SHELL_SUITES_MODE}" = "macos-only" ]; then
    # THE FLOOR COUNTS EVERY SUITE, and this run is deliberately a subset of them.
    # The Linux job runs them all and holds the count; said rather than skipped
    # silently, for the reason the injected directory case below gives (L98).
    echo "==> Shell suite count check left to the Linux job: this run is the macOS subset (ovation#161)."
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
      exit 7
    elif [ "${suites_ran}" -lt "${SUITE_FLOOR}" ]; then
      echo "Error: the shell suites ran ${suites_ran} of a floor of ${SUITE_FLOOR}." >&2
      echo "       Suites are found by glob and skipped when not executable, so" >&2
      echo "       this is a suite that lost its executable bit, was renamed, or" >&2
      echo "       was deleted. Nothing about the missing ones was judged." >&2
      echo "       If suites were deliberately removed, lower ${SHELL_FLOOR_FILE}." >&2
      exit 7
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
      exit 7
    fi
  fi

  # Carried to the exit rather than acted on here. It is not a reason to skip
  # xcodebuild, and it IS a reason for the run to end non-zero.
  [ -n "${unmeasured_names}" ] && SHELL_UNMEASURED=1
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
  # PHASE TWO. The pure suite runs without waiting for the siblings, and only the
  # hosted suite takes their locks (ovation#271, measured; see the header).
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
  # outside the directory build lock since ovation#271, so that lock no longer
  # tells a regeneration whether anything is reading the project. The same call
  # that makes sure a project exists registers this run against it, and a
  # regeneration refuses by name while the registration stands. Nothing a sibling
  # does can hold it, so the pure suite still never waits behind one.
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
      regen_started="$(date +%s)"
      regen_announced=0
      regen_refused=""
      while :; do
        regen_left=$(( TIMEOUT - ($(date +%s) - regen_started) ))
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
        regen_elapsed=$(( $(date +%s) - regen_started ))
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
        sleep "${POLL}"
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
  # lines beginning `@Test` in the Swift files under each source path of the
  # OvationTests target, less those in the files it excludes. FAILS rather than
  # answering 0 when the target, a source path, or a read cannot be had, because
  # an unreadable count and an empty suite are different facts (L98, L215).
  PURE_TEST_DECLARATION='^[[:space:]]*@Test([^A-Za-z0-9_]|$)'
  declared_in() {
    local found
    found="$(grep -rhE --include='*.swift' "${PURE_TEST_DECLARATION}" "$1" 2>/dev/null)"
    [ $? -le 1 ] || return 1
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

  if [ "${ONLY_TARGET}" = "OvationTests" ]; then
    APP_BUILD_REASON=""
    LEFT_OUT="$(pure_target_left_out)"
    if [ -z "${LEFT_OUT}" ]; then
      APP_BUILD_REASON="this run could not read which files the pure target leaves out from ${APP_CHANGES_ROOT}/project.yml, so it cannot tell whether OvationApp.swift changed"
    elif ! APP_BASE_COMMIT="$(git -C "${APP_CHANGES_ROOT}" merge-base HEAD "${APP_CHANGES_BASE}" 2>/dev/null)" \
        || [ -z "${APP_BASE_COMMIT}" ]; then
      APP_BUILD_REASON="this run could not compare the files the pure target leaves out with ${APP_CHANGES_BASE}, which this checkout has no common commit with"
    else
      LEFT_OUT_ARGS=()
      while IFS= read -r left_out_path; do
        [ -n "${left_out_path}" ] && LEFT_OUT_ARGS+=("${left_out_path}")
      done <<< "${LEFT_OUT}"
      APP_GIT_OK=1
      APP_CHANGED="$(git -C "${APP_CHANGES_ROOT}" diff --name-only "${APP_BASE_COMMIT}" -- "${LEFT_OUT_ARGS[@]}" 2>/dev/null)" || APP_GIT_OK="" # never empty: LEFT_OUT was checked non empty above
      APP_UNTRACKED="$(git -C "${APP_CHANGES_ROOT}" ls-files --others --exclude-standard -- "${LEFT_OUT_ARGS[@]}" 2>/dev/null)" || APP_GIT_OK="" # never empty: LEFT_OUT was checked non empty above
      if [ -z "${APP_GIT_OK}" ]; then
        APP_BUILD_REASON="this run could not compare the files the pure target leaves out with ${APP_CHANGES_BASE}, because git failed to"
      else
        APP_CHANGED="$(printf '%s\n%s\n' "${APP_CHANGED}" "${APP_UNTRACKED}" | sed '/^$/d' | sort -u | tr '\n' ' ')"
        if [ -n "${APP_CHANGED}" ]; then
          APP_BUILD_REASON="${APP_CHANGED% } differs from ${APP_CHANGES_BASE}, and the pure target never compiles it"
        fi
      fi
    fi

    if [ -z "${APP_BUILD_REASON}" ]; then
      echo "==> App build not needed: nothing the pure target leaves out ($(printf '%s' "${LEFT_OUT}" | tr '\n' ' ' | sed 's/ $//')) differs from ${APP_CHANGES_BASE} (ovation#515)."
    elif [ -n "${TEST_COMMAND}" ] && [ -z "${APP_BUILD_COMMAND}" ]; then
      # Said out loud rather than skipped silently, as the hosted skip is: the
      # runner is being measured with an injected command, and a real app build
      # beside it would be the slow and real thing that seam exists to avoid.
      echo "==> App build skipped: the pure command was injected and no app build was. It would have built because ${APP_BUILD_REASON}."
    else
      echo "==> Building the app (Debug) before this narrowed run (ovation#515): ${APP_BUILD_REASON}."
      if [ -n "${APP_BUILD_COMMAND}" ]; then
        bash -c "${APP_BUILD_COMMAND}"
      else
        "${REPO_ROOT}/scripts/lib/build-one-configuration.sh" Debug
      fi
      APP_BUILD_STATUS=$?
      if [ "${APP_BUILD_STATUS}" -ne 0 ]; then
        echo "Error: the app did not build (exit ${APP_BUILD_STATUS}), and the pure target never compiles OvationApp.swift," >&2
        echo "       so ${ONLY_TESTING} was not run: it would have passed over an app that cannot" >&2
        echo "       build, which the push gate then refuses. Fix the build error above and run the" >&2
        echo "       same command again; scripts/build-products.sh builds both configurations." >&2
        exit "${APP_BUILD_STATUS}"
      fi
    fi
  fi

  if [ ! -x "${FLOCK_BIN}" ]; then
    echo "Error: flock was not found at ${FLOCK_BIN}." >&2
    echo "       Ovation's test runner takes Overture's lock, which uses it." >&2
    echo "       Install it with: brew install flock" >&2
    echo "       Refusing to run the tests without excluding the sibling apps." >&2
    exit 2
  fi

  # BOTH LOCKS, TAKEN WITHOUT EVER HOLDING ONE WHILE WAITING FOR THE OTHER.
  #
  # The first version took Downbeat's, then waited on Overture's. On its first real
  # use it sat there for four minutes, and for all of that time DOWNBEAT could not
  # run either: blocked by Overture, through Ovation, a coupling nobody chose and
  # which neither sibling can see or diagnose.
  #
  # So the second is tried WITHOUT BLOCKING, and if it is not free the first is
  # RELEASED before waiting and trying again. Ovation waits for both and holds
  # neither while waiting. The fixed order still stands for the acquisition itself,
  # and since nothing is ever held across a wait there is nothing to deadlock on.
  # WHO HOLDS IT, AND HOW LONG THIS WILL WAIT (ovation#22). It printed the two
  # paths and nothing else, so a person watching a push sit here could not tell a
  # busy sibling from a stuck lock, and a wait that cannot be told apart from a
  # hang is the worse of the two (L110). Both holders are knowable: Downbeat's
  # lock directory carries an owner file, which Ovation writes for its own runs,
  # and the file lock can be attributed by asking which process holds it.
  # ovation#202. Taking it and describing its holder live in lib/dir-lock.sh,
  # because the regenerator now takes the same lock and a second copy of the
  # owner line's format would drift into a refusal naming nobody (L370).
  # shellcheck source=lib/dir-lock.sh
  require_lib "${REPO_ROOT}/scripts/lib/dir-lock.sh"
  . "${REPO_ROOT}/scripts/lib/dir-lock.sh"
  describe_dir_holder() { dir_lock_describe "${DIR_LOCK}"; }
  # downbeat#524. The order waiters on that lock are served in, which all three
  # apps share, so it lives in one library beside Downbeat's and Overture's copies
  # of the same protocol.
  # shellcheck source=lib/lock-queue.sh
  require_lib "${REPO_ROOT}/scripts/lib/lock-queue.sh"
  . "${REPO_ROOT}/scripts/lib/lock-queue.sh"
  # ovation#433. ONE HOLDER IS ONE HOLDER HOWEVER MANY DESCRIPTORS ITS CHILDREN
  # INHERIT, which lives in lib/file-lock.sh with the measurement behind it. It
  # was four lines here and `lsof -t` answered with the holder and every child it
  # had started, so the words changed on almost every poll and the count below
  # read one holder as several (L441).
  # shellcheck source=lib/file-lock.sh
  require_lib "${REPO_ROOT}/scripts/lib/file-lock.sh"
  . "${REPO_ROOT}/scripts/lib/file-lock.sh"
  describe_file_holder() { file_lock_describe "${FILE_LOCK}"; }

  # ---------------------------------------------------------------------------
  # BRACKET THE RUN AGAINST LIVE DATA (ovation#58, plan 1.9).
  #
  # Taken BEFORE the pure suite, which now runs outside the locks, so the bracket
  # still spans everything that builds and tests (ovation#271).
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
        test 2>&1 | tee "${PURE_OUTPUT}"
    else
      bash -c "${TEST_COMMAND}" 2>&1 | tee "${PURE_OUTPUT}"
    fi
    STATUS="${PIPESTATUS[0]}"
    report_symbol_archive OvationTests < "${PURE_OUTPUT}"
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
  xcode_project_read_end "${XCODE_PROJECT}" "${PROJECT_READER_PID}"
  PROJECT_READER_PID=""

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

  # ---------------------------------------------------------------------------
  # THE HOSTED SUITE, AND ONLY THE HOSTED SUITE, UNDER BOTH LOCKS (ovation#271).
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
      # NEITHER SIBLING LOCK IS TAKEN for it: the pure suite takes none by design
      # (ovation#271), and a narrowed run that queued behind another app's build
      # for a suite it is not running would be the cheap path made expensive (L378).
      echo "==> Hosted suite SKIPPED: this run is narrowed to ${ONLY_TESTING}, which is in the pure suite, so no sibling lock was taken."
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
      # WHO WENT AHEAD, AND A RECORD OF EVERY WAIT (ovation#236).
      #
      # Measured 2026-09-11: a run waited over eleven minutes behind seven back to
      # back Overture runs, then gave up naming two paths, which reads as Ovation's
      # fault and cannot tell a queue of busy siblings from one lock a dead run left
      # behind (L11, L148). And the wait was printed and lost, so how often and how
      # long this happens was unknown.
      #
      # So the holders are noted on every poll and a CHANGE of holder counts as one
      # more run that went ahead; giving up names them and the count; a wait that
      # succeeds says what it cost; and every attempt, a wait of nothing included,
      # is one line in a record the next wait quotes back (L46).
      #
      # THE RECORD IS WRITTEN BY REAL RUNS ONLY, through the one rule every durable
      # record in this repository asks, lib/durable-record.sh (ovation#368). A run
      # with injected commands is staged, and writes nothing, WHOEVER NAMED A
      # RECORD, unless it declares with OVATION_LOCK_WAIT_RECORD_STAGED that the
      # staging is what it measures, which only this runner's own suite does. It
      # used to take a named path whatever else was true, the shape that put staged
      # browser faults into the record CI carries to the tracker (ovation#366): a
      # name set for a whole job reaches every suite beneath it (L2, L439).
      #
      # A rule that refuses prints nothing, so the record is then simply not
      # written, and that is said rather than taken for a quiet run (L11).
      # shellcheck source=lib/durable-record.sh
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
        # A DIRECTORY LOCK HOLDER IS THE DIRECTORY IT MADE, NOT ITS DESCRIPTION
        # (ovation#303). Every change in the words used to count as one more run,
        # and the words change twice in a hold nobody else took: a holder is
        # unnamed between its mkdir and its owner line, and again while the lock
        # is being removed. On a busy machine a look landed in that moment often
        # enough to make one holder read as two, and the runner's own suite
        # failed on it. So a new holder is a new directory, or a different NAMED
        # owner in the same one, which is how a lock handed over faster than one
        # poll still counts when the filesystem reuses the inode number. An
        # unnamed moment is never a holder of its own. The one way this misleads
        # is two holders that never name themselves, back to back in one poll,
        # on a reused inode number, which can only undercount.
        d_id="$(dir_lock_identity "${DIR_LOCK}")"
        d_owner="$(dir_lock_owner "${DIR_LOCK}")"
        d="$(dir_lock_words "${DIR_LOCK}" "${d_owner}")"
        f="$(describe_file_holder)"
        # A FILE LOCK HOLDER IS ITS LOWEST PID, NOT THE WHOLE LIST. Every process
        # holding the descriptor is listed, and a real Overture run starts and
        # ends children the whole time it holds the lock, so the list changed on
        # almost every poll and one run counted as six. The process that TOOK the
        # lock started first and lives as long as the hold, so it is the lowest
        # pid in the list. Measured 2026-09-13: flock and its bash stayed put while
        # a third pid changed on every sample. The one way this misleads is the
        # system's pids wrapping round mid wait, which can only overcount.
        f_id="$(printf '%s' "${f}" | grep -oE '[0-9]+ \(' | grep -oE '[0-9]+' | sort -n | head -1)"
        # "free" is nobody, and so is a file lock whose holder cannot be seen: a
        # count must only ever be of holders this run actually observed.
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
      # Who this run is queued behind, in words true of both kinds of arrival
      # (ovation#598): a merge verification that arrived later is not an
      # "earlier run".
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
      record_wait() {
        [ -n "${WAIT_LOG}" ] || return 0
        mkdir -p "$(dirname "${WAIT_LOG}")" 2>/dev/null || true
        # Said, not swallowed, but never a reason to fail a run somebody is waiting
        # on: the record is a measurement of the queue, not part of the verdict.
        printf '%s\t%s\t%s\t%s\n' "${wait_started}" "${waited_for}" "${WAIT_OUTCOME}" \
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
      # ELAPSED IS REAL TIME, NOT A COUNT OF ITERATIONS. It was `elapsed=$((elapsed+1))`
      # against a timeout in seconds, which measures iterations and is only the same
      # number while the poll interval happens to be one second, so any change to the
      # interval silently rescaled the deadline (L226).
      wait_started="$(date +%s)"
      announced=0
      # IN ARRIVAL ORDER (downbeat#524). Every waiter on Downbeat's lock used to
      # retry on its own timer and whoever looked first after a release won, so a
      # run could wait out its whole deadline while newer ones kept taking it: on
      # 2026-09-24 a Downbeat push failed that way having run nothing. The queue
      # beside the lock says whose turn it is, and the protocol is written in
      # lib/lock-queue.sh. mkdir is still the only thing that keeps two suites
      # apart, which is why a join that fails just waits the old way, and says so.
      #
      # JOINED HERE AND NOT EARLIER, deliberately. A narrowed run regenerates the
      # project above, through regenerate-xcode-project.sh, which takes this same
      # lock through this same queue; a ticket held by this run by then would be a
      # live earlier waiter the regeneration refuses behind, and this run would
      # wait on its own child until its deadline (test-run-tests.sh case 524c).
      #
      # A MERGE VERIFICATION JOINS AS A PRIORITY WAITER (ovation#598): ahead of
      # routine runs, behind the holder and behind any routine run that has
      # already waited the queue's bound. See LOCK_QUEUE_CLASS_WANTED above.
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
          # Somebody ahead is still queued. Their turn comes first whether or not
          # the lock is free this moment, so mkdir is not even tried. Ahead is not
          # always EARLIER: a merge verification that arrived later goes first, and
          # the sentence says so rather than calling it an earlier run.
          if [ "${queue_said}" != "${LOCK_QUEUE_AHEAD}.${LOCK_QUEUE_AHEAD_LATER}" ]; then
            echo "    $(queued_behind_phrase), waiting for ${DIR_LOCK}; they are served first"
            queue_said="${LOCK_QUEUE_AHEAD}.${LOCK_QUEUE_AHEAD_LATER}"
          fi
        elif dir_lock_take "${DIR_LOCK}" "$(basename "${REPO_ROOT}")" "$$"; then
          # RECORDED AS HELD FIRST, before anything else runs. release_locks frees
          # the lock only when DIR_LOCK_HELD says so, and an interrupt landing
          # between the take and this line leaves Downbeat's lock planted with no
          # holder. Leaving the queue first widened that window enough for case 6b-i
          # to fail on Linux CI.
          DIR_LOCK_HELD=1
          # Holding it is the end of this run's place in the queue.
          lock_queue_leave
          # Non blocking. If Overture has it, we do not queue holding Downbeat's.
          exec 9>"${FILE_LOCK}" || { echo "Error: cannot open ${FILE_LOCK}" >&2; exit 3; }
          if "${FLOCK_BIN}" -n 9; then
            FLOCK_FD=9
            break
          fi
          # A BARE CLOSE, NEVER `exec 9>&- 2>/dev/null` (ovation#281). An exec with
          # no command makes EVERY redirection on it permanent, so that line sent
          # this run's stderr to /dev/null from the first busy attempt on: the
          # give-up message, and the reason a push was refused, simply vanished.
          # Closing a descriptor needs no silencing; it never errors here.
          exec 9>&-
          release_locks
          # BACK OF THE QUEUE, NOT THE FRONT. Keeping the front ticket while waiting
          # on Overture's lock would hold every Downbeat run behind an Overture
          # build, through Ovation, which is the coupling the release above exists
          # to prevent. The protocol says a waiter leaves once it holds the lock,
          # and it did; this is a new arrival.
          if ! lock_queue_join "${DIR_LOCK}" "$$" "${LOCK_QUEUE_CLASS_WANTED}"; then
            echo "    could not rejoin the queue at ${DIR_LOCK}.queue, so this run waits unordered"
          fi
          queue_said=""
        fi
        note_holders
        elapsed=$(( $(date +%s) - wait_started ))
        # STILL ALIVE, said out loud every thirty seconds with who is holding it, so
        # a long wait reads as a queue rather than as a hang.
        if [ "$((elapsed / 30))" -gt "${announced}" ]; then
          announced=$((elapsed / 30))
          echo "    still waiting after ${elapsed}s of ${TIMEOUT}s: ${DIR_LOCK} ${last_dir_holder}, ${FILE_LOCK} ${last_file_holder}; $(holders_sentence) so far"
        fi
        # GIVING UP ENDS THE WAIT, NOT THE RUN. It used to `exit 3` here, which was
        # harmless while the live data bracket had not been opened yet. It now has:
        # the pure suite ran before this wait, so the run has to reach the compare
        # at the end, which a verdict of 3 still does.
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
        sleep "${POLL}"
      done
      # A run that gave up goes on to the live data compare, and its ticket must
      # not hold the queue for that long. One that got the lock has already left.
      lock_queue_leave
      waited_for=$(( $(date +%s) - wait_started ))
      WAIT_OUTCOME="${WAIT_OUTCOME:-acquired}"
      if [ "${WAIT_OUTCOME}" = acquired ] && { [ "${waited_for}" -gt 0 ] || [ "${holders_seen}" -gt 0 ]; }; then
        echo "==> Waited ${waited_for}s for the test locks; $(holders_sentence) went ahead of this run."
      fi
      record_wait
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

# Judge by the EXIT CODE, never by a line of output: a tool's final line is
# routinely a different measurement than its verdict, and usually the more
# reassuring of the two (L184).
exit "${STATUS}"
