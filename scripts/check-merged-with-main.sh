#!/bin/bash
# Run the push gate's file checks on the branch as it would be once merged with
# origin/main, and name the check and the main commit the branch breaks.
#
# ovation#1068. The gate judges the branch as it stands, and CI judges it merged
# with main, so a rule main gained after the branch was cut passed here and
# failed only in CI: on 2026-12-18 ovation#1065 failed the Linux shell suites
# because ovation#1050 had added a rule its two new suites predated. Dan chose,
# 2026-12-20, to run every gate check that reads only committed files on the
# merged tree (the bigger version), and none of the shell suites (the issue's
# "scan only", which still holds).
#
# WHICH CHECKS: scripts/merged-tree-checks.tsv, and nowhere else. It is read
# FROM THE MERGED TREE, together with the merged tree's own gate, so a check
# main added, with main's line for it, runs here on the first push after it
# lands. A gate_check the list does not classify, or classifies twice, or a
# line with no reason, is refused by name, here on the merged tree and in
# `--classify-only` on this tree, which test-check-merged-with-main.sh holds the
# real files to. Each check that runs is the MERGED TREE'S copy, so a rule main
# added inside an existing check is the rule that judges.
#
# HOW THE MERGE IS MADE, without touching the working tree: `git merge-tree
# --write-tree` of HEAD and origin/main, made a commit with commit-tree and
# checked out as a detached worktree of this clone in a scratch folder (no
# checkout hook runs: it is added with --no-checkout and written by read-tree).
# A WORKTREE, NOT A COPY, measured: the first version wrote the tree into a
# repository of its own, and check-plan-claims.sh refused there, because the
# sibling install check it runs finds Overture beside this clone's PRIMARY
# checkout, which it asks git for, and a separate repository has none. As a
# worktree, every question a check asks git about where it lives is answered as
# it is for the branch, and git ls-files works for check-prd-citations.sh.
# merge-tree and commit-tree write objects into this clone's store, which git
# collects as unreferenced. The worktree is removed from git's list and the
# folder deleted on every exit; a run killed outright leaves an entry that
# `git worktree prune` clears.
#
# MAIN IS FETCHED FIRST (`git fetch origin main`), so the merge is with main as
# it is now. Merged with this clone's last fetched origin/main, a rule main
# gained since that fetch was missed, which is the case this exists for. A
# fetch that fails is refused (4) in its own words, never judged on the last
# fetched main: the push needs the network anyway. It moves origin/main for
# every worktree of this clone, which is the ref moving forward to where it
# already is on GitHub. With OVATION_MERGE_WITH set, that ref is used as it
# stands and nothing is fetched.
#
# THE OUTCOMES, in the gate's own codes (scripts/git-hooks/pre-push):
#   0  every merged check passed; or origin/main is already in the branch, so the
#      merged tree is the branch's own, which the gate's checks have just read
#      (SKIPPED, said in so many words).
#   1  a check fails on the merged tree, named with its output and the main
#      commits that touched it, a file its source names (where its rules' data
#      lives) or a file its output names (where it failed). That narrowing is by
#      name, so approximate: when no commit matches, every main commit since the
#      merge base is listed, and it says so. Or the merge conflicts (CONFLICTS,
#      with the paths and the main commits that touched them), which is never a
#      pass; or the merged tree's gate and list disagree.
#   2  a shallow clone with no origin/main. That is CI's pull request checkout,
#      which is the merged tree already, and nothing here could answer.
#   4  this machine should have been able to answer and could not: the fetch of
#      main failed, the ref to merge with is missing, no common history,
#      merge-tree or writing the scratch tree failed.
#
# A CHECK UNMEASURED ON THE MERGED TREE (its declared code, 2 unless the gate
# line names another) is allowed and named only when the branch run could not
# measure it either, which the gate passes in OVATION_GATE_UNMEASURED. Measured
# on the branch and not on the merged tree means the merged run broke something,
# and a gap it made must not read as a check that went unrun for a known reason.
#
# THE CHECKS RUN AT ONCE. The identity guard alone takes about 70 s on either
# tree (measured 2026-12-20, its own derivation, not the walk), and the rest
# about 20 s in a row, so they are started together and reported in gate order.
#
# EACH CHECK RUNS WITH NO INHERITED GIT_DIR and no OVATION_ seam but the two
# that say where this Mac's sibling checkouts live. git exports GIT_DIR to its
# hooks, and an inherited one beats the scratch worktree's own .git, and a seam
# set for the branch run would point a check back at the branch.
#
# Seams: OVATION_REPO_ROOT, the clone to judge; OVATION_MERGE_WITH, the ref to
# merge with, origin/main unless set.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "${HERE}/lib/require.sh" 2>/dev/null || { echo "REFUSED: scripts/lib/require.sh is missing, so nothing was checked."; exit 2; }
require_lib "${HERE}/lib/repo-git.sh"
. "${HERE}/lib/repo-git.sh"

