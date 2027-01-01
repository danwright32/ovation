"""The one way a script asks GitHub anything: every question has a time limit, and a list is read whole or refused.

    ask_github.py gh|git|curl <argument>...
    ask_github.py until <seconds>
    ask_github.py every <path> [--in LIST] [--id FIELD] [--count FIELD] <field>[:base64]...

The first runs the program and exits as it did, or with 124 when GitHub did not
answer in time and 127 when the program is not there. `every` prints the named
fields of every row of a REST list, one row a line, or exits 65 and prints no row
when the list could not be read whole. `until` prints the moment a run that may
ask for that long must stop asking, which OVATION_GITHUB_UNTIL hands to every
later question. 64 is used wrongly.
"""
import base64
import json
import os
import shlex
import signal
import subprocess
import sys
import time

import bounded_run
import clock

ONE_QUESTION_SECONDS = 60
ONE_RUN_SECONDS = 150
NO_ANSWER, NOT_THERE, NOT_WHOLE, USED_WRONGLY = 124, 127, 65, 64
PER_PAGE = 100
READINGS = 4
PROGRAMS = ("gh", "git", "curl")


class NotWhole(Exception):
    pass


class NeverStopped(Exception):
    pass


ALLOWANCE = None
Stopped = NeverStopped


def _wall():
    return clock.now() if os.environ.get("OVATION_CLOCK") else time.time()


def take_at_most(seconds):
    os.environ.setdefault("OVATION_GITHUB_UNTIL", str(_wall() + seconds))


def leave_allowance_for_merges():
    global ALLOWANCE, Stopped
    if os.environ.get("OVATION_GH"):
        return
    sys.path.insert(0, os.path.expanduser("~/.claude/hooks/lib"))
    try:
        import gh_allowance
    except ImportError:
        return
    ALLOWANCE, Stopped = gh_allowance, gh_allowance.Stopped


def _command(program):
    named = os.environ.get("OVATION_GH") if program == "gh" else None
    if not named:
        return [program]
    return [named] if os.path.exists(named) else shlex.split(named)


def _shown(program, arguments):
    words = list(arguments)
    while program == "git" and words[:1] in (["-c"], ["-C"]):
        words = words[2:]
    return " ".join([program] + [word for word in words[:1] if not word.startswith("-")])


def _unanswered(said):
    print("GITHUB DID NOT ANSWER: %s, so nothing is known from it." % said, file=sys.stderr, flush=True)
    return subprocess.CompletedProcess([], NO_ANSWER, "", "")


def ask(arguments, program="gh", seconds=ONE_QUESTION_SECONDS, keep_stdout=True, keep_stderr=False):
    take_at_most(ONE_RUN_SECONDS)
    asked = _shown(program, arguments)
    left = float(os.environ["OVATION_GITHUB_UNTIL"]) - _wall()
    if left <= 0:
        return _unanswered("%s was not asked, because the time this run may spend asking GitHub is used up" % asked)
    limit = min(seconds, left)
    try:
        if ALLOWANCE and program == "gh":
            return ALLOWANCE.run(arguments, timeout=limit, errors="replace", stdin=subprocess.DEVNULL)
        return bounded_run.run(_command(program) + list(arguments), limit, text=True, errors="replace",
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if keep_stdout else None,
                               stderr=subprocess.PIPE if keep_stderr else None)
    except (bounded_run.Overran, subprocess.TimeoutExpired):
        return _unanswered("%s was stopped after %.0f seconds" % (asked, limit))
    except (OSError, subprocess.SubprocessError) as fault:
        print("%s could not be run: %s" % (asked, type(fault).__name__), file=sys.stderr, flush=True)
        return subprocess.CompletedProcess([], NOT_THERE, "", "")


def answer(arguments, **how):
    done = ask(arguments, **how)
    if done.returncode != 0:
        return None
    try:
        return json.loads(done.stdout)
    except ValueError:
        return None


def every(path, inside=None, key="id", count="total_count", most=None, seconds=ONE_QUESTION_SECONDS):
    before, why = None, ""
    for _ in range(READINGS):
        ids, rows, totals = _read_through(path, inside, key, count, most, seconds)
        if totals == {None}:
            if len(rows) < PER_PAGE or ids == before:
                return rows
            before, why = ids, "%s changed each time it was read" % path
            continue
        total = totals.copy().pop() if len(totals) == 1 else max(totals)
        if len(totals) == 1 and len(set(ids)) == len(ids) == total:
            return rows
        why = ("GitHub counted %d row(s) and returned %d different ones, in each of %d readings of %s"
               % (total, len(set(ids)), READINGS, path))
    raise NotWhole(why)


def _read_through(path, inside, key, count, most, seconds):
    ids, rows, totals, page = [], [], set(), 1
    while True:
        listed, total = _page(path, page, inside, count, seconds)
        if most is not None and total is not None and total > most:
            raise NotWhole("GitHub lists at most %d of %s and counted %d" % (most, path, total))
        new = []
        for row in listed:
            if not isinstance(row, dict) or row.get(key) is None:
                raise NotWhole("a row of %s has no %s" % (path, key))
            new.append(row[key])
        fresh = set(new) - set(ids)
        ids, rows = ids + new, rows + listed
        totals.add(total)
        ended = len(listed) < PER_PAGE if total is None else len(rows) >= total
        if ended or not fresh:
            return ids, rows, totals
        page += 1


def _page(path, page, inside, count, seconds):
    said = answer(["api", "%s%sper_page=%d&page=%d" % (path, "&" if "?" in path else "?", PER_PAGE, page)],
                  seconds=seconds)
    if isinstance(said, list):
        return said, None
    if isinstance(said, dict) and isinstance(said.get(count), int):
        lists = [value for name, value in said.items() if isinstance(value, list) and inside in (None, name)]
        if len(lists) == 1:
            return lists[0], said[count]
    raise NotWhole("page %d of %s could not be read" % (page, path))


def _field(row, asked):
    name, _, how = asked.partition(":")
    value = row
    for part in name.split("."):
        value = value.get(part) if isinstance(value, dict) else None
    text = "" if value is None else str(value)
    return base64.b64encode(text.encode()).decode() if how == "base64" else text


def _every_from_the_shell(arguments):
    named = {"--in": None, "--id": "id", "--count": "total_count"}
    path, rest = arguments[0], arguments[1:]
    while rest[:1] and rest[0] in named and len(rest) > 1:
        named[rest[0]] = rest[1]
        rest = rest[2:]
    if not rest:
        return USED_WRONGLY
    try:
        rows = every(path, inside=named["--in"], key=named["--id"], count=named["--count"])
    except NotWhole as why:
        print("NOT READ WHOLE: %s" % why, file=sys.stderr)
        return NOT_WHOLE
    for row in rows:
        print("\t".join(_field(row, asked) for asked in rest))
    return 0


def main(argv):
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    if len(argv) > 1 and argv[0] in PROGRAMS:
        return ask(argv[1:], program=argv[0], keep_stdout=False).returncode
    if len(argv) == 2 and argv[0] == "until" and argv[1].isdigit():
        print(_wall() + int(argv[1]))
        return 0
    if len(argv) > 2 and argv[0] == "every":
        return _every_from_the_shell(argv[1:])
    print(__doc__, file=sys.stderr)
    return USED_WRONGLY


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
