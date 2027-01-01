#!/bin/bash
# The suite for scripts/regenerate-xcode-project.sh.
#
# ovation#202. `Ovation.xcodeproj` is generated from project.yml and gitignored,
# and `lib/ensure-xcode-project.sh` deliberately never regenerates one that
# exists, because rewriting it on every build rewrites the file underneath an
# open Xcode. But ADDING A SOURCE FILE REQUIRES a regeneration, so the moment a
# new Swift file appears somebody deletes the project and remakes it, and nothing
# checked whether a build was reading it at that moment.
#
# IT HAPPENED. On 2026-09-10 `rm -rf Ovation.xcodeproj && xcodegen generate` ran
# while `run-tests.sh` was in its Xcode phase. It survived, and survival is the
# evidence of luck rather than of safety.
#
# IT REFUSES RATHER THAN WAITS, and that is the decision rather than an
# implementation detail: regenerating is a deliberate act somebody is doing at a
# keyboard, and waiting silently behind a ten minute suite is worse than being
# told to try again.
#
# NOTHING HERE RUNS THE REAL XCODEGEN or touches the real project. The generator
# and the lock are both seams, and the fixture generator writes a marker so a
# case can tell a run that generated from one that did not (L2).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "xcode project regeneration tests" 81

TARGET="scripts/regenerate-xcode-project.sh"
require_target "$TARGET"
harness_temp_dir WORK

harness_clock HELD_CLOCK
STAND_IN_WAIT="$PWD/scripts/lib/stand-in-wait.sh"

# A generator that records that it ran, and answers however the case wants.
# A generator that records that it ran and answers however the case wants. It
# writes a project ONLY when it succeeds, which is what a real generator does and
# what the restore case below depends on.
stub_generator() {
    if [ "$1" = "0" ]; then
        printf '#!/bin/bash\necho "GENERATED" > "%s/generated.txt"\nmkdir -p "%s"\nexit 0\n' \
            "$WORK" "$WORK/tree/Ovation.xcodeproj" > "$WORK/xcodegen"
    else
        printf '#!/bin/bash\necho "GENERATED" > "%s/generated.txt"\necho "Spec validation error: no such target" >&2\nexit %s\n' \
            "$WORK" "$1" > "$WORK/xcodegen"
    fi
    chmod +x "$WORK/xcodegen"
}

fresh_tree() {
    rm -rf "$WORK/tree" "$WORK/generated.txt" "$WORK/lock"
    mkdir -p "$WORK/tree"
    printf 'name: Ovation\n' > "$WORK/tree/project.yml"
}

run_it() {
    OVATION_REPO_ROOT="$WORK/tree" \
    OVATION_XCODE_PROJECT="$WORK/tree/Ovation.xcodeproj" \
    OVATION_XCODEGEN="$WORK/xcodegen" \
    OVATION_DIR_LOCK="$WORK/lock" \
    OVATION_CLOCK="${CLOCK_OVERRIDE:-$HELD_CLOCK}" \
        "./$TARGET" "$@" 2>&1
}
status_of() { run_it "$@"; }

# 1. THE ORDINARY CASE: nothing holds the lock, so it regenerates and says so.
fresh_tree; stub_generator 0
OUT="$(run_it)"; RC=$?
check "a free lock lets it regenerate" "$RC" "0" "$OUT"
check "and the generator really ran" "$([ -f "$WORK/generated.txt" ] && echo yes || echo no)" "yes"
case "$OUT" in
    *Ovation.xcodeproj*) check "and it names what it rewrote" "yes" "yes" ;;
    *) check "and it names what it rewrote" "$OUT" "should name the project" ;;
esac

# 2. AND IT GIVES THE LOCK BACK. A regeneration that kept it would block every
#    build on the machine until somebody found the directory by hand, which is
#    the failure mkdir locks are known for (L409).
check "and the lock is released afterwards" \
    "$([ -d "$WORK/lock" ] && echo held || echo free)" "free"

# 3. THE WHOLE POINT: a held lock is a refusal, not a wait.
fresh_tree; stub_generator 0
mkdir -p "$WORK/lock"
printf 'Downbeat:4321\n' > "$WORK/lock/owner"
OUT="$(run_it)"; RC=$?
check "a held lock refuses" "$RC" "1" "$OUT"
case "$OUT" in
    *4321*) check "and it names who is holding it" "yes" "yes" ;;
    *) check "and it names who is holding it" "$OUT" "should name the holder" ;;
esac
check "and it did NOT generate" \
    "$([ -f "$WORK/generated.txt" ] && echo yes || echo no)" "no"
