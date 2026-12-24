#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Which hosted cases held a window above macOS's baseline on main, as one table.

    report-window-holds.sh [--days N] [--until YYYY-MM-DD]

ovation#1103. Each hosted run measures how many references a closed window has
once macOS alone holds it, and names every case whose window is still counted
above that. It fails nothing. This reads the logs of every CI run on main in the
window of days (7 by default, ending today, in US Eastern time) and prints one
row a case: in how many of the runs read it held a window, the most any of its
windows was over the baseline, the days, and in how many of the runs read a
window of its was not judged.

There is a baseline for each way macOS can leave a window, and a second for a
window that was key. Where the two differ, as on GitHub's machine, a window that
was key is not judged. How many could not be, and why, is printed with the table.

A run whose log could
not answer is counted apart with its reason, never as a run in which nothing was
held: its log had expired, it held no baseline (every run from before
ovation#1103), none of its baselines was steady, its hosted suite never reported
an end, a line was torn, or it had not finished. A run read with only some of
its baselines steady is counted as such.

Exit codes:

    0  at least one run was read, and the table is printed or nothing was held
    2  the runs could not all be listed, none could be read, or none judged most
       of its windows or named one: not an all clear
    3  used wrongly
    75 stopped to leave GitHub allowance for merges

Seams:

    OVATION_GH    the command that talks to GitHub, default `gh`
    OVATION_REPO  owner/name, default the workflow's own repository
"""
import argparse
import collections
import datetime
import json
import os
import re
import shlex
import subprocess
import sys
import zoneinfo

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from github_repo import REPO

EASTERN = zoneinfo.ZoneInfo("America/New_York")
PAGE = 100
MOST_LISTED = 1000

BASELINE = "Window hold baseline, window moved event "
ROUTES = ("sent before it closed", "sent after it closed", "taken off the queue unsent")
FOR_KEY = "For a window that was key: "
READING = re.compile(r"(%s): (\d+ \(\d+ controls agree\)|unsteady \([\d, ]+\)|not measured)" % "|".join(ROUTES))
ALIVE_MARK = "Held by macOS, not failed: the case "
HELD_MARK = "Window held above the baseline, not failed: the case "
HELD = re.compile(HELD_MARK + r"(.+) made a window still counted (\d+), "
                  r"where macOS alone counts (\d+) \(window moved event [a-z ]+\)\.")
NOT_JUDGED_MARK = "Window hold not judged: the case "
NOT_JUDGED = re.compile(NOT_JUDGED_MARK + r"(.+) made a window macOS may hold, and ([a-zA-Z, ]+)\.")
TORN = "it holds a window hold line that could not be parsed"
SUITE_END = re.compile(r"Test run with [1-9]\d* tests?\b")


class CannotMeasure(Exception):
    pass


class Unread(Exception):
    pass


class NeverStopped(Exception):
    pass


HELPER = None
if not os.environ.get("OVATION_GH"):
    sys.path.insert(0, os.path.expanduser("~/.claude/hooks/lib"))
    try:
        import gh_allowance as HELPER
    except ImportError:
        pass
STOPPED = HELPER.Stopped if HELPER else NeverStopped


def gh(path):
    try:
        if HELPER:
            return HELPER.run(["api", path], timeout=180, errors="replace")
        return subprocess.run(shlex.split(os.environ.get("OVATION_GH") or "gh") + ["api", path],
                              capture_output=True, text=True, errors="replace", timeout=180)
    except (subprocess.SubprocessError, OSError) as fault:
        return subprocess.CompletedProcess([], 1, "", type(fault).__name__)


def ask(path):
    done = gh(path)
    if done.returncode != 0:
        return None
    try:
        answer = json.loads(done.stdout)
    except ValueError:
        return None
    return answer if isinstance(answer, dict) else None


def runs_between(first, last):
    start = datetime.datetime.combine(first, datetime.time(0), EASTERN).isoformat()
    end = datetime.datetime.combine(last, datetime.time(23, 59, 59), EASTERN).isoformat()
    runs, page = [], 1
    while True:
        answer = ask("repos/%s/actions/workflows/ci.yml/runs?branch=main&created=%s..%s&per_page=%d&page=%d"
                     % (REPO, start, end, PAGE, page))
        if answer is None or not isinstance(answer.get("workflow_runs"), list) \
                or not isinstance(answer.get("total_count"), int):
            raise CannotMeasure("page %d of the runs on main could not be read" % page)
        total, rows = answer["total_count"], answer["workflow_runs"]
        if total > MOST_LISTED:
            raise CannotMeasure("GitHub lists at most %d runs and counted %d, so ask for fewer days"
                                % (MOST_LISTED, total))
        runs += rows
        if len(runs) >= total or not rows:
            break
        page += 1
    if len(runs) != total:
        raise CannotMeasure("GitHub counted %d run(s) and returned %d" % (total, len(runs)))
    return runs


def hosted_log(run_id):
    answer = ask("repos/%s/actions/runs/%d/jobs?per_page=%d" % (REPO, run_id, PAGE))
    if answer is None or not isinstance(answer.get("jobs"), list):
        raise Unread("its jobs could not be read")
    jobs = sorted(answer["jobs"], key=lambda job: not any("macos" in label for label in job.get("labels") or []))
    why = "its log holds no window hold baseline"
    for job in jobs:
        done = gh("repos/%s/actions/jobs/%d/logs" % (REPO, job["id"]))
        if done.returncode != 0:
            why = "its log had expired" if "HTTP 410" in done.stderr else "its log could not be read"
            continue
        if BASELINE in done.stdout:
            return done.stdout
    raise Unread(why)


def read(run):
    if run.get("status") != "completed":
        raise Unread("it had not finished")
    lines = hosted_log(int(run["id"])).splitlines()
    at = [n for n, line in enumerate(lines) if BASELINE in line]
    if not any(SUITE_END.search(line) for line in lines[at[-1]:]):
        raise Unread("its hosted suite never reported an end")
    halves = [lines[n].split(FOR_KEY) for n in at]
    if any([route for route, _ in READING.findall(half)] != list(ROUTES) for both in halves for half in both) \
            or any(len(both) != 2 for both in halves):
        raise Unread(TORN)
    readings = [READING.findall(plain) for plain, _ in halves]
    steady = [reading.endswith("controls agree)") for found in readings for _, reading in found]
    if not any(steady):
        raise Unread("none of its baselines was steady")
    held = {}
    for found in parsed(lines, HELD_MARK, HELD):
        held[named(found)] = max(held.get(named(found), 0), int(found.group(2)) - int(found.group(3)))
    missed = [(named(found), found.group(2)) for found in parsed(lines, NOT_JUDGED_MARK, NOT_JUDGED)]
    alive = max(sum(ALIVE_MARK in line for line in lines), len(missed))
    return held, missed, alive, all(steady)


def parsed(lines, mark, pattern):
    for line in lines:
        if mark in line:
            found = pattern.search(line)
            if not found:
                raise Unread(TORN)
            yield found


def named(found):
    return re.sub(r'^"(.*)"$', r"\1", found.group(1))


def day_of(run):
    at = datetime.datetime.fromisoformat(run["created_at"].replace("Z", "+00:00"))
    return at.astimezone(EASTERN).date()


class Options(argparse.ArgumentParser):
    def error(self, said):
        print("USED WRONGLY: %s" % said)
        sys.exit(3)


def options(argv):
    parser = Options(prog="report-window-holds.sh", description=__doc__,
                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--days", type=int, default=7)
    parser.add_argument("--until", type=datetime.date.fromisoformat,
                        default=datetime.datetime.now(EASTERN).date())
    asked = parser.parse_args(argv)
    if asked.days < 1:
        parser.error("--days must be at least 1")
    return asked


def main(argv):
    asked = options(argv)
    first = asked.until - datetime.timedelta(days=asked.days - 1)
    print("Hosted cases that held a window above macOS's baseline, %s to %s, by the day a run started (ET)."
          % (first, asked.until))
    try:
        runs = runs_between(first, asked.until)
    except CannotMeasure as fault:
        print("CANNOT MEASURE: %s, so nothing about these days is known. That is not an all clear." % fault)
        return 2

    unread = collections.Counter()
    cases = collections.defaultdict(lambda: {"runs": 0, "over": 0, "days": set(), "not judged": 0})
    counted, partly, mostly, windows = 0, 0, 0, 0
    why_not = collections.Counter()
    for run in runs:
        try:
            held, missed, alive, whole = read(run)
        except Unread as why:
            unread[str(why)] += 1
            continue
        counted += 1
        partly += not whole
        mostly += 2 * len(missed) > alive
        windows += alive
        why_not.update(why for _, why in missed)
        for case, over in held.items():
            cases[case]["runs"] += 1
            cases[case]["over"] = max(cases[case]["over"], over)
            cases[case]["days"].add(day_of(run))
        for case in {case for case, _ in missed}:
            cases[case]["not judged"] += 1

    print("%d run(s) of CI on main: %d read, %d not read%s"
          % (len(runs), counted, sum(unread.values()), ", because:" if unread else "."))
    for why, times in sorted(unread.items(), key=lambda item: (-item[1], item[0])):
        print("  %d  %s" % (times, why))
    if counted == 0:
        print("CANNOT MEASURE: none of the %d run(s) could be read, so whether a case held a window is not "
              "known. That is not an all clear." % len(runs))
        return 2
    if partly:
        print("%d of the runs read had a baseline that was unsteady or not measured for some windows." % partly)
    if why_not:
        print("%d of the %d window(s) macOS held could not be judged, so whether a case held them too is not known, "
              "because:" % (sum(why_not.values()), windows))
        for why, times in sorted(why_not.items(), key=lambda item: (-item[1], item[0])):
            print("  %d  %s" % (times, why))
    if mostly:
        print("%d of the runs read could not judge most of the windows macOS held." % mostly)
    blind = mostly == counted and not any(row["runs"] for row in cases.values())
    if blind:
        print("CANNOT MEASURE: every run read left most of its windows not judged, and none was named. That is "
              "not an all clear.")
    print()
    if not cases:
        print("No case held a window above the baseline in the %d run(s) read." % counted)
        return 0
    rows = [("RUNS", "OVER", "DAYS", "NOT JUDGED", "CASE")]
    for case, row in sorted(cases.items(), key=lambda item: (-item[1]["runs"], -item[1]["over"], item[0])):
        rows.append(("%d of %d" % (row["runs"], counted), "+%d" % row["over"] if row["runs"] else "none seen",
                     ", ".join("%s %d" % (day.strftime("%b"), day.day) for day in sorted(row["days"])) or "none",
                     str(row["not judged"]), case))
    wide = [max(len(row[n]) for row in rows) for n in range(4)]
    for row in rows:
        print("  ".join([row[n].ljust(wide[n]) for n in range(4)] + [row[4]]))
    return 2 if blind else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except STOPPED:
        HELPER.stop_exit("the window hold report")
