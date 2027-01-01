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
harness_begin "sent match probe tests" 101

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
         ("AppEnvironment.swift", "Ovation/App/AppEnvironment.swift")]
same = 0
for name, app in pairs:
    probe = os.path.join("scripts/measure-sent-match/Sources/MeasureSentMatch", name)
    if os.path.islink(probe) and os.path.realpath(probe) == os.path.realpath(app):
        same += 1
print(same)
PY
)"
check "the probe compiles the app's match, addresses, pass and sign in location, linked rather than copied (of 5)" \
    "$SAME_FILES" "5"
check "and that one match file is the only place the app searches the Sent folder" \
    "$(grep -r -l 'in:sent' Ovation --include='*.swift')" "Ovation/Mail/SentFolderMatch.swift"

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
out, messages, failures, n = sys.argv[1], {}, {}, 0
to = {"name": "To", "value": "Somebody <somebody@fixture.example>"}

def hold(mid, number, subject, second, labels=("SENT",), headers=(to,), pdf=True, thread=True,
         identity=True, hidden=None):
    message = {"id": mid, "internalDate": str(int(second * 1000))}
    if labels is not None:
        message["labelIds"] = list(labels)
    if thread:
        message["threadId"] = thread if isinstance(thread, str) else "t" + number
    message["payload"] = {"headers": list(headers) + [{"name": "Subject", "value": subject}]
                          + ([{"name": "Message-ID", "value": "<%s@fixture.example>" % mid}] if identity else [])}
    messages[mid] = {"message": message}
    if pdf:
        messages[mid]["pdf"] = "Invoice %s.pdf" % number
    if hidden:
        messages[mid]["hiddenFrom"] = hidden

for spec in sys.argv[2:]:
    number, kinds = spec.split(":")
    if kinds in ("X", "E", "G"):
        failures["Invoice %s" % number] = {"X": "unreachable", "E": 500, "G": "unreadable"}[kinds]
        continue
    invoice, corrected = "Invoice " + number, "Corrected invoice " + number
    for kind in kinds.split("+"):
        n += 1
        mid, second = "m%d" % n, 1700000000 + n * 3600
        reminder, copy = "Re: " + invoice, "Copy: " + invoice
        given = {
            "S": (invoice, {}), "s": (invoice, {"hidden": "app"}), "F": (invoice, {}), "U": (invoice, {}),
            "D": (invoice, {"labels": ("DRAFT",), "headers": (), "pdf": False}),
            "N": (invoice, {"labels": None}), "R": (invoice, {"headers": ()}),
            "P": (invoice, {"pdf": False}), "A": (invoice, {"hidden": "probe"}),
            "O": ("Invoice %s is on its way" % number, {}),
            "I": (invoice, {"identity": False}), "T": (invoice, {"thread": False}),
            "K": (corrected, {}), "k": (corrected, {"hidden": "app"}), "V": (corrected, {}),
            "L": (corrected, {"hidden": "probe"}),
            "M": (reminder, {}), "m": (reminder, {"hidden": "app"}), "r": (reminder + ", Renamed", {}),
            "t": (reminder, {"thread": "another"}), "u": (reminder, {}), "e": (reminder, {}),
            "B": (reminder, {}), "w": (reminder, {"hidden": "app"}), "n": (reminder, {}),
            "C": (copy, {}), "c": (copy, {"hidden": "app"}), "q": (copy + ", Renamed", {}),
        }[kind]
        hold(mid, number, given[0], second + (0.25 if kind == "F" else 0), **given[1])
        if kind in "UVu":
            del messages[mid]["message"]["internalDate"]
        if kind in "Bw":
            hold(mid + "twin", number, given[0], second + 60)
        if kind == "n":
            hold(mid + "bare", number, "", second + 60, labels=None)
        if kind == "e":
            failures["after:%d " % (second - 600)] = 500
        if kind in "AL":
            messages[mid]["message"]["internalDate"] = messages["m1"]["message"]["internalDate"]
json.dump({"messages": messages, "failures": failures}, open(out, "w"))
PY
}

LISTS=(--ovation 1201,1202 --not-sent 1220,1221,1222)

# The build every case below runs on. A probe that does not build answers 3 to everything,
# so it is its own failure here rather than a reason the cases below were right.
mailbox "$WORK/met.json" 1201:S+D 1202:S
MET_OUT="$(probe_on "$WORK/met.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; MET_STATUS=$?
check "every mark met on two of Ovation's own sends, three that never went and a draft is 0" "$MET_STATUS" "0" \
    "$MET_OUT"