REPO_ROOT="${OVATION_REPO_ROOT:-$(dirname "${HERE}")}"
MAIN_REF="${OVATION_MERGE_WITH:-origin/main}"
BRANCH_UNMEASURED=" ${OVATION_GATE_UNMEASURED:-} "
LIST="scripts/merged-tree-checks.tsv"
GATE="scripts/git-hooks/pre-push"
GATE_RE='^gate_check +check-[a-z-]+\.(sh|py)'

# Every way <root>'s gate and list disagree, one line each; returns 1 on any.
#
# Callers capture this with $(...), so it reads through no process substitution
# and leaves no child running: on macOS's bash 3.2 such a child's exit can cut
# the captured output short, and a refusal would then list nothing. Every
# pipeline here is itself captured, which waits for it.
classify_problems() {
    local root="$1" gated listed entries shape twice unmatched problems
    if [ ! -f "${root}/${GATE}" ]; then echo "there is no ${GATE} to read"; return 1; fi
    if [ ! -f "${root}/${LIST}" ]; then echo "there is no ${LIST} to read"; return 1; fi
    gated="$(grep -oE "${GATE_RE}" "${root}/${GATE}" | awk '{print $2}' | sort)"
    if [ -z "${gated}" ]; then echo "no gate_check line was read from ${GATE}"; return 1; fi
    entries="$(grep -v '^#' "${root}/${LIST}" | grep -v '^[[:space:]]*$')"
    listed="$(printf '%s\n' "${entries}" | cut -f1 | sort)"
    shape="$(printf '%s\n' "${entries}" | awk -F'\t' '
        NF != 3 { print "a line of the list is not three tab separated columns: " $1; next }
        $2 != "merged" && $2 != "excluded" { print $1 " has the role \"" $2 "\", which is neither merged nor excluded"; next }
        $3 ~ /^[[:space:]]*$/ { print $1 " is listed with no reason" }')"
    twice="$(printf '%s\n' "${listed}" | uniq -d | grep -v '^$' | sed 's/^/listed more than once: /')"
    unmatched="$( { printf '%s\n' "${gated}" | sed 's/^/G /'; printf '%s\n' "${listed}" | sed 's/^/L /'; } \
        | awk -v gate="${GATE}" '
            $1 == "G" && $2 != "" { g[$2] = 1 }
            $1 == "L" && $2 != "" { l[$2] = 1 }
            END {
                for (n in g) if (!(n in l)) print "not classified as merged or excluded: " n
                for (n in l) if (!(n in g)) print "names no gate check in " gate ": " n
            }' | sort)"
    problems="$(printf '%s\n%s\n%s\n' "${shape}" "${twice}" "${unmatched}" | grep -v '^$')"
    if [ -n "${problems}" ]; then
        printf '%s\n' "${problems}"
        return 1
    fi
    return 0
}

if [ "${1:-}" = "--classify-only" ]; then
    if ! problems="$(classify_problems "${REPO_ROOT}")"; then
        echo "UNCLASSIFIED: ${GATE} and ${LIST} disagree:"
        printf '%s\n' "${problems}" | sed 's/^/    /'
        echo "    Give every gate_check one line in ${LIST}: merged when it reads only"
        echo "    committed files, excluded when it does not, and the reason either way."
        exit 1
    fi
    echo "OK: $(grep -cE "${GATE_RE}" "${REPO_ROOT}/${GATE}") gate check(s) classified, each once and with a reason, in ${LIST}."
    exit 0
