#!/bin/bash
# The launch smoke check must tell apart every way a launch can fail, and must
# never act on a process it did not start.
#
# ovation#20. Nothing verifies that Ovation opens. It compiles, and its test
# suite is deliberately built so that it never launches the app: proved on
# 2026-09-05 when OvationApp.swift was broken on purpose, the app scheme produced
# 22 compile errors, and the OvationCore scheme still ran and reported 2 tests
# passing. That design is right, and its cost is that a fault stopping the app
# opening is invisible to every check here (L3).
#
# NOTHING IN THIS SUITE LAUNCHES ANYTHING. The launch, the process lookup, the
# window count and the quit are all seams, so every outcome is staged instantly
# and the suite never opens a window, never steals focus, and cannot leave a
# stray process behind (L2, L291). The real defaults are exercised by running
# scripts/smoke-launch.sh itself, which is a deliberate act rather than something
# a push does.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "launch smoke check tests" 33

TARGET="scripts/smoke-launch.sh"
require_target "$TARGET"
harness_temp_dir WORK
harness_clock SMOKE_CLOCK 1

# A staged world, driven by files rather than by real processes.
#
#   pids     one line per running instance, empty for none
#   windows  the window count the running instance reports
#   quit     what the quit command was asked to act on
#   dieafter when set, the instance disappears after that many pid lookups
STATE="$WORK/state"; mkdir -p "$STATE"

reset_state() {
    : > "$STATE/pids"; : > "$STATE/windows"; : > "$STATE/quit"; : > "$STATE/lookups"
    rm -f "$STATE/dieafter" "$STATE/launched" "$STATE/stays"
}

cat > "$WORK/launch" <<'EOF'
#!/bin/bash
echo launched >> "$STATE/launched"
cat "$STATE/pids_on_launch" > "$STATE/pids" 2>/dev/null || true
EOF
cat > "$WORK/pids" <<'EOF'
#!/bin/bash
echo x >> "$STATE/lookups"
if [ -f "$STATE/dieafter" ]; then
    n="$(wc -l < "$STATE/lookups" | tr -d ' ')"
    if [ "$n" -gt "$(cat "$STATE/dieafter")" ]; then exit 0; fi
fi
cat "$STATE/pids" 2>/dev/null || true
EOF
cat > "$WORK/windows" <<'EOF'
#!/bin/bash
cat "$STATE/windows" 2>/dev/null || echo 0
EOF
# The body is INDENTED, and that is not a style choice. scripts/test-run-tests.sh
# refuses any suite that reads its own $1 at the top level, because the runner's
# glob can only invoke a suite one way (ovation#25). A stub written here with an
# unindented $1 trips that guard even though the $1 belongs to the stub, which is
# the same self-match that caught the offender fixture in that suite (L245).
cat > "$WORK/quit" <<'EOF'
#!/bin/bash
  echo "$1" >> "$STATE/quit"
  [ -f "$STATE/stays" ] || : > "$STATE/pids"
EOF
chmod +x "$WORK/launch" "$WORK/pids" "$WORK/windows" "$WORK/quit"

run_smoke() {
    STATE="$STATE" \
    OVATION_SMOKE_APP="$WORK/Fake.app" \
    OVATION_SMOKE_LAUNCH_CMD="$WORK/launch" \
    OVATION_SMOKE_PIDS_CMD="$WORK/pids" \
    OVATION_SMOKE_WINDOWS_CMD="$WORK/windows" \
    OVATION_SMOKE_QUIT_CMD="$WORK/quit" \
    OVATION_CLOCK="$SMOKE_CLOCK" OVATION_SMOKE_TIMEOUT=4 \
        "./$TARGET" 2>&1
}
# ONE RUN PER SCENARIO. Written first as two calls, one for the output and one
# for the status, which made the staged world accumulate: the quit tally came
# back doubled and the failure was in this file rather than in the script under
# test. A scenario that has side effects must be driven once and asked twice.
smoke() { SMOKE_OUT="$(run_smoke)"; SMOKE_ST=$?; }
says() { if grep -qiF "$2" <<< "$1"; then echo yes; else echo no; fi; }

