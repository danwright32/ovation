#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = "Pass only when every part of the Linux check ran, passed, and between them ran every suite once."

import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import shell_suite_parts as parts  # noqa: E402


def share_out_command():
    run = os.environ.get("GITHUB_RUN_ID", "")
    return "%s --run %s" % (parts.DEAL_COMMAND, run if run.isdigit() else "<this run's number>")


def judge_the_list():
    linux, mac = parts.suites()
    deal = parts.read_deal()
    if deal.malformed:
        raise parts.Unreadable("scripts/shell-suite-parts.tsv line %d is not a suite, its part and "
                               "its seconds" % deal.malformed[0])
    return parts.listing_faults(deal, linux, mac), deal.gone(linux | mac)


def judge(records, result):
    linux, _ = parts.suites()
    wanted = parts.parts_in_workflow()
    limit = parts.part_limit_seconds()
    faults, slow = [], []
    if result != "success":
        faults.append("the parts ended as '%s', not success" % (result or "nothing at all"))
    for part in sorted(set(records) - set(wanted)):
        faults.append("part %d left a record and ci.yml does not run it" % part)
    ran = {}
    for part in wanted:
        record = records.get(part)
        if record is None:
            faults.append("part %d left no record of what it ran" % part)
            continue
        print("part %d: %d suites, %s of %d s allowed"
              % (part, len(record.ran),
                 "an unknown time" if record.total is None else "%d s" % record.total, limit))
        if record.total is None:
            faults.append("part %d did not record when it began and ended" % part)
        elif record.total * 2 > limit:
            slow.append("part %d took %d s, more than half of the %d s it is allowed"
                        % (part, record.total, limit))
        for name, status, _ in record.ran:
            ran.setdefault(name, []).append(part)
            if status != 0:
                faults.append("%s ended with %d in part %d" % (name, status, part))
    for name in sorted(linux - set(ran)):
        faults.append("%s ran in no part" % name)
    for name, where in sorted(ran.items()):
        if len(where) > 1:
            faults.append("%s ran %d times, in parts %s"
                          % (name, len(where), ", ".join(str(part) for part in where)))
        if name not in linux:
            faults.append("%s ran, and it is not a suite the Linux check runs" % name)
    return faults, slow, len(ran)


def main():
    asked = argparse.ArgumentParser(description=__doc__)
    asked.add_argument("--records", required=True, help="the folder holding one record per part")
    asked.add_argument("--result", required=True, help="what GitHub says the parts ended as")
    given = asked.parse_args()
    try:
        faults, slow, ran = judge(parts.read_records(given.records), given.result)
        listing, gone = judge_the_list()
    except parts.Unreadable as fault:
        print("REFUSED: %s, so what the parts ran is unknown." % fault)
        return 1
    if faults:
        print("REFUSED: the parts do not add up to one full run of the shell suites (ovation#649).")
        for fault in faults:
            print("    %s" % fault)
    if listing:
        print("REFUSED: the shell suites are not the ones scripts/shell-suite-parts.tsv lists (ovation#891).")
        for line in listing + parts.remedy(gone):
            print("    %s" % line)
    if slow:
        print("REFUSED: a part is nearing its time limit (ovation#649).")
        for fault in slow:
            print("    %s" % fault)
        print("    Share the suites out again by what this run measured, then commit")
        print("    scripts/shell-suite-parts.tsv:")
        print("        %s" % share_out_command())
    if faults or listing or slow:
        return 1
    print("OK: %d shell suites ran once each, over %d parts." % (ran, len(parts.parts_in_workflow())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
