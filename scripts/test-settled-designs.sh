#!/bin/bash
# The suite for scripts/check-settled-designs.sh (ovation#928).
#
# A settled design is written and sealed by the design rounds skill's
# make-settled.py, and the check holds every file in docs/design/settled/ to six
# things. Three the skill's own tools answer: the seal still holds (design_file.py
# --sealed), the decision map passes (check-decision-map.py) and its score has at
# least one decision to check and none it cannot read (score/design_score.py,
# ovation#1195). Those tools are vendored in vendor/design-rounds/, verbatim, so
# this measures on every runner, and the check refuses while a copy differs from
# the skill's file on a machine that has the skill. The fourth is a score suite that draws the design
# (ovation#1172). The fifth is the invoice screen drawn by its one drawing,
# with a record of the drawing, its styles and its rule exactly as those files
# are now (ovation#1178). The sixth is a copied requirement that reads as
# PRD.md does (ovation#965). The pages for those cases hold the builder, the styles
# and the captured page as the text of one quoted script, as make-settled.py
# writes one, and their record is reckoned here from its published form (the
# SHA-256 of each file) rather than by settle.py, so settle.py's own record is
# judged against a second reading. settle.py runs against a stand in for
# make-settled.py that writes the same shape. InvoiceScreen/drawing.cases.js
# runs in node over the real drawing and over copies with one decision taken out
# each; a copy must differ from the drawing before its failure counts (L100).
#
# THE SETTLED PAGE HERE IS BUILT AND SEALED BY THIS SUITE, from the seal's
# published form (the last line, the SHA-256 of every byte above it), not by the
# skill. So the vendored reader is judging a seal it did not write, and a copy
# that read the seal wrongly would fail the first case. That make-settled.py
# writes pages this reader accepts is the skill's own suite's claim, held there.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "settled design check tests" 149

TARGET="scripts/check-settled-designs.sh"
require_target "$TARGET"
require_target "scripts/lib/design-score-suite.sh"
require_target "vendor/design-rounds/design_file.py"
require_target "vendor/design-rounds/check-decision-map.py"
require_target "vendor/design-rounds/score/design_score.py"
require_target "vendor/design-rounds/score/pngio.py"
require_target "scripts/lib/no-posting/score_github.py"
HAND_DRAWN="docs/design/clients.html"
require_target "$HAND_DRAWN"
harness_temp_dir WORK

# No skill folder, so only the vendored copies can answer, unless a case names one.
NO_SKILL="$WORK/no-skill"
# A suite drawing each design the cases settle, so only the cases about suites meet a
# design no suite draws.
SUITES="$WORK/suites"
mkdir -p "$SUITES/DesignScore"
printf '@MainActor\nstruct SettledDesignScoreTests {}\nstruct ClientsDesignScoreTests {}\n' \
    > "$SUITES/DesignScore/Drawn.swift"
DRAWING="$WORK/drawing.js"
RULE="$WORK/hours-figure.js"
STYLES="$WORK/drawing.css"
printf '.drawn { display: block; }\n.drawn .says { content: "a \\"quoted\\" word"; }\n.drawn .foot { gap: 28px; }\n' > "$STYLES"
cat > "$DRAWING" <<'JS'
var drawnOn = document;
var InvoiceDrawing = (function () {
  function part(tag, name) { var e = document.createElement(tag); e.className = name; return e; }
  function screen(model) {
    var head = part("div", "invhd"), lines = part("div", "invlines"), row = part("div", "lrow");
    lines.append(row);
    head.append(lines, part("div", "invfoot"));
    return head;
  }
  return { screen: screen };
}());
JS
printf 'function hoursFigure(h) { return h.toFixed(1); }\nfunction hoursWithUnit(h) { return hoursFigure(h) + " hrs"; }\n' > "$RULE"
SETTLE="OvationHostedTests/DesignScore/InvoiceScreen/settle.py"
PDF_PAGE="$WORK/invoice-pdf.html"
PDF_CORRECTED="$WORK/edit-and-resend.html"
PDF_POSITIONS="$WORK/invoice-pdf-positions.json"
printf '<body>the invoice<section class="record">made on Monday</section></body>\n' > "$PDF_PAGE"
printf '<body>the corrected invoice</body>\n' > "$PDF_CORRECTED"
pdf_fingerprint() { printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1; }
printf '{"design": "%s", "correctedDesign": "%s", "cases": []}\n' \
    "$(pdf_fingerprint "<body>the invoice</body>
")" "$(pdf_fingerprint "<body>the corrected invoice</body>
")" > "$PDF_POSITIONS"
prd() { printf '# A stand in PRD\n\n## 5. What it must do\n\n%s\n\n## 6. Later\n\n1. Another section has a 1 of its own\n' "$1" > "$2"; }
prd '1. Sam sees open calls by team' "$WORK/prd.md"
: > "$WORK/known.tsv"
run_on() {
    OVATION_INVOICE_PDF_POSITIONS="${POSITIONS:-$PDF_POSITIONS}" \
        OVATION_INVOICE_PDF_DESIGNS="${PDF_PAGES:-$PDF_PAGE:$PDF_CORRECTED}" \
    OVATION_SETTLED_ROOT="$1" OVATION_DESIGN_ROUNDS="${SKILL:-$NO_SKILL}" \
        OVATION_DESIGN_SCORE_SUITES="${DRAWN:-$SUITES}" \
        OVATION_PRD="${PRD:-$WORK/prd.md}" OVATION_SETTLED_DIFFERENCES="${KNOWN:-$WORK/known.tsv}" \
        OVATION_INVOICE_DRAWING="${DRAWN_BY:-$DRAWING}" OVATION_INVOICE_DRAWING_RULES="${RULES:-$RULE}" \
        OVATION_INVOICE_DRAWING_STYLES="${STYLED_BY:-$STYLES}" OVATION_INVOICE_SETTLE="${SETTLED_BY:-}" \
        "./$TARGET" 2>&1
}

record_of() {
    python3 - "$@" <<'PY'
import hashlib, json, sys
digest = lambda path: hashlib.sha256(open(path, "rb").read()).hexdigest()
print("var InvoiceDrawingMadeFrom = %s;" % json.dumps(
    {"drawing": digest(sys.argv[1]), "styles": digest(sys.argv[2]), "rules": [digest(p) for p in sys.argv[3:]]}))
PY
}

# seal <page> <out>: the page with the seal line added, as make-settled.py adds it.
seal() {
    python3 - "$1" "$2" <<'PY'
import hashlib, sys
body = open(sys.argv[1], encoding="utf-8").read()
body = body if body.endswith("\n") else body + "\n"
digest = hashlib.sha256(body.encode("utf-8")).hexdigest()
open(sys.argv[2], "w", encoding="utf-8").write(body + "<!-- design-settled sha256:%s -->\n" % digest)
PY
}

cat > "$WORK/page.html" <<'HTML'
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>Team capacity, the settled design</title></head>
<body>
<h1>Team capacity</h1>
<script type="application/json" id="design-frames">{"frames": [{"id": "f1", "title": "Tuesday", "width": 1280}]}</script>
<script type="application/json" id="decision-map">{"requirements": [{"number": "1", "text": "Sam sees open calls by team"}], "decisions": [{"id": "D1", "decision": "The page is called Team capacity", "requirement": "1"}, {"id": "D2", "decision": "History is kept", "noCode": "already built"}]}</script>
</body></html>
HTML
sed 's/, "requirement": "1"}, {"id": "D2"/}, {"id": "D2"/' "$WORK/page.html" > "$WORK/unowned.html"

GOOD="$WORK/good"
mkdir -p "$GOOD"
seal "$WORK/page.html" "$GOOD/settled.html"

