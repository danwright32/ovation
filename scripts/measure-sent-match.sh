#!/bin/bash
# Probe 6: can an email Ovation sent be found again in Gmail and told apart from a draft.
#
#     scripts/measure-sent-match.sh --ovation <numbers> --not-sent <numbers>
#                                   [--corrected <numbers>] [--reminded <numbers>] [--copied <numbers>]
#
# ovation#41, for the settle of a send that lost touch with Gmail (ovation#45). The pass marks live
# in docs/SENT-MATCH-PROBE.md and are fixed before any run. It is given invoices Ovation sent and
# numbers that never went, separated by commas, or "" for none.
#
# IT MEASURES OVATION'S OWN SENDS ONLY (Dan, 2026-12-16): he never sends an invoice from outside
# Ovation, so there is no list of those.
#
# EACH OPTIONAL LIST MEASURES ONE MORE SEARCH: a correction's (ovation#1002), a reminder's and a
# copy's (ovation#1150, Dan, 2026-12-21), given invoices Ovation sent one of. Without a list that
# search is not measured, its pass is not recorded, and the run says so.
#
# IT RUNS THE APP'S OWN MATCH. The Swift package in scripts/measure-sent-match/ compiles the app's
# match files through symlinks, never copies, so a mark met here is met by the code the hourly
# check runs. A copy would go on passing while the app's file moved on.
#
# IT READS GMAIL ONLY. It asks Google for gmail.readonly alone, through the sign in the app
# already holds, and never opens a browser or writes to Ovation's store or to Gmail. With no sign in that
# can read mail, which is every grant made before ovation#45 approved that scope, it says so and
# exits 3: the next Send from Ovation asks Dan to sign in again.
#
# EVERY MARK MET, AND NOTHING LESS, RECORDS A PASS for each kind of email it measured, where the
# installed app reads it, its own defaults domain (ovation#45): until then the app settles no lost
# send of that kind. Each pass names the marks it was judged against, and is read back by another
# process before the probe says it was recorded.
#
# IT PRINTS IDS AND BOOLEANS, never a subject, address or snippet (docs/PRIVACY-FLOOR.md), and
# scripts/test-output-privacy.sh holds it to that.
#
# IT DOES NOT JUDGE WHO A FIRST SEND WAS ADDRESSED TO, OR WHEN. The app also ignores a sent message
# that did not go to an address the lost send went to (ovation#1017), or that went more than ten
# minutes after it began. The probe is given numbers and reads no store, so it knows neither.
#
# BUILT ON EVERY RUN, into a cache outside the repository, at the backstage revision the
# committed Package.resolved pins and no other (--force-resolved-versions), so a moved tag cannot
# change what a run measured. After the first build an unchanged probe rebuilds in seconds.
#
# Exit codes, the doc's own, one per outcome:
#
#   0  every mark met
#   1  a mark missed, which wins over a short case count
#   2  UNMEASURED: every mark that could be judged was met, but a case count or the draft
#      control is short. Not a pass
#   3  could not run: Gmail could not be read, there is no sign in, or the probe did not build,
#      so nothing was judged
#   4  used wrongly: an argument is missing or malformed, or a run over a stand in names no
#      domain for its passes, or the installed app's own
#   5  every mark met, but a pass could not be recorded where
#      Ovation reads it
#
# Seams, for scripts/test-measure-sent-match.sh only:
#
#   OVATION_SENT_MATCH_PACKAGE          the Swift package, defaulting to the one beside this
#   OVATION_SENT_MATCH_BUILD_DIR        where it is built, defaulting to the user's Caches folder
#   OVATION_SENT_MATCH_PASS_DOMAIN      the defaults domain the passes go to, in place of the
#                                       installed app's; a run using either seam below must name
#                                       one, and never the installed app's own
#   OVATION_SENT_MATCH_FIXTURE          a file standing in for Gmail (read by the probe itself)
#   OVATION_SENT_MATCH_CREDENTIALS_DIR  a folder standing in for the app's sign in (likewise)
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(dirname "${HERE}")"
PACKAGE="${OVATION_SENT_MATCH_PACKAGE:-${HERE}/measure-sent-match}"
BUILD_DIR="${OVATION_SENT_MATCH_BUILD_DIR:-${HOME}/Library/Caches/com.danwright.ovation/measure-sent-match}"

if [ "$(uname -s)" != "Darwin" ] || ! command -v xcrun >/dev/null 2>&1; then
    echo "COULD NOT RUN: the probe reads Gmail through BackstageGoogle, which builds only on a Mac" >&2
    echo "               with Xcode, so nothing was judged." >&2
    exit 3
fi

if ! mkdir -p "${BUILD_DIR}"; then
    echo "COULD NOT RUN: the probe has nowhere to build (${BUILD_DIR}), so nothing was judged." >&2
    exit 3
fi
BUILD_LOG="${BUILD_DIR}/last-build.log"
if ! xcrun swift build --package-path "${PACKAGE}" --scratch-path "${BUILD_DIR}" \
        -c release --force-resolved-versions >"${BUILD_LOG}" 2>&1; then
    echo "COULD NOT RUN: the probe did not build, so nothing was judged. The end of the build log" >&2
    echo "               (${BUILD_LOG}):" >&2
    tail -n 15 "${BUILD_LOG}" | sed 's/^/    /' >&2
    exit 3
fi
BIN_DIR="$(xcrun swift build --package-path "${PACKAGE}" --scratch-path "${BUILD_DIR}" \
    -c release --show-bin-path 2>/dev/null)"
PROBE="${BIN_DIR}/MeasureSentMatch"
if [ ! -x "${PROBE}" ]; then
    echo "COULD NOT RUN: the build reported success and left no probe at ${PROBE}, so nothing" >&2
    echo "               was judged." >&2
    exit 3
fi

# A RECORDED RESULT NAMES THE COMMIT IT RAN FROM (the doc), so a run from a tree whose probe or
# matching code differs from that commit says it names none.
COMMIT="$(git -C "${REPO_ROOT}" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
CHANGED="$(git -C "${REPO_ROOT}" status --porcelain -- Ovation/Mail/SentFolderMatch.swift Ovation/Mail/SentMatchProbePass.swift Ovation/Mail/UnconfirmedResendMatch.swift \
    Ovation/Domain/ClientAddresses.swift \
    Ovation/App/StoreLocation.swift Ovation/App/AppEnvironment.swift \
    scripts/measure-sent-match scripts/measure-sent-match.sh 2>/dev/null)"
if [ -n "${CHANGED}" ]; then
    echo "Probe built from commit ${COMMIT} WITH UNCOMMITTED CHANGES to it, so a result from this run names no commit."
else
    echo "Probe built from commit ${COMMIT}."
fi

exec "${PROBE}" "$@"
