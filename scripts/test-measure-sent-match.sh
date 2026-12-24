#!/bin/bash
# ovation-runs-on: macos
# The probe builds against BackstageGoogle, which imports AppKit and builds only on a Mac,
# so it cannot measure on Linux and the macOS build job runs it (ovation#161).
#
# The suite for scripts/measure-sent-match.sh, probe 6 of ovation#41.
#
# EVERY EXIT CODE THE DOC DECLARES IS PRODUCED HERE (docs/SENT-MATCH-PROBE.md, "How to run
# it again"), including the ones easy to leave untested: a run Gmail stopped partway, a probe
# that did not build, and a missed mark beside a short case count, where the miss must win.
#
# GMAIL IS A FILE HERE, and the sign in an empty folder. Every run points the probe at one or
# the other through its own seams, so no case can read Dan's mailbox or his real sign in, and
# the probe is built into this suite's own scratch folder rather than his Caches. Every run
# also names a defaults domain in this suite's folder for the pass it records on every mark
# met, so no case can record a pass for the installed app.
#
# WHAT THE PROBE IS MADE OF IS CHECKED TOO, because a probe measuring a copy of the app's match,
# or the match against a different backstage, would meet every mark while measuring nothing
# the app runs.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "sent match probe tests" 89

TARGET="scripts/measure-sent-match.sh"
PACKAGE="scripts/measure-sent-match"
require_target "$TARGET"
require_target "$PACKAGE/Package.swift"
require_target "$PACKAGE/Package.resolved"
require_target "$PACKAGE/Sources/MeasureSentMatch/main.swift"
harness_temp_dir WORK

if [ "$(uname -s)" != "Darwin" ] || ! command -v xcrun >/dev/null 2>&1; then
    harness_cannot_measure "The probe builds against BackstageGoogle, which needs a Mac with Xcode." \
        "Run this suite on a Mac; the macOS build job does."
fi

# ---------------------------------------------------------------------------
# What the probe is made of.
# ---------------------------------------------------------------------------
# THE APP'S OWN FILES, through symlinks: each must resolve to the file the app compiles.
SAME_FILES="$(python3 -B - <<'PY'
import os
pairs = [("SentFolderMatch.swift", "Ovation/Mail/SentFolderMatch.swift"),
         ("ClientAddresses.swift", "Ovation/Domain/ClientAddresses.swift"),
         ("SentMatchProbePass.swift", "Ovation/Mail/SentMatchProbePass.swift"),
         ("StoreLocation.swift", "Ovation/App/StoreLocation.swift"),
         ("AppEnvironment.swift", "Ovation/App/AppEnvironment.swift"),
         ("UnconfirmedResendMatch.swift", "Ovation/Mail/UnconfirmedResendMatch.swift")]
same = 0
for name, app in pairs:
    probe = os.path.join("scripts/measure-sent-match/Sources/MeasureSentMatch", name)
    if os.path.islink(probe) and os.path.realpath(probe) == os.path.realpath(app):
        same += 1
print(same)
PY
)"
check "the probe compiles the app's matches, addresses, pass and sign in location, linked rather than copied (of 6)" \
    "$SAME_FILES" "6"

# THE PASS GOES WHERE THE INSTALLED APP READS IT: the app reads its standard defaults, which
# for the installed build is the bundle identifier project.yml gives the app, and the probe
# names no domain of its own.
check "the pass is recorded in the installed app's own defaults domain" \
    "$(sed -n 's/.*static let shippingDomain = "\(.*\)".*/\1/p' Ovation/Mail/SentMatchProbePass.swift)" \
    "$(awk '/PRODUCT_BUNDLE_IDENTIFIER:/ { print $2; exit }' project.yml)"
check "and the probe takes that domain from the app's file, naming none itself (1 = yes)" \
    "$(grep -c 'com\.danwright' "$PACKAGE/Sources/MeasureSentMatch/main.swift" \
        | awk -v uses="$(grep -c 'SentMatchProbePass\.shippingDomain' "$PACKAGE/Sources/MeasureSentMatch/main.swift")" \
            '{ print ($1 == 0 && uses > 0) ? 1 : 0 }')" "1"

