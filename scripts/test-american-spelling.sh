#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "american spelling tests" 75

TARGET="scripts/check-american-spelling.sh"
LIST="scripts/british-spellings.tsv"
EXCEPTIONS="scripts/british-spelling-exceptions.tsv"
require_target "$TARGET"
require_target "$LIST"
require_target "$EXCEPTIONS"
harness_temp_dir WORK

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/Ovation/Invoices" "$root/Ovation/Mail"
    printf 'let said = "Invoice canceled."\n' > "$root/Ovation/Invoices/Clean.swift"
    : > "$root/exceptions.tsv"
    printf '%s' "$root"
}

plant() { printf '%s\n' "$2" > "$1/Ovation/Invoices/Planted.swift"; }
run_check() { OVATION_REPO_ROOT="$1" OVATION_SPELLING_EXCEPTIONS="$1/exceptions.tsv" "./$TARGET" 2>&1; }
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }
found() { grep -c '^    Ovation/.*, write ' <<< "$1"; }

refused_for() {
    local what="$1" source="$2" line="$3" write="$4" root out status
    root="$(stage planted)"
    plant "$root" "$source"
    out="$(run_check "$root")"
    status=$?
    check "$what is refused" "$status" "1" "$out"
    check "$what is named by its file, its line and the spelling to write" \
        "$(says "$out" "Ovation/Invoices/Planted.swift:$line  $write")" "yes"
}

passes() {
    local what="$1" source="$2" root out status
    root="$(stage passing)"
    plant "$root" "$source"
    out="$(run_check "$root")"
    status=$?
    check "$what passes" "$status:$(found "$out")" "0:0" "$out"
}

ROOT="$(stage clean)"
OUT="$(run_check "$ROOT")"
check "a tree that spells the American way passes" "$?" "0" "$OUT"
check "and says how many literals it read, so a pass is never a reading of nothing" \
    "$(says "$OUT" "in 1 string literal of 1 Swift file")" "yes"

refused_for "a doubled letter in a sentence" 'let said = "Invoice 12 cancelled."' 1 "cancelled, write canceled"
refused_for "a verb ending the British way" 'let label = "Not categorised"' 1 "categorise, write categorize"
refused_for "the same verb in another form" 'let label = "Categorising 3 expenses"' 1 "categorise, write categorize"
refused_for "a noun made from that verb" 'let label = "An organisation"' 1 "organise, write organize"
refused_for "a whole word" 'let label = "a grey band"' 1 "grey, write gray"
refused_for "a word with the letter the American spelling drops" 'let label = "Colour"' 1 "colour, write color"
refused_for "a word inside a longer one" 'let label = "Uncancelled"' 1 "cancelled, write canceled"

