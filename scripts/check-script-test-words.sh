#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = "Refuse a shell suite that judges a script's exit code and hides what the script said."
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from script_suites import judge  # noqa: E402

COMMAND = r"(?:(?<=[\n;&|{(])|(?<=\bthen)|(?<=\bdo)|(?<=\belse)|\A)[ \t]*"
CHECK = re.compile(COMMAND + r"(check)[ \t]")
PRINTS = re.compile(COMMAND + r"(echo|printf)[ \t]")
ASSIGNS = re.compile(r"(?<![\w$./-])(\w+)=(?!\"?\$\?)")
SAVED = re.compile(r"(?<![\w$./-])(\w+)=\"?\$\?")
THEN_SAVED = re.compile(r"[ \t]*(?:;|\n|\|\|)\s*(?:local[ \t]+)?(\w+)=\"?\$\?")
THEN_READ = re.compile(r"[ \t]*[;\n]\s*(?=(?:check|echo|printf)[ \t])")
FUNCTION = re.compile(r"^[ \t]*\w+\(\)[ \t]*\{", re.M)
LOCALS = re.compile(r"\blocal[ \t]+([^\n;]+)")
HEREDOC = re.compile(r"<<(-?)[ \t]*(['\"]?)([A-Za-z_]\w*)\2")
PLAIN_QUOTE = re.compile(r"'[^']*'")
ESCAPING_QUOTE = re.compile(r"'(?:[^'\\]|\\.)*'", re.S)
EXPANDS = re.compile(r"\$\{?(\w+|\?)")

THROWN = r"(?:(?<![0-9&])1?|&)>[ \t]*/dev/null(?:[ \t]*2>(?:&1|[ \t]*/dev/null))?[)'\"]?"
READ = r"""(?:echo[ \t]+"?\$\?|printf[ \t]+\S+[ \t]+"\$\?"|\w+="?\$\?|check[ \t][^\n]*"\$\?)"""
CODE_ALONE = re.compile(THROWN + r"[ \t]*(?:[;\n]|\|\|)\s*" + READ)
ANSWER_ALONE = re.compile(THROWN + r"[ \t]*(?:&&|\|\||;[ \t]*then|\n[ \t]*then)\s*(?:echo|printf)\b")
ASKS_FOR_A_NAME = re.compile(r"\b(?:command[ \t]+-v|type)[ \t]+[^\s;&|]+[ \t]*\Z")


class Unreadable(Exception):
    pass


class Script:
    def __init__(self, text):
        self.text, self.literal = text, bytearray(len(text))
        self.unread, self.heredocs, self.reading = [], [], True
        self.end_of(0, None)
        if self.heredocs:
            raise Unreadable("a heredoc is opened on the last line")
        for start, end in self.unread:
            blank = re.sub(r"[^\n]", " ", self.text[start:end])
            self.text = self.text[:start] + blank + self.text[end:]
        self.reading = False

    def end_of(self, at, close, groups=False):
        text, size = self.text, len(self.text)
        quoted = close == '"'
        while at < size:
            char = text[at]
            if quoted:
                self.literal[at] = 1
            if char == "\\":
                at += 2
            elif char == close:
                return at + 1
            elif text.startswith("$(", at):
                at = self.end_of(at + 2, ")")
            elif text.startswith("${", at):
                at = self.end_of(at + 2, "}")
            elif char == '"' and not quoted:
                at = self.end_of(at + 1, '"')
            elif char == "'" and not quoted:
                start, at = at, self.past_single(at)
                self.literal[start:at] = b"\x01" * (at - start)
            elif char == "{" and groups:
                at = self.end_of(at + 1, "}", groups)
            elif char == "(" and close == ")":
                at = self.end_of(at + 1, ")")
            elif self.reading and not quoted and close != "}" and char in "#<\n":
                at = self.past_unread(at)
            else:
                at += 1
        if close:
            raise Unreadable("something opened with %s never closes" % close)
        return size

    def past_single(self, at):
        closing = ESCAPING_QUOTE if self.text[at - 1:at] == "$" else PLAIN_QUOTE
        closed = closing.match(self.text, at)
        if not closed:
            raise Unreadable("a single quote opened on line %d never closes" % self.line(at))
        return closed.end()

    def past_unread(self, at):
        text = self.text
        if text[at] == "#" and (at == 0 or text[at - 1] in " \t\n;("):
            ends = (text + "\n").index("\n", at)
            self.unread.append((at, ends))
            return ends
        if text.startswith("<<<", at):
            return at + 3
        opened = HEREDOC.match(text, at)
        if opened:
            self.heredocs.append((opened.group(3), r"\t*" if opened.group(1) else ""))
            return opened.end()
        if text[at] != "\n" or not self.heredocs:
            return at + 1
        for word, indent in self.heredocs:
            closing = re.compile(r"^%s%s$" % (indent, re.escape(word)), re.M).search(text, at + 1)
            if not closing:
                raise Unreadable("the heredoc opened on line %d never reaches its %s" % (self.line(at), word))
            self.unread.append((at, closing.end()))
            at = closing.end()
        self.heredocs = []
        return at

    def line(self, at):
        return self.text.count("\n", 0, at) + 1

    def found(self, pattern, start=0, end=None):
        for match in pattern.finditer(self.text, start, len(self.text) if end is None else end):
            at = match.start(1) if match.re.groups else match.start()
            if not self.literal[at]:
                yield match

    def words(self, at):
        words, text, size = [], self.text, len(self.text)
        while at < size:
            if text.startswith("\\\n", at):
                at += 2
            elif text[at] in " \t":
                at += 1
            elif text[at] in "\n;&|)":
                break
            else:
                start = at
                while at < size and text[at] not in " \t\n;&|)" and not text.startswith("\\\n", at):
                    at = self.past(at)
                words.append((start, at))
        return words

    def answers(self, at):
        words = self.words(at)
        end = words[-1][1]
        return not re.match(r"[ \t]*\|(?!\|)", self.text[end:]) \
            and not any(self.text[start] == ">" for start, _ in words)

    def says_aloud(self, at):
        return any(self.text.startswith(">&2", start) for start, _ in self.words(at))

    def past(self, at):
        text = self.text
        if text[at] == "\\":
            return at + 2
        if text[at] == '"':
            return self.end_of(at + 1, '"')
        if text[at] == "'":
            return self.past_single(at)
        if text.startswith("$(", at):
            return self.end_of(at + 2, ")")
        if text.startswith("${", at):
            return self.end_of(at + 2, "}")
        return at + 1

    def shown(self, start, end):
        names, at, quoted = set(), start, False
        while at < end:
            if self.text[at] == "\\":
                at += 2
            elif self.text.startswith("$(", at):
                at = self.end_of(at + 2, ")")
            elif self.text[at] == "'" and not quoted:
                at = self.past_single(at)
            else:
                quoted ^= self.text[at] == '"'
                match = EXPANDS.match(self.text, at)
                if match:
                    names.add(match.group(1))
                at += 1
        return names

    def used(self, start, end):
        return {match.group(1) for match in EXPANDS.finditer(self.text, start, end)}


