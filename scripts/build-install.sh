#!/usr/bin/env bash
# Ported-From: danwright32/downbeat Downbeat/build-install.sh @ 563865a7e8a93c678e6eed38c86281c8d9a730d0
#
# Build Ovation in Release and install it to /Applications, and RECORD what was
# installed.
#
# The record is the part everything else rests on. The app cannot run git and
# cannot know which checkout produced the bundle in /Applications, so unless the
# installer writes it down, the app has no way to notice it has fallen behind.
# That is not hypothetical: the source repository's copy of this exists because a
# Downbeat install sat six hours behind main with nothing anywhere noticing, and
# opening the app the ordinary way showed none of that day's work.
#
# TWO ORDERINGS ARE LOAD BEARING, both carried from the source because both were
# learned the hard way rather than reasoned out.
#
#   installed-build.json is written AFTER the bundle verifiably lands, so a
#   record never describes an install that did not happen (L12), and BEFORE the
#   app is launched, so the app's first read cannot land in the instant the
#   installer is still writing. Overture lost the whole feature to the second
#   half of that: the app started, read nothing, and spent two hours telling Dan
#   his copy had not come from the installer.
#
#   A running copy is identified by its EXECUTABLE PATH and quit by pid, NEVER by
#   the name "Ovation". Two builds of this app run at once as a matter of course,
#   the installed Release one and a Debug one from Xcode, and they share a name.
#   Asking macOS to quit "Downbeat" is what killed Dan's live Overture on
#   2026-08-04 while an installer was aimed at a different bundle.
#
# WHAT THIS PORT DELIBERATELY DOES NOT TAKE, per docs/PORT-DISCIPLINE.md. The
# source is 619 lines and much of it is Downbeat's own machinery: the shipped
# commit recorder and the synthetic launch check. Each is a real thing Ovation
# may want later, and neither is what ovation#10 is for. They are named here so
# their absence is a decision and not an oversight, and ovation#20 already covers
# the launch half.
#
# THE LAUNCH SERVICES CLEANUP WAS ON THAT LIST UNTIL ovation#264, which measured
# the gap. On 2026-09-13, straight after this installed a Release build, opening
# Ovation by name started the DEBUG build copy in Xcode's DerivedData. That copy
# keeps its own data folder and preferences, so a backup folder chosen in it was
# invisible to the installed app, and once invoices exist, work entered in a
# build copy lands in a database the installed app never reads (L55, L83). So
# after installing, every other Ovation bundle Launch Services holds is
# unregistered, and the database is read back to prove it took.
#
# WHAT IT CANNOT DO: Xcode registers a build copy again whenever it builds one,
# so this clears the state at install time rather than for ever. The Debug
# build's own display name, "Ovation Debug" (project.yml), is what keeps a copy
# that comes back distinguishable where Dan looks.
#
# FIELD SET: Ovation writes the UNION of what the two siblings record, because
# NEITHER writes the set Ovation's own installed consumer guard needs. Overture
# writes provenance but no dirtyFiles; Downbeat writes dirtyFiles but calls the
# line of work `branch`. Ovation needs all three kinds of fact: which commit,
# whether the tree was clean, and where it came from.
set -uo pipefail
# ovation#399: every library is checked by require_lib, which refuses by name,
# rather than carrying on without it. See scripts/lib/require.sh.
. "$(dirname "${BASH_SOURCE[0]}")/lib/require.sh" || exit 2

OVATION_INSTALLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${OVATION_REPO_ROOT:-$(cd "${OVATION_INSTALLER_DIR}/.." && pwd)}"

APP_NAME="Ovation.app"
DEST="${OVATION_INSTALL_DEST:-/Applications/${APP_NAME}}"
BUILT_APP="${OVATION_BUILT_APP:-}"
DATA_DIR="${OVATION_DATA_DIR:-${HOME}/Library/Application Support/Ovation}"
CODESIGN_CMD="${OVATION_CODESIGN:-codesign}"
XATTR_CMD="${OVATION_XATTR:-xattr}"
# A SEAM FROM THE FIRST LINE (ovation#264). The real tool edits the database the
# whole Mac opens apps by, so the suite must never reach it (L2, L196).
LSREGISTER_CMD="${OVATION_LSREGISTER:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}"
RECORD="${DATA_DIR}/installed-build.json"