[ "$MET_STATUS" = "0" ] || head -n 20 <<< "$MET_OUT" | sed 's/^/        /'
check "and it names the commit it was built from (1 = yes)" \
    "$(grep -c '^Probe built from commit ' <<< "$MET_OUT")" "1"
check "and each number given is read (of 5)" \
    "$(grep -c -E '^[A-Z ]+ [0-9]+: [0-9]+ messages name it$' <<< "$MET_OUT")" "5"
check "and each first send is found again by the app's own search (of 2)" \
    "$(grep -c -E '^SENT BY OVATION [0-9]+: first sends in Sent 1, found again by the app.s own search: m[0-9]+$' <<< "$MET_OUT")" "2"
check "a sent message is taken as sent, and a draft worded the same is not (sent:draft)" \
    "$(grep -c 'taken as sent yes, worded as a first send$' <<< "$MET_OUT"):$(grep -c 'taken as sent no, worded as a first send$' <<< "$MET_OUT")" "2:1"
check "and that each carried its thread and its Message-ID is a mark it met (1 = yes)" \
    "$(grep -c '^  Reply details present: met (sent with no thread or no Message-ID: none)$' <<< "$MET_OUT")" "1"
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
check "no Gmail sign in that can read mail is 3" "$NO_SIGN_IN_STATUS" "3" "$NO_SIGN_IN"
check "and it says the next Send signs in again (1 = yes)" \
    "$(grep -c 'The next Send from Ovation asks you to sign in to Google again' <<< "$NO_SIGN_IN")" "1"
mailbox "$WORK/unreachable-partway.json" 1201:S+D 1202:X
PARTWAY="$(judge_on "$WORK/unreachable-partway.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; PARTWAY_STATUS=$?
check "a Gmail that stops answering partway is 3" "$PARTWAY_STATUS" "3" "$PARTWAY"
check "and it prints no marks and no result (0 = none)" "$(grep -c -E '^Marks|^Result' <<< "$PARTWAY")" "0"
mailbox "$WORK/gmail-error.json" 1201:S 1202:E
check_exit "a Gmail answering with an error is 3" 3 judge_on "$WORK/gmail-error.json" ${LISTS[@]+"${LISTS[@]}"}
mailbox "$WORK/gmail-garbled.json" 1201:S 1202:G
GARBLED="$(judge_on "$WORK/gmail-garbled.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; GARBLED_STATUS=$?
check "a Gmail whose list of messages cannot be read is 3, and is not called one that could not be reached" \
    "$GARBLED_STATUS:$(grep -c "Gmail's answer could not be read" <<< "$GARBLED"):$(grep -c 'could not be reached' <<< "$GARBLED")" "3:1:0" \
    "$GARBLED"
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
check "a probe that does not build is 3" "$BROKEN_STATUS" "3" "$BROKEN"
check "and it says the probe did not build (1 = yes)" "$(grep -c 'the probe did not build' <<< "$BROKEN")" "1"

# 1: a mark missed.
mailbox "$WORK/missed.json" 1201:S+D 1202:D
check_exit "an invoice Ovation sent with only a draft found is 1" 1 judge_on "$WORK/missed.json" ${LISTS[@]+"${LISTS[@]}"}
for spec in "s an invoice whose own email the app's search does not find" \
            "P an invoice whose email carries no PDF of its own name" \
            "O an invoice whose email goes by a subject Ovation would not have written"; do
    read -r candidates what <<< "$spec"
    mailbox "$WORK/missed-$candidates.json" 1201:S+D "1202:$candidates"
    MISSED="$(judge_on "$WORK/missed-$candidates.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; MISSED_STATUS=$?
    check "$what is 1, and named" "$MISSED_STATUS:$(grep -c '^  Found: MISSED (missed: 1202)$' <<< "$MISSED")" "1:1" \
        "$MISSED"
done
for spec in "S a known not sent invoice with an email Ovation could have sent" \
            "A a known not sent invoice whose search takes an email the probe did not see"; do
    read -r candidates what <<< "$spec"
    mailbox "$WORK/false-positive-$candidates.json" 1201:S+D 1202:S "1221:$candidates"
    FALSE_POSITIVE="$(judge_on "$WORK/false-positive-$candidates.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"
    FALSE_POSITIVE_STATUS=$?
    check "$what is 1, and named" \
        "$FALSE_POSITIVE_STATUS:$(grep -c '^  No false positives: MISSED (taken for a send that never went: 1221)$' <<< "$FALSE_POSITIVE")" "1:1" \
        "$FALSE_POSITIVE"