# BACKSTAGE AT THE APP'S REVISION, because the judgment itself lives there.
PINS="$(python3 -B - <<'PY'
import json
def pin(path):
    pins = json.load(open(path))["pins"]
    return next((p["state"].get("revision") for p in pins if p["identity"] == "backstage"), "none")
print(pin("scripts/measure-sent-match/Package.resolved") + " "
      + pin("Ovation.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"))
PY
)"
check "the probe pins backstage at the revision the app pins" \
    "$(awk '{ print ($1 == $2 && $1 != "none") ? "same" : $0 }' <<< "$PINS")" "same"

# ONE SCOPE, READ ONLY, AND ONE THE APP IS APPROVED FOR. OvationGmail is where the approved
# list lives; the probe constructs its own sign in outside the tree that rule scans.
SCOPES="$(grep -o '"https://www.googleapis.com/auth/[a-z.]*"' "$PACKAGE/Sources/MeasureSentMatch/main.swift" | sort -u)"
check "the probe asks Google for gmail.readonly and nothing else" \
    "$SCOPES" '"https://www.googleapis.com/auth/gmail.readonly"'
check "and the app is approved to ask for that scope (1 = yes)" \
    "$(sed -n '/approvedScopes: \[String\] = \[/,/\]/p' Ovation/Mail/OvationGmail.swift \
        | grep -c "$SCOPES")" "1"

# ---------------------------------------------------------------------------
# Running it. Every run is pointed away from Dan's sign in.
# ---------------------------------------------------------------------------
BUILD="$WORK/build"
mkdir -p "$WORK/no-sign-in" "$WORK/defaults"
probe() {
    OVATION_SENT_MATCH_BUILD_DIR="$BUILD" OVATION_SENT_MATCH_CREDENTIALS_DIR="$WORK/no-sign-in" \
        OVATION_SENT_MATCH_PASS_DOMAIN="${PASS_DOMAIN:-$WORK/defaults/any-run}" \
        ./scripts/measure-sent-match.sh "$@"
}
probe_on() {
    local mailbox="$1"
    shift
    OVATION_SENT_MATCH_FIXTURE="$mailbox" probe "$@"
}
# THE BUILT PROBE, RUN WITHOUT REBUILDING, for the cases about what it judges. The script
# builds on every run, about three seconds even when nothing changed, and hands its arguments
# to this same binary unchanged with exec, so the cases about the script itself (the build,
# the commit line, the sign in) go through it and the rest do not pay for a build each.
judge() {
    OVATION_SENT_MATCH_CREDENTIALS_DIR="$WORK/no-sign-in" \
        OVATION_SENT_MATCH_PASS_DOMAIN="${PASS_DOMAIN:-$WORK/defaults/any-run}" "$BUILT" "$@"
}
judge_on() {
    local mailbox="$1"
    shift
    OVATION_SENT_MATCH_FIXTURE="$mailbox" judge "$@"
}

