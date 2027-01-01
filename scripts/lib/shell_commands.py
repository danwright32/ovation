import re

RESERVED = {"then", "do", "else", "elif", "if", "while", "until", "!", "{", "}", "time"}
ASSIGNED = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\+?=")
HEREDOC = re.compile(r"<<(-?)[ \t]*(?:'([^'\n]+)'|\"([^\"\n]+)\"|\\?([^\s;|&<>()]+))")
SEPARATORS = "\n;&|"


class Unreadable(Exception):
    pass


class Command:
    def __init__(self, line):
        self.line, self.words, self.texts = line, [], []

    @property
    def assigned(self):
        return [word for word in self.words[:self._start()] if ASSIGNED.match(word)]

    @property
    def run(self):
        return self.words[self._start():]

    def _start(self):
        at = 0
        while at < len(self.words) and (self.words[at] in RESERVED or ASSIGNED.match(self.words[at])):
            at += 1
        return at


def commands(text, first_line=1):
    reader = _Reader(text, first_line)
    at = 0
    while at < len(text):
        at = reader.block(at, None)
    return reader.found


class _Reader:
    def __init__(self, text, first_line):
        self.text, self.first_line, self.found = text, first_line, []

    def line(self, at):
        return self.first_line + self.text.count("\n", 0, at)

    def block(self, at, closer):
        text, command, word, waiting = self.text, None, None, []
        cases, in_pattern = 0, False

        def end_word():
            nonlocal word
            if word is not None:
                command.words.append(word)
                word = None

        def end_command():
            nonlocal command, cases, in_pattern
            end_word()
            if command and command.words:
                if command.words[0] == "case" or command.run[:1] == ["case"]:
                    cases, in_pattern = cases + 1, True
                elif command.words[0] == "esac":
                    cases, in_pattern = max(cases - 1, 0), False
                self.found.append(command)
            command = None

        def end_case():
            end_word()
            if in_pattern and command and command.words[:1] == ["esac"]:
                end_command()

        while at < len(text):
            c = text[at]
            if c in SEPARATORS:
                if text.startswith(";;", at) and cases:
                    end_command()
                    in_pattern = True
                    at += 2
                    continue
                if c == "&" and text[at - 1:at] in (">", "<") or text.startswith("&>", at):
                    at += 1
                    continue
                end_case()
                if c == "|" and in_pattern:
                    word, command = None, None
                    at += 1
                    continue
                end_command()
                at += 1
                if c == "\n" and waiting:
                    at = self.heredocs(at, waiting)
                    waiting = []
                continue
            if c in " \t":
                end_word()
                at += 1
                continue
            if text.startswith("\\\n", at):
                end_word()
                at += 2
                continue
            if c == "#" and word is None:
                end = text.find("\n", at)
                at = len(text) if end < 0 else end
                continue
            if c == ")":
                end_case()
                if in_pattern or (command and (command.run[:1] == ["case"])):
                    if not in_pattern:
                        cases += 1
                    command, word, in_pattern = None, None, False
                    at += 1
                    continue
                end_command()
                at += 1
                if closer == ")":
                    return at
                continue
            if c == "`" and closer == "`":
                end_command()
                return at + 1
            if c == "(" and not in_pattern:
                if text.startswith("()", at):
                    command, word = None, None
                    at += 2
                    continue
                if text.startswith("((", at) and word is None:
                    at = self.sum(at + 2)
                    continue
                end_word()
                at = self.block(at + 1, ")")
                continue
            if c == "(":
                at += 1
                continue
            if command is None:
                command = Command(self.line(at))
            heredoc = HEREDOC.match(text, at) if c == "<" and not text.startswith("<<<", at) else None
            if heredoc:
                end_word()
                quoted = heredoc.group(2) or heredoc.group(3)
                waiting.append((command, quoted or heredoc.group(4), bool(quoted) or "\\" in heredoc.group(0)))
                at = heredoc.end()
                continue
            if text.startswith("<<<", at):
                end_word()
                at += 3
                continue
            if text[at:at + 2] in ("<(", ">("):
                end_word()
                at = self.block(at + 2, ")")
                continue
            if c in "<>":
                end_word()
                at += 1
                continue
            said, at = self.piece(at)
            word = (word or "") + said
        end_command()
        if closer:
            raise Unreadable("a %s is never closed" % closer)
        return at

    def piece(self, at):
        text, c = self.text, self.text[at]
        if c == "\\":
            return text[at + 1:at + 2], at + 2
        if c == "'":
            end = self.past(at + 1, "'")
            return text[at + 1:end - 1], end
        if text.startswith("$'", at):
            at += 2
            start = at
            while at < len(text) and text[at] != "'":
                at += 2 if text[at] == "\\" else 1
            if at >= len(text):
                raise Unreadable("a $' is never closed")
            return text[start:at], at + 1
        if c == '"':
            return self.expanded(at + 1, '"')
        if c == "$" or c == "`":
            return self.expansion(at)
        return c, at + 1

    def expansion(self, at, quoted=False):
        text, start = self.text, at
        if text.startswith("$((", at):
            at = self.sum(at + 3)
        elif text.startswith("$(", at):
            at = self.block(at + 2, ")")
        elif text[at] == "`":
            at = self.block(at + 1, "`")
        elif text.startswith("${", at):
            at += 2
            while at < len(text) and text[at] != "}":
                _, at = ("", at + 1) if quoted and text[at] == "'" else self.piece(at)
            if at >= len(text):
                raise Unreadable("a ${ is never closed")
            at += 1
        else:
            return "$", at + 1
        return text[start:at], at

    def expanded(self, at, closer):
        text, said = self.text, []
        while at < len(text) and text[at] != closer:
            if text[at] == "\\":
                said.append(text[at + 1:at + 2])
                at += 2
            elif text[at] in "$`":
                part, at = self.expansion(at, quoted=True)
                said.append(part)
            else:
                said.append(text[at])
                at += 1
        if at >= len(text):
            raise Unreadable("a %s is never closed" % closer)
        return "".join(said), at + 1

    def sum(self, at):
        depth = 0
        while at < len(self.text):
            if depth == 0 and self.text.startswith("))", at):
                return at + 2
            depth += {"(": 1, ")": -1}.get(self.text[at], 0)
            _, at = self.piece(at)
        raise Unreadable("a (( is never closed")

    def past(self, at, closer):
        end = self.text.find(closer, at)
        if end < 0:
            raise Unreadable("a %s is never closed" % closer)
        return end + len(closer)

    def heredocs(self, at, waiting):
        for command, name, literal in waiting:
            start = at
            while True:
                end = self.text.find("\n", at)
                line = self.text[at:] if end < 0 else self.text[at:end]
                if line.lstrip("\t") == name:
                    break
                if end < 0:
                    raise Unreadable("the text that ends at %s never ends" % name)
                at = end + 1
            body = self.text[start:at]
            command.texts.append((self.line(start), body))
            if not literal:
                inner = _Reader(body, self.line(start))
                inner.substitutions()
                self.found.extend(inner.found)
            at += len(line) + 1
        return at

    def substitutions(self):
        at = 0
        while at < len(self.text):
            if self.text[at] == "\\":
                at += 2
            elif self.text[at] in "$`":
                _, at = self.expansion(at)
            else:
                at += 1
