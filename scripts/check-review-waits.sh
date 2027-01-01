#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a write on the invoice screen that Review does not wait for (ovation#1218)."""

import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import swift_code  # noqa: E402
from repo_root import ROOT  # noqa: E402

APP = os.path.join(ROOT, "Ovation")
SCREEN = os.path.join("Ovation", "Invoices") + os.sep
LISTING = os.path.join("scripts", "outside-the-review-wait.tsv")

OF_THE_SCREEN = re.compile(r"\b(?:struct|extension)\s+(?:ShellView|InvoiceScreenView)\b")
THE_WAIT = re.compile(r"\bchangesBeingSaved\s*\.\s*save\s*\(\s*on\s*:")
STARTED = re.compile(r"\bTask\s*(?:<[^{}()]*>)?\s*(?:\.\s*(?:detached|init|immediate|immediateDetached)\s*)?(?=[({])"
                     r"|\.\s*task\s*(?=[({])")
AWAITED = re.compile(r"\bawait\s+(?!Task\s*\.)([A-Za-z_]\w*(?:\s*[?!]?\s*\.\s*[A-Za-z_]\w*)*)")


class Fault(Exception):
    pass


def past(code, at):
    pairs = {"(": ")", "{": "}"}
    opened, depth = code[at], 0
    for i in range(at, len(code)):
        if code[i] == opened:
            depth += 1
        elif code[i] == pairs[opened]:
            depth -= 1
            if depth == 0:
                return i + 1
    raise Fault("a bracket is opened and never closed")


def work(code, at):
    end = past(code, at)
    if code[at] == "(":
        rest = re.compile(r"\s*(?=\{)").match(code, end)
        if rest:
            end = past(code, rest.end())
    return code[at:end]


def sources():
    if not os.path.isdir(APP):
        raise Fault("there is no folder Ovation to read")
    for folder, _, names in os.walk(APP):
        for name in sorted(names):
            if not name.endswith(".swift"):
                continue
            path = os.path.join(folder, name)
            shown = os.path.relpath(path, ROOT)
            try:
                with open(path, encoding="utf-8") as handle:
                    code = swift_code.code_only(handle.read())
            except (OSError, ValueError) as error:
                raise Fault("%s could not be read (%s)" % (shown, error))
            if shown.startswith(SCREEN) or OF_THE_SCREEN.search(code):
                yield shown, code


def listed():
    try:
        with open(os.path.join(ROOT, LISTING), encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except (OSError, ValueError) as error:
        raise Fault("%s could not be read (%s)" % (LISTING, error))
    rows = {}
    for number, line in enumerate(lines, 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3 or not all(part.strip() for part in parts):
            raise Fault("%s:%d is not a file, what is awaited and why, separated by tabs" % (LISTING, number))
        rows[(parts[0].strip(), parts[1].strip())] = number
    return rows


def main():
    rows, used, refused = listed(), set(), []
    waits, shells = 0, 0
    for name, code in sources():
        waits += len(THE_WAIT.findall(code))
        shells += len(re.findall(r"\bstruct\s+ShellView\b", code))
        for started in STARTED.finditer(code):
            line = code.count("\n", 0, started.start()) + 1
            awaited = [re.sub(r"[\s?!]", "", each) for each in AWAITED.findall(work(code, started.end()))]
            if not awaited:
                refused.append("%s:%d starts work that awaits nothing this can name" % (name, line))
            for each in awaited:
                if (name, each) in rows:
                    used.add((name, each))
                else:
                    refused.append("%s:%d starts %s, which Review does not wait for" % (name, line, each))
    if shells != 1:
        raise Fault("expected one ShellView in the app and found %d" % shells)
    if waits == 0:
        raise Fault("nothing goes through changesBeingSaved.save(on:), so the wait moved or changed its name")
    stale = ["%s:%d names %s in %s, which starts it nowhere" % (LISTING, rows[row], row[1], row[0])
             for row in sorted(rows) if row not in used]
    if refused or stale:
        print("REFUSED: a write on the invoice screen goes around the wait Review keeps (ovation#1218).")
        for line in refused + stale:
            print("        " + line)
        print("    Review opens only once every change made on its invoice is saved, so a change to what")
        print("    is billed goes through changesBeingSaved.save(on:). Work that changes nothing on the")
        print("    invoice's page is named in %s with why." % LISTING)
        return 1
    print("OK: %d write(s) go through the wait Review keeps, and %d listed kind(s) of work go around it."
          % (waits, len(rows)))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Fault as fault:
        print("CHECK FAULT: %s." % fault)
        print("Nothing was decided about what Review waits for.")
        sys.exit(4)
    # An error nobody named is a fault here too, never python's own 1, which
    # the push gate reads as this check's finding (ovation#1294).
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
