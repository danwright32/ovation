#!/bin/bash
# The suite for scripts/check-settled-designs.sh (ovation#928).
#
# A settled design is written and sealed by the design rounds skill's
# make-settled.py, and the check holds every file in docs/design/settled/ to two
# things the skill's own tools answer: the seal still holds (design_file.py
# --sealed) and the decision map passes (check-decision-map.py). Those tools are
# vendored in vendor/design-rounds/, verbatim, so this measures on every runner,
# and the check refuses while a copy differs from the skill's file on a machine
# that has the skill.
#
# THE SETTLED PAGE HERE IS BUILT AND SEALED BY THIS SUITE, from the seal's
# published form (the last line, the SHA-256 of every byte above it), not by the
# skill. So the vendored reader is judging a seal it did not write, and a copy
# that read the seal wrongly would fail the first case. That make-settled.py
# writes pages this reader accepts is the skill's own suite's claim, held there.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "settled design check tests" 41

TARGET="scripts/check-settled-designs.sh"
require_target "$TARGET"
require_target "scripts/lib/design-score-suite.sh"
require_target "vendor/design-rounds/design_file.py"
require_target "vendor/design-rounds/check-decision-map.py"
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
run_on() {
    OVATION_SETTLED_ROOT="$1" OVATION_DESIGN_ROUNDS="${SKILL:-$NO_SKILL}" \
        OVATION_DESIGN_SCORE_SUITES="${DRAWN:-$SUITES}" "./$TARGET" 2>&1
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

# ONE BYTE above the seal, in the title, outside the decision map, so only the
# seal can be what refuses it.
BYTE="$WORK/byte"
mkdir -p "$BYTE"
sed 's/<title>Team/<title>TEam/' "$GOOD/settled.html" > "$BYTE/settled.html"
OUT="$(run_on "$BYTE")"; ST=$?
check "one byte changed above the seal is refused" "$ST" "1"
check "naming the file and the seal" "$(grep -c '^REFUSED: settled.html: the seal does not hold' <<< "$OUT")" "1"
check "and it does not blame the decision map, which still passes" "$(grep -c '^REFUSED: settled.html: its decision map' <<< "$OUT")" "0"

# A DECISION WITH NO OWNER, sealed after the edit, so the seal holds and only the
# map can be what refuses it.
MAP="$WORK/map"
mkdir -p "$MAP"
seal "$WORK/unowned.html" "$MAP/settled.html"
OUT="$(run_on "$MAP")"; ST=$?
check "a decision with no owner is refused" "$ST" "1"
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
check "a decision whose text holds a newline is refused once" "$ST $(grep -c '^  [A-Z-]* ' <<< "$OUT")" "1 1"
check "and its text's second line is not named as a decision" "$(grep -c '^  Team capacity' <<< "$OUT")" "0"

# A VENDORED TOOL THAT CRASHES on its seal check exits 1 as a refusal does, with a traceback in place
# of a reason, so it must read as a fault here and never as a refused design.
CRASH="$WORK/crashing-copies"
mkdir -p "$CRASH"
{ printf 'import sys\nif "--sealed" in sys.argv:\n    raise RuntimeError("boom")\n'; cat vendor/design-rounds/design_file.py; } > "$CRASH/design_file.py"
cp vendor/design-rounds/check-decision-map.py "$CRASH/check-decision-map.py"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$CRASH" run_on "$GOOD")"; ST=$?
check "a vendored tool that crashes on its seal check is a fault in the check, not a refused design" \
    "$ST $(grep -c '^REFUSED: settled.html' <<< "$OUT")" "4 0"

# A SETTLED DESIGN THE CHECK CANNOT OPEN is a fault here, never a refused design,
# so the push gate says the check broke rather than that a design was changed.
LOCKED="$WORK/locked"
mkdir -p "$LOCKED"
cp "$GOOD/settled.html" "$LOCKED/settled.html"
chmod 000 "$LOCKED/settled.html"
OUT="$(run_on "$LOCKED")"; ST=$?
chmod 644 "$LOCKED/settled.html"
check "a settled design that cannot be opened is a fault in the check" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1"

# A KIND OF REFUSAL THE SKILL ADDS LATER is named like the rest, because the kinds
# are read from the vendored tool itself, which a refresh replaces whole.
NEWKIND="$WORK/newkind-copies"
mkdir -p "$NEWKIND"
cp vendor/design-rounds/design_file.py "$NEWKIND/design_file.py"
printf 'import sys\nproblems = []\nproblems.append("ORPHANED D7: a made up kind")\nfor p in problems:\n    print(p)\nprint("DECISION-MAP REFUSED: 1 problem(s)")\nsys.exit(1)\n' > "$NEWKIND/check-decision-map.py"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$NEWKIND" run_on "$GOOD")"; ST=$?
check "a kind of refusal the vendored map tool adds is named, by its id" \
    "$ST $(grep -cx '  ORPHANED D7' <<< "$OUT")" "1 1"

# A HAND DRAWN PAGE belongs one folder up, where the record checks judge it.
HAND="$WORK/hand"
mkdir -p "$HAND"
cp "$HAND_DRAWN" "$HAND/clients.html"
OUT="$(run_on "$HAND")"; ST=$?
check "a hand drawn page put in the folder is refused" "$ST" "1"
check "naming it, as carrying no seal" "$(grep -c '^REFUSED: clients.html: the seal does not hold: it carries no seal' <<< "$OUT")" "1"

OTHER="$WORK/other"
mkdir -p "$OTHER"
cp "$GOOD/settled.html" "$OTHER/settled.html"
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
mkdir -p "$SKILL"
cp vendor/design-rounds/design_file.py vendor/design-rounds/check-decision-map.py "$SKILL/"
OUT="$(run_on "$GOOD")"; ST=$?
check "a skill whose tools match the copies passes, with nothing to say about them" \
    "$ST $(grep -c 'not compared\|differs' <<< "$OUT")" "0 0"
SKILL="$WORK/skill-moved"
mkdir -p "$SKILL"
cp "$WORK/skill-same/check-decision-map.py" "$SKILL/"
{ cat vendor/design-rounds/design_file.py; echo "# the skill moved on"; } > "$SKILL/design_file.py"
OUT="$(run_on "$EMPTY")"; ST=$?
check "a vendored copy that differs from the skill's file is refused, even with nothing settled" "$ST" "1"
check "naming the copy" "$(grep -c '^REFUSED: vendor/design-rounds/design_file.py differs from the design rounds skill' <<< "$OUT")" "1"
check "and the cp that refreshes it" \
    "$(grep -c "^  cp \"$SKILL/design_file.py\" \".*vendor/design-rounds/design_file.py\"$" <<< "$OUT")" "1"
