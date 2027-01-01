#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a second way of asking what a push sends or changes.

    check-push-questions.sh

Every such question is answered by a pushed_ function in scripts/lib/pushed-commits.sh,
so each step of the push gate judges the same commits and the same files. This reads
the push gate and the shell and Python under scripts/, less the test suites, and
refuses: the gate running git for anything but the folder it is in; the gate reading
the refs git handed it with anything but a pushed_ function; a script that is handed
those refs and asks no pushed_ function, or walks history itself; and a pushed_
function written anywhere but the library. It does not read what a variable holds
when a script runs.

Exit codes: 0 one way of asking, 1 a second way found, 2 nothing could be judged.
"""
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import shell_commands  # noqa: E402

ROOT = os.environ.get("OVATION_REPO_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GATE = os.path.join("scripts", "git-hooks", "pre-push")
LIBRARY = os.path.join("scripts", "lib", "pushed-commits.sh")
HANDED = "OVATION_PUSH_LINES"
GATE_MAY_ASK_GIT = ["rev-parse", "--show-toplevel"]
ASKS_NOTHING = {"[", "[[", "test", "export", "unset"}
OWN_WALKS = ("rev-list", "merge-base", "diff-tree")
GATE_LINES = re.compile(r"(?<![A-Za-z0-9_])PUSH_LINES(?![A-Za-z0-9_])")
HERE_STRING = re.compile(r"<<<\s*\"?\$\{?PUSH_LINES(?![A-Za-z0-9_])")
ASKED_THROUGH = re.compile(r"(?<![A-Za-z0-9_])(pushed_[a-z_]+)\b(?:[^|;&]|>&)*$")
REDIRECTED = re.compile(r"^(?:[0-9]+|/dev/null)$")
SELF = os.path.join("scripts", "check-push-questions.sh")
DEFINED = re.compile(r"^\s*(?:function\s+)?(_?pushed_[a-z_]+)\s*\(\)", re.M)
PYTHON_PROGRAM = re.compile(r"^(?:#!.*\bpython[0-9.]*\s*$|''''exec python[0-9.]* )")


def code_lines(text):
    return [(number, line) for number, line in enumerate(text.split("\n"), 1) if not line.lstrip().startswith("#")]


def judge_gate(text, functions):
    for command in shell_commands.commands(text):
        run = command.run
        if not run:
            continue
        program = os.path.basename(run[0])
        if program == "git" and [word for word in run[1:] if not REDIRECTED.match(word)] != GATE_MAY_ASK_GIT:
            yield command.line, ("the gate runs git %s itself, where a pushed_ function of lib/pushed-commits.sh answers"
                                 % " ".join(run[1:3]))
        elif (program not in ASKS_NOTHING and program not in functions
              and any(GATE_LINES.search(word) for word in run[1:])):
            yield command.line, "the gate hands the refs of the push to %s, where a pushed_ function answers" % program
    for number, line in code_lines(text):
        for found in HERE_STRING.finditer(line):
            asked = ASKED_THROUGH.search(line[:found.start()])
            if not asked or asked.group(1) not in functions:
                yield number, "the gate reads the refs of the push itself, where a pushed_ function answers"


def judge_script(text, functions, shell):
    lines = code_lines(text)
    if shell:
        for found in DEFINED.finditer(text):
            yield text.count("\n", 0, found.start()) + 1, (
                "%s is written here, and a pushed_ function lives only in lib/pushed-commits.sh" % found.group(1))
    handed = [number for number, line in lines if HANDED in line]
    if not handed:
        return
    public = [name for name in functions if not name.startswith("_")]
    if not any(re.search(r"(?<![A-Za-z0-9_])%s(?![A-Za-z0-9_])" % re.escape(name), line)
               for _, line in lines for name in public):
        yield handed[0], "it is handed the refs of a push and asks no pushed_ function what they add"
    for number, line in lines:
        for walk in OWN_WALKS:
            if re.search(r"(?<![A-Za-z0-9_-])%s(?![A-Za-z0-9_-])" % walk, line):
                yield number, "it is handed the refs of a push and walks history with %s itself" % walk


def scripts():
    for where, _, names in sorted(os.walk(os.path.join(ROOT, "scripts"))):
        for name in sorted(names):
            path = os.path.relpath(os.path.join(where, name), ROOT)
            if name.endswith((".sh", ".py")) and not name.startswith("test-") and path not in (GATE, LIBRARY, SELF):
                yield path


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        return handle.read()


def main():
    try:
        functions = set(DEFINED.findall(read(LIBRARY)))
        gate = read(GATE)
    except (OSError, UnicodeDecodeError) as why:
        print("CANNOT MEASURE: the push gate or lib/pushed-commits.sh could not be read, so nothing was judged: %s" % why)
        return 2
    if not functions:
        print("CANNOT MEASURE: %s defines no pushed_ function, so there is no one way of asking to hold anything to." % LIBRARY)
        return 2
    unread, count = [], 0
    try:
        faults = [(GATE, line, fault) for line, fault in judge_gate(gate, functions)]
    except shell_commands.Unreadable as why:
        faults = []
        unread.append((GATE, why))
    for path in scripts():
        try:
            text = read(path)
        except (OSError, UnicodeDecodeError) as why:
            unread.append((path, why))
            continue
        count += 1
        shell = not (path.endswith(".py") or PYTHON_PROGRAM.match(text.split("\n", 1)[0])
                     or any(PYTHON_PROGRAM.match(line) for line in text.split("\n")[:3]))
        faults += [(path, line, fault) for line, fault in judge_script(text, functions, shell)]
    for path, why in unread:
        print("CANNOT MEASURE: %s could not be read, so how it asks about a push is not known: %s" % (path, why))
    if faults:
        print("REFUSED: %d place(s) ask what a push sends or changes a second way, so two steps can judge two different pushes."
              % len(faults))
        for path, line, fault in sorted(set(faults)):
            print("    %s:%d: %s." % (path, line, fault))
        print("    Ask a pushed_ function of %s, or add the question there, with its case in test-pushed-commits.sh." % LIBRARY)
    if unread:
        return 2
    if faults:
        return 1
    print("OK: the push gate and %d script(s) read, and each asks what a push sends or changes through %s or not at all."
          % (count, LIBRARY))
    return 0


if __name__ == "__main__":
    sys.exit(main())