done
mailbox "$WORK/note.json" 1201:S+D 1202:S 1221:P+O
PASS_DOMAIN="$WORK/defaults/note"
check_exit "a note typed by hand naming an invoice that never went is taken for nothing, and is 0" 0 \
    judge_on "$WORK/note.json" ${LISTS[@]+"${LISTS[@]}"}
unset PASS_DOMAIN
for spec in "I an email with no Message-ID" "T an email with no thread"; do
    read -r candidates what <<< "$spec"
    mailbox "$WORK/details-$candidates.json" 1201:S+D "1202:$candidates"
    DETAILS="$(judge_on "$WORK/details-$candidates.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; DETAILS_STATUS=$?
    check "$what, which a reminder could not reply to, is 1, and named" \
        "$DETAILS_STATUS:$(grep -c '^  Reply details present: MISSED (sent with no thread or no Message-ID: m3)$' <<< "$DETAILS")" "1:1" \
        "$DETAILS"
done
mailbox "$WORK/unlabelled.json" 1201:S+D 1202:S+N
UNLABELLED="$(judge_on "$WORK/unlabelled.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; UNLABELLED_STATUS=$?
check "a candidate with no labelIds is 1" "$UNLABELLED_STATUS" "1" "$UNLABELLED"
check "and it is reported by id (1 = yes)" "$(grep -c 'Labels present: MISSED (without labelIds: m4)' <<< "$UNLABELLED")" "1"
# THE APP COUNTS A SENT MESSAGE ONLY BY WHO IT WAS ADDRESSED TO, so a mailbox that returns
# sent messages without their recipient headers is one the app records nothing from. A sent
# message beside it that does carry them must not hide that.
mailbox "$WORK/no-recipients.json" 1201:S+D 1202:S+R
NO_RECIPIENTS="$(judge_on "$WORK/no-recipients.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; NO_RECIPIENTS_STATUS=$?
check "a sent message with no recipient that can be read is 1" "$NO_RECIPIENTS_STATUS" "1" "$NO_RECIPIENTS"
check "and it is reported by id (1 = yes)" \
    "$(grep -c 'Recipients present: MISSED (sent with no recipient it could read: m4)' <<< "$NO_RECIPIENTS")" "1"
check "and says why it was not found again (1 = yes)" \
    "$(grep -c '^  message m4: not found again, because it carries no recipient that can be read$' <<< "$NO_RECIPIENTS")" "1"

mailbox "$WORK/undated.json" 1201:S+D 1202:U
UNDATED="$(judge_on "$WORK/undated.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1)"; UNDATED_STATUS=$?
check "a sent message the app could not date is not found, and is 1" \
    "$UNDATED_STATUS:$(grep -c '^  Found: MISSED (missed: 1202)$' <<< "$UNDATED")" "1:1" "$UNDATED"
mailbox "$WORK/busy.json" 1201:S+D 1202:S+S+S+S+S+S+S+S+S+S+S
PASS_DOMAIN="$WORK/defaults/busy"
check_exit "an invoice sent more often than one look reads is still found, each send at its own time, and is 0" 0 \
    judge_on "$WORK/busy.json" ${LISTS[@]+"${LISTS[@]}"}
unset PASS_DOMAIN
mailbox "$WORK/correction-undated.json" 1201:S+D 1202:S 1230:S+V
check "a correction the app could not date is not found (1 = yes)" \
    "$(judge_on "$WORK/correction-undated.json" ${LISTS[@]+"${LISTS[@]}"} --corrected 1230 2>&1 \
        | grep -c '^  Correction found: MISSED (missed: 1230)$')" "1"

check "messages dated to the whole second are counted as such (1 = yes)" \
    "$(grep -c '^  sent messages Gmail dated to a fraction of a second: 0 of 2$' <<< "$MET_OUT")" "1"
mailbox "$WORK/fraction.json" 1201:S+D 1202:F
check "and one dated to a fraction of it is counted (1 = yes)" \
    "$(judge_on "$WORK/fraction.json" ${LISTS[@]+"${LISTS[@]}"} 2>&1 \
        | grep -c '^  sent messages Gmail dated to a fraction of a second: 1 of 2$')" "1"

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
    "$FULL_STATUS:$(grep -c '^Recorded the pass for first sends where Ovation reads it' <<< "$FULL_OUT")" "0:1" \
    "$FULL_OUT"
