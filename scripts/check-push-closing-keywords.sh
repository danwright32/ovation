#!/bin/bash
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib/require.sh" 2>/dev/null || { echo "REFUSED: scripts/lib/require.sh is missing, so nothing was checked." >&2; exit 2; }
# shellcheck source=lib/repo-git.sh
require_lib "$(dirname "${BASH_SOURCE[0]}")/lib/repo-git.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/repo-git.sh"
# shellcheck source=lib/pushed-commits.sh
require_lib "$(dirname "${BASH_SOURCE[0]}")/lib/pushed-commits.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/pushed-commits.sh"
# shellcheck source=lib/closing-sentences.sh
require_lib "$(dirname "${BASH_SOURCE[0]}")/lib/closing-sentences.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/closing-sentences.sh"

ROOT="${OVATION_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

if [ -z "${OVATION_PUSH_LINES+described}" ]; then
    echo "CANNOT MEASURE: no push was described to this check, so there is no outgoing commit message to read."
    echo "    The push gate hands it the refs git is sending. Nothing was read, and that is not a pass."
    exit 2
fi
if [ -z "${OVATION_PUSH_LINES//[[:space:]]/}" ]; then
    echo "CANNOT MEASURE: git ran the gate for a push and its list of refs could not be read,"
    echo "    so no outgoing commit message was read. That is a fault here, and it is not a pass."
    exit 4
fi

if ! REPORT="$(pushed_report_with "${OVATION_PUSH_REMOTE:-}" clean_git -C "${ROOT}" <<< "${OVATION_PUSH_LINES}" 2>&1)"; then
    echo "CANNOT MEASURE: the commits this push adds could not be listed, so no message was read:"
    echo "    ${REPORT}"
    exit 4
fi
COMMITS="$(awk -F'\t' '$1 == "commit" && !seen[$2]++ { print $2 }' <<< "${REPORT}")"
if [ -z "${COMMITS}" ]; then
    echo "OK: this push adds no commit the remote lacks, so there is no commit message to read."
    exit 0
fi

read_count=0
reference_count=0
refused_count=0
while IFS= read -r commit; do
    if ! message="$(clean_git -C "${ROOT}" log -1 --format=%B "${commit}" 2>&1)"; then
        echo "CANNOT MEASURE: the message of commit ${commit:0:7} could not be read: ${message}"
        exit 4
    fi
    if ! verdicts="$(closing_sentence_verdicts <<< "${message}")"; then
        echo "CANNOT MEASURE: perl could not read the message of commit ${commit:0:7}, so nothing was checked."
        exit 4
    fi
    read_count=$((read_count + 1))
    [ -n "${verdicts}" ] || continue
    reference_count=$((reference_count + $(grep -c . <<< "${verdicts}")))
    refused_count=$((refused_count + $(grep -c '^refused' <<< "${verdicts}" || true)))
    closing_sentence_refusals "commit ${commit:0:7}" "${verdicts}"
done <<< "${COMMITS}"

echo "read ${reference_count} closing reference(s) GitHub reads across ${read_count} commit message(s) this push adds"
if [ "${refused_count}" -gt 0 ]; then
    echo "REFUSED: ${refused_count} closing reference(s) in commit messages sit in a sentence saying"
    echo "    something else. The squash merge copies every commit message onto main, where"
    echo "    GitHub closes them. Nothing has left this Mac yet, so reword those commits now"
    echo "    (git commit --amend for the newest, git rebase -i for an older one) and push again."
    exit 1
fi
echo "OK: every closing reference in the commit messages this push adds is one GitHub reads, in a sentence of its own."
exit 0
