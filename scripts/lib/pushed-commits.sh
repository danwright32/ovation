#!/bin/bash
# What a push sends: the commits it adds to its remote, and whether each ref it
# sends is the commit checked out. ovation#1275, ovation#884.
#
# scripts/test-pushed-commits.sh covers every function here on real repositories.
#
# WHY ONE FILE. The push gate already worked out which commits a new branch adds,
# to decide whether the Xcode phase could be skipped, and the identity guard now
# has to read those same commits for real names. Two copies of "what does this
# push add" would be one rule applied twice, and the copy that fell behind would
# be the one deciding what gets read before it is published (L370).
#
# WHAT A PUSH ADDS. git hands a pre-push hook one line per ref:
#
#     <local ref> <local object> <remote ref> <remote object>
#
# The commits the line adds are those reachable from the local object and from
# NEITHER of two things:
#
#   the remote object, when this clone holds it. That is what the remote's ref
#   points at now, by git's own word, in the same push.
#
#   any branch this clone last saw ON THAT REMOTE (refs/remotes/<remote>/).
#   That is what keeps a merge of main into a branch from being read as the
#   branch's own commits, and keeps a new branch from being read back to the
#   first commit of the repository. A tag is not among them: git keeps no
#   record of which remote a tag was seen on, so a commit the remote holds
#   only through a tag is read again.
#
# ONLY THAT REMOTE. What another remote holds says nothing about this one: a
# commit sitting on a private mirror has not been published by the public one.
# So a remote this clone has no name for (a push to a bare address) has nothing
# known but the remote object, and everything else behind the local object is
# read. That is the direction to be wrong in: too many commits read, never too
# few.
#
# WHAT IT CANNOT SEE, said rather than discovered. The record of a remote is
# this clone's last fetch or push. A remote that has moved on since holds more
# than the record says, so a few commits are read twice, which costs time and
# nothing else. A commit the remote has since DROPPED (a branch deleted there,
# its record not pruned here) is still counted as held: it was published once,
# and it was read on the push that published it.
#
# A TAG IS A REF LIKE ANY OTHER. Its object is peeled to the commit it marks, so
# the commits behind a new tag are read, and it is held to the checked out
# commit, exactly as a branch is.
#
# IT REFUSES RATHER THAN GUESSES. A line that is not four fields, an object this
# clone does not hold, or one that is not a commit, answers nonzero with the
# reason on standard error. An empty answer always means "this ref adds nothing",
# never "this could not be worked out" (L98, L93).

# IT LOADS NOTHING. Sourcing it defines functions, runs no command and needs no
# other file, so anything following what a script loads can read it to its end.
# pushed_report_with, at the end, is handed the git command to ask through.

# Every question here goes through this one function, so pushed_report_with can
# send all of them through the git command it was handed, for the length of its
# own call and no longer. For the push gate it is plain git, in the repository
# git ran the hook for.
#
# EVERY QUESTION IS ASKED OF THE OBJECTS THEMSELVES (ovation#1298). git replace
# makes each command that reads an object read another in its place, and a push
# sends the original. Read through a replacement, a commit given a stand-in with
# another parent hides the commits behind it, and a tag given one marks another
# commit, while the remote receives what was there first. So the flag is added
# here, whichever git command is asked through, and no caller can leave it out.
_PUSHED_GIT=()
pushed_git() {
    if [ "${#_PUSHED_GIT[@]}" -gt 0 ]; then
        "${_PUSHED_GIT[@]}" --no-replace-objects "$@"
    else
        git --no-replace-objects "$@"
    fi
}

_pushed_is_object() {
    case "${1:-}" in ""|*[!0-9a-f]*) return 1 ;; esac
    [ "${#1}" -eq 40 ] || [ "${#1}" -eq 64 ]
}
_pushed_is_zero() { [ -z "${1//0/}" ]; }

# pushed_tip <object>
#   The commit a pushed object is, a tag peeled to what it marks. Nonzero when
#   this clone does not hold it or it is no commit.
pushed_tip() {
    pushed_git rev-parse -q --verify "${1}^{commit}" 2>/dev/null
}