refused_for "a word on the third line of a literal of several lines" \
    'let said = """
    The invoice
    was cancelled today.
    """' 3 "cancelled, write canceled"
refused_for "a word in a raw literal" 'let said = #"The "colour" it is drawn in"#' 1 "colour, write color"
refused_for "a word beside an interpolation" 'let said = "Invoice \(number) cancelled."' 1 "cancelled, write canceled"
refused_for "a word in a literal inside an interpolation" \
    'let said = "It is \(paid ? "honoured" : "open") today"' 1 "honour, write honor"
refused_for "a word after a literal holding two slashes" \
    'let link = "https://example.example/a"; let said = "It was cancelled."' 1 "cancelled, write canceled"
refused_for "a word after a block comment on its line" \
    'let said = /* why */ "It was cancelled."' 1 "cancelled, write canceled"
refused_for "a whole word that follows a new line written as an escape" \
    'let said = "Total\ngrey band"' 1 "grey, write gray"
refused_for "a whole word that follows a tab written as an escape" \
    'let said = "\tcheque"' 1 "cheque, write check"
refused_for "a whole word that follows a return written as an escape" \
    'let said = "Paid\r\nmaths"' 1 "maths, write math"
refused_for "a whole word that follows an escape in a raw literal" \
    'let said = #"Total\#ngrey band"#' 1 "grey, write gray"
refused_for "a whole word after escapes, on the line it is on" \
    'let first = "one\ntwo\tthree"
let said = "Total\n\u{2014}\tgrey band"' 2 "grey, write gray"
passes "an American word that follows an escape" \
    'let said = "Total\ngray band\tcheck \u{2014}\0\"center\"\\meters"
let raw = #"Total\#ngray band\#tcheck"#'

passes "a British spelling in a comment" '// It was cancelled, in grey.
let count = 1 // the colour
/* cancelled
   and categorised */'
passes "a British spelling in a name the code gives something" 'enum Closure { case cancelled }
if task.isCancelled { colour = .grey }'
passes "a British spelling in the code of an interpolation" \
    'let said = "It is \(task.isCancelled) and \(colour.name) now"'
passes "a word the American spelling keeps" \
    'let said = "cancellation analyses organism criticism emphasis characteristic specialist finalist optimism"
let more = "capitalism realism programmer programmed enrolled fulfilled controlled traveling labeled dialogue glamour"
let rest = "advertise exercise merchandise expertise otherwise premise promise surprise supervise revise franchise"
let last = "greyhound sombrero concise precise initialism de minimis check story license practice center"'

BRITISH="$WORK/british.swift"
AMERICAN="$WORK/american.swift"
ROWS="$(grep -c '' "$LIST")"
: > "$BRITISH"
: > "$AMERICAN"
ROW=0
while IFS=$'\t' read -r KIND UK US; do
    ROW=$((ROW + 1))
    if [ "$KIND" = "ise" ]; then
        printf 'let w%d = "%se %sing %sation"\n' "$ROW" "$UK" "$UK" "$UK" >> "$BRITISH"
        printf 'let w%d = "%se %sing %sation"\n' "$ROW" "$US" "$US" "$US" >> "$AMERICAN"
    else
        printf 'let w%d = "%s"\n' "$ROW" "$UK" >> "$BRITISH"
        printf 'let w%d = "%s"\n' "$ROW" "$US" >> "$AMERICAN"
    fi
done < "$LIST"
ROOT="$(stage every-british)"
cp "$BRITISH" "$ROOT/Ovation/Invoices/Planted.swift"
OUT="$(run_check "$ROOT")"
check "a tree holding every spelling on the list is refused" "$?" "1" "$OUT"
check "and every row of the list refuses its own line, so no row is dead" \
    "$(grep -o 'Planted.swift:[0-9]*' <<< "$OUT" | sort -u | grep -c '')" "$ROWS"
check "the list is the size this suite was written against, or larger" \
    "$([ "$ROWS" -ge 120 ] && echo yes || echo "only $ROWS rows")" "yes"
ROOT="$(stage every-american)"
cp "$AMERICAN" "$ROOT/Ovation/Invoices/Planted.swift"
OUT="$(run_check "$ROOT")"
check "the American spelling the list gives for every row passes" "$?:$(found "$OUT")" "0:0" "$OUT"

ROOT="$(stage excepted)"
printf 'static let reason = "Cancelled from the invoice screen"\n' > "$ROOT/Ovation/Invoices/CancelInvoice.swift"
printf 'Ovation/Invoices/CancelInvoice.swift\tCancelled from the invoice screen\tStored on every canceled invoice.\n' \
    > "$ROOT/exceptions.tsv"
OUT="$(run_check "$ROOT")"
check "a literal the exceptions name, in the file they name, passes" "$?" "0" "$OUT"
check "and the pass says an exception was used" "$(says "$OUT" "1 exception")" "yes"

printf 'static let reason = "Cancelled from the invoice screen"\nlet said = "Invoice cancelled."\n' \
    > "$ROOT/Ovation/Invoices/CancelInvoice.swift"
OUT="$(run_check "$ROOT")"
check "another literal in the excepted file is still refused" "$?:$(found "$OUT")" "1:1" "$OUT"
check "by its own line" "$(says "$OUT" "CancelInvoice.swift:2  cancelled, write canceled")" "yes"

printf 'static let reason = "Cancelled from the invoice screen"\n' > "$ROOT/Ovation/Invoices/CancelInvoice.swift"
printf 'let copied = "Cancelled from the invoice screen"\n' > "$ROOT/Ovation/Mail/Other.swift"
OUT="$(run_check "$ROOT")"
check "the excepted literal in a file the exceptions do not name is refused" "$?:$(found "$OUT")" "1:1" "$OUT"
check "by that file" "$(says "$OUT" "Ovation/Mail/Other.swift:1  cancelled, write canceled")" "yes"

rm "$ROOT/Ovation/Mail/Other.swift"
printf 'static let reason = "Canceled from the invoice screen"\n' > "$ROOT/Ovation/Invoices/CancelInvoice.swift"
OUT="$(run_check "$ROOT")"
check "an exception whose literal is no longer in its file is refused" "$?" "1" "$OUT"
check "and it says the exception excepts nothing, by its row" \
    "$(says "$OUT" "row 1 of the exceptions excepts nothing")" "yes"

printf 'static let reason = "Cancelled from the invoice screen"\n' > "$ROOT/Ovation/Invoices/CancelInvoice.swift"
printf 'Ovation/Invoices/CancelInvoice.swift\tCancelled from the invoice screen\t\n' > "$ROOT/exceptions.tsv"
OUT="$(run_check "$ROOT")"
check "an exception that gives no reason is refused" "$?" "1" "$OUT"
check "and it says a reason is missing" "$(says "$OUT" "gives no reason")" "yes"

printf 'Ovation/Invoices/CancelInvoice.swift\tInvoice canceled.\tNothing British is in it.\n' > "$ROOT/exceptions.tsv"
printf 'let said = "Invoice canceled."\n' > "$ROOT/Ovation/Invoices/CancelInvoice.swift"
OUT="$(run_check "$ROOT")"
check "an exception for a literal with no British spelling in it is refused" "$?" "1" "$OUT"

OUT="$(OVATION_REPO_ROOT="$ROOT" "./$TARGET" 2>&1)"
check "the repository's own exceptions, read against a tree that holds none of their files, are refused" "$?" "1" \
    "$OUT"
check "and that reading names a row of them" "$(says "$OUT" "of the exceptions excepts nothing")" "yes"

ROOT="$WORK/empty"
mkdir -p "$ROOT/Ovation"
: > "$ROOT/exceptions.tsv"
OUT="$(run_check "$ROOT")"
check "a tree with no Swift file is refused, never passed for having nothing to read" "$?" "1" "$OUT"

ROOT="$(stage unreadable)"
printf 'let said = "caf\xe9 cancelled"\n' > "$ROOT/Ovation/Invoices/Planted.swift"
OUT="$(run_check "$ROOT")"
check "a file that is not UTF-8 is refused, never skipped" "$?" "1" "$OUT"
check "and it is named" "$(says "$OUT" "Ovation/Invoices/Planted.swift")" "yes"

ROOT="$(stage unclosed)"
plant "$ROOT" 'let said = """
never closed, and cancelled'
OUT="$(run_check "$ROOT")"
check "a literal that never closes is refused, never read as the rest of the file" "$?" "1" "$OUT"
check "and it says which line opened it" "$(says "$OUT" "Planted.swift:1  a string literal that never closes")" "yes"

