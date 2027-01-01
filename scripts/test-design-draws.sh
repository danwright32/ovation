#!/bin/bash
# The suite for scripts/check-design-draws.sh.
#
# ovation#141. Every claim in that harness is about a fault that once shipped,
# and a guard is only real once it has been seen to fail (L1). So each case here
# plants ONE defect in a copy of a committed design file and asserts that the
# claim written for it, and no other, is the one that fires: a defect large
# enough to break everything makes every claim fail and is indistinguishable
# from the one that should have (L154).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "design rendering checks" 103

TARGET="scripts/check-design-draws.sh"
require_target "$TARGET"
require_target "docs/design/invoice-pdf.html"
harness_temp_dir WORK

# The check answers 3 when it has nothing to render in, and that is the first
# thing to establish: every assertion below would otherwise be measuring the
# absence of a browser rather than the presence of a defect.
# It skips only when the check names the browser as missing; any other 3 is a
# fault and refuses the suite (harness_require_browser, ovation#561).
harness_require_browser \
    "no headless browser, so nothing can be rendered and no claim here proves anything" \
    "npx playwright install chromium, or set OVATION_HEADLESS_BROWSER" \
    python3 "$TARGET" docs/design/invoice-pdf.html

# ONE WIDTH FOR THE PLANTED CASES, so a mutation reports one failure rather than
# one per width and the count below stays readable. The committed record is run
# at both, which is the run that matters.
#
# EACH PLANTED FILE IS RENDERED ONCE (ovation#282), and its status, the claims
# that fired and anything else asked of it are read from that one run, which is
# quoted whenever an answer does not match. Asking each question of a separate
# render left the invoice suite with `got ''` on CI and no record of what the
# render that answered had said.
. scripts/lib/rendered-run.sh
case_of() { printf '%s' "${1%.html}"; }
judge() { rendered_run "$(case_of "$1")" env OVATION_DESIGN_WIDTHS=1440 python3 "$TARGET" "$1"; }
fired() { rendered_claims "$(case_of "$1")" 's/^  FAIL [^:]*: \([^:]*\): .*/\1/p'; }

mutate() {
    # $1 destination, $2 sed expression, $3 a pattern the result must contain.
    # A mutation that matched NOTHING leaves a healthy file and every claim
    # holds, which reads exactly like a guard that works (L100).
    sed "$2" docs/design/"$4" > "$1"
    grep -c "$3" "$1"
}

# ---------------------------------------------------------------------------
# The committed record, which is the case that proves the claims are not simply
# always failing.
# ---------------------------------------------------------------------------
rendered_run "$WORK/healthy" python3 "$TARGET"
check_rendered_status "the committed design record passes at both widths" "$WORK/healthy" "0"
check "and the verdict names both widths" \
    "$(grep -c '1440px and 1280px' "$WORK/healthy.out")" "1"
check "and says how many marked blocks of figures it judged" \
    "$(grep -c 'marked block(s) of figures were judged' "$WORK/healthy.out")" "1"
check "and how many controls it pressed" \
    "$(grep -c 'control(s) pressed across those renders' "$WORK/healthy.out")" "1"
HEALTHY="$(sed -n 's/^OK: all \([0-9]*\) claim.*/\1/p' "$WORK/healthy.out")"
check "with more than one claim in it" \
    "$([ "${HEALTHY:-0}" -ge 20 ] && echo many)" "many"

# ---------------------------------------------------------------------------
# 1. THE CONSOLE, when the page throws while it is being DRIVEN. This is
#    ovation#170 exactly: a line carrying an explicitly empty hours value made
#    the invoice PDF render as a blank white sheet, and the only fixture with
#    such a line was three buttons from the one the page opens on.
# ---------------------------------------------------------------------------
THREW="$WORK/threw.html"
check "the hours guard is where the mutation expects it" \
    "$(mutate "$THREW" 's|r.append(mk("td", "r", l.hours == null ? "" : hours(l.hours)));|r.append(mk("td", "r", l.hours !== undefined ? hours(l.hours) : ""));|' 'hours(l.hours) : ""' invoice-pdf.html)" "1"
judge "$THREW"
check_rendered_status "a page that throws while being driven is refused" "$(case_of "$THREW")" "1"
check "and the claim that fired names the console under driving" \
    "$(fired "$THREW")" "the console is still silent after every control has been pressed;"