# ---------------------------------------------------------------------------
# Pure functions. Sourced by scripts/test-build-install.sh with --source-only so
# every branch can be exercised without installing anything.
# ---------------------------------------------------------------------------

# The pids in a "pid executable-path" table running the given executable.
#
# The comparison is EXACT and against the full path. A prefix match would take
# OvationHelper alongside Ovation, and a name match would take the Debug build
# running from Xcode, which is a live app somebody is using.
ovation_pids_from_table() {
  local exe="$1" pid path
  while read -r pid path; do
    [ "${path}" = "${exe}" ] && printf '%s\n' "${pid}"
  done
  return 0
}

# ASKING A REPOSITORY ABOUT ITSELF NEEDS MORE THAN `git -C`, so every question
# below goes through `clean_git` from the library, which ovation#314 moved there
# from here. An inherited GIT_DIR BEATS the -C, git EXPORTS GIT_DIR to its hooks,
# and this script's suite runs inside the pre-push hook. Found on 2026-09-08: the
# suite passed run by hand and failed five assertions inside the gate, reporting
# the pushing worktree's own branch and its 188 dirty files against a fixture repo
# that held one file and was on main.
#
# THE STAKE IS HIGHER THAN A FAILING TEST. This record is the only thing that can
# say which code the app in /Applications came from, because the app cannot run
# git. A branch and a dirty count read off the wrong repository are not obviously
# wrong to anybody: they are plausible values describing somewhere else, and the
# record's whole purpose is to be believed later (L416).
# shellcheck source=lib/repo-git.sh
require_lib "${OVATION_INSTALLER_DIR}/lib/repo-git.sh"
. "${OVATION_INSTALLER_DIR}/lib/repo-git.sh"
# shellcheck source=lib/ensure-xcode-project.sh
require_lib "${OVATION_INSTALLER_DIR}/lib/ensure-xcode-project.sh"
. "${OVATION_INSTALLER_DIR}/lib/ensure-xcode-project.sh"
# shellcheck source=lib/built-product.sh
require_lib "${OVATION_INSTALLER_DIR}/lib/built-product.sh"
. "${OVATION_INSTALLER_DIR}/lib/built-product.sh"
# shellcheck source=lib/ask-github.sh
require_lib "${OVATION_INSTALLER_DIR}/lib/ask-github.sh"
. "${OVATION_INSTALLER_DIR}/lib/ask-github.sh"

# How many tracked files differ, or NOTHING when git cannot be asked.
#
# Nothing rather than zero. A repository this cannot read is not a clean one
# (L98). The source carries a comment about the first version of this piping
# straight into `wc -l`: git failed, wc counted an empty stream, the answer was
# "0", and a directory that could not be asked reported a CLEAN tree. So git is
# captured on its own and the failure is caught by the substitution.
ovation_dirty_file_count() {
  local repo="$1" out
  out=$(clean_git -C "${repo}" status --porcelain) || return 0
  # An empty answer from a repository that ANSWERED is a real zero, and has to
  # stay distinguishable from the silence above.
  if [ -z "${out}" ]; then printf '0'; return 0; fi
  printf '%s' "$(printf '%s\n' "${out}" | wc -l | tr -d ' ')"
}

# Which line of work this came from, or nothing when it cannot be asked (L98).
# git's own answer, so a detached checkout comes back as `HEAD` and is passed
# through unchanged rather than translated here: the reader has to tell a branch
# from a detached checkout, and a translation done in shell would be a second
# vocabulary free to drift from the one that reads it (L41).
ovation_provenance() {
  local repo="$1" out
  out="$(clean_git -C "${repo}" rev-parse --abbrev-ref HEAD)" || return 0
  printf '%s' "${out}"
}

