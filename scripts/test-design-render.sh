#!/bin/bash
# The suite for scripts/lib/design_render.py, the renderer every design check uses.
#
# ovation#316. CI run 34882448119 failed in scripts/test-clients-screen-draws.sh
# with `CANNOT MEASURE: the browser did not answer its Page.navigate request
# within 120 seconds`, twice, while the browser printed `Trying to load the
# allocator multiple times. This is *not* supported`. The same suite passed 53 of
# 53 locally on both pushes of that branch and the only change to the page was
# comment text, so the change did not cause it. Scanned on 2026-09-15 across every
# CI run of this repository that did not succeed: ONE occurrence, the one the
# issue names, with 32 runs whose logs could no longer be read and which therefore
# measure nothing either way.
#
# So the browser can stop answering for reasons that have nothing to do with the
# page, and when it does, one check's whole run is lost and an unrelated pull
# request goes red. The renderer now starts a FRESH browser and renders that page
# again, once, and SAYS it did, because a fault that heals silently cannot be
# counted and the next occurrence would look like the first (L293).
#
# WHY THIS SUITE DID NOT EXIST BEFORE. Every other rendering suite drives a TOOL
# and needs a real browser, so all of them answer CANNOT MEASURE where there is
# none. This drives the LIBRARY against a stand in browser that speaks just enough
# DevTools over the pipe, so the restart is exercised on every machine, including
# the Linux job, and the fault can be STAGED rather than waited for (L2, L291).
#
# The stand in is deliberately small and says so: it answers the six requests the
# renderer makes and nothing else. It is not a browser and the suites that need a
# real one still use one.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "design renderer tests" 51

TARGET="scripts/lib/design_render.py"
require_target "$TARGET"
harness_temp_dir WORK
harness_clock RENDER_CLOCK

# ---------------------------------------------------------------------------
# THE STAND IN BROWSER. It reads NUL terminated JSON on fd 3 and writes replies
# on fd 4, which is where the renderer puts the pipe.
#
# WHICH RUN IT IS ON is counted in a file, because a restart is a NEW PROCESS and
# the fault has to be staged for the first browser and not the second. That count
# is also what proves a restart happened at all, from outside the renderer (L70).
# ---------------------------------------------------------------------------
cat > "$WORK/fake-browser" <<'FAKE'
#!/usr/bin/env python3
import json, os, signal

state = os.environ["FAKE_STATE"]
silent = {int(n) for n in os.environ.get("FAKE_SILENT_RUNS", "").split(",") if n.strip()}
dying = {int(n) for n in os.environ.get("FAKE_DYING_RUNS", "").split(",") if n.strip()}
no_report = os.environ.get("FAKE_NO_REPORT", "")
with open(os.path.join(state, "runs"), "a") as handle:
    handle.write("x")
with open(os.path.join(state, "flags"), "w") as handle:
    handle.write("\n".join(__import__("sys").argv[1:]) + "\n")
run = os.path.getsize(os.path.join(state, "runs"))


def move_clock(seconds):
    path = os.environ["OVATION_CLOCK"]
    with open(path) as handle:
        now = float(handle.read().split()[0])
    with open(path + ".moved", "w") as handle:
        handle.write("%.1f\n" % (now + seconds))
    os.replace(path + ".moved", path)


# THE OTHER FAULT: the browser exits before answering anything, which is what a
# runner recorded fifteen times in one run of ovation#366. It says something on
# the way out, including a path, because that is what a real one does.
if run in dying:
    import sys
    sys.stderr.write("Fatal: cannot create a sandbox at /home/runner/work/ovation\n")
    sys.stderr.flush()
    raise SystemExit(7)

url = "about:blank"
buffer = b""
while True:
    chunk = os.read(3, 1 << 16)
    if not chunk:
        break
    buffer += chunk
    while b"\0" in buffer:
        raw, buffer = buffer.split(b"\0", 1)
        message = json.loads(raw)
        method, params = message.get("method"), message.get("params") or {}
        if method == "Browser.close":
            raise SystemExit(0)
        if method == "Page.navigate":
            url = params.get("url", url)
            if run in silent:
                # THE FAULT: the request is never answered. The renderer's own
                # deadline is what ends this, which is the shape CI saw.
                move_clock(3600)
                signal.pause()
        if method == "Target.createTarget":
            result = {"targetId": "T%d" % run}
        elif method == "Target.attachToTarget":
            result = {"sessionId": "S%d" % run}
        elif method == "Runtime.evaluate":
            if no_report:
                move_clock(0.3)
            result = {"result": {"value": {"href": url, "ready": "complete",
                                           "report": None if no_report else json.dumps({"ran": run}),
                                           "bytes": 120}}}
        else:
            result = {}
        os.write(4, json.dumps({"id": message.get("id"), "result": result}).encode("utf-8") + b"\0")
