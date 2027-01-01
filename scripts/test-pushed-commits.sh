#!/bin/bash
# Which commits a push adds, whether each ref it sends is the commit checked out,
# and what the push gate does with both answers.
#
# ovation#1275, ovation#884. scripts/lib/pushed-commits.sh is the one answer to
# "what does this push send", read by the push gate and by the identity guard.
# If it lists too few commits, a name is published unread; if it lists commits
# the remote already holds, an old commit blocks every new push. Both halves are
# held here, on real repositories with a real remote, because which commits a
# push adds is git's answer and a fixture that only looked like one would test
# the fixture (L82).
#
# NO CASE PUSHES. A remote takes commits by fetching them and the clone then
# fetches the remote, which leaves both exactly as a push does: the remote's
# branch, and the clone's record of it. A suite that pushes behind a folder held
# in a variable cannot be run by a session at all, because the session's merge
# gate cannot place the push, and scripts/test-git-hooks.sh is in that state. So
# the gate's own cases for a described push live here, where a session can see
# them fail: the gate is handed the lines git would hand it, which is all a real
# push adds to these cases. The one case that needs a real push, what git hands
# the gate when a branch that is not checked out is pushed, is in
# scripts/test-git-hooks.sh.
#
# EVERY FILE IT LOADS IS NAMED OUTRIGHT, the library included, and the library
# loads nothing itself, so whatever follows what a script loads before letting it
# run can read this suite to its end.
#
# THE GATE CASES STAGE THE REAL HOOK OVER STAND INS. Every check the gate names
# is a stand in that says it ran, taken from the hook's own list so a check added
# tomorrow is staged without anybody remembering (L96), and the check after the
# identity guard refuses, so a case ends there and needs no suite and no build.
# The last cases put the real guard where its stand in was.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
# Loaded once, here, as the push gate loads it: its functions then answer about
# whichever folder a case has stepped into. By its path from the repository's
# top, where the line above the harness put this suite.
. scripts/lib/pushed-commits.sh
harness_begin "pushed commits tests" 56

LIB="scripts/lib/pushed-commits.sh"
HOOK="scripts/git-hooks/pre-push"
require_target "$LIB"
require_target "$HOOK"
harness_temp_dir WORK
REPO_ROOT="$PWD"
ZEROS="0000000000000000000000000000000000000000"

remote_takes() {
    git -C "$1-remote.git" fetch -q "$1" "+refs/heads/$2:refs/heads/$2" >/dev/null 2>&1
    git -C "$1" fetch -q origin >/dev/null 2>&1
}
clone_with_remote() {
    [ -n "$WORK" ] || exit 1
    local r="$WORK/$1"; rm -rf "$r" "$r-remote.git"; mkdir -p "$r"
    git init -q --bare "$r-remote.git" >/dev/null 2>&1
    ( cd "$r" && git init -q -b main && git config user.email builder@fixture.invalid \
      && git config user.name "Fixture Builder" && git remote add origin "$r-remote.git" \
      && printf 'ordinary\n' > a.txt && git add a.txt && git commit -qm start ) >/dev/null 2>&1
    remote_takes "$r" main
    printf '%s\n' "$r"
}
commit_file() {
    ( cd "$1" && printf '%s\n' "$2" > "$2.txt" && git add "$2.txt" && git commit -qm "$2" ) >/dev/null 2>&1
    git -C "$1" rev-parse HEAD
}
# The library's answer in a clone, as the push gate asks it: in that folder.
adds() { ( cd "$1" && pushed_commits "$2" "$3" "$4" 2>&1 ); }
adds_count() { adds "$@" | grep -c . ; }

# ---------------------------------------------------------------------------
# WHICH COMMITS A PUSH ADDS.
# ---------------------------------------------------------------------------
C1="$(clone_with_remote adds)"; START1="$(git -C "$C1" rev-parse HEAD)"
ONE1="$(commit_file "$C1" one)"
TWO1="$(commit_file "$C1" two)"
check "a branch the remote has gains the commits past the remote's own, newest first" \
    "$(adds "$C1" origin "$TWO1" "$START1" | tr '\n' ' ')" "$TWO1 $ONE1 "
check "a branch the remote does not have yet gains only what the remote has not seen" \
    "$(adds "$C1" origin "$TWO1" "$ZEROS" | tr '\n' ' ')" "$TWO1 $ONE1 "
check "a deletion adds nothing, and that is an answer" \
    "$(adds "$C1" origin "$ZEROS" "$TWO1"; echo "status $?")" "status 0"