OUT="$(run_on "$GOOD")"; ST=$?
check_exit "a settled design exactly as it was sealed passes" 0 run_on "$GOOD"
check "and it says how many it verified" "$(grep -c '^OK: 1 settled design' <<< "$OUT")" "1"

READ_AGAIN="node OvationTests/Fixtures/invoice-pdf-positions.mjs"
printf '<body>the invoice<section class="record">made on Friday</section></body>\n' > "$WORK/other-record.html"
OUT="$(PDF_PAGES="$WORK/other-record.html:$PDF_CORRECTED" run_on "$GOOD")"; ST=$?
check "a PDF page changed only in its record of decisions leaves the positions current" "$ST" "0" "$OUT"
printf '<body>the invoice, moved</body>\n' > "$WORK/remade-pdf.html"
OUT="$(PDF_PAGES="$WORK/remade-pdf.html:$PDF_CORRECTED" run_on "$GOOD")"; ST=$?
check "an invoice page made again since its positions were read is refused" "$ST" "1" "$OUT"
check "naming that page and no other" \
    "$(grep -c '^REFUSED: .*remade-pdf.html' <<< "$OUT") $(grep -c 'edit-and-resend.html' <<< "$OUT")" "1 0" "$OUT"
check "and the command that reads the positions again" "$(grep -cx "  $READ_AGAIN" <<< "$OUT")" "1" "$OUT"
check "and the settled designs are still said to hold" "$(grep -c '^OK: 1 settled design' <<< "$OUT")" "1" "$OUT"
OUT="$(PDF_PAGES="$PDF_PAGE:$WORK/remade-pdf.html" run_on "$GOOD")"; ST=$?
check "so is the corrected invoice's page" "$ST $(grep -c '^REFUSED: .*remade-pdf.html' <<< "$OUT")" "1 1" "$OUT"
OUT="$(PDF_PAGES="$PDF_PAGE:$WORK/remade-pdf.html" run_on "$WORK/no-such-folder")"; ST=$?
check "and it is refused where no design is settled" "$ST $(grep -c '^REFUSED: .*remade-pdf.html' <<< "$OUT")" "1 1" "$OUT"
printf '{"design": "%s", "cases": []}\n' "$(pdf_fingerprint x)" > "$WORK/unnamed-positions.json"
OUT="$(POSITIONS="$WORK/unnamed-positions.json" run_on "$GOOD")"; ST=$?
check "positions naming no page they were read from are a fault, never current" \
    "$ST $(grep -c '^CHECK FAULT: .*correctedDesign' <<< "$OUT")" "4 1" "$OUT"
OUT="$(PDF_PAGES="$WORK/no-such-page.html:$PDF_CORRECTED" run_on "$GOOD")"; ST=$?
check "a page the positions are read from that is not there is a fault" \
    "$ST $(grep -c '^CHECK FAULT: .*no-such-page.html' <<< "$OUT")" "4 1" "$OUT"
OUT="$(POSITIONS="$WORK/no-such-positions.json" run_on "$GOOD")"; ST=$?
check "and so are positions that are not there" \
    "$ST $(grep -c '^CHECK FAULT: .*no-such-positions.json' <<< "$OUT")" "4 1" "$OUT"

# ONE BYTE above the seal, in the title, outside the decision map, so only the
# seal can be what refuses it.
BYTE="$WORK/byte"
mkdir -p "$BYTE"
sed 's/<title>Team/<title>TEam/' "$GOOD/settled.html" > "$BYTE/settled.html"
OUT="$(run_on "$BYTE")"; ST=$?
check "one byte changed above the seal is refused" "$ST" "1" "$OUT"
check "naming the file and the seal" "$(grep -c '^REFUSED: settled.html: the seal does not hold' <<< "$OUT")" "1"
check "and it does not blame the decision map, which still passes" "$(grep -c '^REFUSED: settled.html: its decision map' <<< "$OUT")" "0"

# A DECISION WITH NO OWNER, sealed after the edit, so the seal holds and only the
# map can be what refuses it.
MAP="$WORK/map"
mkdir -p "$MAP"
seal "$WORK/unowned.html" "$MAP/settled.html"
OUT="$(run_on "$MAP")"; ST=$?
check "a decision with no owner is refused" "$ST" "1" "$OUT"
check "naming the file and its decision map" "$(grep -c '^REFUSED: settled.html: its decision map is refused' <<< "$OUT")" "1"
check "and the decision, by its id" "$(grep -cx "  UNMAPPED D1" <<< "$OUT")" "1"
check "and not the seal, which holds" "$(grep -c 'seal does not hold' <<< "$OUT")" "0"

# A DECISION WHOSE TEXT HOLDS A NEWLINE. The map tool prints that text raw after
# the id, so its second line must not be read as another refused decision.
WRAP="$WORK/wrap"
mkdir -p "$WRAP"
sed 's/"The page is called Team capacity"/"The page is called\\nTeam capacity"/' "$WORK/unowned.html" > "$WORK/wrapped.html"
seal "$WORK/wrapped.html" "$WRAP/settled.html"
OUT="$(run_on "$WRAP")"; ST=$?
check "a decision whose text holds a newline is refused once" "$ST $(grep -c '^  [A-Z-]* ' <<< "$OUT")" "1 1" "$OUT"
check "and its text's second line is not named as a decision" "$(grep -c '^  Team capacity' <<< "$OUT")" "0"