# The lock it did not take is still the holder's afterwards, or a refusal would
# have destroyed the very thing it was respecting.
check "and the holder still has it" \
    "$(head -1 "$WORK/lock/owner")" "Downbeat:4321"

# 4. A LOCK HELD BY A RUN THAT LEFT NO OWNER FILE is still held. Reporting it
#    free would make the one answer that matters look like the safe one (L98).
fresh_tree; stub_generator 0
mkdir -p "$WORK/lock"
OUT="$(run_it)"; RC=$?
check "a lock with no owner file is still a refusal" "$RC" "1" "$OUT"
case "$OUT" in
    *"no owner file"*) check "and it says the holder is unnamed rather than absent" "yes" "yes" ;;
    *) check "and it says the holder is unnamed rather than absent" "$OUT" "should say so" ;;
esac

# 5. A GENERATOR THAT FAILED IS NOT A REGENERATION, and the lock still comes back.
fresh_tree; stub_generator 3
OUT="$(run_it)"; RC=$?
check "a generator that failed is refused" "$RC" "2" "$OUT"
check "and the refusal prints what the generator said" \
    "$(printf '%s' "$OUT" | grep -c 'Spec validation error: no such target')" "1" "$OUT"
check "and the lock is still released, so a failure does not block the machine" \
    "$([ -d "$WORK/lock" ] && echo held || echo free)" "free"

# 5b. AND THE OLD PROJECT SURVIVES A FAILED GENERATION. This is the half that
#     matters: deleting the project and then finding the generator cannot make a
#     new one leaves the tree with NO project at all, which is destroying good
#     state before its replacement is verified to exist (L5). The old one is
#     moved aside and put back.
fresh_tree; stub_generator 3
mkdir -p "$WORK/tree/Ovation.xcodeproj"
printf 'the project that was already here\n' > "$WORK/tree/Ovation.xcodeproj/marker.txt"
OUT="$(run_it)"; RC=$?
check "a failed generation is still refused" "$RC" "2" "$OUT"
check "and the project that was there is STILL there" \
    "$(cat "$WORK/tree/Ovation.xcodeproj/marker.txt" 2>/dev/null)" "the project that was already here"
case "$OUT" in
    *"put back"*|*"still there"*) check "and it says the old one was kept" "yes" "yes" ;;
    *) check "and it says the old one was kept" "$OUT" "should say the old project was kept" ;;
esac

printf '#!/bin/bash\nmkdir -p "%s"\necho half > "%s/half.txt"\nchmod a-w "%s"\necho "Spec validation error: no such target" >&2\nexit 3\n' \
    "$WORK/tree/Ovation.xcodeproj" "$WORK/tree/Ovation.xcodeproj" "$WORK/tree/Ovation.xcodeproj" > "$WORK/xcodegen"
fresh_tree
mkdir -p "$WORK/tree/Ovation.xcodeproj"
printf 'the project that was already here\n' > "$WORK/tree/Ovation.xcodeproj/marker.txt"
OUT="$(run_it)"
chmod -R u+w "$WORK/tree"
check "an old project that could not be put back is said with the place it was left" \
    "$(printf '%s' "$OUT" | grep -c 'could not be put back: it is at .*Ovation.xcodeproj.previous')" "1" "$OUT"
check "and the refusal does not say it was put back" \
    "$(printf '%s' "$OUT" | grep -c 'has been put back')" "0" "$OUT"

# 5c. A SUCCESSFUL RUN LEAVES NOTHING ASIDE. A copy kept beside the project would
#     be a second Ovation.xcodeproj in the tree for every later build to find.
fresh_tree; stub_generator 0
mkdir -p "$WORK/tree/Ovation.xcodeproj"
printf 'old\n' > "$WORK/tree/Ovation.xcodeproj/marker.txt"
run_it >/dev/null
check "a successful run leaves no copy of the old project behind" \
    "$(find "$WORK/tree" -maxdepth 1 -name 'Ovation.xcodeproj*' | wc -l | tr -d ' ')" "1"

# 5e. THE COMMITTED PACKAGE RESOLUTION SURVIVES A REGENERATION (ovation#421). It
#     is a tracked file inside the project, and the old project is moved aside
#     and dropped, so without carrying it over every regeneration would delete a
#     committed file and leave the next build to resolve every package afresh,
#     which is the floating that committing it exists to end. The stub generator
#     writes an empty project, as xcodegen writes one with no resolution in it.
RESOLVED_IN="project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
fresh_tree; stub_generator 0
mkdir -p "$WORK/tree/Ovation.xcodeproj/$(dirname "$RESOLVED_IN")"
printf '{ "pins" : [ "the committed resolution" ] }\n' > "$WORK/tree/Ovation.xcodeproj/$RESOLVED_IN"
OUT="$(run_it)"; RC=$?
check "a regeneration over a project holding the committed resolution succeeds" "$RC" "0" "$OUT"
check "and the new project carries the committed resolution, byte for byte" \
    "$(cat "$WORK/tree/Ovation.xcodeproj/$RESOLVED_IN" 2>/dev/null)" '{ "pins" : [ "the committed resolution" ] }'
