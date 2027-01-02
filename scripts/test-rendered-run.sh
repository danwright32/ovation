#!/bin/bash
# The suite for scripts/lib/rendered-run.sh.
#
# ovation#282. On 2026-09-13 the invoice screen suite failed once with
# `expected 'Outstanding is drawn heavier than Total;', got ''`, while the
# assertion one line above it, that the same damaged file was refused, passed.
# The suite had run the check TWICE, once for the exit status and once for the
# names of the claims, and thrown away everything the second run printed except
# lines matching one pattern. So whatever that run said, a CANNOT MEASURE, a
# probe that threw, a pass, was reduced to an empty string, and the one failure
# nobody could reproduce left nothing to diagnose it with. A sibling agent saw
# the same shape in the sidebar card suite on CI the same night.
#
# THE LIBRARY RUNS A RENDERED CHECK ONCE AND KEEPS WHAT IT SAID, so the status
# and the claims come from one run, and every assertion reading them explains a
# mismatch with what the check actually printed. These cases drive it with stub
# commands rather than a browser, because what is under test is what the suite
# does with a run's output, and a browser here would only make the cases slower
# and able to answer CANNOT MEASURE (L291).
#
# NOTHING AND SOMETHING NAMING NOTHING ARE DIFFERENT ANSWERS (L11, L98). A check
# that printed nothing at all never reached the page; one that printed a refusal
# naming no claim reached it and said something this suite did not recognise.
# Each gets its own sentence, carrying the exit status.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "rendered check run tests" 52

LIB="scripts/lib/rendered-run.sh"
require_target "$LIB"
. scripts/lib/rendered-run.sh
harness_temp_dir WORK

CLAIMS='s/^  FAIL \([^:]*\):.*/\1/p'

# A stub standing in for a rendered check: prints the file named in $2 (or
# nothing) and exits $1.
stub() {
    # $1 path, $2 exit status, $3 what it prints (may be empty)
    printf '#!/bin/bash\nprintf %%s %q\nexit %s\n' "$3" "$2" > "$1"
    chmod +x "$1"
}

# ---------------------------------------------------------------------------
# 1. The status and the claims come from ONE run, whatever reads them later.
# ---------------------------------------------------------------------------
NAMED="$WORK/named.sh"
stub "$NAMED" 1 $'Rendered x\n  ok   one: fine\n  FAIL two: it broke\n  FAIL three: it broke too\n\nREFUSED: 2 of 3\n'
rendered_run "$WORK/named" "$NAMED"
check "the run leaves its exit status behind" "$RENDERED_STATUS" "1"
check "and the claims it names, sorted and joined" \
    "$(rendered_claims "$WORK/named" "$CLAIMS")" "three;two;"
check "and the status is still readable from inside a substitution" \
    "$(rendered_status "$WORK/named")" "1"

# A check counted as run once is run once: the stub records every start.
COUNTED="$WORK/counted.sh"
printf '#!/bin/bash\necho started >> %q\necho "  FAIL one: x"\nexit 1\n' "$WORK/starts" > "$COUNTED"
chmod +x "$COUNTED"
rendered_run "$WORK/counted" "$COUNTED"
rendered_claims "$WORK/counted" "$CLAIMS" > /dev/null
rendered_status "$WORK/counted" > /dev/null
rendered_said "$WORK/counted" > /dev/null
check "reading its status and claims starts the check exactly once" \
    "$(grep -c started "$WORK/starts")" "1"

# ---------------------------------------------------------------------------
# 2. NOTHING AT ALL. The run that reached no page.
# ---------------------------------------------------------------------------
SILENT="$WORK/silent.sh"
stub "$SILENT" 3 ""
rendered_run "$WORK/silent" "$SILENT"
SAID="$(rendered_claims "$WORK/silent" "$CLAIMS")"
check "a run that printed nothing names no claim, and says it printed nothing" \
    "$(printf '%s' "$SAID" | grep -c 'NO CLAIM NAMED: the check printed nothing at all')" "1"
check "and it carries the exit status" \
    "$(printf '%s' "$SAID" | grep -c 'exited 3')" "1"