mailbox() {
    python3 -B - "$@" <<'PY'
import json, sys
out, invoices, corrections, resends, messages, n = sys.argv[1], {}, {}, {}, {}, 0
to = {"name": "To", "value": "Somebody <somebody@fixture.example>"}
for spec in sys.argv[2:]:
    number, candidates = spec.split(":")
    searches = invoices
    if number.startswith("c"):
        number, searches = number[1:], corrections
    if candidates in ("X", "E"):
        searches[number] = {"fail": "unreachable" if candidates == "X" else 500}
        continue
    ids, alike = [], []
    resend_subjects = {"C": "Copy: ", "c": "Copy: ", "q": "Copy: "}
    named = ("Corrected invoice " if searches is corrections else "Invoice ") + number
    for kind in candidates.split("+"):
        n += 1
        mid = "m%d" % n
        ids.append(mid)
        message = {"id": mid, "internalDate": "1700000000000", "threadId": "t" + number}
        if kind == "D":
            message["labelIds"] = ["DRAFT"]
        elif kind != "N":
            message["labelIds"] = ["SENT"]
        if kind in "SUF":
            message["payload"] = {"headers": [to, {"name": "Subject", "value": named}]}
        if kind in "Uu":
            del message["internalDate"]
        if kind == "F":
            message["internalDate"] = "1700000000250"
        if kind in "MCmcwBrqtune":
            written = resend_subjects.get(kind, "Re: ") + named
            subject = written + (", Renamed" if kind in "rq" else "")
            message["payload"] = {"headers": [to, {"name": "Subject", "value": subject}]}
            if kind == "t":
                message["threadId"] = "another"
            search = {"number": int(number), "subject": written, "ids": [mid]}
            if kind in "mc":
                search["ids"] = []
            if kind == "B":
                alike.append(mid)
                search["ids"] = alike
            if kind == "w":
                twin = dict(message, id=mid + "twin", internalDate="1700000060000")
                messages[twin["id"]] = twin
                search["ids"] = [twin["id"]]
            if kind == "n":
                messages[mid + "bare"] = {"id": mid + "bare"}
                search["ids"] = [mid, mid + "bare"]
            if kind == "e":
                search["fail"] = 500
            resends[mid] = search
        messages[mid] = message
    searches[number] = {"ids": ids}
json.dump({"searches": invoices, "correctionSearches": corrections, "resendSearches": resends,
           "messages": messages}, open(out, "w"))
PY
}

LISTS=(--ovation 1201,1202 --not-sent 1220,1221,1222)

# The build every case below runs on. A probe that does not build answers 3 to everything,
# so it is its own failure here rather than a reason the cases below were right.
mailbox "$WORK/met.json" 1201:S+D 1202:S
MET_OUT="$(probe_on "$WORK/met.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; MET_STATUS=$?
check "every mark met on two of Ovation's own sends, three that never went and a draft is 0" "$MET_STATUS" "0"
[ "$MET_STATUS" = "0" ] || head -n 20 <<< "$MET_OUT" | sed 's/^/        /'
check "and it names the commit it was built from (1 = yes)" \
    "$(grep -c '^Probe built from commit ' <<< "$MET_OUT")" "1"
check "and each number's reading says the addressee was not judged (of 5)" \
    "$(grep -c -E '^[A-Z ]+ [0-9]+: [0-9]+ candidates; with the addressee not judged, ' <<< "$MET_OUT")" "5"
check "a sent message says its recipients were read, and a draft that it was not asked (sent:draft)" \
    "$(grep -c 'accepted as sent yes, recipients read yes$' <<< "$MET_OUT"):$(grep -c 'accepted as sent no, recipients read not asked$' <<< "$MET_OUT")" "2:1"
check "and that every sent message carried a recipient is a mark it met (1 = yes)" \
    "$(grep -c '^  Recipients present: met (sent with no recipient it could read: none)$' <<< "$MET_OUT")" "1"
check "it judges no send from outside Ovation, which Dan never makes (0 = none named)" \
    "$(grep -c -i 'outside' <<< "$MET_OUT")" "0"
BUILT="$(xcrun swift build --package-path "$PACKAGE" --scratch-path "$BUILD" -c release --show-bin-path 2>/dev/null)/MeasureSentMatch"

# 4: used wrongly, before anything is read.
check_exit "a missing list is 4" 4 judge --ovation 1201
check_exit "a list holding something other than invoice numbers is 4" 4 judge --ovation 1201,x --not-sent ""
check_exit "an invoice both sent and never sent is 4" 4 judge --ovation 1201 --not-sent 1201
check_exit "an invoice given twice in one list is 4" 4 judge --ovation 1201,1201 --not-sent ""
check_exit "an argument it does not know is 4" 4 judge --ovation 1201 --not-sent "" --sent 3
check_exit "the list of invoices sent from outside Ovation is gone, so naming it is 4" 4 \
    judge --outside 1205 --ovation 1201 --not-sent ""

