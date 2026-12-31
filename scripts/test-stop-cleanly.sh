#!/bin/bash
# Tests for scripts/lib/stop-cleanly.sh, how a script that holds a lock stops when
# it is told to (ovation#703). Each script here signals ITSELF at the moment its
# case is about, so nothing is raced. The runner and the regenerator are driven
# through the same moment, with the real lock, in their own suites.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "clean stop tests" 12

TARGET="scripts/lib/stop-cleanly.sh"
require_target "$TARGET"

# stopping <shell text>: a script whose cleanup says it ran. python3 starts it with
# INT as a terminal would leave it, since a background shell ignores it.
stopping() {
    python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv("/bin/bash", ["bash", "-c", sys.argv[1]])' '
        set -uo pipefail
        . scripts/lib/stop-cleanly.sh
        cleanup() { echo "CLEANED held=${HELD:-no}"; '"${DURING_CLEANUP:-true}"'; }
        stop_cleanly_with cleanup
        '"$1"
}
# said_and_status <shell text>: what it printed and what it exited with, on one line.
said_and_status() { local out status; out="$(stopping "$1" 2>&1)"; status=$?; printf '%s%s' "$(tr '\n' ' ' <<< "$out")" "$status"; }

check "a script that ends by itself cleans up once and keeps its status" \
    "$(said_and_status 'exit 3')" "CLEANED held=no 3"
check "one that ends well ends with 0" "$(said_and_status 'true')" "CLEANED held=no 0"
check "one stopped with TERM goes no further, and exits 143" \
    "$(said_and_status 'kill -TERM $$; echo WENT-ON')" "CLEANED held=no 143"
check "one stopped with INT exits 130" \
    "$(said_and_status 'kill -INT $$; echo WENT-ON')" "CLEANED held=no 130"

# A STOP THAT LANDS DURING A TAKE waits for the note that the lock is held.
TAKE='take() { kill -TERM $$; true; HELD=yes; echo TOOK; }; '
check "a stop during a take is held back until the take is noted, and then stops" \
    "$(said_and_status "$TAKE"'finish_before_stopping take; echo WENT-ON')" "TOOK CLEANED held=yes 143"
check "without that the cleanup does not know of the lock, which is the fault" \
    "$(said_and_status "$TAKE"'take; echo WENT-ON')" "CLEANED held=no 143"
check "a take with no stop passes its own status on" \
    "$(said_and_status 'no() { return 4; }; finish_before_stopping no; echo "GAVE $?"')" "GAVE 4 CLEANED held=no 0"
check "with its arguments whole" \
    "$(said_and_status 'n() { echo "$# [$2]"; }; finish_before_stopping n a "b c"')" "2 [b c] CLEANED held=no 0"
check "and a stop after it stops at once" \
    "$(said_and_status 'finish_before_stopping true; kill -TERM $$; echo WENT-ON')" "CLEANED held=no 143"

# A SECOND STOP DURING THE CLEANUP, and a cleanup whose last command fails.
check "a second signal does not cut the cleanup short or change the status" \
    "$(DURING_CLEANUP='kill -INT $$; kill -TERM $$; echo FINISHED' said_and_status 'kill -TERM $$')" \
    "CLEANED held=no FINISHED 143"
check "a cleanup that ends in a failure does not change a stop's status" \
    "$(DURING_CLEANUP=false said_and_status 'kill -TERM $$')" "CLEANED held=no 143"
check "nor a script's own" "$(DURING_CLEANUP=false said_and_status 'exit 5')" "CLEANED held=no 5"

harness_end