fi

git_here() { clean_git -C "${REPO_ROOT}" "$@"; }

if [ -z "${OVATION_MERGE_WITH:-}" ]; then
    if [ "$(git_here rev-parse --is-shallow-repository 2>/dev/null)" = "true" ] \
       && ! git_here rev-parse --verify --quiet "${MAIN_REF}^{commit}" >/dev/null; then
        echo "CANNOT MEASURE: this is a shallow clone with no ${MAIN_REF}, which is how CI checks"
        echo "    out a pull request, already merged with main. There is no main here to merge with."
        exit 2
    fi
    # No prompt can be answered inside a push, so git is told not to ask.
    if ! FETCH_SAID="$(GIT_TERMINAL_PROMPT=0 git_here fetch --quiet --no-tags --no-write-fetch-head origin main 2>&1 < /dev/null)"; then
        echo "REFUSED: main could not be fetched from origin, so the branch was not merged with"
        echo "    main as it is now, and nothing was checked on a merged tree. git said:"
        printf '%s\n' "${FETCH_SAID}" | sed 's/^/    /'
        echo "    Push again once git fetch origin main works from this checkout."
        exit 4
    fi
fi

if ! MAIN_SHA="$(git_here rev-parse --verify --quiet "${MAIN_REF}^{commit}")"; then
    if [ "$(git_here rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
        echo "CANNOT MEASURE: this is a shallow clone with no ${MAIN_REF}, which is how CI checks"
        echo "    out a pull request, already merged with main. There is no main here to merge with."
        exit 2
    fi
    echo "REFUSED: there is no ${MAIN_REF} in this clone, so the branch could not be merged with it"
    echo "    and nothing was checked on the merged tree. Fetch it: git fetch origin main"
    exit 4
fi
if ! HEAD_SHA="$(git_here rev-parse --verify --quiet 'HEAD^{commit}')"; then
    echo "REFUSED: HEAD names no commit here, so there is no branch to merge with ${MAIN_REF}."
    exit 4
fi
MAIN_SHORT="$(git_here rev-parse --short "${MAIN_SHA}")"

if git_here merge-base --is-ancestor "${MAIN_SHA}" "${HEAD_SHA}"; then
    echo "SKIPPED: ${MAIN_REF} ${MAIN_SHORT} is already in this branch, so the merged tree is the"
    echo "    branch's own, which the gate's checks have just read."
    exit 0
fi
if ! BASE="$(git_here merge-base "${HEAD_SHA}" "${MAIN_SHA}")"; then
    echo "REFUSED: this branch and ${MAIN_REF} ${MAIN_SHORT} share no history, so there is no merge to check."
    exit 4
fi

# The main commits since the merge base that touched <paths>, one a line, each
# with its pull request number where its subject ends in one. Subjects are not
# printed whole: they are free text, and this output reaches transcripts.
main_commits() {
    git_here log --format='%h %ad%x09%s' --date=short "${BASE}..${MAIN_SHA}" -- "$@" \
        | sed -E 's/	.*\(#([0-9]+)\)[[:space:]]*$/ (#\1)/; s/	.*$//'
}

MERGED="$(git_here merge-tree --write-tree --name-only --no-messages "${HEAD_SHA}" "${MAIN_SHA}")"
MERGE_STATUS=$?
case "${MERGE_STATUS}" in
    0) ;;
    1)
        CONFLICTED="$(printf '%s\n' "${MERGED}" | sed -n '2,$p' | grep -v '^$' | sort -u)"
        echo "CONFLICTS: the branch does not merge cleanly with ${MAIN_REF} ${MAIN_SHORT}, so no check"
        echo "could run on a merged tree. The conflicting paths:"
        printf '%s\n' "${CONFLICTED}" | sed 's/^/    /'
        echo "The commits on ${MAIN_REF} since the merge base that touched them:"
        # shellcheck disable=SC2046
        main_commits $(printf '%s\n' "${CONFLICTED}") | sed 's/^/    /'
        echo "Merge ${MAIN_REF} into the branch, settle the conflicts, then push again."
        exit 1
        ;;
    *)
        echo "REFUSED: git merge-tree failed (exit ${MERGE_STATUS}), so there is no merged tree to check:"
        printf '%s\n' "${MERGED}" | sed 's/^/    /'
        exit 4
        ;;
