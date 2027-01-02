#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "push closing keyword tests" 26

TARGET="scripts/check-push-closing-keywords.sh"
require_target "$TARGET"
harness_temp_dir WORK
ZEROS="0000000000000000000000000000000000000000"
INVENTED="Zzfixture Chorale"

REPO="$WORK/repo"
git init -q --bare "$REPO-remote.git" >/dev/null 2>&1
mkdir -p "$REPO"
( cd "$REPO" && git init -q -b main && git config user.email builder@fixture.invalid \
  && git config user.name "Fixture Builder" && git remote add origin "$REPO-remote.git" \
  && git commit -q --allow-empty -m start ) >/dev/null 2>&1
remote_takes() {
    git -C "$REPO-remote.git" fetch -q "$REPO" "+refs/heads/main:refs/heads/main" >/dev/null 2>&1
    git -C "$REPO" fetch -q origin >/dev/null 2>&1
}
remote_takes
START="$(git -C "$REPO" rev-parse HEAD)"
commit_saying() {
    printf '%s\n' "$1" > "$WORK/message"
    git -C "$REPO" commit -q --allow-empty -F "$WORK/message" >/dev/null 2>&1
    git -C "$REPO" rev-parse HEAD
}
judge() { OVATION_REPO_ROOT="$REPO" OVATION_PUSH_REMOTE=origin OVATION_PUSH_LINES="$1" "./$TARGET" 2>&1; }
short() { printf '%s' "$1" | cut -c1-7; }

PROSE="$(commit_saying "Tidy the gate

This does not close #12, which $INVENTED still waits on.")"
OUT="$(judge "refs/heads/main $PROSE refs/heads/main $START")"; ST=$?
check "a message whose sentence would close an issue it only mentions refuses the push" "$ST" "1" "$OUT"
check "and it names the reference and the commit" \
    "$(grep -c "REFUSED  close #12 in commit $(short "$PROSE")" <<< "$OUT")" "1" "$OUT"
check "and says how many there are and what the merge would do with them" \
    "$(grep -A1 '^REFUSED: 1 closing reference' <<< "$OUT" | grep -c 'squash merge copies every commit message onto main')" "1" "$OUT"
check "and never the sentence around it" "$(grep -ci 'zzfixture\|still waits' <<< "$OUT")" "0" "$OUT"
check "and says how to reword it before it leaves this Mac" \
    "$(grep -c 'git commit --amend' <<< "$OUT"):$(grep -c 'Part of #12' <<< "$OUT")" "1:1" "$OUT"
check "under an inherited GIT_DIR naming another repository it still reads the repository it was pointed at" \
    "$(GIT_DIR="$WORK/elsewhere/.git" judge "refs/heads/main $PROSE refs/heads/main $START" | grep -c "in commit $(short "$PROSE")")" "1"
check "a push to a remote this clone holds nothing of is read the same way" \
    "$(OVATION_REPO_ROOT="$REPO" OVATION_PUSH_REMOTE=elsewhere OVATION_PUSH_LINES="refs/heads/main $PROSE refs/heads/main $START" "./$TARGET" 2>&1 | grep -c "REFUSED  close #12 in commit $(short "$PROSE")")" "1"

OWN="$(commit_saying "Keep the counts

Closes #14.")"
OUT="$(judge "refs/heads/main $OWN refs/heads/main $PROSE")"; ST=$?
check "a closing line in a sentence of its own is pushed" "$ST" "0" "$OUT"
check "and it says how much it read" \
    "$(grep -c 'read 1 closing reference(s) GitHub reads across 1 commit message(s) this push adds' <<< "$OUT")" "1" "$OUT"
OUT="$(judge "refs/heads/main $OWN refs/heads/main $START")"; ST=$?
check "every commit the push adds is read, not only the newest" \
    "$ST:$(grep -c 'across 2 commit message(s)' <<< "$OUT"):$(grep -c "in commit $(short "$PROSE")" <<< "$OUT")" "1:1:1" "$OUT"

WRAPPED="$(commit_saying "Move the list

This change does not
close #15.")"
OUT="$(judge "refs/heads/main $WRAPPED refs/heads/main $OWN")"; ST=$?
check "a sentence wrapped across two lines is read as the one sentence it is" \
    "$ST:$(grep -c "REFUSED  close #15 in commit $(short "$WRAPPED")" <<< "$OUT")" "1:1" "$OUT"

remote_takes
PLAIN="$(commit_saying "Plain words about the gate")"
OUT="$(judge "refs/heads/main $PLAIN refs/heads/main $START")"; ST=$?
check "a commit the remote already holds is not read again" \
    "$ST:$(grep -c 'across 1 commit message(s)' <<< "$OUT"):$(grep -c 'REFUSED' <<< "$OUT")" "0:1:0" "$OUT"