# ---------------------------------------------------------------------------
# 1b. A CONTROL AN EARLIER PRESS REMOVED (ovation#184). The pass used to press
#     every control in ONE page, in document order, so a control that an
#     earlier press took off the page was pressed while detached, where a
#     handler listening on the document never hears it. The invoice screen's do
#     not bill confirmation replaces its whole foot that way. Here the first
#     button empties the panel the second one sits in, and pressing the second
#     one while it is ON the page throws, which only a press from the page at
#     rest can reach.
# ---------------------------------------------------------------------------
REMOVED="$WORK/removed.html"
cat > "$REMOVED" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>x</title></head><body>
<div class="panel">
  <button type="button" onclick="document.querySelector('.later').innerHTML = '<p>asked</p>'">Do not bill</button>
  <div class="later"><button type="button" id="after">Send</button></div>
</div>
<script>
document.addEventListener("click", function (e) {
  if (e.target && e.target.id === "after") { notDefinedAnywhere(); }
});
</script>
<div>
HTML
for i in $(seq 1 60); do printf '<span>filler %s</span>\n' "$i" >> "$REMOVED"; done
printf '</div></body></html>\n' >> "$REMOVED"
judge "$REMOVED"
check_rendered_status "a control that throws only while on the page is refused, even after an earlier press removes it" \
    "$(case_of "$REMOVED")" "1"
check "and the claim that fired names the console under driving" \
    "$(fired "$REMOVED")" "the console is still silent after every control has been pressed;"

# ---------------------------------------------------------------------------
# 2. THE CONSOLE AT REST, which is a different claim and needs the catcher
#    installed BEFORE the page's own scripts.
# ---------------------------------------------------------------------------
NOISY="$WORK/noisy.html"
check "the page's opening script is where the mutation expects it" \
    "$(mutate "$NOISY" 's|<body>|<body><script>console.error("something the page said");</script>|' 'something the page said' invoice-pdf.html)" "1"
judge "$NOISY"
check_rendered_status "a page that logs an error at rest is refused" "$(case_of "$NOISY")" "1"
check_rendered_count "and the at rest console claim is one of the ones that fired" \
    "$(case_of "$NOISY")" 'the console said nothing' "1"

# ---------------------------------------------------------------------------
# 3. CONTENT CUT OFF WITH NO WAY TO REACH IT. The fault that deleted the invoice
#    screen's right hand side: a stage narrower than the window it holds.
# ---------------------------------------------------------------------------
CUT="$WORK/cut.html"
check "the screen's width is where the mutation expects it" \
    "$(mutate "$CUT" 's|^\.screen { width: 1120px;|.screen { width: 820px;|' 'width: 820px' invoice.html)" "1"
judge "$CUT"
check_rendered_status "a screen that cuts off what it holds is refused" "$(case_of "$CUT")" "1"
check_rendered_count "and the claim that fired names the unreachable content" \
    "$(case_of "$CUT")" 'nothing hides content there is no way to reach' "1"

# ---------------------------------------------------------------------------
# 4. A PAGE THAT SCROLLS SIDEWAYS.
# ---------------------------------------------------------------------------
WIDE="$WORK/wide.html"
check "the page body is where the mutation expects it" \
    "$(mutate "$WIDE" 's|<body>|<body><div style="width:3000px;height:4px"></div>|' 'width:3000px' invoice-pdf.html)" "1"
judge "$WIDE"
check_rendered_status "a page that scrolls sideways is refused" "$(case_of "$WIDE")" "1"
check_rendered_count "and the claim that fired names the sideways scroll" \
    "$(case_of "$WIDE")" 'the page does not scroll sideways' "1"

# ---------------------------------------------------------------------------
# 5. A FIGURE OFF THE SHARED RIGHT EDGE, which the record has had to fix twice.
# ---------------------------------------------------------------------------
EDGE="$WORK/edge.html"
check "the money row is where the mutation expects it" \
    "$(mutate "$EDGE" 's|r.append(mk("span", "num", v));|r.append(mk("span", "num", v)); if (k === "Subtotal") r.lastChild.style.marginRight = "24px";|' 'marginRight' invoice-pdf.html)" "1"
judge "$EDGE"
check_rendered_status "a figure off the shared right edge is refused" "$(case_of "$EDGE")" "1"
check "and the claim that fired names the right edge" \
    "$(fired "$EDGE")" "every figure in a block that says its figures line up does;"

# ---------------------------------------------------------------------------
# 5b. ONE INVOICE DRAWN TWICE IN ONE LIST (ovation#190). The waiting group MOVES
#     its rows: it collects them, draws them under its band, and the loop that
#     draws the ordinary groups skips them. Take away that skip and each of them
#     is drawn twice, which is exactly the version that reached Dan on 2026-09-10
#     in a design round, under a header saying 2. Every row still read as correct
#     on its own; the fault existed only in the list as a whole, which is the one
#     place nobody reads, and no check could see it.
# ---------------------------------------------------------------------------
TWICE="$WORK/twice.html"
check "the line that MOVES the waiting rows is where the mutation expects it" \
    "$(mutate "$TWICE" 's|      if (isWaiting(r)) return;|      if (false) return;|' 'if (false) return;' invoice-list.html)" "1"