# ---------------------------------------------------------------------------
# 3. SOMETHING, NAMING NO CLAIM. The run that reached the page and said a thing
#    the pattern did not recognise, which is the shape ovation#282 recorded: a
#    probe that threw prints `  FAIL THREW <message>` with no colon after the
#    name, and the claims pattern silently skips it.
# ---------------------------------------------------------------------------
THREW="$WORK/threw.sh"
stub "$THREW" 1 $'Rendered x\n  ok   one: fine\n  FAIL THREW Cannot read properties of null\n\nREFUSED: 1 of 1 claims\n'
rendered_run "$WORK/threw" "$THREW"
SAID="$(rendered_claims "$WORK/threw" "$CLAIMS")"
check "a run that printed a refusal naming no claim says so, not that it printed nothing" \
    "$(printf '%s' "$SAID" | grep -c 'NO CLAIM NAMED: the check exited 1 and printed 5 line(s) naming no claim')" "1"
check "and it quotes the line that failed, which is the diagnosis" \
    "$(printf '%s' "$SAID" | grep -c 'FAIL THREW Cannot read properties of null')" "1"
check "and the verdict line" \
    "$(printf '%s' "$SAID" | grep -c 'REFUSED: 1 of 1 claims')" "1"

CANNOT="$WORK/cannot.sh"
stub "$CANNOT" 3 $'CANNOT MEASURE: the browser returned no page at all (browser exit 0)\n'
rendered_run "$WORK/cannot" "$CANNOT"
check "a CANNOT MEASURE is quoted rather than reduced to an empty string" \
    "$(rendered_claims "$WORK/cannot" "$CLAIMS" | grep -c 'CANNOT MEASURE: the browser returned no page at all')" "1"

# WHAT IT QUOTES IS BOUNDED. A check that printed a page's worth of output must
# not bury the assertion that failed under it (L445), and a design file is where
# a real name could one day sit (docs/PRIVACY-FLOOR.md).
LONG="$WORK/long.sh"
stub "$LONG" 1 "$(for i in $(seq 1 200); do printf 'a line of output that goes on for a while, number %s\n' "$i"; done)"
rendered_run "$WORK/long" "$LONG"
check "and what it quotes from a long output is bounded" \
    "$([ "$(rendered_claims "$WORK/long" "$CLAIMS" | wc -c)" -le 600 ] && echo bounded || echo unbounded)" "bounded"

# ---------------------------------------------------------------------------
# 4. The assertions built on a run explain a mismatch with what it printed, and
#    are silent about a match. Each drives a throwaway suite as a subprocess,
#    because `check` decides a suite's verdict and a sourced copy would decide
#    this one's.
# ---------------------------------------------------------------------------
fixture_suite() {
    cat > "$WORK/$1-suite.sh" <<SUITE
#!/bin/bash
cd "$PWD" || exit 1
. "$PWD/scripts/lib/test-harness.sh"
. "$PWD/$LIB"
harness_begin "fixture" ${3:-1}
$2
harness_end
SUITE
    chmod +x "$WORK/$1-suite.sh"
    "$WORK/$1-suite.sh" 2>&1
}

OUT="$(fixture_suite status-mismatch "check_rendered_status 'the damaged file is refused' '$WORK/cannot' 1")"
check "a status that differs is a failed assertion that quotes what the check said" \
    "$(printf '%s' "$OUT" | grep -c "got '3, and the check said: CANNOT MEASURE: the browser returned no page at all")" "1"

OUT="$(fixture_suite status-match "check_rendered_status 'the damaged file is refused' '$WORK/named' 1")"; ST=$?
check "a status that matches passes and quotes nothing" \
    "$ST:$(printf '%s' "$OUT" | grep -c 'the check said')" "0:0" "$OUT"

OUT="$(fixture_suite count-mismatch "check_rendered_count 'it names the refusal' '$WORK/threw' 'THE SIDEBAR RAIL DISAGREES' 1")"
check "a count that differs quotes what the check said instead" \
    "$(printf '%s' "$OUT" | grep -c "got '0, and the check exited 1 and said: .*REFUSED: 1 of 1 claims")" "1"

OUT="$(fixture_suite count-match "check_rendered_count 'it does not accuse' '$WORK/threw' 'nobody accused' 0")"; ST=$?
check "a count that matches passes, a count of zero included" "$ST" "0" "$OUT"

# A run whose output file never came to exist is not a run that printed nothing:
# it is a suite reading a name it never passed to rendered_run, and it says so.
check "a claims read of a run that never happened is refused by name" \
    "$(rendered_claims "$WORK/never-run" "$CLAIMS" | grep -c 'NO RUN RECORDED')" "1"