# 3: could not run.
NO_SIGN_IN="$(probe ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; NO_SIGN_IN_STATUS=$?
check "no Gmail sign in that can read mail is 3" "$NO_SIGN_IN_STATUS" "3"
check "and it says the next Send signs in again (1 = yes)" \
    "$(grep -c 'The next Send from Ovation asks you to sign in to Google again' <<< "$NO_SIGN_IN")" "1"
mailbox "$WORK/unreachable-partway.json" 1201:S+D 1202:X
PARTWAY="$(judge_on "$WORK/unreachable-partway.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; PARTWAY_STATUS=$?
check "a Gmail that stops answering partway is 3" "$PARTWAY_STATUS" "3"
check "and it prints no marks and no result (0 = none)" "$(grep -c -E '^Marks|^Result' <<< "$PARTWAY")" "0"
mailbox "$WORK/gmail-error.json" 1201:S 1202:E
check_exit "a Gmail answering with an error is 3" 3 judge_on "$WORK/gmail-error.json" ${LISTS[@]+"${LISTS[@]}"}
mkdir -p "$WORK/broken/Sources/Broken"
cat > "$WORK/broken/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Broken", targets: [.executableTarget(name: "Broken")])
SWIFT
echo 'let x: Int = "not a number"' > "$WORK/broken/Sources/Broken/main.swift"
BROKEN="$(OVATION_SENT_MATCH_PACKAGE="$WORK/broken" OVATION_SENT_MATCH_BUILD_DIR="$WORK/broken-build" \
    OVATION_SENT_MATCH_CREDENTIALS_DIR="$WORK/no-sign-in" OVATION_SENT_MATCH_PASS_DOMAIN="$WORK/defaults/any-run" \
    ./scripts/measure-sent-match.sh ${LISTS[@]+"${LISTS[@]}"} 2>&1)"
BROKEN_STATUS=$?
check "a probe that does not build is 3" "$BROKEN_STATUS" "3"
check "and it says the probe did not build (1 = yes)" "$(grep -c 'the probe did not build' <<< "$BROKEN")" "1"

# 1: a mark missed.
mailbox "$WORK/missed.json" 1201:S+D 1202:D
check_exit "an invoice Ovation sent with only a draft found is 1" 1 judge_on "$WORK/missed.json" ${LISTS[@]+"${LISTS[@]}"}
mailbox "$WORK/false-positive.json" 1201:S+D 1202:S 1221:S
check_exit "a known not sent invoice with a sent message is 1" 1 judge_on "$WORK/false-positive.json" ${LISTS[@]+"${LISTS[@]}"}
mailbox "$WORK/unlabelled.json" 1201:S+D 1202:S+N
UNLABELLED="$(judge_on "$WORK/unlabelled.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; UNLABELLED_STATUS=$?
check "a candidate with no labelIds is 1" "$UNLABELLED_STATUS" "1"
check "and it is reported by id (1 = yes)" "$(grep -c 'Labels present: MISSED (without labelIds: m4)' <<< "$UNLABELLED")" "1"
# THE APP COUNTS A SENT MESSAGE ONLY BY WHO IT WAS ADDRESSED TO, so a mailbox that returns
# sent messages without their recipient headers is one the app records nothing from. A sent
# message beside it that does carry them must not hide that.
mailbox "$WORK/no-recipients.json" 1201:S+D 1202:S+R
NO_RECIPIENTS="$(judge_on "$WORK/no-recipients.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; NO_RECIPIENTS_STATUS=$?
check "a sent message with no recipient that can be read is 1" "$NO_RECIPIENTS_STATUS" "1"
check "and it is reported by id (1 = yes)" \
    "$(grep -c 'Recipients present: MISSED (sent with no recipient it could read: m4)' <<< "$NO_RECIPIENTS")" "1"