esac
TREE="$(printf '%s\n' "${MERGED}" | sed -n '1p')"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/ovation-merged.XXXXXX")" || SCRATCH=""
if [ -z "${SCRATCH}" ] || [ ! -d "${SCRATCH}" ]; then
    echo "REFUSED: no scratch folder could be made to write the merged tree into."
    exit 4
fi
WORKTREE="${SCRATCH}/$(basename "${SCRATCH}")"
RESULTS="${SCRATCH}/results"
ADDED=""
cleanup() {
    if [ -n "${ADDED}" ] && ! clean_git -C "${REPO_ROOT}" worktree remove --force "${WORKTREE}" >/dev/null 2>&1; then
        echo "NOTE: the scratch worktree ${WORKTREE} could not be removed from git's list;"
        echo "    git worktree prune clears it once the folder is gone."
    fi
    [ -n "${SCRATCH}" ] && [ -d "${SCRATCH}" ] && rm -rf "${SCRATCH}"
}
trap cleanup EXIT
mkdir -p "${RESULTS}"

# The merge as a commit, so the tree can be checked out as a worktree. Its
# identity is the gate's and it is never signed: nothing names it, and git
# collects it with the rest of what merge-tree wrote.
if ! COMMIT="$(git_here -c user.name="Ovation push gate" -c user.email="push-gate@localhost" \
        commit-tree --no-gpg-sign -p "${HEAD_SHA}" -p "${MAIN_SHA}" \
        -m "The branch merged with ${MAIN_REF}, for the push gate" "${TREE}")" \
   || ! git_here worktree add --detach --no-checkout -q "${WORKTREE}" "${COMMIT}" >/dev/null 2>&1; then
    echo "REFUSED: the merged tree ${TREE} could not be made into a worktree at ${WORKTREE}."
    exit 4
fi
ADDED=1
if ! clean_git -C "${WORKTREE}" read-tree --reset -u HEAD; then
    echo "REFUSED: the merged tree ${TREE} could not be written into ${WORKTREE}."
    exit 4
fi

if ! problems="$(classify_problems "${WORKTREE}")"; then
    echo "REFUSED: on the branch merged with ${MAIN_REF} ${MAIN_SHORT}, the gate and ${LIST} disagree,"
    echo "so which checks to run there is not settled:"
    printf '%s\n' "${problems}" | sed 's/^/    /'
    exit 1
fi

# The checks to run, in the merged gate's order.
NAMES=()
while IFS= read -r name; do
    if awk -F'\t' -v n="${name}" '$1 == n && $2 == "merged" { found = 1 } END { exit !found }' "${WORKTREE}/${LIST}"; then
        NAMES+=("${name}")
    fi
done < <(grep -oE "${GATE_RE}" "${WORKTREE}/${GATE}" | awk '{print $2}')

# What the checks inherit: no git location and no tree seam. The two seams
# that say where this Mac's siblings are describe the machine, not a tree, so
# they pass through as the branch run had them.
CHILD_ENV=(-u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY
           -u GIT_COMMON_DIR -u GIT_NAMESPACE -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_PREFIX)
while IFS= read -r var; do
    case "${var}" in
        OVATION_SIBLING_ROOT|OVATION_SIBLING_SEARCH_ROOTS) ;;
        OVATION_*) CHILD_ENV+=(-u "${var}") ;;
    esac
done < <(compgen -e)