check "a remote this clone has no name for is taken to hold nothing but what git says it holds" \
    "$(adds_count "$C1" "$WORK/elsewhere.git" "$TWO1" "$ZEROS")" "3"
check "and what git says it holds is still left out" \
    "$(adds "$C1" "$WORK/elsewhere.git" "$TWO1" "$ONE1" | tr '\n' ' ')" "$TWO1 "

# WHAT ANOTHER REMOTE HOLDS SAYS NOTHING ABOUT THIS ONE. A mirror holds every
# commit; the push goes to origin, which holds only the first.
git init -q --bare "$C1-mirror.git" >/dev/null 2>&1
( cd "$C1" && git remote add mirror "$C1-mirror.git" ) >/dev/null 2>&1
git -C "$C1-mirror.git" fetch -q "$C1" "+refs/heads/main:refs/heads/main" >/dev/null 2>&1
git -C "$C1" fetch -q mirror >/dev/null 2>&1
check "the mirror really does hold the newest commit, so the case is set up" \
    "$(git -C "$C1" rev-parse refs/remotes/mirror/main)" "$TWO1"
check "commits another remote holds are still new to the one being pushed to" \
    "$(adds "$C1" origin "$TWO1" "$ZEROS" | tr '\n' ' ')" "$TWO1 $ONE1 "
check "and are not new to the remote that holds them" \
    "$(adds_count "$C1" mirror "$TWO1" "$ZEROS")" "0"

# A MERGE OF MAIN INTO A BRANCH ADDS THE BRANCH'S COMMITS AND THE MERGE, never
# main's own, which the remote already holds.
C2="$(clone_with_remote merge)"
( cd "$C2" && git checkout -q -b side ) >/dev/null 2>&1
SIDE2="$(commit_file "$C2" side)"
( cd "$C2" && git checkout -q main ) >/dev/null 2>&1
commit_file "$C2" main-one >/dev/null
commit_file "$C2" main-two >/dev/null
remote_takes "$C2" main
( cd "$C2" && git checkout -q side && git merge -q --no-edit origin/main ) >/dev/null 2>&1
MERGE2="$(git -C "$C2" rev-parse HEAD)"
check "main merged into a branch adds the merge and the branch's own commit only" \
    "$(adds "$C2" origin "$MERGE2" "$ZEROS" | sort | tr '\n' ' ')" \
    "$(printf '%s\n%s\n' "$MERGE2" "$SIDE2" | sort | tr '\n' ' ')"

# A TAG IS PEELED TO THE COMMIT IT MARKS.
( cd "$C1" && git tag -a v1 -m "a release" ) >/dev/null 2>&1
TAG1="$(git -C "$C1" rev-parse v1)"
check "the tag is an object of its own, so the case is set up" \
    "$([ "$TAG1" != "$TWO1" ] && echo own || echo same)" "own"
check "an annotated tag adds the commits behind the commit it marks" \
    "$(adds "$C1" origin "$TAG1" "$ZEROS" | tr '\n' ' ')" "$TWO1 $ONE1 "

# WHAT CANNOT BE WORKED OUT ANSWERS NONZERO WITH A REASON, never an empty list,
# which would read as a push that adds nothing (L98).
OUT_GONE="$(adds "$C1" origin 1111111111111111111111111111111111111111 "$START1")"; ST_GONE=$?
check "an object this clone does not hold refuses" "$ST_GONE" "1" "$OUT_GONE"
check "and says it is not a commit this clone holds" \
    "$(printf '%s' "$OUT_GONE" | grep -c 'is not a commit this clone holds')" "1"
BLOB1="$(git -C "$C1" rev-parse HEAD:a.txt)"
check_exit "an object that is a file and not a commit refuses" 1 adds "$C1" origin "$BLOB1" "$ZEROS"
check_exit "a line that does not carry two objects refuses" 1 adds "$C1" origin "not-an-object" "$ZEROS"

