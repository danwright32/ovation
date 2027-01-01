#!/bin/bash
# The hook installer must refuse rather than take over hooks that already exist,
# and the pre-push hook must refuse a red suite.
#
# ovation#11. Until these land, this repository has no gate of its own at all:
# a push from Dan's terminal, from Xcode's source control panel or from any git
# client runs nothing. Whatever the plan says about the style gate and the test
# gate does not apply here until this does.
#
# THE ENV UNSET BELOW IS THE POINT OF THIS SUITE, and it is carried from the
# source as BEHAVIOUR rather than as a value (L501). Downbeat's harness runs
# `env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK -u SKIP_TEST_CHECK`
# before invoking the hook. Without it, under SKIP_TEST_RUN=1 its harness went
# from 36 passed and 0 failed to 15 passed with 21 failed, because the documented
# one push escape hatch was silently switching off twenty one of the checks
# policing the very gate it escapes, at the exact moment somebody had already
# decided to push past a refusal (downbeat#433, L259).
#
# So: every invocation here goes through hook(), which strips those first. A
# constants table would not have carried this across.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "git hooks tests" 129

INSTALLER="scripts/install-git-hooks.sh"
HOOK="scripts/git-hooks/pre-push"
require_target "$INSTALLER"
require_target "$HOOK"
harness_temp_dir WORK

REPO_ROOT="$PWD"

# THE HOOKS PATH THE REAL GATE CASES RUN UNDER, set by this suite rather than read
# from the machine (ovation#1157). Given in the environment, it outranks the
# clone's shared config, which a suite must never write; the form is the one the
# installer writes, so the gate's own repair finds nothing to do and writes
# nothing either. A case below measures that it outranks.
HOOKS_PATH_PIN=(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=scripts/git-hooks)

# Invoke the hook with every documented escape hatch STRIPPED, so a suite run
# from a shell that has one set cannot silently switch off what it is measuring.
#
# THE MERGE WITH MAIN IS POINTED AT HEAD in the cases that run the real gate on
# this checkout (ovation#1068), so it answers SKIPPED. Those cases measure the
# suite command; merging with a main that has moved would run every file check a
# second time per case and make their outcome depend on what
# main holds today. The merged run has its own cases below and its own suite.
hook() {
    env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK -u SKIP_TEST_CHECK ${HOOKS_PATH_PIN[@]+"${HOOKS_PATH_PIN[@]}"} \
        OVATION_MERGE_WITH=HEAD \
        OVATION_HOOK_TEST_COMMAND="$1" "$REPO_ROOT/$HOOK" < /dev/null 2>&1
}

# THE SAME HOOK ON A MACHINE WITH NO SIBLING CHECKOUTS, which is every CI runner
# and is the condition this suite could not see until it went red there
# (ovation#211). check-plan-claims.sh cannot measure a plan whose claims are all
# about Downbeat and Overture when neither is present, and it says so in a
# sentence that uses the word green while explaining why reporting green would be
# meaningless. That is the check working correctly.
hook_without_siblings() {
    env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK -u SKIP_TEST_CHECK ${HOOKS_PATH_PIN[@]+"${HOOKS_PATH_PIN[@]}"} \
        OVATION_SIBLING_ROOT="$WORK/no-siblings" OVATION_MERGE_WITH=HEAD \
        OVATION_HOOK_TEST_COMMAND="$1" "$REPO_ROOT/$HOOK" < /dev/null 2>&1
}

fresh_repo() {
    local r="$WORK/$1"; rm -rf "$r"; mkdir -p "$r"
    ( cd "$r" && git init -q -b main && git config user.email t@t && git config user.name t ) >/dev/null 2>&1
    mkdir -p "$r/scripts/git-hooks"
    cp "$REPO_ROOT/$INSTALLER" "$r/scripts/"
    printf '%s\n' "$r"
}

# 1. A fresh clone: it points git at the tracked hooks.
R1="$(fresh_repo one)"
OUT1="$( cd "$R1" && bash scripts/install-git-hooks.sh 2>&1 )"; ST1=$?
check "a fresh clone installs cleanly" "$ST1" "0"
check "and git is actually pointed at the tracked hooks" \
    "$( cd "$R1" && git config --local --get core.hooksPath )" "scripts/git-hooks"

# 2. Idempotent. Running it twice is a normal thing to do and must not be an
#    error, or people stop running it.
OUT2="$( cd "$R1" && bash scripts/install-git-hooks.sh 2>&1 )"; ST2=$?
check "running it again is not an error" "$ST2" "0"
check "and it says it was already installed" \
    "$(printf '%s' "$OUT2" | grep -ci "already installed")" "1"

# 3. POINTED SOMEWHERE ELSE: refuse. Silently taking over another tool's hooks
#    is how a gate somebody was relying on stops running without saying anything.
R3="$(fresh_repo three)"
( cd "$R3" && git config --local core.hooksPath "some/other/place" )
OUT3="$( cd "$R3" && bash scripts/install-git-hooks.sh 2>&1 )"; ST3=$?
check "an existing hooksPath is not taken over" \
    "$([ "$ST3" -ne 0 ] && echo nonzero || echo zero)" "nonzero"
check "and it names where git is currently pointed" \
    "$(printf '%s' "$OUT3" | grep -c "some/other/place")" "1"
check "and it did NOT change the setting" \
    "$( cd "$R3" && git config --local --get core.hooksPath )" "some/other/place"

# 4. A REAL HOOK ALREADY IN .git/hooks: refuse and name it. Those stop running
#    the moment core.hooksPath is set, which is a gate silently disappearing.
R4="$(fresh_repo four)"
printf '#!/bin/bash\nexit 0\n' > "$R4/.git/hooks/pre-commit"
chmod +x "$R4/.git/hooks/pre-commit"
OUT4="$( cd "$R4" && bash scripts/install-git-hooks.sh 2>&1 )"; ST4=$?
check "an existing hook file is not silently disabled" \
    "$([ "$ST4" -ne 0 ] && echo nonzero || echo zero)" "nonzero"
check "and it names the hook that would have stopped running" \
    "$(printf '%s' "$OUT4" | grep -c "pre-commit")" "1"

# 5. A .sample file is NOT a real hook. git ships those in every clone, and
#    refusing on them would mean the installer refuses on every fresh clone,
#    which is a guard that fires on the normal case (L324).
R5="$(fresh_repo five)"
printf '#!/bin/bash\n' > "$R5/.git/hooks/pre-commit.sample"
OUT5="$( cd "$R5" && bash scripts/install-git-hooks.sh 2>&1 )"; ST5=$?
check "git's own .sample files do not block installation" "$ST5" "0"

# 6. The hook itself: a green suite lets the push through.
OUT6="$(hook "true")"; ST6=$?
check "a green suite allows the push" "$ST6" "0"
# THE SENTENCE, NOT THE WORD ANYWHERE IN THE OUTPUT. This counted every line
# containing "green" and expected exactly one, which made it an assertion about
# what every OTHER check in the gate happens to say. It went red on CI and
# nowhere else, for a completely correct reason: with no sibling checkouts
# check-plan-claims.sh reports that it cannot measure, and its message uses the
# word. Main was red for at least two commits on that (ovation#211).
#
# It is the same fault the red case below was already narrowed for, where "red"
# matched inside "registered", and it is the same remedy: match the line the hook
# actually prints.
check "and it says the suite was green" \
    "$(printf '%s\n' "$OUT6" | grep -c '^pre-push: unit suite is green\.$')" "1"

# AND IT STILL SAYS IT EXACTLY ONCE WHERE ANOTHER CHECK ALSO SAYS THE WORD.
# Without this the narrowing above is a change nothing exercises, and the next
# person to widen it back to a word count would find the suite green here and red
# on CI all over again (L1).
OUT6B="$(hook_without_siblings "true")"; ST6B=$?
check "a green suite allows the push with no siblings on the machine" "$ST6B" "0"
check "and it still says the suite was green exactly once" \
    "$(printf '%s\n' "$OUT6B" | grep -c '^pre-push: unit suite is green\.$')" "1"
check "even though another check's message also uses the word" \
    "$([ "$(printf '%s\n' "$OUT6B" | grep -ci green)" -ge 2 ] && echo yes || echo no)" "yes"

# 7. A RED suite refuses. This is the whole job.
OUT7="$(hook "exit 1")"; ST7=$?
check "a red suite refuses the push" \
    "$([ "$ST7" -ne 0 ] && echo nonzero || echo zero)" "nonzero"