check "and nothing of the old project is left beside it" \
    "$(find "$WORK/tree" -maxdepth 1 -name 'Ovation.xcodeproj*' | wc -l | tr -d ' ')" "1"

# 5d. AN EMPTY PATH IS REFUSED BEFORE ANY DELETE. This script deletes things, and
#     a recursive delete built from an empty variable is not the place to trust
#     that a caller set its seam (L5).
#
#     THE SEAMS HONOUR AN EMPTY VALUE RATHER THAN SUBSTITUTING THE DEFAULT, which
#     is what makes this reachable at all. Written with `:-` an empty
#     OVATION_XCODE_PROJECT silently became the REAL project path, so a caller who
#     deliberately pointed this at nothing would have had it point at everything,
#     and the guard could never fire (L29).
fresh_tree; stub_generator 0
OUT="$(OVATION_REPO_ROOT="$WORK/tree" OVATION_XCODE_PROJECT="" \
       OVATION_XCODEGEN="$WORK/xcodegen" OVATION_DIR_LOCK="$WORK/lock" \
       "./$TARGET" 2>&1)"
check "an empty project path is refused" "$?" "3" "$OUT"
check "and nothing was generated" \
    "$([ -f "$WORK/generated.txt" ] && echo yes || echo no)" "no"

fresh_tree; stub_generator 0
OUT="$(OVATION_REPO_ROOT="$WORK/tree" OVATION_XCODE_PROJECT="$WORK/tree/Ovation.xcodeproj" \
       OVATION_XCODEGEN="$WORK/xcodegen" OVATION_DIR_LOCK="" \
       "./$TARGET" 2>&1)"
check "an empty lock path is refused too" "$?" "3" "$OUT"

# 6. NOTHING TO GENERATE FROM is its own outcome.
fresh_tree; stub_generator 0; rm -f "$WORK/tree/project.yml"
OUT="$(run_it)"; RC=$?
check "a tree with no project.yml cannot be regenerated" "$RC" "3" "$OUT"
case "$OUT" in
    *project.yml*) check "and it names the file that is missing" "yes" "yes" ;;
    *) check "and it names the file that is missing" "$OUT" "should name project.yml" ;;
esac

# 7. NO GENERATOR AT ALL, said by name with the remedy, because a refusal whose
#    message does not say what to do leaves the reader facing the same command
#    (L148).
fresh_tree
rm -f "$WORK/xcodegen"
OUT="$(run_it)"; RC=$?
check "a missing xcodegen is refused" "$RC" "2" "$OUT"
case "$OUT" in
    *"brew install xcodegen"*) check "and the refusal carries the remedy" "yes" "yes" ;;
    *) check "and the refusal carries the remedy" "$OUT" "should say how to install it" ;;
esac

# ---------------------------------------------------------------------------
# 8. A PURE SUITE BUILDING FROM THE PROJECT IS SEEN, AND NAMED (ovation#299).
#
# Since ovation#271 a run that builds no app builds the pure suite OUTSIDE the
# directory build lock, so that lock no longer says whether anything is reading the project, and
# a regeneration could move the project aside under a pure build. The failure
# that produces reads as a broken build or a missing file, not as a race. The
# pure suite must still not wait behind a sibling, so it does not take that lock;
# it registers itself against the project, and the regeneration asks.
#
# THE REAL RUNNER IS HELD AT ITS BUILD STEP, through an injected pure command
# that waits on a file this suite removes, so the overlap is staged on
# conditions rather than on timing (L290). Its sibling lock is held by a
# stand in for Downbeat the whole time, to show the pure suite still does not
# wait for one.
# ---------------------------------------------------------------------------
[ -n "$WORK" ] || exit 1
PROJECT_LIB="$PWD/scripts/lib/ensure-xcode-project.sh"
TREE_PROJECT="$WORK/tree/Ovation.xcodeproj"
# The paths come from the helper itself, never a copy of its derivation (L70).
# A helper that is missing answers nothing, and an empty answer here would put
# the fixtures at the root of the disk, so it is replaced by a path in WORK.
readers_of() {
    local got
    got="$(bash -c '. "$1"; xcode_project_readers "$2"' _ "$PROJECT_LIB" "$1" 2>/dev/null)"
    printf '%s' "${got:-$WORK/no-readers-helper}"
}
create_lock_of() {
    local got
    got="$(bash -c '. "$1"; xcode_project_create_lock "$2"' _ "$PROJECT_LIB" "$1" 2>/dev/null)"
    printf '%s' "${got:-$WORK/no-create-lock-helper}"
}
wait_for_path() {
    harness_wait_for "$(basename "$1") to be there" test -e "$1"
}
text_is_in() { grep -q "$2" "$1" 2>/dev/null; }
wait_for_text() {
    harness_wait_for "'$2' in $(basename "$1")" text_is_in "$1" "$2"
}