OUT="$(judge "refs/heads/again $WRAPPED refs/heads/again $ZEROS")"; ST=$?
check "a push that adds no commit has no message to read, and says so" \
    "$ST:$(grep -c 'adds no commit' <<< "$OUT")" "0:1" "$OUT"
OUT="$(judge "(delete) $ZEROS refs/heads/old $START")"; ST=$?
check "and neither does a deletion" "$ST:$(grep -c 'adds no commit' <<< "$OUT")" "0:1" "$OUT"

TWO="$(commit_saying "Say it again

This does not close #16 either.")"
STAND_IN="$(git -C "$REPO" commit-tree -p "$PLAIN" -m "Nothing to see" "$TWO^{tree}")"
git -C "$REPO" replace "$TWO" "$STAND_IN" >/dev/null 2>&1
OUT="$(judge "refs/heads/main $TWO refs/heads/main $PLAIN")"; ST=$?
check "a commit with a stand in here is read as the remote receives it" \
    "$ST:$(grep -c "REFUSED  close #16 in commit $(short "$TWO")" <<< "$OUT")" "1:1" "$OUT"
git -C "$REPO" replace -d "$TWO" >/dev/null 2>&1

OUT="$(env -u OVATION_PUSH_LINES OVATION_REPO_ROOT="$REPO" "./$TARGET" 2>&1)"; ST=$?
check "with no push described it cannot measure, which is not a pass" \
    "$ST:$(grep -c '^CANNOT MEASURE: no push was described' <<< "$OUT")" "2:1" "$OUT"
OUT="$(judge "")"; ST=$?
check "a push whose list could not be read is a fault here, and is refused" \
    "$ST:$(grep -c '^CANNOT MEASURE: git ran the gate for a push and its list of refs could not be read' <<< "$OUT")" "4:1" "$OUT"
OUT="$(judge "refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main $START")"; ST=$?
check "and so is a ref whose commit this clone does not hold" \
    "$ST:$(grep -c '^CANNOT MEASURE: the commits this push adds could not be listed' <<< "$OUT")" "4:1" "$OUT"
OUT="$(OVATION_REPO_ROOT="$WORK/no-such-checkout" OVATION_PUSH_REMOTE=origin \
    OVATION_PUSH_LINES="refs/heads/main $PLAIN refs/heads/main $START" "./$TARGET" 2>&1)"; ST=$?
check "and a checkout that is not there" "$ST" "4" "$OUT"

STAGED="$WORK/staged"
mkdir -p "$STAGED/scripts/lib"
cp "$TARGET" "$STAGED/scripts/"
cp scripts/lib/require.sh scripts/lib/repo-git.sh scripts/lib/pushed-commits.sh "$STAGED/scripts/lib/"
check_exit "a tree without the sentence rule is refused by name, never passed" 70 \
    env OVATION_REPO_ROOT="$REPO" OVATION_PUSH_LINES="refs/heads/main $PLAIN refs/heads/main $START" "$STAGED/$TARGET"
check "and it names the library" \
    "$(env OVATION_REPO_ROOT="$REPO" OVATION_PUSH_LINES="x" "$STAGED/$TARGET" 2>&1 | grep -c 'closing-sentences.sh')" "1"

check "the rule is the one the pull request check reads, loaded by both and written in neither" \
    "$(grep -c 'lib/closing-sentences.sh"$' "$TARGET"):$(grep -c 'lib/closing-sentences.sh"$' scripts/check-pr-closing-keywords.sh):$(grep -c 'qr/' "$TARGET" scripts/check-pr-closing-keywords.sh | grep -vc ':0$')" \
    "2:2:0"
check "and it asks which commits a push adds through the shared answer" \
    "$(grep -c 'pushed_report_with' "$TARGET"):$(grep -c 'rev-list\|merge-base' "$TARGET")" "1:0"

gate_lines() { grep -cE '^gate_check check-push-closing-keywords\.sh "' "$1"; }
check "the push gate runs the check, once" "$(gate_lines scripts/git-hooks/pre-push)" "1"
grep -v '^gate_check check-push-closing-keywords' scripts/git-hooks/pre-push > "$WORK/gate-without-it"
check "and a gate without it is seen to be without it" "$(gate_lines "$WORK/gate-without-it")" "0"
check "and the gate hands it the push between the same two lines as the identity guard" \
    "$(awk '/^gate_check check-identity-leaks\.sh /{inside=1} inside && /^gate_check check-push-closing-keywords\.sh /{found=1} /^unset OVATION_PUSH_LINES OVATION_PUSH_REMOTE$/{if (inside) exit} END{print found+0}' scripts/git-hooks/pre-push)" "1"

harness_end
