#!/bin/bash
set -uo pipefail
HOW="${1:-}"
WHAT="${2:-}"
LOOKS="${STAND_IN_LOOKS:-12000}"
case "$HOW" in
    while-exists|until-exists|until-written|until-ended) ;;
    *) echo "REFUSED: '$HOW' is not a wait this has: while-exists, until-exists, until-written or until-ended." >&2; exit 64 ;;
esac
[ -n "$WHAT" ] || { echo "REFUSED: $HOW was given no path to watch: stand-in-wait.sh $HOW <path>." >&2; exit 64; }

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

[ "$HOW" != while-exists ] || LOOKS=$((LOOKS * 20))
looked=0
until happened; do
    [ -d "$(dirname "$WHAT")" ] || exit 1
    looked=$((looked + 1))
    if [ "$looked" -ge "$LOOKS" ]; then
        echo "GAVE UP: $HOW $WHAT, after $looked looks." >&2
        exit 1
    fi
    sleep 0.05
done
exit 0
