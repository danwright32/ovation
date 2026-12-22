#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "type style check tests" 39

TARGET="scripts/check-type-styles.sh"
require_target "$TARGET"
harness_temp_dir WORK

LIST_BODY='enum OvationType { case body; var font: Font { Font(NSFont.systemFont(ofSize: 13) as CTFont) } }'
PDF_BODY='let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL); let font = self.font(face, px: 9)'

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/Ovation/Roster" "$root/Ovation/Document" "$root/Ovation/Invoices"
    printf '%s\n' "$LIST_BODY" > "$root/Ovation/Roster/OvationType.swift"
    printf '%s\n' "$PDF_BODY" > "$root/Ovation/Document/InvoicePDF.swift"
    printf '%s' "$root"
}

run_check() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }

ROOT="$(stage clean)"
{
    printf 'Text("Send").typeFace(.body)\n'
    printf 'Text("Sent").typeStyle(.sentence)\n'
    printf 'Button("Go", action: go).font(OvationType.rowStrong.font)\n'
    printf 'TextField("", text: $typed).font(style.font)\n'
    printf 'strong.font = OvationType.sentenceStrong.font\n'
    printf 'run.font = OvationType.signature(size: 12, bold: true, italic: false)\n'
    printf 'Text(amount).monospacedDigit()\n'
} > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree whose every font is a list style passes" "$STATUS" "0"
check "and it names the list it held them to" "$(says "$OUT" "Ovation/Roster/OvationType.swift")" "yes"
check "and how many files it read" "$(says "$OUT" "3 Swift files")" "yes"

ROOT="$(stage planted)"
printf 'Text("Send")\n    .font(.system(size: 13))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a planted system font is refused" "$STATUS" "1"
check "and the refusal names the file and the line" "$(says "$OUT" "Ovation/Invoices/InvoiceListView.swift:2")" "yes"
check "and what it found there" "$(says "$OUT" "a system font")" "yes"
check "and what to use instead" "$(says "$OUT" ".typeFace(_:)")" "yes"

refused_for() {
    local root out status
    root="$(stage "kind")"
    printf '%s\n' "$1" > "$root/Ovation/Invoices/InvoiceListView.swift"
    out="$(run_check "$root")"
    status=$?
    if [ "$status" -eq 1 ] && grep -qF -- "InvoiceListView.swift:1  $2" <<< "$out"; then echo refused; else echo "passed ($status)"; fi
}

check "a SwiftUI text style is refused" \
    "$(refused_for 'Text("Launch day").font(.headline)' "a font that is not a list style")" "refused"
check "a font made by name is refused" \
    "$(refused_for 'let lato = Font.custom("Lato", size: 12)' "a font made by hand")" "refused"
check "a font made by name without its type is refused" \
    "$(refused_for 'Text("x").font(.custom("Lato", size: 12))' "a font made by hand")" "refused"
check "a static SwiftUI font is refused" \
    "$(refused_for 'let font = Font.body' "a font made by hand")" "refused"
check "an AppKit font is refused" \
    "$(refused_for 'let width = NSFont.systemFont(ofSize: 13).pointSize' "an AppKit font")" "refused"
check "a Core Text font outside the invoice PDF is refused" \
    "$(refused_for 'let font = CTFontCreateWithName("Lato-Regular" as CFString, 9, nil)' "a Core Text font")" "refused"
check "a weight set by hand is refused" \
    "$(refused_for 'Text("Create").fontWeight(.semibold)' "a weight or design set by hand")" "refused"
check "bold set by hand is refused" \
    "$(refused_for 'Text("Create").bold()' "a weight or design set by hand")" "refused"
check "italic set by hand is refused" \
    "$(refused_for 'Text("Create").italic()' "a weight or design set by hand")" "refused"
check "a design set by hand is refused" \
    "$(refused_for 'Text("12").fontDesign(.monospaced)' "a weight or design set by hand")" "refused"
check "a system font given to a run of text is refused" \
    "$(refused_for 'strong.font = .system(size: 13, weight: .semibold)' "a system font")" "refused"
check "a font handed over in a variable of another name is refused" \
    "$(refused_for 'Text("x").font(mine)' "a font that is not a list style")" "refused"
check "a run of text given a font of another name is refused" \
    "$(refused_for 'run.font = mine' "a font that is not a list style")" "refused"
check "a system font after a web address on its line is refused" \
    "$(refused_for 'Link("Help", destination: URL(string: "https://example.com")!).font(.system(size: 12))' "a system font")" "refused"

ROOT="$(stage several)"
printf 'Text(a).font(.system(size: 12))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
printf 'Text(b).font(.callout)\n' > "$ROOT/Ovation/Document/ReviewSheet.swift"
OUT="$(run_check "$ROOT")"
check "the first of two files is named" "$(says "$OUT" "InvoiceListView.swift:1")" "yes"
check "and so is the second" "$(says "$OUT" "ReviewSheet.swift:1")" "yes"

ROOT="$(stage comment)"
printf '// was .font(.system(size: 12)) until the list\nText(a).typeFace(.small) // not .bold()\n' \
    > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a font named only in a comment is not refused" "$STATUS" "0"

ROOT="$(stage migration)"
mkdir -p "$ROOT/Ovation/Persistence"
printf '    .custom(fromVersion: OvationSchemaV5.self, toVersion: OvationSchemaV6.self,\n' \
    > "$ROOT/Ovation/Persistence/OvationSchema.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a store migration stage, which is also spelled custom, is not refused" "$STATUS" "0"

ROOT="$(stage quiet)"
printf 'Text("Ada Example at Example Hall").font(.system(size: 12))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
check "the refusal names the line" "$(says "$OUT" "InvoiceListView.swift:1")" "yes"
check "and prints nothing the line says" "$(says "$OUT" "Ada Example")" "no"

ROOT="$(stage owners)"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "the list and the invoice PDF may make fonts" "$STATUS" "0"

ROOT="$(stage pdfneighbor)"
printf 'let font = CTFontCreateWithName("Lato-Regular" as CFString, 9, nil)\n' \
    > "$ROOT/Ovation/Document/ReviewSheet.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "the invoice PDF's leave covers no other file in its folder" "$STATUS" "1"
check "and the other file is named" "$(says "$OUT" "ReviewSheet.swift:1")" "yes"

ROOT="$(stage pdfgutted)"
printf 'let font = NSFont.systemFont(ofSize: 9)\n' > "$ROOT/Ovation/Document/InvoicePDF.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "an invoice PDF that no longer draws from its own face files is refused" "$STATUS" "1"
check "and it says why the file was allowed" "$(says "$OUT" "Lato and Merriweather")" "yes"

ROOT="$(stage nopdf)"
rm "$ROOT/Ovation/Document/InvoicePDF.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree with no invoice PDF file is judged on the rest" "$STATUS" "0"

ROOT="$(stage gutted)"
printf 'enum Styles { case body }\n' > "$ROOT/Ovation/Roster/OvationType.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a list file that no longer holds the list is refused" "$STATUS" "1"
check "and it says the file is exempt by accident" "$(says "$OUT" "exempt by accident")" "yes"

ROOT="$WORK/empty"
rm -rf "$ROOT"
mkdir -p "$ROOT/Ovation"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree with no list is refused" "$STATUS" "1"
check "and it says it is checking nothing" "$(says "$OUT" "checking nothing")" "yes"

OUT="$("./$TARGET" 2>&1)"
STATUS=$?
check "the app as committed sets no font by hand" "$STATUS" "0"
check "and the check read the app's own files" "$(says "$OUT" "Swift files")" "yes"

harness_end