# WHOLE WORDS. This was `refus\|blocked\|red`, and "red" is a substring of
# "registered": the moment another check in the gate printed the word, this
# counted two matching lines and failed on a hook that was working perfectly
# (ovation#58). A pattern that matches a fragment of an unrelated word is
# measuring the wrong thing in both directions (L156).
# THE REFUSAL SENTENCE, not any line holding the word. This was
# `refused|blocked|\bred\b` counted over the whole output, which was already
# once too loose ("red" inside "registered") and became loose again the moment
# the gate learned to SAY that a check went unmeasured: on a machine where one
# cannot measure, "the push is not refused for it" is a second matching line and
# this went red on a hook that was working perfectly. Found by CI, which is the
# only machine that has ever been in that state (ovation#135, ovation#143, L156).
check "and it says why, rather than failing silently" \
    "$(printf '%s' "$OUT7" | grep -c 'Push refused')" "1"

# 7b. A suite the runner calls UNMEASURED because the display was off (its exit
#     8, ovation#972) refuses too, in its own words: nothing failed, so it is
#     never called red, and what to do about it is not what to do about a red.
#     The runner has already tried to wake the display by then, so the hook
#     says that and does not ask for what was tried.
OUT7B="$(hook "exit 8")"; ST7B=$?
check "a run left unmeasured by a display that was off refuses the push" \
    "$([ "$ST7B" -ne 0 ] && echo nonzero || echo zero):$(printf '%s' "$OUT7B" | grep -c 'Push refused')" "nonzero:1"
check "and says the display was off, that the runner could not wake it or keep it on, and when to push again" \
    "$(printf '%s' "$OUT7B" | grep -c 'pre-push: the display was off'):$(printf '%s' "$OUT7B" | grep -c 'the runner could not wake it or keep it on'):$(printf '%s' "$OUT7B" | grep -c 'Push again once the display is on')" "1:1:1"
check "and never calls it a red suite" \
    "$(printf '%s' "$OUT7B" | grep -c 'the suite is RED')" "0"

# 7c. A run whose click tests a locked screen left out (its exit 9, ovation#922)
#     refuses a push it cannot place: a push whose change can reach what those
#     tests drive waits for an unlocked screen, and one nobody can place might.
OUT7C="$(hook "exit 9")"; ST7C=$?
check "a run whose click tests a locked screen left unmeasured refuses a push it cannot place" \
    "$([ "$ST7C" -ne 0 ] && echo nonzero || echo zero):$(printf '%s' "$OUT7C" | grep -c 'Push refused')" "nonzero:1"
check "and says the screen was locked and when to push again, never that the suite was red" \
    "$(printf '%s' "$OUT7C" | grep -c 'the screen was locked, so the click tests were not measured'):$(printf '%s' "$OUT7C" | grep -c 'Push again once the screen is unlocked'):$(printf '%s' "$OUT7C" | grep -c 'the suite is RED')" "1:1:0"

# 8. The documented escape hatch works, and SAYS it was used. An override that
#    can happen quietly is one that happens by accident.
OUT8="$(SKIP_TEST_RUN=1 env ${HOOKS_PATH_PIN[@]+"${HOOKS_PATH_PIN[@]}"} OVATION_HOOK_TEST_COMMAND="exit 1" "$REPO_ROOT/$HOOK" < /dev/null 2>&1)"; ST8=$?
check "the documented override lets a red suite through" "$ST8" "0"
check "and it announces itself rather than being silent" \
    "$(printf '%s' "$OUT8" | grep -c "SKIP_TEST_RUN")" "1"

# 9. AND THE CARRY OVER ITSELF. Running this suite under SKIP_TEST_RUN=1 must not
#    change its own counts, because hook() strips it. If that stripping were ever
#    dropped, this assertion goes red rather than the suite quietly measuring a
#    hook with its checks switched off (downbeat#433, L259).
# What the hook said is kept and shown on a failure, never discarded (ovation#540).
SELF_SAID="$(SKIP_TEST_RUN=1 env ${HOOKS_PATH_PIN[@]+"${HOOKS_PATH_PIN[@]}"} OVATION_MERGE_WITH=HEAD OVATION_HOOK_TEST_COMMAND="exit 1" bash -c '
    env -u SKIP_TEST_RUN "'"$REPO_ROOT/$HOOK"'" < /dev/null' 2>&1)"; SELF=$?
check "the escape hatch is stripped before the hook is measured" \
    "$([ "$SELF" -ne 0 ] && echo refused || printf 'allowed, and the hook said:\n%s' "$SELF_SAID")" "refused"

# ---------------------------------------------------------------------------
# THE GATE JUDGES THE TREE BEING PUSHED, NOT THE TREE THE HOOK FILE LIVES IN
# (ovation#138).
#
# core.hooksPath was set to an ABSOLUTE path inside the primary checkout, and the
# hook derived its own root from its own file's location. So a push from a
# worktree ran the primary checkout's hook against the primary checkout's tree
# and the primary checkout's copy of every guard. The branch being pushed was
# never looked at, which is a gate reading its criteria from a revision it is not
# judging (L398).
#
# It failed in BOTH directions, so both are staged here. One test alone would
# prove half of it and the half it proves is the forgiving one.
#
# Measured on 2026-09-08: pushing a worktree branch was refused for a fault that
# existed only in the primary checkout, and the fix for that fault was already
# committed ON the branch being refused.
# EVERY CHECK THE GATE NAMES GETS A PASSING STUB, derived from the hook itself
# rather than listed here, so a check added to the gate tomorrow is staged by
# these cases without anybody remembering to (L41, L96). The gate refuses a name
# it cannot find, which is what makes that derivation load bearing rather than
# convenient.
gate_check_names() { grep -oE '^gate_check +check-[a-z-]+\.(sh|py)' "$REPO_ROOT/$HOOK" | awk '{print $2}'; }

stage_tree() {
    # Guarded against an empty WORK before any rm, the way new_tree in
    # scripts/test-check-ported-artifacts.sh is: the harness makes WORK and exits
    # if mktemp failed, and a recursive delete built from a variable is not the
    # place to rely on that holding somewhere else (L5).
    [ -n "$WORK" ] || exit 1
    local r="$WORK/$1"; rm -rf "$r"; mkdir -p "$r/scripts/git-hooks"
    ( cd "$r" && git init -q -b main && git config user.email t@t && git config user.name t ) >/dev/null 2>&1
    printf '#!/bin/bash\necho "SUITE-FROM-%s"\necho "SKIP=${OVATION_SKIP_XCODE_PHASE:-}"\nexit %s\n' "$1" "$2" > "$r/scripts/run-tests.sh"
    chmod +x "$r/scripts/run-tests.sh"
    local c
    for c in $(gate_check_names); do
        printf '#!/bin/bash\nexit 0\n' > "$r/scripts/$c"
        chmod +x "$r/scripts/$c"
    done
    cp "$REPO_ROOT/$HOOK" "$r/scripts/git-hooks/pre-push"
    # THE REAL PRODUCT PREDICATE, WITH ONLY THE BUILD LOCATION STAGED
    # (ovation#273). The gate refuses a push that will need built products before
    # running anything, through the same lib the bundle suites read, so the lib
    # is copied rather than stubbed and what counts as "built" is the real rule.
    # Only the xcodebuild query that says WHERE products live is replaced, by a
    # later definition, so no case here runs xcodebuild or needs a project (L2).
    # Both configurations are built by default; a case removes what it needs.
    mkdir -p "$r/scripts/lib"
    cp "$REPO_ROOT/scripts/lib/built-product.sh" "$r/scripts/lib/built-product.sh"
    cp "$REPO_ROOT/scripts/lib/require.sh" "$r/scripts/lib/require.sh"
    # THE REAL DERIVATION OF WHAT THE XCODE PHASE READS (ovation#358), copied for
    # the same reason: a stub would let these cases pass on a rule the gate does
    # not actually apply. It reads this staged tree, whose runner names nothing.
    cp "$REPO_ROOT/scripts/lib/xcode-phase-inputs.sh" "$r/scripts/lib/xcode-phase-inputs.sh"
    # THE REAL ANSWER TO WHICH COMMITS A PUSH SENDS (ovation#1275), copied for the
    # same reason again. The gate refuses a tree without it, and its own suite,
    # scripts/test-pushed-commits.sh, holds what it answers.
    cp "$REPO_ROOT/scripts/lib/pushed-commits.sh" "$r/scripts/lib/pushed-commits.sh"
    printf '\nbuilt_product_path() { printf "%%s/%%s" "%s/products" "$1"; }\n' "$r" \
        >> "$r/scripts/lib/built-product.sh"
    local config
    for config in Debug Release; do
        mkdir -p "$r/products/$config/Ovation.app/Contents/MacOS"
        : > "$r/products/$config/Ovation.app/Contents/MacOS/Ovation"
    done
    printf '%s' "$r"
}

