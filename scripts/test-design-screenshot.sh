#!/bin/bash
# The suite for scripts/build-design-screenshot.sh.
#
# ovation#178. What has to be right about this is the STALENESS answer, because
# the picture it renders is a convenience and the claim beside it is not: a
# derived artifact committed next to its source is a standing claim that it is
# current, and nothing enforced that claim (L422). So every case below drives
# the check into one of its outcomes and asserts the outcome by name.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
. scripts/lib/rendered-run.sh
harness_begin "design screenshot tests" 24

TARGET="scripts/build-design-screenshot.sh"
require_target "$TARGET"
require_target "docs/design/invoice-list.html"
harness_temp_dir WORK

# It answers 3 when it has nothing to render in or nothing to crop with, and
# that is the first thing to establish: every assertion below would otherwise be
# measuring the absence of a tool rather than the presence of a defect.
# It skips only when the check names the browser as missing; any other 3 is a
# fault and refuses the suite (harness_require_browser, ovation#561).
harness_require_browser \
    "no headless browser or no Pillow, so nothing can be rendered or cropped" \
    "npx playwright install chromium, and python3 -m pip install Pillow" \
    --or "Pillow is not installed" python3 "$TARGET" --check

fresh() {
    local at="$WORK/$1"
    rm -rf "$at" && mkdir -p "$at" && cp -R docs/design/. "$at/"
    printf '%s' "$at"
}
drawn() { rendered_run "$WORK/drawn-$1" env OVATION_DESIGN_ROOT="$2" python3 "$TARGET" "${@:3}"; }
drew() { cat "$WORK/drawn-$1.out"; }

# ---------------------------------------------------------------------------
# The committed picture, which must be current.
# ---------------------------------------------------------------------------
drawn committed "$(pwd)/docs/design" --check
check_rendered_status "the committed picture is the layout the file draws" \
    "$WORK/drawn-committed" 0
check_rendered_count "and the answer says how much it compared" \
    "$WORK/drawn-committed" 'element(s) inside the screen' 1

# ---------------------------------------------------------------------------
# THE CASE THIS EXISTS FOR: the design file's SCREEN changes and the picture
# does not. On 2026-09-09 that state stood for four settled rounds.
# ---------------------------------------------------------------------------
MOVED="$(fresh moved)"
python3 - "$MOVED" <<'PYEOF'
import sys
path = sys.argv[1] + "/invoice-list.html"
text = open(path).read()
old = ".row { display: grid; grid-template-columns: var(--cols); gap: 14px; align-items: baseline; padding: 8px 24px;"
assert old in text, "the mutation matched nothing, so this case tests nothing"
open(path, "w").write(text.replace(
    old, ".row { display: grid; grid-template-columns: var(--cols); gap: 14px; "
         "align-items: baseline; padding: 18px 24px;", 1))
PYEOF
drawn moved "$MOVED" --check
check_rendered_status "a screen drawn differently makes the picture stale" \
    "$WORK/drawn-moved" 1
check_rendered_count "and the answer says STALE rather than refusing for some other reason" \
    "$WORK/drawn-moved" '^STALE: ' 1
check_rendered_count "and it names the remedy" \
    "$WORK/drawn-moved" 'Re-render with' 1
drawn moved-2 "$MOVED"
check_rendered_status "re-rendering makes it current again" \
    "$WORK/drawn-moved-2" 0
drawn moved-3 "$MOVED" --check
check_rendered_status "and the check then passes" \
    "$WORK/drawn-moved-3" 0

# ---------------------------------------------------------------------------
# EDITING THE RECORD'S PROSE IS NOT STALENESS. This is what makes the check
# worth having rather than one people learn to skip: the file is a page of
# writing wrapped around a rendering, and the prose changes far more often than
# the screen does. A stamp on the FILE would fire on every one of those.
# ---------------------------------------------------------------------------
PROSE="$(fresh prose)"
python3 - "$PROSE" <<'PYEOF'
import sys
path = sys.argv[1] + "/invoice-list.html"
text = open(path).read()
old = "<div class=\"stage\" id=\"stage\">"
assert old in text, "the mutation matched nothing, so this case tests nothing"
open(path, "w").write(text.replace(
    old, "<p>A sentence added to the record, outside the screen.</p>\n" + old, 1))
PYEOF
drawn prose "$PROSE" --check
check_rendered_status "editing the record's prose leaves the picture current" \
    "$WORK/drawn-prose" 0

# ---------------------------------------------------------------------------
# THE PICTURE AND ITS SIDECAR ARE TWO FILES, and nothing else would notice one
# of them being replaced by hand.
# ---------------------------------------------------------------------------
NOPIC="$(fresh nopic)"
rm -f "$NOPIC/invoice-list.png"
drawn nopic "$NOPIC" --check
check_rendered_status "a picture that is not there at all is stale" \
    "$WORK/drawn-nopic" 1
check_rendered_count "and says so in its own words" \
    "$WORK/drawn-nopic" 'is not there at all' 1

NOSIDE="$(fresh noside)"
rm -f "$NOSIDE/invoice-list.png.layout"
drawn noside "$NOSIDE" --check
check_rendered_status "a picture with nothing recording what it came from is stale" \
    "$WORK/drawn-noside" 1
check_rendered_count "and that cause has its own sentence" \
    "$WORK/drawn-noside" 'nothing records which layout' 1

