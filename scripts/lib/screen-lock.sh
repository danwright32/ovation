# ovation#922. Whether this Mac's screen is locked, for the test runner to ask
# before the hosted suite, and which hosted suites send real clicks, so a run
# on a locked screen leaves those out and calls them not measured.
#
# WHY THE RUNNER ASKS. A locked screen takes no real click, so a hosted suite
# that sends one (RealClick.click or RealClick.sweep) fails there for a reason
# that is not in the code, and a case expecting no answer passes.
#
# DAN'S DECISION (2026-12-14, on the issue): on a locked screen every other test
# runs and gates, and the click tests are listed as not measured, never as
# failed. So while the screen is locked the click suites are left out of the
# hosted suite with -skip-testing and named in one line, and the runner ends
# with its own code: never a pass for them (R1), and never a failure for a test
# that could not be measured (R2). A failure anywhere else keeps its own code.
#
# WHAT IS READ is the console users line of `ioreg -n Root -d1`, which carries
# the lock key only while the screen is locked. It needs no permission. A
# reading that fails, or names no console user, is said and taken as neither
# locked nor unlocked: the click suites run, and RealClick refuses its click by
# name while the screen is locked, from the login session's own record rather
# than ioreg, so a reading this cannot take still never lets them pass.
#
# THE CLICK SUITES ARE FOUND, NOT LISTED: every top level type in a hosted test
# file that calls RealClick.click or RealClick.sweep. Not seen: a click made
# through a helper in another file. RealClick's own refusal covers that too, as
# a failure by name rather than a test left out.
#
# The caller sets SCREEN_LOCK_COMMAND, the command that prints the reading, and
# leaves it empty to ask nothing; HOSTED_TESTS_ROOT, the tree holding
# OvationHostedTests; ONLY_TESTING, the run's filter or nothing; and
# HOSTED_SKIP_ARGS and CLICKS_UNMEASURED to nothing. `screen_lock_leaves_nothing`
# sets HOSTED_SKIP_ARGS to the skip arguments while the screen is locked,
# exports OVATION_HOSTED_SKIP_TESTING with the suites left out, and sets
# CLICKS_UNMEASURED to what goes unmeasured.

# The click suites, one OvationHostedTests/<Type> per line. A suite is the last
# declaration that began at the start of a line above the call.
click_suites() {
  local tests="${HOSTED_TESTS_ROOT}/OvationHostedTests" code
  code="$(mktemp -d)" || code=""
  if [ -n "${code}" ] && python3 "$(dirname "${BASH_SOURCE[0]}")/swift_code.py" \
      --code-only --mirror "${tests}" "${code}" > /dev/null 2>&1; then
    tests="${code}"
  else
    echo "==> NOTE: the click suites were found with comments and strings read too, because the Swift reader" >&2
    echo "    failed. A suite that only mentions a real click may be left out with them." >&2
  fi
  find "${tests}" -name '*.swift' -type f -print0 2>/dev/null \
    | xargs -0 awk '
        FNR == 1 { type = "" }
        /^(@[A-Za-z]+ +)*((public|internal|private|fileprivate|final) +)*(struct|class|enum|actor|extension) +[A-Za-z_]/ {
          name = $0
          sub(/^(@[A-Za-z]+ +)*((public|internal|private|fileprivate|final) +)*(struct|class|enum|actor|extension) +/, "", name)
          match(name, /^[A-Za-z_][A-Za-z0-9_]*/)
          type = substr(name, RSTART, RLENGTH)
        }
        /RealClick\.(click|sweep)\(/ && type != "" { print "OvationHostedTests/" type }
      ' | sort -u
  [ -z "${code}" ] || rm -rf "${code}"
}

# Reads the lock before the hosted suite. Succeeds only when a run narrowed to a
# click suite is left with nothing to run, so the hosted suite is not run at all.
# A lock it could not read, and a locked screen that leaves clicks out, are
# printed; an unlocked screen, and a locked one under a run narrowed to a suite
# that sends no click, return quietly.
screen_lock_leaves_nothing() {
  [ -n "${SCREEN_LOCK_COMMAND}" ] || return 1
  local reading suites suite narrowed_to_clicks=""
  if ! reading="$(bash -c "${SCREEN_LOCK_COMMAND}" 2>&1)" \
    || ! grep -qF '"IOConsoleUsers"' <<<"${reading}"; then
    echo "==> NOTE: could not tell whether the screen is locked: ${SCREEN_LOCK_COMMAND} named no console user."
    echo "    The click tests run, and each refuses its click by name if the screen is locked (ovation#922)."
    return 1
  fi
  grep -qF '"CGSSessionScreenIsLocked"=Yes' <<<"${reading}" || return 1
  suites="$(click_suites | tr '\n' ' ')"
  suites="${suites% }"
  if [ -z "${suites}" ]; then
    echo "==> NOTE: the screen is locked, and no hosted suite was found that sends a real click, so none"
    echo "    is left out. A click made while it is locked refuses by name (ovation#922)."
    return 1
  fi
  for suite in ${suites}; do
    HOSTED_SKIP_ARGS="${HOSTED_SKIP_ARGS} -skip-testing:${suite}"
    case "${ONLY_TESTING}" in
      "${suite}"|"${suite}"/*) narrowed_to_clicks=1 ;;
    esac
  done
  export OVATION_HOSTED_SKIP_TESTING="${suites}"
  if [ -n "${narrowed_to_clicks}" ]; then
    CLICKS_UNMEASURED="${ONLY_TESTING}"
    echo "==> NOT MEASURED: the screen is locked, and ${ONLY_TESTING} sends real clicks, so the hosted"
    echo "    suite was NOT run and neither test lock was taken (ovation#922)."
    return 0
  fi
  # A run narrowed to another suite never held the click tests, so none of it
  # goes unmeasured. The runner refuses a filter naming no suite, so a narrowed
  # run never holds the whole hosted target.
  [ -z "${ONLY_TESTING}" ] || return 1
  CLICKS_UNMEASURED="${suites}"
  echo "==> NOT MEASURED: the screen is locked, so the suites that send real clicks are left out of the"
  echo "    hosted suite: ${suites}. Everything else runs (ovation#922)."
  return 1
}
