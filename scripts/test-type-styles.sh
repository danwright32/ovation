#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "type style check tests" 117

TARGET="scripts/check-type-styles.sh"
require_target "$TARGET"
harness_temp_dir WORK

LIST_BODY='enum OvationType { case body; var font: Font { Font(NSFont.systemFont(ofSize: 13) as CTFont) } }'
PDF_BODY='let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL); let font = self.font(face, px: 9)'
APP_FILE="Ovation/App/OvationApp.swift"

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/Ovation/Roster" "$root/Ovation/Document" "$root/Ovation/Invoices" "$root/Ovation/App"
    printf '%s\n' "$LIST_BODY" > "$root/Ovation/Roster/OvationType.swift"
    printf '%s\n' "$PDF_BODY" > "$root/Ovation/Document/InvoicePDF.swift"
    printf 'Window("Ovation", id: "main") {\n    RootView()\n        .typeRoot()\n}\n' > "$root/$APP_FILE"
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
    printf 'words.font = style.font\n'
    printf 'Text(typed).font(OvationType.row.strong(if: Self.canCreate(typedName)).font)\n'
    printf 'strong.font = OvationType.sentenceStrong.font\n'
    printf 'run.font = OvationType.signature(size: 12, bold: true, italic: false)\n'
    printf 'Text(amount).monospacedDigit()\n'
} > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree whose every font is a list style passes" "$STATUS" "0" "$OUT"
mkdir -p "$WORK/no-room"
printf '#!/bin/bash\nexit 1\n' > "$WORK/no-room/mktemp"
chmod +x "$WORK/no-room/mktemp"
OUT_NO_ROOM="$(PATH="$WORK/no-room:$PATH" run_check "$ROOT")"
STATUS=$?
check "with no temporary folder nothing is checked, and it says so" \
    "$STATUS $(says "$OUT_NO_ROOM" "no temporary folder could be made")" "1 yes" "$OUT_NO_ROOM"
check "and it names the list it held them to" "$(says "$OUT" "Ovation/Roster/OvationType.swift")" "yes"
check "and how many files it read" "$(says "$OUT" "4 Swift files")" "yes"
check "and how many windows it held to the body style" "$(says "$OUT" "the 1 window the app makes")" "yes"

ROOT="$(stage planted)"
printf 'Text("Send")\n    .font(.system(size: 13))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a planted system font is refused" "$STATUS" "1" "$OUT"
check "and the refusal names the file and the line" "$(says "$OUT" "Ovation/Invoices/InvoiceListView.swift:2")" "yes"
check "and what it found there" "$(says "$OUT" "a system font")" "yes"
check "and what to use instead" "$(says "$OUT" ".typeFace(_:)")" "yes"

judge_line() {
    local what="$1" expected="$2" root out status verdict
    shift 2
    root="$(stage "kind")"
    printf '%s\n' "$1" > "$root/Ovation/Invoices/InvoiceListView.swift"
    out="$(run_check "$root")"
    status=$?
    if [ "$status" -eq 1 ] && grep -qF -- "InvoiceListView.swift:1  $2" <<< "$out"; then verdict=refused; else verdict="passed ($status)"; fi
    check "$what" "$verdict" "$expected" "$out"
}

judge_line "a SwiftUI text style is refused" "refused" \
    'Text("Launch day").font(.headline)' "a font that is not a list style"
judge_line "a font made by name is refused" "refused" \
    'let lato = Font.custom("Lato", size: 12)' "a font made by hand"
judge_line "a font made by name without its type is refused" "refused" \
    'Text("x").font(.custom("Lato", size: 12))' "a font made by hand"
judge_line "a static SwiftUI font is refused" "refused" \
    'let font = Font.body' "a font made by hand"
judge_line "an AppKit font is refused" "refused" \
    'let width = NSFont.systemFont(ofSize: 13).pointSize' "an AppKit font"
judge_line "a Core Text font outside the invoice PDF is refused" "refused" \
    'let font = CTFontCreateWithName("Lato-Regular" as CFString, 9, nil)' "a Core Text font"
judge_line "a weight set by hand is refused" "refused" \
    'Text("Create").fontWeight(.semibold)' "a weight or design set by hand"
judge_line "bold set by hand is refused" "refused" \
    'Text("Create").bold()' "a weight or design set by hand"
judge_line "italic set by hand is refused" "refused" \
    'Text("Create").italic()' "a weight or design set by hand"