copies() {
    mkdir -p "$1/score"
    cp vendor/design-rounds/*.py "$1/"
    cp vendor/design-rounds/score/*.py "$1/score/"
}
NOTHING="$WORK/nothing-to-check"
mkdir -p "$NOTHING"
sed -e 's/"requirement": "1"}, {"id": "D2"/"requirement": "1", "verify": "elsewhere", "provenBy": "a suite"}, {"id": "D2"/' \
    -e 's/"noCode": "already built"/"noCode": "already built", "verify": "picture"/' "$WORK/page.html" > "$WORK/nothing.html"
seal "$WORK/nothing.html" "$NOTHING/settled.html"
OUT="$(run_on "$NOTHING")"; ST=$?
check "a settled design whose every decision is proven elsewhere or by the picture is refused" "$ST" "1" "$OUT"
check "naming the file, and that its score has nothing to check" \
    "$(grep -c '^REFUSED: settled.html: its score has nothing to check' <<< "$OUT")" "1"
check "and each decision, by its id and where it rests" \
    "$(grep -cx '  D1 elsewhere' <<< "$OUT") $(grep -cx '  D2 picture' <<< "$OUT")" "1 1"
check "and no other fault" "$(grep -c '^REFUSED: ' <<< "$OUT")" "1"

EXCEPTED="$WORK/excepted"
mkdir -p "$EXCEPTED"
sed -e 's/"noCode": "already built"/"noCode": "already built", "verify": "picture"/' \
    -e 's|^</body></html>|<script type="application/json" id="design-exceptions">{"exceptions": [{"id": "X1", "decision": "D1", "words": "Leave it", "date": "2026-12-24", "source": "ovation#1195"}]}</script></body></html>|' \
    "$WORK/page.html" > "$WORK/excepted.html"
seal "$WORK/excepted.html" "$EXCEPTED/settled.html"
OUT="$(run_on "$EXCEPTED")"; ST=$?
check "a settled design whose one checked decision is excepted is refused the same way" \
    "$ST $(grep -c '^REFUSED: settled.html: its score has nothing to check' <<< "$OUT") $(grep -cx '  D1 excepted' <<< "$OUT")" "1 1 1" \
    "$OUT"

ONE="$WORK/one-to-check"
mkdir -p "$ONE"
sed 's/"noCode": "already built"/"noCode": "already built", "verify": "picture"/' "$WORK/page.html" > "$WORK/one.html"
seal "$WORK/one.html" "$ONE/settled.html"
check_exit "a settled design with one decision left to check passes" 0 run_on "$ONE"

UNSAID="$WORK/unsaid"
mkdir -p "$UNSAID"
sed 's/"noCode": "already built"/"noCode": "already built", "verify": "pictures"/' "$WORK/page.html" > "$WORK/unsaid.html"
seal "$WORK/unsaid.html" "$UNSAID/settled.html"
OUT="$(run_on "$UNSAID")"; ST=$?
check "a decision that says no way of being checked the score knows is refused, though another can be checked" \
    "$ST $(grep -c '^REFUSED: settled.html: its score can never reach a verdict' <<< "$OUT")" "1 1" "$OUT"
check "naming that decision and not the other" "$(grep -cx '  D2 unreadable' <<< "$OUT") $(grep -c '^  D1' <<< "$OUT")" "1 0"

UNSCORED="$WORK/unscored"
mkdir -p "$UNSCORED"
sed -e 's|^</body></html>|<script type="application/json" id="design-exceptions">{"exceptions": [{"id": "X1", "decision": "D1"}]}</script></body></html>|' \
    "$WORK/page.html" > "$WORK/unscored.html"
seal "$WORK/unscored.html" "$UNSCORED/settled.html"
OUT="$(run_on "$UNSCORED")"; ST=$?
check "a design whose exceptions the score cannot read is refused with the score's reason, never blamed on the tools" \
    "$ST $(grep -c '^REFUSED: settled.html: its score cannot be read: exception X1 has no words' <<< "$OUT")" "1 1" \
    "$OUT"

SILENT="$WORK/silent-score"
copies "$SILENT"
printf 'import sys\nsys.exit(2)\n' > "$SILENT/score/design_score.py"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$SILENT" run_on "$GOOD")"; ST=$?
check "a vendored score that writes no answer is a fault in the check, not a pass" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"

NAMED="$WORK/named-checkout"
mkdir -p "$NAMED/captures/one" "$NAMED/app" "$WORK/no-checkout"
git -C "$NAMED" init -q
score_with() {
    printf '{"format": "%s", "version": 1, "designFile": "%s", "reads": %s, "frames": []}\n' \
        "${3:-design-capture}" "$2" "$1" > "$NAMED/captures/one/capture.json"
    OUT="$(PYTHONPATH=scripts/lib/no-posting python3 vendor/design-rounds/score/design_score.py score "$NAMED/captures/one" 2>&1)"; ST=$?
}
says() { grep -cF -- "$1" <<< "$OUT" | sed 's/^[1-9][0-9]*$/said/'; }
OWN="$(basename "$WORK")"
score_with "[\"$NAMED/app/page.swift\"]" "design.html"
check "a build file given by its full path is refused by its path in the checkout, never by this Mac's folders" \
    "$ST $(says 'it holds the full path of app/page.swift, and each file is named by its path from the root') $(says "$OWN")" "2 said 0" \
    "$OUT"
score_with "[\"$WORK/no-checkout/page.swift\"]" "design.html"
check "a build file in no checkout is named by its file name alone" \
    "$ST $(says 'it holds the full path of page.swift,') $(says "$OWN")" "2 said 0" "$OUT"
score_with '[{"path": "app/page.swift"}]' "design.html"
check "a build file given as an object is refused as one" "$ST $(says 'it holds an object, which is not a path')" "2 said" \
    "$OUT"
score_with '[["app/page.swift"]]' "design.html"
check "a build file given as a list is refused as one" "$ST $(says 'it holds a list, which is not a path')" "2 said" \
    "$OUT"
score_with '["../page.swift"]' "design.html"
check "a build file outside the root it is named from is still refused" \
    "$ST $(says 'it holds "../page.swift", which is not a path from the root of the repository')" "2 said" "$OUT"
score_with '["app/page.swift"]' "../../docs/gone.html"
check "the reason a missing design gives no score names it by its path in the checkout" \
    "$ST $(says 'NO SCORE: the design file docs/gone.html could not be read')" "2 said" "$OUT"
score_with '["app/page.swift"]' "design.html" "something-else"
check "a capture of another kind is named by its path in the checkout" \
    "$ST $(says 'the capture captures/one/capture.json is not a design capture')" "2 said" "$OUT"
OUT="$(PYTHONPATH=scripts/lib/no-posting python3 vendor/design-rounds/score/design_score.py score "$NAMED/captures/gone" 2>&1)"; ST=$?
check "a capture folder that is not there is named by its path in the checkout" \
    "$ST $(says 'the capture folder captures/gone is not there') $(says "$OWN")" "2 said 0" "$OUT"

# A VENDORED TOOL THAT CRASHES on its seal check exits 1 as a refusal does, with a traceback in place
# of a reason, so it must read as a fault here and never as a refused design.
CRASH="$WORK/crashing-copies"
copies "$CRASH"
{ printf 'import sys\nif "--sealed" in sys.argv:\n    raise RuntimeError("boom")\n'; cat vendor/design-rounds/design_file.py; } > "$CRASH/design_file.py"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$CRASH" run_on "$GOOD")"; ST=$?
check "a vendored tool that crashes on its seal check is a fault in the check, not a refused design" \
    "$ST $(grep -c '^REFUSED: settled.html' <<< "$OUT")" "4 0" "$OUT"

# A SETTLED DESIGN THE CHECK CANNOT OPEN is a fault here, never a refused design,
# so the push gate says the check broke rather than that a design was changed.
LOCKED="$WORK/locked"
mkdir -p "$LOCKED"
cp "$GOOD/settled.html" "$LOCKED/settled.html"
chmod 000 "$LOCKED/settled.html"
OUT="$(run_on "$LOCKED")"; ST=$?
chmod 644 "$LOCKED/settled.html"
check "a settled design that cannot be opened is a fault in the check" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"

# A KIND OF REFUSAL THE SKILL ADDS LATER is named like the rest, because the kinds
# are read from the vendored tool itself, which a refresh replaces whole.
NEWKIND="$WORK/newkind-copies"
copies "$NEWKIND"
printf 'import sys\nproblems = []\nproblems.append("ORPHANED D7: a made up kind")\nfor p in problems:\n    print(p)\nprint("DECISION-MAP REFUSED: 1 problem(s)")\nsys.exit(1)\n' > "$NEWKIND/check-decision-map.py"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$NEWKIND" run_on "$GOOD")"; ST=$?
check "a kind of refusal the vendored map tool adds is named, by its id" \
    "$ST $(grep -cx '  ORPHANED D7' <<< "$OUT")" "1 1" "$OUT"

# A HAND DRAWN PAGE belongs one folder up, where the record checks judge it.
HAND="$WORK/hand"
mkdir -p "$HAND"
cp "$HAND_DRAWN" "$HAND/clients.html"
OUT="$(run_on "$HAND")"; ST=$?
check "a hand drawn page put in the folder is refused" "$ST" "1" "$OUT"
check "naming it, as carrying no seal" "$(grep -c '^REFUSED: clients.html: the seal does not hold: it carries no seal' <<< "$OUT")" "1"

OTHER="$WORK/other"
mkdir -p "$OTHER"
cp "$GOOD/settled.html" "$OTHER/settled.html"
echo "notes" > "$OTHER/notes.txt"
OUT="$(run_on "$OTHER")"; ST=$?
check "a file that is not html is refused" "$ST" "1" "$OUT"
check "naming it" "$(grep -c '^REFUSED: notes.txt: not an html file' <<< "$OUT")" "1"
check "and the good file beside it is not named" "$(grep -c 'REFUSED: settled.html' <<< "$OUT")" "0"
mkdir -p "$OTHER/nested"
rm "$OTHER/notes.txt"
OUT="$(run_on "$OTHER")"; ST=$?
check "a folder inside it is refused too" "$ST $(grep -c '^REFUSED: nested: not an html file' <<< "$OUT")" "1 1" \
    "$OUT"
rmdir "$OTHER/nested"

# macOS writes .DS_Store into every folder Finder shows, and git ignores it.
touch "$GOOD/.DS_Store"
check_exit "a dot file the system writes is not judged" 0 run_on "$GOOD"
rm "$GOOD/.DS_Store"

EMPTY="$WORK/empty"
mkdir -p "$EMPTY"
OUT="$(run_on "$EMPTY")"; ST=$?
check "an empty folder passes" "$ST" "0" "$OUT"
check "and says it held nothing" "$(grep -c '^OK: no settled designs under .*the folder is empty' <<< "$OUT")" "1"
OUT="$(run_on "$WORK/nowhere")"; ST=$?
check "a missing folder passes" "$ST" "0" "$OUT"
check "and says there is no such folder" "$(grep -c '^OK: no settled designs under .*there is no such folder' <<< "$OUT")" "1"

OUT="$(OVATION_SETTLED_ROOT= OVATION_DESIGN_ROUNDS="$NO_SKILL" "./$TARGET" 2>&1)"; ST=$?
check "with no folder named it reads docs/design/settled" \
    "$(grep -c 'docs/design/settled' <<< "$OUT")" "1"

# THE VENDORED COPIES ARE THE SKILL'S FILES, and on a machine that has the skill a
# copy that differs is refused before anything is judged with it, naming the cp
# that refreshes it, as scripts/design-score.sh does for its adapter.
OUT="$(run_on "$GOOD")"
check "with no skill on this machine it says the copies were not compared" \
    "$(grep -c '^NOTE: .*not compared' <<< "$OUT")" "1"
SKILL="$WORK/skill-same"
copies "$SKILL"
OUT="$(run_on "$GOOD")"; ST=$?
check "a skill whose tools match the copies passes, with nothing to say about them" \
    "$ST $(grep -c 'not compared\|differs' <<< "$OUT")" "0 0" "$OUT"
SKILL="$WORK/skill-moved"
mkdir -p "$SKILL"
cp "$WORK/skill-same/check-decision-map.py" "$SKILL/"
{ cat vendor/design-rounds/design_file.py; echo "# the skill moved on"; } > "$SKILL/design_file.py"
OUT="$(run_on "$EMPTY")"; ST=$?
check "a vendored copy that differs from the skill's file is refused, even with nothing settled" "$ST" "1" "$OUT"
check "naming the copy" "$(grep -c '^REFUSED: vendor/design-rounds/design_file.py differs from the design rounds skill' <<< "$OUT")" "1"
check "and the cp that refreshes it" \
    "$(grep -c "^  cp \"$SKILL/design_file.py\" \".*vendor/design-rounds/design_file.py\"$" <<< "$OUT")" "1"
cp "$WORK/skill-same/design_file.py" "$SKILL/design_file.py"
echo "# the skill moved on" >> "$SKILL/check-decision-map.py"
OUT="$(run_on "$EMPTY")"; ST=$?
check "and so is the decision map's copy" \
    "$ST $(grep -c '^REFUSED: vendor/design-rounds/check-decision-map.py differs' <<< "$OUT")" "1 1" "$OUT"
SKILL="$WORK/skill-scores-otherwise"
copies "$SKILL"
echo "# the skill moved on" >> "$SKILL/score/design_score.py"
OUT="$(run_on "$EMPTY")"; ST=$?
check "and so is the score's copy, naming the cp that refreshes it" \
    "$ST $(grep -c "^  cp \"$SKILL/score/design_score.py\" \".*vendor/design-rounds/score/design_score.py\"$" <<< "$OUT")" "1 1" \
    "$OUT"
unset SKILL

# EVERY SETTLED DESIGN IS DRAWN BY A SCORE SUITE (ovation#1172). design-score.sh gives no
# score for a design no <Screen>DesignScoreTests draws, and nothing else said so, so a
# design could be settled and never scored. The suite is found by design-score.sh's own
# rule, scripts/lib/design-score-suite.sh.
UNDRAWN="$WORK/undrawn"
mkdir -p "$UNDRAWN"
cp "$GOOD/settled.html" "$UNDRAWN/settled.html"
cp "$GOOD/settled.html" "$UNDRAWN/team-capacity.html"
OUT="$(run_on "$UNDRAWN")"; ST=$?
check "a settled design no score suite draws is refused" "$ST" "1" "$OUT"
check "naming the design and the suite it needs" \
    "$(grep -c '^REFUSED: team-capacity.html: no score suite draws it; add TeamCapacityDesignScoreTests' <<< "$OUT")" "1"
check "and not the design a suite draws" "$(grep -c '^REFUSED: settled.html' <<< "$OUT")" "0"
NEAR="$WORK/near-suites"
mkdir -p "$NEAR"
printf 'struct TeamCapacityDesignScoreTestsHelper {}\n// struct of TeamCapacity\n' > "$NEAR/Near.swift"
cp "$SUITES/DesignScore/Drawn.swift" "$NEAR/"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "a struct whose name only starts with the suite's does not count as drawing it" \
    "$ST $(grep -c '^REFUSED: team-capacity.html: no score suite' <<< "$OUT")" "1 1" "$OUT"
printf '// struct TeamCapacityDesignScoreTests {}\n/* struct TeamCapacityDesignScoreTests {}\n   struct TeamCapacityDesignScoreTests {} */\n' > "$NEAR/Near.swift"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "a suite named only in a comment does not count as drawing the design (ovation#1179)" \
    "$ST $(grep -c '^REFUSED: team-capacity.html: no score suite' <<< "$OUT")" "1 1" "$OUT"
printf 'let said = "struct TeamCapacityDesignScoreTests {}"\n' > "$NEAR/Near.swift"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "nor does one named only in a string" \
    "$ST $(grep -c '^REFUSED: team-capacity.html: no score suite' <<< "$OUT")" "1 1" "$OUT"
rm "$NEAR/Near.swift"
printf '# struct TeamCapacityDesignScoreTests is still to be written\n' > "$NEAR/notes.py"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "nor does one named in a file there that is not Swift" \
    "$ST $(grep -c '^REFUSED: team-capacity.html: no score suite' <<< "$OUT")" "1 1" "$OUT"
printf 'let link = "https://example.com" // the suite\nstruct TeamCapacityDesignScoreTests {}\n' > "$NEAR/Near.swift"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "the design passes once its suite is there, below a string holding a comment mark" "$ST" "0" "$OUT"
OUT="$(DRAWN="$WORK/no-suites" run_on "$GOOD")"; ST=$?
check "a suites folder that is not there is a fault in the check, not a refused design" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"
OUT="$(OVATION_SETTLED_ROOT="$GOOD" OVATION_DESIGN_ROUNDS="$NO_SKILL" OVATION_PRD="$WORK/prd.md" OVATION_SETTLED_DIFFERENCES="$WORK/known.tsv" "./$TARGET" 2>&1)"; ST=$?
check "with no suites folder named it reads OvationHostedTests, where no Settled suite is" \
    "$ST $(grep -c '^REFUSED: settled.html: no score suite draws it; add SettledDesignScoreTests to OvationHostedTests/DesignScore' <<< "$OUT")" "1 1" \
    "$OUT"
OUT="$(OVATION_DESIGN_ROUNDS="$NO_SKILL" "./$TARGET" 2>&1)"; ST=$?
check "the committed settled designs are each drawn by a suite, and the check said so" \
    "$ST $(grep -c 'no score suite' <<< "$OUT") $(grep -c '^OK: ' <<< "$OUT")" "0 0 1" "$OUT"
[ "$ST" -eq 0 ] || grep '^REFUSED: \|^CHECK FAULT: ' <<< "$OUT" | cut -c1-160 | sed 's/^/      /'
MADE="$(sed -n 's/.*; \([0-9][0-9]*\) of them made from the invoice drawing.*/\1/p' <<< "$OUT")"
DRAWS="$(grep -l 'InvoiceDrawing\.' OvationHostedTests/DesignScore/*/builder.js | wc -l | tr -d ' ')"
check "some builders draw the invoice screen, so the counts below are of something" \
    "$([ "$DRAWS" -gt 0 ] && echo yes || echo no)" "yes"
check "the check counts as many designs made from the drawing as there are builders that draw it" "${MADE:-none}" "$DRAWS"
BUILDERS="$(grep -l 'InvoiceDrawing\.' OvationHostedTests/DesignScore/*/builder.js | sed 's|/builder.js$||; s|.*/||' \
    | perl -pe 's/(?<=.)([A-Z])/-$1/g; $_ = lc' | sort | tr '\n' ' ')"
PAGES="$(grep -l 'InvoiceDrawingMadeFrom' docs/design/settled/*.html | sed 's|.*/||; s|\.html$||' | sort | tr '\n' ' ')"
check "and they are the same designs, by name" "$PAGES" "$BUILDERS"

frame_page() {
    python3 - "$1" "$2" "$3" "$WORK/page.html" "${4:-$STYLES}" <<'PY'
import json, sys
out, markup, builder, page, styles = sys.argv[1:6]
read = lambda path: open(path, encoding="utf-8").read()
frame = "<style>%s</style><div class=\"main\">%s</div>\n<script>\n%s\n</script>" % (read(styles), markup, read(builder))
script = "<script>var FRAME = %s;</script>\n</body>" % json.dumps(frame).replace("</", "<\\/")
open(out, "w", encoding="utf-8").write(open(page, encoding="utf-8").read().replace("</body>", script))
PY
}
record_of "$DRAWING" "$STYLES" "$RULE" > "$WORK/record.js"
cat "$WORK/record.js" "$RULE" "$DRAWING" > "$WORK/shared.js"
printf 'function buildScreen(variant) { return InvoiceDrawing.screen({client: "Cedar Hill"}); }\n' > "$WORK/own.js"
cat "$WORK/shared.js" "$WORK/own.js" > "$WORK/made.js"
FROM="$WORK/from-drawing"
mkdir -p "$FROM"
frame_page "$WORK/made-page.html" '<p class="note">one</p>' "$WORK/made.js"
seal "$WORK/made-page.html" "$FROM/settled.html"
OUT="$(run_on "$FROM")"; ST=$?
check "a design whose builder draws the invoice screen with the one drawing passes" "$ST" "0" "$OUT"
check "and the check says how many designs are made from the drawing" \
    "$(grep -c '^OK: 1 settled design.*1 of them made from the invoice drawing' <<< "$OUT")" "1"

printf 'function buildScreen(variant) {\n  var head = document.createElement("div");\n  head.className = "invhd";\n  var row = el("div", "lrow total");\n  return head;\n}\n' > "$WORK/planted.js"
PLANTED="$WORK/planted"
mkdir -p "$PLANTED"
frame_page "$WORK/planted-page.html" '<p class="note">one</p>' "$WORK/planted.js"
seal "$WORK/planted-page.html" "$PLANTED/settled.html"
OUT="$(run_on "$PLANTED")"; ST=$?
check "a design whose own builder draws the invoice screen is refused" "$ST" "1" "$OUT"
check "naming the parts it draws and the drawing to use" \
    "$(grep -c '^REFUSED: settled.html: it draws the invoice screen itself (invhd, lrow)' <<< "$OUT") $(grep -c "$DRAWING" <<< "$OUT")" "1 1"

cat "$WORK/shared.js" "$WORK/planted.js" > "$WORK/both.js"
BOTH="$WORK/both"
mkdir -p "$BOTH"
frame_page "$WORK/both-page.html" '<p class="note">one</p>' "$WORK/both.js"
seal "$WORK/both-page.html" "$BOTH/settled.html"
OUT="$(run_on "$BOTH")"; ST=$?
check "carrying the drawing does not excuse a builder that also draws a part itself" \
    "$ST $(grep -c '^REFUSED: settled.html: it draws the invoice screen itself (invhd, lrow)' <<< "$OUT")" "1 1" \
    "$OUT"

FROZEN="$WORK/frozen"
mkdir -p "$FROZEN"
frame_page "$WORK/frozen-page.html" '<div class="inv"><div class="invfoot narrow">Dated</div></div>' "$WORK/made.js"
seal "$WORK/frozen-page.html" "$FROZEN/settled.html"
OUT="$(run_on "$FROZEN")"; ST=$?
check "an invoice screen frozen in the captured page is refused too" \
    "$ST $(grep -c '^REFUSED: settled.html: it draws the invoice screen itself (invfoot)' <<< "$OUT")" "1 1" "$OUT"

printf '.invhd { display: block; }\nfunction buildScreen(variant) {\n  var root = InvoiceDrawing.screen({});\n  root.querySelector(".invfoot").hidden = true;\n  return root;\n}\n' > "$WORK/reads.js"
cat "$WORK/shared.js" "$WORK/reads.js" > "$WORK/reading.js"
READS="$WORK/reads"
mkdir -p "$READS"
frame_page "$WORK/reads-page.html" '<p class="note">one</p>' "$WORK/reading.js"
seal "$WORK/reads-page.html" "$READS/settled.html"
check_exit "a style rule or a selector naming a part draws nothing, so it passes" 0 run_on "$READS"

printf '// the drawing moved on\n' >> "$WORK/newer-drawing.js"
cat "$DRAWING" >> "$WORK/newer-drawing.js"
OUT="$(DRAWN_BY="$WORK/newer-drawing.js" run_on "$FROM")"; ST=$?
check "a design made from a drawing that has since changed is refused, naming how to remake it" \
    "$ST $(grep -c '^REFUSED: settled.html: it was made from an older invoice drawing' <<< "$OUT") $(grep -c 'InvoiceScreen/settle.py <its settled.json>' <<< "$OUT")" "1 1 1" \
    "$OUT"
printf '// the rule moved on\n' > "$WORK/newer-rule.js"
cat "$RULE" >> "$WORK/newer-rule.js"
OUT="$(RULES="$WORK/newer-rule.js" run_on "$FROM")"; ST=$?
check "and so is one made with a rule the drawing reads that has since changed" \
    "$ST $(grep -c '^REFUSED: settled.html: it was made from an older invoice drawing' <<< "$OUT")" "1 1" "$OUT"
printf '.drawn { display: flex; }\n' > "$WORK/newer-drawing.css"
OUT="$(STYLED_BY="$WORK/newer-drawing.css" run_on "$FROM")"; ST=$?
check "and one made with the drawing's styles as they were before they changed, naming the stylesheet" \
    "$ST $(grep -c '^REFUSED: settled.html: it was made from an older invoice drawing' <<< "$OUT") $(grep -c 'newer-drawing.css' <<< "$OUT")" "1 1 1" \
    "$OUT"
shortened() {
    sed "$3" "$2" > "$WORK/shortened-$1"
    OUT="$(DRAWN_BY="${4:-$DRAWING}" STYLED_BY="${5:-$STYLES}" RULES="${6:-$RULE}" run_on "$FROM")"; ST=$?
    DIFFERS="$(cmp -s "$2" "$WORK/shortened-$1"; echo $?)"
    REFUSED="$DIFFERS $ST $(grep -c '^REFUSED: settled.html: it was made from an older invoice drawing' <<< "$OUT")"
}
shortened end.css "$STYLES" '$d' "" "$WORK/shortened-end.css"
check "a design made before the last rule of the drawing's styles was taken out is refused" "$REFUSED" "1 1 1" "$OUT"
shortened start.css "$STYLES" '1d' "" "$WORK/shortened-start.css"
check "and so is one made before their first rule was taken out" "$REFUSED" "1 1 1" "$OUT"
shortened middle.css "$STYLES" '2s/quoted/plain/' "" "$WORK/shortened-middle.css"
check "and one made before a rule in the middle of them changed" "$REFUSED" "1 1 1" "$OUT"
shortened end.js "$DRAWING" '$d' "$WORK/shortened-end.js"
check "a design made before the last line of the drawing was taken out is refused" "$REFUSED" "1 1 1" "$OUT"
shortened start.js "$DRAWING" '1d' "$WORK/shortened-start.js"
check "and so is one made before its first line was taken out" "$REFUSED" "1 1 1" "$OUT"
shortened end-rule.js "$RULE" '$d' "" "" "$WORK/shortened-end-rule.js"
check "a design made before the last line of the hours rule was taken out is refused" "$REFUSED" "1 1 1" "$OUT"
shortened start-rule.js "$RULE" '1d' "" "" "$WORK/shortened-start-rule.js"
check "and so is one made before its first line was taken out" "$REFUSED" "1 1 1" "$OUT"
REAL_STYLES="OvationHostedTests/DesignScore/InvoiceScreen/drawing.css"
sed '$d' "$REAL_STYLES" > "$WORK/real-less-its-last-rule.css"
OUT="$(OVATION_DESIGN_ROUNDS="$NO_SKILL" OVATION_INVOICE_DRAWING_STYLES="$WORK/real-less-its-last-rule.css" "./$TARGET" 2>&1)"; ST=$?
OLDER="$(grep -c '^REFUSED: .*: it was made from an older invoice drawing' <<< "$OUT")"
check "with the last rule of the real drawing.css taken out, each committed design made from it is refused" \
    "$(cmp -s "$REAL_STYLES" "$WORK/real-less-its-last-rule.css"; echo $?) $ST $OLDER" "1 1 $DRAWS" "$OUT"

cat "$RULE" "$DRAWING" "$WORK/own.js" > "$WORK/unrecorded.js"
UNRECORDED="$WORK/unrecorded"
mkdir -p "$UNRECORDED"
frame_page "$WORK/unrecorded-page.html" '<p class="note">one</p>' "$WORK/unrecorded.js"
seal "$WORK/unrecorded-page.html" "$UNRECORDED/settled.html"
OUT="$(run_on "$UNRECORDED")"; ST=$?
check "a design that holds the drawing whole and does not record what it was made from is refused" \
    "$ST $(grep -c '^REFUSED: settled.html: it does not record the invoice drawing it was made from' <<< "$OUT") $(grep -c 'InvoiceScreen/settle.py <its settled.json>' <<< "$OUT")" "1 1 1" \
    "$OUT"
UNSTYLED="$WORK/unstyled"
mkdir -p "$UNSTYLED"
frame_page "$WORK/unstyled-page.html" '<p class="note">one</p>' "$WORK/made.js" /dev/null
seal "$WORK/unstyled-page.html" "$UNSTYLED/settled.html"
OUT="$(run_on "$UNSTYLED")"; ST=$?
check "a design whose record is of the styles as they are now, and that holds none of them, is refused" \
    "$ST $(grep -c '^REFUSED: settled.html: it records the invoice drawing as it is now and does not hold' <<< "$OUT")" "1 1" \
    "$OUT"
check "and the refusals end by naming settle.py as how a design of the invoice screen is remade" \
    "$(tail -1 <<< "$OUT" | grep -c 'InvoiceScreen/settle.py')" "1"
printf 'import sys\nprint("no record today")\nsys.exit(3)\n' > "$WORK/settle-that-fails.py"
OUT="$(SETTLED_BY="$WORK/settle-that-fails.py" run_on "$FROM")"; ST=$?
check "a settle.py that cannot say what a design is made from now is a fault in the check, not a pass" \
    "$ST $(grep -c '^CHECK FAULT: .*--made-from' <<< "$OUT")" "4 1" "$OUT"
printf 'print("made from the drawing")\n' > "$WORK/settle-that-rambles.py"
OUT="$(SETTLED_BY="$WORK/settle-that-rambles.py" run_on "$FROM")"; ST=$?
check "nor is one that answers with something other than a record" \
    "$ST $(grep -c '^CHECK FAULT: .*--made-from' <<< "$OUT")" "4 1" "$OUT"

check_exit "a design that shows no invoice screen is not held to the drawing" 0 run_on "$GOOD"
OUT="$(DRAWN_BY="$WORK/no-drawing.js" run_on "$GOOD")"; ST=$?
check "a drawing that is not there is a fault in the check, not a pass" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"
printf 'var InvoiceDrawing = {};\n' > "$WORK/no-parts.js"
OUT="$(DRAWN_BY="$WORK/no-parts.js" run_on "$GOOD")"; ST=$?
check "nor is a drawing that names no part, since nothing could then be refused" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"
OUT="$(STYLED_BY="$WORK/no-drawing.css" run_on "$GOOD")"; ST=$?
check "nor is a stylesheet of the drawing that is not there" \
    "$ST $(grep -c '^CHECK FAULT: .*no-drawing.css' <<< "$OUT")" "4 1" "$OUT"

STAND_IN="$WORK/stand-in-skill"
mkdir -p "$STAND_IN" "$WORK/round" "$WORK/settled-by"
cat > "$STAND_IN/make-settled.py" <<'PY'
import hashlib, json, os, sys
spec_path, out = sys.argv[1:3]
base = os.path.dirname(spec_path)
spec = json.load(open(spec_path, encoding="utf-8"))
read = lambda name: open(os.path.join(base, name), encoding="utf-8").read()
frame = "<style>%s</style><script>%s</script>" % (read(spec["styles"]), read(spec["builder"]))
body = ("<!DOCTYPE html>\n<html><body>\n"
        '<script type="application/json" id="design-frames">{"frames": [{"id": "f1", "title": "One", "width": 1112}]}</script>\n'
        '<script type="application/json" id="decision-map">{"decisions": [{"id": "D1", "decision": "One", "noCode": "drawn"}]}</script>\n'
        "<script>var FRAME = %s;</script>\n</body></html>\n" % json.dumps(frame).replace("</", "<\\/"))
open(out, "w", encoding="utf-8").write(
    body + "<!-- design-settled sha256:%s -->\n" % hashlib.sha256(body.encode("utf-8")).hexdigest())
PY
printf '{"builder": "builder.js", "styles": "screen.css", "fixture": "fixture.json"}\n' > "$WORK/round/settled.json"
cp "$WORK/own.js" "$WORK/round/builder.js"
printf '.ownpanel { width: 380px; }\n' > "$WORK/round/screen.css"
settle() {
    OVATION_DESIGN_ROUNDS="$STAND_IN" OVATION_INVOICE_DRAWING="$DRAWING" OVATION_INVOICE_DRAWING_RULES="$RULE" \
        OVATION_INVOICE_DRAWING_STYLES="$STYLES" python3 "$SETTLE" "$@" 2>&1
}
OUT="$(settle "$WORK/round/settled.json" "$WORK/settled-by/settled.html")"; ST=$?
check "settle.py writes a design from its spec" "$ST $(ls "$WORK/settled-by" | tr '\n' ' ')" "0 settled.html " "$OUT"
OUT="$(run_on "$WORK/settled-by")"; ST=$?
check "and the check finds it made from the drawing, its styles and the rule as they are" \
    "$ST $(grep -c '1 of them made from the invoice drawing' <<< "$OUT")" "0 1" "$OUT"
[ "$ST" -eq 0 ] || grep '^REFUSED: \|^CHECK FAULT: ' <<< "$OUT" | cut -c1-200 | sed 's/^/      /'
check "the record settle.py writes is the SHA-256 of each file it joined, as this suite reckons them" \
    "$(settle --made-from)" "$(cat "$WORK/record.js")"
OUT="$(OVATION_DESIGN_ROUNDS="$STAND_IN" OVATION_INVOICE_DRAWING="$DRAWING" OVATION_INVOICE_DRAWING_RULES="$RULE" \
    python3 "$SETTLE" "$WORK/round/settled.json" "$WORK/beside.html" 2>&1)"; ST=$?
check "with another drawing named and no styles, settle.py takes the drawing.css beside that drawing" \
    "$ST $(grep -c '\.drawn { display: block; }' "$WORK/beside.html") $(grep -c 'corrroot' "$WORK/beside.html")" "0 1 0" \
    "$OUT"
check "with the drawing's styles ahead of the design's own" \
    "$(grep -c '\.drawn { display: block; }.*\.ownpanel { width: 380px; }' "$WORK/settled-by/settled.html")" "1"
check "and it leaves the round's own builder and styles as they were" \
    "$(cmp -s "$WORK/own.js" "$WORK/round/builder.js" && echo same) $(cat "$WORK/round/screen.css")" "same .ownpanel { width: 380px; }"
printf '{"builder": "builder.js", "fixture": "fixture.json"}\n' > "$WORK/round/bare.json"
OUT="$(settle "$WORK/round/bare.json" "$WORK/bare.html")"; ST=$?
check "a design with no styles of its own still carries the drawing's" \
    "$ST $(grep -c '\.drawn { display: block; }' "$WORK/bare.html")" "0 1" "$OUT"
printf 'function buildScreen(variant) { return document.createElement("div"); }\n' > "$WORK/round/builder.js"
OUT="$(settle "$WORK/round/settled.json" "$WORK/settled-by/other.html")"; ST=$?
check "a design whose builder does not use the drawing is refused, and nothing is written" \
    "$ST $(grep -c 'does not draw with InvoiceDrawing' <<< "$OUT") $(ls "$WORK/settled-by" | tr '\n' ' ')" "1 1 settled.html " \
    "$OUT"
cp "$WORK/own.js" "$WORK/round/builder.js"
printf 'import sys\nprint("the frame f1 is 1100 wide, not 1112")\nsys.exit(1)\n' > "$STAND_IN/make-settled.py"
OUT="$(settle "$WORK/round/settled.json" "$WORK/settled-by/refused.html")"; ST=$?
check "what make-settled.py refuses, settle.py refuses in its words" \
    "$ST $(grep -c 'the frame f1 is 1100 wide, not 1112' <<< "$OUT")" "1 1" "$OUT"

CASES="OvationHostedTests/DesignScore/InvoiceScreen/drawing.cases.js"
REAL_DRAWING="OvationHostedTests/DesignScore/InvoiceScreen/drawing.js"
REAL_RULE="docs/design/rules/hours-figure.js"
NODE=""
for candidate in node "$HOME"/.local/state/fnm_multishells/*/bin/node /opt/homebrew/bin/node /usr/local/bin/node; do
    if command -v "$candidate" >/dev/null 2>&1; then NODE="$(command -v "$candidate")"; break; fi
    if [ -x "$candidate" ]; then NODE="$candidate"; break; fi
done
check "node is here to run the drawing's cases (without it they are not measured, which is a failure)" \
    "$([ -n "$NODE" ] && echo found || echo missing)" "found"
OUT="$("${NODE:-node}" "$CASES" "$REAL_RULE" "$REAL_DRAWING" 2>&1)"; ST=$?
check "the drawing draws every decision, and its cases said how many they ran" \
    "$ST $(grep -c '^drawing cases: [1-9][0-9]* ran, 0 failed$' <<< "$OUT")" "0 1" "$OUT"
[ "$ST" -eq 0 ] || sed 's/^/      /' <<< "$OUT" | cut -c1-200
without() {
    sed "$2" "$REAL_DRAWING" > "$WORK/without-$1.js"
    OUT="$("${NODE:-node}" "$CASES" "$REAL_RULE" "$WORK/without-$1.js" 2>&1)"; ST=$?
    DIFFERS="$(cmp -s "$REAL_DRAWING" "$WORK/without-$1.js"; echo $?)"
}
without back '/button("Back to the list", "backbtn")/d'
check "a drawing with no Back to the list fails its cases, naming it" \
    "$DIFFERS $ST $(grep -c '^FAILED: .*Back to the list' <<< "$OUT" | sed 's/[1-9][0-9]*/some/')" "1 1 some" "$OUT"
without venue '/"lbeneath"/d'
check "a drawing with no venue line under a shoot's name fails its cases, naming it" \
    "$DIFFERS $ST $(grep -c '^FAILED: .*venue' <<< "$OUT" | sed 's/[1-9][0-9]*/some/')" "1 1 some" "$OUT"
without rule 's/hoursFigure(Number(h))/String(h)/'
check "a drawing that writes hours without the hours rule fails its cases, naming the figure" \
    "$DIFFERS $ST $(grep -c '^FAILED: .*2\.0' <<< "$OUT" | sed 's/[1-9][0-9]*/some/')" "1 1 some" "$OUT"
without name 's/el("div", "ldesc", shoot.name)/el("div", "ldesc", shoot.kind)/'
check "a drawing that names a shoot's line by anything but the shoot fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: .*shoot.s name' <<< "$OUT" | sed 's/[1-9][0-9]*/some/')" "1 1 some" "$OUT"
without menu '/m.foot.menu = /d'
check "a drawing whose sent foot leaves out Edit and resend and Cancel this invoice fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: .*Edit and resend' <<< "$OUT" | sed 's/[1-9][0-9]*/some/')" "1 1 some" "$OUT"
without more 's/menu.length > 0 \&\& beside/false/'
check "a drawing that never puts them behind More beside the open history fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: .*behind More' <<< "$OUT") $(grep -c '^FAILED: .*narrow gap' <<< "$OUT")" "1 1 1 1" \
    "$OUT"
without heldback 's/      m.foot.actions = \["Discard correction"\]/      m.foot.menu = ["Edit and resend", "Cancel this invoice"]; m.foot.actions = ["Discard correction"]/'
check "a drawing that offers them while a correction waits fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: while a correction waits' <<< "$OUT")" "1 1 1" "$OUT"
without written 's/hours: line.hours, rate: line.rate, //'
check "a drawing that drops a written line's hours and rate fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: a written line billed by the hour' <<< "$OUT")" "1 1 1" "$OUT"
without needs 's/needs: F.needsHours }/needs: "Needs the times" }/'
check "a drawing whose head says anything but Needs hours for a draft with no times fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: its head says the same Needs hours' <<< "$OUT")" "1 1 1" "$OUT"
without duebox 's/dueBox: editable/dueBox: true/'
check "a drawing that boxes a due date nobody can change fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: the due date has a box only where it can be changed' <<< "$OUT")" "1 1 1" "$OUT"
without deposit '/m.foot.actions = \["Record a payment"\];$/d'
check "a drawing whose draft offers no Record a payment fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: a draft.s Record a payment is drawn quiet' <<< "$OUT")" "1 1 1" "$OUT"
without colon 's/el("span", "tsep", ":")/el("span", "tsep", ".")/'
check "a drawing whose time field has no colon fails its cases" \
    "$DIFFERS $ST $(grep -c '^FAILED: a time field reads its hour, a colon' <<< "$OUT")" "1 1 1" "$OUT"
OUT="$("${NODE:-node}" "$CASES" "$REAL_RULE" "$WORK/no-such-drawing.js" 2>&1)"; ST=$?
check "a drawing that is not there is a fault in the cases, never a pass" \
    "$ST $(grep -c '^CASES FAULT: ' <<< "$OUT")" "4 1" "$OUT"

COPIES="$WORK/copies"
mkdir -p "$COPIES"
cp vendor/design-rounds/check-decision-map.py "$COPIES/"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$COPIES" run_on "$GOOD")"; ST=$?
check "a vendored copy missing from the tree is refused, naming it" \
    "$ST $(grep -c '^REFUSED: .*design_file.py is missing' <<< "$OUT")" "1 1" "$OUT"

prd '1. Sam sees open calls by squad' "$WORK/prd-reworded.md"
OUT="$(PRD="$WORK/prd-reworded.md" run_on "$GOOD")"; ST=$?
check "a design whose copy of a requirement differs from the PRD by one word is refused (ovation#965)" "$ST" "1" "$OUT"
check "naming the design and the number" \
    "$(grep -c '^REFUSED: settled.html: its copy of requirement 1 differs from the PRD' <<< "$OUT")" "1" "$OUT"
check "and both texts" \
    "$(grep -cx '  the design says: Sam sees open calls by team' <<< "$OUT") $(grep -cx '  the PRD says:    Sam sees open calls by squad' <<< "$OUT")" "1 1" "$OUT"

prd '2. Sam sees closed calls too' "$WORK/prd-without.md"
OUT="$(PRD="$WORK/prd-without.md" run_on "$GOOD")"; ST=$?
check "a requirement the PRD no longer holds is refused, not passed as nothing to compare" \
    "$ST $(grep -c '^REFUSED: settled.html: the PRD holds no requirement 1' <<< "$OUT")" "1 1" "$OUT"
printf '# A PRD with no numbered section\n\n1. Sam sees open calls by team\n' > "$WORK/prd-flat.md"
OUT="$(PRD="$WORK/prd-flat.md" run_on "$GOOD")"; ST=$?
check "and so is one under no numbered section, where the PRD's requirements are not" \
    "$ST $(grep -c '^REFUSED: settled.html: the PRD holds no requirement 1' <<< "$OUT")" "1 1" "$OUT"
OUT="$(PRD="$WORK/no-prd.md" run_on "$GOOD")"; ST=$?
check "a PRD that is not there is a fault in the check, not a refused design" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"

prd '1. **Open calls, by team** (Dan, 2026-01-02, ovation#7, settled in `docs/design/settled/settled.html`, as is 2). Sam sees   open calls by team (ovation#8)' "$WORK/prd-headed.md"
OUT="$(PRD="$WORK/prd-headed.md" run_on "$GOOD")"; ST=$?
check "a requirement's leading bold heading and its source in parentheses are not compared" "$ST" "0" "$OUT"
prd '1. **Sam sees open calls by team** (ovation#8)' "$WORK/prd-bold.md"
OUT="$(PRD="$WORK/prd-bold.md" run_on "$GOOD")"; ST=$?
check "a requirement written wholly in bold is compared by its words" "$ST" "0" "$OUT"
prd '1. **Open calls, by team** (Dan, 2026-01-02, ovation#7). Sam sees open calls by squad.' "$WORK/prd-headed-reworded.md"
OUT="$(PRD="$WORK/prd-headed-reworded.md" run_on "$GOOD")"; ST=$?
check "a word changed after the heading is still refused" \
    "$ST $(grep -c '^REFUSED: settled.html: its copy of requirement 1 differs from the PRD' <<< "$OUT")" "1 1" "$OUT"
prd '1. Sam sees open calls by team (where a team has any)' "$WORK/prd-aside.md"
OUT="$(PRD="$WORK/prd-aside.md" run_on "$GOOD")"; ST=$?
check "words in parentheses that name no source are compared" "$ST" "1" "$OUT"

prd '1. Sam sees
open calls by team

A paragraph of its own.' "$WORK/prd-wrapped.md"
OUT="$(PRD="$WORK/prd-wrapped.md" run_on "$GOOD")"; ST=$?
check "a requirement the PRD writes over two lines is compared whole, up to the blank line" "$ST" "0" "$OUT"
prd '1. Sam sees open calls by team
and by the day they came in' "$WORK/prd-wrapped-more.md"
OUT="$(PRD="$WORK/prd-wrapped-more.md" run_on "$GOOD")"; ST=$?
check "and words on its second line that the design does not copy are a difference" \
    "$ST $(grep -cx '  the PRD says:    Sam sees open calls by team and by the day they came in' <<< "$OUT")" "1 1" "$OUT"
prd '1. Sam sees open calls by team
2. Sam sees closed calls too' "$WORK/prd-next.md"
OUT="$(PRD="$WORK/prd-next.md" run_on "$GOOD")"; ST=$?
check "and the next requirement is never read as the end of this one" "$ST" "0" "$OUT"

NOSENTENCES="$WORK/no-sentences"
mkdir -p "$NOSENTENCES"
sed 's/"requirements": \[{"number": "1", "text": "Sam sees open calls by team"}\], //' "$WORK/page.html" > "$WORK/no-sentences.html"
seal "$WORK/no-sentences.html" "$NOSENTENCES/settled.html"
OUT="$(PRD="$WORK/prd-reworded.md" run_on "$NOSENTENCES")"; ST=$?
check "a design that copies no requirement has nothing to differ" "$ST" "0" "$OUT"

printf 'settled.html\t1\n' > "$WORK/known-one.tsv"
OUT="$(PRD="$WORK/prd-reworded.md" KNOWN="$WORK/known-one.tsv" run_on "$GOOD")"; ST=$?
check "a difference on the list of known differences does not refuse" "$ST" "0" "$OUT"
check "and is printed on every run, with its design and number" \
    "$(grep -c '^KNOWN DIFFERENCE: settled.html: its copy of requirement 1 differs from the PRD' <<< "$OUT")" "1" "$OUT"
OUT="$(KNOWN="$WORK/known-one.tsv" run_on "$GOOD")"; ST=$?
check "a listed difference that no longer differs is refused, saying to take the line out" \
    "$ST $(grep -c '^REFUSED: settled.html: its copy of requirement 1 no longer differs from the PRD, so take its line out of ' <<< "$OUT")" "1 1" "$OUT"
printf 'settled.html\t9\nabsent.html\t1\n' > "$WORK/known-stray.tsv"
OUT="$(KNOWN="$WORK/known-stray.tsv" run_on "$GOOD")"; ST=$?
check "a listed difference for a requirement the design does not copy, or a design that is not there, is refused" \
    "$ST $(grep -c 'is on the list of known differences and ' <<< "$OUT")" "1 2" "$OUT"
OUT="$(PRD="$WORK/prd-without.md" KNOWN="$WORK/known-one.tsv" run_on "$GOOD")"; ST=$?
check "a requirement the PRD no longer holds can be a known difference too, and is printed as one" \
    "$ST $(grep -c '^KNOWN DIFFERENCE: settled.html: the PRD holds no requirement 1' <<< "$OUT")" "0 1" "$OUT"

OUT="$(OVATION_DESIGN_ROUNDS="$NO_SKILL" "./$TARGET" 2>&1)"; ST=$?
LISTED="$(grep -c -v -E '^(#|$)' scripts/settled-requirement-differences.tsv)"
check "every known difference of the committed designs is printed, and none is stale" \
    "$ST $(grep -c '^KNOWN DIFFERENCE: ' <<< "$OUT")" "0 $LISTED" "$OUT"


check_unexpected_error run "./$TARGET"

harness_end
