#!/bin/bash
# Refuse a machine whose git runs another checkout's copy of this repository's hooks.
#
# ovation#430. `core.hooksPath` held an ABSOLUTE path into the primary checkout
# (measured 2026-09-19), so every worktree ran the primary checkout's pre-push
# against its own tree, and a push based on origin/main was refused over a script
# that existed only on the branch the primary checkout was standing on. The gate
# was reading one branch's hook and another branch's tree.
#
# `scripts/install-git-hooks.sh` already rewrites that form to the relative one
# (ovation#138). Configuration installed into git is a COPY, though, so changing
# the installer changed nothing on a machine that had run the older one, and
# nothing asked (L423). This asks, and names its own repair as the remedy.
#
# WHAT IT REFUSES, stated so it can be argued with: an absolute hooks path into
# ANY checkout of this repository, the primary or a worktree, judged by the git
# directory that checkout shares rather than by comparing it with this one's own
# folder. From a worktree the stale path names the primary's hooks, which is a
# different folder from the worktree's, so a folder comparison passes on exactly
# the case this exists for (L70).
#
# WHAT IT LEAVES ALONE: an unset path, which is every fresh clone and every CI
# runner, and a path pointing at another tool's hooks, which the installer itself
# refuses to take over. Neither is this check's to refuse (L324).
#
# REPAIR, ASKED FOR BY NAME. Claude Code writes the absolute form whenever it
# makes an agent worktree (claude-config#5608), so a refusal whose remedy is a
# command would stop every push after each one, and from a worktree the
# installer cannot set it back: it compares the path with the worktree's own
# folder, which an absolute path into the primary checkout never is. With --repair, the form refused below is set back to
# scripts/git-hooks, said in one line, and passed. The push gate and the test
# runner ask for it. Without the flag this stays an inspection that writes
# nothing, because a command named like a check gets run to look around (L206).
#
# THE REPAIR IS READ BACK, never assumed from the write (L581). What git will use
# is asked again afterwards, so a write that failed, or a setting from the command
# line or the environment that outranks this repository's file, is still a
# refusal. Two runs repairing at once is no fault: the second write can lose the
# race for git's lock, and what it reads back is the first one's repair.
#
# THE REPAIR NARROWS NOTHING. It takes exactly what the plain check refuses, an
# absolute path into a checkout of this repository ending in scripts/git-hooks,
# and leaves every path the check leaves alone exactly as it was.
#
# Exit codes: 0 nothing to refuse (or repaired), 1 refused.
set -uo pipefail

REPAIR=""
case "${1:-}" in
    "") ;;
    --repair) REPAIR=1 ;;
    *)
        echo "REFUSED: check-hooks-path.sh takes no argument but --repair, and was given '$1'." >&2
        exit 1
        ;;
esac

CURRENT="$(git config --get core.hooksPath 2>/dev/null)"
WANT="scripts/git-hooks"

if [ -z "$CURRENT" ]; then
    echo "OK: the hooks are not installed here (core.hooksPath is unset), so there is nothing to judge."
    exit 0
fi
if [ "$CURRENT" = "$WANT" ]; then
    echo "OK: core.hooksPath is $WANT, so each checkout runs its own hooks."
    exit 0
fi
case "$CURRENT" in
    /*) ;;
    *)
        echo "OK: core.hooksPath is '$CURRENT', a relative path this check does not own."
        exit 0
        ;;
esac

# Which repository does that folder belong to? Asked of git, from the folder two
# levels up (the checkout the hooks folder sits in), and compared by the git
# directory every checkout of one repository shares.
OURS="$(cd "$(git rev-parse --git-common-dir)" 2>/dev/null && pwd -P)"
THEIRS="$(cd "$CURRENT/../.." 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)"
TAIL="${CURRENT%/}"; TAIL="${TAIL##*/scripts/}"

if [ -n "$THEIRS" ] && [ "$THEIRS" = "$OURS" ] && [ "$TAIL" = "git-hooks" ]; then
    if [ -n "$REPAIR" ]; then
        git config --local core.hooksPath "$WANT" >/dev/null 2>&1
        if [ "$(git config --get core.hooksPath 2>/dev/null)" = "$WANT" ]; then
            echo "REPAIRED: core.hooksPath was an absolute path to this repository's own hooks, and is $WANT again, so each checkout runs its own."
            exit 0
        fi
        STILL="$(git config --show-scope --get core.hooksPath 2>/dev/null)"
        echo "REFUSED: core.hooksPath is an absolute path into a checkout of this repository,"
        echo "    and this check could not set it back to $WANT. git still reads:"
        echo "    $STILL"
        # Each scope has its own remedy, measured with git config --show-scope: a
        # setting from GIT_CONFIG_COUNT or -c reads as "command", and writing the
        # repository's file again would change nothing while it is there.
        case "$STILL" in
            command*)
                echo "    A setting given in the environment (GIT_CONFIG_COUNT and its keys) or on"
                echo "    the command line (-c) outranks the repository's own. Remove it there."
                ;;
            worktree*)
                echo "    This worktree's own config sets it, which outranks the repository's."
                echo "    Remove it there: git config --worktree --unset core.hooksPath"
                ;;
            *)
                echo "    The repository's config file could not be written."
                echo "    Set it by hand from the main checkout: git config core.hooksPath $WANT"
                ;;
        esac
        exit 1
    fi
    echo "REFUSED: core.hooksPath is an absolute path into a checkout of this repository:"
    echo "    $CURRENT"
    echo "    So a push from any other checkout, a worktree included, runs THAT checkout's"
    echo "    copy of the hooks against its own tree, and the gate judges one branch by"
    echo "    another branch's rules."
    echo "    The push gate and scripts/run-tests.sh try to set this form back before"
    echo "    they run; where one of them printed this, that attempt did not land, and it"
    echo "    said why just above. To try it now: bash scripts/check-hooks-path.sh --repair"
    exit 1
fi

echo "OK: core.hooksPath points at '$CURRENT', which is not this repository's hooks, so it is left alone."
exit 0
