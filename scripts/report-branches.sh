#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Every branch beside what became of its pull request, and which are safe to clear. Deletes nothing.

    report-branches.sh

A merged branch is safe to clear only where every copy of it, here and on origin,
stands at the commit that merged, and origin could be asked. Exit 0 is a report, 2 could not measure.

OVATION_GH is the command that talks to GitHub, default `gh`.
"""
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import ask_github  # noqa: E402

MOST_PULL_REQUESTS = 5000
NOT_BRANCHES = ("HEAD", "main")


class CannotMeasure(Exception):
    pass


def git(*arguments):
    return subprocess.run(["git"] + list(arguments), capture_output=True, text=True)


def tips(listing, prefix):
    out = {}
    for line in listing.splitlines():
        commit, _, ref = line.partition("\t")
        name = ref[len(prefix):]
        if ref.startswith(prefix) and name not in NOT_BRANCHES:
            out[name] = commit
    return out


def remembered(prefix):
    done = git("for-each-ref", "--format=%(objectname)%09%(refname)", prefix)
    if done.returncode != 0:
        raise CannotMeasure("git could not list the branches here: " + done.stderr.strip())
    return tips(done.stdout, prefix)


def on_origin():
    done = ask_github.ask(["ls-remote", "--heads", "origin"], program="git")
    if done.returncode == 0:
        return tips(done.stdout, "refs/heads/"), True
    return remembered("refs/remotes/origin/"), False


def pull_requests():
    rows = ask_github.answer(["pr", "list", "--state", "all", "--limit", str(MOST_PULL_REQUESTS), "--json",
                              "number,state,headRefName,headRefOid,isCrossRepository"], seconds=120)
    if not isinstance(rows, list):
        raise CannotMeasure("the pull requests could not be listed")
    if len(rows) >= MOST_PULL_REQUESTS:
        raise CannotMeasure("the pull request list reached its limit of %d and may have been cut short"
                            % MOST_PULL_REQUESTS)
    found = {}
    for row in sorted(rows, key=lambda row: row["number"], reverse=True):
        if not row["isCrossRepository"]:
            found.setdefault(row["headRefName"], []).append(row)
    return found


def stands(where, tip, merged):
    if tip in merged:
        return None
    if git("cat-file", "-e", tip + "^{commit}").returncode != 0:
        return "NOT SAFE: %s stands at a commit this checkout does not have" % where
    known = [commit for commit in merged if git("cat-file", "-e", commit + "^{commit}").returncode == 0]
    if not known:
        return "NOT SAFE: this checkout does not have the commit that merged, so what %s adds is not known" % where
    if any(git("merge-base", "--is-ancestor", tip, commit).returncode == 0 for commit in known):
        return "%s is older than what merged" % where
    return "NOT SAFE: %s holds commits the merge never had" % where


def judged(asked, here, there, asked_origin):
    if not asked:
        return "no pull request", False
    if any(row["state"] == "OPEN" for row in asked):
        return "OPEN", False
    merged = [row["headRefOid"] for row in asked if row["state"] == "MERGED"]
    if not merged:
        return "CLOSED", False
    found = [stands(where, tip, merged) for where, tip in (("local", here), ("origin", there)) if tip]
    faults = [fault for fault in found if fault]
    if not asked_origin and not faults:
        faults = ["NOT KNOWN TO BE SAFE: origin could not be asked whether it was pushed to since"]
    return "MERGED, " + ("; ".join(faults) or "safe to clear"), not faults


def main():
    try:
        here = remembered("refs/heads/")
        there, asked_origin = on_origin()
    except CannotMeasure as why:
        print("CANNOT MEASURE: %s. Nothing was deleted." % why)
        return 2
    names = sorted(set(here) | set(there))
    if not names:
        print("No branch but main, locally or on origin: nothing to report.")
        return 0
    try:
        asked = pull_requests()
    except CannotMeasure as why:
        print("CANNOT MEASURE: %s, so whether any of the %d branch(es) merged is not known. Nothing was deleted."
              % (why, len(names)))
        return 2
    merged = safe = 0
    line = "  %-42s %-8s %-8s %s"
    print(line % ("branch", "local", "origin", "pull request"))
    for name in names:
        said, may_go = judged(asked.get(name), here.get(name), there.get(name), asked_origin)
        merged += said.startswith("MERGED")
        safe += may_go
        print(line % (name, "yes" if name in here else "no", "yes" if name in there else "no", said))
    print()
    print("%d branch(es) of the %d merged are safe to clear, of %d besides main." % (safe, merged, len(names)))
    print("The origin column is from %s." % ("origin, asked just now" if asked_origin else
                                             "this checkout's last fetch, because origin could not be reached"))
    print("nothing was deleted. Clear a safe one only once no worktree stands on it:")
    print("    git worktree list                                   (who is standing where)")
    print("    gh api -X DELETE repos/<owner>/<repo>/git/refs/heads/<branch>   (on GitHub)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