FAKE
chmod +x "$WORK/fake-browser"

printf '<!doctype html>\n<html><body>a page</body></html>\n' > "$WORK/page.html"

# One render, reported the way a tool reports it.
cat > "$WORK/render-once.py" <<'DRIVER'
import json, os, sys
sys.path.insert(0, os.environ["LIBDIR"])
from design_render import CannotMeasure, open_browser

try:
    with open_browser() as browser:
        print("REPORT " + json.dumps(browser.render(os.environ["PAGE"], "<script>1</script>")))
except CannotMeasure as refusal:
    print("CANNOT MEASURE: %s" % refusal)
    sys.exit(3)
DRIVER

# $1 the runs that stay silent, as a comma list. Every seam is set, so no case can
# reach a real browser or a real design file (L2, L284).
render() {
    rm -rf "$WORK/state"; mkdir -p "$WORK/state"
    # A SUBSHELL, and every variable EXPORTED in it. An assignment built by
    # expansion is not read as an assignment at all, so the optional one below
    # became a command name and the case answered 127 rather than the refusal it
    # was about (measured while writing this).
    (
        export FAKE_STATE="$WORK/state" FAKE_SILENT_RUNS="$1"
        export LIBDIR="$PWD/scripts/lib" PAGE="$WORK/page.html"
        # FOUND RATHER THAN NAMED, for the cases that stand for a real run
        # (ovation#368). The renderer calls a browser it was HANDED a stand in and
        # one it LOOKED FOR real, so narrowing the search to the stand in is how a
        # case exercises the real path without a real browser.
        if [ -n "${FOUND_OVERRIDE:-}" ]; then
            unset OVATION_HEADLESS_BROWSER
            export OVATION_BROWSER_GLOBS="$WORK/fake-browser"
        else
            export OVATION_HEADLESS_BROWSER="$WORK/fake-browser"
        fi
        export OVATION_CLOCK="$RENDER_CLOCK" OVATION_RENDER_TIMEOUT=1 OVATION_RENDER_WAIT_MS=200
        [ -n "${NO_REPORT_OVERRIDE:-}" ] && export FAKE_NO_REPORT="$NO_REPORT_OVERRIDE"
        [ -n "${RESTARTS_OVERRIDE:-}" ] && export OVATION_RENDER_RESTARTS="$RESTARTS_OVERRIDE"
        export FAKE_DYING_RUNS="${DYING_OVERRIDE:-}"
        # NAMED OR CLEARED, never inherited (L439, L284). CI SETS this seam for
        # the whole Linux job, so a case that merely left it alone would write a
        # fault this suite STAGED into the record the workflow carries to the
        # tracker, and a staged fault would be reported as a real one.
        if [ -n "${LOG_OVERRIDE:-}" ]; then
            export OVATION_RENDER_RESTART_LOG="$LOG_OVERRIDE"
            # THIS SUITE IS THE ONE MEASURING THE RECORD, so it says so out loud
            # (ovation#366). Every other suite stages faults in a stand in browser
            # and must never reach a record, whoever named one.
            [ -n "${STAGED_OVERRIDE-1}" ] && export OVATION_RENDER_RECORD_STAGED=1
        else
            unset OVATION_RENDER_RESTART_LOG
        fi
        # A HOME OF ITS OWN, on every case (ovation#332). The default record lives
        # under the home directory, and a case that forgot to name one would
        # otherwise append to Dan's real record from a fault this suite STAGED
        # (L2). It is exported here rather than in the one case that asserts it,
        # so no case written later can reach the real file by omission (L284).
        export HOME="$WORK/home"
        python3 "$WORK/render-once.py" 2>&1
    )
}
render_status() { render "$1"; }
browsers_started() { printf '%s' "$(wc -c < "$WORK/state/runs" | tr -d ' ')"; }

