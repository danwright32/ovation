#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Count the jobs that went red and then green on a re-run of the same commit.

    check-flaky-jobs.sh

ovation#493. Nothing in this repository recorded that a job failed and then
passed when the same commit was run again. ovation#433 and ovation#279 were both
found by a person who happened to be watching, and anything nobody was watching
for is still unrecorded. A flake is a speed cost priced at a full re-run and the
re-run hides the price (L293); without a count, a suite with one flaky case and a
suite with ten look the same, and a red that is unrelated to the change is one
people learn to re-run rather than read (L538).

WHAT IS COUNTED: over the last 30 days, every job that concluded `failure` on one
attempt of a workflow run, or was stopped by its own time limit there, and
`success` on a later attempt of the SAME run. A
re-run is the same run on the same commit with nothing new arriving, which is
what "red then green with no push between" means.

WHY ATTEMPTS OF ONE RUN AND NOT EVERY RUN ON ONE COMMIT. A second run on a commit
exists only because a second EVENT arrived: a schedule, a finished workflow, an
edited pull request. That event is an input besides the commit, so a job going
green on it may be the world changing rather than the job being flaky: the pull
request description check goes green when the description is fixed, and the
design record check when an issue is reopened. Counting those would accuse
monitors of flaking for doing their job (L144). Measured on 2026-09-29: of 1000
runs in the month the only failure then success across separate runs on one
commit was exactly that description check, while the re-runs held the real one.