# The hook FILE comes from one tree and the push comes from the other, which is
# exactly the shape a worktree push has. No command is injected: the point is
# WHICH scripts/run-tests.sh gets run.
hook_from_tree_in() {
    ( cd "$2" && env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK -u SKIP_TEST_CHECK \
        bash "$1/scripts/git-hooks/pre-push" < /dev/null 2>&1 )
}

HOOKTREE="$(stage_tree hooktree 0)"   # the checkout the hook file lives in: green
PUSHTREE="$(stage_tree pushtree 1)"   # the tree actually being pushed: red

OUT138A="$(hook_from_tree_in "$HOOKTREE" "$PUSHTREE")"; ST138A=$?
check "a red tree is refused even though the hook file's own checkout is green" \
    "$([ "$ST138A" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it was the pushed tree's suite that ran, not the hook file's" \
    "$(printf '%s' "$OUT138A" | grep -c 'SUITE-FROM-pushtree')" "1"

# The other direction, and it is the one that actually bit: a green branch
# refused for a fault that lives only in the checkout the hook file sits in.
HOOKTREE2="$(stage_tree hooktree2 1)"  # the hook file's checkout: red
PUSHTREE2="$(stage_tree pushtree2 0)"  # the tree being pushed: green

OUT138B="$(hook_from_tree_in "$HOOKTREE2" "$PUSHTREE2")"; ST138B=$?
check "a green tree is allowed even though the hook file's own checkout is red" \
    "$([ "$ST138B" -ne 0 ] && echo refused || echo allowed)" "allowed"
check "and the hook file's checkout's suite was never run" \
    "$(printf '%s' "$OUT138B" | grep -c 'SUITE-FROM-hooktree2')" "0"

# ---------------------------------------------------------------------------
# THE MACHINE'S HOOKS PATH DOES NOT REACH THE CASES THAT RUN THE REAL GATE
# Those cases run this checkout's hook in this checkout, so every git question
# the gate asks reads the clone's shared config, which Claude Code makes absolute
# whenever it makes an agent worktree (claude-config#5608): a fact about the
# machine that would read as a fault in the tree. Here an absolute path stands in
# for the machine's, given through the environment so the real config is never
# touched, and hook() replaces it with its pin. So the gate seeing only the pinned
# path is what this measures: without the pin in hook(), this case is red. That
# the pin also beats a repository's own setting is the case after it.
OUT1157A="$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath \
    GIT_CONFIG_VALUE_0="$REPO_ROOT/scripts/git-hooks" hook "true")"; ST1157A=$?
check "a green suite is allowed whatever hooks path this machine holds" \
    "$([ "$ST1157A" = 0 ] && echo allowed || printf 'refused, and the hook said:\n%s' "$OUT1157A")" "allowed"

# AND THE PIN THOSE CASES SET OUTRANKS A REPOSITORY'S OWN SETTING, measured
# rather than trusted from git's documentation (L82): the environment above is a
# stand in for the shared config, and this is the step that makes it a fair one.
R1157="$(fresh_repo pin)"
git -C "$R1157" config --local core.hooksPath "$R1157/scripts/git-hooks"
check "the hooks path the cases pin outranks a repository's own absolute one" \
    "$( cd "$R1157" && env ${HOOKS_PATH_PIN[@]+"${HOOKS_PATH_PIN[@]}"} git config --get core.hooksPath )" "scripts/git-hooks"

# THE GATE SETS THIS REPOSITORY'S OWN ABSOLUTE PATH BACK AND GOES ON (ovation#1157),
# in a staged tree carrying the real check, so the write lands in a throwaway
# repository. Anything else is left exactly as it was.
REPAIRTREE="$(stage_tree repairtree 0)"
cp "$REPO_ROOT/scripts/check-hooks-path.sh" "$REPAIRTREE/scripts/check-hooks-path.sh"
git -C "$REPAIRTREE" config --local core.hooksPath "$REPAIRTREE/scripts/git-hooks"
OUT1157B="$(hook_from_tree_in "$REPAIRTREE" "$REPAIRTREE")"; ST1157B=$?
check "the gate sets an absolute path to this repository's own hooks back and lets the push go on" \
    "$ST1157B:$(git -C "$REPAIRTREE" config --get core.hooksPath)" "0:scripts/git-hooks"
check "and says so in one line" \
    "$(printf '%s\n' "$OUT1157B" | grep -c '^REPAIRED: core\.hooksPath')" "1"

FOREIGNTREE="$(stage_tree foreigntree 0)"
cp "$REPO_ROOT/scripts/check-hooks-path.sh" "$FOREIGNTREE/scripts/check-hooks-path.sh"
mkdir -p "$WORK/another-tools-hooks"
git -C "$FOREIGNTREE" config --local core.hooksPath "$WORK/another-tools-hooks"
OUT1157C="$(hook_from_tree_in "$FOREIGNTREE" "$FOREIGNTREE")"; ST1157C=$?
check "and leaves another tool's hooks path exactly as it was" \
    "$ST1157C:$(git -C "$FOREIGNTREE" config --get core.hooksPath)" "0:$WORK/another-tools-hooks"

# A REPAIR THAT CANNOT LAND IS REFUSED WITH ITS OWN REASON (L11). A setting given in
# the environment outranks the repository's file, so the repair's write reads back
# unchanged; the person has to be told that, not only the plain refusal, whose
# remedy is the repair that just failed.
STUCKTREE="$(stage_tree stucktree 0)"
cp "$REPO_ROOT/scripts/check-hooks-path.sh" "$STUCKTREE/scripts/check-hooks-path.sh"
OUT1157D="$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath \
    GIT_CONFIG_VALUE_0="$STUCKTREE/scripts/git-hooks" hook_from_tree_in "$STUCKTREE" "$STUCKTREE")"; ST1157D=$?
check "a repair outranked by the environment is refused" \
    "$([ "$ST1157D" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and the refusal says the repair could not set it back, and why" \
    "$(printf '%s\n' "$OUT1157D" | grep -c 'could not set it back\|outranks the')" "2"
check "and never claims the gate set it back" \
    "$(printf '%s\n' "$OUT1157D" | grep -c 'set it back themselves')" "0"
check "and names the outranking setting as the thing to remove, never the file it outranks" \
    "$(printf '%s\n' "$OUT1157D" | grep -c 'GIT_CONFIG_COUNT'):$(printf '%s\n' "$OUT1157D" | grep -c 'Set it by hand')" "1:0"

# ---------------------------------------------------------------------------
# AND THE PLATFORM BEHAVIOUR THE FIX RESTS ON IS MEASURED, NOT TRUSTED (L82).
#
# The installer sets core.hooksPath to a RELATIVE path, and the whole reason that
# is the right form is a documented claim about git: a relative hooksPath is
# resolved against the working directory the hook runs in, which for a pre-push
# is the top of the tree being pushed from. If that claim is wrong, every
# worktree runs the primary's hook FILE however carefully the file resolves its
# root. So it is measured here with a real push.
PRIMARY="$WORK/hookpath"; rm -rf "$PRIMARY"; mkdir -p "$PRIMARY/scripts/git-hooks"
git init -q --bare "$WORK/hookpath-remote.git" >/dev/null 2>&1
(
    cd "$PRIMARY" && git init -q -b main && git config user.email t@t && git config user.name t
    git remote add origin "$WORK/hookpath-remote.git"
    printf '#!/bin/bash\necho "HOOK-FROM-PRIMARY" >&2\nexit 0\n' > scripts/git-hooks/pre-push
    chmod +x scripts/git-hooks/pre-push
    git config --local core.hooksPath scripts/git-hooks
    git add scripts/git-hooks/pre-push && git commit -qm one
    git worktree add -q -b side "$WORK/hookpath-wt"
) >/dev/null 2>&1
(
    cd "$WORK/hookpath-wt"
    printf '#!/bin/bash\necho "HOOK-FROM-WORKTREE" >&2\nexit 0\n' > scripts/git-hooks/pre-push
    chmod +x scripts/git-hooks/pre-push
    git add scripts/git-hooks/pre-push && git commit -qm two
) >/dev/null 2>&1
PUSHOUT="$( cd "$WORK/hookpath-wt" && git push origin side 2>&1 )"
check "a relative hooksPath runs the pushing worktree's own hook" \
    "$(printf '%s' "$PUSHOUT" | grep -c 'HOOK-FROM-WORKTREE')" "1"
check "and not the primary checkout's copy of it" \
    "$(printf '%s' "$PUSHOUT" | grep -c 'HOOK-FROM-PRIMARY')" "0"

