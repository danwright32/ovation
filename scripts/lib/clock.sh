#!/bin/bash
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
