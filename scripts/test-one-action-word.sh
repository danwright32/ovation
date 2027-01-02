#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "one action word tests" 29

TARGET="scripts/check-one-action-word.sh"
require_target "$TARGET"
harness_temp_dir WORK

OWNER_BODY='struct ActionWord: View { static func heldBack(_ word: String) -> ActionWord { ActionWord(word: word, treatment: .heldBack) } var body: some View { Text("x").underline(plain).textRenderer(Line()) } }'

# A STAGED TREE SHAPED LIKE THE REAL ONE: the component where the check expects
# it, plus whatever a case adds.
stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/Ovation/Invoices"
    printf '%s\n' "$OWNER_BODY" > "$root/Ovation/Invoices/ActionWord.swift"
    printf '%s' "$root"
}

run_check() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }

# ---------------------------------------------------------------------------
# 1. THE TREE AS IT SHOULD BE.
ROOT="$(stage clean)"
mkdir -p "$ROOT/Ovation/Roster"
printf 'Text("Send").font(.system(size: 12))\n' > "$ROOT/Ovation/Roster/ShellView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree with one underlined control passes" "$STATUS" "0" "$OUT"
check "and it names the file it allowed" "$(says "$OUT" "ActionWord.swift")" "yes"
mkdir -p "$WORK/no-room"
printf '#!/bin/bash\nexit 1\n' > "$WORK/no-room/mktemp"
chmod +x "$WORK/no-room/mktemp"
OUT="$(PATH="$WORK/no-room:$PATH" run_check "$ROOT")"
STATUS=$?
check "with no temporary folder it cannot measure, and says so" \
    "$STATUS $(says "$OUT" "no temporary folder could be made")" "4 yes" "$OUT"

# ---------------------------------------------------------------------------
# 2. A SECOND COPY, WHICH IS THE WHOLE POINT.
ROOT="$(stage second)"
printf 'Text(action)\n    .underline()\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a second underlined control is refused" "$STATUS" "1" "$OUT"
check "and the refusal names the file" "$(says "$OUT" "InvoiceListView.swift")" "yes"
check "and the line it is on" "$(says "$OUT" "InvoiceListView.swift:2")" "yes"
check "and what to use instead" "$(says "$OUT" "ActionWord(word:style:press:notYet:)")" "yes"

# ---------------------------------------------------------------------------
# 3. MORE THAN ONE COPY IS ALL REPORTED, not only the first. A guard that stops
#    at the first sends somebody back round once for each one.
ROOT="$(stage several)"
mkdir -p "$ROOT/Ovation/Document"
printf 'Text(a).underline()\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
printf 'Text(b).underline()\n' > "$ROOT/Ovation/Document/ReviewSheet.swift"
OUT="$(run_check "$ROOT")"
check "the first of two copies is named" "$(says "$OUT" "InvoiceListView.swift")" "yes"
check "and so is the second" "$(says "$OUT" "ReviewSheet.swift")" "yes"

# ---------------------------------------------------------------------------
# 4. THE OWNER MUST STILL CARRY THE SHAPE. A guard whose allowed file has stopped
#    matching is exempting everything by accident, and it would pass a tree in
#    which nothing draws a control at all (L96, L98, L400).
ROOT="$(stage gutted)"
printf 'struct ActionWord: View { var body: some View { Text("x") } }\n' \
    > "$ROOT/Ovation/Invoices/ActionWord.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "an owner that no longer draws the shape is refused" "$STATUS" "1" "$OUT"
check "and it says every other file is now exempt by accident" \
      "$(says "$OUT" "exempt by")" "yes"
ROOT="$(stage spoken-of)"
printf 'struct ActionWord: View {\n    // was: %s\n    let said = "Text(x).underline(plain).textRenderer(Line()) with treatment: .heldBack"\n    var body: some View { Text("x") }\n}\n' "$OWNER_BODY" \
    > "$ROOT/Ovation/Invoices/ActionWord.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "and so is one that holds the shape only in a comment and a sentence" \
    "$STATUS $(says "$OUT" "no longer draws an underline")" "1 yes" "$OUT"