check "and its own line says its recipients were not read (1 = yes)" \
    "$(grep -c '^  message m4: .*accepted as sent yes, recipients read no$' <<< "$NO_RECIPIENTS")" "1"
mailbox "$WORK/only-no-recipients.json" 1201:S+D 1202:R
check "a number whose only sent message has no recipient is read as could not determine (1 = yes)" \
    "$(judge_on "$WORK/only-no-recipients.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1 \
        | grep -c ' 1202: 1 candidates; with the addressee not judged, the reading came to: could not determine (a sent candidate has no recipient it can read)$')" "1"

mailbox "$WORK/undated.json" 1201:S+D 1202:U
UNDATED="$(judge_on "$WORK/undated.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; UNDATED_STATUS=$?
check "a sent message the app could not date is not found, and is 1" \
    "$UNDATED_STATUS:$(grep -c '^  Found: MISSED (missed: 1202)$' <<< "$UNDATED")" "1:1"
mailbox "$WORK/crowded.json" 1201:S+D 1202:S+S+S+S+S+S+S+S+S+S+S
CROWDED="$(judge_on "$WORK/crowded.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; CROWDED_STATUS=$?
check "a number with more matches than the app reads is not found, and is 1" \
    "$CROWDED_STATUS:$(grep -c '^  Found: MISSED (missed: 1202)$' <<< "$CROWDED")" "1:1"
mailbox "$WORK/correction-undated.json" 1201:S+D 1202:S c1230:U
check "a correction the app could not date is not found (1 = yes)" \
    "$(judge_on "$WORK/correction-undated.json" ${LISTS[@]+"${LISTS[@]}"} --corrected 1230 2>&1 \
        | grep -c '^  Correction found: MISSED (missed: 1230)$')" "1"

check "messages dated to the whole second are counted as such (1 = yes)" \
    "$(grep -c '^  sent candidates Gmail dated to a fraction of a second: 0 of 2$' <<< "$MET_OUT")" "1"
mailbox "$WORK/fraction.json" 1201:S+D 1202:F
check "and one dated to a fraction of it is counted (1 = yes)" \
    "$(judge_on "$WORK/fraction.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1 \
        | grep -c '^  sent candidates Gmail dated to a fraction of a second: 1 of 2$')" "1"

# 2: UNMEASURED.
check_exit "one invoice Ovation sent is too few, and is 2" 2 \
    judge_on "$WORK/met.json" --ovation 1201 --not-sent 1220,1221,1222
check_exit "two that never went are too few, and is 2" 2 judge_on "$WORK/met.json" --ovation 1201,1202 --not-sent 1220,1221
mailbox "$WORK/no-draft.json" 1201:S 1202:S
check_exit "no draft among the candidates is 2" 2 judge_on "$WORK/no-draft.json" ${LISTS[@]+"${LISTS[@]}"}

# A MISSED MARK WINS OVER UNMEASURED, so a miss is never hidden behind a request for cases.
check_exit "a missed mark beside a short case count is 1, not 2" 1 \
    judge_on "$WORK/missed.json" --ovation 1202 --not-sent 1220

pass_for() { defaults read "$1" "mail.sent-match-probe.own-sends.$2" 2>/dev/null; }
passes() {
    local kinds="" kind
    for kind in first-send correction reminder copy; do
        [ -n "$(pass_for "$1" "$kind")" ] && kinds="$kinds $kind"
    done
    echo "${kinds# }"
}
FULL_OUT="$(PASS_DOMAIN="$WORK/defaults/full" judge_on "$WORK/met.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"
FULL_STATUS=$?
check "a full pass is 0 and says the pass for first sends was recorded (1 = yes)" \
    "$FULL_STATUS:$(grep -c '^Recorded the pass for first sends where Ovation reads it' <<< "$FULL_OUT")" "0:1"
