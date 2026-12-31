#!/bin/bash
# How a script that holds a lock stops when it is told to (ovation#703).
#
#     stop_cleanly_with <cleanup function>    sets the traps, once
#     finish_before_stopping <command> ...    holds a stop back until it returns
#
# INT and TERM end the script with 130 and 143, and the cleanup runs on every way
# out, once. Three faults this is the one home for:
#
# A STOP THAT LANDS WHILE A LOCK IS BEING TAKEN. The lock is a folder, and the
# script notes that it holds it on the next line. A signal between the two ran a
# cleanup that did not know about the folder and left it planted, where it blocks
# every build on the Mac. So the take and the note go through
# finish_before_stopping, and the stop follows straight after them.
#
# A STATUS THAT IS NOT THE STOP'S. CI once recorded 0 for a run stopped with TERM
# (run 50426253193), on a bash this Mac does not have. So the status is kept in a
# variable the moment the signal arrives and is what the script exits with,
# whatever the shell itself carries through its traps.
#
# A SECOND SIGNAL DURING THE CLEANUP, which is what pressing Ctrl+C twice is. It
# is ignored, so a cleanup that has begun finishes.
#
# bash runs a trap when the command in front of it returns, so a signal sent to
# the script alone takes effect when that command ends.
#
# Sourced, never run on its own.
STOP_STATUS=""
STOP_HELD_BACK=""
STOP_CLEANUP=""

stop_cleanly_with() {
    STOP_CLEANUP="$1"
    trap stop_on_the_way_out EXIT
    trap 'stop_asked 130' INT
    trap 'stop_asked 143' TERM
}

stop_asked() {
    STOP_STATUS="$1"
    [ -n "${STOP_HELD_BACK}" ] || exit "$1"
}

stop_on_the_way_out() {
    local status=$?
    trap '' INT TERM
    "${STOP_CLEANUP}"
    exit "${STOP_STATUS:-${status}}"
}

finish_before_stopping() {
    local status
    STOP_HELD_BACK=1
    "$@"
    status=$?
    STOP_HELD_BACK=""
    [ -z "${STOP_STATUS}" ] || exit "${STOP_STATUS}"
    return "${status}"
}