# ---------------------------------------------------------------------------
# AN ABSOLUTE hooksPath POINTING AT THIS REPOSITORY'S OWN HOOKS IS UPGRADED.
#
# Configuration installed into git is a COPY, so changing the installer changed
# nothing on the machine that had already run the old one, and nothing reported a
# machine still carrying it (L423). This repository's own config held an absolute
# path while the installer had been writing a relative one, which is what made
# every worktree run the primary's hook.
#
# It is only ever upgraded when it points at THIS repository's tracked hooks.
# Anything else is still refused, because taking over another tool's hooks
# silently is how a gate somebody relied on stops running (case 3 above covers
# the relative form of that; this covers the absolute one, which is the form the
# upgrade has to tell apart from its own).
R138="$(fresh_repo upgrade)"
( cd "$R138" && git config --local core.hooksPath "$R138/scripts/git-hooks" )
OUT138C="$( cd "$R138" && bash scripts/install-git-hooks.sh 2>&1 )"; ST138C=$?
check "an absolute path to this repo's own hooks is upgraded, not refused" "$ST138C" "0"
check "and the setting is now the relative form" \
    "$( cd "$R138" && git config --local --get core.hooksPath )" "scripts/git-hooks"
# ANCHORED TO THE SENTENCE, not the word (ovation#213). Counting `absolute`
# anywhere in the output is an assertion about every other line the installer
# prints, and this file has already been bitten by that shape twice (`red` inside
# `registered`, and `green` in ovation#211).
check "and it says what it changed rather than doing it silently" \
    "$(printf '%s\n' "$OUT138C" \
        | grep -c "^Upgraded: core\.hooksPath was an absolute path to this repository's own$")" "1"

R138D="$(fresh_repo foreign)"
( cd "$R138D" && git config --local core.hooksPath "/somewhere/else/git-hooks" )
OUT138D="$( cd "$R138D" && bash scripts/install-git-hooks.sh 2>&1 )"; ST138D=$?
check "an absolute path to somebody else's hooks is still refused" \
    "$([ "$ST138D" -ne 0 ] && echo refused || echo taken-over)" "refused"

# ---------------------------------------------------------------------------
# THE GATE READS EXIT CODES, NOT TRUTHINESS (ovation#135).
#
# Every check was `if ! script; then echo <one sentence>; exit 1; fi`, so a check
# that went to real trouble to keep three outcomes apart had two of them
# collapsed into the single sentence that sends somebody hunting for a leak that
# is not there. Worse, it meant NOBODY BUT THIS MAC COULD PUSH: the identity
# guard derives its needles from sources outside the repository, so a fresh
# clone, Dan's second machine and a CI runner were each told the tree was
# contaminated (L11, L148, L36).
#
# DAN'S DECISION, 2026-09-08: refuse only when the machine SHOULD have been able
# to measure. So the codes carry that, and one function applies it to every check
# rather than ten copies of the same case statement drifting apart (L30, L613).
#
#   0  passed
#   2  could not measure, and nothing here ever could have: allowed, and said
#   4  could not measure, and this machine had what it needed: refused
#   anything else: refused, with that check's own sentence
commit_file() {
    ( cd "$1" && mkdir -p "$(dirname "$2")" && printf 'x\n' > "$2" \
      && git add "$2" && git commit -qm "c" ) >/dev/null 2>&1
    ( cd "$1" && git rev-parse HEAD )
}
hook_with_range() {
    ( cd "$1" && printf '%s\n' "$2" | env -u SKIP_TEST_RUN -u FORCE_TEST_RUN \
        -u SKIP_STYLE_CHECK -u SKIP_TEST_CHECK \
        bash "$1/scripts/git-hooks/pre-push" origin "$1" 2>&1 )
}
ZEROS="0000000000000000000000000000000000000000"

add_check() {
    printf '#!/bin/bash\necho "CHECK-%s-RAN"\nexit %s\n' "$2" "$3" > "$1/scripts/$2"
    chmod +x "$1/scripts/$2"
}

# ovation#395. A PUSH THAT ONLY DELETES STANDS DOWN, and says so. A deletion
# carries no commits and no tree, so there is nothing for any check or the suite
# to judge; removing three merged branches ran the whole gate three times. The
# stand down is no broader than its reason (L324): one real ref alongside the
# deletion and everything runs.
G395="$(stage_tree gate395 0)"; add_check "$G395" "check-identity-leaks.sh" 0
OUT395A="$(hook_with_range "$G395" "(delete) $ZEROS refs/heads/merged-branch 1111111111111111111111111111111111111111")"; ST395A=$?
check "a push that only deletes a branch is allowed" "$ST395A" "0"
check "and it says it stood down because nothing was being pushed" \
    "$(printf '%s' "$OUT395A" | grep -c 'only deletes')" "1"
check "and neither the checks nor the suite ran" \
    "$(printf '%s' "$OUT395A" | grep -cE 'CHECK-check-identity-leaks.sh-RAN|SUITE-FROM')" "0"
HEAD395="$(git -C "$G395" rev-parse -q --verify HEAD 2>/dev/null || true)"
if [ -z "$HEAD395" ]; then
    ( cd "$G395" && git add -A && git commit -qm staged ) >/dev/null 2>&1
    HEAD395="$(git -C "$G395" rev-parse HEAD)"
fi
OUT395B="$(hook_with_range "$G395" "$(printf '%s\n%s' \
    "(delete) $ZEROS refs/heads/merged-branch 1111111111111111111111111111111111111111" \
    "refs/heads/main $HEAD395 refs/heads/main $ZEROS")")"; ST395B=$?
check "a deletion pushed alongside real commits still runs the checks" \
    "$(printf '%s' "$OUT395B" | grep -c 'CHECK-check-identity-leaks.sh-RAN')" "1"
check "and does not claim to have stood down" \
    "$(printf '%s' "$OUT395B" | grep -c 'only deletes')" "0"

# ovation#356. A PUSH GIT HAS ALREADY REFUSED STANDS DOWN BEFORE ANYTHING RUNS.
#
# git asks the remote for its tips BEFORE it runs a pre-push, and it leaves out
# of the hook's list every ref it has already decided cannot land: behind the
# remote (an amend after the first push), a stale --force-with-lease, or already
# up to date. When that is every ref, the list is EMPTY, and the gate used to read
# an empty list as a push it could not place and run the whole suite, twenty
# minutes, before git printed the rejection it had known about from the start.
#
# The premise is git's behaviour, so it is MEASURED here with real pushes to a
# throwaway bare remote, never assumed (L82), and the gate is measured on those
# same real pushes.
R356="$(stage_tree gate356 0)"
git init -q --bare "$WORK/gate356-remote.git" >/dev/null 2>&1
(
    cd "$R356" && git remote add origin "$WORK/gate356-remote.git" \
    && git config --local core.hooksPath scripts/git-hooks \
    && git add -A && git commit -qm one
) >/dev/null 2>&1
push356() {
    ( cd "$R356" && env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK \
        -u SKIP_TEST_CHECK git push "$@" 2>&1 )
}
OUT356A="$(push356 origin main)"; ST356A=$?
check "the first push runs the gate and lands" \
    "$ST356A:$(printf '%s' "$OUT356A" | grep -c 'SUITE-FROM-gate356')" "0:1"
( cd "$R356" && git commit -q --amend --allow-empty -m one-amended ) >/dev/null 2>&1
OUT356B="$(push356 origin main)"; ST356B=$?
check "an amended branch pushed without a lease is still rejected by git" \
    "$([ "$ST356B" -ne 0 ] && echo rejected || echo landed):$(printf '%s' "$OUT356B" | grep -c 'non-fast-forward')" "rejected:1"
check "and the gate ran neither its checks nor the suite for it" \
    "$(printf '%s' "$OUT356B" | grep -c 'SUITE-FROM-gate356')" "0"
check "and it says why it stood down before git's own reason" \
    "$(printf '%s' "$OUT356B" | grep -c 'git has already refused every ref')" "1"
# The remedy git itself prints is left intact, which a refusal from the hook
# would have replaced with a bare "failed to push some refs" (measured).
check "and git's own hint about the rejection still reaches the reader" \
    "$(printf '%s' "$OUT356B" | grep -c 'hint: Updates were rejected')" "1"
OUT356C="$(push356 --force-with-lease=main:"$(git -C "$R356" rev-parse HEAD)" origin main)"; ST356C=$?
check "a stale lease is rejected by git without the suite running" \
    "$([ "$ST356C" -ne 0 ] && echo rejected || echo landed):$(printf '%s' "$OUT356C" | grep -c 'SUITE-FROM-gate356')" "rejected:0"
( cd "$R356" && git fetch -q origin && git reset -q --hard origin/main ) >/dev/null 2>&1
OUT356D="$(push356 origin main)"; ST356D=$?
check "a push with nothing new is allowed without the suite running" \
    "$ST356D:$(printf '%s' "$OUT356D" | grep -c 'SUITE-FROM-gate356')" "0:0"