check "and only that kind has a pass, the others said to be not measured (kinds:said)" \
    "$(passes "$WORK/defaults/full"):$(grep -c '^Not measured: ' <<< "$FULL_OUT")" "first-send:3"
check "and the pass names the marks it was judged against, and when" \
    "$(pass_for "$WORK/defaults/full" first-send \
        | python3 -c 'import json,re,sys; p=json.load(sys.stdin); print(" ".join(p["marks"]), bool(re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", p["passedAt"])))')" \
    "drafts-refused drafts-seen enough-cases found labels-present no-false-positives recipients-present True"
check "the keys of the pass that measured sends from outside Ovation are never written (0 = none)" \
    "$(defaults read "$WORK/defaults/full" 2>/dev/null | grep -c 'passed-at')" "0"
PASS_DOMAIN="$WORK/defaults/missed"
check_exit "a missed mark, given a domain for the pass, is 1" 1 judge_on "$WORK/missed.json" ${LISTS[@]+"${LISTS[@]}"}
PASS_DOMAIN="$WORK/defaults/unmeasured"
check_exit "an unmeasured run, given a domain for the pass, is 2" 2 \
    judge_on "$WORK/no-draft.json" ${LISTS[@]+"${LISTS[@]}"}
PASS_DOMAIN="$WORK/defaults/partway"
check_exit "a run Gmail stopped, given a domain for the pass, is 3" 3 \
    judge_on "$WORK/unreachable-partway.json" ${LISTS[@]+"${LISTS[@]}"}
unset PASS_DOMAIN
check "and none of them records a pass (nothing named)" \
    "$(passes "$WORK/defaults/missed")$(passes "$WORK/defaults/unmeasured")$(passes "$WORK/defaults/partway")" ""
check_exit "a run over a stand in for Gmail naming no domain for its pass is 4, before reading" 4 \
    env OVATION_SENT_MATCH_FIXTURE="$WORK/no-draft.json" OVATION_SENT_MATCH_CREDENTIALS_DIR="$WORK/no-sign-in" \
        "$BUILT" ${LISTS[@]+"${LISTS[@]}"}

INSTALLED="$(awk '/PRODUCT_BUNDLE_IDENTIFIER:/ { print $2; exit }' project.yml)"
for named in "$INSTALLED" "$WORK/Library/Preferences/$INSTALLED" "$WORK/Library/Preferences/$INSTALLED.plist"; do
    PASS_DOMAIN="$named"
    check_exit "a run over a stand in for Gmail naming the installed app's own domain is 4 (${named#"$WORK"})" 4 \
        judge_on "$WORK/no-draft.json" ${LISTS[@]+"${LISTS[@]}"}
done
unset PASS_DOMAIN

# A CORRECTION'S OWN SEARCH (ovation#1002) must find each corrected invoice's correction, and
# must find nothing for an invoice never corrected, so a first send cannot answer for it.
CORRECTED=(--corrected 1230)
mailbox "$WORK/corrected.json" 1201:S+D 1202:S c1230:S
CORRECTED_OUT="$(PASS_DOMAIN="$WORK/defaults/corrected" judge_on "$WORK/corrected.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CORRECTED_STATUS=$?
check "every mark met with a corrected invoice given is 0, and records first sends and corrections" \
    "$CORRECTED_STATUS:$(passes "$WORK/defaults/corrected")" "0:first-send correction"
check "the correction's search is run for the corrected invoice and for every invoice in the two lists (of 6)" \
    "$(grep -c -E '^CORRECTION SEARCH, [A-Z ]+ [0-9]+: [0-9]+ candidates; ' <<< "$CORRECTED_OUT")" "6"
check "and both marks about it are met (of 2)" \
    "$(grep -c -E '^  Correction (found|told apart): met ' <<< "$CORRECTED_OUT")" "2"

