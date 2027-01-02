#!/bin/bash
# The hosted suite that draws a settled design's built side, and whether it exists.
#
#     design_score_suite <screen>                  prints its name
#     design_score_suite_drawn <suite> <folder>    0 when a struct of that name is there
#
# A settled design called invoice-list.html is drawn by InvoiceListDesignScoreTests.
# design_score_suite_drawn returns 0 when a file under the folder declares that
# struct in its code, 1 when none does, and 2 when the folder could not be read.
#
# ONE RULE FOR BOTH CALLERS (ovation#1172): scripts/design-score.sh sources it to
# find the suite it runs, and scripts/check-settled-designs.sh runs it to refuse a
# settled design no suite draws, so the push gate and the score cannot disagree on
# which suite a design needs.
design_score_suite() {
    awk -F- '{ for (i = 1; i <= NF; i++) printf "%s%s", toupper(substr($i, 1, 1)), substr($i, 2) }' <<< "$1"
    printf 'DesignScoreTests\n'
}

design_score_suite_drawn() {
    local declares="struct $1([^A-Za-z0-9_]|\$)" named status file code
    named="$(grep -rlsE --include='*.swift' "$declares" "$2")"; status=$?
    [ "$status" -eq 0 ] || return "$status"
    while IFS= read -r file; do
        code="$(python3 "$(dirname "${BASH_SOURCE[0]}")/swift_code.py" --code-only "$file")" || return 2
        grep -qE "$declares" <<< "$code" && return 0
    done <<< "$named"
    return 1
}