for name in ${NAMES[@]+"${NAMES[@]}"}; do
    if [ ! -x "${WORKTREE}/scripts/${name}" ]; then
        echo 127 > "${RESULTS}/${name}.status"
        echo "${LIST} marks it merged and the merged tree has no executable scripts/${name}." > "${RESULTS}/${name}.out"
        continue
    fi
    ( cd "${WORKTREE}" && env "${CHILD_ENV[@]}" "./scripts/${name}" > "${RESULTS}/${name}.out" 2>&1 < /dev/null  # never empty: it starts with the git variables it unsets
      echo $? > "${RESULTS}/${name}.status" ) &
done
wait

# The code the merged gate declares as unanswerable for <name>, 2 by default.
unmeasured_code() {
    local pattern code
    pattern="^gate_check +${1//./\\.} +\".*\" +([0-9]+)[[:space:]]*$"
    code="$(grep -E "${pattern}" "${WORKTREE}/${GATE}" | sed -E 's/.*" +([0-9]+)[[:space:]]*$/\1/' | head -1)"
    printf '%s' "${code:-2}"
}

# Paths a file names that are files in the merged tree, read from the top of
# the tree or from scripts/. Run over a failed check's output, which names
# where it failed, and over the check itself, which names the data files its
# rules live in.
named_paths() {
    local token rel
    grep -oE '[A-Za-z0-9_./@+-]+' "$1" | while IFS= read -r token; do
        rel="${token#"${WORKTREE}"/}"
        rel="${rel#./}"
        case "${rel}" in /*|"") continue ;; esac
        if [ -f "${WORKTREE}/${rel}" ]; then
            printf '%s\n' "${rel}"
        elif [ -f "${WORKTREE}/scripts/${rel}" ]; then
            printf 'scripts/%s\n' "${rel}"
        fi
    done | sort -u | head -200
}

PASSED=0
FAILED=0
for name in ${NAMES[@]+"${NAMES[@]}"}; do
    status="$(cat "${RESULTS}/${name}.status" 2>/dev/null)"
    status="${status:-126}"
    if [ "${status}" = "0" ]; then
        PASSED=$((PASSED + 1))
        continue
    fi
    if [ "${status}" = "$(unmeasured_code "${name}")" ]; then
        if [ "${BRANCH_UNMEASURED/ ${name} /}" != "${BRANCH_UNMEASURED}" ]; then
            echo "UNMEASURED ON BOTH TREES: ${name} could not be measured on the branch either, so"
            echo "    what it covers went unchecked on both, as the gate allows."
            continue
        fi
        echo "FAILS ON THE MERGED TREE: ${name} (exit ${status}: not measured on the merged tree, though the branch run measured it)"
    else
        echo "FAILS ON THE MERGED TREE: ${name} (exit ${status})"
    fi
    FAILED=$((FAILED + 1))
    sed -e "s|${WORKTREE}/||g" -e 's/^/    | /' "${RESULTS}/${name}.out"
    # shellcheck disable=SC2046
    BLAMED="$(main_commits "scripts/${name}" $(named_paths "${WORKTREE}/scripts/${name}") \
        $(named_paths "${RESULTS}/${name}.out"))"
    if [ -n "${BLAMED}" ]; then
        echo "    Commits on ${MAIN_REF} since the merge base that touched the check, a file it names in"
        echo "    its source, or a file its output names (a narrowing by name, so approximate):"
        printf '%s\n' "${BLAMED}" | sed 's/^/        /'
    else
        echo "    No commit on ${MAIN_REF} since the merge base touched the check or a file it names, so"
        echo "    the cause is not one this could narrow by name. Every commit on ${MAIN_REF} since then"
        echo "    ($(git_here rev-list --count "${BASE}..${MAIN_SHA}") in all, the newest ten shown):"
        main_commits | head -10 | sed 's/^/        /'
    fi
done

echo "${PASSED} of ${#NAMES[@]} merged check(s) passed on the branch merged with ${MAIN_REF} ${MAIN_SHORT} (merge base $(git_here rev-parse --short "${BASE}")), in ${SECONDS} s."
if [ "${FAILED}" -gt 0 ]; then
    echo "REFUSED: ${FAILED} check(s) fail on the branch merged with ${MAIN_REF}."
    echo "    Merge ${MAIN_REF} into the branch and fix what the check names, then push again."
    exit 1
fi
exit 0
