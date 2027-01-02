#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. scripts/lib/test-harness.sh
harness_begin "gate unmeasured tests" 8

HOOK="scripts/git-hooks/pre-push"
require_target "$HOOK"
harness_temp_dir WORK
mkdir -p "$WORK/scripts"

JUDGE="$(sed -n '/^gate_check() {$/,/^}$/p' "$HOOK")"
CALLS="$(grep -E '^gate_check +check-' "$HOOK")"

judged() {
    local name
    name="$(awk '{ print $2 }' <<< "$1")"
    printf '#!/bin/bash\necho "CANNOT MEASURE: nothing was read."\nexit %s\n' "$2" > "$WORK/scripts/$name"
    chmod +x "$WORK/scripts/$name"
    REPO_ROOT="$WORK" bash -c "$(printf 'UNMEASURED=""\n%s\n%s\necho WENT-ON\n' "$JUDGE" "$1")" 2>&1
}

lets_through() {
    while IFS= read -r line; do
        grep -q '^WENT-ON$' <<< "$(judged "$line" "$1")" && awk '{ print $2 }' <<< "$line"
    done <<< "$CALLS"
}

check "every check the gate runs was judged" \
    "$([ "$(grep -c . <<< "$CALLS")" -gt 40 ] && echo yes)" "yes" "$CALLS"
check "only the checks a machine may be unable to answer let a push through unread" \
    "$(lets_through 2 | sort | tr '\n' ' ')" \
    "check-app-icon-current.sh check-ci-workflow.sh check-custody-not-staged.sh check-identity-leaks.sh check-merged-with-main.sh check-ported-artifacts.sh check-push-closing-keywords.sh check-review-samples-absent.sh check-xcode-project-current.sh "
check "and the plan's check, by the code it has for a sibling app that is not here" \
    "$(lets_through 3 | tr '\n' ' ')" "check-plan-claims.sh "

OUT="$(judged 'gate_check check-new.sh "a new rule was broken."' 2)"
check "a check added to the gate that read nothing stops the push" \
    "$(grep -c '^WENT-ON$' <<< "$OUT")" "0" "$OUT"
check "and it says nothing was read, never that the rule was broken" \
    "$(grep -c 'checked nothing' <<< "$OUT"):$(grep -c 'a new rule was broken' <<< "$OUT")" "1:0" "$OUT"
OUT="$(judged 'gate_check check-new.sh "a new rule was broken." 2' 2)"
check "one the gate lists goes on, and the gate says it went unchecked" \
    "$(grep -c '^WENT-ON$' <<< "$OUT"):$(grep -c 'went unchecked' <<< "$OUT")" "1:1" "$OUT"
OUT="$(judged 'gate_check check-new.sh "a new rule was broken." 2' 4)"
check "and its 4, a fault in the tree, still stops the push" \
    "$(grep -c '^WENT-ON$' <<< "$OUT")" "0" "$OUT"
OUT="$(judged 'gate_check check-new.sh "a new rule was broken."' 1)"
check "a finding still stops it with the rule that was broken" \
    "$(grep -c '^WENT-ON$' <<< "$OUT"):$(grep -c 'a new rule was broken' <<< "$OUT")" "0:1" "$OUT"

harness_end