# ---------------------------------------------------------------------------
# THE WHOLE PUSH, as the identity guard asks for it: every ref of a push and the
# commits it adds, in a shell of its own, through the git command it is handed.
# The command here is the guard's own: clean_git, pointed at a NAMED checkout,
# so the answer is about that checkout whatever git environment was inherited.
# ---------------------------------------------------------------------------
use_cleared_git() {
    CLEARED_GIT=(bash -c '. "$1"; shift; clean_git "$@"' clean_git scripts/lib/repo-git.sh)
}
use_cleared_git
as_command() {
    printf '%s\n' "$3" | bash -c '. scripts/lib/pushed-commits.sh && pushed_report_with "$@"' \
        pushed_report_with "$2" ${CLEARED_GIT[@]+"${CLEARED_GIT[@]}"} -C "$1" 2>&1
}
OUT_CMD="$(as_command "$C1" origin "refs/heads/main $TWO1 refs/heads/topic $ZEROS")"; ST_CMD=$?
check "the whole push names the ref the push writes, its object and its commit" \
    "$ST_CMD:$(printf '%s\n' "$OUT_CMD" | grep -c "^ref	refs/heads/topic	$TWO1	$TWO1\$")" "0:1" "$OUT_CMD"
check "and lists each commit the ref adds" \
    "$(printf '%s\n' "$OUT_CMD" | grep -c '^commit	')" "2"
check "a deletion beside it adds no line" \
    "$(as_command "$C1" origin "$(printf '%s\n%s' "(delete) $ZEROS refs/heads/old $START1" "refs/heads/main $TWO1 refs/heads/main $ONE1")" | grep -c '^ref	')" "1"
check "an annotated tag is named with the tag's object and the commit it marks" \
    "$(as_command "$C1" origin "refs/tags/v1 $TAG1 refs/tags/v1 $ZEROS" | grep -c "^ref	refs/tags/v1	$TAG1	$TWO1\$")" "1"
check "under an inherited GIT_DIR naming another repository it still answers about the named checkout" \
    "$(GIT_DIR="$C2/.git" as_command "$C1" origin "refs/heads/main $TWO1 refs/heads/main $ONE1" | grep -c "^commit	$TWO1\$")" "1"
OUT_BAD="$(as_command "$C1" origin "refs/heads/main $TWO1")"; ST_BAD=$?
check "a line that is not the four fields git writes refuses" \
    "$ST_BAD:$(printf '%s' "$OUT_BAD" | grep -c 'not the four fields')" "1:1" "$OUT_BAD"
check_exit "and so does a ref whose commit this clone does not hold" 1 \
    as_command "$C1" origin "refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main $ONE1"
check_exit "and a checkout that is not there" 1 \
    as_command "$WORK/no-such-checkout" origin "refs/heads/main $TWO1 refs/heads/main $ONE1"
OUT_BARE="$(printf '%s\n' "refs/heads/main $TWO1 refs/heads/main $ONE1" \
    | bash -c '. scripts/lib/pushed-commits.sh && cd "$1" && pushed_report_with origin' pushed_report_with "$C1" 2>&1)"; ST_BARE=$?
check "handed no git command it refuses, and never falls back to plain git in the folder it stands in" \
    "$ST_BARE:$(printf '%s' "$OUT_BARE" | grep -c 'no git command was handed over'):$(printf '%s' "$OUT_BARE" | grep -c '^commit')" "1:1:0" \
    "$OUT_BARE"
check "the git command it was handed is put down when it answers, so the push gate's questions stay plain git" \
    "$(bash -c '. scripts/lib/pushed-commits.sh && pushed_report_with origin "${@:4}" < /dev/null && cd "$1" && pushed_commits origin "$2" "$3"' \
        pushed_commits "$C1" "$TWO1" "$ONE1" ${CLEARED_GIT[@]+"${CLEARED_GIT[@]}"} -C "$C2" 2>&1 | tr '\n' ' ')" "$TWO1 "

# ---------------------------------------------------------------------------
# WHETHER EACH REF A PUSH SENDS IS THE COMMIT CHECKED OUT (ovation#884).
# ---------------------------------------------------------------------------
off_head() { ( cd "$1" && printf '%s\n' "$3" | pushed_refs_off_head "$2" 2>&1 ); }
check "a push of the commit checked out is not off it" \
    "$(off_head "$C1" "$TWO1" "refs/heads/main $TWO1 refs/heads/main $ONE1"; echo "status $?")" "status 0"
check "a push of another commit names that commit, and never the branch" \
    "$(off_head "$C1" "$TWO1" "refs/heads/older $ONE1 refs/heads/older $ZEROS"; echo "status $?")" \
    "$(printf '%s\nstatus 1' "$ONE1")"
check "a tag on the commit checked out is not off it" \
    "$(off_head "$C1" "$TWO1" "refs/tags/v1 $TAG1 refs/tags/v1 $ZEROS"; echo "status $?")" "status 0"