PURE_HOLD="$WORK/pure-hold"
LIVE_BRACKETS="$WORK/live-data-brackets.log"
LIVE_DATA_ROOT="$WORK/live-data"
mkdir -p "$LIVE_DATA_ROOT"
PURE_STARTED="$WORK/pure-started"
SIBLING_DIR_LOCK="$WORK/sibling-dir.lock"
# Sets PURE_PID. Every runner seam this could inherit from the shell that ran the
# suite is cleared or set, because an inherited skip or hosted command would
# answer for it (L169, L439). The live data
# bracket is aimed at a throwaway root with a process list naming nothing, so the
# run never measures Dan's real folder (ovation#570, L2, L284).
start_held_pure_suite() {
    : > "$PURE_HOLD"; rm -f "$PURE_STARTED"
    env -u OVATION_SKIP_XCODE_PHASE -u OVATION_HOSTED_TEST_COMMAND -u OVATION_TEST_FLOOR \
        -u OVATION_SHELL_SUITE_DIR -u OVATION_SHELL_SUITE_PARTS -u OVATION_LOCK_WAIT_LOG \
        OVATION_XCODEBUILD="$WORK/no-xcodebuild-given" \
        OVATION_XCODE_VERSION_FILE="$WORK/no-xcode-pin-given" \
        OVATION_DEFAULTS_DOMAINS_COMMAND="printf 'com.apple.finder\n'" \
        OVATION_DIR_LOCK="$SIBLING_DIR_LOCK" OVATION_FILE_LOCK="$WORK/sibling-file.lock" \
        OVATION_FLOCK_BIN=/usr/bin/true \
        OVATION_CLOCK="$HELD_CLOCK" \
        OVATION_UNLOCKED_COMMAND=true \
        OVATION_LIVE_DATA_ROOT="$LIVE_DATA_ROOT" \
        OVATION_LIVE_DATA_PROCESS_LIST=/usr/bin/true \
        OVATION_LIVE_DATA_LAST_USED=/usr/bin/true \
        OVATION_LIVE_DATA_BRACKET_LOG="$LIVE_BRACKETS" \
        OVATION_TEST_COMMAND="touch '$PURE_STARTED'; bash '$STAND_IN_WAIT' while-exists '$PURE_HOLD'" \
        OVATION_XCODE_PROJECT="$TREE_PROJECT" OVATION_XCODEGEN="$WORK/xcodegen" \
        ./scripts/run-tests.sh > "$WORK/pure.out" 2>&1 &
    PURE_PID=$!
}

# 8a. Refused while the pure suite builds, by name, touching nothing.
fresh_tree; stub_generator 0
mkdir -p "$TREE_PROJECT"
printf 'being built from\n' > "$TREE_PROJECT/marker.txt"
rm -rf "$SIBLING_DIR_LOCK"; mkdir -p "$SIBLING_DIR_LOCK"
printf 'Downbeat:4321\n' > "$SIBLING_DIR_LOCK/owner"
start_held_pure_suite
wait_for_path "$PURE_STARTED"
check "the pure suite reached its build step while a sibling held the build lock" \
    "$([ -e "$PURE_STARTED" ] && echo building || echo never-started)" "building"
OUT="$(run_it)"; RC=$?
check "a regeneration while a pure suite is building from the project is refused" "$RC" "1" "$OUT"
case "$OUT" in
    *"pure suite:$PURE_PID"*) check "and the refusal names the pure suite by its pid" "yes" "yes" ;;
    *) check "and the refusal names the pure suite by its pid" "$OUT" "should name pure suite:$PURE_PID" ;;
esac
check "and the project it is building from was not touched" \
    "$(cat "$TREE_PROJECT/marker.txt" 2>/dev/null)" "being built from"
check "and the generator did not run" \
    "$([ -f "$WORK/generated.txt" ] && echo yes || echo no)" "no"