STOPPED_SAID='CANNOT MEASURE: a.html at rest could not be rendered: the browser did not answer its Page.navigate request. An empty page got no answer either: THE BROWSER NEVER ANSWERED.'
ended() {
    local what="$1" expected="$2" out status
    shift 2
    out="$(fixture_suite "$@")"; status=$?
    check "$what" "$status:$(grep -c '^CANNOT MEASURE: fixture$' <<< "$out")" "$expected" "$out"
}
stub "$WORK/stopped.sh" 3 "$STOPPED_SAID"$'\n'
CASE="rendered_run '$WORK/s' '$WORK/stopped.sh'; check_rendered_status 'the page passes' '$WORK/s' 0"
ended "a run whose browser never answered ends its suite as not measured" "2:1" \
    stopped "$CASE"
check "and the suite quotes what the check said about it" \
    "$(fixture_suite stopped "$CASE" | grep -c 'a.html at rest could not be rendered')" "1"
ended "but a suite that had already found something wrong still fails" "1:0" \
    stopped-late "check 'an earlier case' wrong right; $CASE" 2
stub "$WORK/judged.sh" 3 $'  FAIL a.html: the label: it is cut off\n'"$STOPPED_SAID"$'\n'
ended "and so does one whose browser stopped after the same run judged a page wrong" "1:0" \
    judged "rendered_run '$WORK/j' '$WORK/judged.sh'; check_rendered_status 'the page passes' '$WORK/j' 0"
stub "$WORK/noreport.sh" 3 $'CANNOT MEASURE: a.html: the browser returned a page of 90 bytes with no probe report in it, so the probe never ran.\n'
ended "a page that loaded and reported nothing still fails its suite" "1:0" \
    noreport "rendered_run '$WORK/n' '$WORK/noreport.sh'; check_rendered_status 'the page passes' '$WORK/n' 0"
stub "$WORK/quoted.sh" 1 "$STOPPED_SAID"$'\nREFUSED: 1 of 2 claims\n'
ended "a refusal that quotes those words is still a refusal" "1:0" \
    quoted "rendered_run '$WORK/q' '$WORK/quoted.sh'; check_rendered_status 'the page passes' '$WORK/q' 0"
stub "$WORK/two.sh" 2 $'CANNOT MEASURE: no design file in it\n'
ended "and a case expecting exit 2 keeps the answer it had" "0:0" \
    two "rendered_run '$WORK/t' '$WORK/two.sh'; check_rendered_status 'an empty record' '$WORK/t' 2"
ended "a case that asks only for an exit code ends its suite the same way" "2:1" \
    exit-only "check_exit 'the page passes' 0 '$WORK/stopped.sh'"
ended "but one that had already judged a page wrong still fails" "1:0" \
    exit-judged "check_exit 'the page passes' 0 '$WORK/judged.sh'"
ended "and one that expected no measurement has its answer" "0:0" \
    exit-expected "check_exit 'nothing is measured' 3 '$WORK/stopped.sh'"

