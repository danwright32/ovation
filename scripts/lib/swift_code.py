#!/usr/bin/env python3
"""Read Swift as code: comments out, strings known. swift_code.py [--code-only] FILE, or --mirror FROM TO."""
import os
import re
import sys

COMMENT, TEXT, ESCAPE, QUOTE, PATTERN = range(1, 6)
IN_CODE = re.compile(r'//|/\*|/|#*"|#+/|[()]')
BLOCK_EDGE = re.compile(r"/\*|\*/")
PATTERN_PART = re.compile(r"\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n\[]")
OPENS_A_PATTERN = "([{,:=;"
NEVER_STARTS_A_PATTERN = " \t\n/*=)"
DECLARES_AN_OPERATOR = re.compile(r"\bfunc[ \t]*\Z")
NOT_A_LINE_BREAK = re.compile(r"[^\n]")


class Unclosed(Exception):
    def __init__(self, at):
        super().__init__(at)
        self.at = at


class Source:
    """One Swift file read once: which spans are not code, and every string literal in it.

    spans holds (start, end, kind) in order for everything that is not code: COMMENT,
    TEXT (what a string literal says), ESCAPE (a backslash sequence or the lead of an
    interpolation), QUOTE (a delimiter) or PATTERN (inside a regex literal). Code
    interpolated into a string is code, so no span covers it. literals holds
    (where it opens, its whole body, [(where a piece starts, the piece)]) for each
    string literal in the order they close. With strict, a string literal that never
    closes raises Unclosed; without, it ends with its line, or with the file.
    """

    def __init__(self, text, strict=False):
        self.text = text
        self.spans = []
        self.literals = []
        self._strict = strict
        self._read()

    def _mark(self, start, end, kind):
        if end > start:
            self.spans.append((start, end, kind))

    def _pattern_end(self, at):
        text = self.text
        if text[at + 1:at + 2] in NEVER_STARTS_A_PATTERN:
            return -1
        if at > 0 and not (text[at - 1].isspace() or text[at - 1] in OPENS_A_PATTERN):
            return -1
        if DECLARES_AN_OPERATOR.search(text, max(0, at - 16), at):
            return -1
        index = at + 1
        while True:
            part = PATTERN_PART.match(text, index)
            if part is None:
                return index if text.startswith("/", index) and index > at + 1 else -1
            index = part.end()

    def _read(self):
        text, size = self.text, len(self.text)
        frames = []
        at = 0
        while at < size:
            frame = frames[-1] if frames else None
            if frame is not None and "opened" in frame:
                at = self._read_string(frame, frames, at)
                continue
            found = IN_CODE.search(text, at)
            if found is None:
                break
            token, start, at = found.group(0), found.start(), found.end()
            if token == "//":
                at = text.find("\n", start)
                at = size if at == -1 else at
                self._mark(start, at, COMMENT)
            elif token == "/*":
                depth = 1
                while depth:
                    edge = BLOCK_EDGE.search(text, at)
                    if edge is None:
                        at = size
                        break
                    depth += 1 if edge.group(0) == "/*" else -1
                    at = edge.end()
                self._mark(start, at, COMMENT)
            elif token == "/":
                end = self._pattern_end(start)
                if end != -1:
                    self._mark(start, start + 1, QUOTE)
                    self._mark(start + 1, end, PATTERN)
                    self._mark(end, end + 1, QUOTE)
                    at = end + 1
            elif token.endswith('"'):
                hashes = len(token) - 1
                triple = text.startswith('""', at)
                if triple and hashes:
                    line = text.find("\n", at)
                    triple = text.find('"' + "#" * hashes, at, size if line == -1 else line) == -1
                at += 2 if triple else 0
                self._mark(start, at, QUOTE)
                close = ('"""' if triple else '"') + "#" * hashes
                lead = "\\" + "#" * hashes
                frames.append({
                    "opened": start, "triple": triple, "close": close, "lead": lead,
                    "body": at, "piece": at, "pieces": [],
                    "step": re.compile(re.escape(lead) + "|" + re.escape(close) + ("" if triple else "|\n")),
                })
            elif token.endswith("/"):
                closer = "/" + "#" * (len(token) - 1)
                end = text.find(closer, at)
                if end != -1:
                    self._mark(start, at, QUOTE)
                    self._mark(at, end, PATTERN)
                    self._mark(end, end + len(closer), QUOTE)
                    at = end + len(closer)
            elif frame is not None:
                if token == "(":
                    frame["depth"] += 1
                elif frame["depth"] == 0:
                    frames.pop()
                    frames[-1]["piece"] = at
                else:
                    frame["depth"] -= 1
        strings = [frame for frame in frames if "opened" in frame]
        if strings and self._strict:
            raise Unclosed(strings[-1]["opened"])
        for frame in strings:
            self._close(frame, size)

    def _close(self, frame, end):
        text = self.text
        frame["pieces"].append((frame["piece"], text[min(frame["piece"], end):end]))
        self.literals.append((frame["opened"], text[frame["body"]:end], frame["pieces"]))

    def _read_string(self, frame, frames, at):
        text, size = self.text, len(self.text)
        found = frame["step"].search(text, at)
        if found is None:
            self._mark(at, size, TEXT)
            return size
        start, token = found.start(), found.group(0)
        self._mark(at, start, TEXT)
        if token == frame["close"]:
            self._close(frame, start)
            self._mark(start, found.end(), QUOTE)
            frames.pop()
            return found.end()
        if token == "\n":
            if self._strict:
                raise Unclosed(frame["opened"])
            self._close(frame, start)
            frames.pop()
            return found.end()
        frame["pieces"].append((frame["piece"], text[frame["piece"]:start]))
        after = found.end()
        if text.startswith("(", after):
            self._mark(start, after, ESCAPE)
            frames.append({"depth": 0})
            frame["piece"] = size
            return after + 1
        if text.startswith("u{", after) and "}" in text[after:after + 12]:
            end = text.index("}", after) + 1
        elif text.startswith("\n", after) and not frame["triple"]:
            end = after
        else:
            end = min(after + 1, size)
        self._mark(start, end, ESCAPE)
        frame["piece"] = end
        return end

    def _blanked(self, gone):
        text, parts, at = self.text, [], 0
        for start, end, kind in self.spans:
            if kind in gone:
                parts.append(text[at:start])
                parts.append(NOT_A_LINE_BREAK.sub(" ", text[start:end]))
                at = end
        parts.append(text[at:])
        return "".join(parts)

    def without_comments(self):
        return self._blanked((COMMENT,))

    def code_only(self):
        return self._blanked((COMMENT, TEXT, ESCAPE, PATTERN))