# The record's exact bytes.
#
# EVERY OPTIONAL FIELD IS OMITTED WHEN NOT KNOWN, never written with a
# reassuring default. Absent means NOT RECORDED: not "clean", not "main", not
# "ad hoc". A reader treats an absent field as CANNOT MEASURE, never as a pass
# (L11, L98). Writing 0 or "main" for a repository nobody could read would have
# an old record vouch for something nothing ever checked.
ovation_installed_build_json() {
  local commit="$1" commit_date="$2" repo_path="$3"
  local identity="${4:-}" dirty="${5:-}" provenance="${6:-}" installed_at="${7:-}"
  local record
  record=$(printf '{"version":1,"commit":"%s","commitDate":"%s","repoPath":"%s"' \
    "${commit}" "${commit_date}" "${repo_path}")
  [ -n "${identity}" ]    && record="${record}$(printf ',"signingIdentity":"%s"' "${identity}")"
  # A NUMBER, not a string, so a reader cannot accidentally compare it to text.
  [ -n "${dirty}" ]       && record="${record}$(printf ',"dirtyFiles":%s' "${dirty}")"
  [ -n "${provenance}" ]  && record="${record}$(printf ',"provenance":"%s"' "${provenance}")"
  [ -n "${installed_at}" ] && record="${record}$(printf ',"installedAt":"%s"' "${installed_at}")"
  printf '%s}\n' "${record}"
}

# The identity the bundle was ACTUALLY signed with, or nothing. Read off the
# signed product rather than off the build setting, because a value the
# configuration sets is only in force if nothing downstream recomputes it (L188).
ovation_signing_identity() {
  local app="$1" out
  out="$("${CODESIGN_CMD}" -d --verbose=2 "${app}" 2>&1)" || return 0
  case "${out}" in
    *"Signature=adhoc"*) printf 'adhoc' ;;
    *) printf '%s' "$(printf '%s' "${out}" | sed -n 's/^Authority=\(.*\)$/\1/p' | head -1)" ;;
  esac
}

# The path of every bundle Launch Services holds for Ovation, anywhere but the
# given destination, one per line, read from `lsregister -dump` on stdin
# (ovation#264).
#
# BOTH IDENTITIES, because the copy that opened by name on 2026-09-13 was the
# Debug one, and a person asking for "Ovation" is asking for either. The
# identifier is compared EXACTLY: one that merely starts the same is another
# app's. The path is taken WHOLE, up to the record handle the dump appends, so a
# folder with a space in its name is not cut in two.
ovation_registered_elsewhere() {
  local dest="$1" line path="" id=""
  # Only the three kinds of line that matter, so the loop reads a few hundred
  # lines rather than the whole database.
  grep -E '^(-{10,}|path:|identifier:)' | {
    while IFS= read -r line; do
      case "${line}" in
        path:*)
          path="${line#path:}"
          path="${path#"${path%%[![:space:]]*}"}"
          path="${path% (0x*)}"
          ;;
        identifier:*)
          id="${line#identifier:}"
          id="${id#"${id%%[![:space:]]*}"}"
          ;;
        *)
          _ovation_emit_registration "${dest}" "${path}" "${id}"
          path=""; id=""
          ;;
      esac
    done
    _ovation_emit_registration "${dest}" "${path}" "${id}"
  }
  return 0
}

_ovation_emit_registration() {
  local dest="$1" path="$2" id="$3"
  [ -n "${path}" ] && [ "${path}" != "${dest}" ] || return 0
  case "${id}" in
    com.danwright.ovation|com.danwright.ovation.debug) printf '%s\n' "${path}" ;;
  esac
  return 0
}

