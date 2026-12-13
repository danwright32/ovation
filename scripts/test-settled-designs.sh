#!/bin/bash
# ovation-runs-on: macos
# The suite for scripts/check-settled-designs.sh (ovation#928).
#
# A settled design is written and sealed by the design rounds skill's
# make-settled.py, and the check holds every file in docs/design/settled/ to two
# things only the skill's own tools can answer: the seal still holds
# (design_file.py --sealed) and the decision map passes (check-decision-map.py).
# So every case here runs the REAL tools on a REAL settled design, the one the
# skill commits beside them as its own test fixture, because a stand in seal
# would pass a check that had copied the rule wrongly (L48, L58).
#
# THE MARKER ABOVE IS THE RUNNER'S ONLY WAY TO LET A SUITE ANSWER CANNOT MEASURE
# ON LINUX. No CI runner holds the shared config this needs, Linux or macOS, so
# CI never measures it: the macOS job answers CANNOT MEASURE for it and says so.
# It is measured on Dan's Macs, where the skill lives, by every run of
# run-tests.sh and so by every push.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "settled design check tests" 25

TARGET="scripts/check-settled-designs.sh"
require_target "$TARGET"
harness_temp_dir WORK

TOOLS="${OVATION_DESIGN_ROUNDS:-${HOME}/.claude/skills/design-rounds}"
REAL="${TOOLS}/tests/settled-before-how-far.html"
HAND_DRAWN="docs/design/clients.html"
require_target "$HAND_DRAWN"

run_on() { OVATION_SETTLED_ROOT="$1" "./$TARGET" 2>&1; }

GOOD="$WORK/good"
mkdir -p "$GOOD"

# A machine without the skill cannot answer either question, and the probe asks
# the check itself about one page, so a skip is only ever the check's own words
# for that, as harness_require_browser does for a missing browser. That helper is
# not used because test-design-draws.sh takes every caller of it for a rendering
# suite. The words decide, never a bare status, and any other answer goes on to
# the cases, which judge the exit codes, the cannot measure one included.
mkdir -p "$WORK/probe"
echo "<p>" > "$WORK/probe/probe.html"
PROBE="$(OVATION_SETTLED_ROOT="$WORK/probe" "./$TARGET" 2>&1)"
if grep -qE '^CANNOT MEASURE: the design rounds skill' <<< "$PROBE"; then
    harness_cannot_measure \
        "the design rounds skill is not on this machine, so no seal and no decision map could be read" \
        "pull the shared config, or name the skill's folder with OVATION_DESIGN_ROUNDS"
fi

# The tools are here, so a missing fixture is the skill having moved its file,
# which is a fault to fix here rather than nothing to measure.
require_target "$REAL"
cp "$REAL" "$GOOD/settled.html"

OUT="$(run_on "$GOOD")"; ST=$?
check_exit "a real settled design, exactly as make-settled.py sealed it, passes" 0 run_on "$GOOD"
check "and it says how many it verified" "$(grep -c '^OK: 1 settled design' <<< "$OUT")" "1"

# ONE BYTE above the seal. The hash covers every byte, so a hand edit anywhere is
# caught. The byte is in the page's title, well above the seal line and outside
# the decision map, so only the seal can be what refuses it.
BYTE="$WORK/byte"
mkdir -p "$BYTE"
python3 - "$REAL" "$BYTE/settled.html" <<'PY'
import sys
data = bytearray(open(sys.argv[1], "rb").read())
at = data.index(b"<title>") + len(b"<title>") + 1
data[at] = ord(chr(data[at]).upper())
open(sys.argv[2], "wb").write(data)
PY
OUT="$(run_on "$BYTE")"; ST=$?
check "one byte changed above the seal is refused" "$ST" "1"
check "naming the file and the seal" "$(grep -c '^REFUSED: settled.html: the seal does not hold' <<< "$OUT")" "1"
check "and it does not blame the decision map, which still passes" "$(grep -c '^REFUSED: settled.html: its decision map' <<< "$OUT")" "0"

