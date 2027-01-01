#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Print what check-ci-liveness.sh judges, as GitHub says it now, one name=value a line.

    read-ci-state.sh

last_success and last_commit are times, and last_success is empty where no run of
CI on main ever passed. newest_run is the newest run's state: `none`, its status
while it has not finished, its conclusion once it has, or timed_out where GitHub
says cancelled of a run its own time limit stopped.

Exit 0 printed all three, 2 could not measure and printed none.

OVATION_GH is the command that talks to GitHub, default `gh`.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import ask_github  # noqa: E402
from github_repo import REPO  # noqa: E402
from time_limit import stopped_at_its_limit  # noqa: E402


class CannotMeasure(Exception):
    pass


def newest(fields, *narrowed):
    rows = ask_github.answer(["run", "list", "--workflow", "ci.yml", "--branch", "main"] + list(narrowed)
                             + ["--limit", "1", "--repo", REPO, "--json", fields])
    if not isinstance(rows, list):
        raise CannotMeasure("the runs of CI on main could not be listed")
    return rows[0] if rows else None


def state_of(run):
    if run is None:
        return "none"
    if run["status"] != "completed":
        return run["status"]
    if run["conclusion"] != "cancelled":
        return run["conclusion"]
    jobs = ask_github.every("repos/%s/actions/runs/%d/jobs" % (REPO, run["databaseId"]))
    stopped = [job for job in jobs if job.get("conclusion") in ("cancelled", "timed_out")]
    return "timed_out" if any(stopped_at_its_limit(REPO, job["id"]) for job in stopped) else "cancelled"


def main():
    try:
        passed = newest("updatedAt", "--status", "success")
        commit = ask_github.answer(["api", "repos/%s/commits/main" % REPO])
        if not isinstance(commit, dict):
            raise CannotMeasure("the newest commit on main could not be read")
        state = state_of(newest("databaseId,status,conclusion"))
    except (CannotMeasure, ask_github.NotWhole) as why:
        print("CANNOT MEASURE: %s, so what CI last said is not known." % why, file=sys.stderr)
        return 2
    print("last_success=%s" % (passed["updatedAt"] if passed else ""))
    print("last_commit=%s" % commit["commit"]["committer"]["date"])
    print("newest_run=%s" % state)
    return 0


if __name__ == "__main__":
    sys.exit(main())
