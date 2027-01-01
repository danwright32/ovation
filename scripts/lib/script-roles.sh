#!/bin/bash
# The one reader of scripts/lib/script-roles.tsv. ovation#86.
#
# TWO COMPLETENESS RULES READ THIS, in test-preconditions.sh and in
# test-output-privacy.sh, and they read it THROUGH HERE rather than each parsing
# the file. Sharing the data while copying the code that applies it is not
# consolidation: the shared file reads as the single source of truth and nobody
# asks whether the parsing beside it was duplicated (L370).
#
# Sourced, never run.

# Where the inventory is, resolved from THIS file's own location rather than
# from the caller's working directory, because a path re-derived from a caller
# is relative to wherever that caller was invoked from (L372).
_SCRIPT_ROLES_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# OVERRIDABLE, so a suite can plant an inventory and drive a disagreement rather
# than editing the one the repository runs on (ovation#214, L2). The default is
# the real file, so nothing that does not ask for the seam can reach a fixture.
SCRIPT_ROLES_TSV="${OVATION_SCRIPT_ROLES_TSV:-${_SCRIPT_ROLES_LIB_DIR}/script-roles.tsv}"
SCRIPTS_DIR="$(cd "${_SCRIPT_ROLES_LIB_DIR}/.." && pwd)"

# Every declared entry, as `path<TAB>role<TAB>reason`. Comments and blank lines
# are dropped; nothing else is.
roles_entries() {
    [ -f "$SCRIPT_ROLES_TSV" ] || return 1
    grep -v '^#' "$SCRIPT_ROLES_TSV" | grep -v '^[[:space:]]*$'
}

roles_paths() { roles_entries | cut -f1 | sort; }

role_of() { roles_entries | awk -F'\t' -v p="$1" '$1 == p { print $2; exit }'; }

reason_of() { roles_entries | awk -F'\t' -v p="$1" '$1 == p { print $3; exit }'; }

roles_with() { roles_entries | awk -F'\t' -v r="$1" '$2 == r { print $1 }' | sort; }

scripts_on_disk() {
    local listed path
    type clean_git >/dev/null 2>&1 || {
        echo "scripts_on_disk asks git through scripts/lib/repo-git.sh, which its caller has not sourced." >&2
        return 2
    }
    listed="$(clean_git -C "$SCRIPTS_DIR" -c core.quotePath=false ls-files --cached --others --exclude-standard \
        -- '*.sh' '*.py')" || {
        echo "git could not list the scripts under ${SCRIPTS_DIR}, so none were compared." >&2
        return 2
    }
    while IFS= read -r path; do
        case "$path" in git-hooks/*) continue ;; esac
        [ ! -f "${SCRIPTS_DIR}/${path}" ] || printf '%s\n' "$path"
    done <<< "$listed" | sort -u
}

script_roles_agree() {
    local disk declared undeclared gone
    disk="$(scripts_on_disk)" || return 2
    declared="$(roles_paths)"
    undeclared="$(comm -23 <(printf '%s\n' "$disk") <(printf '%s\n' "$declared"))"
    gone="$(comm -13 <(printf '%s\n' "$disk") <(printf '%s\n' "$declared"))"
    [ -n "$undeclared$gone" ] || return 0
    echo "scripts/ and ${SCRIPT_ROLES_TSV#"$SCRIPTS_DIR"/} list different scripts:"
    [ -z "$undeclared" ] || printf '%s\n' "$undeclared" | sed 's/^/  not declared: /'
    [ -z "$gone" ] || printf '%s\n' "$gone" | sed 's/^/  declared, and not on disk: /'
    return 1
}