# ---------------------------------------------------------------------------
# THE CONTROL FIRST. A case that stages a fault proves nothing until the same
# fixture is seen to WORK without it (L159).
# ---------------------------------------------------------------------------
check "an ordinary render returns the probe's report" \
    "$(render "" | grep -c '^REPORT {"ran": 1}')" "1"
check "and it starts one browser and no more" "$(browsers_started)" "1"
# NEVER THE KEYCHAIN (ovation#543). On a Mac a real browser asks for the login
# keychain to store its secrets, and a suite that gives it a throwaway home has no
# keychain to offer, so macOS put up "Keychain Not Found" on Dan's screen once for
# every browser a run started. A browser that only renders test pages has nothing
# to keep there, so it is told to use a stand in for one.
check "and the browser is told never to reach for the Mac's keychain" \
    "$(grep -c -x -- '--use-mock-keychain' "$WORK/state/flags")" "1"
# NOR A COPY OF ITSELF LEFT BEHIND (ovation#777). Real Chrome clones its own code
# signature when it starts, and a render leaves the clone in the per user code
# sign clone folder for good. Measured with Chrome 159 on 2027-01-01: one more
# clone for a browser started without this flag, none for one killed with it.
check "and never to clone its code signature, which a killed render would leave behind" \
    "$(grep -c -x -- '--disable-features=MacAppCodeSignClone' "$WORK/state/flags")" "1"
# AND SO IS EVERY OTHER BROWSER THIS REPOSITORY STARTS. Enumerated from the tree,
# so a tool written tomorrow that starts its own browser is held to it too (L41,
# L613): a file passes each flag as many times as it passes --headless, so a
# second launch beside a good one is not covered by it. This suite is left out,
# since it names the flags and starts nothing with them.
launches_missing() {
    # $1 the flag, then the folders to read.
    local flag="$1" f starts given
    shift
    while IFS= read -r f; do
        case "$f" in scripts/test-design-render.sh) continue ;; esac
        starts="$(grep -v -E '^[[:space:]]*(#|//)' "$f" | grep -o -e '--headless' | grep -c .)"
        given="$(grep -v -E '^[[:space:]]*(#|//)' "$f" | grep -o -F -e "$flag" | grep -c .)"
        [ "$given" -ge "$starts" ] || echo "$f"
    done < <(grep -r -l --include='*.sh' --include='*.py' --include='*.mjs' --include='*.js' \
        -e '--headless' "$@" 2>/dev/null)
}
mkdir -p "$WORK/launches"
printf 'run([b, "--headless", "--use-mock-keychain", "--disable-features=MacAppCodeSignClone"])\n' > "$WORK/launches/both.py"
printf 'run([b, "--headless", "--use-mock-keychain"])\n# --disable-features=MacAppCodeSignClone\n' > "$WORK/launches/remarked.py"
printf '"$CHROME" --headless=new --use-mock-keychain --disable-features=MacAppCodeSignClone\n"$CHROME" --headless --use-mock-keychain\n' > "$WORK/launches/second.sh"
check "a launch that leaves the clone flag out is named, in a remark or beside a good one" \
    "$(launches_missing '--disable-features=MacAppCodeSignClone' "$WORK/launches" | sed 's|.*/||' | sort | tr '\n' ' ')" \
    "remarked.py second.sh "
for flag in '--use-mock-keychain' '--disable-features=MacAppCodeSignClone'; do
    check "every script that starts a browser passes $flag" \
        "$(launches_missing "$flag" scripts OvationHostedTests integration)" ""
done

# ---------------------------------------------------------------------------
# THE CASE THIS EXISTS FOR: the browser stops answering Page.navigate.
# ---------------------------------------------------------------------------
check "a browser that stops answering is started again and the page renders" \
    "$(render 1 | grep -c '^REPORT {"ran": 2}')" "1"
check "and the second browser is the one that answered" "$(browsers_started)" "2"
check "and the restart is said out loud, so it can be counted" \
    "$(render 1 | grep -c 'started a fresh browser')" "1"
check "and the restart line itself names the request that went unanswered" \
    "$(render 1 | grep 'started a fresh browser' | grep -c 'Page.navigate')" "1"