# pushed_commits <remote> <local object> <remote object>
#   The commits one line of a push adds, newest first, one to a line. Nothing
#   for a deletion. Nonzero, with the reason on standard error, when they cannot
#   be worked out.
pushed_commits() {
    local remote="${1:-}" local_object="${2:-}" remote_object="${3:-}" tip
    local known=()
    if ! _pushed_is_object "${local_object}" || ! _pushed_is_object "${remote_object}"; then
        echo "a line of the push does not carry the two objects git writes on it" >&2
        return 1
    fi
    if _pushed_is_zero "${local_object}"; then
        return 0
    fi
    if ! tip="$(pushed_tip "${local_object}")" || [ -z "${tip}" ]; then
        echo "${local_object:0:12} is not a commit this clone holds" >&2
        return 1
    fi
    if [ -n "${remote}" ] && pushed_git config --get "remote.${remote}.url" >/dev/null 2>&1; then
        known+=("--remotes=${remote}")
    fi
    if ! _pushed_is_zero "${remote_object}" \
       && pushed_git cat-file -e "${remote_object}^{commit}" 2>/dev/null; then
        known+=("${remote_object}")
    fi
    if ! pushed_git rev-list "${tip}" --not ${known[@]+"${known[@]}"} 2>/dev/null; then
        echo "git could not list the commits behind ${tip:0:12}" >&2
        return 1
    fi
}

# pushed_refs_off_head <commit checked out>, with the push's lines on standard input
#   One line for each ref the push sends that is NOT that commit: the commit it
#   is, and nothing else. Never the ref's name, here or in the reason below: the
#   gate asks this before anything has read that name for a real identity, and
#   what it prints lands in logs.
#
#   0 when every ref sent is the commit checked out, 1 when at least one is
#   another, 2 when one cannot be read, with the reason on standard error. A
#   deletion sends no commit and is passed over.
#
# WHY THE GATE ASKS (ovation#884). Every check the gate runs reads the folder on
# disk, and git lets a push name any branch, whatever is checked out. Pushing a
# branch from a folder that has another one checked out ran every check against
# files the push did not send, and passed or refused the wrong commit.
pushed_refs_off_head() {
    local head="${1:-}" local_ref local_object _remote_ref _remote_object tip off=""
    while read -r local_ref local_object _remote_ref _remote_object; do
        [ -n "${local_ref:-}" ] || continue
        if ! _pushed_is_object "${local_object:-}"; then
            echo "a line of the push does not carry the object git writes on it" >&2
            return 2
        fi
        if _pushed_is_zero "${local_object}"; then
            continue
        fi
        if ! tip="$(pushed_tip "${local_object}")" || [ -z "${tip}" ]; then
            echo "a ref of this push is at ${local_object:0:12}, which is not a commit this clone holds" >&2
            return 2
        fi
        if [ "${tip}" != "${head}" ]; then
            printf '%s\n' "${tip}"
            off=1
        fi
    done
    [ -z "${off}" ]
}

pushed_checked_out() {
    pushed_git rev-parse -q --verify 'HEAD^{commit}'
}

pushed_deletions() {
    local _local_ref local_object remote_ref _remote_object sends="" deletes=""
    while read -r _local_ref local_object remote_ref _remote_object; do
        [ -n "${local_object:-}" ] || continue
        if _pushed_is_object "${local_object}" && _pushed_is_zero "${local_object}"; then
            printf '%s\n' "${remote_ref#refs/heads/}"
            deletes=1
        else
            sends=1
        fi
    done
    [ -n "${deletes}" ] && [ -z "${sends}" ]
}

_pushed_differing() {
    pushed_git -c core.quotePath=false diff --name-only --no-renames "$@"
}

pushed_folder_changes() {
    local staged unstaged changed why
    if ! staged="$(_pushed_differing --cached 2>/dev/null)" || ! unstaged="$(_pushed_differing 2>/dev/null)"; then
        why="$( { _pushed_differing --cached && _pushed_differing; } 2>&1 >/dev/null)"
        echo "git could not compare this folder with the commit checked out in it${why:+: ${why}}" >&2
        return 2
    fi
    changed="$(printf '%s\n%s\n' "${staged}" "${unstaged}" | LC_ALL=C sort -u | grep -v '^$')"
    [ -n "${changed}" ] || return 0
    printf '%s\n' "${changed}"
    return 1
}

