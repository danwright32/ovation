#!/bin/bash
# Whether the backstage release watch can tell apart the four things the pin can be.
#
# ovation#576. project.yml pins backstage to one exact version, and an exact pin
# never looks for a newer one, so 0.4.0 and 0.5.0 were both published while this
# app went on building 0.3.0 and nothing said so. Moving the pin stays a person's
# decision, because a new version must arrive with this app's own suite run
# against it; noticing that one EXISTS is what scripts/check-backstage-release.sh
# does, daily, from .github/workflows/backstage-release.yml.
#
# Every case drives the script against a staged project.yml and a stub for the
# tag listing, because a suite that could only pass by reaching GitHub would be
# asserting about what backstage published this week rather than about this
# script (L2, L291). Each is also given a staged Package.swift for the measure-sent-match
# probe, agreeing with the staged pin unless the case is about the two differing
# (ovation#1081). The one exception reads the REAL project.yml and the REAL probe
# Package.swift, and checks the pin against the version Package.resolved commits,
# which is a second source rather than the pin agreeing with itself (L70).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "backstage release watch tests" 73

TARGET="scripts/check-backstage-release.sh"
require_target "$TARGET"
harness_temp_dir WORK

# A SPEC IN THE SHAPE project.yml HAS, with ViewInspector's exact pin FIRST and
# deliberately different, so a reader that took the first exactVersion in the
# file would report the wrong package's version and be caught (L237).
spec_pinning() {
    # spec_pinning <file> <pin line for backstage>
    cat > "$WORK/$1" <<EOF
name: Ovation
packages:
  ViewInspector:
    url: https://github.com/nalexn/ViewInspector
    exactVersion: "9.9.9"
  # a comment inside the block, as the real one carries
  BackstageGoogle:
    url: https://github.com/danwright32/backstage
    $2
options:
  bundleIdPrefix: com.danwright
EOF
    printf '%s' "$WORK/$1"
}
SPEC="$(spec_pinning spec.yml 'exactVersion: "0.5.0"')"

# THE PROBE'S MANIFEST in the shape scripts/measure-sent-match/Package.swift has, with
# another package's exact pin FIRST and deliberately different, for the same reason as
# the spec's ViewInspector (L237).
manifest_pinning() {
    # manifest_pinning <file> <the argument that follows backstage's url>
    cat > "$WORK/$1" <<EOF
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "MeasureSentMatch",
    dependencies: [
        .package(url: "https://github.com/example/other", exact: "9.9.9"),
        // a comment mentioning exact: "1.1.1" is not a pin
        .package(url: "https://github.com/danwright32/backstage", $2),
    ]
)
EOF
    printf '%s' "$WORK/$1"
}
# The manifest that agrees with whatever the case's spec pins.
matching_manifest() {
    local pin
    pin="$(sed -nE 's/^[[:space:]]*exactVersion:[[:space:]]*"?([0-9.]+)"?[[:space:]]*$/\1/p' "$1" 2>/dev/null | tail -n 1)"
    manifest_pinning manifest-matching.swift "exact: \"${pin:-0.0.0}\""
}

# THE STUB LISTING prints what git ls-remote --tags prints, from a staged file,
# and fails the first N calls when told to, so a retry can be driven (ovation#380).
TAGS="$WORK/tags"
FAILS_LEFT="$WORK/fails-left"
CALLS="$WORK/calls"
cat > "$WORK/list" <<SH
#!/bin/bash
echo call >> "$CALLS"
left="\$(cat "$FAILS_LEFT" 2>/dev/null || echo 0)"
if [ "\$left" -gt 0 ]; then
    echo \$((left - 1)) > "$FAILS_LEFT"
    echo "remote: Repository not found." >&2
    echo "fatal: repository 'https://x-access-token:ghs_FAKE0123456789abcdefFAKE@github.com/danwright32/backstage/' not found" >&2
    echo "trace: AUTHORIZATION: basic eC1hY2Nlc3MtdG9rZW46RkFLRWhlYWRlcg==" >&2
    echo "token in passing: \${BACKSTAGE_READ_TOKEN:-}" >&2
    exit 1
fi
[ -f "$TAGS" ] || exit 1
cat "$TAGS"
SH
chmod +x "$WORK/list"
tags_are() {
    : > "$TAGS"
    local t
    for t in "$@"; do printf '0123456789abcdef0123456789abcdef01234567\trefs/tags/%s\n' "$t" >> "$TAGS"; done
}

