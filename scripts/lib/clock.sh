#!/bin/bash
# The clock every wait in these scripts reads and pauses by (ovation#1038).
#
# A wait with a deadline has to be tested, and a test that lets a real deadline
# run is asserting about how busy the machine is: on 2026-12-30 one full suite
# run at a load average near 60 crossed a two second deadline its case never
# meant to reach. So a wait asks `clock_now` for the time and `clock_pause` for
# its pause, and a suite names a file in OVATION_CLOCK that IS the time.
#
#     clock_now            whole seconds
#     clock_pause <secs>   the wait between two looks
#
# With OVATION_CLOCK unset these are `date +%s` and `sleep`, and nothing else.
# With it set, the file's first line is the time and how it moves:
#
#     1000          held. Time stands still, so only an event ends the wait.
#     1000 5        moves five seconds at each pause, so a deadline is reached
#                   after a fixed number of looks however slow each one is.
#     1000 parked   the next pause does not return until the file changes. The
#                   pause leaves "<file>.parked" while it stands there, so a suite
#                   can change the world while the wait is certainly not looking.
#
# A file that cannot be read is refused rather than taken as zero, and a wait
# that stands on a clock nobody moves gives up after CLOCK_LOOKS looks, so a
# broken case fails by name rather than hanging. Suites write the file through
# harness_clock and harness_clock_set in lib/test-harness.sh. lib/clock.py is the
# same clock for the Python scripts.
#
# Sourced, never run on its own.
CLOCK_LOOK_SECONDS="${CLOCK_LOOK_SECONDS:-0.02}"
CLOCK_LOOKS="${CLOCK_LOOKS:-20000}"
CLOCK_LOOKED=0
CLOCK_SECONDS=0
CLOCK_MOVES=""

clock_read() {
    local line=""
    { IFS= read -r line < "${OVATION_CLOCK}"; } 2>/dev/null
    CLOCK_SECONDS="${line%% *}"
    CLOCK_MOVES=""
    [ "${CLOCK_SECONDS}" = "${line}" ] || CLOCK_MOVES="${line#* }"
    case "${CLOCK_SECONDS}" in
        ''|*[!0-9]*) clock_refuse "holds no time ('${line}')" ;;
    esac
    case "${CLOCK_MOVES}" in
        ''|parked) ;;
        *[!0-9]*) clock_refuse "does not say how it moves ('${line}')" ;;
    esac
}

clock_refuse() {
    echo "REFUSED: OVATION_CLOCK names ${OVATION_CLOCK}, which $1." >&2
    exit 70
}

clock_now() {
    if [ -z "${OVATION_CLOCK:-}" ]; then
        date +%s
        return
    fi
    clock_read
    printf '%s\n' "${CLOCK_SECONDS}"
}

clock_look() {
    CLOCK_LOOKED=$((CLOCK_LOOKED + 1))
    [ "${CLOCK_LOOKED}" -le "${CLOCK_LOOKS}" ] \
        || clock_refuse "nobody moved in ${CLOCK_LOOKS} looks, so this wait would never end"
    sleep "${CLOCK_LOOK_SECONDS}"
}

clock_pause() {
    if [ -z "${OVATION_CLOCK:-}" ]; then
        sleep "$1"
        return
    fi
    clock_look
    clock_read
    if [ "${CLOCK_MOVES}" = parked ]; then
        : > "${OVATION_CLOCK}.parked"
        while [ "${CLOCK_MOVES}" = parked ]; do
            clock_look
            clock_read
        done
        rm -f "${OVATION_CLOCK}.parked"
    elif [ -n "${CLOCK_MOVES}" ]; then
        printf '%s %s\n' "$((CLOCK_SECONDS + CLOCK_MOVES))" "${CLOCK_MOVES}" > "${OVATION_CLOCK}.$$"
        mv "${OVATION_CLOCK}.$$" "${OVATION_CLOCK}"
    fi
}
