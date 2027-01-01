#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "scripts/lib/require.sh" 2>/dev/null || { echo "REFUSED: scripts/lib/require.sh is missing, so nothing was checked." >&2; exit 2; }
require_lib "scripts/lib/repo-git.sh"
. "scripts/lib/repo-git.sh"
require_lib "scripts/lib/run-record.sh"
. "scripts/lib/run-record.sh"

if [ "$#" -gt 1 ]; then
    echo "CANNOT READ: this takes one commit, or none for the commit checked out here, and was given $#."
    exit 2
fi
run_record_report "${OVATION_REPO_ROOT:-${PWD}}" "${1:-HEAD}"
