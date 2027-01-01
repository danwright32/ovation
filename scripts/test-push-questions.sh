#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "push question tests" 20

TARGET="scripts/check-push-questions.sh"
require_target "$TARGET"
harness_temp_dir WORK

judge() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }
stage() {
    mkdir -p "$1/scripts/lib" "$1/scripts/git-hooks"
    cp scripts/lib/pushed-commits.sh "$1/scripts/lib/pushed-commits.sh"
    cat > "$1/scripts/git-hooks/pre-push"
}

OUT="$(judge "$PWD")"; ST=$?
check "this tree asks what a push sends and changes one way" "$ST" "0" "$OUT"
check "and the guard says how much it read" \
    "$(grep -cE '^OK: the push gate and [1-9][0-9]+ script\(s\) read' <<< "$OUT")" "1" "$OUT"

stage "$WORK/sound" <<'GATE'
#!/bin/bash
# An older gate ran git diff --name-only here, and read PUSH_LINES in a loop.
REPO_ROOT="$(git rev-parse --show-toplevel)"
PUSH_LINES="$(cat)"
. "${REPO_ROOT}/scripts/lib/pushed-commits.sh"
if [ -n "${PUSH_LINES}" ] && DELETIONS="$(pushed_deletions <<< "${PUSH_LINES}")"; then
    exit 0
fi
if [ -z "${PUSH_LINES//[[:space:]]/}" ]; then
    exit 1
fi
export OVATION_PUSH_LINES="${PUSH_LINES}"
unset OVATION_PUSH_LINES
if ! PUSHED_PATHS="$(pushed_paths "${1:-}" <<< "${PUSH_LINES}" 2>&1)"; then
    PUSHED_PATHS=""
fi
GATE
cat > "$WORK/sound/scripts/check-reader.sh" <<'READER'
#!/bin/bash
. "$(dirname "$0")/lib/pushed-commits.sh"
pushed_report_with "${OVATION_PUSH_REMOTE:-}" git <<< "${OVATION_PUSH_LINES}"
git rev-parse HEAD
READER
cat > "$WORK/sound/scripts/check-other.sh" <<'OTHER'
#!/bin/bash
git merge-base origin/main HEAD
git rev-list --count HEAD
OTHER
OUT="$(judge "$WORK/sound")"; ST=$?
check "STILL POSSIBLE: a gate that asks the library everything, and a script that reads a push through it, pass" \
    "$ST:$(grep -c '^OK: the push gate and 2 script(s) read' <<< "$OUT")" "0:1" "$OUT"

stage "$WORK/as-it-was" <<'GATE'
#!/bin/bash
REPO_ROOT="$(git rev-parse --show-toplevel)"
PUSH_LINES="$(cat)"
ZERO_SHA="0000000000000000000000000000000000000000"
EMPTY_TREE="$(git hash-object -t tree /dev/null 2>/dev/null)"
PUSHED_PATHS=""
RANGE_UNKNOWN=""
while [ -z "${RANGE_UNKNOWN}" ] && read -r _local_ref local_sha _remote_ref remote_sha; do
    base=""
    if [ "${remote_sha}" != "${ZERO_SHA}" ] && git cat-file -e "${remote_sha}^{commit}" 2>/dev/null; then
        base="${remote_sha}"
    else
        oldest="$(pushed_commits "${1:-}" "${local_sha}" "${remote_sha}" 2>/dev/null | tail -1)"
        base="$(git rev-parse -q --verify "${oldest}^" 2>/dev/null)"
    fi
    if ! paths="$(git diff --name-only "${base}" "${local_sha}" 2>/dev/null)"; then
        RANGE_UNKNOWN=1
        break
    fi
    PUSHED_PATHS="${PUSHED_PATHS}${paths}
"
done <<< "${PUSH_LINES}"
GATE
OUT="$(judge "$WORK/as-it-was")"; ST=$?
check "the gate as it was, working out a push's files in a loop of its own, is refused" "$ST" "1" "$OUT"
check "for the git diff that counted what main had merged in as the branch's own" \
    "$(grep -c 'scripts/git-hooks/pre-push:16: the gate runs git diff --name-only itself' <<< "$OUT")" "1" "$OUT"
check "for each other question it put to git" \
    "$(grep -c 'pre-push:5: the gate runs git hash-object' <<< "$OUT")$(grep -c 'pre-push:10: the gate runs git cat-file' <<< "$OUT")$(grep -c 'pre-push:14: the gate runs git rev-parse -q' <<< "$OUT")" \
    "111" "$OUT"
check "and for reading the refs of the push itself" \
    "$(grep -c 'pre-push:22: the gate reads the refs of the push itself' <<< "$OUT")" "1" "$OUT"
