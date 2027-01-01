#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a script or workflow step that asks GitHub anything except through lib/ask_github.py.

    check-github-asks.sh

Only that way is every question given a time limit and every list read whole. It
reads the shell and Python under scripts/ and the run steps under .github/, and
refuses gh, curl, wget, git that reaches a remote, the OVATION_GH stand-in read
directly, a list asked for as one thing or page by page, and a gh list that names
no limit. It does not read the test suites, Swift, or what a variable holds when
the script runs.

Exit 0 every question goes the shared way, 1 at least one does not, 4 a file here
could not be read, none was found, or this check stopped on an error it did not
expect, so the push gate refuses.

OVATION_REPO_ROOT is the tree to read, default this one.
"""
import ast
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import shell_commands  # noqa: E402
from repo_root import ROOT  # noqa: E402

SHARED = {"scripts/lib/ask_github.py", "scripts/lib/ask-github.sh", "scripts/check-github-asks.sh"}

NETWORK_GIT = {"ls-remote", "fetch", "clone", "pull", "push"}
GH_COMMANDS = {"api", "auth", "cache", "gist", "issue", "label", "org", "pr", "project", "release", "repo",
               "ruleset", "run", "search", "secret", "variable", "workflow"}
GH_LISTS = {"issue", "label", "pr", "release", "repo", "run", "workflow", "cache", "secret", "variable"}
REST_LISTS = {"annotations", "artifacts", "assignees", "branches", "caches", "check-runs", "collaborators",
              "comments", "commits", "deployments", "events", "files", "issues", "jobs", "labels", "milestones",
              "pulls", "releases", "reviews", "runs", "tags", "workflows"}
PRINTS = {"echo", "printf"}
WRAPPERS = {"command", "env", "exec", "nice", "nohup", "time", "timeout", "xargs"}
STAND_IN = re.compile(r"\$\{?OVATION_GH\b")
HELD = re.compile(r"=(?:\S*/)?(?:gh|curl|wget)$|:-(?:\S*/)?(?:gh|curl|wget)\}")
PAGED = re.compile(r"(?:^|[?&])(?:per_)?page=")
ONE_LINE = re.compile(r"(?:gh (?:%s)|curl|wget|git (?:%s)) " % ("|".join(sorted(GH_COMMANDS)), "|".join(sorted(NETWORK_GIT))))

STRAIGHT = "%s is asked straight, with no time limit. Use ask_github, or ask_github_by git or curl (lib/ask-github.sh)"
AS_ONE = "a list is asked for as if it were one page. Use every_from_github, or ask_github.every"
BY_PAGE = "a list is read page by page here. Use every_from_github, or ask_github.every"
NO_LIMIT = "a gh list that names no limit stops at 30. Name one to ask_github, and refuse an answer that reaches it"
OWN_STAND_IN = "OVATION_GH is read here. Only ask_github reads it, so a script cannot run what it names"
RUNNER = "GitHub's own script runner asks with no time limit. Run a script that uses ask_github"


class CannotMeasure(Exception):
    pass


def names_a_list(path):
    path = path.split("?")[0].rstrip("/")
    return path.lstrip("/").startswith("repos/") and path.rsplit("/", 1)[-1] in REST_LISTS


def program(word):
    return word.rsplit("/", 1)[-1]


def asked_straight(run):
    first = program(run[0])
    if first.startswith("ask_github") or first in PRINTS:
        return None
    if first == "command" and run[1:2] in (["-v"], ["-V"]):
        return None
    if first in ("curl", "wget"):
        return first
    if "git" in first.split("_") and any(word in NETWORK_GIT for word in run[1:]):
        return "git"
    for at, word in enumerate(run):
        if at and first in WRAPPERS and program(word) == "git" and NETWORK_GIT & set(run[at + 1:]):
            return "git"
        if program(word) == "gh" and GH_COMMANDS & set(run[at + 1:at + 2]):
            return "gh"
        if at and program(word) in ("curl", "wget") and first in WRAPPERS:
            return program(word)
    return None


def judge_command(command):
    words, run = command.words, command.run
    if any(HELD.search(word) for word in command.assigned):
        yield STRAIGHT % "a program that asks GitHub, kept in a variable,"
    if any(STAND_IN.search(word) for word in words):
        yield OWN_STAND_IN
    if not run or program(run[0]) in PRINTS:
        return
    straight = asked_straight(run)
    if straight:
        yield STRAIGHT % straight
        return
    if run[0] == "every_from_github" or not run[0].startswith("ask_github"):
        return
    if "--paginate" in run or any(PAGED.search(word) for word in run):
        yield BY_PAGE
    elif any(names_a_list(word) for word in run):
        yield AS_ONE
    elif len(run) > 2 and run[1] in GH_LISTS and run[2] == "list" and not {"--limit", "-L"} & set(run):
        yield NO_LIMIT


def judge_shell(text, first_line=1):
    try:
        found = shell_commands.commands(text, first_line)
    except shell_commands.Unreadable as why:
        raise CannotMeasure(str(why))
    for command in found:
        for fault in judge_command(command):
            yield command.line, fault
        run = [program(word) for word in command.run]
        if run[:1] in (["bash"], ["sh"], ["zsh"]) and "-c" in run[:-1]:
            yield from judge_shell(command.run[run.index("-c") + 1], command.line)
        if run[:1] in (["eval"], ["trap"]) and len(run) > 1:
            yield from judge_shell(command.run[1], command.line)
        if run[:1] in (["python3"], ["python"]):
            for line, body in command.texts:
                yield from judge_python(body, line)
            if "-c" in run[:-1]:
                yield from judge_python(command.run[run.index("-c") + 1], command.line)
        if run[:1] in (["bash"], ["sh"], ["zsh"]) and len(run) == 1:
            for line, body in command.texts:
                yield from judge_shell(body, line)


def text_of(node):
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    if isinstance(node, ast.JoinedStr):
        return "".join(text_of(part) or "?" if isinstance(part, ast.Constant) else "{}" for part in node.values)
    return None


def name_of(call):
    return getattr(call.func, "attr", None) or getattr(call.func, "id", None) or ""


def judge_python(text, first_line=1):
    try:
        tree = ast.parse(text)
    except (SyntaxError, ValueError) as why:
        raise CannotMeasure("it is not Python this can parse (%s)" % why)
    above = {child: node for node in ast.walk(tree) for child in ast.iter_child_nodes(node)}
    github = any("github" in (text_of(node) or "").lower() for node in ast.walk(tree))
    for node in ast.walk(tree):
        fault = judge_node(node, above, github)
        if fault:
            yield first_line - 1 + node.lineno, fault


def inside(node, above):
    while node in above:
        node = above[node]
        yield node


def judge_node(node, above, github):
    if isinstance(node, (ast.List, ast.Tuple)) and node.elts:
        said = [text_of(part) for part in node.elts]
        first = program(said[0] or "")
        if first in ("gh", "curl", "wget") and not isinstance(above.get(node), ast.Compare) and len(said) > 1 \
                and (first != "gh" or said[1] is None or said[1] in GH_COMMANDS):
            return STRAIGHT % first
        if first == "git" and NETWORK_GIT & set(said):
            return STRAIGHT % first
        if said[0] in GH_LISTS and said[1:2] == ["list"]:
            statement = next(up for up in inside(node, above) if isinstance(up, ast.stmt))
            if not any(text_of(part) in ("--limit", "-L") for part in ast.walk(statement)):
                return NO_LIMIT
    if isinstance(node, ast.List) and len(node.elts) == 1 and text_of(node.elts[0]) in ("gh", "curl", "wget"):
        return STRAIGHT % text_of(node.elts[0])
    if isinstance(node, ast.Call):
        if "git" in name_of(node).split("_") and any(text_of(part) in NETWORK_GIT for part in node.args):
            return STRAIGHT % "git"
        if name_of(node) == "urlopen" and github:
            return STRAIGHT % "a GitHub address"
    said = text_of(node)
    if said is None or isinstance(above.get(node), (ast.Expr, ast.JoinedStr)):
        return None
    calls = [name_of(up) for up in inside(node, above) if isinstance(up, ast.Call)]
    if "print" in calls:
        return None
    if said == "OVATION_GH":
        return OWN_STAND_IN
    if ONE_LINE.match(said):
        return STRAIGHT % said.split()[0]
    if said == "--paginate" or PAGED.search(said):
        return BY_PAGE
    if names_a_list(said) and "every" not in calls:
        return AS_ONE
    return None


KINDS = {".sh", ".py", ".yml", ".yaml"}
PYTHON_PROGRAM = re.compile(r"(?:#!.*|''''exec )python")
RUN = re.compile(r"^(\s*)(- +)?run:\s*(.*)$")


def judge_workflow(text):
    lines = text.split("\n")
    at = 0
    while at < len(lines):
        line = lines[at]
        at += 1
        if re.match(r"\s*(- +)?uses:\s*['\"]?actions/github-script\b", line):
            yield at, RUNNER
        step = RUN.match(line)
        if not step:
            continue
        depth = len(step.group(1)) + len(step.group(2) or "")
        said, starts = step.group(3), at
        if re.match(r"[|>][-+0-9]*\s*(#.*)?$", said):
            body = []
            while at < len(lines) and (not lines[at].strip() or len(lines[at]) - len(lines[at].lstrip()) > depth):
                body.append(lines[at])
                at += 1
            cut = min((len(row) - len(row.lstrip()) for row in body if row.strip()), default=0)
            said, starts = "\n".join(row[cut:] for row in body), starts + 1
        elif said[:1] in "'\"" and said[-1:] == said[:1]:
            said = said[1:-1]
        yield from judge_shell(said, starts)


def scripts():
    for folder, skipped in (("scripts", "test-"), (".github", None)):
        for where, _, names in sorted(os.walk(os.path.join(ROOT, folder))):
            for name in sorted(names):
                path = os.path.relpath(os.path.join(where, name), ROOT)
                if path in SHARED or skipped and name.startswith(skipped):
                    continue
                kind = os.path.splitext(name)[1]
                if kind in KINDS or not kind and may_be_a_program(path):
                    yield path


def may_be_a_program(path):
    try:
        with open(os.path.join(ROOT, path), "rb") as handle:
            return handle.read(2) == b"#!"
    except OSError:
        return True


def judged_by(path, text):
    if path.startswith(".github"):
        return judge_workflow if path.endswith((".yml", ".yaml")) else None
    first = text.split("\n", 1)[0]
    if path.endswith(".py") or PYTHON_PROGRAM.match(first):
        return judge_python
    return judge_shell if path.endswith(".sh") or first.startswith("#!") and "sh" in first else None


def main():
    read, faults, unread = 0, [], []
    for path in scripts():
        try:
            with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
                text = handle.read()
            judge = judged_by(path, text)
            if judge:
                read += 1
                faults += [(path, line, fault) for line, fault in judge(text)]
        except (OSError, UnicodeDecodeError, CannotMeasure) as why:
            unread.append((path, why))
    for path, why in unread:
        print("CANNOT MEASURE: %s could not be read, so how it asks GitHub is not known: %s" % (path, why))
    if faults:
        print("REFUSED: %d place(s) ask GitHub without the shared part, so they can wait for ever or miss an entry."
              % len(faults))
        for path, line, fault in faults:
            print("    %s:%d: %s." % (path, line, fault))
        return 1
    if not read and not unread:
        print("CANNOT MEASURE: no script or workflow was found under %s." % ROOT)
    if unread or not read:
        return 4
    print("OK: %d script(s) and workflow(s) read, and each asks GitHub through the shared part or not at all." % read)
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