( cd "$R356" && git commit -q --allow-empty -m two ) >/dev/null 2>&1
OUT356E="$(push356 origin main)"; ST356E=$?
check "a push that can land still runs the whole gate" \
    "$ST356E:$(printf '%s' "$OUT356E" | grep -c 'SUITE-FROM-gate356'):$(printf '%s' "$OUT356E" | grep -c 'already refused')" "0:1:0"

# THE STAND DOWN IS NO BROADER THAN ITS REASON (L324). An empty list means
# nothing can land only when GIT handed it over, and git always names the remote
# and its location as the hook's two arguments. A run with no arguments is a
# person or a test, and an empty stdin there is a push nobody described, which
# still runs everything, as case 135F below also holds.
OUT356F="$( cd "$R356" && : | env -u SKIP_TEST_RUN bash "$R356/scripts/git-hooks/pre-push" 2>&1 )"
check "an empty list with no remote named still runs the gate" \
    "$(printf '%s' "$OUT356F" | grep -c 'SUITE-FROM-gate356'):$(printf '%s' "$OUT356F" | grep -c 'already refused')" "1:0"
# AND A LIST THAT COULD NOT BE READ IS NOT AN EMPTY ONE (L345, L98). stdin is a
# directory here, so the read fails with "Is a directory", and a failed read is no
# answer from git: the gate falls through to running everything rather than
# standing down. NOT a closed stdin: with fd 0 closed the next file bash opens
# lands on it and the read waits on that for ever, measured as a hang (L110).
OUT356G="$( cd "$R356" && env -u SKIP_TEST_RUN bash "$R356/scripts/git-hooks/pre-push" origin "$WORK/gate356-remote.git" < / 2>&1 )"
check "a list that could not be read runs the gate rather than standing down" \
    "$(printf '%s' "$OUT356G" | grep -c 'SUITE-FROM-gate356'):$(printf '%s' "$OUT356G" | grep -c 'already refused')" "1:0"

# ovation#884, ovation#1275. A REAL PUSH OF A BRANCH THAT IS NOT CHECKED OUT IS
# REFUSED BEFORE ANYTHING RUNS, and nothing reaches the remote. git lets a push
# name any branch whatever the folder has checked out, and every check here
# reads the folder, so the gate would judge files the push does not send. What
# git hands the hook for such a push is git's behaviour, so it is measured with
# a real push (L82). Every other case of this rule, and what the gate hands the
# identity guard about a push, is in scripts/test-pushed-commits.sh, which hands
# the gate the lines itself and so needs no push.
R884="$(stage_tree gate884 0)"
git init -q --bare "$WORK/gate884-remote.git" >/dev/null 2>&1
(
    cd "$R884" && git remote add origin "$WORK/gate884-remote.git" \
    && git config --local core.hooksPath scripts/git-hooks \
    && git add -A && git commit -qm one && git branch behind \
    && git commit -q --allow-empty -m two
) >/dev/null 2>&1
OUT884="$( cd "$R884" && env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK \
    -u SKIP_TEST_CHECK git push origin behind 2>&1 )"; ST884=$?
check "a real push of a branch that is not checked out is refused by the gate" \
    "$([ "$ST884" -ne 0 ] && echo refused || echo landed):$(printf '%s' "$OUT884" | grep -c 'sends a commit that is not the one checked out')" "refused:1"
check "and the suite did not run for it, and nothing reached the remote" \
    "$(printf '%s' "$OUT884" | grep -c 'SUITE-FROM-gate884'):$(git -C "$WORK/gate884-remote.git" for-each-ref | grep -c .)" "0:0"

G1="$(stage_tree gate1 0)"; add_check "$G1" "check-identity-leaks.sh" 1
OUT135A="$(hook_from_tree_in "$G1" "$G1")"; ST135A=$?
check "a check that found a fault refuses the push" \
    "$([ "$ST135A" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it says a real identity is in the tree, which is what code 1 means" \
    "$(printf '%s' "$OUT135A" | grep -ci 'identity appears')" "1"

G2="$(stage_tree gate2 0)"; add_check "$G2" "check-identity-leaks.sh" 2
OUT135B="$(hook_from_tree_in "$G2" "$G2")"; ST135B=$?
check "a check nothing on this machine could answer does not refuse the push" \
    "$([ "$ST135B" -ne 0 ] && echo refused || echo allowed)" "allowed"
# The closing line, not just any mention: the notice that matters scrolls past
# several minutes of suite output, and the last line is the one that gets read.
check "and the closing line names the check that went unmeasured" \
    "$(printf '%s' "$OUT135B" | grep -c 'unmeasured on this machine: check-identity-leaks')" "1"
check "and it does NOT accuse the tree of holding a real identity" \
    "$(printf '%s' "$OUT135B" | grep -ci 'identity appears')" "0"

# ovation#181. ONE CHECK DECLARES ITS OWN CANNOT MEASURE CODE, because
# check-plan-claims.sh separates two things the other guards do not: exit 3, a
# sibling repository is not on this machine, and exit 2, the siblings are there
# and nothing could be compared. Those are the gate's "could not be answered
# here" and "a fault on this machine" exactly, and the gate line for it names 3
# as its unmeasured code.
#
# THE CODE IS DECLARED PER CALL SITE RATHER THAN TAUGHT TO EVERY CHECK, and the
# second case below is what holds that: 3 means REFUSE to every other guard this
# gate runs, and a third rule put behind one shared code would quietly widen all
# of them (L448).
G181A="$(stage_tree gate181a 0)"; add_check "$G181A" "check-plan-claims.sh" 3
OUT181A="$(hook_from_tree_in "$G181A" "$G181A")"; ST181A=$?
check "the plan claims check does not refuse a push on a machine with no siblings" \
    "$([ "$ST181A" -ne 0 ] && echo refused || echo allowed)" "allowed"
check "and the closing line names it as unmeasured" \
    "$(printf '%s' "$OUT181A" | grep -c 'unmeasured on this machine: check-plan-claims')" "1"

G181B="$(stage_tree gate181b 0)"; add_check "$G181B" "check-plan-claims.sh" 2
OUT181B="$(hook_from_tree_in "$G181B" "$G181B")"; ST181B=$?
check "and it DOES refuse when the siblings were there and nothing compared" \
    "$([ "$ST181B" -ne 0 ] && echo refused || echo allowed)" "refused"

G181C="$(stage_tree gate181c 0)"; add_check "$G181C" "check-identity-leaks.sh" 3
OUT181C="$(hook_from_tree_in "$G181C" "$G181C")"; ST181C=$?
check "a guard that declared no code of its own still refuses on 3" \
    "$([ "$ST181C" -ne 0 ] && echo refused || echo allowed)" "refused"

G3="$(stage_tree gate3 0)"; add_check "$G3" "check-identity-leaks.sh" 4
OUT135C="$(hook_from_tree_in "$G3" "$G3")"; ST135C=$?
check "a check that should have been able to measure and could not refuses" \
    "$([ "$ST135C" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it says the fault is on this machine, not in the tree" \
    "$(printf '%s' "$OUT135C" | grep -ci 'machine')" "1"

# THE SUITE ITSELF ANSWERS THE SAME WAY, BUT ONLY WHERE THE PUSH CANNOT REACH IT.
#
# run-tests.sh returns 2 when every suite that could run passed and at least one
# could not, which on a tree with no built product is the two bundle suites
# (ovation#139). Whether that refuses is DAN'S RULE applied honestly: refuse only
# when the machine should have been able to measure. This machine could have, it
# simply has not built anything yet, so the question is whether the push contains
# anything those suites judge.
#
# The gate already worked that out for the Xcode phase (ovation#22), so it is the
# same answer read twice rather than a second rule that can disagree with the
# first (L70). Dan chose this on 2026-09-08 over always allowing and over always
# refusing, the first of which leaves app changes unjudged and the second of which
# makes a documentation push wait for two builds.
#
# The unmeasured suites are checked here, not the CANNOT MEASURE of an individual
# guard: those keep the gate_check behaviour above, since a machine with no live
# export cannot get one by building.
G4="$(stage_tree gate4 2)"
B4="$(commit_file "$G4" "docs/one.md")"
D4="$(commit_file "$G4" "docs/two.md")"
OUT135D="$(hook_with_range "$G4" "refs/heads/main $D4 refs/heads/main $B4")"; ST135D=$?
check "an unmeasured suite does not refuse a push it cannot judge" \
    "$([ "$ST135D" -ne 0 ] && echo refused || echo allowed)" "allowed"
check "and the gate does not call that run green" \
    "$(printf '%s' "$OUT135D" | grep -ci 'suite is green')" "0"
check "and it says the suite itself is what went unmeasured" \
    "$(printf '%s' "$OUT135D" | grep -c 'unmeasured on this machine: the test suite')" "1"

