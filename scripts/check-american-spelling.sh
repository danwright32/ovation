#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a British spelling in text the app writes (ovation#1025)."""

import bisect
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("OVATION_REPO_ROOT") or os.path.dirname(HERE)
LIST = os.environ.get("OVATION_SPELLING_LIST") or os.path.join(HERE, "british-spellings.tsv")
EXCEPTIONS = (os.environ.get("OVATION_SPELLING_EXCEPTIONS")
              or os.path.join(HERE, "british-spelling-exceptions.tsv"))
APP = "Ovation"
KINDS = ("word", "part", "ise")
LETTERS = re.compile(r"[a-z]+")
WORD = re.compile(r"[A-Za-z]+")
TOKEN = re.compile(r'//[^\n]*|/\*|(#*)("""|")|[()]')
BLOCK = re.compile(r"/\*|\*/")


def refuse(headline, lines=()):
    print("REFUSED: %s (ovation#1025)." % headline)
    for line in lines:
        print(line)
    sys.exit(1)


def rows_of(path, what):
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except (OSError, UnicodeDecodeError) as err:
        refuse("the spelling check could not read %s, so it checked nothing" % what,
               ["         %s: %s" % (path, err)])
    return [line.split("\t") for line in text.split("\n") if line != ""]


class Spelling:
    def __init__(self, kind, british, american):
        self.kind = kind
        if kind == "ise":
            self.pattern = british + "(?:e|ing|a)"
            self.said = "%se, write %se" % (british, american)
        else:
            self.pattern = british
            self.said = "%s, write %s" % (british, american)
        self.matcher = re.compile(self.pattern)

    def is_in(self, word):
        if self.kind == "word":
            return self.matcher.fullmatch(word) is not None
        return self.matcher.search(word) is not None


def read_list():
    spellings, seen = [], set()
    for number, row in enumerate(rows_of(LIST, "its list of British spellings"), 1):
        where = "row %d of the list (%s)" % (number, LIST)
        if len(row) != 3:
            refuse("%s is not a kind, a British spelling and an American one, tab separated" % where)
        kind, british, american = row
        if kind not in KINDS:
            refuse("%s is of a kind this check does not know" % where,
                   ["         word is that whole word, part is any word holding it, and ise is any word",
                    "         holding it before e, ing or a (recognis: recognise, recognising, recognisable)."])
        if not LETTERS.fullmatch(british) or not LETTERS.fullmatch(american):
            refuse("%s holds something other than lower case letters" % where)
        if british == american:
            refuse("%s gives the same spelling twice, so it would refuse the American one" % where)
        if british in seen:
            refuse("%s lists a spelling an earlier row already lists" % where)
        seen.add(british)
        spellings.append(Spelling(kind, british, american))
    if not spellings:
        refuse("the list of British spellings is empty, so this check would refuse nothing",
               ["         %s" % LIST])
    return spellings


def read_exceptions():
    excepted = {}
    for number, row in enumerate(rows_of(EXCEPTIONS, "its exceptions"), 1):
        where = "row %d of the exceptions" % number
        if len(row) != 3 or not row[0] or not row[1]:
            refuse("%s is not a file, the literal's exact text and a reason, tab separated" % where,
                   ["         %s" % EXCEPTIONS])
        if not row[2].strip():
            refuse("%s gives no reason" % where,
                   ["         %s" % EXCEPTIONS,
                    "         An exception is a value another system spells its own way, or one already",
                    "         stored, and its reason says which."])
        excepted[(row[0], row[1])] = number
    return excepted


class Unclosed(Exception):
    def __init__(self, at):
        super().__init__(at)
        self.at = at


def read_string(text, opened, at, hashes, triple, found):
    close = ('"""' if triple else '"') + "#" * hashes
    lead = "\\" + "#" * hashes
    step = re.compile(re.escape(lead) + "|" + re.escape(close) + ("" if triple else "|\n"))
    body, start, pieces = at, at, []
    while True:
        match = step.search(text, at)
        if match is None or match.group(0) == "\n":
            raise Unclosed(opened)
        if match.group(0) == close:
            pieces.append((start, text[start:match.start()]))
            found.append((opened, text[body:match.start()], pieces))
            return match.end()
        pieces.append((start, text[start:match.start()]))
        if text.startswith("(", match.end()):
            at = read_code(text, match.end() + 1, found, opened)
        elif text.startswith("u{", match.end()) and "}" in text[match.end():match.end() + 12]:
            at = text.index("}", match.end()) + 1
        else:
            at = match.end() + 1
        start = at


