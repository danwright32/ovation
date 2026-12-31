#!/bin/bash
# Tests for scripts/lib/clock.sh and scripts/lib/clock.py, the clock every wait in
# these scripts reads and pauses by (ovation#1038).
#
# NOTHING HERE WAITS FOR REAL. `sleep` and `date` are stand-ins first on PATH that
# record what they were asked, so the real clock's half is judged by the commands
# it runs and a suite's half by the file it moves.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "wait clock tests" 22

require_target "scripts/lib/clock.sh"
require_target "scripts/lib/clock.py"
harness_temp_dir WORK
mkdir -p "$WORK/bin"
ASKED="$WORK/asked"
printf '#!/bin/bash\necho "slept $*" >> "%s"\n' "$ASKED" > "$WORK/bin/sleep"
printf '#!/bin/bash\necho "dated $*" >> "%s"\necho 4242\n' "$ASKED" > "$WORK/bin/date"
chmod +x "$WORK/bin/sleep" "$WORK/bin/date"

# with_clock <file or nothing> <shell text>: runs the text with the library loaded.
with_clock() {
    : > "$ASKED"
    OVATION_CLOCK="$1" PATH="$WORK/bin:$PATH" bash -c '. scripts/lib/clock.sh; '"$2" 2>&1
}
asked_for() { grep -c -- "$1" "$ASKED"; }

# 1. The real clock is the machine's, asked for nothing it was not told.
check "with no clock named, the time is the machine's" "$(with_clock "" clock_now)" "4242"
check "asked for once, in seconds" "$(cat "$ASKED")" "dated +%s"
with_clock "" 'clock_pause 1.5' > /dev/null
check "and a pause sleeps for what it was given" "$(cat "$ASKED")" "slept 1.5"

# 2. Held: time stands still across a pause, and the pause is a look, not the wait.
harness_clock HELD
check "a held clock reads the time in its file, before a pause and after" \
    "$(with_clock "$HELD" 'clock_now; clock_pause 60; clock_now' | tr '\n' ' ')" "1000 1000 "
check "and the pause did not sleep for its sixty seconds" \
    "$(asked_for 'slept 60'):$(asked_for 'slept ')" "0:1"
check "nor was the machine asked the time" "$(asked_for dated)" "0"

# 3. Moving: a step at each pause and none between.
harness_clock MOVING 5
check "a moving clock moves its step at each pause, and only then" \
    "$(with_clock "$MOVING" 'clock_now; clock_now; clock_pause 1; clock_now; clock_pause 1; clock_now' | tr '\n' ' ')" \
    "1000 1000 1005 1010 "
check "and the file says so to whoever reads it next" "$(cat "$MOVING")" "1010 5"

# 4. Parked: the pause stands until the file changes, and says it is standing. The
#    stand-in sleep changes the file at the third look, so nothing here is raced.
harness_clock PARKED parked
printf '#!/bin/bash\necho x >> "%s"\n[ -e "%s.parked" ] && echo standing >> "%s"\n[ "$(grep -c x "%s")" -lt 3 ] || echo 1700 > "%s"\n' \
    "$WORK/looks" "$PARKED" "$WORK/stood" "$WORK/looks" "$PARKED" > "$WORK/bin/sleep"
check "a parked pause returns once the clock is set, and the time is the new one" \
    "$(with_clock "$PARKED" 'clock_pause 1; clock_now')" "1700"
check "having looked until then rather than once" "$(grep -c x "$WORK/looks")" "3"
check "it says it is standing there while it is" "$(grep -c standing "$WORK/stood")" "2"
check "and stops saying it when it goes on" \
    "$([ -e "$PARKED.parked" ] && echo standing || echo gone)" "gone"

# 5. A CLOCK NOBODY MOVES ENDS THE WAIT BY NAME, or a broken case would hang.
printf '#!/bin/bash\n:\n' > "$WORK/bin/sleep"
OUT5="$(CLOCK_LOOKS=4 with_clock "$HELD" 'n=0; while :; do echo "look $((n+=1))"; clock_pause 1; done')"; ST5=$?
check "a wait on a clock nobody moves is refused" "$ST5" "70"
check "after the looks it is allowed" "$(grep -c '^look' <<< "$OUT5")" "5"
check "saying so" "$(grep -c "^REFUSED: OVATION_CLOCK names $HELD, which nobody moved in 4 looks" <<< "$OUT5")" "1"

# 6. A FILE THAT HOLDS NO TIME is refused, never read as zero, which would make
#    every deadline look a long way off.
refused_as() { with_clock "$1" 'clock_read; echo WENT-ON' | grep -cE "^REFUSED: .*$2|WENT-ON"; }
printf 'soon\n' > "$WORK/words"
printf '1000 backward\n' > "$WORK/odd"
check "a clock file that is not there is refused" "$(refused_as "$WORK/absent" 'holds no time')" "1"
check "so is one holding words" "$(refused_as "$WORK/words" 'holds no time')" "1"
check "and one that moves in no way this knows" "$(refused_as "$WORK/odd" 'does not say how it moves')" "1"

# 7. PYTHON READS THE SAME FILE.
py_clock() { OVATION_CLOCK="$1" PYTHONPATH=scripts/lib PYTHONDONTWRITEBYTECODE=1 python3 -c "$2" 2>&1; }
check "Python reads the time a suite set" "$(py_clock "$MOVING" 'import clock; print(clock.now())')" "1010.0"
check "and looks again soon, since somebody else moves it" \
    "$(py_clock "$MOVING" 'import clock; print(clock.slice_of(60) < 1, clock.slice_of(0.001))')" "True 0.001"
check "with none named it is the machine's steady clock, and a wait is the whole wait" \
    "$(py_clock "" 'import clock, time; a = time.monotonic(); b = clock.now(); print(a <= b <= time.monotonic(), clock.slice_of(60))')" "True 60"
check "and a file with no time in it is refused by name" \
    "$(py_clock "$WORK/absent" 'import clock; clock.now()' | grep -c '^REFUSED: OVATION_CLOCK names .*holds no time')" "1"

harness_end