judge_line "a design set by hand is refused" "refused" \
    'Text("12").fontDesign(.monospaced)' "a weight or design set by hand"
judge_line "a system font given to a run of text is refused" "refused" \
    'strong.font = .system(size: 13, weight: .semibold)' "a system font"
judge_line "a font handed over in a variable of another name is refused" "refused" \
    'Text("x").font(mine)' "a font that is not a list style"
judge_line "a run of text given a font of another name is refused" "refused" \
    'run.font = mine' "a font that is not a list style"
judge_line "a system font after a web address on its line is refused" "refused" \
    'Link("Help", destination: URL(string: "https://example.com")!).font(.system(size: 12))' "a system font"
judge_line "a list style given another weight after the list is refused" "refused" \
    'Text("a").font(OvationType.body.font.weight(.bold))' "a list style changed by hand"
judge_line "a list style given another line spacing after the list is refused" "refused" \
    'Text("a").font(OvationType.body.font.leading(.loose))' "a list style changed by hand"
judge_line "a strong list style changed after the list is refused" "refused" \
    'Text("a").font(OvationType.row.strong(if: on).font.leading(.tight))' "a list style changed by hand"
judge_line "a list style changed on its way into a variable is refused" "refused" \
    'let mine = OvationType.body.font.weight(.bold)' "a list style changed by hand"
judge_line "a default font set through the environment is refused" "refused" \
    'Text("a").environment(\.font, mine)' "a default font set outside the list"
judge_line "the font of something that is not named as a style is refused" "refused" \
    'Text("a").font(other.font)' "a font that is not a list style"
judge_line "a run of text given the font of something not named as a style is refused" "refused" \
    'run.font = other.font' "a font that is not a list style"
judge_line "a list style whose call is left open at the end of its line is refused" "refused" \
    'Text("a").font(OvationType.body.font' "a font that is not a list style"

judge_line "a line spacing set by hand is refused" "refused" \
    'Text(words).lineSpacing(3)' "a line height set by hand"
judge_line "a line height set by hand is refused" "refused" \
    'Text(words).typeFace(.body).lineHeight(.exact(points: 18))' "a line height set by hand"
judge_line "a line spacing set through the environment is refused" "refused" \
    'Text(words).environment(\.lineSpacing, 3)' "a line height set by hand"
judge_line "a style given a line of its own where it is applied is refused" "refused" \
    'Text(words).typeFace(isAFault ? .detail : .note, linesApart: isAFault ? 2 : 0)' "a line height set by hand"
judge_line "a style's line handed over in any other word is refused" "refused" \
    'Text(words).typeStyle(.body.strong(if: on), spaced: 3)' "a line height set by hand"
judge_line "a style chosen by a call of two values is a style and nothing more" "passed (0)" \
    'Text(words).typeFace(style(of: row, at: index))' "a line height set by hand"
judge_line "a layout naming the space between its own rows is not a line set by hand" "passed (0)" \
    'WordFlow(wordSpacing: 4, lineSpacing: 2) { words }' "a line height set by hand"

judge_line "a line height typed beside a face's line is refused" "refused" \
    'Text(words).designLine(18, of: style.faceLine)' "a line height set by hand"
judge_line "and so is one whose call is left open at the end of its line" "refused" \
    'Text(words).designLine(' "a line height set by hand"
judge_line "and so is one written inside a view with no dot before it" "refused" \
    'var body: some View { designLine(size * 1.2, of: face) }' "a line height set by hand"
judge_line "and so is one worked out by a call" "refused" \
    'Text(words).designLine(max(16, 18), of: face)' "a line height set by hand"
judge_line "a style's own line given to words already in its font is the list's line" "passed (0)" \
    'Text(words).designLine(.body.strong(if: on))' "a line height set by hand"

judge_signature() {
    local what="$1" expected="$2" root out status verdict
    shift 2
    root="$(stage signature)"
    printf 'Text(words).designLine(%s,\n    of: OvationType.signatureLine(size: tallestText))\n' "$2" \
        > "$root/Ovation/$1"
    out="$(run_check "$root")"
    status=$?
    if [ "$status" -eq 1 ] && grep -qF -- "$1:1  a line height set by hand" <<< "$out"; then verdict=refused; else verdict="passed ($status)"; fi
    check "$what" "$verdict" "$expected" "$out"
}
judge_signature "the signature's line, worked out from its own tallest words, passes" "passed (0)" \
    Document/ReviewSignatureView.swift 'tallestText * SignatureDrawing.lineHeight'
