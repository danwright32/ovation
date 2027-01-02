#!/bin/bash
# The push gate's run of its file checks on the branch merged with origin/main.
#
# ovation#1068. Each case builds a throwaway repository whose gate names small
# checks of its own, moves origin/main past the branch, and runs the real
# scripts/check-merged-with-main.sh against it through OVATION_REPO_ROOT. The
# real gate's classification is held here too: every gate_check in
# scripts/git-hooks/pre-push must be listed in scripts/merged-tree-checks.tsv as
# merged or excluded with a reason, so a check added to the gate cannot be left
# out of the merged run without somebody writing down why.
#
# The case that proves the point is a rule ONLY main holds: the branch passes its
# own check, and the merged tree, carrying main's stricter rule, does not. The
# branch's own run is asserted green in the same fixture, so the refusal can only
# have come from the merge (L1001).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "merged with main tests" 39

CHECK="scripts/check-merged-with-main.sh"
require_target "$CHECK"
require_target "scripts/merged-tree-checks.tsv"
harness_temp_dir WORK
REAL="$PWD"

# The checks every fixture gate names. check-banned.sh refuses any file under
# app/ holding a word listed in scripts/banned.txt, and lists the files git
# tracks there, so a merged run that read the wrong index would show it.
# check-measurable.sh answers CANNOT MEASURE (its 2) while app/unmeasurable
# exists. check-machine.sh stands for an excluded check and is never run here.
write_fixture_scripts() {
    local r="$1"
    mkdir -p "$r/scripts/git-hooks" "$r/app"
    cat > "$r/scripts/check-banned.sh" <<'SH'
#!/bin/bash
cd "$(dirname "$0")/.." || exit 4
files="$(git ls-files app)"
echo "scanned $(printf '%s\n' "$files" | grep -c .) tracked file(s) under app"
echo "common $(git rev-parse --path-format=absolute --git-common-dir)"
found=0
while IFS= read -r word; do
    [ -n "$word" ] || continue
    for f in $files; do
        if grep -q "$word" "$f"; then echo "BANNED: $PWD/$f:1 holds $word"; found=1; fi
    done
done < scripts/banned.txt
exit "$found"
SH
    cat > "$r/scripts/check-measurable.sh" <<'SH'
#!/bin/bash
cd "$(dirname "$0")/.." || exit 4
if [ -e app/unmeasurable ]; then echo "CANNOT MEASURE: app/unmeasurable is here"; exit 2; fi
exit 0
SH
    printf '#!/bin/bash\nexit 0\n' > "$r/scripts/check-machine.sh"
    chmod +x "$r/scripts/check-banned.sh" "$r/scripts/check-measurable.sh" "$r/scripts/check-machine.sh"
    cat > "$r/scripts/git-hooks/pre-push" <<'SH'
#!/bin/bash
gate_check check-banned.sh "a banned word."
gate_check check-measurable.sh "not measurable." 2
gate_check check-machine.sh "the machine."
gate_check check-merged-with-main.sh "the merged tree."
SH
    printf '%s\t%s\t%s\n' \
        check-banned.sh merged "Reads app/ in the tree." \
        check-measurable.sh merged "Reads app/ in the tree." \
        check-machine.sh excluded "Reads this machine only." \
        check-merged-with-main.sh excluded "It is this check." > "$r/scripts/merged-tree-checks.tsv"
    printf 'alpha\n' > "$r/scripts/banned.txt"
    printf 'hello\n' > "$r/app/a.txt"
}

# A repository with one base commit on main and a branch `feature` cut from it,
# main still checked out (on_main and on_branch check out what they commit to),
# with a bare repository beside it as origin, holding main. The
# check fetches main from origin before it merges, so origin is a real remote.
new_repo() {
    [ -n "$WORK" ] || exit 1
    local r="$WORK/$1"; rm -rf "$r" "$r.git"; mkdir -p "$r"
    git init -q --bare -b main "$r.git" >/dev/null 2>&1
    ( cd "$r" && git init -q -b main && git config user.email t@t && git config user.name t \
        && git config commit.gpgsign false && git remote add origin "$r.git" ) >/dev/null 2>&1
    write_fixture_scripts "$r"
    ( cd "$r" && git add -A && git commit -qm base && git branch feature \
        && git -C "$r.git" fetch -q "$r" main:main && git -C "$r" fetch -q origin ) >/dev/null 2>&1
    printf '%s' "$r"
}