# ---------------------------------------------------------------------------
# AND THE RESTART IS WHAT SAVES IT, not something else about the fixture: the
# same fault with restarts turned off is the refusal CI reported (L1).
# ---------------------------------------------------------------------------
RESTARTS_OVERRIDE=0
check_exit "with restarts turned off the same fault refuses" 3 render_status 1
check "and refuses in the words CI reported" \
    "$(render 1 | grep -c 'did not answer its Page.navigate request')" "1"
unset RESTARTS_OVERRIDE

# ---------------------------------------------------------------------------
# A BROWSER THAT NEVER ANSWERS IS STILL A REFUSAL. The retry is one attempt, not
# a loop: a check that hangs forever is worse than one that fails (L110).
# ---------------------------------------------------------------------------
check_exit "a browser that never answers is refused rather than retried forever" \
    3 render_status 1,2,3 
check "and only one extra browser was ever started, and one more for an empty page" \
    "$(browsers_started)" "3"

# ---------------------------------------------------------------------------
# WHOSE FAULT IT WAS IS MEASURED, NOT ASSUMED (ovation#1113). A suite reads a
# browser that never answered as not measured, and a page that runs for ever
# stops every browser it is given in exactly the same way. So the refusal asks
# one more browser for an EMPTY page: no answer there either is the browser's
# fault, and an answer means the page is what stopped the other two (L203).
# ---------------------------------------------------------------------------
NEVER_ANSWERED='^CANNOT MEASURE: .*THE BROWSER NEVER ANSWERED\.$'
check "a browser that answers nothing, an empty page included, is said never to have answered" \
    "$(render 1,2,3 | grep -c "$NEVER_ANSWERED")" "1"
STOPPED_BY_PAGE="$(render 1,2)"
check "a page that stops two browsers while an empty page draws is named as the fault" \
    "$(grep -c "$NEVER_ANSWERED" <<< "$STOPPED_BY_PAGE"):$(grep -c 'it is this page that stops the browser' <<< "$STOPPED_BY_PAGE")" \
    "0:1" "$STOPPED_BY_PAGE"
DYING_OVERRIDE=1,2,3
check "a browser that dies every time it is started never answered either" \
    "$(render "" | grep -c "$NEVER_ANSWERED")" "1"
unset DYING_OVERRIDE

# ---------------------------------------------------------------------------
# AND ONLY A BROWSER THAT STOPPED IS RETRIED. A page that LOADED and wrote no
# report is the page's fault, and rendering it again in a fresh browser would
# hide exactly the defect these checks exist to find (L151: every outcome the
# contract names gets a case that produces it).
# ---------------------------------------------------------------------------
NO_REPORT_OVERRIDE=1
check "a page that loaded and wrote no report is refused, not rendered again" \
    "$(render "" | grep -c 'no probe report')" "1"
check "and no second browser was started for it" "$(browsers_started)" "1"
check "and it is never said to be a browser that did not answer" \
    "$(render "" | grep -c "$NEVER_ANSWERED")" "0"
unset NO_REPORT_OVERRIDE

# ---------------------------------------------------------------------------
# AND THE RESTART IS WRITTEN DOWN, NOT ONLY PRINTED (ovation#332).
#
# The print reaches a CI log and nothing else, and a CI log expires: scanning
# every unsuccessful run of this repository on 2026-09-15 found ONE occurrence
# and 32 runs whose logs could no longer be read at all. So the horizon for
# counting this was however long the logs live, and the next occurrence would
# have looked like the first all over again, which is the whole thing ovation#316
# printed the line to prevent (L293).
# ---------------------------------------------------------------------------
LOG_OVERRIDE="$WORK/restarts.tsv"

rm -f "$LOG_OVERRIDE"
render "" >/dev/null 2>&1
check "an ordinary render records nothing, so the record counts restarts only" \
    "$([ -s "$LOG_OVERRIDE" ] && echo written || echo empty)" "empty"

rm -f "$LOG_OVERRIDE"
render 1 >/dev/null 2>&1
check "a restart is appended to a record that outlives the log" \
    "$(wc -l < "$LOG_OVERRIDE" | tr -d ' ')" "1"
check "and the line carries the day it happened, the request, and the page" \
    "$(awk -F'\t' 'NR == 1 && $1 ~ /^20[0-9][0-9]-[01][0-9]-[0-3][0-9]T/ && $2 == "Page.navigate" && $3 == "page.html" { print "all three" }' "$LOG_OVERRIDE")" \
    "all three"