check "and the refusal left neither of its locks behind" \
    "$({ [ -e "$WORK/lock" ] || [ -e "$(create_lock_of "$TREE_PROJECT")" ]; } && echo held || echo free)" "free"
rm -f "$PURE_HOLD"; wait "$PURE_PID"; PURE_ST=$?
rm -rf "$SIBLING_DIR_LOCK"
check "the pure suite then finishes green" "$PURE_ST" "0" "$(cat "$WORK/pure.out")"
check_exit "and once it has, a regeneration goes ahead" 0 status_of

# 8b. A REGISTRATION LEFT BY A RUN THAT DIED does not refuse for ever. A pure
#     suite killed with -9 runs no trap, and a pid that is no longer running is
#     not building anything (L409, L600).
fresh_tree; stub_generator 0
READERS="$(readers_of "$TREE_PROJECT")"
bash -c 'exit 0' & DEAD_PID=$!; wait "$DEAD_PID"
mkdir -p "$READERS"; printf 'tree pure suite:%s\n' "$DEAD_PID" > "$READERS/$DEAD_PID"
check_exit "a registration left by a pure suite that died does not refuse" 0 status_of
check "and it is cleared rather than left for the next one" \
    "$([ -e "$READERS/$DEAD_PID" ] && echo left || echo cleared)" "cleared"

# 8c. SCOPED TO THE PROJECT. A pure suite in another tree reads another project,
#     so it must not refuse this one (L369). This suite's own pid is the live one.
fresh_tree; stub_generator 0
OTHER_READERS="$(readers_of "$WORK/other/Ovation.xcodeproj")"
mkdir -p "$OTHER_READERS"; printf 'other pure suite:%s\n' "$$" > "$OTHER_READERS/$$"
check_exit "a pure suite reading a different tree's project does not refuse this one" 0 status_of
rm -rf "$OTHER_READERS"

# 8d. AND THE OTHER DIRECTION. A regeneration holds the project's create lock
#     while it rewrites, so a pure suite starting then waits for its result, the
#     way it already waits for a create (ovation#207), instead of building from a
#     project that has been moved aside.
fresh_tree
printf '#!/bin/bash\ntouch "%s"\nbash "%s" while-exists "%s"\nmkdir -p "%s"\n' \
    "$WORK/gen-started" "$STAND_IN_WAIT" "$WORK/gen-hold" "$TREE_PROJECT" > "$WORK/xcodegen"
chmod +x "$WORK/xcodegen"
mkdir -p "$TREE_PROJECT"
: > "$WORK/gen-hold"; rm -f "$WORK/gen-started"
run_it > "$WORK/regen.out" 2>&1 & REGEN_PID=$!
wait_for_path "$WORK/gen-started"
REGEN_OWNER="$(head -1 "$(create_lock_of "$TREE_PROJECT")/owner" 2>/dev/null)"
check "a regeneration holds the project's create lock while it rewrites" \
    "${REGEN_OWNER%%:*}" "tree regenerate"
start_held_pure_suite
wait_for_text "$WORK/pure.out" "waiting for it"
# BOTH HALVES, because either alone passes for the wrong reason: a pure suite that
# found the project moved aside and started generating one of its own is also
# not building yet, and it is stuck in the held generator rather than waiting.
check "a pure suite starting during a regeneration waits for it rather than building" \
    "$([ -e "$PURE_STARTED" ] && echo built-anyway || echo not-built):$(grep -c 'waiting for it rather than generating over it' "$WORK/pure.out")" "not-built:1"
rm -f "$WORK/gen-hold"; wait "$REGEN_PID"
wait_for_path "$PURE_STARTED"
rm -f "$PURE_HOLD"; wait "$PURE_PID"; PURE_ST=$?
check "and builds once the regeneration is done" \
    "$([ -e "$PURE_STARTED" ] && echo "built:$PURE_ST" || echo "never:$PURE_ST")" "built:0" "$(cat "$WORK/pure.out")"

# ---------------------------------------------------------------------------
# 9. A REGENERATION TOLD TO STOP, STOPS (ovation#302).
#
# The trap was one line for EXIT, INT and TERM, and a trap on INT or TERM that
# only cleans up RETURNS to the script (L473). A regeneration told to stop put
# the old project back, let go of both locks, and carried on: into xcodegen with
# no lock if it was told before the generator started, or, told during it, on to
# "OK: regenerated" and exit 0 over a project the trap had just replaced with the
# old one. ovation#274 fixed the same shape in run-tests.sh.
#
# TERM, and not INT, is what this sends: bash 5 can absorb an INT sent to one pid
# when the command in front of it exits normally, which run-tests.sh records. The
# signal goes to the regeneration's own pid, read from the owner line it wrote, so
# nothing else is signalled. Bash runs the trap when the generator returns, which
# is why the hold is released after the signal.
# ---------------------------------------------------------------------------
fresh_tree
printf '#!/bin/bash\ntouch "%s"\nbash "%s" while-exists "%s"\nmkdir -p "%s"\n' \
    "$WORK/gen-started" "$STAND_IN_WAIT" "$WORK/gen-hold" "$TREE_PROJECT" > "$WORK/xcodegen"