# Commit on main, bring it into origin (a fetch into the bare repository, which
# is what a push would leave there), and go back to the branch.
on_main() {
    local r="$1" msg="$2"
    ( cd "$r" && git checkout -q main && git add -A && git commit -qm "$msg" \
        && git -C "$r.git" fetch -q "$r" main:main && git -C "$r" fetch -q origin && git checkout -q feature ) >/dev/null 2>&1
}
on_branch() {
    ( cd "$1" && git checkout -q feature && git add -A && git commit -qm "$2" ) >/dev/null 2>&1
}
short_of() { git -C "$1" log main --format=%h -1 --fixed-strings --grep="$2"; }

run_check() {
    local r="$1"; shift
    ( cd "$r" && env -u OVATION_GATE_UNMEASURED -u OVATION_MERGE_WITH OVATION_REPO_ROOT="$r" "$@" "$REAL/$CHECK" 2>&1 )
}

# ---------------------------------------------------------------------------
# 1. A RULE ONLY MAIN HOLDS. main bans "beta" (M1) and makes an unrelated
#    change (M2); the branch adds a file holding "beta".
# ---------------------------------------------------------------------------
R1="$(new_repo rule)"
printf 'alpha\nbeta\n' > "$R1/scripts/banned.txt"
on_main "$R1" "ban beta (#11)"
( cd "$R1" && git checkout -q main ) >/dev/null 2>&1
printf 'unrelated\n' > "$R1/app/other.txt"
on_main "$R1" "an unrelated change (#12)"
printf 'beta\n' > "$R1/app/b.txt"
on_branch "$R1" "use beta"

check_exit "the branch passes its own check, so only the merge can refuse it" \
    0 bash -c 'cd "$1" && ./scripts/check-banned.sh' check-banned "$R1"
mkdir -p "$WORK/tmp1"
OUT1="$(run_check "$R1" TMPDIR="$WORK/tmp1")"; ST1=$?
check "a branch breaking a rule only main holds is refused" "$ST1" "1" "$OUT1"
check "and the check it breaks is named" \
    "$(printf '%s\n' "$OUT1" | grep -c '^FAILS ON THE MERGED TREE: check-banned.sh')" "1"