mkdir -p "$WORK/Fake.app/Contents/MacOS"; : > "$WORK/Fake.app/Contents/MacOS/Ovation"

# ---------------------------------------------------------------------------
# 1. CANNOT MEASURE. Nothing was learned about whether the app opens.
# ---------------------------------------------------------------------------
reset_state
SMOKE_OUT="$(OVATION_SMOKE_APP="$WORK/NotBuilt.app" \
    OVATION_SMOKE_LAUNCH_CMD="$WORK/launch" OVATION_SMOKE_PIDS_CMD="$WORK/pids" \
    OVATION_SMOKE_WINDOWS_CMD="$WORK/windows" OVATION_SMOKE_QUIT_CMD="$WORK/quit" \
    STATE="$STATE" "./$TARGET" 2>&1)"; SMOKE_ST=$?
check "with no built product it cannot be measured" "$SMOKE_ST" "2" "$SMOKE_OUT"
check "and it names the command that would build it" "$(says "$SMOKE_OUT" "xcodebuild")" "yes"
check "and it launched nothing" "$([ -f "$STATE/launched" ] && echo launched || echo no)" "no"

# A BUNDLE WITH NO EXECUTABLE is its own refusal, with its own remedy.
reset_state
mkdir -p "$WORK/Hollow.app/Contents/MacOS"
SMOKE_OUT="$(OVATION_SMOKE_APP="$WORK/Hollow.app" \
    OVATION_SMOKE_LAUNCH_CMD="$WORK/launch" OVATION_SMOKE_PIDS_CMD="$WORK/pids" \
    OVATION_SMOKE_WINDOWS_CMD="$WORK/windows" OVATION_SMOKE_QUIT_CMD="$WORK/quit" \
    STATE="$STATE" "./$TARGET" 2>&1)"; SMOKE_ST=$?
check "a bundle with no executable cannot be measured" "$SMOKE_ST" "2" "$SMOKE_OUT"
check "and it says the bundle has no executable" "$(says "$SMOKE_OUT" "has no executable inside it")" "yes"
check "and it names the command that would rebuild it" "$(says "$SMOKE_OUT" "rebuild it: xcodebuild")" "yes"

# WHAT "BUILT" MEANS IS THE SHARED DEFINITION'S, NOT A COPY (ovation#300). The
# smoke launch used to carry its own test beside built_product_absence in
# scripts/lib/built-product.sh, which since ovation#273 is the one the push gate
# and the bundle suites read. A copy answers the old question the day the shared
# one changes, and nothing fails (L370). So the script is run from a staged tree
# whose shared definition is REPLACED by one that says something no copy could,
# and the refusal must carry those words.
#
# The staging is a FUNCTION, with its body indented, for the same reason the quit
# stub above is: the replacement definition names its own `$1`, and
# scripts/test-run-tests.sh refuses any suite reading `$1` on an unindented line
# (ovation#25, L245).
stage_drift_tree() {
    [ -n "$WORK" ] || exit 1
    DRIFT="$WORK/drift"; rm -rf "$DRIFT"; mkdir -p "$DRIFT/scripts/lib"
    cp "$TARGET" "$DRIFT/scripts/smoke-launch.sh"
    cp scripts/lib/built-product.sh "$DRIFT/scripts/lib/built-product.sh"
    cp scripts/lib/require.sh scripts/lib/clock.sh "$DRIFT/scripts/lib/"
    printf '\nbuilt_product_absence() { printf "the shared definition refused %%s" "$1"; return 1; }\n' \
        >> "$DRIFT/scripts/lib/built-product.sh"
}
stage_drift_tree
reset_state
SMOKE_OUT="$(OVATION_SMOKE_APP="$WORK/Fake.app" \
    OVATION_SMOKE_LAUNCH_CMD="$WORK/launch" OVATION_SMOKE_PIDS_CMD="$WORK/pids" \
    OVATION_SMOKE_WINDOWS_CMD="$WORK/windows" OVATION_SMOKE_QUIT_CMD="$WORK/quit" \
    STATE="$STATE" bash "$DRIFT/scripts/smoke-launch.sh" 2>&1)"; SMOKE_ST=$?