check "and only that kind has a pass, the others said to be not measured (kinds:said)" \
    "$(passes "$WORK/defaults/full"):$(grep -c '^Not measured: ' <<< "$FULL_OUT")" "first-send:3"
check "and the pass names the marks it was judged against, and when" \
    "$(pass_for "$WORK/defaults/full" first-send \
        | python3 -c 'import json,re,sys; p=json.load(sys.stdin); print(" ".join(p["marks"]), bool(re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", p["passedAt"])))')" \
    "drafts-refused drafts-seen enough-cases found kinds-told-apart labels-present no-false-positives recipients-present reply-details-present True"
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

CORRECTED=(--corrected 1230)
mailbox "$WORK/corrected.json" 1201:S+D 1202:S 1230:S+K
CORRECTED_OUT="$(PASS_DOMAIN="$WORK/defaults/corrected" judge_on "$WORK/corrected.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CORRECTED_STATUS=$?
check "every mark met with a corrected invoice given is 0, and records first sends and corrections" \
    "$CORRECTED_STATUS:$(passes "$WORK/defaults/corrected")" "0:first-send correction" "$CORRECTED_OUT"
check "and the correction is found again, and told apart from the first send (of 2)" \
    "$(grep -c -E '^  (Correction found|Kinds told apart): met ' <<< "$CORRECTED_OUT")" "2"

mailbox "$WORK/correction-missed.json" 1201:S+D 1202:S 1230:S+k
CORRECTION_MISSED="$(PASS_DOMAIN="$WORK/defaults/correction-missed" judge_on "$WORK/correction-missed.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CORRECTION_MISSED_STATUS=$?
check "a correction the app's search does not find is 1, and records nothing" \
    "$CORRECTION_MISSED_STATUS:$(passes "$WORK/defaults/correction-missed")" "1:" "$CORRECTION_MISSED"
check "and it names the number (1 = yes)" \
    "$(grep -c '^  Correction found: MISSED (missed: 1230)$' <<< "$CORRECTION_MISSED")" "1"

mailbox "$WORK/correction-confused.json" 1201:S+D 1202:S 1230:S+K 1201:L
CONFUSED="$(PASS_DOMAIN="$WORK/defaults/correction-confused" judge_on "$WORK/correction-confused.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CONFUSED_STATUS=$?
check "an invoice never corrected, on which a correction is found, is 1, and records nothing" \
    "$CONFUSED_STATUS:$(passes "$WORK/defaults/correction-confused")" "1:" "$CONFUSED"
check "and it names the number (1 = yes)" \
    "$(grep -c '^  Kinds told apart: MISSED (an email taken for one of another kind: 1201)$' <<< "$CONFUSED")" "1"
mailbox "$WORK/corrections-alike.json" 1201:S+D 1202:S 1230:S+K 1201:L+L
CONFUSED="$(PASS_DOMAIN="$WORK/defaults/corrections-alike" judge_on "$WORK/corrections-alike.json" \
    ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}" 2>&1)"
CONFUSED_STATUS=$?
check "one on which either of two emails could be a correction is 1 too, and records nothing" \
    "$CONFUSED_STATUS:$(passes "$WORK/defaults/corrections-alike"):$(grep -c '^  Kinds told apart: MISSED (an email taken for one of another kind: 1201)$' <<< "$CONFUSED")" "1::1" \
    "$CONFUSED"
check_exit "a corrected invoice also given as one never corrected is 4" 4 \
    judge --ovation 1201 --not-sent "" --corrected 1201
check_exit "--corrected given twice is 4" 4 judge --ovation 1201 --not-sent "" --corrected 1230 --corrected 1231
mailbox "$WORK/correction-unreachable.json" 1201:S+D 1202:S 1230:X
check_exit "a Gmail that cannot be reached for a corrected invoice is 3" 3 \
    judge_on "$WORK/correction-unreachable.json" ${LISTS[@]+"${LISTS[@]}"} "${CORRECTED[@]}"

mailbox "$WORK/resends.json" 1201:S+D+M 1202:S+C
RESENDS_OUT="$(PASS_DOMAIN="$WORK/defaults/resends" judge_on "$WORK/resends.json" \
    ${LISTS[@]+"${LISTS[@]}"} --reminded 1201 --copied 1202 2>&1)"
RESENDS_STATUS=$?
check "every mark met with a reminder and a copy given is 0, and records a pass for each" \
    "$RESENDS_STATUS:$(passes "$WORK/defaults/resends")" "0:first-send reminder copy" "$RESENDS_OUT"