check "a deletion sends no commit, so it is passed over" \
    "$(off_head "$C1" "$TWO1" "(delete) $ZEROS refs/heads/old $START1"; echo "status $?")" "status 0"
OUT_OFF="$(off_head "$C1" "$TWO1" "refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main $ONE1")"; ST_OFF=$?
check "a ref whose commit this clone does not hold cannot be placed, which is its own answer" "$ST_OFF" "2" "$OUT_OFF"
check "and the reason names the object, never the branch" \
    "$(printf '%s' "$OUT_OFF" | grep -c '111111111111, which is not a commit this clone holds'):$(printf '%s' "$OUT_OFF" | grep -c 'refs/heads')" "1:0"

# ---------------------------------------------------------------------------
# THE PUSH GATE, handed the lines git hands it.
# ---------------------------------------------------------------------------
gate_check_names() { grep -oE '^gate_check +check-[a-z-]+\.(sh|py)' "$REPO_ROOT/$HOOK" | awk '{print $2}'; }
stage_gate() {
    [ -n "$WORK" ] || exit 1
    local r="$WORK/$1" c; rm -rf "$r"; mkdir -p "$r/scripts/git-hooks" "$r/scripts/lib"
    ( cd "$r" && git init -q -b main && git config user.email builder@fixture.invalid \
      && git config user.name "Fixture Builder" ) >/dev/null 2>&1
    for c in $(gate_check_names); do
        printf '#!/bin/bash\necho "RAN-%s"\nexit 0\n' "$c" > "$r/scripts/$c"
        chmod +x "$r/scripts/$c"
    done
    # The guard's stand in says what it was told about the push, and whether it
    # was told anything: set and empty is a push whose list could not be read.
    printf '#!/bin/bash\necho "GUARD-LINES=${OVATION_PUSH_LINES-not told}"\necho "GUARD-REMOTE=${OVATION_PUSH_REMOTE-not told}"\nexit 0\n' \
        > "$r/scripts/check-identity-leaks.sh"
    # The check after the guard says whether the description outlived the guard,
    # and refuses, which is where every case here ends.
    printf '#!/bin/bash\necho "NEXT-LINES=${OVATION_PUSH_LINES-not told}"\nexit 1\n' \
        > "$r/scripts/check-forbidden-constructs.sh"
    cp "$REPO_ROOT/$HOOK" "$r/scripts/git-hooks/pre-push"
    cp "$REPO_ROOT/scripts/lib/require.sh" "$REPO_ROOT/$LIB" "$r/scripts/lib/"
    ( cd "$r" && git add -A && git commit -qm staged ) >/dev/null 2>&1
    printf '%s\n' "$r"
}
gate() {
    ( cd "$1" && printf '%s\n' "$2" | env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK \
        -u SKIP_TEST_CHECK bash "$1/scripts/git-hooks/pre-push" origin "$1-remote.git" 2>&1 )
}
ran() { printf '%s\n' "$1" | grep -c "^RAN-"; }

G="$(stage_gate gate)"; BASE_G="$(git -C "$G" rev-parse HEAD)"
HEAD_G="$(commit_file "$G" two)"
( cd "$G" && git branch other "$BASE_G" ) >/dev/null 2>&1

# R4. A push of a commit that is not the one checked out, refused before any check.
OUT_G1="$(gate "$G" "refs/heads/other $BASE_G refs/heads/other $ZEROS")"; ST_G1=$?
# The status alone would prove nothing: the stand in after the guard refuses too.
check "a push of a commit that is not checked out is refused, for that reason" \
    "$ST_G1:$(printf '%s' "$OUT_G1" | grep -c 'sends a commit that is not the one checked out')" "1:1" "$OUT_G1"
check "before any check ran" "$(ran "$OUT_G1")" "0"
check "and it names the commit the push sends and the one checked out" \
    "$(printf '%s' "$OUT_G1" | grep -c "it sends commit $(printf '%s' "$BASE_G" | cut -c1-12)"):$(printf '%s' "$OUT_G1" | grep -c "checked out here is commit $(printf '%s' "$HEAD_G" | cut -c1-12)")" "1:1"
check "and never the branch name, which nothing has read yet" \
    "$(printf '%s' "$OUT_G1" | grep -c 'other')" "0"
check "and says what to do" \
    "$(printf '%s' "$OUT_G1" | grep -c 'git worktree list'):$(printf '%s' "$OUT_G1" | grep -c 'git switch')" "1:1"

