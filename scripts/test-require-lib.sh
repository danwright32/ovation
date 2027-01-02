#!/bin/bash
# A script whose library is missing refuses, and every library is loaded by a
# dot command straight after require_lib has checked that same path.
#
# ovation#399. Bash's `.` on a missing file carries on, so check-ci-workflow.sh
# with its libraries absent printed a true summary of nothing and exited 0.
# require_lib checks and never loads: the Slack drafts gate cannot follow a
# function that sources its own argument (claude-config#5056), and reads a dot
# command whose path is written out.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "require lib tests" 11

LIB="scripts/lib/require.sh"
require_target "$LIB"
harness_temp_dir WORK
ROOT="$PWD"

# 1 and 2. The helper itself: a missing library refuses with 70 and names it.
OUT="$( bash -c ". '$ROOT/$LIB'; require_lib '$WORK/nope.sh'; echo CARRIED-ON" 2>&1 )"; ST=$?
check "a missing library refuses with exit 70" "$ST" "70" "$OUT"
check "and nothing after it runs" "$(printf '%s' "$OUT" | grep -c CARRIED-ON)" "0"
check "and it names the missing file" "$(printf '%s' "$OUT" | grep -c "nope.sh is missing")" "1"

# 3. The CONTROL: a present library passes the check, the dot command after it
#    loads it, and the script carries on.
printf 'lib_says() { echo LOADED; }\n' > "$WORK/present.sh"
OUT="$( bash -c ". '$ROOT/$LIB'; require_lib '$WORK/present.sh'; . '$WORK/present.sh'; lib_says" 2>&1 )"; ST=$?
check "a present library passes the check, loads, and the script carries on" "$ST:$OUT" "0:LOADED" "$OUT"
OUT="$( bash -c ". '$ROOT/$LIB'; require_lib '$WORK/present.sh'; type lib_says >/dev/null 2>&1 && echo LOADED || echo NOT-LOADED" 2>&1 )"
check "require_lib on its own loads nothing" "$OUT" "NOT-LOADED"

# 4. THE MEASURED CASE, on a copy of this tree with one library removed: the CI
#    workflow check refuses rather than summarising nothing and passing.
COPY="$WORK/tree"; mkdir -p "$COPY"
cp -R scripts .github "$COPY"/
( cd "$COPY" && git init -q -b main ) >/dev/null 2>&1
rm "$COPY/scripts/lib/workflow-text.sh"
in_copy() { ( cd "$COPY" && bash scripts/check-ci-workflow.sh ); }
check_exit "the CI workflow check with a library missing refuses with 70, never 0" 70 in_copy

# 5. And with require.sh ITSELF missing, the bootstrap line refuses too.
rm "$COPY/scripts/lib/require.sh"
check_exit "with the helper itself missing, it still refuses with 70" 70 in_copy
OUT="$(in_copy 2>&1)"
check "and names it" "$(grep -c 'lib/require.sh: No such file' <<< "$OUT")" "1" "$OUT"

# 6. THE CLASS, not the instance (L30): in every script that is not a test, a
#    file is loaded only by the bootstrap line or by a dot command on the line
#    straight after require_lib of the same path, and every require_lib is
#    followed by that dot command. Enumerated from the tree, so a script added
#    tomorrow is covered without anybody listing it (L41, L96).
pairing_scan() {
    awk -v file="$2" '
        function path(s) { sub(/^[[:space:]]*(require_lib|\.|source)[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
        function unloaded() { if (prev != "") print "    require_lib not followed by its load in " file ": " prev }
        /lib\/require\.sh" \|\| exit 70$/ { unloaded(); prev = ""; next }
        /^[[:space:]]*(\.|source)[[:space:]]+"/ {
            if (prev == "" || path($0) != prev) print "    load not straight after require_lib of its path in " file ": " $0
            prev = ""; next
        }
        { unloaded() }
        /^[[:space:]]*require_lib[[:space:]]+"/ { prev = path($0); next }
        { prev = "" }
        END { unloaded() }
    ' "$1"
}
UNPAIRED="$(
    { find "$ROOT/scripts" -name '*.sh' ! -name 'test-*' ! -name 'require.sh' -type f; echo "$ROOT/scripts/git-hooks/pre-push"; } |
    while IFS= read -r f; do pairing_scan "$f" "${f#"$ROOT"/}"; done
)"
[ -n "$UNPAIRED" ] && printf '%s\n' "$UNPAIRED" >&2
check "every library is loaded straight after require_lib checks the same path" \
    "$(printf '%s' "$UNPAIRED" | grep -c .)" "0"

# 7. And the scan is seen to catch both halves, on a script written here.
printf '#!/bin/bash\nrequire_lib "a.sh"\necho x\n. "b.sh"\n' > "$WORK/unpaired.sh"
check "the pairing scan names a check with no load and a load with no check" \
    "$(pairing_scan "$WORK/unpaired.sh" unpaired.sh | grep -c .)" "2"
printf '. "$HERE/lib/require.sh" || { echo "a message of its own"; exit 70; }\n' > "$WORK/wordy.sh"
check "and a load of the helper that carries words of its own, which every script would copy" \
    "$(pairing_scan "$WORK/wordy.sh" wordy.sh | grep -c .)" "1"

harness_end