check "asking git which folder this is stays allowed" "$(grep -c 'pre-push:2:' <<< "$OUT")" "0" "$OUT"
check "and it says where the question belongs" "$(grep -c 'Ask a pushed_ function of scripts/lib/pushed-commits.sh' <<< "$OUT")" "1" "$OUT"

stage "$WORK/piped" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
printf '%s\n' "${PUSH_LINES}" | awk '{ print $2 }'
GATE
OUT="$(judge "$WORK/piped")"; ST=$?
check "a gate that hands the refs to another program is refused" \
    "$ST:$(grep -c 'pre-push:3: the gate hands the refs of the push to printf' <<< "$OUT")" "1:1" "$OUT"

stage "$WORK/beside" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
COUNT="$(grep -c . <<< "${PUSH_LINES}")"
GATE
OUT="$(judge "$WORK/beside")"; ST=$?
check "and so is one that reads them with a program that is not the library's" \
    "$ST:$(grep -c 'pre-push:3: the gate reads the refs of the push itself' <<< "$OUT")" "1:1" "$OUT"

stage "$WORK/deaf" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
printf '#!/bin/bash\n# pushed_report_with is what this should ask.\nwhile read -r a b c d; do echo "$b"; done <<< "${OVATION_PUSH_LINES}"\n' \
    > "$WORK/deaf/scripts/check-reader.sh"
OUT="$(judge "$WORK/deaf")"; ST=$?
check "a script handed the refs of a push that asks no pushed_ function is refused, a comment naming one or not" \
    "$ST:$(grep -c 'scripts/check-reader.sh:3: it is handed the refs of a push and asks no pushed_ function' <<< "$OUT")" "1:1" "$OUT"

stage "$WORK/walker" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
printf '#!/bin/bash\npushed_report_with origin git <<< "${OVATION_PUSH_LINES}"\ngit rev-list "$1" --not --remotes=origin\n' \
    > "$WORK/walker/scripts/check-reader.sh"
OUT="$(judge "$WORK/walker")"; ST=$?
check "one that asks the library and then walks history itself is refused too" \
    "$ST:$(grep -c 'scripts/check-reader.sh:3: it is handed the refs of a push and walks history with rev-list itself' <<< "$OUT")" "1:1" "$OUT"

stage "$WORK/copy" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
printf '#!/bin/bash\npushed_paths() {\n    git diff --name-only "$1" "$2"\n}\n' > "$WORK/copy/scripts/lib/other.sh"
OUT="$(judge "$WORK/copy")"; ST=$?
check "a pushed_ function written outside the library is refused" \
    "$ST:$(grep -c 'scripts/lib/other.sh:2: pushed_paths is written here' <<< "$OUT")" "1:1" "$OUT"

stage "$WORK/suite" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
printf '#!/bin/bash\npushed_paths() { :; }\ngit rev-list "${OVATION_PUSH_LINES}"\n' > "$WORK/suite/scripts/test-something.sh"
OUT="$(judge "$WORK/suite")"; ST=$?
check "a test suite is not read, because it stages pushes of its own" "$ST" "0" "$OUT"

stage "$WORK/python" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
printf '#!/usr/bin/env python3\nimport os\ndef pushed_refs():\n    return os.environ.get("OVATION_PUSH_LINES")\n' \
    > "$WORK/python/scripts/check-reader.py"
OUT="$(judge "$WORK/python")"; ST=$?
check "a Python script handed the refs is held to the same question" \
    "$ST:$(grep -c 'scripts/check-reader.py:4: it is handed the refs of a push and asks no pushed_ function' <<< "$OUT")" "1:1" "$OUT"
check "and a Python function of its own is not taken for one of the library's" "$(grep -c 'is written here' <<< "$OUT")" "0" "$OUT"

mkdir -p "$WORK/no-gate/scripts/lib"
cp scripts/lib/pushed-commits.sh "$WORK/no-gate/scripts/lib/pushed-commits.sh"
OUT="$(judge "$WORK/no-gate")"; ST=$?
check "a tree with no push gate cannot be measured, which is not a pass" "$ST:$(grep -c '^CANNOT MEASURE' <<< "$OUT")" "2:1" "$OUT"
stage "$WORK/no-library" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
rm "$WORK/no-library/scripts/lib/pushed-commits.sh"
OUT="$(judge "$WORK/no-library")"; ST=$?
check "nor can one with no library" "$ST:$(grep -c '^CANNOT MEASURE' <<< "$OUT")" "2:1" "$OUT"
stage "$WORK/empty-library" <<'GATE'
#!/bin/bash
PUSH_LINES="$(cat)"
GATE
printf '#!/bin/bash\n' > "$WORK/empty-library/scripts/lib/pushed-commits.sh"
OUT="$(judge "$WORK/empty-library")"; ST=$?
check "nor one whose library answers nothing" "$ST:$(grep -c 'defines no pushed_ function' <<< "$OUT")" "2:1" "$OUT"

harness_end