# STILL POSSIBLE: the commit checked out goes on to the checks.
OUT_G2="$(gate "$G" "refs/heads/main $HEAD_G refs/heads/main $BASE_G")"
check "a push of the commit checked out goes on to the checks" \
    "$([ "$(ran "$OUT_G2")" -ge 3 ] && echo ran || echo "ran $(ran "$OUT_G2")")" "ran"
check "and is not told it sends another commit" \
    "$(printf '%s' "$OUT_G2" | grep -c 'not the one checked out')" "0"

# A tag is held to the same rule, and a deletion beside a real ref changes nothing.
( cd "$G" && git tag -a at-head -m "here" && git tag -a behind -m "there" "$BASE_G" ) >/dev/null 2>&1
check "a tag on the commit checked out goes on to the checks" \
    "$([ "$(ran "$(gate "$G" "refs/tags/at-head $(git -C "$G" rev-parse at-head) refs/tags/at-head $ZEROS")")" -ge 3 ] && echo ran || echo refused)" "ran"
OUT_G3="$(gate "$G" "refs/tags/behind $(git -C "$G" rev-parse behind) refs/tags/behind $ZEROS")"; ST_G3=$?
check "a tag on another commit is refused before any check" "$ST_G3:$(ran "$OUT_G3")" "1:0" "$OUT_G3"
OUT_G4="$(gate "$G" "$(printf '%s\n%s' "(delete) $ZEROS refs/heads/gone $BASE_G" "refs/heads/main $HEAD_G refs/heads/main $BASE_G")")"
check "a deletion beside the commit checked out goes on to the checks" \
    "$([ "$(ran "$OUT_G4")" -ge 3 ] && echo ran || echo refused)" "ran"
OUT_G5="$(gate "$G" "$(printf '%s\n%s' "refs/heads/main $HEAD_G refs/heads/main $BASE_G" "refs/heads/other $BASE_G refs/heads/other $ZEROS")")"; ST_G5=$?
check "two branches at once are refused when one is not the commit checked out" "$ST_G5:$(ran "$OUT_G5")" "1:0" \
    "$OUT_G5"
OUT_G6="$(gate "$G" "refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main $BASE_G")"; ST_G6=$?
check "a push it cannot place is refused before any check, and says it could not tell" \
    "$ST_G6:$(ran "$OUT_G6"):$(printf '%s' "$OUT_G6" | grep -c 'could not tell whether this push sends the commit checked out')" "1:0:1" \
    "$OUT_G6"

# WHAT THE GUARD IS TOLD ABOUT THE PUSH, in each of the three states.
check "the guard is handed the lines git handed the gate" \
    "$(printf '%s\n' "$OUT_G2" | grep -c "^GUARD-LINES=refs/heads/main $HEAD_G refs/heads/main $BASE_G\$")" "1"
check "and the remote git named" "$(printf '%s\n' "$OUT_G2" | grep -c '^GUARD-REMOTE=origin$')" "1"
check "and the description does not outlive the guard" \
    "$(printf '%s\n' "$OUT_G2" | grep -c '^NEXT-LINES=not told$')" "1"
OUT_G7="$( cd "$G" && env -u SKIP_TEST_RUN OVATION_PUSH_LINES="left over from another run" \
    bash "$G/scripts/git-hooks/pre-push" < /dev/null 2>&1 )"
check "a run nobody described a push to tells the guard nothing, whatever it inherited" \
    "$(printf '%s\n' "$OUT_G7" | grep -c '^GUARD-LINES=not told$')" "1"
check "and the gate says itself that no commit was read" \
    "$(printf '%s' "$OUT_G7" | grep -c 'no push was described to this gate')" "1"
check "which it does not say of a push that was described" \
    "$(printf '%s' "$OUT_G2" | grep -c 'no push was described to this gate')" "0"
# stdin is a directory, so the read fails; git named the remote, so it was a push.
OUT_G8="$( cd "$G" && env -u SKIP_TEST_RUN bash "$G/scripts/git-hooks/pre-push" origin "$G-remote.git" < / 2>&1 )"
check "a push whose list could not be read is handed to the guard as an empty list, never as no push" \
    "$(printf '%s\n' "$OUT_G8" | grep -c '^GUARD-LINES=$')" "1"