rendering_suites() {
    local f
    for f in $(grep -l -E '^[^#]*open_browser\(\)' "$1"/*.sh 2>/dev/null); do
        f="${f##*/}"
        case "$f" in test-*) continue ;; esac
        grep -l -E "^TARGET=\"(.*/)?$f\"$" "$1"/test-*.sh 2>/dev/null || echo "$1/test-${f#check-}"
    done
}
unread_runs() {
    local f
    for f in "$@"; do
        [ -f "$f" ] || { echo "$f: is not there, so its check has no suite"; continue; }
        grep -q -E '^\. .*lib/rendered-run\.sh$' "$f" || echo "$f: never sources rendered-run.sh"
        awk -v name="$f" '
            FNR == 1 { pass++ }
            /^[[:space:]]*#/ { next }
            { held = held $0 }
            /\\$/ { sub(/\\$/, "", held); next }
            {
                line = held; held = ""
                if (pass == 2)
                    for (w in wrappers)
                        if (index(line, "$(" w " ") || index(line, "$(" w ")"))
                            print name ": judges a run by hand: " substr(line, 1, 90)
                if (line !~ /"\.\/\$TARGET"|python3 "?\$(TARGET|@)"?|scripts\/check-[a-z-]+\.sh/) next
                if (line ~ /rendered_run|harness_require_browser|OVATION_HEADLESS_BROWSER=|OVATION_BROWSER_GLOBS=/) next
                if (pass == 1 && match(line, /^[a-z_]+\(\)/)) wrappers[substr(line, 1, RLENGTH - 2)]
                if (pass == 2 && line ~ /^[^|]*[^2&]> ?"/)
                    print name ": judges a run by hand: " substr(line, 1, 90)
            }
        ' "$f" "$f"
    done
}
mkdir -p "$WORK/suites"
printf 'session = open_browser()\n' > "$WORK/suites/check-new.sh"
printf 'session = open_browser()\n' > "$WORK/suites/check-untested.sh"
printf '# open_browser() is not called here\n' > "$WORK/suites/check-plain.sh"
printf '"./$TARGET" > "$WORK/a.txt" 2>&1\n' > "$WORK/suites/test-new.sh"
printf 'session = open_browser()\n' > "$WORK/suites/build-picture.sh"
{
    printf 'TARGET="scripts/build-picture.sh"\n. scripts/lib/rendered-run.sh\n'
    printf 'said_in() { python3 "$TARGET" "$@" 2>&1; }\ncheck_exit "it passes" \\\n    0 said_in --check\n'
    printf 'check "it says so" "$(said_in --check | grep -c yes)" "1"\n'
} > "$WORK/suites/test-the-picture.sh"
check "a new rendering suite that misses the library, judges by hand or is not there is named" \
    "$(unread_runs $(rendering_suites "$WORK/suites") | sed 's|^.*/suites/||' | cut -d: -f1-2)" \
    "test-the-picture.sh: judges a run by hand
test-new.sh: never sources rendered-run.sh
test-new.sh: judges a run by hand
test-untested.sh: is not there, so its check has no suite"
SUITES="$(rendering_suites scripts)"
check "the rendering suites are found" "$([ "$(grep -c . <<< "$SUITES")" -ge 12 ] && echo found)" "found" "$SUITES"
check "and every one reads each run of its check through the library" "$(unread_runs $SUITES)" ""

printf '#!/bin/sh\nexit 0\n' > "$WORK/never-answers"
chmod +x "$WORK/never-answers"
not_unmeasured() {
    local f out status
    for f in "$@"; do
        out="$(OVATION_HEADLESS_BROWSER="$WORK/never-answers" bash "$f" 2>&1)"; status=$?
        [ "$status:$(grep -c 'THE BROWSER NEVER ANSWERED' <<< "$out")" = "2:1" ] \
            || printf '%s exited %s: %s\n' "$f" "$status" "${out: -600}"
    done
}
check "every rendering suite says it could not measure when the browser never answers" \
    "$(not_unmeasured $SUITES)" ""

cat > "$WORK/one-page" <<'FAKE'
#!/usr/bin/env python3
import json, os, signal
reports = json.loads(os.environ.get("FAKE_REPORTS") or "null") or [
    {"threw": "the page broke", "there": 0, "top": 900, "card": None,
     "references": [[".a", 1]], "unresolved": [[".a", "--gone"]], "unmatched": []}]
pages, clock = os.environ["FAKE_PAGES"], os.environ["OVATION_CLOCK"]
url, report, buffer = "about:blank", "", b""
while True:
    chunk = os.read(3, 1 << 16)
    if not chunk:
        break
    buffer += chunk
    while b"\0" in buffer:
        raw, buffer = buffer.split(b"\0", 1)
        message = json.loads(raw)
        method, result = message["method"], {}
        if method == "Browser.close":
            raise SystemExit(0)
        if method == "Page.navigate":
            url = message["params"]["url"]
            with open(pages, "a") as handle:
                handle.write("x")
            if os.path.getsize(pages) > int(os.environ["FAKE_ANSWERS"]):
                with open(clock) as handle:
                    now = float(handle.read().split()[0])
                with open(clock + ".moved", "w") as handle:
                    handle.write("%.1f\n" % (now + 3600))
                os.replace(clock + ".moved", clock)
                signal.pause()
            report = json.dumps(reports[min(os.path.getsize(pages), len(reports)) - 1])
        if method == "Target.createTarget":
            result = {"targetId": "T"}
        elif method == "Target.attachToTarget":
            result = {"sessionId": "S"}
        elif method == "Runtime.evaluate":
            result = {"result": {"value": {"href": url, "ready": "complete", "report": report, "bytes": 9}}}
        os.write(4, json.dumps({"id": message["id"], "result": result}).encode() + b"\0")
FAKE
chmod +x "$WORK/one-page"
mkdir -p "$WORK/record"
for page in a b c; do
    printf '<!doctype html>\n<title>%s</title>\n' "$page" > "$WORK/record/$page.html"
done
printf '## One\n\nDrawn: nothing that can be read\nDrawn: `a.html` shows `.a`\nDrawn: `b.html` shows `.b`\n' > "$WORK/record/README.md"
printf 'a.html\tdiv.panel\tbutton\t\tNo issue.\n' > "$WORK/record/exemptions.tsv"
harness_clock RENDER_CLOCK
stopped_after() {
    local out status scripts="$PWD/scripts"
    : > "$WORK/pages"
    out="$(cd "$WORK/record" && FAKE_PAGES="$WORK/pages" FAKE_ANSWERS="$3" FAKE_REPORTS="${REPORTS:-}" OVATION_CLOCK="$RENDER_CLOCK" \
        OVATION_RENDER_TIMEOUT=1 OVATION_HEADLESS_BROWSER="$WORK/one-page" OVATION_DESIGN_ROOT="$WORK/record" \
        OVATION_INSET_EXEMPTIONS="$WORK/record/exemptions.tsv" OVATION_THEME_EXEMPTIONS="$WORK/record/exemptions.tsv" \
        OVATION_DESIGN_WIDTHS=1440 python3 "$scripts/$2.sh" 2>&1)"; status=$?
    check "$1" "$status:$(grep -E "$HARNESS_JUDGED_WRONG" <<< "$out" | grep -q -e "${5:-}" && echo named || echo silent):$(grep -c 'THE BROWSER NEVER ANSWERED\.$' <<< "$out")" \
        "3:$4:1" "$out"
}
for tool in check-design-draws check-design-tokens-resolve check-design-sidebar-card \
        check-design-window-top check-design-control-inset check-design-decisions-drawn \
        check-design-window-theme; do
    answers=1
    case "$tool" in check-design-control-inset|check-design-window-theme) answers=2 ;; esac
    stopped_after "$tool names what it had found wrong before the browser stopped" "$tool" "$answers" named
    stopped_after "and $tool has nothing to name when the browser never answered at all" "$tool" 0 silent