judge "$TWICE"
check_rendered_status "a list drawing one invoice twice is refused" "$(case_of "$TWICE")" "1"
check "and the claim that fired names the invoice drawn twice" \
    "$(fired "$TWICE")" "no invoice is drawn twice in one list;"

# ---------------------------------------------------------------------------
# 5c. A PAGE WITH NO DOCTYPE (ovation#194). Three of the five design files had
#     none until 2026-09-10, so every browser rendered them in QUIRKS mode while
#     two rendered in standards, and the two modes lay out a line box by
#     different rules: the same markup measured 37.95px in one file and 41.06px
#     in the other, with every computed property identical. Nothing could see it,
#     and any check that renders a file and compares it with anything else was
#     measuring the mode as well as the design.
#
#     THE CLAIM IS ABOUT THE MODE, NOT THE TEXT. A file can carry the string and
#     still land in quirks mode, so the rendered `document.compatMode` is what is
#     asserted rather than a grep for the declaration (L63).
# ---------------------------------------------------------------------------
QUIRKS="$WORK/quirks.html"
check "the doctype is where the mutation expects it" \
    "$(mutate "$QUIRKS" '1{/<!doctype html>/d;}' '^<html lang="en">' review-send.html)" "1"
judge "$QUIRKS"
check_rendered_status "a design file that renders in quirks mode is refused" "$(case_of "$QUIRKS")" "1"
check "and the claim that fired names the rendering mode" \
    "$(fired "$QUIRKS")" "the page renders in standards mode;"

# ---------------------------------------------------------------------------
# 6. A PAGE THAT DREW ALMOST NOTHING. Without this every claim above passes
#    vacuously over an empty page, which is the shape L98 exists for.
# ---------------------------------------------------------------------------
EMPTY="$WORK/empty.html"
printf '<!doctype html>\n<html><head><title>x</title></head><body><p>one</p></body></html>\n' > "$EMPTY"
judge "$EMPTY"
check_rendered_status "a page that drew almost nothing is refused" "$(case_of "$EMPTY")" "1"
check_rendered_count "and the claim that fired says so" \
    "$(case_of "$EMPTY")" 'the page drew something' "1"

# ---------------------------------------------------------------------------
# 7. EVERY WINDOW IS ALSO DRAWN AT THE APP'S MINIMUM WIDTH (ovation#110). Dan
#    works at half screen, so 860 is a width these screens are really seen at,
#    and until this they were only ever judged at 1064. The number is read from
#    the app's own constant, so the check and the window cannot disagree.
# ---------------------------------------------------------------------------
check "the committed record passes at the app's minimum window" \
    "$(grep -c "at the 860 point minimum window" "$WORK/healthy.out")" "1"

# A WINDOW THAT IGNORES THE WIDTH it is asked for is the positive control: a
# pass at the minimum means nothing if the window was never drawn at it (L159).
FIXED="$WORK/fixed-window.html"
check "the window's width is where the mutation expects it" \
    "$(mutate "$FIXED" 's|width: var(--win-width);|width: 1064px;|' '^ *width: 1064px;' clients.html)" "1"
judge "$FIXED"
check_rendered_status "a window that will not draw at the minimum is refused" "$(case_of "$FIXED")" "1"
check_rendered_count "and the claim that fired names the minimum width" \
    "$(case_of "$FIXED")" 'the window draws at the minimum width' "1"

# THE CLIENTS SCREEN WITHOUT ITS NARROW RULE is the fault this was filed for:
# the right hand pane scrolled sideways and every shoot was squeezed to nothing.
SIDEWAYS="$WORK/clients-sideways.html"
check "the Clients narrow rule is where the mutation expects it" \
    "$(grep -c '^@container win' docs/design/clients.html):$(sed '/^@container win (max-width: 1019px) { \.drow /d' docs/design/clients.html > "$SIDEWAYS"; grep -c '^@container win' "$SIDEWAYS")" "1:0"
judge "$SIDEWAYS"
check_rendered_status "a pane that scrolls sideways at the minimum is refused" "$(case_of "$SIDEWAYS")" "1"
check_rendered_count "and one claim names the sideways scroll inside the window" \
    "$(case_of "$SIDEWAYS")" 'nothing in the window scrolls sideways' "1"
check_rendered_count "and another names the squeezed names" \
    "$(case_of "$SIDEWAYS")" 'no name is squeezed to nothing' "1"