def saved_codes(script):
    codes, captures, read_next = {}, [], {}
    for match in script.found(SAVED):
        codes.setdefault(match.group(1), set())
    for match in script.found(ASSIGNS):
        start = match.end()
        words = script.words(start)
        if not words or words[0][0] != start or "$(" not in script.text[start:words[0][1]]:
            continue
        end = words[0][1]
        saved = THEN_SAVED.match(script.text, end)
        if saved:
            codes[saved.group(1)].add(match.group(1))
            captures.append((match.start(), match.group(1)))
        direct = THEN_READ.match(script.text, end)
        if direct:
            read_next[direct.end()] = match.group(1)
            if any("?" in script.shown(*word) for word in script.words(direct.end())):
                captures.append((match.start(), match.group(1)))
    for match in script.found(ASSIGNS):
        start = match.end()
        words = script.words(start)
        if not words or words[0][0] != start or match.group(1) in codes:
            continue
        held = script.used(*words[0]) & set(codes)
        said = set().union(*(codes[name] for name in held)) if held else set()
        if held and not script.shown(*words[0]) & said:
            codes[match.group(1)] = said
    return codes, captures, read_next


def checks_that_hide(script, codes, read_next):
    for match in script.found(CHECK):
        words = script.words(match.start(1))
        values = words[2:4]
        if len(values) < 2:
            continue
        inside = {m.group(1) for start, end in values for m in script.found(SAVED, start, end)}
        read = set().union(*(script.used(*word) for word in values)) & set(codes) - inside
        direct = any("?" in script.shown(*word) for word in values)
        if not read and not direct:
            continue
        handed = set().union(*(script.shown(*word) for word in words[4:])) if words[4:] else set()
        text = "".join(script.text[start:end] for start, end in words[4:])
        wanted = [codes[name] for name in sorted(read)]
        if direct and match.start(1) in read_next:
            wanted.append({read_next[match.start(1)]})
        if "$" not in text or any(said and not said & handed for said in wanted):
            yield script.line(match.start(1)), "judges an exit code and would not print what the script said"


def helpers_that_hide(script, captures):
    for match in script.found(FUNCTION):
        end = script.end_of(match.end(), "}", groups=True)
        own = " ".join(m.group(1) for m in script.found(LOCALS, match.end(), end))
        printed = [m.start(1) for m in script.found(PRINTS, match.end(), end)]
        prints = [at for at in printed if script.answers(at)]
        handing = [script.words(at) for at in prints
                   + [at for at in printed if script.says_aloud(at)]
                   + [m.start(1) for m in script.found(CHECK, match.end(), end)]]
        shown = {name for words in handing for word in words[1:] for name in script.shown(*word)}
        for at, name in captures:
            if match.end() <= at < end and prints and name not in shown \
                    and re.search(r"\b%s\b" % name, own):
                yield script.line(at), "answers for a script in its own words and drops the script's"


def words_thrown_away(script):
    for match in CODE_ALONE.finditer(script.text):
        yield script.line(match.start()), "throws away what the script said and keeps its exit code"
    for match in ANSWER_ALONE.finditer(script.text):
        if not ASKS_FOR_A_NAME.search(script.text, 0, match.start()):
            yield script.line(match.start()), "throws away what the script said and keeps a yes or no"


def findings(name, text):
    try:
        script = Script(text)
        codes, captures, read_next = saved_codes(script)
        found = list(checks_that_hide(script, codes, read_next))
        found += helpers_that_hide(script, captures)
        found += words_thrown_away(script)
    except Unreadable as reason:
        return [(1, "could not be read, so nothing in it was checked: %s" % reason)]
    return sorted(set(found))


if __name__ == "__main__":
    sys.exit(judge(
        findings,
        refusal=["REFUSED: a shell suite would fail on an exit code without printing what the script",
                 "         said, so the reason is lost the first time it happens (ovation#1259)."],
        remedy=["         Hand check the script's output as a fourth argument,",
                '         check "..." "$STATUS" "0" "$OUT", or let check_exit run the script.',
                "         A helper that answers in a word of its own prints the script's words when",
                "         the answer is not the one it looks for."],
        clean="print what a script said when its exit code is wrong"))