# A TREE WITHOUT THE LIBRARY IS REFUSED BY NAME, before any check.
rm -f "$G/scripts/lib/pushed-commits.sh"
OUT_G9="$(gate "$G" "refs/heads/main $HEAD_G refs/heads/main $BASE_G")"; ST_G9=$?
check "a tree without the library is refused, naming it, before any check" \
    "$ST_G9:$(ran "$OUT_G9"):$(printf '%s' "$OUT_G9" | grep -c 'scripts/lib/pushed-commits.sh is not in')" "1:0:1" \
    "$OUT_G9"

# ---------------------------------------------------------------------------
# THE REAL GUARD BEHIND THE REAL GATE (ovation#1275). Built is not wired (L3):
# the cases above prove what the gate hands over, and the guard's own suite
# proves what the guard does with it. This proves the two meet, with the guard
# itself staged where its stand in was, on an invented name from a fixture
# export. Every source the guard reads is a fixture or a folder that is not
# there, so nothing here reads this Mac's own (ovation#278).
# ---------------------------------------------------------------------------
INVENTED="Zzfixture Chorale"
cat > "$WORK/export.json" <<JSON
{"version":3,"exportedAt":"2026-01-01T00:00:00Z",
 "clients":[{"id":"c1","displayName":"$INVENTED","contractEmail":"info@zzfixture-chorale.invalid","email":""}],
 "venues":[],"bookings":[]}
JSON
: > "$WORK/fingerprints-none.txt"
real_gate() {
    OVATION_GUARD_EXPORT="$WORK/export.json" \
    OVATION_GUARD_CUSTODY_DIR="$WORK/no-custody" \
    OVATION_GUARD_STORE="$WORK/no-store/Ovation.store" \
    OVATION_GUARD_QUEUE_DIR="$WORK/no-queue" \
    OVATION_GUARD_FINGERPRINTS="$WORK/fingerprints-none.txt" \
    OVATION_GUARD_CUSTODY_NOTE="$WORK/no-custody-note.md" \
    OVATION_GUARD_SCAN_ROOT="$1" \
        gate "$1" "$2"
}
W="$(stage_gate wired)"
cp "$REPO_ROOT/scripts/check-identity-leaks.sh" "$W/scripts/check-identity-leaks.sh"
cp "$REPO_ROOT/scripts/lib/repo-git.sh" "$W/scripts/lib/repo-git.sh"
( cd "$W" && git add -A && git commit -qm "the real guard" ) >/dev/null 2>&1
BASE_W="$(git -C "$W" rev-parse HEAD)"
( cd "$W" && printf 'a note about %s\n' "$INVENTED" > notes.md && git add notes.md && git commit -qm "add a note" ) >/dev/null 2>&1
ADD_W="$(git -C "$W" rev-parse HEAD)"
( cd "$W" && printf 'a note about a client\n' > notes.md && git add notes.md && git commit -qm "correct the note" ) >/dev/null 2>&1
FIX_W="$(git -C "$W" rev-parse HEAD)"
OUT_W1="$(real_gate "$W" "refs/heads/main $FIX_W refs/heads/main $BASE_W")"; ST_W1=$?
check "through the real gate, a name one commit adds and the next takes out refuses the push" \
    "$ST_W1:$(printf '%s' "$OUT_W1" | grep -c 'a real identity appears in the tree, or in what this push adds')" "1:1" \
    "$OUT_W1"
check "and the guard names the commit and the file" \
    "$(printf '%s' "$OUT_W1" | grep -c "commit $(printf '%s' "$ADD_W" | cut -c1-12)  notes.md")" "1"
check "and the name itself is nowhere in what the gate printed" \
    "$(printf '%s' "$OUT_W1" | grep -ci 'zzfixture')" "0"
check "and the gate went no further than the guard" \
    "$(printf '%s' "$OUT_W1" | grep -c '^NEXT-LINES')" "0"
# STILL POSSIBLE: the same gate, the same guard, commits that never held a name.
( cd "$W" && git reset -q --hard "$BASE_W" && printf 'a note about a client\n' > notes.md \
  && git add notes.md && git commit -qm "add a note" ) >/dev/null 2>&1
CLEAN_W="$(git -C "$W" rev-parse HEAD)"
OUT_W2="$(real_gate "$W" "refs/heads/main $CLEAN_W refs/heads/main $BASE_W")"
check "through the real gate, commits that never held a name pass the guard and reach the next check" \
    "$(printf '%s' "$OUT_W2" | grep -c 'Read 1 commit(s) this push adds'):$(printf '%s' "$OUT_W2" | grep -c '^NEXT-LINES=not told$')" "1:1"

harness_end
