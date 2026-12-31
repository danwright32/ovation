#!/bin/bash
# What a suite's stand-in waits with (ovation#1038).
#
#     stand-in-wait.sh while-exists  <path>   until the path is gone
#     stand-in-wait.sh until-exists  <path>   until the path is there
#     stand-in-wait.sh until-written <path>   until the file holds something
#     stand-in-wait.sh until-ended   <path>   until the process whose id the file
#                                             holds has ended
#
# A stand-in that slept for a while, or looked a set number of times and carried
# on, was timing the machine: on a busy one it carried on before the thing it
# waited for had happened. These wait for the thing itself. A stand-in that only
# has to be alive waits with `while-exists` on the suite's own temporary folder,
# so it ends when it is killed or when the suite is over, whichever comes first.
#
# Each also ends, with 1, once the folder the path is in has gone, so a suite
# that died leaves nothing waiting, and the three `until` waits give up after
# STAND_IN_LOOKS looks, about ten minutes, so a broken case fails rather than
# hangs. 0 is the thing waited for.
set -uo pipefail
HOW="${1:-}"
WHAT="${2:-}"
LOOKS="${STAND_IN_LOOKS:-12000}"
case "$HOW" in
    while-exists|until-exists|until-written|until-ended) ;;
    *) echo "REFUSED: '$HOW' is not a wait this has: while-exists, until-exists, until-written or until-ended." >&2; exit 64 ;;
esac
[ -n "$WHAT" ] || { echo "REFUSED: $HOW was given no path to watch." >&2; exit 64; }

happened() {
    local pid
    case "$HOW" in
        while-exists) [ ! -e "$WHAT" ] ;;
        until-exists) [ -e "$WHAT" ] ;;
        until-written) [ -s "$WHAT" ] ;;
        until-ended)
            pid="$(cat "$WHAT" 2>/dev/null)"
            case "$pid" in ''|*[!0-9]*) return 1 ;; esac
            case "$(ps -o stat= -p "$pid" 2>/dev/null)" in ''|Z*) return 0 ;; *) return 1 ;; esac ;;
    esac
}

looked=0
until happened; do
    [ -d "$(dirname "$WHAT")" ] || exit 1
    looked=$((looked + 1))
    if [ "$HOW" != while-exists ] && [ "$looked" -ge "$LOOKS" ]; then
        echo "GAVE UP: $HOW $WHAT, after $looked looks." >&2
        exit 1
    fi
    sleep 0.05
done
exit 0