# THE INVOICE LIST AS IT WAS BEFORE ovation#110: a client that never gives way
# and no narrow rule. At the minimum it squeezes the shoot to nothing in half
# its rows while nothing scrolls, which only the squeeze claim can see. Both
# halves are needed: since the client gives way, removing the narrow rule alone
# cuts shoots short without squeezing any to nothing.
SQUEEZED="$WORK/list-squeezed.html"
check "the invoice list's client rule and narrow rule are where the mutation expects them" \
    "$(grep -c -e '^ \.row \.client { .* flex: 1 1 0; min-width: 5ch;' -e '^@container win (max-width: 899px) { \.row \.who ' docs/design/invoice-list.html):$(sed -e '/^@container win (max-width: 899px) { \.row \.who /d' -e 's/^\( \.row \.client { .*white-space: nowrap;\) flex: 1 1 0; min-width: 5ch; overflow: hidden; text-overflow: ellipsis; }/\1 }/' docs/design/invoice-list.html > "$SQUEEZED"; grep -c -e '^ \.row \.client { .* flex: 1 1 0;' -e '^@container win' "$SQUEEZED")" "2:0"
judge "$SQUEEZED"
check_rendered_status "a list whose shoots vanish at the minimum is refused" "$(case_of "$SQUEEZED")" "1"
check_rendered_count "and the claim that fired names the squeezed names" \
    "$(case_of "$SQUEEZED")" 'no name is squeezed to nothing' "1"

# THE MINIMUM COMES FROM THE APP, and a source that does not say it is not a
# pass at some default (L168).
printf 'enum OvationWindow {}\n' > "$WORK/no-minimum.swift"
# AND NEVER AS "CANNOT MEASURE", which is exit 3, the answer this suite reads as
# no browser at all: a tree missing the source then skipped every case and
# reported healthy nothing (L11).
check_exit "a window source with no minimum is used wrongly, never a missing browser" \
    2 env OVATION_WINDOW_SOURCE="$WORK/no-minimum.swift" python3 "$TARGET" docs/design/clients.html
check "and it names the file it read" \
    "$(OVATION_WINDOW_SOURCE="$WORK/no-minimum.swift" python3 "$TARGET" docs/design/clients.html 2>&1 | grep -c 'no-minimum.swift')" "1"
printf 'enum OvationWindow {\n    // static let minimumWidth: CGFloat = 900\n    static let said = "static let minimumWidth: CGFloat = 900"\n}\n' > "$WORK/spoken-minimum.swift"
check_exit "a minimum written only in a comment and a sentence is no minimum" \
    2 env OVATION_WINDOW_SOURCE="$WORK/spoken-minimum.swift" python3 "$TARGET" docs/design/clients.html

# ---------------------------------------------------------------------------
# NOTHING TO MEASURE IS NOT A PASS, and each way of having nothing is its own
# outcome (L98, L11).
# ---------------------------------------------------------------------------
check_exit "a named file that is not there is refused, never skipped" \
    2 python3 "$TARGET" "$WORK/nowhere.html"
check "and it says which file" \
    "$(python3 "$TARGET" "$WORK/nowhere.html" 2>&1 | grep -c 'no such design file')" "1"
check_exit "an empty design root cannot measure" \
    2 env OVATION_DESIGN_ROOT="$WORK/nothing-here" python3 "$TARGET"
check_exit "a width list that is not a list of widths is used wrongly" \
    2 env OVATION_DESIGN_WIDTHS='wide' python3 "$TARGET" docs/design/invoice-pdf.html
check_exit "a browser that is not there cannot measure, and is not a pass" \
    3 env OVATION_HEADLESS_BROWSER="$WORK/no-such-browser" python3 "$TARGET" \
        docs/design/invoice-pdf.html
check "and says so rather than reporting health" \
    "$(OVATION_HEADLESS_BROWSER="$WORK/no-such-browser" python3 "$TARGET" \
        docs/design/invoice-pdf.html 2>&1 | grep -c 'CANNOT MEASURE')" "1"

# ---------------------------------------------------------------------------
# THE BROWSER LOOKUP KNOWS BOTH PLATFORMS (ovation#160).
#
# These checks now run in the Linux CI parts as well as on Dan's Mac, and
# playwright puts its browsers under a different cache root and a different per
# platform directory on each. A lookup that knew only the Mac paths would answer
# "no browser" on the runner, so all three checks would go on printing CANNOT
# MEASURE while the workflow looked correct: honest, reading as normal, and the
# exact state ovation#160 exists to end (L400, L98).
#
# THE PLANTED BROWSER IS NEVER RUN. What is under test is where the lookup
# LOOKS, so each case plants an executable file at a real playwright path and
# asserts the lookup returns it.
found_under() {
    # $1 a HOME to search from. Prints the path found, or "nothing".
    HOME="$1" python3 - <<'PYEOF'
import os, sys
sys.path.insert(0, os.path.join(os.getcwd(), "scripts/lib"))
from design_render import find_browser
print(find_browser() or "nothing")
PYEOF
}