# THE OTHER HALF, which is the one Dan's rule is actually about.
S4="$(commit_file "$G4" "Ovation/Domain/Thing.swift")"
OUT135E="$(hook_with_range "$G4" "refs/heads/main $S4 refs/heads/main $D4")"; ST135E=$?
check "an unmeasured suite DOES refuse a push that changes what it judges" \
    "$([ "$ST135E" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it names the remedy, which is a thing this machine can actually do" \
    "$(printf '%s' "$OUT135E" | grep -c 'build-products.sh')" "1"

# AND A RANGE IT CANNOT PLACE REFUSES, because not knowing what is in a push is
# not the same as knowing there is nothing in it (L98).
OUT135F="$( cd "$G4" && env -u SKIP_TEST_RUN bash "$G4/scripts/git-hooks/pre-push" < /dev/null 2>&1 )"; ST135F=$?
check "and a push it cannot read refuses rather than being waved through" \
    "$([ "$ST135F" -ne 0 ] && echo refused || echo allowed)" "refused"

# ovation#922. CLICK TESTS A LOCKED SCREEN LEFT OUT. Dan's decision (2026-12-14):
# everything else ran and gated, and the click tests are listed as not measured;
# a push whose change can reach what they drive waits for an unlocked screen.
G922="$(stage_tree gate922 9)"
B922="$(commit_file "$G922" "docs/one.md")"
P922="$(commit_file "$G922" "OvationTests/PureThing.swift")"
OUT922A="$(hook_with_range "$G922" "refs/heads/main $P922 refs/heads/main $B922")"; ST922A=$?
check "a push the click tests cannot reach is allowed with them unmeasured on a locked screen" \
    "$ST922A:$(printf '%s' "$OUT922A" | grep -c 'unmeasured on this machine: the click tests (the screen was locked)')" "0:1"
check "and the gate does not call that run green" \
    "$(printf '%s' "$OUT922A" | grep -ci 'suite is green')" "0"
V922="$(commit_file "$G922" "Ovation/Views/Row.swift")"
OUT922B="$(hook_with_range "$G922" "refs/heads/main $V922 refs/heads/main $P922")"; ST922B=$?
check "a push that changes what the click tests drive is refused on a locked screen, naming the path" \
    "$([ "$ST922B" -ne 0 ] && echo refused || echo allowed):$(printf '%s' "$OUT922B" | grep -c 'Ovation/Views/Row.swift is in this push, and the click tests may reach it')" "refused:1"

# SEEN TO FAIL (L1). The refusal above is the whole reason the stub staging is
# derived from the hook, so it has to be shown firing rather than assumed.
G5="$(stage_tree gate5 0)"; rm -f "$G5/scripts/check-identity-leaks.sh"
OUT135E="$(hook_from_tree_in "$G5" "$G5")"; ST135E=$?
check "a check the gate names and the tree does not hold refuses the push" \
    "$([ "$ST135E" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it names the check it could not find" \
    "$(printf '%s' "$OUT135E" | grep -c 'check-identity-leaks.sh is named by this gate')" "1"

# ---------------------------------------------------------------------------
# A PUSH THAT CANNOT HAVE CHANGED THE XCODE RUN DOES NOT WAIT FOR IT (ovation#22).
#
# Measured twice on 2026-09-05, four minutes each time: the hook ran the runner,
# which waited on Overture's lock while a real Overture suite ran. Overture runs
# its suite constantly, so that is the normal case, and most pushes in this phase
# change only documentation or shell scripts.
#
# ONLY THE HOOK KNOWS WHAT IS BEING PUSHED, which is why the decision is here and
# the runner only carries it out. It FAILS CLOSED: anything it cannot place, and
# anything outside a short list of paths no xcodebuild run can read, means the
# full thing runs. And it SAYS which of the two it decided, because a push that
# skipped the Swift suites must never read like one that passed them (L98).
R22="$(stage_tree range 0)"
BASE22="$(commit_file "$R22" "docs/one.md")"
DOCS22="$(commit_file "$R22" "docs/two.md")"
OUT22A="$(hook_with_range "$R22" "refs/heads/main $DOCS22 refs/heads/main $BASE22")"; ST22A=$?
check "a push touching only docs skips the xcode phase" \
    "$(printf '%s' "$OUT22A" | grep -c 'SKIP=1')" "1"
check "and it says so rather than skipping quietly" \
    "$(printf '%s' "$OUT22A" | grep -ci 'skipping the xcode')" "1"
check "and the push is still allowed" "$ST22A" "0"

SWIFT22="$(commit_file "$R22" "Ovation/Domain/Thing.swift")"
OUT22B="$(hook_with_range "$R22" "refs/heads/main $SWIFT22 refs/heads/main $DOCS22")"
check "a push touching a Swift file runs the xcode phase" \
    "$(printf '%s' "$OUT22B" | grep -c 'SKIP=$')" "1"
check "and it names the kind of change that made it run the full thing" \
    "$(printf '%s' "$OUT22B" | grep -c 'Thing.swift')" "1"

# A RANGE IT CANNOT PLACE RUNS EVERYTHING. The remote sha of a branch that does
# not exist yet is all zeros, and a stub repository has no remote to work back
# from, so this is the case that must not be guessed at.
OUT22C="$(hook_with_range "$R22" "refs/heads/side $SWIFT22 refs/heads/side $ZEROS")"
check "a range that cannot be placed runs the xcode phase" \
    "$(printf '%s' "$OUT22C" | grep -c 'SKIP=$')" "1"

# NO RANGE AT ALL, which is what happens when the hook is run by hand.
OUT22D="$( cd "$R22" && env -u SKIP_TEST_RUN bash "$R22/scripts/git-hooks/pre-push" < /dev/null 2>&1 )"
check "no range at all runs the xcode phase" \
    "$(printf '%s' "$OUT22D" | grep -c 'SKIP=$')" "1"
check "and it says it could not tell what was being pushed" \
    "$(printf '%s' "$OUT22D" | grep -ci 'could not')" "1"

# ONE RELEVANT PATH AMONG MANY IRRELEVANT ONES IS STILL RELEVANT. A rule applied
# to the first path, or to most of them, is not a rule about the push.
MIXED22="$( cd "$R22" && mkdir -p docs && printf 'y\n' > docs/three.md \
    && printf 'y\n' > Ovation/Domain/Other.swift && git add docs/three.md Ovation/Domain/Other.swift \
    && git commit -qm mixed >/dev/null 2>&1 && git rev-parse HEAD )"
OUT22E="$(hook_with_range "$R22" "refs/heads/main $MIXED22 refs/heads/main $SWIFT22")"
check "one relevant path among irrelevant ones still runs the xcode phase" \
    "$(printf '%s' "$OUT22E" | grep -c 'SKIP=$')" "1"

# THE READ IS GUARDED, asserted on the source because a blocking read cannot be
# staged as a test without a timeout, and a test that waits for a fixed period to
# decide something did NOT happen is a test about this machine's load (L290).
# Every case above supplies its own stdin, so none of them can reach it.
#
# RETARGETED IN ovation#395, NOT DELETED. Stdin is now read ONCE, at the top, so a
# delete only push can stand down before any check runs, and every later loop
# reads that copy. The guard moved with the read: exactly one read of stdin, and
# it sits behind the terminal test (L430). ovation#356 put two comment lines
# between the test and the read, so the read is looked for within the next four
# lines rather than on the next one (L518).
check "the ref loop does not read a terminal it was never given" \
    "$(grep -A4 'if \[ ! -t 0 \]; then' "$REPO_ROOT/$HOOK" | grep -c 'PUSH_LINES="$(cat)"'):$(grep -c '$(cat)' "$REPO_ROOT/$HOOK")" "1:1"

# The workflow files are on the skippable list too: nothing in an Xcode build or
# test reads .github/, and the shell suites, which DO read it now that
# check-ci-workflow.sh exists, run in every case regardless of this decision.
WF22="$( cd "$R22" && mkdir -p .github/workflows && printf 'name: x\n' > .github/workflows/ci.yml \
    && git add .github/workflows/ci.yml && git commit -qm wf >/dev/null 2>&1 && git rev-parse HEAD )"
OUT22F="$(hook_with_range "$R22" "refs/heads/main $WF22 refs/heads/main $MIXED22")"
check "a push touching only the workflow skips the xcode phase" \
    "$(printf '%s' "$OUT22F" | grep -c 'SKIP=1')" "1"