# ovation#390. A STALE GENERATED PROJECT IS REGENERATED BEFORE THE BUILD.
#
# `Ovation.xcodeproj` is generated and gitignored, and this script built whatever
# project was in the checkout. Straight after a merge that added a file, that was
# "cannot find type 'InvoiceFooterSetting' in scope" across four files: the code
# was fine and the project predated it, and the message named the symptom rather
# than the missing step (the same shape as ovation#373).
#
# The question is decided where the push gate decides it, check-xcode-project-
# current.sh, rather than a second time here (L70), and the remedy is the script
# that exists for it. Regenerating is not a choice anybody has to make: the
# project is derived, and it is only ever rewritten here when it is WRONG, which
# is the one case `ensure_xcode_project` deliberately leaves to somebody else.
#
# Both scripts are seams, so the test drives every outcome without xcodegen.
ovation_ensure_current_project() {
  local check="${OVATION_PROJECT_CHECK:-${REPO_ROOT}/scripts/check-xcode-project-current.sh}"
  local regen="${OVATION_REGENERATE:-${REPO_ROOT}/scripts/regenerate-xcode-project.sh}"
  local status=0 said
  said="$(bash "${check}" 2>&1)" || status=$?
  case "${status}" in
    0|2) return 0 ;;   # current, or no project yet, which the build step makes
    1) ;;
    *)
      echo "REFUSED: whether the Xcode project is current could not be judged (check-xcode-project-current.sh answered ${status}), so nothing was built or installed. It said:" >&2
      printf '%s\n' "${said:-(nothing)}" | sed 's/^/    /' >&2
      return 2
      ;;
  esac
  echo "==> The Xcode project is out of date with the Swift files on disk, so it is regenerated first."
  # Waiting its turn in the build queue, holding its place, because one that
  # refuses whenever a sibling is queued fails every install on a busy Mac
  # (ovation#542).
  if ! OVATION_REGENERATE_WAIT=3600 bash "${regen}"; then
    echo "REFUSED: the Xcode project is out of date and could not be regenerated, so nothing was built or installed." >&2
    echo "    Run: bash scripts/regenerate-xcode-project.sh --wait 3600" >&2
    return 2
  fi
  status=0
  said="$(bash "${check}" 2>&1)" || status=$?
  if [ "${status}" -ne 0 ]; then
    echo "REFUSED: the Xcode project is still out of date after regenerating (check answered ${status}), so nothing was built. It said:" >&2
    printf '%s\n' "${said:-(nothing)}" | sed 's/^/    /' >&2
    echo "    Run: bash scripts/regenerate-xcode-project.sh --wait 3600, then bash scripts/check-xcode-project-current.sh" >&2
    return 2
  fi
  return 0
}

ovation_require_not_behind_main() {
  local repo="$1" said behind ahead pull="--ff-only" unit="commits"
  echo "==> Comparing this checkout with main on GitHub"
  if ! said="$(unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_NAMESPACE
      GIT_TERMINAL_PROMPT=0 ask_github_by git -C "${repo}" fetch --quiet --no-tags origin main 2>&1)"; then
    echo "REFUSED: main could not be fetched, so whether this checkout has everything on it is not known." >&2
    echo "    Nothing was built or installed. What was said:" >&2
    printf '%s\n' "${said:-(nothing)}" | sed 's/^/    /' >&2
  elif ! behind="$(clean_git -C "${repo}" rev-list --count HEAD..FETCH_HEAD)" \
    || ! ahead="$(clean_git -C "${repo}" rev-list --count FETCH_HEAD..HEAD)"; then
    echo "REFUSED: this checkout could not be compared with main (git's reason is above)." >&2
    echo "    Nothing was built or installed." >&2
  elif [ "${behind}" -eq 0 ]; then
    return 0
  else
    [ "${behind}" -eq 1 ] && unit="commit"
    [ "${ahead}" -eq 0 ] || pull="--no-rebase"
    echo "REFUSED: this checkout is ${behind} ${unit} behind main, so the app it builds would be an older one." >&2
    echo "    Nothing was built or installed. Bring it up to date, then install again:" >&2
    echo "    git -C '${repo}' pull ${pull} origin main" >&2
  fi
  echo "    To install the commit it is on all the same:" >&2
  echo "    bash '${repo}/scripts/build-install.sh' --this-commit" >&2
  return 2
}

[ "${1:-}" = "--source-only" ] && return 0 2>/dev/null

THIS_COMMIT=""
for argument in "$@"; do
  case "${argument}" in
    --this-commit) THIS_COMMIT=1 ;;
    *)
      echo "REFUSED: '${argument}' is not an argument this knows. Nothing was built or installed." >&2
      echo "    Usage: build-install.sh [--this-commit]" >&2
      exit 2
      ;;
  esac
done

# ---------------------------------------------------------------------------
# The install itself.
# ---------------------------------------------------------------------------

if [ -n "${THIS_COMMIT}" ]; then
  echo "==> Installing the commit this checkout is on, without comparing it with main"
else
  ovation_require_not_behind_main "${REPO_ROOT}" || exit 2
fi