SLEPT="$WORK/slept"
cat > "$WORK/sleep" <<'SH'
#!/bin/bash
echo "$1" >> "$OVATION_TEST_SLEPT"
SH
chmod +x "$WORK/sleep"
export OVATION_TEST_SLEPT="$SLEPT"

run_watch() {
    rm -f "$SLEPT" "$CALLS"
    OVATION_PROJECT_SPEC="${SPEC_OVERRIDE:-$SPEC}" \
    OVATION_SENT_MATCH_MANIFEST="${MANIFEST_OVERRIDE:-$(matching_manifest "${SPEC_OVERRIDE:-$SPEC}")}" \
    OVATION_BACKSTAGE_TAGS_COMMAND="$WORK/list" \
    OVATION_BACKSTAGE_FETCH_SLEEP="$WORK/sleep" \
        "./$TARGET" 2>&1
}
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }
count_of() { grep -c . "$1" 2>/dev/null || echo 0; }

# 1. THE PIN IS THE NEWEST RELEASE. The healthy day still SAYS what it compared,
#    because a check whose success prints nothing cannot be told from one that
#    did not run (L98).
tags_are 0.1.0 0.3.0 0.5.0
OUT="$(run_watch)"; ST=$?
check "a pin that is the newest release is the healthy outcome" "$ST" "0" "$OUT"
check "and it names the version it compared" "$(says "$OUT" "0.5.0")" "yes"
check "and it read backstage's pin, not the first exact pin in the file" "$(says "$OUT" "9.9.9")" "no"

# 2. A NEWER RELEASE EXISTS, which is the finding. It names every release past
#    the pin, because each one's notes are what somebody has to read before moving.
SPEC_OVERRIDE="$(spec_pinning spec-old.yml 'exactVersion: "0.3.0"')"
tags_are 0.1.0 0.3.0 0.4.0 0.5.0
OUT="$(run_watch)"; ST=$?
check "a newer release than the pin is its own outcome" "$ST" "3" "$OUT"
check "and it names the newest" "$(says "$OUT" "0.5.0")" "yes"
check "and every release in between, whose notes also have to be read" "$(says "$OUT" "0.4.0")" "yes"
check "and the version pinned now, so the finding is a comparison" "$(says "$OUT" "0.3.0")" "yes"
check "and it does not list a release older than the pin as news" "$(says "$OUT" "0.1.0")" "no"
unset SPEC_OVERRIDE

# 3. VERSIONS COMPARE AS NUMBERS. 0.10.0 is newer than 0.9.0 and sorts earlier as
#    text, so a string comparison would report the healthy day for ever.
SPEC_OVERRIDE="$(spec_pinning spec-nine.yml 'exactVersion: "0.9.0"')"
tags_are 0.9.0 0.10.0
OUT="$(run_watch)"; ST=$?
check "0.10.0 is newer than 0.9.0" "$ST" "3" "$OUT"
unset SPEC_OVERRIDE

# 4. ONLY RELEASE VERSIONS COUNT. A pre-release or any other tag is not a
#    release to move to, and it must neither fire the finding nor break the read.
tags_are 0.5.0 0.6.0-rc1 nightly
OUT="$(run_watch)"; ST=$?
check "a pre-release or a stray tag is not a newer release" "$ST" "0" "$OUT"

# 5. AN ANNOTATED TAG IS LISTED TWICE, once peeled with ^{}. It is the same
#    release, read as a version, not a second one and not an unreadable one.
: > "$TAGS"
printf 'aaaa\trefs/tags/0.5.0\nbbbb\trefs/tags/0.6.0\ncccc\trefs/tags/0.6.0^{}\n' >> "$TAGS"
OUT="$(run_watch)"; ST=$?
check "a peeled annotated tag is read as its version" "$ST" "3" "$OUT"
check "and listed once, not twice" "$(grep -c 'releases/tag/0\.6\.0' <<< "$OUT")" "1"

# 6. THE PINNED VERSION IS NOT A PUBLISHED TAG. A fresh checkout cannot resolve
#    it, so this is not an upgrade going spare and it is not reported as one: it
#    refuses, and takes precedence over a newer release also being there (L11).
SPEC_OVERRIDE="$(spec_pinning spec-gone.yml 'exactVersion: "0.4.1"')"
tags_are 0.4.0 0.5.0
OUT="$(run_watch)"; ST=$?
check "a pin that names no published tag refuses" "$ST" "1" "$OUT"
check "and it says the pinned version is not there" "$(says "$OUT" "0.4.1")" "yes"
unset SPEC_OVERRIDE