ROOT="$(stage lists)"
OUT="$(OVATION_SPELLING_LIST="$WORK/no-such-list.tsv" run_check "$ROOT")"
check "a missing list is refused" "$?" "1" "$OUT"
: > "$WORK/empty-list.tsv"
OUT="$(OVATION_SPELLING_LIST="$WORK/empty-list.tsv" run_check "$ROOT")"
check "an empty list is refused, since it would refuse nothing" "$?" "1" "$OUT"
printf 'stem\tcancelled\tcanceled\n' > "$WORK/bad-kind.tsv"
OUT="$(OVATION_SPELLING_LIST="$WORK/bad-kind.tsv" run_check "$ROOT")"
check "a row of a kind the check does not know is refused" "$?" "1" "$OUT"
check "and it names the row" "$(says "$OUT" "row 1 of the list")" "yes"
printf 'part\tcanceled\tcanceled\n' > "$WORK/same.tsv"
OUT="$(OVATION_SPELLING_LIST="$WORK/same.tsv" run_check "$ROOT")"
check "a row whose two spellings are the same is refused" "$?" "1" "$OUT"
printf 'part\tcancelled\tcanceled\npart\tcancelled\tcanceled\n' > "$WORK/twice.tsv"
OUT="$(OVATION_SPELLING_LIST="$WORK/twice.tsv" run_check "$ROOT")"
check "a spelling listed twice is refused" "$?" "1" "$OUT"
printf 'part\tcancelled\tcanceled\n' > "$WORK/one.tsv"
plant "$ROOT" 'let said = "Colour, and cancelled."'
OUT="$(OVATION_SPELLING_LIST="$WORK/one.tsv" run_check "$ROOT")"
check "only a spelling on the list is refused" "$?:$(found "$OUT")" "1:1" "$OUT"

ROOT="$(stage quiet)"
plant "$ROOT" 'let said = "Zzyzx Fictional Ensemble cancelled at Nowhere Concert Hall"'
OUT="$(run_check "$ROOT")"
check "a refusal prints nothing of the line it found the word on" \
    "$(says "$OUT" "Zzyzx"):$(says "$OUT" "Nowhere")" "no:no"


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