done

card_page() {
    printf '{"card": true, "heading": "To do", "lines": [["Drafts", "%s"]], "rolledUp": {"Drafts": %s},' "$1" "$2"
    printf '"settled": {"heading": "To do", "lines": [%s], "quiet": "%s"}}' "$3" "$4"
}
GOOD_CARD="$(card_page 2 2 "" "Nothing waiting")"
card_stopped() {
    REPORTS="[$2]" stopped_after "$1" check-design-sidebar-card "$3" "$4" "${5:-}"
}
card_stopped "a card whose pages were right has nothing to name when the browser stops" \
    "$GOOD_CARD" 1 silent
card_stopped "a card figure its own rows disagree with is named before the browser stopped" \
    "$(card_page 2 3 "" "Nothing waiting")" 1 named "a.html: Drafts says 2, and the file draws 3"
card_stopped "and so is a settled day still drawing a count" \
    "$(card_page 2 2 '["Drafts", "0"]' "")" 1 named "a.html: the settled day still draws 1 count"
card_stopped "and two files whose cards differ" \
    "$GOOD_CARD, $(card_page 4 4 "" "Nothing waiting")" 2 named "the rail differs between files: a.html draws"
card_stopped "and two whose settled days differ" \
    "$GOOD_CARD, $(card_page 2 2 "" "All done")" 2 named "the settled day differs between files: a.html draws"
REPORTS='[{"claims": {"the label fits": {"ok": false, "saw": "it is cut off"}}, "controls": 1}]' \
    stopped_after "a page judged wrong before its controls were pressed is named" check-design-draws 1 named \
    "a.html at 1440px: the label fits: it is cut off"
REPORTS='[{"claims": {"the label fits": {"ok": true, "saw": ""}}, "controls": 1}]' \
    stopped_after "and one judged right is not" check-design-draws 1 silent
REPORTS='[{"claims": {"the label fits": {"ok": true, "saw": ""}}, "controls": 2}, {"pressed": 1, "there": 2, "said": ["error: nothing to draw"]}]' \
    stopped_after "what the first control logged is named when the browser stops at the second" check-design-draws 2 named \
    "a.html at 1440px: .*control.*: error: nothing to draw"

harness_end