RESIZED="$(fresh resized)"
python3 - "$RESIZED" <<'PYEOF'
import sys
from PIL import Image
path = sys.argv[1] + "/invoice-list.png"
with Image.open(path) as image:
    image.resize((image.width // 2, image.height // 2)).save(path)
PYEOF
drawn resized "$RESIZED" --check
check_rendered_status "a picture replaced by one of a different size is stale" \
    "$WORK/drawn-resized" 1
check_rendered_count "and the size is the cause it names" \
    "$WORK/drawn-resized" 'one of the two was replaced without the other' 1

# ---------------------------------------------------------------------------
# THE CROP COMES FROM THE PAGE, not from typed offsets, which is the fragility
# the issue names. A screen of a different width produces a picture of a
# different width, with nothing adjusted by hand.
# ---------------------------------------------------------------------------
NARROW="$(fresh narrow)"
python3 - "$NARROW" <<'PYEOF'
import sys
path = sys.argv[1] + "/invoice-list.html"
text = open(path).read()
old = ".screen { width: 1120px;"
assert old in text, "the mutation matched nothing"
open(path, "w").write(text.replace(old, ".screen { width: 900px;", 1))
PYEOF
REAL_BROWSER="$(python3 -c 'import sys; sys.path.insert(0, "scripts/lib"); import design_render; print(design_render.find_browser())')"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> %q\nexec %q "$@"\n' "$WORK/starts" "$REAL_BROWSER" > "$WORK/noted-browser"
chmod +x "$WORK/noted-browser"
OVATION_HEADLESS_BROWSER="$WORK/noted-browser" drawn narrow "$NARROW"
check_rendered_status "a narrower screen renders a narrower picture" \
    "$WORK/drawn-narrow" 0
check "at twice the width the page reported, with nothing typed" \
    "$(drew narrow | sed -n 's/.*at \([0-9]*\)x.*/\1/p')" "1800"
check "and the picture is taken by the browser that measured the page, never by a second one" \
    "$(grep -q -- '--remote-debugging-pipe' "$WORK/starts" && echo started):$(grep -c -v -- '--remote-debugging-pipe' "$WORK/starts")" "started:0"

# ---------------------------------------------------------------------------
# A FOLDER NAME THE BROWSER WOULD READ AS PART OF A URL (ovation#666, L740).
# A path pasted after "file://" unencoded lets a "#" in any folder name cut the
# rest off as a fragment, so the browser loads the folder above instead. Compared against the same file
# rendered from a plain folder in the same run, so nothing machine dependent
# enters the comparison.
# ---------------------------------------------------------------------------
PLAIN="$(fresh plain)"
ODD="$(fresh 'odd name #1 50% ?')"
drawn plain "$PLAIN"
check_rendered_status "a design root under a plain folder renders" \
    "$WORK/drawn-plain" 0
drawn odd "$ODD"
check_rendered_status "a design root under a folder with a space, a hash, a percent and a question mark renders" \
    "$WORK/drawn-odd" 0
check "and it is a picture of the same screen, not of whatever the URL was cut to" \
    "$(python3 - "$PLAIN/invoice-list.png" "$ODD/invoice-list.png" <<'PYEOF'
import sys
from PIL import Image, ImageChops
with Image.open(sys.argv[1]) as a, Image.open(sys.argv[2]) as b:
    if a.size != b.size:
        print("sizes differ: %s and %s" % (a.size, b.size))
    else:
        box = ImageChops.difference(a.convert("RGB"), b.convert("RGB")).getbbox()
        print("same" if box is None else "differs within %s" % (box,))
PYEOF
)" "same"

DYING="$(fresh dying)"
cat > "$WORK/dies-at-the-picture.py" <<'PYEOF'
import os
import runpy
import sys

sys.path.insert(0, os.path.join(os.getcwd(), "scripts", "lib"))
import design_render

asked = []
before = design_render.Browser.call


def call(self, method, *words, **named):
    if method == "Page.captureScreenshot":
        asked.append(method)
        self.proc.kill()
        self.proc.wait()
    return before(self, method, *words, **named)


design_render.Browser.call = call
sys.argv = [sys.argv[1]]
try:
    runpy.run_path(sys.argv[0], run_name="__main__")
except SystemExit as ended:
    sys.exit(ended.code if asked else "the shared browser was never asked for the picture")
PYEOF
check_exit "a browser that stops as the picture is taken cannot measure" \
    3 env OVATION_RENDER_RESTART_LOG="$WORK/restarts.tsv" OVATION_DESIGN_ROOT="$DYING" python3 "$WORK/dies-at-the-picture.py" "$TARGET"
check "and the committed picture is left as it was" \
    "$(cmp "$DYING/invoice-list.png" docs/design/invoice-list.png && cmp "$DYING/invoice-list.png.layout" docs/design/invoice-list.png.layout && echo same)" "same"

# ---------------------------------------------------------------------------
# NOTHING TO RENDER IS NOT A PASS (L98).
# ---------------------------------------------------------------------------
check_exit "a design root with no such file cannot measure" \
    2 env OVATION_DESIGN_ROOT="$WORK/nowhere" python3 "$TARGET" --check
check_exit "and a browser that is not there cannot measure either" \
    3 env OVATION_HEADLESS_BROWSER="$WORK/no-such-browser" python3 "$TARGET" --check

harness_end
