#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a design score picture script that puts a figure in place of one it could not read (ovation#1192)."""

import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from repo_root import ROOT  # noqa: E402

SCORES = os.path.join(ROOT, "OvationHostedTests", "DesignScore")
SHARED = os.path.join("ChromePicture", "window-corner.mjs")
SCRIPT = re.compile(r"\.[cm]js$|^chrome-picture\.")

PARSE = re.compile(r"(?<![\w$])(?:parseFloat|parseInt|Number)\s*\(")
OTHERWISE = re.compile(r"(?:\|\||\?\?)=?[(\s]*")
FIGURE = re.compile(r"[-+]?\s*\.?\d|([\"'`])\s*[-+]?\.?\d[\d.]*\s*(?:px|r?em|pt|%)?\s*\1")
PICKED = re.compile(r"(?<![\w$])is(?:NaN|Finite|Integer|SafeInteger)\s*\([^()]*(?:\([^()]*\)[^()]*)*\)[\s)]*\?(?![?.])")
CORNER = re.compile(r"border[A-Za-z-]*radius|windowRadius", re.IGNORECASE)
HANDED = re.compile(r"(?<![\w$])windowCorner\s*\(")
REGEX_AFTER = "(,=:[!&|?{};+-*%<>~^"


class Fault(Exception):
    pass


def blanked(text):
    return re.sub(r"[^\n]", " ", text)


def readings(text):
    said, code = [], []
    depths, i, before = [], 0, ""

    def take(end, keep_said, keep_code):
        nonlocal i
        piece = text[i:end]
        said.append(piece if keep_said else blanked(piece))
        code.append(piece if keep_code else blanked(piece))
        i = end

    def template(start):
        at = start
        while at < len(text):
            if text[at] == "\\":
                at += 2
            elif text[at] == "`":
                return at + 1, False
            elif text.startswith("${", at):
                return at + 2, True
            else:
                at += 1
        raise ValueError("a template that never ends")

    while i < len(text):
        if text.startswith("//", i):
            end = text.find("\n", i)
            take(len(text) if end < 0 else end, False, False)
            continue
        if text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end < 0:
                raise ValueError("a comment that never ends")
            take(end + 2, False, False)
            continue
        here = text[i]
        literal = None
        if here in "\"'":
            literal = re.compile(r"%s(?:\\.|[^\\\n%s])*%s" % (here, here, here), re.S).match(text, i)
            if not literal:
                raise ValueError("a string that never ends")
        elif here == "/" and (not before or before in REGEX_AFTER):
            literal = re.compile(r"/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n\[])+/[a-z]*").match(text, i)
        if literal:
            take(literal.end(), True, False)
            before = "'"
            continue
        if here == "`" or (here == "}" and depths and depths[-1] == 0):
            if here == "}":
                depths.pop()
            end, opened = template(i + 1)
            take(end, True, False)
            if opened:
                depths.append(0)
            before = "{" if opened else "'"
            continue
        if depths and here in "{}":
            depths[-1] += 1 if here == "{" else -1
        take(i + 1, True, True)
        if not here.isspace():
            before = here
    if depths:
        raise ValueError("a template that never ends")
    return "".join(said), "".join(code)


def defaults(said, code):
    for spot in re.finditer(r"\|\||\?\?", code):
        if FIGURE.match(said, OTHERWISE.match(said, spot.start()).end()):
            yield spot.start()


def refusals(name, text):
    said, code = readings(text)
    found = []
    if name != SHARED:
        found += [(m.start(), "turns what it read into a number itself") for m in PARSE.finditer(code)]
        corner = CORNER.search(said)
        if corner and not HANDED.search(code):
            found.append((corner.start(), "names the window's corner and never calls windowCorner"))
    found += [(at, "puts a figure in place of one that is not there") for at in defaults(said, code)]
    found += [(m.start(), "picks a figure where the one read is not a number") for m in PICKED.finditer(code)]
    return ["%s:%d: %s" % (name, text.count("\n", 0, at) + 1, why) for at, why in sorted(found)]


def main():
    if not os.path.isdir(SCORES):
        raise Fault("there is no folder %s to read picture scripts in" % SCORES)

    def unlisted(error):
        raise Fault("a folder of picture scripts could not be listed (%s)" % error)

    names = sorted(os.path.relpath(os.path.join(folder, each), SCORES)
                   for folder, _, files in os.walk(SCORES, onerror=unlisted)
                   for each in files if SCRIPT.search(each))
    if SHARED not in names:
        raise Fault("the shared read of the window's corner is not at %s" % os.path.join(SCORES, SHARED))
    if names == [SHARED]:
        raise Fault("no picture script was found under %s" % SCORES)
    refused = []
    for name in names:
        try:
            with open(os.path.join(SCORES, name), encoding="utf-8") as handle:
                refused += refusals(name, handle.read())
        except (OSError, ValueError) as error:
            raise Fault("%s could not be read (%s)" % (name, error))
    if refused:
        print("REFUSED: a design score picture script can record a figure it never read (ovation#1192).")
        for line in refused:
            print("        " + line)
        print("    An unreadable figure has to stop the script, so the score is a 2 and never a guess. Return")
        print("    the text the page gives and hand it to windowCorner in %s, or, for" % SHARED)
        print("    another figure, to a read beside it that throws on what it cannot read.")
        return 1
    print("OK: %d picture script file(s) read, and none puts a figure in place of one it could not read."
          % len(names))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Fault as fault:
        print("CHECK FAULT: %s." % fault)
        print("Nothing was decided about the picture scripts.")
        sys.exit(4)
    # An error nobody named is a fault here too, never python's own 1, which
    # the push gate reads as this check's finding (ovation#1294).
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