if [ -z "${OVATION_SKIP_BUILD:-}" ]; then
  echo "==> Building Ovation (Release)"
  # A FRESH CLONE HAS NO PROJECT (ovation#151). The same helper the test runner
  # uses, so there is one rule about when a project is made rather than two.
  ensure_xcode_project "${REPO_ROOT}" \
      "${OVATION_XCODE_PROJECT:-${REPO_ROOT}/Ovation.xcodeproj}" \
      "${OVATION_XCODEGEN:-$(command -v xcodegen || echo /opt/homebrew/bin/xcodegen)}" \
      || exit 2
  ovation_ensure_current_project || exit 2

  xcodebuild -project "${REPO_ROOT}/Ovation.xcodeproj" -scheme Ovation \
    -configuration Release -destination 'platform=macOS' build || exit 1
  if [ -z "${BUILT_APP}" ]; then
    BUILT_DIR="$(cd "${REPO_ROOT}" && built_product_path Release)"
    if [ -z "${BUILT_DIR}" ]; then
      echo "Error: the build finished and Xcode did not say where it put the app." >&2
      echo "       Nothing was installed and the existing record is untouched." >&2
      exit 1
    fi
    BUILT_APP="${BUILT_DIR}/${APP_NAME}"
  fi
fi

# REFUSE before touching anything. A record must never describe an install that
# did not happen, and the surest way to honour that is to stop here (L12).
if [ ! -d "${BUILT_APP}" ]; then
  echo "Error: there is no built bundle at ${BUILT_APP}" >&2
  echo "       Nothing was installed and the existing record is untouched." >&2
  exit 1
fi

# Staged BESIDE the destination rather than in a temp directory, so the final
# step is a rename within one volume rather than a copy that can half finish.
# The staged bundle keeps the name Ovation.app: codesign reads the extension to
# decide it is looking at a bundle at all.
STAGING_DIR="$(dirname "${DEST}")/.ovation-install-staging"
STAGING="${STAGING_DIR}/${APP_NAME}"
PREVIOUS="${STAGING_DIR}/previous-${APP_NAME}"
rm -rf "${STAGING_DIR}"
mkdir -p "${STAGING_DIR}" || exit 1
cp -R "${BUILT_APP}" "${STAGING}" || exit 1
if ! XATTR_SAID="$("${XATTR_CMD}" -cr "${STAGING}" 2>&1)"; then
  echo "Warning: the extended attributes of the new copy could not be cleared:" >&2
  printf '%s\n' "${XATTR_SAID:-(nothing was said)}" | sed 's/^/         /' >&2
fi

# Quit whatever is running FROM the bundle about to be replaced, and refuse to
# go on if anything still is. Deleting a bundle out from under a running process
# is how an app ends up half replaced and unable to launch.
PIDS="$(ps -axo pid=,comm= | ovation_pids_from_table "${DEST}/Contents/MacOS/Ovation")"
if [ -n "${PIDS}" ]; then
  echo "==> Quitting the copy running from ${DEST}"
  KILL_SAID="$(for pid in ${PIDS}; do kill -TERM "${pid}"; done 2>&1)"
  waited=0
  while [ -n "$(ps -axo pid=,comm= | ovation_pids_from_table "${DEST}/Contents/MacOS/Ovation")" ]; do
    waited=$((waited+1))
    [ "${waited}" -gt 100 ] && { printf 'Error: a copy is still running from %s\n%s\n' "${DEST}" "${KILL_SAID}" >&2; exit 1; }
    sleep 0.1
  done
fi

# KEEP THE PREVIOUS COPY until the new one is verifiably in place (L5).
rm -rf "${PREVIOUS}"
[ -d "${DEST}" ] && mv "${DEST}" "${PREVIOUS}"
if ! mv "${STAGING}" "${DEST}"; then
  echo "Error: could not move the new bundle into place." >&2
  [ -d "${PREVIOUS}" ] && mv "${PREVIOUS}" "${DEST}" && echo "       The previous copy was put back." >&2
  exit 1
fi

# THE BUNDLE HAS TO BE THERE before anything is recorded about it.
if [ ! -d "${DEST}" ]; then
  echo "Error: the bundle is not at ${DEST} after the move. Nothing was recorded." >&2
  exit 1