# 7. THE LISTING CANNOT BE READ. Never the healthy day: a fetch that failed is
#    not backstage having published nothing (L98). It tries three times first,
#    through an injectable sleep, so one dropped request is not an outage (L524).
tags_are 0.5.0
echo 99 > "$FAILS_LEFT"
OUT="$(run_watch)"; ST=$?
check "a listing that cannot be read is CANNOT MEASURE" "$ST" "2" "$OUT"
check "after three attempts" "$(count_of "$CALLS")" "3"
check "with a wait between them and none after the last" "$(count_of "$SLEPT")" "2"
check "and it says how many attempts it made" "$(says "$OUT" "3 attempts")" "yes"

# 7b. WHAT THE LISTING SAID IS SHOWN, WITH EVERY CREDENTIAL MASKED (ovation#660).
#     The listing's error stream was discarded, so the watcher failed every run
#     for a week saying only that it could not list, and the cause had to be
#     inferred. The log is public, so the token in a rewritten URL, an
#     Authorization header and the token's own value are each masked (L222).
echo 99 > "$FAILS_LEFT"
OUT="$(BACKSTAGE_READ_TOKEN=plainTokenValue42xyz run_watch)"; ST=$?
check "a failed listing shows what it said" "$(says "$OUT" "Repository not found")" "yes"
check "and the repository it was refused" "$(says "$OUT" "github.com/danwright32/backstage")" "yes"
check "but not the token inside a rewritten URL" "$(says "$OUT" "ghs_FAKE0123456789abcdefFAKE")" "no"
check "nor an Authorization header's value" "$(says "$OUT" "eC1hY2Nlc3MtdG9rZW46RkFLRWhlYWRlcg")" "no"
check "nor the read token's own value wherever it appears" "$(says "$OUT" "plainTokenValue42xyz")" "no"
check "and it is still CANNOT MEASURE" "$ST" "2" "$OUT"
rm -f "$FAILS_LEFT"

# 8. ONE FAILED ATTEMPT THEN A GOOD ONE is the healthy answer, read on the retry.
echo 1 > "$FAILS_LEFT"
OUT="$(run_watch)"; ST=$?
check "a listing that fails once and then answers is judged on the answer" "$ST" "0" "$OUT"
check "on the second attempt" "$(count_of "$CALLS")" "2"
rm -f "$FAILS_LEFT"

# 9. A LISTING THAT ANSWERS WITH NO RELEASE AT ALL. A repository holding no
#    version tag is not one whose newest release is the pin.
tags_are nightly 0.6.0-rc1
OUT="$(run_watch)"; ST=$?
check "a listing holding no release version is CANNOT MEASURE" "$ST" "2" "$OUT"

# 10. THE PIN CANNOT BE READ, three ways, each CANNOT MEASURE rather than a guess.
SPEC_OVERRIDE="$WORK/absent.yml"
OUT="$(run_watch)"; ST=$?
check "no project.yml is CANNOT MEASURE" "$ST" "2" "$OUT"
SPEC_OVERRIDE="$(spec_pinning spec-range.yml 'from: "0.3.0"')"
OUT="$(run_watch)"; ST=$?
check "a backstage entry with no exact version is CANNOT MEASURE" "$ST" "2" "$OUT"
check "and it says the pin is not exact, rather than guessing from the range" "$(says "$OUT" "exactVersion")" "yes"
cat > "$WORK/spec-none.yml" <<'EOF'
packages:
  ViewInspector:
    url: https://github.com/nalexn/ViewInspector
    exactVersion: "9.9.9"
EOF
SPEC_OVERRIDE="$WORK/spec-none.yml"
OUT="$(run_watch)"; ST=$?
check "a project.yml with no backstage entry is CANNOT MEASURE" "$ST" "2" "$OUT"
unset SPEC_OVERRIDE

# 11. IT READS AND CHANGES NOTHING, whatever it found (L206).
SPEC_OVERRIDE="$(spec_pinning spec-ro.yml 'exactVersion: "0.3.0"')"
BEFORE="$(cat "$SPEC_OVERRIDE")"
tags_are 0.3.0 0.5.0
run_watch > /dev/null
check "a run that found a newer release did not edit the pin" "$(cat "$SPEC_OVERRIDE")" "$BEFORE"
unset SPEC_OVERRIDE