judge_signature "a height typed by hand in the signature's file is refused" "refused" \
    Document/ReviewSignatureView.swift '18'
judge_signature "the signature's line worked out in any other file is refused" "refused" \
    Invoices/InvoiceListView.swift 'tallestText * SignatureDrawing.lineHeight'

ROOT="$(stage line)"
printf 'extension View { func designLine(_ extra: CGFloat) -> some View { lineSpacing(extra) } }\n' \
    > "$ROOT/Ovation/Roster/DesignLine.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "the one file that sets a style's line may set it" "$STATUS" "0" "$OUT"
printf 'let extra = 0\n' > "$ROOT/Ovation/Roster/DesignLine.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "and once it sets none, the check says its reason to be let through is gone" "$STATUS" "1" "$OUT"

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
check "a font named only in a comment is not refused" "$STATUS" "0" "$OUT"

ROOT="$(stage migration)"
mkdir -p "$ROOT/Ovation/Persistence"
printf '    .custom(fromVersion: OvationSchemaV5.self, toVersion: OvationSchemaV6.self,\n' \
    > "$ROOT/Ovation/Persistence/OvationSchema.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a store migration stage, which is also spelled custom, is not refused" "$STATUS" "0" "$OUT"

ROOT="$(stage quiet)"
printf 'Text("Ada Example at Example Hall").font(.system(size: 12))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
check "the refusal names the line" "$(says "$OUT" "InvoiceListView.swift:1")" "yes"
check "and prints nothing the line says" "$(says "$OUT" "Ada Example")" "no"

ROOT="$(stage owners)"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "the list and the invoice PDF may make fonts" "$STATUS" "0" "$OUT"

ROOT="$(stage pdfneighbor)"
printf 'let font = CTFontCreateWithName("Lato-Regular" as CFString, 9, nil)\n' \
    > "$ROOT/Ovation/Document/ReviewSheet.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "the invoice PDF's leave covers no other file in its folder" "$STATUS" "1" "$OUT"
check "and the other file is named" "$(says "$OUT" "ReviewSheet.swift:1")" "yes"

ROOT="$(stage pdfgutted)"
printf 'let font = NSFont.systemFont(ofSize: 9)\n' > "$ROOT/Ovation/Document/InvoicePDF.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "an invoice PDF that no longer draws from its own face files is refused" "$STATUS" "1" "$OUT"
check "and it says why the file was allowed" "$(says "$OUT" "Lato and Merriweather")" "yes"

ROOT="$(stage nopdf)"
rm "$ROOT/Ovation/Document/InvoicePDF.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree with no invoice PDF file is judged on the rest" "$STATUS" "0" "$OUT"

ROOT="$(stage gutted)"
printf 'enum Styles { case body }\n' > "$ROOT/Ovation/Roster/OvationType.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a list file that no longer holds the list is refused" "$STATUS" "1" "$OUT"
check "and it says the file is exempt by accident" "$(says "$OUT" "exempt by accident")" "yes"
ROOT="$(stage spoken-of)"
printf '/* enum OvationType used to be here.\n   It moved. */\nenum Styles { case body }\n' > "$ROOT/Ovation/Roster/OvationType.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "and so is one that names the list only in a comment" \
    "$STATUS $(says "$OUT" "no longer holds the list")" "1 yes" "$OUT"
ROOT="$(stage block-comment)"
printf '/* was .font(.system(size: 12))\n   and .bold() until the list */\nText(a).typeFace(.small)\n' \
    > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a font named only inside a block comment is not refused" "$STATUS" "0" "$OUT"

ROOT="$(stage barewindow)"
printf 'Settings {\n    SettingsView()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a window whose root sets no default style is refused" "$STATUS" "1" "$OUT"
check "and the refusal names the file and the line the window starts on" "$(says "$OUT" "$APP_FILE:1  a window with no .typeRoot() on its root")" "yes"
check "and what a text with no style is drawn in" "$(says "$OUT" "drawn in the system font")" "yes"