# THE PAGE IS NAMED BY ITS BASENAME, never its path. A CI job carries this record
# out to the tracker (ovation#332), and a full path names a home directory or a
# runner's workspace, which is somebody's business and nobody's evidence.
check "and the page is named without the directories it sat in" \
    "$(awk -F'\t' 'NR == 1 { print $3 }' "$LOG_OVERRIDE" | grep -c '/')" "0"

render 1 >/dev/null 2>&1
check "a second restart is a second line, which is what counting recurrence needs" \
    "$(wc -l < "$LOG_OVERRIDE" | tr -d ' ')" "2"
check "and the restart says how many the record now holds, the way a lock wait does" \
    "$(render 1 | grep -cE '3 browser restart\(s\) recorded since 20[0-9][0-9]-[01][0-9]-[0-3][0-9]')" "1"

# ---------------------------------------------------------------------------
# AND THE RECORD SAYS WHY THE BROWSER WENT (ovation#366).
#
# Measured on 2026-09-16: every recent CI run records exactly fifteen restarts,
# twelve of them carrying `no request named`, and the record could not say
# whether that was one browser dying on startup or twelve independent faults.
# The renderer KNOWS: it reads the exit status and what the browser said, and
# then throws both away on the restart path, which is the one path that matters
# (L11, L277). So the reason is recorded, and so is the process that recorded it,
# because six lines from one process is a cascade from one fault and six from six
# is six faults, and nothing in the record could tell them apart.
# ---------------------------------------------------------------------------
LOG_OVERRIDE="$WORK/why.tsv"

# THE CONTROL: the same fixture with the browser NOT dying renders and records
# nothing, so the cases below are about the fault and not about the fixture (L159).
DYING_OVERRIDE=""
rm -f "$LOG_OVERRIDE"
check "a browser that does not die renders and records nothing" \
    "$(render "" | grep -c '^REPORT {"ran": 1}'):$([ -s "$LOG_OVERRIDE" ] && echo written || echo empty)" \
    "1:empty"

DYING_OVERRIDE=1
rm -f "$LOG_OVERRIDE"
OUT366="$(render "")"
check "a browser that exits before answering is restarted and the page renders" \
    "$(printf '%s' "$OUT366" | grep -c '^REPORT {"ran": 2}')" "1"
check "and the record says the browser exited, with its status" \
    "$(awk -F'\t' 'NR == 1 { print $4 }' "$LOG_OVERRIDE" | grep -c 'exit 7')" "1"
check "and it carries what the browser said on the way out" \
    "$(awk -F'\t' 'NR == 1 { print $4 }' "$LOG_OVERRIDE" | grep -c 'cannot create a sandbox')" "1"
# THE RECORD IS CARRIED TO A PUBLIC TRACKER, so a path out of the browser's own
# complaint is named by its last part, the way the page already is (ovation#332).
check "and no directory the browser named survives into the record" \
    "$(awk -F'\t' 'NR == 1 { print $4 }' "$LOG_OVERRIDE" | grep -c '/')" "0"
check "and the line names the process that recorded it, so a cascade is visible" \
    "$(awk -F'\t' 'NR == 1 { print $5 }' "$LOG_OVERRIDE" | grep -cE '^[0-9]+$')" "1"

# TWO RESTARTS IN ONE PROCESS CARRY ONE PROCESS NUMBER, which is what tells a
# cascade from one fault apart from two faults. The fake dies on run 1 and run 3,
# so one process restarts twice.
DYING_OVERRIDE=1,3
rm -f "$LOG_OVERRIDE"
render "" >/dev/null 2>&1
render "" >/dev/null 2>&1
check "two restarts in one run of this suite are two lines" \
    "$(wc -l < "$LOG_OVERRIDE" | tr -d ' ')" "2"
check "and each names its own process" \
    "$(awk -F'\t' '{ print $5 }' "$LOG_OVERRIDE" | grep -cE '^[0-9]+$')" "2"
unset DYING_OVERRIDE

# A TIMEOUT SAYS SO IN ITS OWN WORDS, never as an exit status it never read.
LOG_OVERRIDE="$WORK/why-timeout.tsv"
rm -f "$LOG_OVERRIDE"
render 1 >/dev/null 2>&1
check "a request that went unanswered says it was not answered in time" \
    "$(awk -F'\t' 'NR == 1 { print $4 }' "$LOG_OVERRIDE" | grep -ci 'did not answer')" "1"