# 12. THE REAL project.yml IS READABLE, and what it reads is the version the
#     committed Package.resolved records for backstage, a second source (L70).
RESOLVED="Ovation.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
RESOLVED_VERSION="$(python3 -c 'import json,sys; print(next(p["state"]["version"] for p in json.load(open(sys.argv[1]))["pins"] if p["identity"] == "backstage"))' "$RESOLVED" 2>/dev/null)"
tags_are "$RESOLVED_VERSION"
OUT="$(SPEC_OVERRIDE="$PWD/project.yml" MANIFEST_OVERRIDE="$PWD/scripts/measure-sent-match/Package.swift" run_watch)"; ST=$?
check "the real project.yml pins the version Package.resolved records, and it is read" \
    "$ST:$(says "$OUT" "$RESOLVED_VERSION")" "0:yes" "$OUT"
check "and the real probe manifest agrees with it, so the two pins match today" \
    "$(says "$OUT" "measure-sent-match")" "yes"

# 12b. THE DEFAULT LISTING IGNORES A CREDENTIAL THE CHECKOUT PERSISTED
#      (ovation#660). actions/checkout leaves the workflow's own GITHUB_TOKEN in
#      the checkout's git config as an http extraheader, and git sends that header
#      in place of the BACKSTAGE_READ_TOKEN the URL rewrite carries, so every
#      listing run from inside the checkout was refused (reproduced on Dan's Mac
#      2026-10-08). The real git cannot reach github.com from a suite (L2), so a
#      stand in for it answers as github.com did: it resolves the header with the
#      REAL git, from the -c options it was handed and the directory it runs in,
#      and refuses when one would be sent.
REAL_GIT="$(command -v git)"
mkdir -p "$WORK/fakebin" "$WORK/checkout"
"$REAL_GIT" init -q "$WORK/checkout"
"$REAL_GIT" -C "$WORK/checkout" config --local http.https://github.com/.extraheader "AUTHORIZATION: basic d29ya2Zsb3ctdG9rZW4="
cat > "$WORK/fakebin/git" <<'SH'
#!/bin/bash
cfg=()
while [ "$#" -gt 0 ]; do
    case "$1" in
        -c) cfg+=(-c "$2"); shift 2 ;;
        ls-remote) break ;;
        *) shift ;;
    esac
done
echo "ls-remote" >> "$OVATION_TEST_GIT_CALLS"
header="$("$OVATION_TEST_REAL_GIT" ${cfg[@]+"${cfg[@]}"} config --get-all http.https://github.com/.extraheader | tail -n 1)"
if [ -n "$header" ]; then
    echo "remote: Repository not found." >&2
    echo "fatal: repository 'https://github.com/danwright32/backstage/' not found" >&2
    exit 128
fi
cat "$OVATION_TEST_TAGS"
SH
chmod +x "$WORK/fakebin/git"
tags_are 0.5.0
listed_from_checkout() {
    rm -f "$WORK/git-calls"
    (cd "$WORK/checkout" && PATH="$WORK/fakebin:$PATH" \
        OVATION_TEST_REAL_GIT="$REAL_GIT" OVATION_TEST_TAGS="$TAGS" OVATION_TEST_GIT_CALLS="$WORK/git-calls" \
        OVATION_PROJECT_SPEC="$SPEC" OVATION_SENT_MATCH_MANIFEST="$(matching_manifest "$SPEC")" \
        OVATION_BACKSTAGE_FETCH_SLEEP="$WORK/sleep" \
        "$OLDPWD/$TARGET" 2>&1)
}
OUT="$(listed_from_checkout)"; ST=$?
check "run from a checkout holding a persisted header, the default listing is read" "$ST" "0" "$OUT"
check "and it went through git, so the stand in was really asked" "$(count_of "$WORK/git-calls")" "1"
# THE STAND IN IS SEEN TO REFUSE, or the case above proves nothing (L1, L159):
# the same header, read the way git reads it, with no reset, is refused.
REFUSED_OUT="$(cd "$WORK/checkout" && OVATION_TEST_REAL_GIT="$REAL_GIT" OVATION_TEST_TAGS="$TAGS" \
    OVATION_TEST_GIT_CALLS="$WORK/git-calls" "$WORK/fakebin/git" ls-remote --tags x 2>&1)"; REFUSED_ST=$?
