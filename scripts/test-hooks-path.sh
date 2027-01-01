#!/bin/bash
# The check that git runs THIS checkout's hooks, and that it can fail.
#
# ovation#430. `core.hooksPath` held an ABSOLUTE path into the primary checkout,
# so every worktree ran the primary checkout's pre-push against its own tree: a
# push based on origin/main was refused over a script that existed only on the
# branch the primary checkout happened to be on. The installer already upgrades
# that form, and nothing asked a machine whether it still carried it (L423).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "hooks path tests" 18

TARGET="scripts/check-hooks-path.sh"
require_target "$TARGET"
harness_temp_dir WORK
ROOT="$PWD"

# A throwaway repository shaped like this one: tracked hooks under scripts/git-hooks.
new_repo() {
    # Guarded against an empty WORK before any rm, the way stage_tree in
    # scripts/test-git-hooks.sh is: a recursive delete built from a variable is not
    # the place to rely on the harness having made it (L5).
    [ -n "$WORK" ] || exit 1
    local r="$WORK/$1"; rm -rf "$r"; mkdir -p "$r/scripts/git-hooks"
    ( cd "$r" && git init -q -b main && git config user.email t@t && git config user.name t \
      && printf '#!/bin/sh\n' > scripts/git-hooks/pre-push && git add . && git commit -qm init ) >/dev/null 2>&1
    printf '%s\n' "$r"
}
run_check() { ( cd "$1" && bash "$ROOT/$TARGET" 2>&1 ); }
says() { if grep -qi -- "$2" <<< "$1"; then echo yes; else echo no; fi; }

# 1. The relative form: passes.
R1="$(new_repo relative)"
git -C "$R1" config core.hooksPath scripts/git-hooks
OUT="$(run_check "$R1")"; ST=$?
check "the relative form passes" "$ST" "0" "$OUT"

# 2. THE MEASURED FAULT: an absolute path to this repository's own hooks.
R2="$(new_repo absolute)"
git -C "$R2" config core.hooksPath "$R2/scripts/git-hooks"
OUT="$(run_check "$R2")"; ST=$?
check "an absolute path to this repository's own hooks is refused" "$ST" "1" "$OUT"
check "and the refusal names the remedy" "$(says "$OUT" "check-hooks-path.sh --repair")" "yes"

# 3. FROM A WORKTREE, which is where it bit: the absolute path names the PRIMARY
#    checkout's hooks, a different directory from the worktree's own, and it is
#    still this repository's, so it is still refused. A comparison against the
#    worktree's own directory would pass here, on exactly the case that matters.
git -C "$R2" worktree add -q "$WORK/absolute-wt" -b other >/dev/null 2>&1
OUT="$(run_check "$WORK/absolute-wt")"; ST=$?
check "from a worktree, an absolute path into the primary checkout is refused" "$ST" "1" "$OUT"

# 4. SEEN TO RECOVER: the installer's upgrade clears it.
( cd "$R2" && bash "$ROOT/scripts/install-git-hooks.sh" ) >/dev/null 2>&1
OUT="$(run_check "$R2")"; ST=$?
check "after the installer runs, the same repository passes" "$ST" "0" "$OUT"
check "and git now holds the relative form" "$(git -C "$R2" config --get core.hooksPath)" "scripts/git-hooks"

# 5. UNSET, which is every fresh clone and every CI runner: not this check's
#    business, so it passes and says so rather than failing every runner (L324).
R5="$(new_repo unset)"
OUT="$(run_check "$R5")"; ST=$?
check "an unset hooks path passes" "$ST" "0" "$OUT"
check "and says the hooks are not installed here" "$(says "$OUT" "not installed")" "yes"

# 6. POINTED DELIBERATELY ELSEWHERE, which the installer refuses to take over:
#    also not this check's to refuse.
R6="$(new_repo elsewhere)"; mkdir -p "$WORK/other-tool-hooks"
git -C "$R6" config core.hooksPath "$WORK/other-tool-hooks"
OUT="$(run_check "$R6")"; ST=$?
check "a hooks path pointing at another tool's hooks passes" "$ST" "0" "$OUT"
check "and says where it points" "$(says "$OUT" "other-tool-hooks")" "yes"

# 7. REPAIR, which the push gate and the test runner ask for (ovation#1157). Plain,
#    the check stays an inspection that writes nothing; case 2 above holds that.
#    With --repair it puts this repository's own hooks back in the relative form,
#    says so in one line, and passes, so the push and the run go on.
run_repair() { ( cd "$1" && bash "$ROOT/$TARGET" --repair 2>&1 ); }
R7="$(new_repo repair)"
git -C "$R7" config core.hooksPath "$R7/scripts/git-hooks"
OUT="$(run_repair "$R7")"; ST=$?
check "with --repair, an absolute path to this repository's own hooks passes" "$ST" "0" "$OUT"
check "and git now holds the relative form" "$(git -C "$R7" config --get core.hooksPath)" "scripts/git-hooks"
check "and it says what it changed, in one line" \
    "$(grep -c . <<< "$OUT"):$(grep -c '^REPAIRED: core\.hooksPath' <<< "$OUT")" "1:1"

# 8. FROM A WORKTREE, the form #1145 leaves behind: an absolute path into the
#    PRIMARY checkout's hooks. The installer cannot upgrade it from there, since
#    it compares the path with the worktree's own folder; this judges it by the
#    shared git directory, as the plain check does.
R8="$(new_repo repair-primary)"
git -C "$R8" config core.hooksPath "$R8/scripts/git-hooks"
git -C "$R8" worktree add -q "$WORK/repair-primary-wt" -b other >/dev/null 2>&1
OUT="$(run_repair "$WORK/repair-primary-wt")"; ST=$?
check "from a worktree, an absolute path into the primary checkout is repaired" \
    "$ST:$(git -C "$R8" config --get core.hooksPath)" "0:scripts/git-hooks" "$OUT"

# 9. ANYTHING ELSE IS LEFT EXACTLY AS IT WAS: another tool's hooks, and another
#    repository's scripts/git-hooks. Taking those over silently is how a gate
#    somebody relied on stops running.
R9="$(new_repo repair-elsewhere)"
git -C "$R9" config core.hooksPath "$WORK/other-tool-hooks"
OUT="$(run_repair "$R9")"; ST=$?
check "with --repair, another tool's hooks path is left as it was" \
    "$ST:$(git -C "$R9" config --get core.hooksPath)" "0:$WORK/other-tool-hooks" "$OUT"
R9B="$(new_repo repair-other-repo)"
git -C "$R9B" config core.hooksPath "$R1/scripts/git-hooks"
OUT="$(run_repair "$R9B")"; ST=$?
check "and so is a path into another repository's scripts/git-hooks" \
    "$ST:$(git -C "$R9B" config --get core.hooksPath)" "0:$R1/scripts/git-hooks" "$OUT"

# 10. A REPAIR THAT DID NOT LAND IS STILL A REFUSAL. What git will use is read back
#     after the write, never assumed from it (L581): here a setting given on the
#     command line outranks the repository's file, so the write cannot change it.
R10="$(new_repo repair-outranked)"
git -C "$R10" config core.hooksPath "$R10/scripts/git-hooks"
OUT="$( cd "$R10" && GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath \
    GIT_CONFIG_VALUE_0="$R10/scripts/git-hooks" bash "$ROOT/$TARGET" --repair 2>&1 )"; ST=$?
check "a repair git does not take is refused" "$ST" "1" "$OUT"
check "and the refusal says it could not be set back" "$(says "$OUT" "could not set it back")" "yes"

harness_end