def skip_block(text, at):
    depth = 1
    while depth:
        match = BLOCK.search(text, at)
        if match is None:
            return len(text)
        depth += 1 if match.group(0) == "/*" else -1
        at = match.end()
    return at


def read_code(text, at, found, interpolating=None):
    depth = 0
    while True:
        match = TOKEN.search(text, at)
        if match is None:
            if interpolating is not None:
                raise Unclosed(interpolating)
            return len(text)
        token = match.group(0)
        at = match.end()
        if token == "/*":
            at = skip_block(text, at)
        elif token == "(":
            depth += 1
        elif token == ")":
            if interpolating is not None and depth == 0:
                return at
            depth -= 1
        elif not token.startswith("//"):
            at = read_string(text, match.start(), at, len(match.group(1)), match.group(2) == '"""', found)


def main():
    spellings = read_list()
    excepted = read_exceptions()
    anywhere = re.compile("|".join(spelling.pattern for spelling in spellings))
    app = os.path.join(ROOT, APP)
    files = sorted(os.path.join(folder, name)
                   for folder, _, names in os.walk(app) for name in names if name.endswith(".swift"))
    if not files:
        refuse("the spelling check found no Swift file under %s/, so it checked nothing" % APP,
               ["         It reads the text the app writes from %s." % app])

    findings, used, literals = [], set(), 0
    for path in files:
        shown = os.path.relpath(path, ROOT)
        try:
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
        except (OSError, UnicodeDecodeError) as err:
            findings.append("    %s  could not be read as UTF-8 (%s)" % (shown, type(err).__name__))
            continue
        lines = [match.start() for match in re.finditer("\n", text)]
        found = []
        try:
            read_code(text, 0, found)
        except Unclosed as unclosed:
            findings.append("    %s:%d  a string literal that never closes, so nothing after it was read"
                            % (shown, bisect.bisect_left(lines, unclosed.at) + 1))
            continue
        literals += len(found)
        for _, whole, pieces in found:
            for start, piece in pieces:
                if not anywhere.search(piece.lower()):
                    continue
                for word in WORD.finditer(piece):
                    lowered = word.group(0).lower()
                    spelling = next((s for s in spellings if s.is_in(lowered)), None)
                    if spelling is None:
                        continue
                    if (shown, whole) in excepted:
                        used.add((shown, whole))
                        continue
                    findings.append("    %s:%d  %s" % (
                        shown, bisect.bisect_left(lines, start + word.start()) + 1, spelling.said))

    unused = sorted(number for key, number in excepted.items() if key not in used)
    if findings:
        refuse("a British spelling in text the app writes", [
            "         Ovation spells the American way everywhere it writes, on screen and in the",
            "         files it exports: canceled, organized, color.",
        ] + findings + [
            "         Respell it. A value another system spells its own way, or one already stored,",
            "         is Dan's to except, and each exception is a row of",
            "         scripts/british-spelling-exceptions.tsv with its file, its exact text and the reason.",
        ])
    if unused:
        refuse("an exception to the spelling check that excepts nothing", [
            "         row %d of the exceptions excepts nothing: its file no longer holds that literal,"
            % number for number in unused
        ] + [
            "         or the literal holds no spelling on the list. Take the row out of",
            "         %s." % EXCEPTIONS,
        ])
    if literals == 0:
        refuse("the spelling check read no string literal in %d Swift files, so it checked nothing"
               % len(files))

    def counted(count, noun):
        return "%d %s%s" % (count, noun, "" if count == 1 else "s")
    print("OK: no British spelling from the list of %d in %s of %s under %s/, with %s, each still needed."
          % (len(spellings), counted(literals, "string literal"), counted(len(files), "Swift file"),
             APP, counted(len(excepted), "exception")))


if __name__ == "__main__":
    main()
