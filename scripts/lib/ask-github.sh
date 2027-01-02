#!/bin/bash
_ASK_GITHUB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ask_github.py"
[ -f "${_ASK_GITHUB}" ] || { echo "REFUSED: ${_ASK_GITHUB} is missing, so GitHub could not be asked and nothing was checked." >&2; exit 70; }

ask_github_by() { python3 "${_ASK_GITHUB}" "$@"; }
ask_github() { ask_github_by gh "$@"; }
every_from_github() { ask_github_by every "$@"; }

ask_github_within() {
    export OVATION_GITHUB_UNTIL="${_ASK_GITHUB_FROM_OUTSIDE:-$(ask_github_by until "$1")}"
}

_ASK_GITHUB_FROM_OUTSIDE="${OVATION_GITHUB_UNTIL:-}"
ask_github_within 150