LINUX_HOME="$WORK/linux-home"
LINUX_AT="$LINUX_HOME/.cache/ms-playwright/chromium_headless_shell-1200/chrome-linux"
mkdir -p "$LINUX_AT"
printf '#!/bin/sh\nexit 9\n' > "$LINUX_AT/headless_shell"
chmod +x "$LINUX_AT/headless_shell"
check "the lookup finds a browser where playwright puts it on Linux" \
    "$(found_under "$LINUX_HOME")" "$LINUX_AT/headless_shell"

MAC_HOME="$WORK/mac-home"
MAC_AT="$MAC_HOME/Library/Caches/ms-playwright/chromium_headless_shell-1200/chrome-headless-shell-mac-arm64"
mkdir -p "$MAC_AT"
printf '#!/bin/sh\nexit 9\n' > "$MAC_AT/chrome-headless-shell"
chmod +x "$MAC_AT/chrome-headless-shell"
check "and where it puts one on macOS" \
    "$(found_under "$MAC_HOME")" "$MAC_AT/chrome-headless-shell"

# The refusal is a raised CannotMeasure, so python prints the message twice: once
# in the traceback's source line and once as the exception. Both lines are the
# refusal; what matters is that a browser IS on this machine and was not
# returned (L320).
check "a NAMED browser that is not there is refused, never fallen back from" \
    "$(OVATION_HEADLESS_BROWSER="$WORK/no-such-browser" found_under "$LINUX_HOME" 2>&1 \
        | grep -c 'which is not there')" "2"

# A BROWSER THAT COULD NOT RENDER SAYS WHY (ovation#160). The first CI run of
# these checks reported `browser exit -6`, which is the signal and not the
# cause: chromium aborts under its own sandbox on a hosted ubuntu runner. A
# refusal whose message does not say what happened leaves whoever reads it with
# the same command and no way to learn why (L148).
BAD_BROWSER="$WORK/refuses.sh"
printf '#!/bin/sh\necho "the browser is unhappy about something" >&2\nexit 6\n' > "$BAD_BROWSER"
chmod +x "$BAD_BROWSER"
check_exit "a browser that renders nothing cannot measure" \
    3 env OVATION_HEADLESS_BROWSER="$BAD_BROWSER" python3 "$TARGET" \
        docs/design/invoice-pdf.html
check "and the browser's own complaint is in the message" \
    "$(OVATION_HEADLESS_BROWSER="$BAD_BROWSER" python3 "$TARGET" \
        docs/design/invoice-pdf.html 2>&1 | grep -c 'the browser is unhappy about something')" "1"
check "and so is the exit code it left" \
    "$(OVATION_HEADLESS_BROWSER="$BAD_BROWSER" python3 "$TARGET" \
        docs/design/invoice-pdf.html 2>&1 | grep -c 'browser exit 6')" "1"

SILENT_BROWSER="$WORK/silent.sh"
printf '#!/bin/sh\nexit 0\n' > "$SILENT_BROWSER"
chmod +x "$SILENT_BROWSER"
check_exit "a browser that says nothing at all still cannot measure" \
    3 env OVATION_HEADLESS_BROWSER="$SILENT_BROWSER" python3 "$TARGET" \
        docs/design/invoice-pdf.html
check "and the message says it said nothing rather than leaving a blank" \
    "$(OVATION_HEADLESS_BROWSER="$SILENT_BROWSER" python3 "$TARGET" \
        docs/design/invoice-pdf.html 2>&1 | grep -c 'and said nothing')" "1"

# NO PAGE AND A PAGE WITHOUT A REPORT ARE DIFFERENT FAULTS (ovation#282). Both
# used to read "the page rendered but the probe wrote nothing", which was false
# for the first: a browser that returned nothing rendered no page, and the probe
# never had one to run in. The second is the one worth chasing, since the page
# came back and the report did not, so each is named, with what came back.
check "a browser that returned no page at all says so, rather than blaming the probe" \
    "$(OVATION_HEADLESS_BROWSER="$SILENT_BROWSER" python3 "$TARGET" \
        docs/design/invoice-pdf.html 2>&1 | grep -c 'returned no page at all')" "1"
# A PAGE WITH NO REPORT needs a browser that returns a page, and since
# ovation#183 the renderer drives the browser over the DevTools pipe rather than
# reading --dump-dom, so the stand-in speaks just enough of that protocol: it
# opens a page, fires its load, and hands back a document the probe never wrote
# into. FAKE_BROWSER_MODE=silent makes it take every message and answer none,
# which is the browser that hangs.
FAKE_BROWSER="$WORK/fake-devtools-browser.py"
cat > "$FAKE_BROWSER" <<'PYEOF'
#!/usr/bin/env python3
import json, os, sys
mode = os.environ.get("FAKE_BROWSER_MODE", "page")
if "--remote-debugging-pipe" not in sys.argv:
    sys.exit(5)