check "and each says which message its own search found again (of 2)" \
    "$(grep -c -E '^(REMINDED|COPIED) BY OVATION [0-9]+: (reminders|copies) in Sent 1, found again by the app.s own search: m[0-9]+$' <<< "$RESENDS_OUT")" "2"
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
mailbox "$WORK/resend-crowded.json" 1201:S+D 1202:S "1203:S+$(printf 'D+%.0s' {1..50})M"
CUT_SHORT="$(judge_on "$WORK/resend-crowded.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203 2>&1)"; CUT_SHORT_STATUS=$?
check "a reminder whose invoice's own send is past the messages the probe reads is unmeasured, and says the list was cut short" \
    "$CUT_SHORT_STATUS:$(grep -c '^  Reminder found: UNMEASURED (not judged: 1203, whose list of messages was cut short)$' <<< "$CUT_SHORT")" "2:1" \
    "$CUT_SHORT"
mailbox "$WORK/resend-unread.json" 1201:S+D 1202:S "1203:M+S+$(printf 'D+%.0s' {1..49})D"
PASS_DOMAIN="$WORK/defaults/unread"
UNREAD="$(judge_on "$WORK/resend-unread.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203 2>&1)"; UNREAD_STATUS=$?
check "a reminder itself past the messages the probe reads is unmeasured, never missed, and records no pass for reminders" \
    "$UNREAD_STATUS:$(grep -c '^REMINDED BY OVATION 1203: reminders in Sent 0,' <<< "$UNREAD"):$(grep -c '^  Reminder found: UNMEASURED (not judged: 1203, whose list of messages was cut short)$' <<< "$UNREAD"):$(passes "$PASS_DOMAIN")" "2:1:1:" \
    "$UNREAD"
unset PASS_DOMAIN
mailbox "$WORK/resend-alone.json" 1201:S+D 1202:S 1203:M
ALONE="$(judge_on "$WORK/resend-alone.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203 2>&1)"; ALONE_STATUS=$?
check "a reminder with no earlier send of its invoice to compare it with is unmeasured, and says so" \
    "$ALONE_STATUS:$(grep -c '^  Reminder found: UNMEASURED (not judged: 1203, with no earlier send to compare it with)$' <<< "$ALONE")" "2:1" \
    "$ALONE"
mailbox "$WORK/resend-one-alone.json" 1201:S+D 1202:S 1203:M+S+M
PASS_DOMAIN="$WORK/defaults/one-alone"
ONE_ALONE="$(judge_on "$WORK/resend-one-alone.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203 2>&1)"; ONE_ALONE_STATUS=$?
check "a reminder found again beside one with nothing to compare it with is unmeasured, and records no pass for reminders" \
    "$ONE_ALONE_STATUS:$(grep -c '^  Reminder found: UNMEASURED (not judged: 1203, with no earlier send to compare it with)$' <<< "$ONE_ALONE"):$(passes "$PASS_DOMAIN")" "2:1:" \
    "$ONE_ALONE"
mailbox "$WORK/resend-one-missed.json" 1201:S+D 1202:S 1203:M+S+m
check "and a miss beside one with nothing to compare it with is still a miss, and records nothing" \
    "$(status_or_words 1 judge_on "$WORK/resend-one-missed.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1203):$(passes "$PASS_DOMAIN")" "1:"
unset PASS_DOMAIN
check "a run says what it took from the messages themselves (1 = yes)" \
    "$(grep -c '^  who each email went to, when it began, .*: taken from the message itself, so not checked against what Ovation holds$' \
        <<< "$RESENDS_OUT")" "1"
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
for held in mailbox["messages"].values():
    message = held["message"]
    message["snippet"] = "Invoice for Zzyzx Fictional Ensemble"
    for header in message["payload"]["headers"]:
        if header["name"] == "To":
            header["value"] = "someone@zzyzxfictional.example"
        if header["name"] == "Subject":
            header["value"] += ", Zzyzx Fictional Ensemble"
json.dump(mailbox, open(sys.argv[2], "w"))
PY
LEAKY="$(judge_on "$WORK/leaky.json" ${LISTS[@]+"${LISTS[@]}"} --reminded 1201 --copied 1202 2>&1)"
check "a message carrying a client's name prints none of it (0 = none)" \
    "$(grep -c -i 'zzyzx' <<< "$LEAKY")" "0"
check "and the run reached every message and found all four again, so the case measured something (10:4)" \
    "$(grep -c '^  message m[0-9]*: labelIds ' <<< "$LEAKY"):$(grep -c 'found again by the app.s own search: m' <<< "$LEAKY")" "10:4"

harness_end
