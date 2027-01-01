#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "stand-in wait tests" 14

TARGET="scripts/lib/stand-in-wait.sh"
require_target "$TARGET"
harness_temp_dir WORK
mkdir -p "$WORK/bin" "$WORK/box"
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

echo 4242 > "$WORK/box/pid"
printf '#!/bin/bash\n[ -e "%s" ] && echo Z+ || echo S+\n' "$WORK/box/ended" > "$WORK/bin/ps"
chmod +x "$WORK/bin/ps"
at_look 3 ": > '$WORK/box/ended'"
check_exit "until-ended ends when the process has, though nobody has waited for it" \
    0 waits until-ended "$WORK/box/pid"
check "and not before" "$(looks)" "3"

mkdir -p "$WORK/gone"; at_look 2 "rm -rf '$WORK/gone'"
check_exit "a wait whose folder has gone ends, as a wait that was not met" \
    1 waits until-exists "$WORK/gone/never"

at_look 99 true
OUT="$(STAND_IN_LOOKS=4 waits until-exists "$WORK/box/never" 2>&1)"; ST=$?
check "a wait that is never met gives up" "$ST" "1" "$OUT"
check "naming what it waited for" "$(grep -c "^GAVE UP: until-exists $WORK/box/never, after 4 looks" <<< "$OUT")" "1"
OUT="$(STAND_IN_LOOKS=1 waits while-exists "$WORK/box/there" 2>&1)"; ST=$?
check "a hold nobody lets go of ends too, after twenty times as many looks" \
    "$ST:$(grep -c "^GAVE UP: while-exists $WORK/box/there, after 20 looks" <<< "$OUT")" "1:1" "$OUT"

check_exit "a wait it does not have is refused" 64 waits until-quiet "$WORK/box"
check_exit "and so is one given nothing to watch" 64 waits while-exists

harness_end
