#!/bin/bash
# Every branch beside the state of its pull request, and nothing deleted.
#
# ovation#359 and ovation#396. This repository squash merges, so no merged branch
# is ever an ancestor of main and every local test of "did it ship" answers no
# (L642); the only truthful answer is the pull request. A listing that says which
# branches are MERGED makes clearing them a decision rather than a guess, and it
# stays one: this deletes nothing.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "branch report tests" 19

TARGET="scripts/report-branches.sh"
require_target "$TARGET"
harness_temp_dir WORK

[ -n "$WORK" ] || exit 1
REPO="$WORK/repo"
git init -q -b main "$REPO"
commit_in() { git -C "${1}" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "${2}"; }
commit_in "$REPO" "first"
for b in shipped-one still-open never-had-one; do git -C "$REPO" branch "$b"; done
git clone -q --bare "$REPO" "$WORK/remote.git"
git -C "$REPO" remote add origin "$WORK/remote.git"
origin_takes() { git --git-dir="$WORK/remote.git" fetch -q "${1}" "+refs/heads/${2}:refs/heads/${2}"; }

cat > "$WORK/gh" <<'SH'
#!/usr/bin/env python3
import json, os, sys
fake = os.environ["FAKE"]
if os.path.exists(os.path.join(fake, "fail")):
    sys.exit("HTTP 502")
rows = [line.rstrip("\n").split("\t") for line in open(os.path.join(fake, "prs"))]
if "--head" in sys.argv:
    asked = sys.argv[sys.argv.index("--head") + 1]
    print("\n".join([state for head, state, oid, fork in rows if head == asked][:1]))
else:
    print(json.dumps([{"number": n, "headRefName": head, "state": state, "headRefOid": oid,
                       "isCrossRepository": fork == "fork"} for n, (head, state, oid, fork) in enumerate(rows, 1)]))
SH
chmod +x "$WORK/gh"
tip() { git -C "$REPO" rev-parse "${1}"; }
pr() { printf '%s\t%s\t%s\t%s\n' "${1}" "${2}" "${3}" "${4:-own}" >> "$WORK/prs"; }
pr shipped-one MERGED "$(tip shipped-one)"
pr still-open OPEN "$(tip still-open)"
run_report() { ( cd "$REPO" && FAKE="$WORK" OVATION_GH="$WORK/gh" bash "$OLDPWD/$TARGET" 2>&1 ); }
line_for() { grep -E "^ *$1 " <<< "$2" | head -1; }

OUT="$(run_report)"; ST=$?
check "the report runs and says what it examined" "$ST" "0" "$OUT"
check "a branch whose pull request merged is listed as MERGED" \
    "$(line_for shipped-one "$OUT" | grep -c MERGED)" "1"
check "an open one as OPEN" "$(line_for still-open "$OUT" | grep -c OPEN)" "1"
check "and one that never had a pull request as none" \
    "$(line_for never-had-one "$OUT" | grep -c 'no pull request')" "1"
check "main is not listed as a leftover" "$(line_for main "$OUT" | grep -c .)" "0"
check "and it says how to clear the merged ones rather than doing it" \
    "$(grep -c 'nothing was deleted' <<< "$OUT")" "1"
check "and it deleted nothing" \
    "$(git --git-dir="$WORK/remote.git" branch --list shipped-one | grep -c shipped-one)" "1"

add_to() {
    git -C "$REPO" checkout -q "${1}"
    commit_in "$REPO" "${2}"
    git -C "$REPO" checkout -q main
}
for b in kept-going left-behind moved-there; do
    git -C "$REPO" branch "$b"
    add_to "$b" "what merged"
    origin_takes "$REPO" "$b"
    pr "$b" MERGED "$(tip "$b")"
done
add_to kept-going "after the merge"
git -C "$REPO" branch -f left-behind main
git clone -q "$WORK/remote.git" "$WORK/elsewhere" 2>/dev/null
git -C "$WORK/elsewhere" checkout -q moved-there
commit_in "$WORK/elsewhere" "from another Mac"
origin_takes "$WORK/elsewhere" moved-there
git -C "$REPO" branch long-gone
pr long-gone MERGED 0123456789012345678901234567890123456789
pr never-had-one MERGED "$(tip never-had-one)" fork
OUT="$(run_report)"
check "a branch standing at the commit that merged is safe to clear" \
    "$(line_for shipped-one "$OUT" | grep -c 'MERGED, safe to clear')" "1"
check "one committed to after its pull request merged is not, and says which copy holds more" \
    "$(line_for kept-going "$OUT" | grep -c 'MERGED, NOT SAFE: local holds commits the merge never had')" "1"
check "nor is one pushed to after it, whose new commit this checkout does not have" \
    "$(line_for moved-there "$OUT" | grep -c 'MERGED, NOT SAFE: origin stands at a commit this checkout does not have')" "1"
check "one older than what merged is told apart from both, and is not called safe" \
    "$(line_for left-behind "$OUT" | grep -c 'MERGED, local is older than what merged')" "1"
check "where the commit that merged is not here, no claim is made about what the branch adds" \
    "$(line_for long-gone "$OUT" | grep -c 'MERGED, NOT SAFE: this checkout does not have the commit that merged')" "1"
check "only the one at its merged commit is counted as safe" \
    "$(grep -c '^1 branch(es) of the 5 merged are safe to clear' <<< "$OUT")" "1"
check "a fork's pull request from a branch of the same name is not this branch's" \
    "$(line_for never-had-one "$OUT" | grep -c 'no pull request')" "1"
touch "$WORK/fail"
OUT="$(run_report)"; ST=$?
check "pull requests that could not be listed are could not measure, never no pull request" \
    "$ST:$(grep -c 'CANNOT MEASURE' <<< "$OUT"):$(grep -c 'no pull request' <<< "$OUT")" "2:1:0" "$OUT"
rm "$WORK/fail"

# ASKED, NOT REMEMBERED: a branch deleted on origin after this checkout fetched
# is shown as gone from origin, because the report asks origin rather than the
# tracking ref the checkout still holds for it.
( cd "$REPO" && git fetch -q origin ) >/dev/null 2>&1
git --git-dir="$WORK/remote.git" branch -D shipped-one >/dev/null 2>&1
OUT="$(run_report)"
check "a branch deleted on origin since the last fetch is shown as not on origin" \
    "$(line_for shipped-one "$OUT" | awk '{print $3}')" "no"
check "and it says the origin column was asked just now" \
    "$(grep -c 'asked just now' <<< "$OUT")" "1"

git -C "$REPO" remote set-url origin "$WORK/no-such-remote.git"
OUT="$(run_report)"; ST=$?
check "with origin out of reach no merged branch is called safe, since a later push to it would not be seen" \
    "$ST:$(grep -c 'MERGED, safe' <<< "$OUT"):$(grep -c '^0 branch(es) of the [1-9]' <<< "$OUT")" "0:0:1" "$OUT"
mkdir -p "$WORK/no-repo"
OUT="$( cd "$WORK/no-repo" && FAKE="$WORK" OVATION_GH="$WORK/gh" bash "$OLDPWD/$TARGET" 2>&1 )"; ST=$?
check "where git cannot list the branches it could not measure, never no branch at all" \
    "$ST:$(grep -c '^CANNOT MEASURE' <<< "$OUT")" "2:1" "$OUT"

harness_end