check "and it names the deadline it waited to" \
    "$(awk -F'\t' 'NR == 1 { print $4 }' "$LOG_OVERRIDE" | grep -c '1 second')" "1"

LOG_OVERRIDE="$WORK/restarts.tsv"

# ---------------------------------------------------------------------------
# A FAULT SOMEBODY STAGED IS NOT AN OCCURRENCE (ovation#366).
#
# Measured 2026-09-16 on the record CI carried to the tracker: all fifteen lines
# in every recent run were faults THIS repository's own suites stage in a stand in
# browser, with their own half second deadlines, and ovation#353 had seven
# comments counting them as real. The renderer already refused to record a run
# whose browser was injected, and that refusal was written as an `elif` under
# "no record was named", so naming one turned it off. CI names one for the whole
# Linux job, which is precisely where every suite runs (L2, L48, L93).
#
# So an injected browser records NOTHING, whoever named a record, unless the
# caller says the staging is what it is measuring, which only this suite does.
LOG_OVERRIDE="$WORK/staged.tsv"
STAGED_OVERRIDE=""
rm -f "$LOG_OVERRIDE"
render 1 >/dev/null 2>&1
check "a fault staged in a stand in browser never reaches a named record" \
    "$([ -s "$LOG_OVERRIDE" ] && echo written || echo empty)" "empty"
DYING_OVERRIDE=1
rm -f "$LOG_OVERRIDE"
render "" >/dev/null 2>&1
check "and neither does a stand in browser that exits on purpose" \
    "$([ -s "$LOG_OVERRIDE" ] && echo written || echo empty)" "empty"
unset DYING_OVERRIDE
unset STAGED_OVERRIDE
# AND THE CASES ABOVE STILL RECORD, because this suite says the staging IS what it
# measures. Without that the fix would have silenced the very cases that prove the
# record works, which is the other direction of the same mistake (L63).
rm -f "$LOG_OVERRIDE"
render 1 >/dev/null 2>&1
check "a suite that says it is measuring the record still writes one" \
    "$([ -s "$LOG_OVERRIDE" ] && echo written || echo empty)" "written"

LOG_OVERRIDE="$WORK/restarts.tsv"

# A RECORD THAT CANNOT BE WRITTEN IS SAID, AND IS NEVER THE VERDICT. It is a
# measurement of a fault, not part of judging the page, so a check that rendered
# perfectly well must not fail because a log directory was read only (L11, L632).
LOG_OVERRIDE="/dev/null/there-is-no-directory-here/restarts.tsv"
OUT332="$(render 1 2>&1)"
check "a record that cannot be written does not cost the render its result" \
    "$(printf '%s' "$OUT332" | grep -c '^REPORT {"ran": 2}')" "1"
check "and it says the record could not be written rather than swallowing it" \
    "$(printf '%s' "$OUT332" | grep -c 'restart record .* could not be written')" "1"
unset LOG_OVERRIDE

# AND A RUN DRIVEN WITH A STAND IN BROWSER WRITES NOTHING ANYWHERE unless it
# names a record. Every case above names one; this is the case that proves the
# default cannot be reached from a staged fault (L2).
render 1 >/dev/null 2>&1
check "a staged fault with no record named writes nothing under the home directory" \
    "$(find "$WORK/home" -type f 2>/dev/null | wc -l | tr -d ' ')" "0"

# AND NOT INTO AN INHERITED ONE EITHER, which is the case that matters on CI:
# the Linux job SETS this seam for every step, this suite runs inside that job,
# and a fault it staged would otherwise be appended to the record the workflow
# carries out to the tracker and reported as a real one (L439).
AMBIENT="$WORK/ambient.tsv"
rm -f "$AMBIENT"
OVATION_RENDER_RESTART_LOG="$AMBIENT" render 1 >/dev/null 2>&1
check "and a staged fault never reaches a record the environment named" \
    "$([ -e "$AMBIENT" ] && echo written || echo untouched)" "untouched"