check "the refusal is the shared definition's, so a change to it reaches the smoke launch" \
    "$(says "$SMOKE_OUT" "the shared definition refused Debug")" "yes"
check "and a refusal from it is still cannot measure" "$SMOKE_ST" "2" "$SMOKE_OUT"
check "and nothing was launched on its say so" \
    "$([ -f "$STATE/launched" ] && echo launched || echo no)" "no"

# A LOCATION THAT WAS NEVER LEARNED IS NAMED AS THAT (ovation#309). With no
# generated project the location query answers nothing and the path becomes
# "/Ovation.app". The script is run from a staged tree with the real shared lib
# and no project, handed exactly that path, and must name the project it asked
# and the command that makes one, not tell somebody to rebuild from a project
# that is not there.
stage_projectless_smoke_tree() {
    [ -n "$WORK" ] || exit 1
    NOPROJ="$WORK/noproj"; rm -rf "$NOPROJ"; mkdir -p "$NOPROJ/scripts/lib"
    cp "$TARGET" "$NOPROJ/scripts/smoke-launch.sh"
    cp scripts/lib/built-product.sh "$NOPROJ/scripts/lib/built-product.sh"
    cp scripts/lib/require.sh scripts/lib/clock.sh "$NOPROJ/scripts/lib/"
}
stage_projectless_smoke_tree
reset_state
SMOKE_OUT="$(OVATION_SMOKE_APP="/Ovation.app" \
    OVATION_SMOKE_LAUNCH_CMD="$WORK/launch" OVATION_SMOKE_PIDS_CMD="$WORK/pids" \
    OVATION_SMOKE_WINDOWS_CMD="$WORK/windows" OVATION_SMOKE_QUIT_CMD="$WORK/quit" \
    STATE="$STATE" bash "$NOPROJ/scripts/smoke-launch.sh" 2>&1)"; SMOKE_ST=$?
check "a location never learned from a project cannot be measured" "$SMOKE_ST" "2" "$SMOKE_OUT"
check "and it names the project it asked, which is not there" \
    "$(says "$SMOKE_OUT" "no Xcode project at $NOPROJ/Ovation.xcodeproj")" "yes"
check "and it gives the command that makes the project, not a rebuild" \
    "$(says "$SMOKE_OUT" "it generates the project"):$(says "$SMOKE_OUT" "rebuild it")" "yes:no"
check "and nothing was launched" \
    "$([ -f "$STATE/launched" ] && echo launched || echo no)" "no"

mkdir -p "$NOPROJ/Ovation.xcodeproj" "$WORK/xcode-bin"
printf 'x\n' > "$NOPROJ/Ovation.xcodeproj/project.pbxproj"
printf '#!/bin/bash\necho "xcodebuild: error: the package list could not be read" >&2\nexit 74\n' \
    > "$WORK/xcode-bin/xcodebuild"
chmod +x "$WORK/xcode-bin/xcodebuild"
reset_state
SMOKE_OUT="$(PATH="$WORK/xcode-bin:$PATH" \
    OVATION_SMOKE_LAUNCH_CMD="$WORK/launch" OVATION_SMOKE_PIDS_CMD="$WORK/pids" \
    OVATION_SMOKE_WINDOWS_CMD="$WORK/windows" OVATION_SMOKE_QUIT_CMD="$WORK/quit" \
    STATE="$STATE" bash "$NOPROJ/scripts/smoke-launch.sh" 2>&1)"; SMOKE_ST=$?
check "a place Xcode could not name cannot be measured, with Xcode's own error" \
    "$SMOKE_ST:$(says "$SMOKE_OUT" "the package list could not be read")" "2:yes" "$SMOKE_OUT"