# A DECISION WITH NO OWNER, in a file resealed after the edit, so the seal holds
# and only the map can be what refuses it. The reseal follows the seal's
# published form (the last line, the SHA-256 of every byte above it) and is
# written here rather than borrowed from the skill, so the skill's reader is
# judging a seal it did not write, and the case below asserts it holds.
MAP="$WORK/map"
mkdir -p "$MAP"
python3 - "$REAL" "$MAP/settled.html" <<'PY'
import hashlib, json, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
body = text[:text.rindex("<!-- design-settled sha256:")]
block = re.search(r'(<script type="application/json" id="decision-map">)(.*?)(</script>)', body, re.S)
data = json.loads(block.group(2))
first = data["decisions"][0]
first.pop("requirement", None)
first.pop("noCode", None)
body = body[:block.start(2)] + json.dumps(data) + body[block.end(2):]
digest = hashlib.sha256(body.encode("utf-8")).hexdigest()
open(sys.argv[2], "w", encoding="utf-8").write(body + "<!-- design-settled sha256:%s -->\n" % digest)
PY
FIRST_ID="$(python3 -c 'import json,re,sys; t=open(sys.argv[1]).read(); print(json.loads(re.search(r"id=\"decision-map\">(.*?)</script>", t, re.S).group(1))["decisions"][0]["id"])' "$REAL")"
OUT="$(run_on "$MAP")"; ST=$?
check "a decision with no owner is refused" "$ST" "1"
check "naming the file and its decision map" "$(grep -c '^REFUSED: settled.html: its decision map is refused' <<< "$OUT")" "1"
check "and the decision, by its id" "$(grep -cx "  UNMAPPED ${FIRST_ID}" <<< "$OUT")" "1"
check "and not the seal, which holds" "$(grep -c 'seal does not hold' <<< "$OUT")" "0"

# A HAND DRAWN PAGE belongs one folder up, where the record checks judge it.
HAND="$WORK/hand"
mkdir -p "$HAND"
cp "$HAND_DRAWN" "$HAND/clients.html"
OUT="$(run_on "$HAND")"; ST=$?
check "a hand drawn page put in the folder is refused" "$ST" "1"
check "naming it, as carrying no seal" "$(grep -c '^REFUSED: clients.html: the seal does not hold: it carries no seal' <<< "$OUT")" "1"

# A FILE THAT IS NOT A PAGE has no seal to read, so it is refused without the tools.
OTHER="$WORK/other"
mkdir -p "$OTHER"
cp "$REAL" "$OTHER/settled.html"
echo "notes" > "$OTHER/notes.txt"
OUT="$(run_on "$OTHER")"; ST=$?
check "a file that is not html is refused" "$ST" "1"
check "naming it" "$(grep -c '^REFUSED: notes.txt: not an html file' <<< "$OUT")" "1"
check "and the good file beside it is not named" "$(grep -c 'REFUSED: settled.html' <<< "$OUT")" "0"
mkdir -p "$OTHER/nested"
rm "$OTHER/notes.txt"
OUT="$(run_on "$OTHER")"; ST=$?
check "a folder inside it is refused too" "$ST $(grep -c '^REFUSED: nested: not an html file' <<< "$OUT")" "1 1"
rmdir "$OTHER/nested"

# macOS writes .DS_Store into every folder Finder shows, and git ignores it.
touch "$GOOD/.DS_Store"
check_exit "a dot file the system writes is not judged" 0 run_on "$GOOD"
rm "$GOOD/.DS_Store"

EMPTY="$WORK/empty"
mkdir -p "$EMPTY"
OUT="$(run_on "$EMPTY")"; ST=$?
check "an empty folder passes" "$ST" "0"
check "and says it held nothing" "$(grep -c '^OK: no settled designs under .*the folder is empty' <<< "$OUT")" "1"
OUT="$(run_on "$WORK/nowhere")"; ST=$?
check "a missing folder passes" "$ST" "0"
check "and says there is no such folder" "$(grep -c '^OK: no settled designs under .*there is no such folder' <<< "$OUT")" "1"

OUT="$(OVATION_SETTLED_ROOT= "./$TARGET" 2>&1)"; ST=$?
check "with no folder named it reads docs/design/settled" \
    "$(grep -c 'docs/design/settled' <<< "$OUT")" "1"

# WITHOUT THE TOOLS nothing can be read, and that is said, never passed.
OUT="$(OVATION_DESIGN_ROUNDS="$WORK/no-tools" run_on "$GOOD")"; ST=$?
check "without the skill's tools it answers cannot measure, its own code" "$ST" "3"
check "naming the tool it looked for" "$(grep -c '^CANNOT MEASURE: the design rounds skill.*design_file.py' <<< "$OUT")" "1"
check "and saying that is not a pass" "$(grep -c 'not a pass' <<< "$OUT")" "1"
cp "$REAL" "$OTHER/settled.html"
echo "notes" > "$OTHER/notes.txt"
OUT="$(OVATION_DESIGN_ROUNDS="$WORK/no-tools" run_on "$OTHER")"; ST=$?
check "a refusal it could make without them is not hidden behind cannot measure" \
    "$ST $(grep -c '^REFUSED: notes.txt' <<< "$OUT")" "1 1"

harness_end
