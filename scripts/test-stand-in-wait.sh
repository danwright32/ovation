#!/bin/bash
# Tests for scripts/lib/stand-in-wait.sh, what a suite's stand-in waits with
# (ovation#1038). `sleep` is a stand-in that makes the thing waited for happen at
# the look the case chooses, so no case depends on two processes keeping time.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "stand-in wait tests" 13

TARGET="scripts/lib/stand-in-wait.sh"
require_target "$TARGET"
harness_temp_dir WORK
mkdir -p "$WORK/bin" "$WORK/box"
# at_look <n> <shell text>: runs the text at the nth pause.
at_look() {
    rm -f "$WORK/looks"
    printf '#!/bin/bash\necho x >> "%s"\n[ "$(grep -c x "%s")" -ne %s ] || { %s; }\n' \
        "$WORK/looks" "$WORK/looks" "$1" "$2" > "$WORK/bin/sleep"
    chmod +x "$WORK/bin/sleep"
}
waits() { PATH="$WORK/bin:$PATH" bash "$TARGET" "$@"; }
looks() { grep -c x "$WORK/looks" 2>/dev/null; }

: > "$WORK/box/here"; at_look 3 "rm -f '$WORK/box/here'"
check_exit "while-exists ends when the path goes" 0 waits while-exists "$WORK/box/here"
check "and not before" "$(looks)" "3"
at_look 3 ": > '$WORK/box/there'"
check_exit "until-exists ends when the path comes" 0 waits until-exists "$WORK/box/there"
check "and not before" "$(looks)" "3"
at_look 3 "echo said > '$WORK/box/there'"
check_exit "until-written ends when the file holds something, not when it is only there" \
    0 waits until-written "$WORK/box/there"
check "and not before" "$(looks)" "3"

# A PROCESS THAT HAS ENDED BUT WAS NEVER WAITED FOR still answers a signal, so
# until-ended reads its state. The state is a stand-in `ps` here.
echo 4242 > "$WORK/box/pid"
printf '#!/bin/bash\n[ -e "%s" ] && echo Z+ || echo S+\n' "$WORK/box/ended" > "$WORK/bin/ps"
chmod +x "$WORK/bin/ps"
at_look 3 ": > '$WORK/box/ended'"
check_exit "until-ended ends when the process has, though nobody has waited for it" \
    0 waits until-ended "$WORK/box/pid"
check "and not before" "$(looks)" "3"

# A SUITE THAT DIED LEAVES NOTHING WAITING: its folder goes, and so does the wait.
mkdir -p "$WORK/gone"; at_look 2 "rm -rf '$WORK/gone'"
check_exit "a wait whose folder has gone ends, as a wait that was not met" \
    1 waits until-exists "$WORK/gone/never"

# AND ONE THAT IS NEVER MET GIVES UP BY NAME.
at_look 99 true
OUT="$(STAND_IN_LOOKS=4 waits until-exists "$WORK/box/never" 2>&1)"; ST=$?
check "a wait that is never met gives up" "$ST" "1"
check "naming what it waited for" "$(grep -c "^GAVE UP: until-exists $WORK/box/never, after 4 looks" <<< "$OUT")" "1"

check_exit "a wait it does not have is refused" 64 waits until-quiet "$WORK/box"
check_exit "and so is one given nothing to watch" 64 waits while-exists

harness_end