check "and the stand in does refuse a call carrying that header" "$REFUSED_ST" "128" "$REFUSED_OUT"
# Judged by WHY it refused as well as its status, so an unrelated failure of the
# stand in cannot pass for the refusal this case exists to show (L140).
check "and it refuses for the reason git gives a token that cannot see the repository" \
    "$(grep -c "Repository not found" <<< "$REFUSED_OUT")" "1"

harness_clock LISTING_CLOCK
mkdir -p "$WORK/stalledbin"
cat > "$WORK/stalledbin/git" <<'SH'
#!/bin/bash
echo "ls-remote" >> "$OVATION_TEST_GIT_CALLS"
read -r now rest < "$OVATION_CLOCK"
echo "$((now + 1000))" > "$OVATION_CLOCK.moved"; mv "$OVATION_CLOCK.moved" "$OVATION_CLOCK"
exec bash "$OVATION_TEST_STAND_IN_WAIT" until-exists "$OVATION_TEST_NEVER"
SH
chmod +x "$WORK/stalledbin/git"
rm -f "$WORK/git-calls"
OUT="$(PATH="$WORK/stalledbin:$PATH" OVATION_CLOCK="$LISTING_CLOCK" STAND_IN_LOOKS=100 \
    OVATION_TEST_STAND_IN_WAIT="$PWD/scripts/lib/stand-in-wait.sh" OVATION_TEST_NEVER="$WORK/never" \
    OVATION_TEST_GIT_CALLS="$WORK/git-calls" \
    OVATION_PROJECT_SPEC="$SPEC" OVATION_SENT_MATCH_MANIFEST="$(matching_manifest "$SPEC")" \
    OVATION_BACKSTAGE_FETCH_SLEEP="$WORK/sleep" "./$TARGET" 2>&1)"; ST=$?
check "a listing GitHub never answers is CANNOT MEASURE" "$ST" "2" "$OUT"
check "and it is stopped at its time limit, and said to be unanswered rather than refused" \
    "$(says "$OUT" "GITHUB DID NOT ANSWER: git ls-remote"):$(says "$OUT" "GAVE UP")" "yes:no"
check "and it did not get as far as calling the pin current" "$(says "$OUT" "is the newest release")" "no"

# 12c. THE WORKFLOW'S CHECKOUT PERSISTS NO CREDENTIAL, so no later step's git
#      call can send the workflow's token where another was meant (ovation#660).
checkout_persists() {
    awk '
        /^      - uses: actions\/checkout@/ { inside = 1; next }
        inside && /^      - / { exit }
        inside && /persist-credentials:[[:space:]]*false/ { found = 1 }
        END { print (found ? "no" : "yes") }
    ' "$1"
}
check "the watcher's checkout persists no credential" \
    "$(checkout_persists .github/workflows/backstage-release.yml)" "no"

# 12d. THE PROBE MEASURES WITH THE BACKSTAGE THE APP SENDS WITH (ovation#1081).
#      scripts/measure-sent-match/Package.swift pins backstage on its own, outside
#      the generated project, so moving project.yml's pin left the probe judging
#      sent mail with the older package until somebody noticed. The two pins
#      differing is REFUSED, naming both, and it is answered before the listing,
#      so it holds on a day the listing cannot be read.
tags_are 0.5.0
MANIFEST_OVERRIDE="$(manifest_pinning manifest-old.swift 'exact: "0.4.0"')"
OUT="$(run_watch)"; ST=$?
check "a probe manifest pinning another version than project.yml is REFUSED" "$ST" "1" "$OUT"
check "and it names the version project.yml pins" "$(says "$OUT" "0.5.0")" "yes"
check "and the version the probe pins" "$(says "$OUT" "0.4.0")" "yes"
check "and it names the probe, so the file to change is known" "$(says "$OUT" "measure-sent-match")" "yes"
check "and it read the backstage line, not another package's pin or a comment's" \
    "$(says "$OUT" "9.9.9")$(says "$OUT" "1.1.1")" "nono"