mailbox "$WORK/correction-missed.json" 1201:S+D 1202:S c1230:D
CORRECTION_MISSED="$(PASS_DOMAIN="$WORK/defaults/correction-missed" judge_on "$WORK/correction-missed.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CORRECTION_MISSED_STATUS=$?
check "a corrected invoice whose correction's search finds only a draft is 1, and records nothing" \
    "$CORRECTION_MISSED_STATUS:$(passes "$WORK/defaults/correction-missed")" "1:"
check "and it names the number (1 = yes)" \
    "$(grep -c '^  Correction found: MISSED (missed: 1230)$' <<< "$CORRECTION_MISSED")" "1"

mailbox "$WORK/correction-confused.json" 1201:S+D 1202:S c1230:S c1202:S
CONFUSED="$(PASS_DOMAIN="$WORK/defaults/correction-confused" judge_on "$WORK/correction-confused.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CONFUSED_STATUS=$?
check "an invoice never corrected whose correction's search accepts a message as sent is 1, and records nothing" \
    "$CONFUSED_STATUS:$(passes "$WORK/defaults/correction-confused")" "1:"
check "and it names the number (1 = yes)" \
    "$(grep -c '^  Correction told apart: MISSED (.*: 1202)$' <<< "$CONFUSED")" "1"
check_exit "a corrected invoice also given as one never corrected is 4" 4 \
    judge --ovation 1201 --not-sent "" --corrected 1201
check_exit "--corrected given twice is 4" 4 judge --ovation 1201 --not-sent "" --corrected 1230 --corrected 1231
mailbox "$WORK/correction-unreachable.json" 1201:S+D 1202:S c1230:X
check_exit "a Gmail that cannot be reached during a correction's search is 3" 3 \
    judge_on "$WORK/correction-unreachable.json" ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}"

mailbox "$WORK/resends.json" 1201:S+D+M 1202:S+C
RESENDS_OUT="$(PASS_DOMAIN="$WORK/defaults/resends" judge_on "$WORK/resends.json" \
    ${LISTS[@]+"${LISTS[@]}"} --reminded 1201 --copied 1202 2>&1)"
RESENDS_STATUS=$?
check "every mark met with a reminder and a copy given is 0, and records a pass for each" \
    "$RESENDS_STATUS:$(passes "$WORK/defaults/resends")" "0:first-send reminder copy"
check "and each says which message its own search found again (of 2)" \
    "$(grep -c -E '^(REMINDED|COPIED) BY OVATION [0-9]+: 1 in Sent, found again by the app.s own search: m[0-9]+$' <<< "$RESENDS_OUT")" "2"
PASS_DOMAIN="$WORK/defaults/reminder-only"
check "a reminder given without a copy records no pass for copies" \
    "$(status_or_words 0 judge_on "$WORK/resends.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1201):$(passes "$PASS_DOMAIN")" \
    "0:first-send reminder"
for spec in "m reminded 1201:S+D+m a reminder its own search does not find" \
            "w reminded 1201:S+D+w a reminder whose search finds only another message" \
            "alike reminded 1201:S+D+B+B a reminder the app could not tell from another" \
            "r reminded 1201:S+D+r a reminder under a subject Ovation would not have written" \
            "q copied 1201:S+D+q a copy under a subject Ovation would not have written" \
            "beside reminded 1201:S+D+M+m one reminder its own search does not find beside another it does" \
            "t reminded 1201:S+D+t a reminder outside the thread of the invoice it answers" \
            "u reminded 1201:S+D+u a reminder Gmail gave no date" \
            "n reminded 1201:S+D+n a reminder found beside a message with no labels" \
            "none reminded 1201:S+D an invoice whose reminder is not in Sent" \
            "c copied 1201:S+D+c a copy its own search does not find" \
            "swap copied 1201:S+D+M a reminder given as a copy"; do
    read -r name flag candidates what <<< "$spec"
    mailbox "$WORK/resend-$name.json" "$candidates" 1202:S
    PASS_DOMAIN="$WORK/defaults/resend-$name"
    check "$what is 1, and records nothing" \
        "$(status_or_words 1 judge_on "$WORK/resend-$name.json" ${LISTS[@]+"${LISTS[@]}"} "--$flag" 1201):$(passes "$PASS_DOMAIN")" "1:"