fi
rm -rf "${STAGING_DIR}"

COMMIT="$(clean_git -C "${REPO_ROOT}" rev-parse --verify HEAD || true)"
COMMIT_DATE="$(clean_git -C "${REPO_ROOT}" log -1 --format=%cI || true)"
DIRTY="$(ovation_dirty_file_count "${REPO_ROOT}")"
PROVENANCE="$(ovation_provenance "${REPO_ROOT}")"
IDENTITY="$(ovation_signing_identity "${DEST}")"
INSTALLED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p "${DATA_DIR}" || exit 1
ovation_installed_build_json "${COMMIT}" "${COMMIT_DATE}" "${REPO_ROOT}" \
  "${IDENTITY}" "${DIRTY}" "${PROVENANCE}" "${INSTALLED_AT}" > "${RECORD}" || exit 1

echo "==> Installed to ${DEST}"
echo "==> Recorded ${RECORD}"
cat "${RECORD}"

# ---------------------------------------------------------------------------
# ONLY THE INSTALLED COPY MAY ANSWER TO THE NAME (ovation#264). See the header.
#
# After the record, deliberately: the bundle is in place and recorded whatever
# happens here, so a failure below is said as exactly that and exits 3, a code
# of its own, rather than reading as an install that did not happen (L11, L12).
# ---------------------------------------------------------------------------
LS_UNREADABLE="Installed and recorded, but Ovation could not read Launch Services"
if ! LS_BEFORE="$("${LSREGISTER_CMD}" -dump 2>&1)" || ! grep -q '^path:' <<< "${LS_BEFORE}"; then
  # A database that cannot be read is not one with nothing in it (L98, L215).
  echo "Warning: ${LS_UNREADABLE}, so it could not check whether another copy" >&2
  echo "         of Ovation would open by name instead of ${DEST}. It said:" >&2
  tail -5 <<< "${LS_BEFORE:-(nothing)}" | sed 's/^/           /' >&2
  exit 3
fi

OTHERS="$(printf '%s\n' "${LS_BEFORE}" | ovation_registered_elsewhere "${DEST}")"
removed=0
LS_SAID=""
while IFS= read -r other; do
  [ -n "${other}" ] || continue
  # Its exit code is not the proof: the database is read back below (L184).
  LS_SAID="${LS_SAID}$("${LSREGISTER_CMD}" -u "${other}" 2>&1)
"
  removed=$((removed+1))
done <<< "${OTHERS}"
if ! LS_OWN="$("${LSREGISTER_CMD}" -f "${DEST}" 2>&1)"; then
  echo "Warning: Launch Services did not take ${DEST}. It said:" >&2
  printf '%s\n' "${LS_OWN:-(nothing)}" | sed 's/^/           /' >&2
fi

case "${removed}" in
  0) echo "==> No other copy of Ovation was registered with Launch Services." ;;
  1) echo "==> Removed 1 other copy of Ovation from Launch Services." ;;
  *) echo "==> Removed ${removed} other copies of Ovation from Launch Services." ;;
esac

if ! LS_AFTER="$("${LSREGISTER_CMD}" -dump 2>&1)" || ! grep -q '^path:' <<< "${LS_AFTER}"; then
  echo "Warning: ${LS_UNREADABLE} afterwards, so it could not confirm that" >&2
  echo "         ${DEST} is the only copy that opens by name. It said:" >&2
  tail -5 <<< "${LS_AFTER:-(nothing)}" | sed 's/^/           /' >&2
  exit 3
fi
STILL="$(printf '%s\n' "${LS_AFTER}" | ovation_registered_elsewhere "${DEST}")"
if [ -n "${STILL}" ]; then
  echo "Warning: Installed and recorded, but these copies of Ovation are still" >&2
  echo "         registered, so opening Ovation by name can start one of them" >&2
  echo "         instead of ${DEST}:" >&2
  printf '%s\n' "${STILL}" | sed 's/^/           /' >&2
  LS_SAID="$(grep . <<< "${LS_SAID}")"
  [ -z "${LS_SAID}" ] || { echo "         Launch Services said:" >&2; printf '%s\n' "${LS_SAID}" | sed 's/^/           /' >&2; }
  exit 3
fi