ROOT="$(stage secondwindow)"
printf 'Window("Ovation", id: "main") {\n    RootView()\n        .typeRoot()\n}\nSettings {\n    SettingsView()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a second window with no default style is refused beside a first that has one" "$STATUS" "1" "$OUT"
check "and it is the second that is named" "$(says "$OUT" "$APP_FILE:5  a window")" "yes"
check "and the first is not" "$(says "$OUT" "$APP_FILE:1  a window")" "no"

ROOT="$(stage deeper)"
printf 'Window("Ovation", id: "main") {\n    RootView(open: { thing in\n        Text(thing)\n            .typeRoot()\n    })\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a default style set only on something inside the root is refused" "$STATUS" "1" "$OUT"

ROOT="$(stage commented)"
printf 'Window("Ovation", id: "main") {\n    RootView()\n        // .typeRoot()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a default style named only in a comment is refused" "$STATUS" "1" "$OUT"

ROOT="$(stage braces)"
printf 'WindowGroup {\n    RootView(says: "}") // }\n        .typeRoot()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a closing brace in a sentence or a comment does not end the window early" "$STATUS" "0" "$OUT"

ROOTED_WINDOW='Window("Ovation", id: "main") {\n    RootView()\n        .typeRoot()\n}\n'

ROOT="$(stage oneline)"
printf "$ROOTED_WINDOW"'WindowGroup(id: "x") { Text("bare") }\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a window written on one line is refused beside a first that is rooted" "$STATUS" "1" "$OUT"
check "and the refusal names its file and line" "$(says "$OUT" "$APP_FILE:5  a window this check cannot read")" "yes"
check "and how to write it" "$(says "$OUT" "opening brace at the end of the line that names it")" "yes"

ROOT="$(stage nextline)"
printf "$ROOTED_WINDOW"'WindowGroup(id: "x")\n{\n    Text("bare")\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a window whose brace opens on the next line is refused" "$STATUS" "1" "$OUT"
check "and the refusal names the line that names the window" "$(says "$OUT" "$APP_FILE:5  a window this check cannot read")" "yes"

ROOT="$(stage barename)"
printf "$ROOTED_WINDOW"'Settings\n{\n    SettingsView()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a window named alone on its line is refused" "$STATUS" "1" "$OUT"

ROOT="$(stage nextlinerooted)"
printf "$ROOTED_WINDOW"'WindowGroup(id: "x")\n{\n    Text("rooted")\n        .typeRoot()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a window this check cannot read is refused even where its root is set" "$STATUS" "1" "$OUT"

ROOT="$(stage elsewhere)"
printf 'MenuBarExtra("Ovation") { Text("bare") }\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
check "a window in another file is found" "$(says "$OUT" "InvoiceListView.swift:1  a window this check cannot read")" "yes"

ROOT="$(stage handed)"
printf "$ROOTED_WINDOW"'WindowGroup(for: Thing.self) { $thing in\n    ThingView(thing)\n        .typeRoot()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a rooted window whose braces open by naming what it is handed passes" "$STATUS" "0" "$OUT"
check "and it is counted" "$(says "$OUT" "each of the 2 windows the app makes")" "yes"

ROOT="$(stage notwindows)"
{
    printf 'let window = HostedWindow(contentRect: rect)\n'
    printf 'let other = NSWindow(contentRect: rect)\n'
    printf 'let wide = OvationWindow.minimumWidth\n'
    printf 'SettingsView(settings: AppSettings())\n'
    printf 'Text("Settings")\n'
} > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a name that only holds a window's word is not a window" "$STATUS" "0" "$OUT"
check "and it is not counted as one" "$(says "$OUT" "the 1 window the app makes")" "yes"

ROOT="$(stage quietunread)"
printf "$ROOTED_WINDOW"'WindowGroup("Ada Example at Example Hall", id: "x") { Text("bare") }\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
check "the refusal of a window it cannot read names the line" "$(says "$OUT" "$APP_FILE:5")" "yes"
check "and prints nothing the line says" "$(says "$OUT" "Ada Example")" "no"

ROOT="$(stage hosted)"
printf 'let host = NSHostingView(rootView: view)\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a view hosted by hand outside the list is refused" "$STATUS" "1" "$OUT"
check "and the refusal names its file and line" "$(says "$OUT" "InvoiceListView.swift:1  a view hosted by hand")" "yes"

ROOT="$(stage hostedcontroller)"
printf 'let host = NSHostingController<AnyView>(rootView: view)\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "and so is a hosting controller" "$STATUS" "1" "$OUT"

