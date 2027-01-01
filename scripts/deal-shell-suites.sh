#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Share the shell suites out between the parts of the Linux check.

With nothing after it, a new suite joins the lightest part, or is listed for the Mac, and no
other suite moves. A listed suite that is gone stops it: what it writes is what a missing suite is
measured against, so taking a name off is done by hand.
"""

import argparse
import os
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import ask_github  # noqa: E402
import shell_suite_parts as parts  # noqa: E402
from github_repo import REPO  # noqa: E402


def lightest(deal, wanted):
    return min(wanted, key=lambda part: (deal.load(part), part))


def settle(deal, linux, mac, wanted):
    moved = ["%s is listed for the Mac" % name for name in sorted(mac - deal.mac)]
    for name in sorted(deal.part_of):
        if name not in linux or deal.part_of[name] not in wanted:
            moved.append("%s left part %d" % (name, deal.part_of.pop(name)))
            if name not in linux:
                deal.seconds.pop(name)
    deal.setup = {part: deal.setup.get(part, 0) for part in wanted}
    for name in sorted(linux - set(deal.part_of)):
        deal.seconds.setdefault(name, None)
        deal.part_of[name] = lightest(deal, wanted)
        moved.append("%s is in part %d" % (name, deal.part_of[name]))
    return moved


def share_out(deal, linux, wanted, records):
    if not records:
        raise parts.Unreadable("there was no record of any part")
    said = ["every suite was shared out again"]
    for part, record in sorted(records.items()):
        for name, _, seconds in record.ran:
            deal.seconds[name] = seconds
        unread = sorted(set(deal.suites_in(part)) & linux - {name for name, _, _ in record.ran})
        if unread:
            said.append("part %d has no time for %s, so %s the figure it had"
                        % (part, ", ".join(unread), "it keeps" if len(unread) == 1 else "each keeps"))
        elif record.total is not None:
            deal.setup[part] = max(0, record.total - sum(seconds for _, _, seconds in record.ran))
    deal.seconds = {name: deal.seconds.get(name) for name in linux}
    deal.setup = {part: deal.setup.get(part, 0) for part in wanted}
    deal.part_of = {}
    for name in sorted(linux, key=lambda name: (-deal.cost(name), name)):
        deal.part_of[name] = lightest(deal, wanted)
    return said


def records_of_run(run, folder):
    done = ask_github.ask(["run", "download", run, "--repo", REPO, "--pattern",
                           parts.RECORD_FOLDER + "*", "--dir", folder], seconds=120)
    if done.returncode != 0:
        raise parts.Unreadable("the records of run %s could not be downloaded" % run)
    return parts.read_records(folder)


def main():
    asked = argparse.ArgumentParser(description=__doc__)
    how = asked.add_mutually_exclusive_group()
    how.add_argument("--run", help="share every suite out again by what this CI run measured")
    how.add_argument("--measured", help="the same, from a folder holding one record per part")
    given = asked.parse_args()
    try:
        linux, mac = parts.suites()
        wanted = parts.parts_in_workflow()
        deal = parts.read_deal() if os.path.exists(parts.PARTS_FILE) else parts.Deal()
        if deal.malformed:
            raise parts.Unreadable("scripts/shell-suite-parts.tsv line %d is not a suite, its part "
                                   "and its seconds" % deal.malformed[0])
        gone = deal.gone(linux | mac)
        if gone:
            print("REFUSED: nothing was changed (ovation#891).")
            for line in ["%s is listed and is not in scripts" % name for name in gone] + parts.remedy(gone):
                print("    %s" % line)
            return 1
        if given.run:
            with tempfile.TemporaryDirectory() as folder:
                moved = share_out(deal, linux, wanted, records_of_run(given.run, folder))
        elif given.measured:
            moved = share_out(deal, linux, wanted, parts.read_records(given.measured))
        else:
            moved = settle(deal, linux, mac, wanted)
    except parts.Unreadable as fault:
        print("REFUSED: %s, so nothing was changed." % fault)
        return 1
    deal.mac = mac
    deal.write()
    for line in moved or ["every suite was already listed"]:
        print(line)
    for part in wanted:
        print("part %d: %d suites, about %d s" % (part, len(deal.suites_in(part)), deal.load(part)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