def without_comments(text):
    """The same text with every comment blanked to spaces: each line and column stays where it was, strings are left whole."""
    return Source(text).without_comments()


def code_only(text):
    """without_comments, and what each string and regex literal says blanked too; code interpolated into a string stays."""
    return Source(text).code_only()


def string_literals(text):
    """Every string literal as (where it opens, its whole body, [(where a piece starts, the piece)]); Unclosed where one never closes."""
    return Source(text, strict=True).literals


def read(path):
    with open(path, encoding="utf-8", errors="replace") as handle:
        return handle.read()


def mirror(source, destination, reading):
    if not os.path.isdir(source):
        raise OSError("%s is not a folder" % source)
    count = 0
    for folder, _, names in os.walk(source):
        for name in sorted(names):
            if not name.endswith(".swift"):
                continue
            path = os.path.join(folder, name)
            copy = os.path.join(destination, os.path.relpath(path, source))
            os.makedirs(os.path.dirname(copy), exist_ok=True)
            with open(copy, "w", encoding="utf-8") as handle:
                handle.write(reading(read(path)))
            count += 1
    return count


def main(argv):
    reading = without_comments
    if argv[:1] == ["--code-only"]:
        reading, argv = code_only, argv[1:]
    try:
        if len(argv) == 3 and argv[0] == "--mirror":
            print(mirror(argv[1], argv[2], reading))
            return 0
        if len(argv) == 1 and not argv[0].startswith("--"):
            sys.stdout.write(reading(read(argv[0])))
            return 0
    except OSError as why:
        print("swift_code.py could not read or write: %s" % why, file=sys.stderr)
        return 2
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
