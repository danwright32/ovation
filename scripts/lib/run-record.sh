#!/bin/bash

run_record_counted() {
    grep -oE 'Test run with [0-9]+ test' | grep -oE '[0-9]+' | sort -rn | sed -n 1p
}

run_record_commit() {
    clean_git -C "$1" rev-parse -q --verify "${2:-HEAD}^{commit}" 2>/dev/null
}

run_record_kept_at() {
    local root="$1" commit="$2" shared
    shared="$(clean_git -C "${root}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
    [ -n "${shared}" ] || return 1
    printf '%s\n' "${shared}/ovation-test-runs/${commit}"
}

run_record_named_at() {
    [ -n "${OVATION_TEST_RUN_RECORD_DIR:-}" ] || return 0
    printf '%s\n' "${OVATION_TEST_RUN_RECORD_DIR}/$1"
}

run_record_folder_state() {
    local changed now unknown
    now="$(run_record_commit "$1")"
    if [ -n "${now}" ] && [ "${now}" != "$2" ]; then
        echo "the folder moved to ${now:0:9} during the run"
        return 0
    fi
    changed="$(pushed_with clean_git -C "$1" -- pushed_folder_changes 2>/dev/null)"
    case "$?" in
        0)
            if ! unknown="$(clean_git -C "$1" ls-files --others --exclude-standard 2>/dev/null)"; then
                echo "whether the folder was the commit could not be read"
            elif [ -n "${unknown}" ]; then
                echo "no tracked file differed from the commit, which lacks $(grep -c . <<< "${unknown}") file(s) the folder holds"
            else
                echo "the folder was the commit"
            fi
            ;;
        1) echo "$(grep -c . <<< "${changed}") tracked file(s) differed from the commit" ;;
        *) echo "whether the folder was the commit could not be read" ;;
    esac
}

run_record() {
    local root="${1:-}" status="${2:-}" injected="${3:-}" narrowed="${4:-}"
    local shell_passed="${5:-}" shell_ran="${6:-}" unit="${7:-}" hosted="${8:-}" began="${9:-}"
    local subject="real" allowed commit kept record verdict scope shell
    [ -z "${injected}" ] || subject="staged"
    allowed="$(durable_record_path "${subject}" OVATION_TEST_RUN_RECORD_STAGED "" "a run may be recorded")" || {
        echo "==> Whether this run may be recorded could not be decided, so it is not recorded." >&2
        return 0
    }
    [ -n "${allowed}" ] || return 0
    if ! commit="$(run_record_commit "${root}" "${began:-HEAD}")" || [ -z "${commit}" ] \
        || ! kept="$(run_record_kept_at "${root}" "${commit}")"; then
        echo "==> This run is not recorded: ${root:-the folder it ran in} has no commit checked out that git can name." >&2
        return 0
    fi
    record="$(durable_record_path "${subject}" OVATION_TEST_RUN_RECORD_STAGED "$(run_record_named_at "${commit}")" "${kept}")"
    case "${status}" in
        0) verdict="exit 0, passed" ;;
        ''|*[!0-9]*) verdict="no exit status, not a pass" ;;
        *) verdict="exit ${status}, not a pass" ;;
    esac
    scope="the whole run"
    [ -z "${narrowed}" ] || scope="narrowed to ${narrowed}"
    shell="shell suites not run"
    [ -z "${shell_ran}" ] || shell="shell suites ${shell_passed:-0} of ${shell_ran} passed"
    if ! mkdir -p "$(dirname "${record}")" 2>/dev/null \
        || ! printf '%s\tcommit %s\t%s\t%s\t%s\tunit tests %s\thosted tests %s\t%s\n' \
            "$(date '+%Y-%m-%d %H:%M:%S %z')" "${commit}" "${verdict}" "${scope}" "${shell}" \
            "${unit:-not run}" "${hosted:-not run}" "$(run_record_folder_state "${root}" "${commit}")" >> "${record}" 2>/dev/null; then
        echo "==> This run's counts could not be written to ${record}, so it is not recorded." >&2
        return 0
    fi
    echo "==> This run's counts are kept for commit ${commit:0:9} in ${record}"
    echo "    scripts/report-test-run.sh prints them, from any worktree of this clone."
}

run_record_report() {
    local root="${1:-}" asked="${2:-HEAD}" commit kept
    if ! commit="$(run_record_commit "${root}" "${asked}")" || [ -z "${commit}" ]; then
        echo "CANNOT READ: git could not name the commit '${asked}' in ${root}, so no run was looked for."
        return 2
    fi
    kept="$(run_record_named_at "${commit}")"
    if [ -z "${kept}" ] && ! kept="$(run_record_kept_at "${root}" "${commit}")"; then
        echo "CANNOT READ: git could not say where ${root} keeps its shared folder, so no run was looked for."
        return 2
    fi
    if [ ! -s "${kept}" ]; then
        echo "No run of scripts/run-tests.sh is recorded for commit ${commit}."
        echo "    A run writes its counts as it ends, and one whose commands were injected writes none."
        echo "    Looked in ${kept}"
        return 1
    fi
    echo "Runs of scripts/run-tests.sh recorded in ${kept}, oldest first:"
    sed 's/^/  /' "${kept}"
}