# AND A REAL RUN STILL RECORDS, which is what the record is for (ovation#368). The
# staged cases above would all pass against a renderer that recorded nothing at
# all, so the other direction is asserted here, with no declaration made: a
# browser the renderer found for itself writes to the record named, and with none
# named, to the default under the home directory (L63).
REAL_LOG="$WORK/real.tsv"
rm -f "$REAL_LOG"
FOUND_OVERRIDE=1 LOG_OVERRIDE="$REAL_LOG" STAGED_OVERRIDE="" render 1 >/dev/null 2>&1
check "a restart in a browser the renderer found writes to the record named" \
    "$([ -s "$REAL_LOG" ] && echo written || echo empty)" "written"
rm -rf "$WORK/home"
FOUND_OVERRIDE=1 render 1 >/dev/null 2>&1
check "and with none named, to the default record under the home directory" \
    "$([ -s "$WORK/home/Library/Logs/Ovation/browser-restarts.tsv" ] && echo written || echo empty)" "written"

# ---------------------------------------------------------------------------
# AND CI'S RECORD LEAVES THE RUNNER (ovation#332).
#
# A CI job runs on a fresh runner every time, so a file under its home directory
# is destroyed with the machine and records nothing anybody can count. The job
# names the record, keeps it as an artifact, and a second workflow carries what
# it holds to the tracker, which is the only store in this system that does not
# expire.
#
# THE ARTIFACT'S NAME IS ONE FACT IN TWO FILES and nothing in YAML can derive one
# from the other, so the agreement is asserted here rather than left to be
# noticed the day a restart is written down and reported to nobody (L41, L58).
CI_YML=".github/workflows/ci.yml"
RESTARTS_YML=".github/workflows/browser-restarts.yml"
RESTARTS_SH="scripts/report-browser-restarts.sh"
check "the CI job names the record, so it lands somewhere the job can keep" \
    "$(grep -c 'OVATION_RENDER_RESTART_LOG' "$CI_YML")" "1"
# Each side's name is READ OUT of its own file and the two are compared, rather
# than both being compared against a name written a third time here, which would
# only ever prove this suite agrees with itself (L70).
# READ FROM INSIDE A FUNCTION, and that is not a style choice. These awk programs
# name their own first FIELD as $1, and the rule in test-test-harness.sh that refuses
# a suite reading its own first ARGUMENT matches an unindented $1 whatever it
# belongs to. It refused this file until these moved, which is the same over match
# ovation#344 records for a quoted heredoc's body.
kept_artifact() {
    awk '/uses: actions\/upload-artifact/ { seen = 1 } seen && $1 == "name:" { sub(/^ *name: /, ""); print; exit }' "$CI_YML"
}
# READ FROM THE SCRIPT the workflow runs, since ovation#352 moved the decision
# out of YAML: the name lives beside the code that asks for it, and the other
# side of the pair is still CI's own upload step.
asked_artifact() {
    awk -F'"' '$0 ~ /^ARTIFACT=/ { print $2; exit }' "$RESTARTS_SH"
}
KEPT_AS="$(kept_artifact)"
ASKED_FOR="$(asked_artifact)"
check "and CI keeps each part's record as an artifact with a name of its own" \
    "$([ -n "$KEPT_AS" ] && echo "$KEPT_AS" || echo "nothing is uploaded")" 'browser-restarts-${{ matrix.part }}'
check "and the reporting workflow asks for the artifact CI actually keeps" \
    "$([ -n "$ASKED_FOR" ] && [ "$ASKED_FOR-" = "${KEPT_AS%%\$*}" ] && echo agree || echo "kept as $KEPT_AS, asked for $ASKED_FOR")" \
    "agree"
# AND IT MAY NOT OPEN AN ISSUE, which is Dan's decision of 2026-09-15 and the one
# thing about this workflow that cannot be read off its own words: `stands` files
# one when none is open and `recurred` refuses to, and they differ by a word.
check "the reporting workflow adds to an issue and never files one" \
    "$([ "$(grep -cE '^ *"\$\{REPORTER\}" recurred' "$RESTARTS_SH")" = "1" ] && [ "$(grep -cE '"\$\{REPORTER\}" stands' "$RESTARTS_SH")" = "0" ] && echo adds || echo files)" \
    "adds"
check "and it reports through the one script that owns reporting, not its own gh issue calls" \
    "$([ "$(grep -c 'report-finding.sh' "$RESTARTS_SH")" -ge 1 ] \
        && [ "$(grep -h 'gh issue' "$RESTARTS_SH" "$RESTARTS_YML" | grep -c .)" -eq 0 ] && echo through || echo "its own")" \
    "through"

harness_end