ONE FLAKE IS COUNTED ONCE. The check that closes the Linux shell suites fails and
passes with its parts, so it is not counted on a run where a part flaked
(ovation#649). scripts/lib/shell_suite_parts.py holds those names, and
scripts/check-shell-suite-parts.sh refuses a workflow that no longer uses them.

NO OTHER NAME IS WRITTEN HERE, so a rename breaks nothing else. A workflow is
keyed on its id, and a job's name is compared only
with the same job in another attempt of the same run, which reads one workflow
file at one commit, so the name cannot differ between them. The name shown is
the newest run's, and a job renamed inside the window shows as two lines, which
is visible rather than silent.

IT ASKS ONE DAY AT A TIME, because GitHub's run listing stops at 1000 results and
a month of this repository's runs reached it on the day this was written. A day
that reaches the limit is refused rather than read as complete (L211).

ITS VERDICT CARRIES NO DATE AND NO WINDOW TOTAL, so what a finding prints on
stdout changes only when the flaky jobs or their counts do, and the
finding reporter (ovation#339) can say it once per verdict rather than once per
run.

IT RUNS IN .github/workflows/flaky-jobs.yml, which reports through the finding
reporter: one finding issue while any flake stands in the
window, commented on only when the count changes, closed when the window holds
none. A count on a page nobody reads would be L357.

Outcomes:

    FLAKY   a job went red then green on a re-run, with its count and its runs
    CLEAR   nothing did

Exit codes:

    0  no job went red then green on a re-run in the window
    1  at least one did
    2  a day or an attempt could not be read, or the window held no run at all:
       not a pass
    3  used wrongly

Seams:

    OVATION_GH               the command that talks to GitHub, default `gh`
    OVATION_REPO             owner/name, default the workflow's own repository
    OVATION_FLAKY_TODAY      the last day of the window, YYYY-MM-DD, default today
                             in UTC
    OVATION_FLAKY_DAY_LIMIT  the most runs one day's listing is asked for
"""
import datetime
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import ask_github
from github_repo import REPO
from shell_suite_parts import CLOSING_NAME, PART_NAME
from time_limit import stopped_at_its_limit

WINDOW_DAYS = 30
DAY_LIMIT = int(os.environ.get("OVATION_FLAKY_DAY_LIMIT") or 1000)


class CannotMeasure(Exception):
    pass


def runs_on(day):
    try:
        rows = ask_github.every("repos/%s/actions/runs?created=%s" % (REPO, day), most=DAY_LIMIT)
    except ask_github.NotWhole as why:
        raise CannotMeasure("the runs created on %s could not be listed: %s" % (day, why))
    if len(rows) >= DAY_LIMIT:
        raise CannotMeasure("the runs created on %s reached the limit of %d and may have "
                            "been cut short" % (day, DAY_LIMIT))
    return rows


def jobs_of(run_id, attempt):
    try:
        jobs = ask_github.every("repos/%s/actions/runs/%d/attempts/%d/jobs" % (REPO, run_id, attempt))
    except ask_github.NotWhole as why:
        raise CannotMeasure("the jobs of run %d attempt %d could not be read: %s" % (run_id, attempt, why))
    return {job.get("name"): job for job in jobs}


def outcome(job):
    if job is None:
        return None
    if job.get("conclusion") != "cancelled":
        return job.get("conclusion")
    try:
        return "failure" if stopped_at_its_limit(REPO, job["id"]) else "cancelled"
    except ask_github.NotWhole as why:
        raise CannotMeasure("what stopped job %d could not be read: %s" % (job["id"], why))


def went_red_then_green(attempts):
    passed = [n for n, job in enumerate(attempts) if job and job.get("conclusion") == "success"]
    return bool(passed) and any(outcome(job) in ("failure", "timed_out") for job in attempts[:passed[-1]])


def counted(names):
    names = set(names)
    if any(name.startswith(PART_NAME) for name in names):
        names.discard(CLOSING_NAME)
    return sorted(names)


def main(argv):
    if argv:
        print(__doc__.strip().split("\n")[2])
        return 3
    today = os.environ.get("OVATION_FLAKY_TODAY") or datetime.datetime.now(
        datetime.timezone.utc).strftime("%Y-%m-%d")
    try:
        last = datetime.date.fromisoformat(today)
    except ValueError:
        print("USED WRONGLY: %r is not a day written YYYY-MM-DD." % today)
        return 3
    ask_github.take_at_most(300)
    days = [(last - datetime.timedelta(days=n)).isoformat() for n in range(WINDOW_DAYS)]

    try:
        runs = []
        for day in sorted(days):
            runs.extend((day, row) for row in runs_on(day))
        if not runs:
            print("CANNOT MEASURE: no run at all in the last %d days. This repository "
                  "runs something every day, so an empty month is a lookup that went "
                  "wrong, and it must not read like a month with no flake." % WINDOW_DAYS)
            return 2
        rerun = [(day, row) for day, row in runs if int(row.get("run_attempt") or 1) > 1]
        flaky = {}
        names = {}
        for day, row in rerun:
            run_id, attempts = int(row["id"]), int(row["run_attempt"])
            seen = [jobs_of(run_id, n) for n in range(1, attempts + 1)]
            workflow = row.get("workflow_id")
            names_seen = {name for attempt in seen for name in attempt}
            for name in counted(name for name in names_seen
                                if went_red_then_green([attempt.get(name) for attempt in seen])):
                flaky.setdefault((workflow, name), []).append(
                    (run_id, (row.get("head_sha") or "")[:8]))
            names[workflow] = row.get("name") or "workflow %s" % workflow
    except CannotMeasure as fault:
        print("CANNOT MEASURE: %s, so nothing about the window is known. That is not "
              "a pass." % fault)
        return 2

    if not flaky:
        print("CLEAR: %d run(s) over the last %d days, %d re-run, and no job went red "
              "then green on a re-run of the same commit."
              % (len(runs), WINDOW_DAYS, len(rerun)))
        return 0
    total = 0
    for (workflow, name), where in sorted(flaky.items(),
                                          key=lambda kv: (-len(kv[1]), names[kv[0][0]], kv[0][1])):
        total += len(where)
        print("  FLAKY  %s: %s, %d time(s): %s" % (
            names[workflow], name, len(where),
            ", ".join("run %d on %s" % pair for pair in where)))
    print("FOUND: %d job(s) went red then green on a re-run of the same commit, %d "
          "time(s) in all, over the last %d days." % (len(flaky), total, WINDOW_DAYS))
    # THE TOTALS GO TO STDERR, which reaches the log and not the verdict. The
    # window slides every day, so how many runs it holds moves while the flaky
    # set stays put, and stdout is what the workflow hands report-finding.sh as
    # its verdict: a total there commented on the finding every day (ovation#512).
    print("Read %d run(s) over the last %d days, %d re-run."
          % (len(runs), WINDOW_DAYS, len(rerun)), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
