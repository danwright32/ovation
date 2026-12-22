#!/bin/bash
set -uo pipefail

REPO_ROOT="${OVATION_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LIST="Ovation/Roster/OvationType.swift"
PDF="Ovation/Document/InvoicePDF.swift"

cd "$REPO_ROOT" || exit 1

if [ ! -f "$LIST" ]; then
    echo "REFUSED: $LIST is not there, so this check is checking nothing."
    echo "    It names the one file allowed to make a font, the list of text styles (ovation#941)."
    exit 1
fi

if ! grep -q 'enum OvationType' "$LIST"; then
    echo "REFUSED: $LIST no longer holds the list of text styles (enum OvationType),"
    echo "         so the file this check allows to make fonts is exempt by accident."
    echo "         Say here where the list went."
    exit 1
fi

if [ -f "$PDF" ] && ! grep -q 'CTFontManagerCreateFontDescriptorsFromURL' "$PDF"; then
    echo "REFUSED: $PDF no longer draws from its own bundled face files, so the"
    echo "         reason it may make fonts outside the list is gone. It is allowed"
    echo "         because the invoice PDF's design names Lato and Merriweather."
    exit 1
fi

FILES="$(find Ovation -name '*.swift' -type f | sort)"
COUNT="$(printf '%s\n' "$FILES" | grep -c .)"

FOUND="$(printf '%s\n' "$FILES" | tr '\n' '\0' | xargs -0 awk -v list="$LIST" -v pdf="$PDF" '
    function flag(kind) { printf "    %s:%d  %s\n", FILENAME, FNR, kind }
    FILENAME == list || FILENAME == pdf { next }
    {
        line = $0
        sub(/(^|[ \t])\/\/.*$/, "", line)
        if (line == "") next
        rest = line
        gsub(/\.font\(OvationType\./, "", rest)
        gsub(/\.font\([a-z][A-Za-z]*(\.[a-z][A-Za-z]*)*\.font\)/, "", rest)
        gsub(/\.font = OvationType\./, "", rest)
        gsub(/\.font = [a-z][A-Za-z]*(\.[a-z][A-Za-z]*)*\.font[ \t]*$/, "", rest)
        if (line ~ /\.system\(/) flag("a system font")
        else if (line ~ /NSFont/) flag("an AppKit font")
        else if (line ~ /CTFont/) flag("a Core Text font")
        else if (line ~ /(^|[^A-Za-z])Font\./) flag("a font made by hand")
        else if (line ~ /\.custom\("/) flag("a font made by hand")
        else if (line ~ /\.(fontWeight|fontDesign|fontWidth)\(|\.(bold|italic|monospaced)\(\)/) flag("a weight or design set by hand")
        else if (rest ~ /\.font\(|\.font = /) flag("a font that is not a list style")
    }
')"

if [ -n "$FOUND" ]; then
    echo "REFUSED: a font set by hand outside the list of text styles (ovation#941)."
    echo "         Every text is drawn in a style from $LIST,"
    echo "         so the app keeps the faces its settled designs name."
    printf '%s\n' "$FOUND"
    echo "         Use .typeStyle(_:) or .typeFace(_:) with a style from the list, or"
    echo "         .font(OvationType.<style>.font) on a control. A new size or weight"
    echo "         is a new style in the list, quoted from its design rule."
    exit 1
fi

echo "OK: no font is set by hand in $COUNT Swift files; every one comes from $LIST."
