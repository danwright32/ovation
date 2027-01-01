#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Refuse a chromeless button anywhere but the one style that gives it a hit area.

    check-whole-target.sh

ovation#615. A plain style button hit tests only what its label paints, so a
row with a clear background answers a click on its words and nothing to the
right of them. Dan met it in the rail on 2026-09-28, and the same dead space
could sit behind every one of the app's 21 plain buttons, of which only the
ones whose author happened to remember carried a content shape.

WHY A SCAN AND A STYLE, NOT A SCAN FOR THE SHAPE. Whether a given button's
label carries a content shape is a question about Swift's structure, and a
line scan reading for it would be satisfied by a shape anywhere near the button
rather than on its label (L135, L178). A behaviour each call site has to opt
into cannot be enforced by reading the call sites at all (L621). So the shape
lives in `WholeTarget`, which is the plain style with the label's content shape
added, and what this refuses is the one thing a site cannot do without to skip
it: naming a chromeless style itself (L613).

IT READS CALLS, NOT LINES (review of #644). The first version matched one line
at a time, so `.buttonStyle(` with its argument on the next line passed, and so
did `.borderless`, the other chromeless style, which hit tests the same way. A
guard matching one spelling of a construct is walked round by the next person to
write it differently (L247). So each file is read whole, with its comments and
string literals blanked out and its line breaks kept, and the patterns below
match across whitespace and line breaks. A match is reported at the line where
it starts.

WHAT COUNTS AS NAMING THE STYLE: `.buttonStyle(.plain)` and `.buttonStyle(
.borderless)` however they are spaced or broken across lines, the types
`PlainButtonStyle` and `BorderlessButtonStyle`, and `.plain as` or
`.borderless as`, which is the shorthand handed somewhere as a value.

NO SITE IS EXEMPT, and that was decided site by site rather than assumed: a
word meant to be pressed on the word has a label whose frame IS the word, so
the style costs it nothing. A future site that genuinely wants hit testing by
what is painted is a change to this file with its reason, not a quiet line.

COMMENTS AND STRINGS ARE NOT READ. Prose about the construct is not the
construct, and refusing it would refuse the explanation (L673). Each file is
read through scripts/lib/swift_code.py, which follows an interpolation to its
closing parenthesis and a raw string to its own closing mark (ovation#665).

THE ALLOWED LIST IS ONE FILE and it must still do the job, or every other file
is exempt by accident (L96, L98, L400).

Exit codes: 0 every chromeless button goes through the owner, 1 refused, 4 this
check stopped on an error it did not expect.
"""
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import swift_code  # noqa: E402
from repo_root import ROOT as REPO_ROOT  # noqa: E402

OWNER = "Ovation/App/WholeTarget.swift"

CHROMELESS = re.compile(
    r"buttonStyle\(\s*\.(?:plain|borderless)\b"
    r"|\b(?:Plain|Borderless)ButtonStyle\b"
    r"|\.(?:plain|borderless)\s+as\b")
PLAIN_IN_OWNER = re.compile(r"buttonStyle\(\s*\.plain\b|\bPlainButtonStyle\b")

def line_of(text, offset):
    return text.count("\n", 0, offset) + 1


def main():
    os.chdir(REPO_ROOT)
    if not os.path.isfile(OWNER):
        print("REFUSED: %s is not there, so this guard is checking nothing." % OWNER)
        print("    It names the one file allowed to use the plain button style.")
        return 1

    # The owner must still be the plain style WITH a content shape, or the guard
    # is sending every site to a style that no longer gives them one.
    owner = swift_code.code_only(swift_code.read(OWNER))
    if not PLAIN_IN_OWNER.search(owner) or ".contentShape(" not in owner:
        print("REFUSED: %s no longer draws the plain style with a content shape on" % OWNER)
        print("         its label, so the style this guard sends every button to does not")
        print("         do what it is for, and every other file is now exempt by accident.")
        print("         Either the component moved or its job changed; say which, here.")
        return 1

    found = []
    for directory, _, filenames in os.walk("Ovation"):
        for filename in filenames:
            if not filename.endswith(".swift"):
                continue
            path = os.path.join(directory, filename)
            if path == OWNER:
                continue
            code = swift_code.code_only(swift_code.read(path))
            for match in CHROMELESS.finditer(code):
                found.append((path, line_of(code, match.start())))

    if found:
        print("REFUSED: a chromeless button outside WholeTarget. A plain or borderless")
        print("         button hit tests only what its label paints, so a row with a clear")
        print("         background answers on its words and nowhere else (ovation#615).")
        for path, line in sorted(found):
            print("    %s:%d" % (path, line))
        print("         Use .buttonStyle(WholeTarget()), or WholeTarget(shape) where the")
        print("         label draws a shape of its own.")
        return 1

    print("OK: every chromeless button in the app's Swift takes its clicks across its label, "
          "through %s." % OWNER)
    return 0


# An error nobody named is not this check's finding: it answers 4, which the
# push gate reads as could not measure, never python's own 1 (ovation#1294).
if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        at = error.__traceback__
        while at.tb_next is not None:
            at = at.tb_next
        print("CHECK FAULT: this check stopped on an error it did not expect: %s, at line %d of %s."
              % (type(error).__name__, at.tb_lineno,
                 os.path.basename(at.tb_frame.f_code.co_filename)))
        print("    Nothing was decided, and a check that stopped is not a pass. Only the kind of")
        print("    error is said: its own words can quote what was being read.")
        sys.exit(4)