chmod +x "$WORK/xcodegen"
mkdir -p "$TREE_PROJECT"
printf 'the project before\n' > "$TREE_PROJECT/marker.txt"
: > "$WORK/gen-hold"; rm -f "$WORK/gen-started" "$WORK/stopped.status"
( run_it > "$WORK/stopped.out" 2>&1; echo "$?" > "$WORK/stopped.status" ) &
STOP_WRAPPER=$!
wait_for_path "$WORK/gen-started"
STOP_OWNER="$(head -1 "$WORK/lock/owner" 2>/dev/null)"
STOP_PID="${STOP_OWNER##*:}"
case "$STOP_PID" in ''|*[!0-9]*) STOP_PID="" ;; esac
[ -n "$STOP_PID" ] && kill -TERM "$STOP_PID" 2>/dev/null
rm -f "$WORK/gen-hold"
wait "$STOP_WRAPPER"
check "a regeneration stopped with TERM exits 143, not with a verdict" \
    "$(cat "$WORK/stopped.status" 2>/dev/null)" "143"
check "and it does not report having regenerated" \
    "$(grep -c 'OK: regenerated' "$WORK/stopped.out")" "0"
check "and the project that was there is put back" \
    "$(cat "$TREE_PROJECT/marker.txt" 2>/dev/null)" "the project before"
check "and it left neither of its locks behind" \
    "$({ [ -e "$WORK/lock" ] || [ -e "$(create_lock_of "$TREE_PROJECT")" ]; } && echo held || echo free)" "free"

REAL_MKDIR="$(command -v mkdir)"
STOP_AT_TAKE="$WORK/stop-at-take"; mkdir -p "$STOP_AT_TAKE"
cat > "$STOP_AT_TAKE/mkdir" <<SHIM
#!/bin/bash
"$REAL_MKDIR" "\$@"
status=\$?
if [ "\$status" -eq 0 ] && [ "\$*" = "\$STOP_AT" ]; then
    : > "$STOP_AT_TAKE/fired"
    kill -TERM "\$PPID"
fi
exit "\$status"
SHIM
chmod +x "$STOP_AT_TAKE/mkdir"
stopped_taking() {
    local status
    fresh_tree; stub_generator 0; rm -f "$STOP_AT_TAKE/fired"
    STOP_AT="$1" PATH="$STOP_AT_TAKE:$PATH" run_it > "$WORK/stopped-at-take.out"; status=$?
    [ "$status" -eq 143 ] || cat "$WORK/stopped-at-take.out" >&2
    printf '%s:%s:%s:%s' "$status" \
        "$({ [ -e "$WORK/lock" ] || [ -e "$(create_lock_of "$TREE_PROJECT")" ]; } && echo held || echo free)" \
        "$([ -e "$STOP_AT_TAKE/fired" ] && echo staged || echo not-staged)" \
        "$(ls "$WORK/lock.queue" 2>/dev/null | grep -c .)"
}
check "a regeneration stopped as it takes the build lock exits 143 and leaves no lock or ticket" \
    "$(stopped_taking "$WORK/lock")" "143:free:staged:0"
check "and so does one stopped as it takes the project's create lock" \
    "$(stopped_taking "$(create_lock_of "$TREE_PROJECT")")" "143:free:staged:0"

# ---------------------------------------------------------------------------
# 10. IT TAKES ITS TURN IN THE ARRIVAL QUEUE (downbeat#524).
#
# Waiters on the build lock are served in the order they arrived, through a
# queue beside it, "<lock>.queue". A FREE lock with a live earlier waiter queued
# is that waiter's, so this refuses rather than taking it, the same way it refuses
# a held one. The queue here is beside $WORK/lock, never the real one.
# ---------------------------------------------------------------------------
QUEUE="$WORK/lock.queue"
bash "$STAND_IN_WAIT" while-exists "$WORK" & EARLIER=$!; disown "$EARLIER" 2>/dev/null
harness_on_exit "kill $EARLIER 2>/dev/null"
fresh_tree; stub_generator 0; rm -rf "$QUEUE"; mkdir -p "$QUEUE"
printf '%s %s\n' "$EARLIER" "$(ps -o lstart= -p "$EARLIER" | sed 's/^ *//; s/ *$//')" \
    > "$QUEUE/00000000001.000000.$EARLIER"