# A SCRIPT THAT BUILDS IS NOT SKIPPABLE (ovation#154). scripts/lib/build-one-
# configuration.sh IS the xcodebuild invocation and scripts/build-products.sh
# orchestrates it, so a change to either is a change to how the app is compiled.
# Since ovation#358 that is derived rather than listed: a script whose code runs
# xcodebuild is part of the phase, so it is staged here with that code in it.
S22="$( cd "$R22" && mkdir -p scripts/lib \
    && printf '#!/bin/bash\nxcodebuild -scheme Ovation build\n' > scripts/lib/build-one-configuration.sh \
    && git add scripts/lib/build-one-configuration.sh \
    && git commit -qm build >/dev/null 2>&1 && git rev-parse HEAD )"
OUT22G="$(hook_with_range "$R22" "refs/heads/main $S22 refs/heads/main $WF22")"
check "a push touching the build command runs the xcode phase" \
    "$(printf '%s' "$OUT22G" | grep -c 'SKIP=$')" "1"
check "and it names the build command as the reason" \
    "$(printf '%s' "$OUT22G" | grep -c 'build-one-configuration.sh')" "1"
check "and it says why that file counts" \
    "$(printf '%s' "$OUT22G" | grep -c 'builds or runs the Xcode phase')" "1"

# A SCRIPT NOTHING IN THE PHASE REACHES IS SKIPPABLE (ovation#358). This case
# asserted the opposite from ovation#154 until the derivation replaced the blanket
# rule, and it is inverted rather than deleted because the reversal is the
# decision: seven changes on 2026-09-15 touched only scripts and design files and
# each paid the whole phase for it (L252, L430).
S22B="$( cd "$R22" && printf 'x\n' > scripts/check-something.sh \
    && git add scripts/check-something.sh \
    && git commit -qm runner >/dev/null 2>&1 && git rev-parse HEAD )"
OUT22H="$(hook_with_range "$R22" "refs/heads/main $S22B refs/heads/main $S22")"
check "a push touching a script the xcode phase never reaches skips it" \
    "$(printf '%s' "$OUT22H" | grep -c 'SKIP=1')" "1"

# A DOCS FILE A SWIFT TEST OPENS IS NOT SKIPPABLE (ovation#358). The tests read
# files under docs/design/ through #filePath, and docs/ was skippable wholesale
# since ovation#22, so a push changing only an expected output skipped the test
# that compares against it (L88).
SW22="$( cd "$R22" && mkdir -p OvationTests \
    && printf 'let url = root.appending(path: "docs/design/expected.json")\n' > OvationTests/Reads.swift \
    && git add OvationTests/Reads.swift && git commit -qm reader >/dev/null 2>&1 && git rev-parse HEAD )"
DR22="$(commit_file "$R22" "docs/design/expected.json")"
OUT22J="$(hook_with_range "$R22" "refs/heads/main $DR22 refs/heads/main $SW22")"
check "a push touching a docs file a Swift test opens runs the xcode phase" \
    "$(printf '%s' "$OUT22J" | grep -c 'SKIP=$')" "1"
check "and it says a Swift file names it" \
    "$(printf '%s' "$OUT22J" | grep -c 'a Swift file names docs/design/expected.json')" "1"

# DOCS AND WORKFLOWS STAY SKIPPABLE. The point of ovation#154 is that one entry
# on that list was untrue, not that the list is a bad idea, and a change that
# quietly took the whole optimisation away would pass every case above.
D22="$( cd "$R22" && printf 'z\n' > docs/four.md && git add docs/four.md \
    && git commit -qm docs >/dev/null 2>&1 && git rev-parse HEAD )"
OUT22I="$(hook_with_range "$R22" "refs/heads/main $D22 refs/heads/main $DR22")"
check "a docs only push still skips the xcode phase" \
    "$(printf '%s' "$OUT22I" | grep -c 'SKIP=1')" "1"

# ---------------------------------------------------------------------------
# A PUSH THAT WILL NEED BUILT PRODUCTS IS TOLD SO BEFORE ANYTHING RUNS
# (ovation#273).
#
# The refusal for missing products came at the END: after every shell suite,
# after the wait for the sibling locks, after the pure and hosted suites. Measured
# 2026-09-13: two branches in fresh worktrees each waited minutes, once behind a
# sibling's build, to be told to run build-products.sh, and each doomed push was
# stopped by hand. The suite stub here prints SUITE-FROM-<tree>, so "refused up
# front" is asserted as the suite never having started, not only as a refusal.
P273="$(stage_tree gate273 0)"
B273="$(commit_file "$P273" "docs/one.md")"
S273="$(commit_file "$P273" "Ovation/Domain/Thing.swift")"
rm -rf "$P273/products/Release"
OUT273A="$(hook_with_range "$P273" "refs/heads/main $S273 refs/heads/main $B273")"; ST273A=$?
check "a push the Xcode phase judges is refused when Release was never built" \
    "$([ "$ST273A" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it is refused before the suite starts, not after it" \
    "$(printf '%s' "$OUT273A" | grep -c 'SUITE-FROM-')" "0"
check "and it names the configuration that is missing" \
    "$(printf '%s' "$OUT273A" | grep -c 'no Release product')" "1"
check "and it gives the command that builds both" \
    "$(printf '%s' "$OUT273A" | grep -c 'bash scripts/build-products.sh')" "1"

# ovation#381. THE GATE BUILDS THEM ITSELF, when building is the whole remedy. The
# round trip was one refusal per fresh worktree for a 30 second build, and both
# reasons it was handed back have since been answered: a build needs no sibling
# lock (ovation#302) and the keychain no longer prompts (ovation#24). It still
# refuses when the build fails, or runs past its deadline, and never starts the
# suite on a tree whose products are missing.
P381="$(stage_tree gate381 0)"
B381="$(commit_file "$P381" "docs/one.md")"
S381="$(commit_file "$P381" "Ovation/Domain/Thing.swift")"
rm -rf "$P381/products/Release"
printf '#!/bin/bash\necho "BUILD-RAN"\nmkdir -p "%s/products/Release/Ovation.app/Contents/MacOS"\n: > "%s/products/Release/Ovation.app/Contents/MacOS/Ovation"\n' \
    "$P381" "$P381" > "$P381/scripts/build-products.sh"
OUT381A="$(hook_with_range "$P381" "refs/heads/main $S381 refs/heads/main $B381")"; ST381A=$?
check "with a product missing the gate builds it itself" \
    "$([ -f "$P381/products/Release/Ovation.app/Contents/MacOS/Ovation" ] && echo built || echo "not built"):$(grep -c 'built them' <<< "$OUT381A")" "built:1"
check "and says it is doing so" "$(grep -c 'builds them now' <<< "$OUT381A")" "1"
check "and then runs the suite and allows the push" "$ST381A:$(grep -c 'SUITE-FROM-gate381' <<< "$OUT381A")" "0:1"
rm -rf "$P381/products/Release"
printf '#!/bin/bash\necho "BUILD-FAILED-HERE"\nexit 65\n' > "$P381/scripts/build-products.sh"
OUT381B="$(hook_with_range "$P381" "refs/heads/main $S381 refs/heads/main $B381")"; ST381B=$?
check "a build that fails refuses the push before the suite" \
    "$([ "$ST381B" -ne 0 ] && echo refused || echo allowed):$(grep -c 'SUITE-FROM-' <<< "$OUT381B")" "refused:0"
check "and shows what the build said" "$(grep -c 'BUILD-FAILED-HERE' <<< "$OUT381B")" "1"
printf '#!/bin/bash\nsleep 30\n' > "$P381/scripts/build-products.sh"
OUT381C="$(OVATION_GATE_BUILD_DEADLINE=1 OVATION_GATE_BUILD_POLL=0.1 hook_with_range "$P381" "refs/heads/main $S381 refs/heads/main $B381")"; ST381C=$?
check "a build that runs past its deadline refuses rather than holding the push" \
    "$([ "$ST381C" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and says it stopped waiting" "$(grep -c 'did not finish within 1s' <<< "$OUT381C")" "1"

# THE SECOND HALF OF THE SAME PREDICATE: a bundle with no executable inside is
# not built either, which is what the bundle suites say and so what this says.
P273B="$(stage_tree gate273b 0)"
B273B="$(commit_file "$P273B" "docs/one.md")"
S273B="$(commit_file "$P273B" "Ovation/Domain/Thing.swift")"
rm -f "$P273B/products/Debug/Ovation.app/Contents/MacOS/Ovation"
OUT273B="$(hook_with_range "$P273B" "refs/heads/main $S273B refs/heads/main $B273B")"; ST273B=$?
check "a Debug bundle with no executable inside is refused up front too" \
    "$([ "$ST273B" -ne 0 ] && echo refused || echo allowed):$(printf '%s' "$OUT273B" | grep -c 'SUITE-FROM-')" "refused:0"
check "and it says the bundle has no executable, not that it is absent" \
    "$(printf '%s' "$OUT273B" | grep -c 'Debug bundle has no executable')" "1"

