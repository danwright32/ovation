#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "picture reads tests" 38

TARGET="scripts/check-picture-reads.sh"
SCORES="OvationHostedTests/DesignScore"
SHARED="ChromePicture/window-corner.mjs"
require_target "$TARGET"
require_target "$SCORES/$SHARED"
harness_temp_dir WORK

NODE=""
for candidate in node "$HOME"/.local/state/fnm_multishells/*/bin/node /opt/homebrew/bin/node /usr/local/bin/node; do
    if command -v "$candidate" >/dev/null 2>&1; then NODE="$(command -v "$candidate")"; break; fi
done
check "node is here to run the picture scripts (without it they are not measured, which is a failure)" \
    "$([ -n "$NODE" ] && echo found || echo missing)" "found"
NODE="${NODE:-node}"

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/$SCORES/Panel" "$root/$SCORES/ChromePicture"
    cp "$SCORES/$SHARED" "$root/$SCORES/$SHARED"
    cat > "$root/$SCORES/Panel/chrome-picture.mjs" <<'JS'
import { windowCorner } from "../ChromePicture/window-corner.mjs";
const tools = process.env.TOOLS || "a folder";
// parseFloat(x) || 0 is what this script must never do
const said = "parseFloat(x) || 0";
const measured = read((win) => ({ corner: getComputedStyle(win).borderTopLeftRadius }));
const radius = windowCorner(measured.corner);
if (!Number.isInteger(measured.width) || measured.width === 0) throw new Error(`no width ${said || "at all"}`);
const built = { windowRadius: radius, width: measured.width };
JS
    printf '%s' "$root"
}
scan() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }

CLEAN="$(stage clean)"
OUT="$(scan "$CLEAN")"; ST=$?
check "a script that hands its corner to the shared read passes, its comment and its strings unread" "$ST" "0" "$OUT"
check "and it says how many files it read" "$(grep -c '^OK: 2 picture script file(s) read' <<< "$OUT")" "1"
[ "$ST" -eq 0 ] || sed 's/^/      /' <<< "$OUT"

planted() {
    local tree said status
    tree="$(stage planted)"
    mkdir -p "$tree/$SCORES/Planted"
    printf '%b' "$2" > "$tree/$SCORES/Planted/chrome-picture.mjs"
    said="$(scan "$tree")"; status=$?
    check "$1 is refused, naming the file and its line" \
        "$status $(grep "^        [A-Z]" <<< "$said" | cut -d: -f1,2 | sort -u | tr -d ' ')" \
        "1 Planted/chrome-picture.mjs:$3" "$said"
}
planted "a parse with || 0 after it" 'const r = parseFloat(s) || 0;\n' 1
planted "a parse with ?? 0 after it" '\nconst r = parseFloat(s) ?? 0;\n' 2
planted "a parse with another number after it" 'const r = Number.parseInt(s, 10) || 10;\n' 1
planted "Number() with a default after it" 'const r = Number(s) || 0;\n' 1
planted "a parse split over two lines" 'const r = parseFloat(\n  s);\nuse(r);\n' 1
planted "a default on the line below the figure" 'const r = measured.radius\n  || 0;\n' 2
planted "a corner handed over with text for one that is not there" \
    'const r = windowCorner(measured.corner || "0px");\n' 1
planted "and one with that text on the next line" 'const r = windowCorner(measured.corner ??\n  "0px");\n' 1
planted "and one with that text in a template" 'const r = windowCorner(measured.corner || `0px`);\n' 1
planted "a parse defaulted inside a template" 'say(`the corner is ${parseFloat(s) || 0}`);\n' 1
planted "a number defaulted with no parse in sight" 'const r = measured.radius || 0;\n' 1
planted "a default put in brackets" 'const r = (measured.radius) ?? (0);\n' 1
planted "a negative default" 'const r = measured.radius || -1;\n' 1
planted "a default assigned in place" 'let r = read();\nr ||= 0;\n' 2
planted "a test for NaN that picks a figure" 'const r = Number.isNaN(measured.radius) ? 0 : measured.radius;\n' 1
planted "a corner recorded with no shared read" 'const built = { windowRadius: 10 };\n' 1
planted "a corner read from the page and never handed to the shared read" 'const c = getComputedStyle(win).borderTopLeftRadius;\n' 1

LONG="$(stage long)"
mkdir -p "$LONG/$SCORES/Long"
python3 - "$LONG/$SCORES/Long/chrome-picture.mjs" <<'PY'
import sys
with open(sys.argv[1], "w") as handle:
    handle.write("const border%s = 1;\n" % ("Wide" * 5000))
    handle.write('const said = read || "%s";\n' % ("a long message, " * 2000))
PY
OVATION_REPO_ROOT="$LONG" python3 - "$TARGET" > "$WORK/long-answer" 2>&1 <<'PY'
import subprocess, sys
try:
    print("exit", subprocess.run(["./" + sys.argv[1]], capture_output=True, timeout=60).returncode)
except subprocess.TimeoutExpired:
    print("never answered")
PY
check "a script with a very long name and a very long message is still read" "$(cat "$WORK/long-answer")" "exit 0"

MESSAGE="$(stage message)"
mkdir -p "$MESSAGE/$SCORES/Said"
printf 'const why = read.error || "no reason, after 3 tries";\n' > "$MESSAGE/$SCORES/Said/chrome-picture.mjs"
OUT="$(scan "$MESSAGE")"; ST=$?
check "words given for words that are not there are not a figure" "$ST" "0" "$OUT"

ELSEWHERE="$(stage elsewhere)"
mkdir -p "$ELSEWHERE/$SCORES/Late/tools"
printf 'const r = parseFloat(s) || 0;\n' > "$ELSEWHERE/$SCORES/Late/tools/draw.mjs"
OUT="$(scan "$ELSEWHERE")"; ST=$?
check "a script in a folder nobody listed, under any name, is read" \
    "$ST $(grep -c '^        Late/tools/draw.mjs:1: puts a figure' <<< "$OUT")" "1 1" "$OUT"

LOOSE="$(stage loose)"
printf 'export function windowCorner(read) { return parseFloat(read) || 0; }\n' > "$LOOSE/$SCORES/$SHARED"
OUT="$(scan "$LOOSE")"; ST=$?
check "the shared read itself may not put a figure in place of one it could not read" \
    "$ST $(grep -c "^        $SHARED:1: " <<< "$OUT")" "1 1" "$OUT"

OUT="$(scan "$WORK/no-such-tree")"; ST=$?
check "a tree with no design score folder is a fault, never a pass" "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" \
    "$OUT"
mkdir -p "$WORK/empty/$SCORES/Panel"
OUT="$(scan "$WORK/empty")"; ST=$?
check "and so is one with no picture script in it" "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"
UNREAD="$(stage unread)"
rm "$UNREAD/$SCORES/$SHARED"
OUT="$(scan "$UNREAD")"; ST=$?
check "and so is one whose shared read is missing" "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"

OUT="$("./$TARGET" 2>&1)"; ST=$?
FILES="$(find "$SCORES" -name '*.mjs' -type f | wc -l | tr -d ' ')"
check "every picture script in this tree passes, and it read every one there is" \
    "$ST $(grep -c "^OK: $FILES picture script file(s) read" <<< "$OUT")" "0 1" "$OUT"
[ "$ST" -eq 0 ] || sed 's/^/      /' <<< "$OUT"

cat > "$WORK/corner-cases.mjs" <<'JS'
import { pathToFileURL } from "node:url";
const { windowCorner } = await import(pathToFileURL(process.argv[2]).href);
const answer = (read) => {
  try { return String(windowCorner(read, "the panel")); } catch (error) { return error.message.includes("the panel's corner radius reads") ? "refused" : `threw ${error.message}`; }
};
console.log([answer("10px"), answer("0px"), answer("10.0px")].join(" "));
console.log(["", "auto", "50%", "10px 12px", "9.5px", "-3px", "NaNpx", "10", undefined, null, 10].map(answer).join(" "));
JS
OUT="$("$NODE" "$WORK/corner-cases.mjs" "$SCORES/$SHARED" 2>&1)"
check "the shared read returns the corner the page reads, a square one included" "$(sed -n 1p <<< "$OUT")" "10 0 10"
check "and refuses everything that is not a whole number of pixels" "$(sed -n 2p <<< "$OUT")" \
    "refused refused refused refused refused refused refused refused refused refused refused"

mkdir -p "$WORK/tools"
cat > "$WORK/tools/capture-web.mjs" <<'JS'
const box = { x: 40, y: 60, left: 40, top: 60, right: 440, bottom: 360, width: 400, height: 300 };
const element = {
  children: [], childElementCount: 1, style: {}, getBoundingClientRect: () => box,
  closest: () => element, querySelector: () => element, querySelectorAll: () => [element], replaceChildren() {},
};
element.firstElementChild = element;
element.lastElementChild = element;
globalThis.window = globalThis;
globalThis.scrollX = 0;
globalThis.scrollY = 0;
globalThis.designFrameDocument = () => "<p>a frame</p>";
globalThis.document = { getElementById: () => element, querySelector: () => element, querySelectorAll: () => [element] };
globalThis.getComputedStyle = () => ({ borderTopLeftRadius: process.env.PAGE_CORNER });
const page = {
  goto: async () => {}, setContent: async () => {}, close: async () => {},
  evaluate: async (run, given) => run(given), screenshot: async () => Buffer.from("a picture"),
};
export const LAUNCH_ARGS = [];
export const findPlaywright = () => "";
export const loadPlaywright = () => ({});
export const launchChrome = async () => ({ newPage: async () => page, close: async () => {} });
export const settle = async () => {};
JS
draw_all() {
    local tree="$WORK/drawn" script screen
    rm -rf "$tree"
    mkdir -p "$tree/$SCORES/ChromePicture"
    cp "$SCORES/$SHARED" "$tree/$SCORES/$SHARED"
    RAN=0; DREW=""; REFUSED=""; OTHERWISE=""
    for script in "$SCORES"/*/chrome-picture.mjs; do
        screen="$(basename "$(dirname "$script")")"
        mkdir -p "$tree/$SCORES/$screen"
        cp "$script" "$tree/$SCORES/$screen/"
        cp "$SCORES/$screen/settled.json" "$tree/$SCORES/$screen/"
        RAN=$((RAN + 1))
        if PAGE_CORNER="$1" DESIGN_SCORE_TOOLS="$WORK/tools" \
            "$NODE" "$tree/$SCORES/$screen/chrome-picture.mjs" > "$WORK/said" 2>&1; then
            DREW="$DREW$screen "
        elif grep -q 'corner radius reads' "$WORK/said" \
            && [ "$(find "$tree/$SCORES/$screen" -type f | wc -l | tr -d ' ')" = 2 ]; then
            REFUSED="$REFUSED$screen "
        else
            OTHERWISE="$OTHERWISE$screen: $(grep -m1 'Error' "$WORK/said") "
        fi
    done
}
draw_all 10px
check "every picture script draws where the page reads a corner of ten pixels" \
    "$RAN $(wc -w <<< "$DREW" | tr -d ' ') [$REFUSED$OTHERWISE]" "$(find "$SCORES" -name chrome-picture.mjs | wc -l | tr -d ' ') $RAN []"
WINDOWED="$(python3 - "$WORK/drawn/$SCORES" <<'PY'
import glob, json, os, sys
named, wrong = set(), []
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*", "built*.json"))):
    chrome = json.load(open(path))["chrome"]
    if "window" in chrome:
        named.add(os.path.basename(os.path.dirname(path)))
    if chrome.get("windowRadius") != (10 if "window" in chrome else None):
        wrong.append(path)
print("".join(name + " " for name in sorted(named)) + ("WRONG %s" % wrong if wrong else ""))
PY
)"
check "each that names a window records the ten beside it, and no other records a corner" \
    "$(grep -c 'WRONG' <<< "$WINDOWED") $([ "$(wc -w <<< "$WINDOWED")" -gt 0 ] && echo some || echo none)" "0 some"
for corner in "" "auto" "50%" "9.5px"; do
    draw_all "$corner"
    check "and where the page reads '$corner', each that names a window stops nonzero and writes nothing" \
        "$REFUSED[$OTHERWISE]" "$WINDOWED[]"
done


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