# ---------------------------------------------------------------------------
copy() {
    local root out status
    root="$(stage "$1")"
    printf '%s\n' "$2" > "$root/Ovation/Invoices/InvoiceListView.swift"
    out="$(run_check "$root")"
    status=$?
    check "$1: refused" "$status" "1" "$out"
    check "$1: named" "$(says "$out" "InvoiceListView.swift:1")" "yes"
}
copy "an underline with a condition" 'Text(action).underline(isActive)'
copy "a second text renderer" 'struct Line: TextRenderer { func draw(layout: Text.Layout, in context: inout GraphicsContext) {} }'
copy "a word drawn through a text renderer" 'Text(action).textRenderer(Line())'

half() {
    local root out status
    root="$(stage half)"
    printf 'struct ActionWord: View { var body: some View { %s } }\n' "$1" \
        > "$root/Ovation/Invoices/ActionWord.swift"
    out="$(run_check "$root")"
    status=$?
    check "an owner holding only $1 is refused, naming what it lost and not what it kept" \
        "$status $(says "$out" "no longer draws $2") $(says "$out" "no longer draws $3")" "1 yes no" "$out"
}
half 'Text("x").underline(plain)' "a held back word's line" "an underline"
half 'Text("x").textRenderer(Line())' "an underline" "a held back word's line"

ROOT="$(stage renamed)"
printf '%s\n' "${OWNER_BODY/treatment: .heldBack/look: .quiet}" > "$ROOT/Ovation/Invoices/ActionWord.swift"
printf 'ActionWord(word: "Change", look: .quiet)\n' > "$ROOT/Ovation/Invoices/InvoiceLines.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "an owner whose held back word is spelled another way is refused, naming only that" \
    "$STATUS $(says "$OUT" "no longer draws the held back word's one size, so")" "1 yes" "$OUT"

judge_letters() {
    local what="$1" expected="$2" root out
    shift 2
    root="$(stage letters)"
    mkdir -p "$root/Ovation/Roster"
    printf '%s\n' "$1" > "$root/Ovation/Roster/DesignLine.swift"
    out="$(run_check "$root")"
    check "$what" "$?" "$expected" "$out"
}
judge_letters "the file that sets a style's line may draw a heading's letters past it" "0" \
    'struct Past: TextRenderer { func draw(layout: Text.Layout, in context: inout GraphicsContext) { for line in layout { context.draw(line) } } }'
judge_letters "and is refused once that renderer draws anything more" "1" \
    'struct Past: TextRenderer { func draw(layout: Text.Layout, in context: inout GraphicsContext) { context.fill(rule, with: .foreground) } }'
judge_letters "and an underline there is refused as anywhere else" "1" \
    'Text(action).underline()'

ROOT="$(stage namesake)"
printf 'let kind = MyTextRendererKind.plain\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a longer name holding TextRenderer is not refused" "$STATUS $(says "$OUT" "InvoiceListView.swift")" "0 no" \
    "$OUT"

ROOT="$(stage heldback)"
printf 'ActionWord(word: "Change", style: .body, press: change,\n           treatment: .heldBack)\n' > "$ROOT/Ovation/Invoices/InvoiceLines.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a held back word that picks its own size is refused, by its line, naming what to use" \
    "$STATUS $(says "$OUT" "InvoiceLines.swift:2") $(says "$OUT" "ActionWord.heldBack(")" "1 yes yes" "$OUT"
printf 'Text(action).underline()\n' > "$ROOT/Ovation/Invoices/InvoiceHead.swift"
OUT="$(run_check "$ROOT")"
rm "$ROOT/Ovation/Invoices/InvoiceHead.swift"
check "with both faults there, each file is listed under its own" \
    "$(grep -o 'REFUSED: a [a-z]*\|Invoice[A-Za-z]*\.swift:[0-9]*' <<< "$OUT" | tr '\n' ' ')" \
    "REFUSED: a held InvoiceLines.swift:2 REFUSED: a second InvoiceHead.swift:1 "
printf 'let held: Set<Entry> = [.heldBack]\nActionWord.heldBack("Change", press: change)\n' > "$ROOT/Ovation/Invoices/InvoiceLines.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "and one that takes the shared size is not" "$STATUS" "0" "$OUT"

# ---------------------------------------------------------------------------
# 5. AND A TREE WITH NO COMPONENT AT ALL IS REFUSED, rather than passing because
#    there is nothing left to compare against.
ROOT="$WORK/empty"
rm -rf "$ROOT"
mkdir -p "$ROOT/Ovation"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree with no component is refused" "$STATUS" "1" "$OUT"

harness_end