inbox, outbox, buf, url = 3, 4, b"", "about:blank"
def move_clock():
    path = os.environ["OVATION_CLOCK"]
    with open(path) as handle:
        now = int(handle.read().split()[0])
    with open(path + ".moved", "w") as handle:
        handle.write("%d\n" % (now + 1))
    os.replace(path + ".moved", path)
def send(msg):
    os.write(outbox, json.dumps(msg).encode() + b"\0")
while True:
    chunk = os.read(inbox, 65536)
    if not chunk:
        sys.exit(0)
    buf += chunk
    while b"\0" in buf:
        raw, buf = buf.split(b"\0", 1)
        if mode == "silent":
            move_clock()
            continue
        msg = json.loads(raw)
        method, session, result, events = msg.get("method"), msg.get("sessionId"), {}, []
        if method == "Target.createTarget":
            # REFUSED AS THE LINUX RUNNER'S BROWSER REFUSED IT, word for word, on
            # the first CI run of the one browser renderer (PR 310): a size asked
            # for on a page that is not a new window. The Mac browser accepted
            # it, so nothing on the machine that pushes could see it.
            params = msg.get("params", {})
            if ("width" in params or "height" in params) and not params.get("newWindow"):
                send({"id": msg["id"], "error": {"code": -32000,
                      "message": "Target position can only be set for new windows"}})
                continue
            result = {"targetId": "T1"}
        elif method == "Target.attachToTarget":
            result = {"sessionId": "S1"}
        elif method == "Page.navigate":
            url = msg["params"]["url"]
            result = {"frameId": "F1"}
            events = ["Page.loadEventFired"]
        elif method == "Runtime.evaluate":
            # Loaded, at the address asked for, and no report written into it.
            move_clock()
            result = {"result": {"type": "object", "value": {
                "href": url, "ready": "complete", "report": None, "bytes": 52}}}
        elif method == "Browser.close":
            send({"id": msg["id"], "result": {}})
            sys.exit(0)
        reply = {"id": msg["id"], "result": result}
        if session:
            reply["sessionId"] = session
        send(reply)
        for name in events:
            send({"method": name, "params": {}, "sessionId": "S1"})
PYEOF
chmod +x "$FAKE_BROWSER"
harness_clock RENDER_CLOCK
OVATION_CLOCK="$RENDER_CLOCK" OVATION_HEADLESS_BROWSER="$FAKE_BROWSER" OVATION_RENDER_WAIT_MS=200 python3 "$TARGET" \
    docs/design/invoice-pdf.html > "$WORK/page-without-report.txt" 2>&1
check "a browser that returned a page with no report in it cannot measure" "$?" "3" \
    "$(cat "$WORK/page-without-report.txt")"
check "and it says the page came back and how big it was, without the report" \
    "$(grep -c 'returned a page of [0-9]* bytes with no probe report in it' "$WORK/page-without-report.txt"):$(grep -c 'returned no page at all' "$WORK/page-without-report.txt")" "1:0"

# A BROWSER THAT TAKES THE REQUEST AND NEVER ANSWERS is a wait with no end unless
# the renderer sets one (L110).
FAKE_BROWSER_MODE=silent OVATION_HEADLESS_BROWSER="$FAKE_BROWSER" OVATION_CLOCK="$RENDER_CLOCK" OVATION_RENDER_TIMEOUT=0.5 \
    python3 "$TARGET" docs/design/invoice-pdf.html > "$WORK/hung.txt" 2>&1
check "a browser that never answers cannot measure, rather than hanging" "$?" "3" "$(cat "$WORK/hung.txt")"
check "and it says the browser did not answer, and for how long it was given" \
    "$(grep -c 'the browser did not answer .* within 0.5 seconds' "$WORK/hung.txt")" "1"

