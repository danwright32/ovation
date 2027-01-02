#!/bin/bash
set -uo pipefail

REPO_ROOT="${OVATION_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/swift_code.py"
LIST="Ovation/Roster/OvationType.swift"
PDF="Ovation/Document/InvoicePDF.swift"
LINE="Ovation/Roster/DesignLine.swift"
SIGNATURE="Ovation/Document/ReviewSignatureView.swift"

cd "$REPO_ROOT" || exit 1

if [ ! -f "$LIST" ]; then
    echo "REFUSED: $LIST is not there, so this check is checking nothing."
    echo "    It names the one file allowed to make a font, the list of text styles (ovation#941)."
    exit 1
fi

if ! CODE="$(mktemp -d)" || [ -z "$CODE" ]; then
    echo "REFUSED: no temporary folder could be made to read the app's Swift in."
    echo "         Nothing was checked, which is not the same as nothing found."
    exit 1
fi
trap 'rm -rf "$CODE"' EXIT
if ! read_as_code="$(python3 "$READER" --mirror Ovation "$CODE/Ovation" 2>&1)"; then
    echo "REFUSED: the type styles check could not read the app's Swift without its comments."
    echo "         scripts/lib/swift_code.py said: $read_as_code"
    echo "         Nothing was checked, which is not the same as nothing found."
    exit 1
fi

if ! grep -q 'enum OvationType' "$CODE/$LIST"; then
    echo "REFUSED: $LIST no longer holds the list of text styles (enum OvationType),"
    echo "         so the file this check allows to make fonts is exempt by accident."
    echo "         Say here where the list went."
    exit 1
fi

if [ -f "$PDF" ] && ! grep -q 'CTFontManagerCreateFontDescriptorsFromURL' "$CODE/$PDF"; then
    echo "REFUSED: $PDF no longer draws from its own bundled face files, so the"
    echo "         reason it may make fonts outside the list is gone. It is allowed"
    echo "         because the invoice PDF's design names Lato and Merriweather."
    exit 1
fi

if [ -f "$LINE" ] && ! grep -q 'lineSpacing(' "$CODE/$LINE"; then
    echo "REFUSED: $LINE no longer sets a line's height, so the one file this"
    echo "         check allows to set one is exempt by accident. Say here where that went."
    exit 1
fi

broke() {
    echo "REFUSED: this check could not $1, so it held no font and no window to the list (ovation#941)."
    echo "         $2 ended with status $3. Nothing was checked, which is not the same as nothing found."
    echo "         Run scripts/check-type-styles.sh by hand and read what is printed above this."
    exit 1
}

FILES="$(find Ovation -name '*.swift' -type f | sort)" || broke "list the Swift files under Ovation/" "find or sort" "$?"
if [ -z "$FILES" ]; then
    broke "list the Swift files under Ovation/" "find, which named no file at all," "0"
fi
COUNT="$(printf '%s\n' "$FILES" | wc -l | tr -d ' ')" || broke "count the Swift files under Ovation/" "wc or tr" "$?"

