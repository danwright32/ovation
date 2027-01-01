#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = "Refuse a shell suite that races the machine it runs on."
import glob
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from repo_root import ROOT as REPO_ROOT  # noqa: E402

LEFT_OUT = {"test-git-hooks.sh": "ovation#1202"}
HARNESS_SUITE = "test-test-harness.sh"

CLOCK = re.compile(r"\b(?:OVATION_CLOCK|CLOCK_OVERRIDE)=")
UNIT = r"(?:_(?:MS|MSECS?|MILLIS|MILLISECONDS|S|SECS?|SECONDS|MINS?|MINUTES))?"
SETTING = re.compile(r"""\bOVATION_\w*(?:TIMEOUT|DEADLINE|WAIT)%s=["']?(\$|[\d.]+)""" % UNIT)
SYSTEM_FOLDER = r"/(?:usr/(?:local/)?|opt/homebrew/)?bin/"
WAIT_OPTION = re.compile(r"--wait[ =](\$|[\d.]+)")
QUOTED = re.compile(r"'[^']*'")
WHOLE_DAYS = re.compile(r"\b86400\b")
WRITTEN_BREAK = re.compile(r"\\[nt]")


def found(pattern):
    expression = re.compile(pattern)
    return lambda name, command: expression.search(command) is not None


def runs(program, given):
    by_name = r"(?<![\w./$-])%s" % program
    by_path = r"""(?<![\w./$})-])(?<![\w})]["'])%s%s["']?""" % (SYSTEM_FOLDER, program)
    return found(r"(?:%s|%s)\s+%s" % (by_name, by_path, given))


def lasts(value):
    return value == "$" or float(value.strip(".") or 0) > 0


def deadline_with_no_clock(name, command):
    if CLOCK.search(command):
        return False
    given = SETTING.findall(command) + WAIT_OPTION.findall(QUOTED.sub("''", command))
    return any(lasts(value) for value in given)


def reads_the_time(name, command):
    return "date +%s" in command and not WHOLE_DAYS.search(command)


def changes_the_harness_wait(name, command):
    return name != HARNESS_SUITE and re.search(r"\b_HARNESS_WAIT_\w+=", command) is not None


RULES = [
    ("sleeps", runs("sleep", r"""["']?[$\d.]""")),
    ("sleeps, in a Python stand-in", found(r"\btime\.sleep\(")),
    ("sleeps, in a perl stand-in", found(r"\bselect\(undef")),
    ("gives up a read after a time", found(r"(?<![\w./$-])read\s+(?:-\w+\s+)*-\w*t\s*[$\d.\"']")),
    ("runs a command under a time limit", runs("g?timeout", r"""(?:-\S+\s+)*[$\d."']""")),
    ("measures how long something took", found(r"\$\{?SECONDS\b")),
    ("reads the time in seconds", reads_the_time),
    ("changes how long the harness waits", changes_the_harness_wait),
    ("hands a script a deadline and no clock", deadline_with_no_clock),
]


def commands(text):
    start, parts = None, []
    for number, line in enumerate(text.split("\n"), 1):
        if start is None:
            if line.lstrip().startswith("#"):
                continue
            start = number
        if line.endswith("\\") and not line.endswith("\\\\"):
            parts.append(line[:-1])
            continue
        parts.append(line)
        yield start, as_written_out(" ".join(parts))
        start, parts = None, []
    if parts:
        yield start, as_written_out(" ".join(parts))


def as_written_out(command):
    return WRITTEN_BREAK.sub("\n", command)


def main():
    os.chdir(REPO_ROOT)
    suites = sorted(glob.glob("scripts/test-*.sh"))
    if not suites:
        print("REFUSED: scripts holds no test-*.sh, so this guard is checking nothing.")
        return 1

    refused, left_out = [], {}
    for path in suites:
        name = os.path.basename(path)
        with open(path, encoding="utf-8", errors="replace") as handle:
            text = handle.read()
        for line, command in commands(text):
            for what, races in RULES:
                if races(name, command):
                    if name in LEFT_OUT:
                        left_out[name] = left_out.get(name, 0) + 1
                    else:
                        refused.append("%s:%d: %s" % (path, line, what))

    present = {os.path.basename(path) for path in suites}
    stale = [name for name in sorted(LEFT_OUT) if name in present and name not in left_out]
    if refused:
        print("REFUSED: a shell suite races real time, so a busy machine changes what it finds")
        print("         (ovation#1038).")
        for entry in refused:
            print("    %s" % entry)
        print("         Wait on the condition with harness_wait_for, give the script under test a")
        print("         clock with harness_clock on the same command as OVATION_CLOCK, or have a")
        print("         stand-in wait through scripts/lib/stand-in-wait.sh.")
    for name in stale:
        print("REFUSED: %s is left out of this check for %s and no longer races anything."
              % (name, LEFT_OUT[name]))
        print("         Take it out of LEFT_OUT in scripts/check-script-test-timing.sh.")
    if refused or stale:
        return 1

    print("OK: %d shell suites race no real time." % (len(suites) - len(left_out)))
    for name in sorted(left_out):
        print("    Left out: %s, %d command%s, until %s."
              % (name, left_out[name], "" if left_out[name] == 1 else "s", LEFT_OUT[name]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