# A PUSH THE XCODE PHASE DOES NOT JUDGE IS NOT HELD TO IT, products or not: the
# late rule allows it, and an early refusal stricter than the late one would be
# two rules about one question (L70, L667).
D273="$(commit_file "$P273" "docs/two.md")"
OUT273C="$(hook_with_range "$P273" "refs/heads/main $D273 refs/heads/main $S273")"; ST273C=$?
check "a docs only push with no products still runs the suite and is allowed" \
    "$ST273C:$(printf '%s' "$OUT273C" | grep -c 'SUITE-FROM-gate273')" "0:1"

# AND A TREE WITHOUT THE LIB IS REFUSED, NOT WAVED ON. It is the pushed tree's own
# definition of built; a gate that skipped it would drop the check while still
# reporting green, which is the rule gate_check already holds for its scripts.
P273D="$(stage_tree gate273d 0)"; rm -f "$P273D/scripts/lib/built-product.sh"
OUT273D="$(hook_from_tree_in "$P273D" "$P273D")"; ST273D=$?
check "a tree with no built product lib is refused" \
    "$([ "$ST273D" -ne 0 ] && echo refused || echo allowed)" "refused"
check "and it names the lib it could not find" \
    "$(printf '%s' "$OUT273D" | grep -c 'lib/built-product.sh')" "1"

# THE SAME FOR THE DERIVATION OF WHAT THE XCODE PHASE READS (ovation#358). It
# comes from the pushed tree like the hook does (ovation#138), so its absence is
# an inconsistent tree, and deciding without it would be a skip nobody decided.
P358="$(stage_tree gate358 0)"
B358="$(commit_file "$P358" "docs/one.md")"
D358="$(commit_file "$P358" "docs/two.md")"
rm -f "$P358/scripts/lib/xcode-phase-inputs.sh"
OUT358A="$(hook_with_range "$P358" "refs/heads/main $D358 refs/heads/main $B358")"; ST358A=$?
check "a tree with no xcode phase inputs lib is refused before the suite" \
    "$([ "$ST358A" -ne 0 ] && echo refused || echo allowed):$(printf '%s' "$OUT358A" | grep -c 'SUITE-FROM-')" "refused:0"
check "and it names that lib" \
    "$(printf '%s' "$OUT358A" | grep -c 'lib/xcode-phase-inputs.sh')" "1"

# AND A TREE WHOSE INPUTS CANNOT BE WORKED OUT RUNS EVERYTHING. With no runner in
# the tree there is nothing to derive from, and not knowing what the phase reads
# is not knowing it reads nothing (L98). The suite command is injected, since the
# runner it would have run is the thing removed.
P358B="$(stage_tree gate358b 0)"
B358B="$(commit_file "$P358B" "docs/one.md")"
D358B="$(commit_file "$P358B" "docs/two.md")"
rm -f "$P358B/scripts/run-tests.sh"
OUT358B="$( cd "$P358B" && printf '%s\n' "refs/heads/main $D358B refs/heads/main $B358B" \
    | env -u SKIP_TEST_RUN -u FORCE_TEST_RUN -u SKIP_STYLE_CHECK -u SKIP_TEST_CHECK \
      OVATION_HOOK_TEST_COMMAND='echo "SKIP=${OVATION_SKIP_XCODE_PHASE:-}"' \
      bash "$P358B/scripts/git-hooks/pre-push" origin "$P358B" 2>&1 )"
check "a tree whose xcode phase inputs cannot be worked out does not skip" \
    "$(printf '%s' "$OUT358B" | grep -c 'skipping the Xcode phase')" "0"
check "and it says why the full suite runs" \
    "$(printf '%s' "$OUT358B" | grep -c 'could not work out what the Xcode phase reads')" "1"

# ---------------------------------------------------------------------------
# A TREE WITH NO PROJECT TO ASK IS TOLD THAT, NOT SENT TO "/Ovation.app"
# (ovation#309).
#
# The location comes from asking the project, and in a tree where no project was
# ever generated the answer is nothing. The refusal then said there was no Debug
# product at "/Ovation.app", a place it never looked, and hid the cause (L11).
# The location query is replaced here by one that answers nothing, the way the
# real one does, and the staged tree has no Ovation.xcodeproj.
# ---------------------------------------------------------------------------
stage_unanswered_tree() {
    local r
    r="$(stage_tree "$1" 0)"
    printf '\nbuilt_product_path() { :; }\n' >> "$r/scripts/lib/built-product.sh"
    printf '%s' "$r"
}
P309="$(stage_unanswered_tree gate309)"
B309="$(commit_file "$P309" "docs/one.md")"
S309="$(commit_file "$P309" "Ovation/Domain/Thing.swift")"
OUT309A="$(hook_with_range "$P309" "refs/heads/main $S309 refs/heads/main $B309")"; ST309A=$?
check "a tree with no generated project is refused up front" \
    "$([ "$ST309A" -ne 0 ] && echo refused || echo allowed):$(printf '%s' "$OUT309A" | grep -c 'SUITE-FROM-')" "refused:0"
check "and it says there is no Xcode project to ask" \
    "$(printf '%s' "$OUT309A" | grep -c 'no Xcode project')" "2"
check "and it names no location it never looked at" \
    "$(printf '%s' "$OUT309A" | grep -c ' /Ovation.app')" "0"

# A PROJECT THAT IS THERE AND ANSWERS NOTHING is a different fault with a
# different remedy: the project is broken or stale, and building will not fix it.
P309B="$(stage_unanswered_tree gate309b)"
mkdir -p "$P309B/Ovation.xcodeproj"
B309B="$(commit_file "$P309B" "docs/one.md")"
S309B="$(commit_file "$P309B" "Ovation/Domain/Thing.swift")"
OUT309B="$(hook_with_range "$P309B" "refs/heads/main $S309B refs/heads/main $B309B")"; ST309B=$?
check "a project that does not say where its products are is named as that" \
    "$([ "$ST309B" -ne 0 ] && echo refused || echo allowed):$(printf '%s' "$OUT309B" | grep -c 'did not say where')" "refused:2"
check "and it gives the command that regenerates the project" \
    "$(printf '%s' "$OUT309B" | grep -c 'bash scripts/regenerate-xcode-project.sh')" "1"

# ---------------------------------------------------------------------------
# A RULE ONLY MAIN HOLDS IS REFUSED AT PUSH (ovation#1068).
#
# The real gate and the real merged run over a staged tree: main makes the
# forbidden constructs check refuse a file the branch adds, so every check passes
# on the branch, and the push is refused naming the check once the branch is
# merged with origin/main. The real list of which checks run there is copied in,
# so this is the classification the gate ships with.
# ---------------------------------------------------------------------------
P1068="$(stage_tree gate1068 0)"
cp "$REPO_ROOT/scripts/check-merged-with-main.sh" "$P1068/scripts/check-merged-with-main.sh"
cp "$REPO_ROOT/scripts/merged-tree-checks.tsv" "$P1068/scripts/merged-tree-checks.tsv"
cp "$REPO_ROOT/scripts/lib/repo-git.sh" "$P1068/scripts/lib/repo-git.sh"
(
    git init -q --bare -b main "$P1068.git" && cd "$P1068" && git remote add origin "$P1068.git" && git config commit.gpgsign false && git add scripts && git commit -qm base \
        && git branch feature \
        && printf '#!/bin/bash\ncd "$(dirname "$0")/.." || exit 4\n[ -e app/x.txt ] && { echo "RULE FROM MAIN: app/x.txt"; exit 1; }\nexit 0\n' \
            > scripts/check-forbidden-constructs.sh \
        && git add scripts && git commit -qm "a rule only main holds (#1065)" \
        && git -C "$P1068.git" fetch -q "$P1068" main:main && git checkout -q feature \
        && mkdir -p app && printf 'x\n' > app/x.txt && git add app && git commit -qm "the branch's file"
) >/dev/null 2>&1
OUT1068="$(hook_from_tree_in "$P1068" "$P1068")"; ST1068=$?
check "a branch that breaks a rule only main holds is refused at push, the check named" \
    "$([ "$ST1068" -ne 0 ] && echo refused || echo allowed):$(printf '%s' "$OUT1068" | grep -c '^FAILS ON THE MERGED TREE: check-forbidden-constructs.sh')" "refused:1"
check "and the main commit that brought the rule is named" \
    "$(printf '%s' "$OUT1068" | grep -c '(#1065)$')" "1"
check "and the gate refuses in its own words before the suite is paid for" \
    "$(printf '%s' "$OUT1068" | grep -c 'the branch merged with origin/main fails a check above'):$(printf '%s' "$OUT1068" | grep -c 'SUITE-FROM-')" "1:0"

harness_end