# NO BROWSER TO FIND IS CANNOT MEASURE, IN EVERY TOOL THAT RENDERS. The window
# ceiling check once asked for a browser and never looked at the answer, so on a
# machine with none it handed nothing to the renderer and died with a traceback
# and exit 1, a refusal, instead of exit 3. Every tool that renders now starts its
# browser through one call that answers this, and each is driven here with the
# lookup pointed where no browser is, so a tool that goes back to its own lookup
# is named (L613). The screenshot tool runs in --check mode, which only compares:
# should the narrowed lookup ever fail to take, it cannot overwrite the committed
# picture (L2).
NOWHERE="$WORK/no-browser-here/*"
for tool in check-design-draws check-invoice-screen-draws check-clients-screen-draws \
        check-design-tokens-resolve check-design-sidebar-card check-design-window-top \
        check-design-control-inset check-design-decisions-drawn check-design-window-theme; do
    OVATION_BROWSER_GLOBS="$NOWHERE" OVATION_HEADLESS_BROWSER= OVATION_DESIGN_ROOT= \
        python3 "scripts/$tool.sh" > "$WORK/no-browser-$tool.txt" 2>&1
    check "$tool answers cannot measure when no browser can be found" \
        "$?:$(grep -c 'CANNOT MEASURE: no headless browser found' "$WORK/no-browser-$tool.txt")" "3:1" \
        "$(cat "$WORK/no-browser-$tool.txt")"
done
OVATION_BROWSER_GLOBS="$NOWHERE" OVATION_HEADLESS_BROWSER= OVATION_DESIGN_ROOT= \
    python3 scripts/build-design-screenshot.sh --check > "$WORK/no-browser-screenshot.txt" 2>&1
check "the screenshot tool answers cannot measure when no browser can be found" \
    "$?:$(grep -c 'CANNOT MEASURE: no headless browser found' "$WORK/no-browser-screenshot.txt")" "3:1" \
    "$(cat "$WORK/no-browser-screenshot.txt")"
# AND A NARROWED LOOKUP SAYS IT WAS NARROWED. Otherwise the seam inherited by a
# CI job would turn every rendering check into a quiet CANNOT MEASURE, which that
# job reads as a warning (L259, L11).
check "and the refusal names the narrowed lookup as the reason" \
    "$(grep -c 'OVATION_BROWSER_GLOBS' "$WORK/no-browser-check-design-draws.txt")" "1"

# AND EVERY RENDERING SUITE READS THAT ANSWER AS A MISSING BROWSER (ovation#561).
# A suite's probe now skips only on the words the tools print for a missing
# browser, which the harness matches, so each suite is driven here with no browser
# to find and must answer CANNOT MEASURE, exit 2. A tool whose wording drifted
# from the harness's would REFUSE its suite instead, and that is named here
# rather than found on the first machine without a browser (L246). The suites are
# found from the tree, not listed, so the next one is covered too (L41), however
# the call is laid out. This one is left out, since it is the one running, and so
# is the harness's own self test, whose calls are fixtures it writes out.
said_with_status() { cat "$1"; return "$2"; }
for suite_file in $(grep -l -E '^[[:space:]]*harness_require_browser([[:space:]]|$)' scripts/test-*.sh); do
    case "$suite_file" in
        scripts/test-design-draws.sh|scripts/test-test-harness.sh) continue ;;
    esac
    OVATION_BROWSER_GLOBS="$NOWHERE" OVATION_HEADLESS_BROWSER= \
        bash "$suite_file" > "$WORK/no-browser-suite.txt" 2>&1
    suite_status=$?
    check_exit "${suite_file##*/} reads no browser to find as cannot measure, not a fault" \
        2 said_with_status "$WORK/no-browser-suite.txt" "$suite_status"
done

# A COMPLAINT THAT COULD NOT BE READ IS NOT SILENCE (L11). The browser's own
# output is the diagnosis every refusal above quotes, and when reading it fails
# the message may not say the browser said nothing, which nobody measured.
check "a browser whose own output cannot be read is not reported as having said nothing" \
    "$(python3 - <<'PYEOF'
import sys, tempfile
sys.path.insert(0, "scripts/lib")
from design_render import Browser
session = Browser("/no/browser/needed/for/this")
session._stderr = tempfile.TemporaryFile()
session._stderr.close()
print(session._said())
PYEOF
)" "and its own output could not be read"

# ---------------------------------------------------------------------------
# ONE BROWSER PER CHECK, HOWEVER MANY RENDERS (ovation#183). Every render used to
# start its own browser, and a start was most of what a render cost: measured on
# 2026-09-14, 0.13s of a 0.16s render of invoice.html was the start. A check that
# renders every file, at two widths for this one, now starts ONE browser and
# opens each render as a fresh page in it, so no render can see another's
# presses. The count is taken from a wrapper that records each start and then
# runs the real browser, so the renders still really happen and pass.
# ---------------------------------------------------------------------------
REAL_BROWSER="$(python3 -c 'import sys; sys.path.insert(0, "scripts/lib"); import design_render; print(design_render.find_browser() or "")')"
COUNTING="$WORK/counting-browser.sh"
printf '#!/bin/sh\necho started >> "$BROWSER_STARTS"\nexec %q "$@"\n' "$REAL_BROWSER" > "$COUNTING"
chmod +x "$COUNTING"
# A RESTART IS NOT A SECOND BROWSER PER PAGE (ovation#410). The regression this
# count exists to catch is a check starting a browser for every render, which
# ovation#183 removed. A browser that stops answering and is replaced is a
# different event, expected and said out loud by the library ("the browser stopped
# answering ... started a fresh browser"), and counting it here turned a check that
# PASSED into a red build (PR ovation#409, green on a re-run of the same commit).
# So what is asserted is the starts BEYOND the restarts the run itself reported:
# one start plus N reported restarts is healthy, N starts with none reported is
# the regression. $1 the number of starts, $2 the check's own output.
browsers_beyond_restarts() {
    local restarts
    restarts="$(grep -c 'the browser stopped answering' "$2" 2>/dev/null || true)"
    printf '%s' "$(( $1 - ${restarts:-0} ))"
}
printf '==> the browser stopped answering its Page.navigate request, so this started a fresh browser and rendered the page again.\n' \
    > "$WORK/one-restart.out"