check "and the main commit that brought the rule is named, by its pull request" \
    "$(printf '%s\n' "$OUT1" | grep -c "$(short_of "$R1" 'ban beta (#11)').*(#11)")" "1"
# The commit is looked up first: an empty pattern would match every line. It is
# main's tip, so the summary names it as what was merged with; only the list of
# blamed commits, indented under the check, must leave it out.
M2_SHORT="$(short_of "$R1" 'an unrelated change (#12)')"
check "and main's unrelated commit is not blamed" \
    "${M2_SHORT:-not found}:$(printf '%s\n' "$OUT1" | grep -c "^        ${M2_SHORT:-not found} ")" "${M2_SHORT:-found}:0"
check "and the merged tree was read through its own index, which holds main's new file" \
    "$(printf '%s\n' "$OUT1" | grep -c '^    | scanned 3 tracked file(s) under app$')" "1"
check "and the passing merged check is counted, never left out" \
    "$(printf '%s\n' "$OUT1" | grep -c '^1 of 2 merged check(s) passed')" "1"
check "and the check classified as excluded never ran on the merged tree" \
    "$(printf '%s\n' "$OUT1" | grep -c 'check-machine.sh')" "0"
check "and the scratch folder it wrote the merged tree into is gone afterwards" \
    "$(ls -A "$WORK/tmp1" | grep -c .)" "0"
check "and so is its entry in git's list of worktrees" \
    "$(git -C "$R1" worktree list | grep -c .)" "1"
# A check that asks git where its checkout lives (the sibling checks find Downbeat
# and Overture beside the PRIMARY checkout that way) must be told this clone's,
# never the scratch folder's.
check "and a check asking git where its repository lives is told this clone's" \
    "$(printf '%s\n' "$OUT1" | grep -cxF "    | common $(git -C "$R1" rev-parse --path-format=absolute --git-common-dir)")" "1"

# git exports GIT_DIR to its hooks. Every git question here and in the checks it
# runs must still be about the repository and tree it names.
OUT1G="$(cd "$R1" && env -u OVATION_GATE_UNMEASURED GIT_DIR="$R1/.git" OVATION_REPO_ROOT="$R1" "$REAL/$CHECK" 2>&1)"; ST1G=$?
check "under an inherited GIT_DIR, as in a hook, the outcome is the same" \
    "$ST1G:$(printf '%s\n' "$OUT1G" | grep -c '^    | scanned 3 tracked file(s) under app$')" "1:1" "$OUT1G"

# ---------------------------------------------------------------------------
# 2. A CHECK MAIN ADDED runs on the merged tree on the first push after it
#    lands, because the list is read from the merged tree.
# ---------------------------------------------------------------------------
R2="$(new_repo added)"
printf '#!/bin/bash\ncd "$(dirname "$0")/.." || exit 4\nif [ -e app/b.txt ]; then echo "NEW RULE: app/b.txt is not allowed"; exit 1; fi\n' \
    > "$R2/scripts/check-new.sh"
chmod +x "$R2/scripts/check-new.sh"
printf 'gate_check check-new.sh "the new rule."\n' >> "$R2/scripts/git-hooks/pre-push"
printf 'check-new.sh\tmerged\tReads app/ in the tree.\n' >> "$R2/scripts/merged-tree-checks.tsv"
on_main "$R2" "add check-new (#21)"
printf 'fine\n' > "$R2/app/b.txt"
on_branch "$R2" "add b"
OUT2="$(run_check "$R2")"; ST2=$?
check "a check only main's gate names is run on the merged tree and refuses" \
    "$ST2:$(printf '%s\n' "$OUT2" | grep -c '^FAILS ON THE MERGED TREE: check-new.sh')" "1:1" "$OUT2"
check "and main's commit adding it is named" \
    "$(printf '%s\n' "$OUT2" | grep -c "$(short_of "$R2" 'add check-new (#21)').*(#21)")" "1"

# A check main added to its gate WITHOUT a line in the list is refused by name:
# the merged run will not quietly skip a check nobody classified.
R2B="$(new_repo unlisted)"
printf '#!/bin/bash\nexit 0\n' > "$R2B/scripts/check-new.sh"; chmod +x "$R2B/scripts/check-new.sh"
printf 'gate_check check-new.sh "the new rule."\n' >> "$R2B/scripts/git-hooks/pre-push"
on_main "$R2B" "add check-new unlisted"
printf 'fine\n' > "$R2B/app/b.txt"
on_branch "$R2B" "add b"
OUT2B="$(run_check "$R2B")"; ST2B=$?
check "a merged tree whose gate names a check its list leaves out is refused" "$ST2B" "1" "$OUT2B"
check "and the unclassified check is named" \
    "$(printf '%s\n' "$OUT2B" | grep -c 'not classified.*check-new.sh')" "1"

# ---------------------------------------------------------------------------
# 3. A CONFLICTING MERGE is its own outcome, with the paths, never a pass.
# ---------------------------------------------------------------------------
R3="$(new_repo conflict)"
printf 'main side\n' > "$R3/app/a.txt"
on_main "$R3" "main edits a (#31)"
printf 'branch side\n' > "$R3/app/a.txt"
on_branch "$R3" "branch edits a"
OUT3="$(run_check "$R3")"; ST3=$?
check "a branch that conflicts with main is refused" "$ST3" "1" "$OUT3"
check "and it says so as a conflict, naming the conflicting path" \
    "$(printf '%s\n' "$OUT3" | grep -c '^CONFLICTS:'):$(printf '%s\n' "$OUT3" | grep -c '^    app/a.txt$')" "1:1"
check "and names the main commit that touched it" \
    "$(printf '%s\n' "$OUT3" | grep -c "$(short_of "$R3" 'main edits a (#31)').*(#31)")" "1"
check "and no check is reported as passed" \
    "$(printf '%s\n' "$OUT3" | grep -c 'passed')" "0"

# ---------------------------------------------------------------------------
# 4. NOTHING TO MERGE: origin/main already in the branch, which it says.
# ---------------------------------------------------------------------------
R4="$(new_repo uptodate)"
printf 'beta\n' > "$R4/app/b.txt"
on_branch "$R4" "branch ahead"
OUT4="$(run_check "$R4")"; ST4=$?
check "a branch that already holds origin/main is allowed" "$ST4" "0" "$OUT4"
check "and it says the merge was skipped and why, rather than passing silently" \
    "$(printf '%s\n' "$OUT4" | grep -c '^SKIPPED: origin/main .* is already in this branch')" "1"

# ---------------------------------------------------------------------------
# 5. FAIL LOUD when the question cannot be asked.
# ---------------------------------------------------------------------------
# MAIN IS FETCHED FIRST, so a rule main gained since this clone last fetched is
# judged too. Another clone pushes the rule to origin after this one's last
# fetch, so this clone's origin/main is still the base and, read as it stands,
# says there is nothing to merge.
R5F="$(new_repo stale)"
printf 'beta\n' > "$R5F/app/b.txt"
on_branch "$R5F" "use beta"
OTHER="$WORK/stale-other"
git clone -q "$R5F.git" "$OTHER" >/dev/null 2>&1
( cd "$OTHER" && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
    && printf 'alpha\nbeta\n' > scripts/banned.txt && git add -A && git commit -qm "ban beta elsewhere (#51)" \
    && git -C "$R5F.git" fetch -q "$OTHER" main:main ) >/dev/null 2>&1
check "the fixture's own origin/main is still the base, so only a fetch can see the rule" \
    "$(cd "$R5F" && git merge-base --is-ancestor refs/remotes/origin/main HEAD && echo stale || echo moved)" "stale"
OUT5F="$(run_check "$R5F")"; ST5F=$?
check "a rule pushed to main after this clone's last fetch is caught at push, the check named" \
    "$ST5F:$(printf '%s\n' "$OUT5F" | grep -c '^FAILS ON THE MERGED TREE: check-banned.sh')" "1:1" "$OUT5F"
check "and the commit that brought it is named, by its pull request" \
    "$(printf '%s\n' "$OUT5F" | grep -c '(#51)$')" "1"

# A FETCH THAT FAILS is its own refusal, never a pass on the last fetched main.
R5="$(new_repo nofetch)"
printf 'fine\n' > "$R5/app/b.txt"
on_branch "$R5" "add b"
( cd "$R5" && git remote set-url origin "$WORK/no-such-remote.git" ) >/dev/null 2>&1
OUT5="$(run_check "$R5")"; ST5=$?
check "a fetch of main that fails is refused as a fault here, its 4" "$ST5" "4" "$OUT5"
check "and it says main could not be fetched, rather than judging the last fetched main" \
    "$(printf '%s\n' "$OUT5" | grep -c '^REFUSED: main could not be fetched from origin'):$(printf '%s\n' "$OUT5" | grep -c 'SKIPPED')" "1:0"

# A shallow clone with no origin/main is CI's pull request checkout, which is
# already the merged tree; nothing here can answer, and it says so (its 2).
R5S="$WORK/shallow"
git clone -q --depth 1 "file://$R1" "$R5S" >/dev/null 2>&1
( cd "$R5S" && git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/HEAD ) >/dev/null 2>&1
OUT5S="$(run_check "$R5S")"; ST5S=$?
check "a shallow clone with no origin/main cannot be measured, its 2" "$ST5S" "2" "$OUT5S"
check "and it names the shallow clone as the reason" \
    "$(printf '%s\n' "$OUT5S" | grep -c '^CANNOT MEASURE: this is a shallow clone')" "1"

# ---------------------------------------------------------------------------
# 6. UNMEASURED ON THE MERGED TREE. Allowed and named only where the branch run
#    could not measure that check either; otherwise the merged run failed to
#    measure what the branch could, and that is refused.
# ---------------------------------------------------------------------------
R6="$(new_repo unmeasured)"
: > "$R6/app/unmeasurable"
on_main "$R6" "main makes it unmeasurable"
printf 'fine\n' > "$R6/app/b.txt"
on_branch "$R6" "add b"
OUT6="$(run_check "$R6")"; ST6=$?
check "a check unmeasured on the merged tree but measured on the branch is refused" \
    "$ST6:$(printf '%s\n' "$OUT6" | grep -c '^FAILS ON THE MERGED TREE: check-measurable.sh (exit 2: not measured on the merged tree')" "1:1" \
    "$OUT6"
OUT6B="$(cd "$R6" && env OVATION_GATE_UNMEASURED="check-measurable.sh " OVATION_REPO_ROOT="$R6" "$REAL/$CHECK" 2>&1)"; ST6B=$?
check "and allowed, named, where the branch run could not measure it either" \
    "$ST6B:$(printf '%s\n' "$OUT6B" | grep -c '^UNMEASURED ON BOTH TREES: check-measurable.sh')" "0:1" "$OUT6B"

R6C="$(new_repo unmeasured-unnamed)"
: > "$R6C/app/unmeasurable"
sed 's/^\(gate_check check-measurable.*\) 2$/\1/' "$R6C/scripts/git-hooks/pre-push" > "$WORK/unnamed-gate" && cat "$WORK/unnamed-gate" > "$R6C/scripts/git-hooks/pre-push"
on_main "$R6C" "main makes it unmeasurable, and the gate no longer lists it"
printf 'fine\n' > "$R6C/app/b.txt"
on_branch "$R6C" "add b"
OUT6C="$(cd "$R6C" && env OVATION_GATE_UNMEASURED="check-measurable.sh " OVATION_REPO_ROOT="$R6C" "$REAL/$CHECK" 2>&1)"; ST6C=$?
check "one the gate does not list is refused on the merged tree whatever the branch run said" \
    "$ST6C:$(printf '%s\n' "$OUT6C" | grep -c '^FAILS ON THE MERGED TREE: check-measurable.sh (exit 2)')" "1:1" "$OUT6C"

# ---------------------------------------------------------------------------
# 7. THE CLASSIFICATION, on the real gate and seen to fail on a fixture.
# ---------------------------------------------------------------------------
OUT7="$("$REAL/$CHECK" --classify-only 2>&1)"; ST7=$?
check "every gate_check in the real gate is classified exactly once, with a reason" "$ST7" "0" "$OUT7"
check "and the classification was really read, not an empty pass" \
    "$(printf '%s\n' "$OUT7" | sed -n 's/^OK: \([0-9]*\) gate check(s) classified.*/\1/p')" \
    "$(grep -cE '^gate_check +check-[a-z-]+\.(sh|py)' "$REAL/scripts/git-hooks/pre-push")"

R7="$(new_repo classify)"
printf 'gate_check check-unlisted.sh "new."\n' >> "$R7/scripts/git-hooks/pre-push"
OUT7A="$(OVATION_REPO_ROOT="$R7" "$REAL/$CHECK" --classify-only 2>&1)"; ST7A=$?
check "a gate_check added with no line in the list fails the classification, by name" \
    "$ST7A:$(printf '%s\n' "$OUT7A" | grep -c 'not classified.*check-unlisted.sh')" "1:1" "$OUT7A"

R7B="$(new_repo classify-reason)"
printf 'check-machine.sh\texcluded\t \n' > "$WORK/machine-line"
grep -v '^check-machine.sh' "$R7B/scripts/merged-tree-checks.tsv" > "$WORK/rest"
cat "$WORK/rest" "$WORK/machine-line" > "$R7B/scripts/merged-tree-checks.tsv"
OUT7B="$(OVATION_REPO_ROOT="$R7B" "$REAL/$CHECK" --classify-only 2>&1)"; ST7B=$?
check "an excluded check with no reason fails the classification" \
    "$ST7B:$(printf '%s\n' "$OUT7B" | grep -c 'check-machine.sh.*no reason')" "1:1" "$OUT7B"

R7C="$(new_repo classify-stale)"
printf 'check-gone.sh\tmerged\tReads nothing now.\n' >> "$R7C/scripts/merged-tree-checks.tsv"
OUT7C="$(OVATION_REPO_ROOT="$R7C" "$REAL/$CHECK" --classify-only 2>&1)"; ST7C=$?
check "a line for a check the gate no longer names fails the classification" \
    "$ST7C:$(printf '%s\n' "$OUT7C" | grep -c 'names no gate check.*check-gone.sh')" "1:1" "$OUT7C"

R7D="$(new_repo classify-role)"
sed 's/^check-banned.sh	merged/check-banned.sh	maybe/' "$R7B/scripts/merged-tree-checks.tsv" > "$WORK/role"
grep -v '^check-machine.sh' "$WORK/role" > "$R7D/scripts/merged-tree-checks.tsv"
printf 'check-machine.sh\texcluded\tReads this machine only.\n' >> "$R7D/scripts/merged-tree-checks.tsv"
OUT7D="$(OVATION_REPO_ROOT="$R7D" "$REAL/$CHECK" --classify-only 2>&1)"; ST7D=$?
check "a role other than merged or excluded fails the classification" \
    "$ST7D:$(printf '%s\n' "$OUT7D" | grep -c 'check-banned.sh.*role')" "1:1" "$OUT7D"

R7E="$(new_repo classify-twice)"
printf 'check-banned.sh\texcluded\tA second opinion.\n' >> "$R7E/scripts/merged-tree-checks.tsv"
OUT7E="$(OVATION_REPO_ROOT="$R7E" "$REAL/$CHECK" --classify-only 2>&1)"; ST7E=$?
check "a check classified twice fails the classification" \
    "$ST7E:$(printf '%s\n' "$OUT7E" | grep -c 'more than once.*check-banned.sh')" "1:1" "$OUT7E"

harness_end
