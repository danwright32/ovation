#!/bin/bash
# Refuse a second hand rolled copy of the product's word-that-is-a-control, and a
# held back word that picks its own size instead of taking ActionWord.heldBack's.
#
#     check-one-action-word.sh
#
# ovation#450. A control in this product is a WORD that looks like a control
# before anybody points at it (L49). `ActionWord` is that word,
# and it also owns the other half of the pair, the quiet unpressable treatment a
# word gets when nothing does what it says yet.
#
# WHY A SCAN AND NOT A NOTE. There were exactly TWO hand rolled copies of the
# treatment when `ActionWord` was written, the invoice screen's Review and the
# invoice list's action, and they had already drifted: one carried a screen
# reader label saying why it could not be pressed and the other did not. A shared
# component that converts the site in front of whoever built it and leaves the
# rest standing is not consolidation, and the next screen either copies it by eye
# or invents its own (L613). The receipts queue, the review and send screen and
# the Clients screen are all still to be drawn and each of them wants this word.
#
# HOW A COPY IS RECOGNISED. Not by its name, which is the thing a copy changes,
# but by what it cannot do without: `.underline(`, or a text renderer, one of which
# a copy of the underlined or the held back word has to declare to look the same
# (ovation#969).
#
# ONE FILE IS ALLOWED ALL OF IT, `ActionWord.swift` itself, so the list is not
# empty: a guard whose allowed list is empty is one nobody would notice had
# stopped matching anything (L98). `DesignLine.swift` is allowed a part of it: a
# text renderer, because a tight heading's letters are drawn past their line
# (ovation#1189), and only while the file fills and strokes nothing. An underline
# there is refused as anywhere else.
set -uo pipefail

# The tree to judge, overridable so the suite can drive this over a STAGED tree
# rather than only over the repository it lives in: a guard verified against the
# current tree passes for as long as that tree happens to be clean and says
# nothing about what it would catch (L1, L2).
REPO_ROOT="${OVATION_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/swift_code.py"
OWNER="Ovation/Invoices/ActionWord.swift"
LETTERS="Ovation/Roster/DesignLine.swift"
UNDERLINE='\.underline\('
OWN_LINE='(^|[^[:alnum:]_])TextRenderer([^[:alnum:]_]|$)|\.textRenderer\('
HELD_BACK='treatment:[[:space:]]*\.heldBack'

cd "$REPO_ROOT" || exit 1

if [ ! -f "$OWNER" ]; then
    echo "REFUSED: $OWNER is not there, so this guard is checking nothing."
    echo "    It names the one file allowed to draw an underlined control."
    exit 1
fi

if ! CODE="$(mktemp -d)" || [ -z "$CODE" ]; then
    echo "CANNOT MEASURE: no temporary folder could be made to read the app's Swift in, so nothing was judged."
    exit 4
fi
trap 'rm -rf "$CODE"' EXIT
if ! read_as_code="$(python3 "$READER" --code-only --mirror Ovation "$CODE/Ovation" 2>&1)"; then
    echo "CANNOT MEASURE: the app's Swift could not be read without its comments and strings, so nothing was judged."
    echo "    scripts/lib/swift_code.py said: $read_as_code"
    exit 4
fi

# The owner must actually carry the thing, or the guard is exempting a file that
# no longer does the job and every other site is free (L96, L400).
lost=""
grep -qE "$UNDERLINE" "$CODE/$OWNER" || lost="an underline"
grep -qE "$OWN_LINE" "$CODE/$OWNER" || lost="${lost:+$lost or }a held back word's line"
grep -qE "$HELD_BACK" "$CODE/$OWNER" || lost="${lost:+$lost or }the held back word's one size"
if [ -n "$lost" ]; then
    echo "REFUSED: $OWNER no longer draws $lost, so the shape this guard"
    echo "         recognises is not there and every other file is now exempt by"
    echo "         accident. Either the component moved or the idiom changed;"
    echo "         say which, here."
    exit 1
fi

DRAWS_MORE='\.(fill|stroke)\('
if [ -f "$LETTERS" ] && grep -qE "$OWN_LINE" "$CODE/$LETTERS"; then
    if grep -qE "$DRAWS_MORE" "$CODE/$LETTERS"; then
        echo "REFUSED: $LETTERS may hold a text renderer because it draws only a"
        echo "         heading's own letters past their line (ovation#1189), and it now"
        echo "         draws something more, which could be a second underline."
        exit 1
    fi
fi

sized=""
found=""
while IFS= read -r file; do
    [ "$file" = "$OWNER" ] && continue
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        sized="$sized    $file:${line%%:*}"$'\n'
    done <<< "$(grep -nE "$HELD_BACK" "$CODE/$file")"
    shape="$UNDERLINE|$OWN_LINE"
    [ "$file" = "$LETTERS" ] && shape="$UNDERLINE"
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        found="$found    $file:${line%%:*}"$'\n'
    done <<< "$(grep -nE "$shape" "$CODE/$file")"
done < <(find Ovation -name '*.swift' -type f | sort)

if [ -n "$sized" ]; then
    echo "REFUSED: a held back word that picks its own size. The design draws every one at"
    echo "         11.5 points, and picked by hand they came to three sizes (ovation#969)."
    printf '%s' "$sized"
    echo "         Use ActionWord.heldBack(word, press:notYet:spoken:) instead."
fi
if [ -n "$found" ]; then
    echo "REFUSED: a second hand rolled copy of the product's word-that-is-a-control."
    echo "         An underlined control is ActionWord and nothing else, so that the"
    echo "         pressable and the quiet treatments cannot drift apart (ovation#450)."
    printf '%s' "$found"
    echo "         Use ActionWord(word:style:press:notYet:) instead."
fi
[ -z "$sized$found" ] || exit 1

echo "OK: one underlined control in the app's Swift, and it is $OWNER."