: > "$WORK/no-restart.out"
check "one start and no restart is one browser" "$(browsers_beyond_restarts 1 "$WORK/no-restart.out")" "1"
check "two starts with one reported restart is still one browser" \
    "$(browsers_beyond_restarts 2 "$WORK/one-restart.out")" "1"
check "two starts with no restart reported is the regression, a browser per page" \
    "$(browsers_beyond_restarts 2 "$WORK/no-restart.out")" "2"

starts_for() {
    # $1 what the check is held to, $2 the check, then any arguments. Asserts
    # its exit status and how many browsers it started beyond the restarts it
    # reported (ovation#410).
    local what="$1" log="$WORK/starts-$(basename "$2" .sh)"
    shift
    : > "$log"
    rendered_run "$log" env BROWSER_STARTS="$log" OVATION_HEADLESS_BROWSER="$COUNTING" \
        OVATION_DESIGN_ROOT= python3 "$@"
    check "$what" \
        "$RENDERED_STATUS:$(browsers_beyond_restarts "$(grep -c started "$log")" "$log.out")" "0:1" \
        "$(cat "$log.out")"
}
# THIS CHECK IS COUNTED ON ONE FILE, at both widths, which is two renders of the
# page and one more per control it presses (ovation#184): fourteen pages, and
# the committed record is already run in full at the top of this suite. Running
# the whole record again only to count starts would cost six seconds and prove
# nothing fourteen pages do not.
starts_for "this check renders a file at both widths, and presses its controls, in one browser" \
    scripts/check-design-draws.sh docs/design/invoice-pdf.html
starts_for "the token check renders every file in one browser" \
    scripts/check-design-tokens-resolve.sh
starts_for "the sidebar card check renders every rail in one browser" \
    scripts/check-design-sidebar-card.sh
starts_for "the window ceiling check renders every file in one browser" \
    scripts/check-design-window-top.sh
starts_for "the control inset check renders every file and every press in one browser" \
    scripts/check-design-control-inset.sh docs/design/invoice-list.html
starts_for "the decisions check renders every claim in one browser" \
    scripts/check-design-decisions-drawn.sh
starts_for "the window theme check renders every file in both themes in one browser" \
    scripts/check-design-window-theme.sh docs/design/invoice-list.html

# ---------------------------------------------------------------------------
# AND THE LINUX JOB ACTUALLY RUNS THEM (ovation#160). A workflow that installs a
# browser and never uses it, or uses it and never proves it is there, is the
# same silence in a different place.
# ---------------------------------------------------------------------------
WORKFLOW=".github/workflows/ci.yml"
check "the Linux job installs a headless browser" \
    "$(grep -c 'playwright@[0-9.]* install' "$WORKFLOW")" "1"
check "on a pinned version, so an upgrade is a change somebody made" \
    "$(grep -c 'playwright@1\.63\.0 install' "$WORKFLOW")" "1"
check "and the browser download is cached on that version" \
    "$(grep -c 'key: playwright-1\.63\.0-chromium' "$WORKFLOW")" "1"
check "and every rendered check is named as running there" \
    "$(grep -cE '^ *python3 scripts/check-(design-draws|invoice-screen-draws|design-tokens-resolve)\.sh$' \
        "$WORKFLOW")" "3"
# THE FLAGS THAT MAKE IT RUN THERE AT ALL, asserted in the library rather than
# in the workflow, because that is where they live and a workflow that installs
# a browser it cannot start is the same silence in a different place.
check "and the renderer turns off the sandbox chromium cannot build on a runner" \
    "$(grep -c 'no-sandbox' scripts/lib/design_render.py)" "1"
check "only on Linux, so the Mac still renders in the browser Dan uses" \
    "$(grep -c 'sys.platform.startswith("linux")' scripts/lib/design_render.py)" "1"

harness_end
