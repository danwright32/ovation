"""Say which shell suites the changed files on standard input are likeliest to break.

suite_order.py <repository> <folder of suites>

Prints every suite once, as its group and its name, the likeliest group first.
"""
import fnmatch
import glob
import os
import re
import sys

GROUPS = ("changed", "reads", "rules", "through", "rest")
QUOTED = re.compile(r"(^[ \t]*(?:__doc__[ \t]*=[ \t]*)?)?[rRuU]?(\"\"\"|''').*?\2", re.S | re.M)
COMMENT = re.compile(r"^[ \t]*#.*$", re.M)
WORD = re.compile(r"[A-Za-z0-9_.+-]+")
IMPORT = re.compile(r"^[ \t]*(?:from|import)[ \t]+([A-Za-z0-9_]+)", re.M)
JOINED = re.compile(r"[\"'][ \t]*,[ \t]*[\"']")
PATTERN = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]*\*[A-Za-z0-9_.*/-]*")
WALK = re.compile(r"os\.walk|ls-files|rglob|\bfind |grep -r")


def without_docstrings(text):
    return QUOTED.sub(lambda quoted: quoted[0] if quoted[1] is None else "", text)


def is_suite(path):
    return os.path.basename(path).startswith("test-")


class Script:
    def __init__(self, root, path):
        with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
            text = COMMENT.sub("", without_docstrings(handle.read()))
        self.words = set(WORD.findall(text)) | {name + ".py" for name in IMPORT.findall(text)}
        self.text = JOINED.sub("/", text)
        self.patterns = set(PATTERN.findall(self.text))

    def names(self, path):
        return os.path.basename(path) in self.words

    def reads_every_file_like(self, path):
        if any(fnmatch.fnmatch(path, pattern) for pattern in self.patterns):
            return True
        ending = os.path.splitext(path)[1]
        return bool(ending and path.split("/")[0] in self.words and WALK.search(self.text)
                    and re.search(r"[\"'*]%s\b" % re.escape(ending), self.text))


def scripts_of(root):
    found = {}
    for folder, _, names in os.walk(os.path.join(root, "scripts")):
        for name in names:
            path = os.path.join(folder, name)
            with open(path, "rb") as handle:
                runs = name.endswith((".sh", ".py")) or handle.read(2) == b"#!"
            if runs:
                relative = os.path.relpath(path, root)
                found[relative] = Script(root, relative)
    return found


def whose_rule_it_is(suite, scripts):
    subject = os.path.basename(suite)[len("test-"):]
    own = [suite] + [path for path in scripts if scripts[suite].names(path)
                     and os.path.basename(path) in (subject, "check-" + subject)]
    return own + [path for script in own for path in scripts
                  if "/lib/" in path and scripts[script].names(path)]


def reached_from(changed, scripts):
    reached, fresh = set(), set(changed)
    while fresh:
        fresh = {path for path, script in scripts.items()
                 if path not in reached and not is_suite(path)
                 and any(script.names(one) for one in fresh)}
        reached |= fresh
    return reached


def group_of(suite, changed, reached, scripts):
    if suite in changed:
        return "changed"
    if any(scripts[suite].names(path) for path in changed):
        return "reads"
    if any(scripts[script].reads_every_file_like(path)
           for script in whose_rule_it_is(suite, scripts) for path in changed):
        return "rules"
    if any(scripts[suite].names(path) for path in reached):
        return "through"
    return "rest"


def main():
    root, folder = sys.argv[1:]
    suites = sorted(os.path.basename(path) for path in glob.glob(os.path.join(folder, "test-*.sh")))
    if not suites:
        print("%s holds no shell suite" % folder, file=sys.stderr)
        return 1
    changed = {line for line in sys.stdin.read().split("\n") if line}
    scripts = scripts_of(root)
    for name in suites:
        path = "scripts/" + name
        if path not in scripts:
            scripts[path] = Script(folder, name)
    reached = reached_from(changed, scripts)
    grouped = {name: group_of("scripts/" + name, changed, reached, scripts) for name in suites}
    for name in sorted(suites, key=lambda name: (GROUPS.index(grouped[name]), name)):
        print("%s\t%s" % (grouped[name], name))
    return 0


if __name__ == "__main__":
    sys.exit(main())