OUT="$(run_it)"; RC=$?
check "a free lock with a live earlier waiter queued is refused" "$RC" "1" "$OUT"
case "$OUT" in
    *"1 earlier run"*) check "and it says an earlier run is queued for it" "yes" "yes" ;;
    *) check "and it says an earlier run is queued for it" "$OUT" "should say 1 earlier run" ;;
esac
check "and it did NOT generate, or take the lock" \
    "$([ -f "$WORK/generated.txt" ] && echo generated || echo no):$([ -e "$WORK/lock" ] && echo held || echo free)" "no:free"
check "and it left the queue, and the earlier waiter's ticket stands" \
    "$(ls "$QUEUE" | tr '\n' ' ')" "00000000001.000000.$EARLIER "

# A waiter that died queued does not hold the turn, or one crash would refuse
# every regeneration until somebody emptied the queue by hand.
kill "$EARLIER" 2>/dev/null; wait "$EARLIER" 2>/dev/null
fresh_tree; stub_generator 0
check_exit "a dead earlier waiter does not stop it regenerating" 0 status_of
check "and the queue is empty afterwards, its ticket and the dead one both gone" \
    "$(ls "$QUEUE" | wc -l | tr -d ' ')" "0"

# ---------------------------------------------------------------------------
# 11. --wait HOLDS ITS PLACE (ovation#542). Refusing and retrying goes to the
# back of the queue every time, so under steady sibling traffic a retry loop never
# gets a turn: on 2026-09-25 one lost every 15 second retry for 3617s. With --wait
# it joins ONCE, keeps its ticket, and goes when it reaches the front and the
# lock is free.
# ---------------------------------------------------------------------------
live_ticket() {  # <arrival> <pid>: a ticket for a live process, as a waiter writes it
    printf '%s %s\n' "$2" "$(ps -o lstart= -p "$2" | sed 's/^ *//; s/ *$//')" > "$QUEUE/$1.$2"
}
waiting_ticket_count() { ls "$QUEUE" 2>/dev/null | grep -c . || true; }
has_said_waiting() { grep -q "WAITING" "$WORK/wait-out.txt" 2>/dev/null; }

bash "$STAND_IN_WAIT" while-exists "$WORK" & AHEAD_PID=$!; disown "$AHEAD_PID" 2>/dev/null
bash "$STAND_IN_WAIT" while-exists "$WORK" & LATER_PID=$!; disown "$LATER_PID" 2>/dev/null
harness_on_exit "kill $AHEAD_PID $LATER_PID 2>/dev/null"
fresh_tree; stub_generator 0; rm -rf "$QUEUE"; mkdir -p "$QUEUE"
live_ticket 00000000001.000000 "$AHEAD_PID"
harness_clock WAIT_CLOCK 10
( CLOCK_OVERRIDE="$WAIT_CLOCK" run_it --wait 1000000 > "$WORK/wait-out.txt"; echo "$?" > "$WORK/wait-status" ) &
WAITER=$!
harness_wait_for "the waiting run to say it is waiting" has_said_waiting
WAITING_PID="$(ls "$QUEUE" | sed 's/.*\.//' | grep -v -x "$AHEAD_PID")"
# A LATER arrival joins behind it while it waits, stamped with the real time as a
# waiter stamps itself. Holding its place means it goes before this one; a run
# that left and rejoined on each look would be stamped later still and queue
# behind it, which is the starvation (a control rejoining each poll turns the
# two cases below red).
LATER_ARRIVAL="$(perl -MTime::HiRes=time -e 'printf "%017.6f", time')"
live_ticket "$LATER_ARRIVAL" "$LATER_PID"
has_looked_until() { [ "$(harness_clock_time "$WAIT_CLOCK")" -ge "$1" ]; }
harness_wait_for "the waiting run to look three more times" \
    has_looked_until "$(( $(harness_clock_time "$WAIT_CLOCK") + 40 ))"
check "while it waits, it has not generated" \
    "$([ -f "$WORK/generated.txt" ] && echo generated || echo no)" "no"
check "and it holds one ticket between the earlier waiter and the later one" \
    "$(waiting_ticket_count)" "3"
check "and it says who it is waiting behind, and for how long it will" \
    "$(grep -c -e "^WAITING: .*1 earlier run" -e "Holding .* up to 1000000s" "$WORK/wait-out.txt")" "2"
check "and it goes on saying so while it waits" \
    "$(grep -q "still waiting after .*1 earlier run" "$WORK/wait-out.txt" && echo yes || echo no)" "yes"