FOUND="$(cd "$CODE" && printf '%s\n' "$FILES" | tr '\n' '\0' | xargs -0 awk -v list="$LIST" -v pdf="$PDF" -v lines="$LINE" -v signature="$SIGNATURE" '
    function flag(kind) { printf "    %s:%d  %s\n", FILENAME, FNR, kind }
    FILENAME == list || FILENAME == pdf { next }
    {
        line = $0
        if (line ~ /^[ \t]*$/) next
        rest = line
        gsub(/\.font\(OvationType\.[a-z][A-Za-z]*(\.strong\(if: ([^()]|\([^()]*\))*\))?\.font\)/, "", rest)
        gsub(/\.font\(style\.font\)/, "", rest)
        gsub(/\.font = OvationType\.[a-z][A-Za-z]*\.font[ \t]*$/, "", rest)
        gsub(/\.font = OvationType\.signature\(([^()]|\([^()]*\))*\)[ \t]*$/, "", rest)
        gsub(/\.font = style\.font[ \t]*$/, "", rest)
        if (FILENAME != lines && line ~ /\.(lineSpacing|lineHeight)\(|\\\.(lineSpacing|lineHeight)([^A-Za-z0-9_]|$)/) flag("a line height set by hand")
        if (line ~ /\.(typeFace|typeStyle)\(([^()]|\([^()]*\))*,/) flag("a line height set by hand")
        pitched = line
        gsub(/designLine\(([^(),]|\([^()]*\))*\)/, "", pitched)
        if (FILENAME == signature) sub(/\.designLine\(tallestText \* SignatureDrawing\.lineHeight,[ \t]*$/, "", pitched)
        if (FILENAME != lines && pitched ~ /(^|[^A-Za-z0-9_])designLine\(/) flag("a line height set by hand")
        if (line ~ /\.system\(/) flag("a system font")
        else if (line ~ /NSFont/) flag("an AppKit font")
        else if (line ~ /CTFont/) flag("a Core Text font")
        else if (line ~ /(^|[^A-Za-z])Font\./) flag("a font made by hand")
        else if (line ~ /\.custom\("/) flag("a font made by hand")
        else if (line ~ /\.(fontWeight|fontDesign|fontWidth)\(|\.(bold|italic|monospaced)\(\)/) flag("a weight or design set by hand")
        else if (line ~ /\\\.font([^A-Za-z0-9_]|$)/) flag("a default font set outside the list")
        else if (line ~ /\.font\.[A-Za-z]|\.(weight|leading)\(/) flag("a list style changed by hand")
        else if (rest ~ /\.font\(|\.font = /) flag("a font that is not a list style")
    }
')" || broke "read the Swift files under Ovation/ for fonts" "tr, xargs or awk" "$?"

if [ -n "$FOUND" ]; then
    echo "REFUSED: a font or a line height set by hand outside the list of text styles"
    echo "         (ovation#941, ovation#1189). Every text is drawn in a style from $LIST,"
    echo "         so the app keeps the faces and the line heights its settled designs name."
    printf '%s\n' "$FOUND"
    echo "         Use .typeStyle(_:) or .typeFace(_:) with a style from the list, or"
    echo "         .font(OvationType.<style>.font) on a control. A new size, weight"
    echo "         or line height is a new style in the list, quoted from its design rule."
    exit 1
fi

ROOTS="$(cd "$CODE" && printf '%s\n' "$FILES" | tr '\n' '\0' | xargs -0 awk -v list="$LIST" '
    function ended() {
        if (scene && !rooted) printf "BARE     %s:%d  a window with no .typeRoot() on its root\n", file, scene
        scene = 0
    }
    FNR == 1 { ended(); file = FILENAME }
    {
        line = $0
        gsub(/"([^"\\]|\\.)*"/, "\"\"", line)
        if (FILENAME != list && line ~ /NSHosting(View|Controller|Menu)[ \t]*[(<]/)
            printf "HOSTED     %s:%d  a view hosted by hand\n", FILENAME, FNR
        named = (line ~ /(^|[^A-Za-z0-9_])(Window|WindowGroup|Settings|MenuBarExtra|DocumentGroup|UtilityWindow)[ \t]*([({<]|$)/)
        if (named) scenes++
        if (named && !scene && line ~ /^[ \t]*(Window|WindowGroup|Settings|MenuBarExtra|DocumentGroup|UtilityWindow)[ \t]*(\(.*\))?[ \t]*\{([ \t]*[^{}]*[ \t]in)?[ \t]*$/) {
            scene = FNR; depth = 1; rooted = 0
            next
        }
        if (named) printf "UNREAD     %s:%d  a window this check cannot read\n", FILENAME, FNR
        if (scene) {
            if (depth == 1 && line ~ /^[ \t]*\.typeRoot\(\)/) rooted = 1
            depth += gsub(/\{/, "{", line) - gsub(/\}/, "}", line)
            if (depth <= 0) ended()
        }
    }
    END { ended(); printf "SCENES %d\n", scenes }
')" || broke "read the Swift files under Ovation/ for windows" "tr, xargs or awk" "$?"

WINDOWS="$(printf '%s\n' "$ROOTS" | awk '$1 == "SCENES" { total += $2 } END { print total + 0 }')" \
    || broke "read how many windows it found" "awk" "$?"
case "$WINDOWS" in
    ''|*[!0-9]*) broke "read how many windows it found" "awk, which printed no number," "0" ;;
esac
UNROOTED="$(printf '%s\n' "$ROOTS" | awk '$1 == "BARE" || $1 == "HOSTED" || $1 == "UNREAD" { sub(/^[A-Z]+ /, ""); print }')" \
    || broke "read which windows it refused" "awk" "$?"

if [ "$WINDOWS" -eq 0 ]; then
    echo "REFUSED: this check found no window in $COUNT Swift files, so it held none of them"
    echo "         to the body style (ovation#941). It looks for the scenes an app is made of,"
    echo "         Window, WindowGroup, Settings and MenuBarExtra among them, each opening its"
    echo "         braces at the end of its own line. Say here how the app makes its windows now."
    exit 1
fi

if [ -n "$UNROOTED" ]; then
    echo "REFUSED: a window that gives its text no default style (ovation#941)."
    echo "         A text given no style of its own is drawn in the system font, which no"
    echo "         settled design names. So the root of every window sets the list's body"
    echo "         style, and a text nobody styled is drawn in it."
    printf '%s\n' "$UNROOTED"
    echo "         Put .typeRoot() on the root view, straight inside the window's braces."
    echo "         This check reads a window written with its opening brace at the end of the line that names it,"
    echo "         and refuses one written any other way, since it cannot see that one's root."
    echo "         A view the app hosts by hand is hosted from $LIST,"
    echo "         where it is given the same root."
    exit 1
fi

if [ "$WINDOWS" -eq 1 ]; then HELD="the 1 window the app makes sets"; else HELD="each of the $WINDOWS windows the app makes sets"; fi
echo "OK: no font or line height is set by hand in $COUNT Swift files; every one comes from $LIST,"
echo "    and $HELD the body style on its root."