# ALREADY RUNNING. It refuses rather than acting on a process it did not start.
# Quitting one it found would be quitting Dan's running copy, which is exactly
# the mistake that once quit a live app in this estate.
reset_state
printf '4242\n' > "$STATE/pids"
smoke
check "an instance already running cannot be measured" "$SMOKE_ST" "2" "$SMOKE_OUT"
check "and it says one is already running" "$(says "$SMOKE_OUT" "already running")" "yes"
check "and it did not quit the process it found" \
    "$(wc -l < "$STATE/quit" | tr -d ' ')" "0"

# ---------------------------------------------------------------------------
# 2. THE LAUNCH FAILURES, each named, because they need different work (L11).
# ---------------------------------------------------------------------------
reset_state; : > "$STATE/pids_on_launch"
smoke
check "an app that never starts is a failure" "$SMOKE_ST" "1" "$SMOKE_OUT"
check "and it is reported as never having started" "$(says "$SMOKE_OUT" "never started")" "yes"

# Started, then gone before a window. A crash at launch, which is the exact
# fault the unhosted suite cannot see.
reset_state; printf '4242\n' > "$STATE/pids_on_launch"; printf '0\n' > "$STATE/windows"
printf '2\n' > "$STATE/dieafter"
smoke
check "an app that starts and then exits is a failure" "$SMOKE_ST" "1" "$SMOKE_OUT"
check "and that is NOT reported as never having started" \
    "$(says "$SMOKE_OUT" "never started")" "no"
check "it is reported as having exited" "$(says "$SMOKE_OUT" "exited")" "yes"

# Alive, no window. The process is up and nothing is on screen.
reset_state; printf '4242\n' > "$STATE/pids_on_launch"; printf '0\n' > "$STATE/windows"
smoke
check "an app that opens no window is a failure" "$SMOKE_ST" "1" "$SMOKE_OUT"
check "and it says no window appeared" "$(says "$SMOKE_OUT" "no window")" "yes"
check "and it still quit what it started, rather than leaving it running" \
    "$(grep -c '4242' "$STATE/quit")" "1"

# Two windows. PRD 41b and plan 1.13: a second window puts up a second copy of
# every launch notice, and dismissing one leaves the other standing (L238).
reset_state; printf '4242\n' > "$STATE/pids_on_launch"; printf '2\n' > "$STATE/windows"
smoke
check "more than one window is a failure" "$SMOKE_ST" "1" "$SMOKE_OUT"
check "and it says how many it found" "$(says "$SMOKE_OUT" "2 windows")" "yes"

# ---------------------------------------------------------------------------
# 3. THE PASS, and what it is allowed to rest on.
# ---------------------------------------------------------------------------
reset_state; printf '4242\n' > "$STATE/pids_on_launch"; printf '1\n' > "$STATE/windows"
smoke
check "one window, still alive, is a pass" "$SMOKE_ST" "0" "$SMOKE_OUT"
check "and it quit exactly the process it started, by that pid" \
    "$(tr -d ' \n' < "$STATE/quit")" "4242"

harness_clock SMOKE_CLOCK 3
seconds_waited() {
    local from
    from="$(harness_clock_time "$SMOKE_CLOCK")"
    smoke
    echo "$(( $(harness_clock_time "$SMOKE_CLOCK") - from )):$SMOKE_ST:$(says "$SMOKE_OUT" "$1")"
}
reset_state; : > "$STATE/pids_on_launch"
check "it gives up on an app that never starts once its four seconds have passed, however few looks that took" \
    "$(seconds_waited "never started")" "6:1:yes"
reset_state; printf '4242\n' > "$STATE/pids_on_launch"; printf '0\n' > "$STATE/windows"
check "and on a window that never opens, by the same four seconds" \
    "$(seconds_waited "no window")" "6:1:yes"
reset_state; printf '4242\n' > "$STATE/pids_on_launch"; printf '1\n' > "$STATE/windows"; : > "$STATE/stays"
check "and on an app that will not quit, which still passes and says so" \
    "$(seconds_waited "did NOT quit")" "6:0:yes"
check "having asked it to quit once" "$(grep -c '4242' "$STATE/quit")" "1"

harness_end