cp "$WORK/skill-same/design_file.py" "$SKILL/design_file.py"
echo "# the skill moved on" >> "$SKILL/check-decision-map.py"
OUT="$(run_on "$EMPTY")"; ST=$?
check "and so is the decision map's copy" \
    "$ST $(grep -c '^REFUSED: vendor/design-rounds/check-decision-map.py differs' <<< "$OUT")" "1 1"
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
check "a settled design no score suite draws is refused" "$ST" "1"
check "naming the design and the suite it needs" \
    "$(grep -c '^REFUSED: team-capacity.html: no score suite draws it; add TeamCapacityDesignScoreTests' <<< "$OUT")" "1"
check "and not the design a suite draws" "$(grep -c '^REFUSED: settled.html' <<< "$OUT")" "0"
NEAR="$WORK/near-suites"
mkdir -p "$NEAR"
printf 'struct TeamCapacityDesignScoreTestsHelper {}\n// struct of TeamCapacity\n' > "$NEAR/Near.swift"
cp "$SUITES/DesignScore/Drawn.swift" "$NEAR/"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "a struct whose name only starts with the suite's does not count as drawing it" \
    "$ST $(grep -c '^REFUSED: team-capacity.html: no score suite' <<< "$OUT")" "1 1"
printf 'struct TeamCapacityDesignScoreTests {}\n' > "$NEAR/Near.swift"
OUT="$(DRAWN="$NEAR" run_on "$UNDRAWN")"; ST=$?
check "the design passes once its suite is there" "$ST" "0"
OUT="$(DRAWN="$WORK/no-suites" run_on "$GOOD")"; ST=$?
check "a suites folder that is not there is a fault in the check, not a refused design" \
    "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1"
OUT="$(OVATION_SETTLED_ROOT="$GOOD" OVATION_DESIGN_ROUNDS="$NO_SKILL" "./$TARGET" 2>&1)"; ST=$?
check "with no suites folder named it reads OvationHostedTests, where no Settled suite is" \
    "$ST $(grep -c '^REFUSED: settled.html: no score suite draws it; add SettledDesignScoreTests to OvationHostedTests/DesignScore' <<< "$OUT")" "1 1"
OUT="$(OVATION_DESIGN_ROUNDS="$NO_SKILL" "./$TARGET" 2>&1)"; ST=$?
check "the committed settled designs are each drawn by a suite, and the check said so" \
    "$ST $(grep -c 'no score suite' <<< "$OUT") $(grep -c '^OK: ' <<< "$OUT")" "0 0 1"

COPIES="$WORK/copies"
mkdir -p "$COPIES"
cp vendor/design-rounds/check-decision-map.py "$COPIES/"
OUT="$(OVATION_VENDORED_DESIGN_ROUNDS="$COPIES" run_on "$GOOD")"; ST=$?
check "a vendored copy missing from the tree is refused, naming it" \
    "$ST $(grep -c '^REFUSED: .*design_file.py is missing' <<< "$OUT")" "1 1"

harness_end
