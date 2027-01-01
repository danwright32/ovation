import glob
import os

from repo_root import ROOT as REPO_ROOT


def judge(findings, refusal, remedy, clean):
    """Hold every scripts/test-*.sh to one check's rules, and print what it found.

    findings(name, text) yields (line, what)."""
    os.chdir(REPO_ROOT)
    suites = sorted(glob.glob("scripts/test-*.sh"))
    if not suites:
        print("REFUSED: scripts holds no test-*.sh, so this guard is checking nothing.")
        return 1

    refused = []
    for path in suites:
        with open(path, encoding="utf-8", errors="replace") as handle:
            text = handle.read()
        refused += ["%s:%d: %s" % (path, line, what)
                    for line, what in findings(os.path.basename(path), text)]
    if refused:
        print("\n".join(refusal))
        for entry in refused:
            print("    %s" % entry)
        print("\n".join(remedy))
        return 1

    print("OK: %d shell suites %s." % (len(suites), clean))
    return 0