check "and it is answered before the listing, which was never asked" "$(count_of "$CALLS")" "0"
MANIFEST_OVERRIDE="$(manifest_pinning manifest-ahead.swift 'exact: "0.6.0"')"
OUT="$(run_watch)"; ST=$?
check "a probe manifest AHEAD of project.yml is refused as well" "$ST" "1" "$OUT"
MANIFEST_OVERRIDE="$(manifest_pinning manifest-same.swift 'exact: "0.5.0"')"
OUT="$(run_watch)"; ST=$?
check "the same pin in both is the healthy outcome" "$ST" "0" "$OUT"
check "and it says the probe agrees, so a pass is not silence" "$(says "$OUT" "measure-sent-match")" "yes"
MANIFEST_OVERRIDE="$(manifest_pinning manifest-trailing.swift 'exact: "0.5.0"), // was exact: "0.4.0"')"
OUT="$(run_watch)"; ST=$?
check "a trailing comment quoting another version on the backstage line is not the pin" "$ST" "0" "$OUT"
{ printf '/*\n.package(url: "https://github.com/danwright32/backstage", exact: "0.5.0"),\n*/\n'
  cat "$(manifest_pinning manifest-old.swift 'exact: "0.4.0"')"; } > "$WORK/manifest-blocked.swift"
MANIFEST_OVERRIDE="$WORK/manifest-blocked.swift"
OUT="$(run_watch)"; ST=$?
check "a pin in a block comment is not the pin, so one that differs below it is still refused (ovation#957)" "$ST" "1" "$OUT"
MANIFEST_OVERRIDE="$(manifest_pinning manifest-range.swift 'from: "0.5.0"')"
OUT="$(run_watch)"; ST=$?
check "a probe manifest with no exact version is CANNOT MEASURE" "$ST" "2" "$OUT"
MANIFEST_OVERRIDE="$WORK/no-manifest.swift"
OUT="$(run_watch)"; ST=$?
check "and so is no manifest at all" "$ST" "2" "$OUT"
printf 'let package = Package(name: "x")\n' > "$WORK/manifest-nobackstage.swift"
MANIFEST_OVERRIDE="$WORK/manifest-nobackstage.swift"
OUT="$(run_watch)"; ST=$?
check "and so is a manifest naming no backstage package" "$ST" "2" "$OUT"
unset MANIFEST_OVERRIDE

# 13. THE WIRING THE REPORTING PATH RUNS THROUGH, as test-check-runner-xcode.sh
#     asserts for its own workflow (ovation#379, L151). Every outcome the check
#     documents is handled by exactly one step, and every step's condition names
#     an outcome that exists.
documented_codes() { grep -oE '^#   [0-9]  ' "$TARGET" | tr -dc '0-9\n' | sort -u; }
COULD_NOT_START=70
named_codes() { grep -oE "outputs\.status [!=]= '[0-9]+'" "$1" | tr -dc '0-9\n' | sort -u; }
times_handled() {
    grep -E "^        if: .*outputs\.status" "$1" | while IFS= read -r line; do
        case "$line" in
            *"== '$2'"*) echo "$2" ;;
            *"!= '$2'"*) ;;
            *"!= '"*) echo "$2" ;;
        esac
    done | grep -c .
}
wiring_gaps() {
    local wf="$1" code
    for code in $(documented_codes) "$COULD_NOT_START"; do
        [ "$(times_handled "$wf" "$code")" -eq 1 ] || echo "outcome $code handled $(times_handled "$wf" "$code") time(s)"
    done
    for code in $(named_codes "$wf"); do
        documented_codes | grep -qx "$code" || echo "condition on $code, which the check never exits with"
    done
}
check "every outcome the check documents is handled by exactly one step of its workflow" \
    "$(wiring_gaps .github/workflows/backstage-release.yml)" ""
sed "s/outputs.status == '3'/outputs.status == '8'/" .github/workflows/backstage-release.yml > "$WORK/broken-wiring.yml"
check "and a workflow whose condition stopped matching an outcome is caught" \
    "$(wiring_gaps "$WORK/broken-wiring.yml" | grep -c .)" "2"
sed "s/if: steps.ask.outputs.status != .*/if: steps.ask.outputs.status == '1' || steps.ask.outputs.status == '2'/" \
    .github/workflows/backstage-release.yml > "$WORK/listed-wiring.yml"
check "and a check that could not start, which no step would hear, is caught" \
    "$(wiring_gaps "$WORK/listed-wiring.yml")" "outcome 70 handled 0 time(s)"
check "and the check documents four outcomes, so the comparison has something to compare" \
    "$(documented_codes | grep -c .)" "4"


