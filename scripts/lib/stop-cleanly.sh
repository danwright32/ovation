#!/bin/bash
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
    status="${STOP_STATUS:-${status}}"
    "${STOP_CLEANUP}" "${status}"
    exit "${status}"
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