done
unset PASS_DOMAIN
check "and a miss that is a fact about the messages says which one and why (1 = yes)" \
    "$(judge_on "$WORK/resend-n.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1201 2>&1 \
        | grep -c '^  message m3: not found again, because a message came back without its labels$')" "1"
mailbox "$WORK/resend-e.json" 1201:S+D+e 1202:S
check_exit "a Gmail answering a reminder's own search with an error is 3" 3 \
    judge_on "$WORK/resend-e.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1201
mailbox "$WORK/resend-crowded.json" 1201:S+D 1202:S 1203:S+D+D+D+D+D+D+D+D+D+M
CUT_SHORT="$(judge_on "$WORK/resend-crowded.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203 2>&1)"; CUT_SHORT_STATUS=$?
check "a reminder past the messages the probe reads is unmeasured, and says the list was cut short" \
    "$CUT_SHORT_STATUS:$(grep -c '^  Reminder found: UNMEASURED (not judged: 1203, whose list of messages was cut short)$' <<< "$CUT_SHORT")" "2:1"
mailbox "$WORK/resend-alone.json" 1201:S+D 1202:S 1203:M
ALONE="$(judge_on "$WORK/resend-alone.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203 2>&1)"; ALONE_STATUS=$?
check "a reminder with no earlier send of its invoice to compare it with is unmeasured, and says so" \
    "$ALONE_STATUS:$(grep -c '^  Reminder found: UNMEASURED (not judged: 1203, with no earlier send to compare it with)$' <<< "$ALONE")" "2:1"
check "a run with a reminder or a copy says what it took from the message itself (1 = yes)" \
    "$(grep -c '^  who each reminder and copy went to, and when it began: taken from the message itself, so not checked$' \
        <<< "$RESENDS_OUT")" "1"
check "and a run with neither does not (0 = not said)" \
    "$(grep -c 'each reminder and copy went to' <<< "$MET_OUT")" "0"
check_exit "a reminder of an invoice known not sent is 4" 4 judge --ovation 1201 --not-sent 1220 --reminded 1220

mkdir -p "$WORK/unwritable"
chmod 555 "$WORK/unwritable"
PASS_DOMAIN="$WORK/unwritable/ovation"
check_exit "every mark met with a pass that does not land is 5, never 0" 5 \
    judge_on "$WORK/met.json" ${LISTS[@]+"${LISTS[@]}"}
unset PASS_DOMAIN
chmod 755 "$WORK/unwritable"

# IT PRINTS IDS AND BOOLEANS. A message carrying a client's name where Gmail's `fields`
# should have kept it out, or in the subject a reminder is matched by, must print no part of it.
python3 -B - "$WORK/resends.json" "$WORK/leaky.json" <<'PY'
import json, sys
mailbox = json.load(open(sys.argv[1]))
for message in mailbox["messages"].values():
    message["snippet"] = "Invoice for Zzyzx Fictional Ensemble"
    for header in message.get("payload", {}).get("headers", []):
        header["value"] = ("someone@zzyzxfictional.example" if header["name"] == "To"
                           else header["value"] + ", Zzyzx Fictional Ensemble")
for search in mailbox["resendSearches"].values():
    search["subject"] += ", Zzyzx Fictional Ensemble"
json.dump(mailbox, open(sys.argv[2], "w"))
PY
LEAKY="$(judge_on "$WORK/leaky.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1201 --copied 1202 2>&1)"
check "a message carrying a client's name prints none of it (0 = none)" \
    "$(grep -c -i 'zzyzx' <<< "$LEAKY")" "0"
check "and the run reached every candidate line and both resends, so the case measured something (5:2)" \
    "$(grep -c '^  message m[0-9]*: labelIds ' <<< "$LEAKY"):$(grep -c 'found again by the app.s own search: m' <<< "$LEAKY")" "5:2"

harness_end