# 14. EACH FINDING'S TITLE IS WRITTEN ONCE. report-finding.sh finds the open
#     issue by its exact title, so a close step carrying its own copy that drifted
#     from the filing step's would match nothing and exit 3, which is the ordinary
#     "none was open" state: the finding would stay open for ever with every run
#     green (L41). So each title is one workflow level variable, it is the only
#     place the words appear, and every report-finding call passes one of them.
TITLE_VARS="FINDING_TITLE CANNOT_COMPARE_TITLE"
title_gaps() {
    local wf="$1" var defined words titles
    for var in $TITLE_VARS; do
        defined="$(grep -cE "^  ${var}: " "$wf")"
        [ "$defined" -eq 1 ] || echo "$var defined $defined time(s) at workflow level"
        words="$(sed -nE "s/^  ${var}: (.*)\$/\1/p" "$wf")"
        [ -z "$words" ] || [ "$(grep -cF -- "$words" "$wf")" -eq 1 ] || echo "the words of $var are written more than once"
    done
    titles="$(grep -E -- '--title ' "$wf")"
    [ -n "$titles" ] || echo "no report-finding call passes a title"
    grep -vE -- '--title "\$\{(FINDING_TITLE|CANNOT_COMPARE_TITLE)\}"' <<< "$titles" | grep -q . \
        && echo "a call passes a title other than one of the title variables"
}
check "each finding's title is defined once and every report-finding call passes one" \
    "$(title_gaps .github/workflows/backstage-release.yml)" ""
# The SECOND call only, by awk rather than sed's 0,/re/ address, which BSD sed on
# this Mac does not have and GNU sed on the Linux job does (L434).
awk -v copy='--title "backstage has a release newer than the one Ovation pins"' '
    index($0, "--title \"${FINDING_TITLE}\"") { n++; if (n == 2) sub(/--title "\$\{FINDING_TITLE\}"/, copy) }
    { print }
' .github/workflows/backstage-release.yml > "$WORK/second-copy.yml"
check "and a close step carrying its own copy of the words is caught" \
    "$(title_gaps "$WORK/second-copy.yml" | grep -c .)" "2"

# 15. WHAT EACH OUTCOME FILES AND CLOSES (ovation#660). A comparison that could
#     not be made failed the job and opened nothing, so the watcher was red for a
#     week with nobody told. Now it files its own finding, under its own title
#     because its remedy is in this repository's CI rather than in backstage's
#     release notes (L53), and EVERY outcome that did compare closes it, the
#     newer release one included, or a fixed watcher's finding would stay open
#     until the pin next moved (L269). Read as a table of
#     "<outcomes> <mode> <title>", one row per report-finding call, with the step
#     each call sits in supplying the outcomes.
report_table() {
    awk '
        /^      - / { codes = "" }
        /^        if: / {
            line = $0; codes = ""
            while (match(line, /status == \x27[0-9]\x27/)) {
                codes = codes substr(line, RSTART + 11, 1); line = substr(line, RSTART + RLENGTH)
            }
            if (codes == "" && line ~ /status != /) codes = "other"
        }
        /report-finding\.sh (stands|cleared|recurred)/ {
            mode = $0; sub(/.*report-finding\.sh /, "", mode); sub(/[[:space:]].*/, "", mode)
        }
        /--title "\$\{[A-Z_]+\}"/ {
            var = $0; sub(/.*--title "\$\{/, "", var); sub(/\}".*/, "", var)
            print codes, mode, var
        }
    ' "$1"
}
EXPECTED_TABLE="3 stands FINDING_TITLE
3 cleared CANNOT_COMPARE_TITLE
0 cleared FINDING_TITLE
0 cleared CANNOT_COMPARE_TITLE
other stands CANNOT_COMPARE_TITLE"
check "each outcome files and closes exactly the findings it should" \
    "$(report_table .github/workflows/backstage-release.yml)" "$EXPECTED_TABLE"
sed "/report-finding.sh stands/,/--title/ s/CANNOT_COMPARE_TITLE/FINDING_TITLE/" \
    .github/workflows/backstage-release.yml > "$WORK/misfiled.yml"
check "and a cannot compare step filing under the wrong title is caught" \
    "$(report_table "$WORK/misfiled.yml" | grep -c '^other stands FINDING_TITLE$')" "1"