kill "$AHEAD_PID" 2>/dev/null; wait "$AHEAD_PID" 2>/dev/null
has_ended() { ! kill -0 "$1" 2>/dev/null; }
harness_wait_for "the waiting run to end once the earlier one has" has_ended "$WAITER" \
    || kill "$WAITING_PID" 2>/dev/null
wait "$WAITER"
check "when the earlier waiter goes, it regenerates, ahead of the later one" \
    "$(cat "$WORK/wait-status"):$([ -f "$WORK/generated.txt" ] && echo generated || echo no)" "0:generated"
check "and the later waiter's ticket is all that is left in the queue" \
    "$(ls "$QUEUE" | tr '\n' ' ')" "$LATER_ARRIVAL.$LATER_PID "
kill "$LATER_PID" 2>/dev/null; wait "$LATER_PID" 2>/dev/null

# A HELD LOCK past the deadline is a refusal that says it waited, names the
# holder, and leaves the queue and the holder's lock as they were.
fresh_tree; stub_generator 0; rm -rf "$QUEUE"
mkdir -p "$WORK/lock"; printf 'Downbeat:4321\n' > "$WORK/lock/owner"
OUT="$(run_it --wait 0)"; RC=$?
check "a lock still held at the deadline is refused" "$RC" "1" "$OUT"
check "and it says it gave up after waiting, naming the holder" \
    "$(grep -c "gave up after .* of 0s.*4321" <<< "$OUT")" "1"
check "and it did NOT generate, the holder keeps the lock, and it left the queue" \
    "$([ -f "$WORK/generated.txt" ] && echo generated || echo no):$(head -1 "$WORK/lock/owner"):$(waiting_ticket_count)" "no:Downbeat:4321:0"
harness_clock STEPPING_CLOCK 20
OUT="$(CLOCK_OVERRIDE="$STEPPING_CLOCK" run_it --wait 60)"; RC=$?
check "a deadline is time on the clock, not a number of looks" \
    "$RC:$(grep -c "gave up after 60s of 60s" <<< "$OUT"):$(harness_clock_time "$STEPPING_CLOCK")" "1:1:1060" "$OUT"
rm -rf "$WORK/lock"

# A FREE LOCK AND AN EMPTY QUEUE: --wait costs nothing and says nothing of waiting.
fresh_tree; stub_generator 0; rm -rf "$QUEUE"
OUT="$(CLOCK_OVERRIDE="$HELD_CLOCK" run_it --wait 30)"; RC=$?
check "with nobody ahead, --wait regenerates at once" "$RC" "0" "$OUT"
check "and says nothing about waiting" "$(grep -c "WAITING" <<< "$OUT")" "0"

# THE SAME WAIT BY ENVIRONMENT, which is how run-tests.sh hands every other
# setting to this script: OVATION_REGENERATE_WAIT is --wait, and a bad one is
# used wrongly too.
fresh_tree; stub_generator 0; rm -rf "$QUEUE"
mkdir -p "$WORK/lock"; printf 'Downbeat:4321\n' > "$WORK/lock/owner"
OUT="$(OVATION_REGENERATE_WAIT=0 run_it)"; RC=$?
check "OVATION_REGENERATE_WAIT waits as --wait does, and gives up by name" \
    "$RC:$(grep -c "gave up after .* of 0s" <<< "$OUT")" "1:1" "$OUT"
rm -rf "$WORK/lock"
OVATION_REGENERATE_WAIT=soon check_exit "and a bad OVATION_REGENERATE_WAIT is used wrongly" \
    4 status_of

# USED WRONGLY is its own outcome: a deadline that is not a whole number of
# seconds, or an argument it does not know, touches nothing.
fresh_tree; stub_generator 0
check_exit "a --wait that is not a whole number of seconds is used wrongly" 4 status_of --wait soon
check_exit "and so is an argument it does not know" 4 status_of --nope
check "and neither generated" "$([ -f "$WORK/generated.txt" ] && echo generated || echo no)" "no"

# THE HELD PURE SUITE IS A REAL RUNNER RUN, and it brackets live data like any
# other (ovation#570). Read from where each snapshot looked, which the guard logs,
# so a bracket aimed at Dan's real folder is caught by the path it measured
# rather than by a variable somebody set (L322); an empty log fails too (L98).
check "the held pure suite's live data brackets measured the throwaway root and nothing else" \
    "$(grep -c . "$LIVE_BRACKETS" 2>/dev/null || true):$(grep -v -x -F -- "$LIVE_DATA_ROOT" "$LIVE_BRACKETS" 2>/dev/null | sort -u)" "2:"

harness_end