pushed_paths() {
    local remote="${1:-}" local_ref local_object _remote_ref remote_object commits changed all="" refs=0
    while read -r local_ref local_object _remote_ref remote_object; do
        [ -n "${local_ref:-}" ] || continue
        refs=$((refs + 1))
        if [ -z "${remote_object:-}" ]; then
            echo "a line of the push is not the four fields git writes" >&2
            return 1
        fi
        if _pushed_is_object "${local_object}" && _pushed_is_zero "${local_object}"; then
            echo "the push deletes a ref beside the ones it sends, and a deletion says nothing about files" >&2
            return 1
        fi
        if ! commits="$(pushed_commits "${remote}" "${local_object}" "${remote_object}")"; then
            return 1
        fi
        if ! _pushed_is_zero "${remote_object}" && ! pushed_git cat-file -e "${remote_object}^{commit}"; then
            echo "git could not read the commit the remote holds for this branch, so every commit not seen on that remote is read" >&2
        fi
        if [ -z "${commits}" ]; then
            echo "a ref of this push adds no commit the remote lacks, so its files cannot be read from its commits" >&2
            return 1
        fi
        if ! changed="$(pushed_git -c core.quotePath=false diff-tree --stdin --root -r -c \
                --no-commit-id --name-only --no-renames <<< "${commits}")"; then
            echo "git could not list the files the commits of this push change" >&2
            return 1
        fi
        all="${all}${changed}
"
    done
    if [ "${refs}" -eq 0 ]; then
        echo "the push names no ref" >&2
        return 1
    fi
    printf '%s' "${all}" | LC_ALL=C sort -u | grep -v '^$'
    return 0
}

pushed_with() {
    local _PUSHED_GIT=()
    while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
        _PUSHED_GIT+=("$1")
        shift
    done
    if [ "${#_PUSHED_GIT[@]}" -eq 0 ] || [ "$#" -lt 2 ]; then
        echo "pushed_with needs a git command, then --, then the question to ask through it" >&2
        return 2
    fi
    shift
    "$@"
}

# pushed_report_with <remote> <git command...>, with the push's lines on standard input
#   Everything one push sends, for a reader that is not a shell, asked through
#   the git command the caller hands over. For each ref the push sends, one line
#   naming it and then one line for each commit it adds, tab separated:
#
#       ref     <remote ref>  <local object>  <the commit it is>
#       commit  <commit>
#
#   A commit two refs add is listed under both, and the reader keeps one. 1, with
#   the reason on standard error, when any line cannot be worked out: nothing
#   printed before it is a whole answer.
#
#   WHY THE GIT COMMAND IS HANDED OVER. git exports GIT_DIR to its hooks and an
#   inherited one outranks the folder a command is pointed at, so a reader that
#   names a checkout has to ask through clean_git in scripts/lib/repo-git.sh, the
#   one place that environment is cleared. The identity guard already asks every
#   git question of its own that way, pointed at the folder it scans, and hands
#   the same command here, so there is one clearing and one folder. With no
#   command handed over it refuses: plain git here would answer for whatever
#   repository the environment names.
pushed_report_with() {
    local PUSHED_REMOTE="${1:-}"
    local line_number=0 local_ref local_object remote_ref remote_object commits commit
    if [ "$#" -lt 2 ]; then
        echo "no git command was handed over to ask about the push through" >&2
        return 1
    fi
    shift
    local _PUSHED_GIT=("$@")
    if ! pushed_git rev-parse --git-dir >/dev/null 2>&1; then
        echo "the git command handed over does not answer about a repository" >&2
        return 1
    fi
    while read -r local_ref local_object remote_ref remote_object; do
        [ -n "${local_ref:-}" ] || continue
        line_number=$((line_number + 1))
        if [ -z "${remote_object:-}" ]; then
            echo "line ${line_number} of the push is not the four fields git writes" >&2
            return 1
        fi
        if ! commits="$(pushed_commits "${PUSHED_REMOTE}" "${local_object}" "${remote_object}")"; then
            return 1
        fi
        if _pushed_is_zero "${local_object}"; then
            continue
        fi
        printf 'ref\t%s\t%s\t%s\n' "${remote_ref}" "${local_object}" "$(pushed_tip "${local_object}")"
        while IFS= read -r commit; do
            [ -n "${commit}" ] || continue
            printf 'commit\t%s\n' "${commit}"
        done <<< "${commits}"
    done
    return 0
}