# 16. THE CANNOT COMPARE STEP, RUN. It is cut out of the workflow and run against
#     a stub reporter, so what it does is asserted rather than what its text
#     contains (L135). It files the finding with its verdict, and still fails the
#     job, because a watcher that could not watch is a red run as well as an
#     issue; a refusal from the reporter fails it with the reporter's own code.
step_script() {
    awk -v want="      - name: $2" '
        $0 == want { inside = 1; next }
        inside && /^      - / { exit }
        inside && /^        run: \|/ { body = 1; next }
        inside && body { print }
    ' "$1" | sed 's/^          //'
}
STEP_DIR="$WORK/step"; mkdir -p "$STEP_DIR/scripts"
cat > "$STEP_DIR/scripts/report-finding.sh" <<'REPORTER'
    for a in "$@"; do printf '%s\n' "$a" >> args.log; done
    exit "${REPORTER_EXIT:?}"
REPORTER
printf 'CANNOT MEASURE: could not list backstage tags.\n' > "$STEP_DIR/verdict.txt"
CANNOT_STEP="Say so when the pin could not be compared"
step_script .github/workflows/backstage-release.yml "$CANNOT_STEP" > "$STEP_DIR/step.sh"
run_cannot_step() {
    : > "$STEP_DIR/args.log"
    (cd "$STEP_DIR" && env GH_TOKEN=unused CANNOT_COMPARE_TITLE="The title" REPORTER_EXIT="$1" \
        bash step.sh > said.txt 2>&1)
    local status=$?
    OUT="$(cat "$STEP_DIR/said.txt")"
    return "$status"
}
check "the cannot compare step is in the workflow, with a script to run" \
    "$(if [ -s "$STEP_DIR/step.sh" ]; then echo yes; else echo no; fi)" "yes"
run_cannot_step 0; ST=$?
check "having filed the finding, it still fails the job" "$ST" "1" "$OUT"
check "and it filed it as a standing finding under its own title" \
    "$(head -n 3 "$STEP_DIR/args.log" | tr '\n' ' ')" "stands --title The title "
check "with its verdict, so it is commented on only when the verdict changes" \
    "$(grep -A1 -x -- '--verdict-file' "$STEP_DIR/args.log" | tail -n 1)" "verdict.txt"
run_cannot_step 5; ST=$?
check "and a refusal from the reporter fails it with the reporter's code" "$ST" "5" "$OUT"

# 17. THE CLOSE STEP CLOSES BOTH, whatever the first close answers. It closes two
#     findings in one script, and a refusal on the first used to exit before the
#     second was asked, leaving the could-not-compare finding open on a day the
#     pin compared fine. Both are asked; the step then fails with the first
#     refusal's code, so a refusal is still a red run.
CLOSE_DIR="$WORK/close"; mkdir -p "$CLOSE_DIR/scripts"
cat > "$CLOSE_DIR/scripts/report-finding.sh" <<'REPORTER'
    title=""; prev=""
    for a in "$@"; do [ "$prev" = "--title" ] && title="$a"; prev="$a"; done
    printf '%s\n' "$title" >> titles.log
    if [ "$title" = "First title" ]; then exit "${FIRST_EXIT:?}"; fi
    exit "${SECOND_EXIT:?}"
REPORTER
printf 'OK: the pin is current.\n' > "$CLOSE_DIR/verdict.txt"
step_script .github/workflows/backstage-release.yml "Close them once the pin is current again" > "$CLOSE_DIR/step.sh"
run_close_step() {
    : > "$CLOSE_DIR/titles.log"
    (cd "$CLOSE_DIR" && env GH_TOKEN=unused FINDING_TITLE="First title" CANNOT_COMPARE_TITLE="Second title" \
        FIRST_EXIT="$1" SECOND_EXIT="$2" bash step.sh > said.txt 2>&1)
    local status=$?
    OUT="$(cat "$CLOSE_DIR/said.txt")"
    return "$status"
}
check "the close step is in the workflow, with a script to run" \
    "$(if [ -s "$CLOSE_DIR/step.sh" ]; then echo yes; else echo no; fi)" "yes"
run_close_step 7 2; ST=$?
check "a refused first close still asks for the second" "$(grep -c -x "Second title" "$CLOSE_DIR/titles.log")" "1"
check "and the step fails with the first refusal's code" "$ST" "7" "$OUT"
run_close_step 3 2; ST=$?
check "with nothing refused, both are asked and the step passes" \
    "$ST $(wc -l < "$CLOSE_DIR/titles.log" | tr -d ' ')" "0 2" "$OUT"

harness_end