ROOT="$(stage nowindow)"
rm "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree in which no window is found is refused" "$STATUS" "1" "$OUT"
check "and it says the windows were not found" "$(says "$OUT" "found no window")" "yes"

ROOT="$(stage quietwindow)"
printf 'Window("Ada Example at Example Hall", id: "main") {\n    RootView()\n}\n' > "$ROOT/$APP_FILE"
OUT="$(run_check "$ROOT")"
check "the window's refusal prints nothing the line says" "$(says "$OUT" "Ada Example")" "no"

REAL_AWK="$(command -v awk)"
FAKES="$WORK/fakes"

fake() {
    mkdir -p "$FAKES/$1"
    printf '#!/bin/bash\n%s\n' "$3" > "$FAKES/$1/$2"
    chmod +x "$FAKES/$1/$2"
    printf '%s' "$FAKES/$1"
}

run_check_with() { PATH="$1:$PATH" OVATION_REPO_ROOT="$2" "./$TARGET" 2>&1; }

ROOT="$(stage deadawk)"
printf 'Text("Send").font(.system(size: 13))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check_with "$(fake deadawk awk 'exit 2')" "$ROOT")"
STATUS=$?
check "a planted font is not passed when the tool that reads the files fails" "$STATUS" "1" "$OUT"
check "and the check says it could not read them" "$(says "$OUT" "could not read")" "yes"
check "and it does not say OK" "$(says "$OUT" "OK:")" "no"

ROOT="$(stage halfawk)"
OUT="$(run_check_with "$(fake halfawk awk "\"$REAL_AWK\" \"\$@\"; exit 2")" "$ROOT")"
STATUS=$?
check "a tool that prints a clean reading and then fails is not a clean reading" "$STATUS" "1" "$OUT"
check "and the check says it could not read the files" "$(says "$OUT" "could not read")" "yes"
check "and it does not say OK either" "$(says "$OUT" "OK:")" "no"

ROOT="$(stage deadxargs)"
printf 'Text("Send").font(.system(size: 13))\n' > "$ROOT/Ovation/Invoices/InvoiceListView.swift"
OUT="$(run_check_with "$(fake deadxargs xargs 'exit 1')" "$ROOT")"
STATUS=$?
check "a planted font is not passed when the tool that hands the files over fails" "$STATUS" "1" "$OUT"
check "and the check does not say OK then" "$(says "$OUT" "OK:")" "no"

ROOT="$(stage deadfind)"
OUT="$(run_check_with "$(fake deadfind find 'exit 1')" "$ROOT")"
STATUS=$?
check "a tree whose files cannot be listed is refused" "$STATUS" "1" "$OUT"
check "and the check says it could not list them" "$(says "$OUT" "could not list")" "yes"

for NTH in 2 3 4; do
    ROOT="$(stage "awk$NTH")"
    COUNTER="$WORK/awk$NTH.count"
    BODY="n=\$(( \$(cat \"$COUNTER\" 2>/dev/null || echo 0) + 1 )); echo \$n > \"$COUNTER\"; if [ \$n -eq $NTH ]; then exit 2; fi; exec \"$REAL_AWK\" \"\$@\""
    OUT="$(run_check_with "$(fake "awk$NTH" awk "$BODY")" "$ROOT")"
    STATUS=$?
    check "a clean tree is not passed when the check's use number $NTH of awk fails" "$STATUS" "1" "$OUT"
    check "and the check does not say OK after failure number $NTH" "$(says "$OUT" "OK:")" "no"
    check "and awk was used at least $NTH times" "$(if [ "$(cat "$COUNTER" 2>/dev/null || echo 0)" -ge "$NTH" ]; then echo yes; else echo no; fi)" "yes"
done

ROOT="$WORK/empty"
rm -rf "$ROOT"
mkdir -p "$ROOT/Ovation"
OUT="$(run_check "$ROOT")"
STATUS=$?
check "a tree with no list is refused" "$STATUS" "1" "$OUT"
check "and it says it is checking nothing" "$(says "$OUT" "checking nothing")" "yes"

OUT="$("./$TARGET" 2>&1)"
STATUS=$?
check "the app as committed sets no font by hand" "$STATUS" "0" "$OUT"
check "and the check read the app's own files" "$(says "$OUT" "Swift files")" "yes"
check "and it found the app's two windows, the main one and Settings" "$(says "$OUT" "each of the 2 windows the app makes")" "yes"

harness_end
