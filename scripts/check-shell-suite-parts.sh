#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = "Refuse a shell suite that no part of the Linux check, or more than one, would run."

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import shell_suite_parts as parts  # noqa: E402


def dealing_faults(deal, linux, mac, wanted):
    faults = []
    for name in sorted(linux - set(deal.part_of)):
        faults.append("%s is in no part, so the Linux check would never run it" % name)
    for name in sorted(set(deal.part_of) - linux - mac):
        faults.append("%s has a part and is not in scripts" % name)
    for name in sorted(set(deal.part_of) & mac):
        faults.append("%s needs a Mac ('%s') and has a Linux part" % (name, parts.MAC_MARKER))
    for name in sorted(set(deal.twice)):
        faults.append("%s is written down more than once" % name)
    for name in sorted(name for name, part in deal.part_of.items() if part not in wanted):
        faults.append("%s is in part %d, which ci.yml does not run" % (name, deal.part_of[name]))
    empty = [part for part in wanted if not deal.suites_in(part)]
    faults += ["part %d has no suite" % part for part in empty]
    return faults, empty


def closing_faults():
    name = parts.CLOSING_NAME
    closing = [job for job in parts.jobs() if job.value("name") == name]
    if len(closing) != 1:
        return ["ci.yml has %d jobs named '%s', and main requires exactly that name"
                % (len(closing), name)]
    job, part = closing[0], parts.part_job()
    faults = []
    if (job.value("if") or "").strip("${} ") != "always()":
        faults.append("'%s' has no if: always(), so it is skipped when a part fails, and GitHub "
                      "counts a skipped check as passed" % name)
    if part.key not in (job.value("needs") or "").strip("[]").replace(",", " ").split():
        faults.append("'%s' does not wait for the parts (needs: %s)" % (name, part.key))
    if not any(parts.CLOSING_SCRIPT in line and "needs.%s.result" % part.key in line
               for line in job.lines):
        faults.append("'%s' does not hand the parts' result to %s" % (name, parts.CLOSING_SCRIPT))
    for one in (job, part):
        if "continue-on-error" in one.text:
            faults.append("'%s' carries continue-on-error, so a failure in it reads as a pass"
                          % one.value("name"))
    return faults


def main():
    try:
        linux, mac = parts.suites()
        deal = parts.read_deal()
        wanted = parts.parts_in_workflow()
        closing = closing_faults()
    except parts.Unreadable as fault:
        print("REFUSED: %s, so which part runs which suite is unknown." % fault)
        return 1
    broken = ["line %d is not a suite, its part and its seconds" % line for line in deal.malformed]
    dealing, empty = ([], []) if broken else dealing_faults(deal, linux, mac, wanted)
    if broken:
        print("REFUSED: scripts/shell-suite-parts.tsv does not read as it should (ovation#649).")
    elif dealing:
        print("REFUSED: the shell suites and their parts in scripts/shell-suite-parts.tsv disagree")
        print("         (ovation#649).")
    for fault in broken + dealing:
        print("    %s" % fault)
    if dealing:
        print("    Run this, then commit scripts/shell-suite-parts.tsv:")
        print("        %s%s" % (parts.DEAL_COMMAND, " --run <a CI run's number>" if empty else ""))
    if closing:
        print("REFUSED: ci.yml's required check no longer stands for every part (ovation#649).")
        for fault in closing:
            print("    %s" % fault)
    if broken or dealing or closing:
        return 1
    print("OK: %d shell suites are shared out over %d parts, and %d are left to the Mac job."
          % (len(linux), len(wanted), len(mac)))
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
