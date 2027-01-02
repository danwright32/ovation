#!/bin/bash
''''exec python3 "$0" "$@" #'''
import os
import re
import sys

ROOT = os.environ.get("OVATION_REPO_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPTS = os.path.join(ROOT, "scripts")
LISTED = os.path.join("scripts", "raw-swift-readers.tsv")
LISTING = os.environ.get("OVATION_RAW_SWIFT_READERS") or os.path.join(ROOT, LISTED)
READER = os.path.join("scripts", "lib", "swift_code.py")
NAMES_SWIFT = re.compile(r"\.swift\b")
LOADS_THE_READER = re.compile(r"\s*(?:import\s+swift_code\b|from\s+swift_code\s+import\b)|.*\bpython3\s.*\bswift_code\.py\b")
NAMES_THE_READER = re.compile(r"\s*(\w+)=.*\bswift_code\.py\b")
RUNS_BY_NAME = re.compile(r"\bpython3\s+\"?\$\{?(\w+)")
PRINTS_A_COMMAND = re.compile(r"\b(?:echo|printf|print)\b[^$;|&]*\bpython3\s")
A_COMMENT = re.compile(r"\s*#")
HOOKS = "git-hooks" + os.sep


def is_a_script(relative):
    name = os.path.basename(relative)
    if name.startswith("test-"):
        return False
    return name.endswith((".sh", ".py")) or relative.startswith(HOOKS)


def scripts():
    found = []
    for folder, _, names in os.walk(SCRIPTS):
        for name in names:
            relative = os.path.relpath(os.path.join(folder, name), SCRIPTS)
            if is_a_script(relative):
                found.append(relative)
    return sorted(found)


def read_of(relative):
    named, uses, names_for_it = None, os.path.join("scripts", relative) == READER, set()
    with open(os.path.join(SCRIPTS, relative), encoding="utf-8", errors="replace") as handle:
        for number, line in enumerate(handle, 1):
            if A_COMMENT.match(line):
                continue
            if named is None and NAMES_SWIFT.search(line):
                named = number
            given = NAMES_THE_READER.match(line)
            if given:
                names_for_it.add(given.group(1))
            if PRINTS_A_COMMAND.search(line):
                continue
            uses = (uses or LOADS_THE_READER.match(line) is not None
                    or any(name in names_for_it for name in RUNS_BY_NAME.findall(line)))
    return named, uses


def listing():
    listed, problems = {}, []
    if not os.path.isfile(LISTING):
        return listed, problems
    with open(LISTING, encoding="utf-8") as handle:
        for number, line in enumerate(handle, 1):
            if line.startswith("#") or not line.strip():
                continue
            cells = [cell.strip() for cell in line.rstrip("\n").split("\t")]
            if len(cells) != 2 or not cells[0] or not cells[1]:
                problems.append("%s line %d is not a script, a tab and its reason." % (LISTED, number))
            elif cells[0] in listed:
                problems.append("%s lists %s twice (line %d)." % (LISTED, cells[0], number))
            else:
                listed[cells[0]] = cells[1]
    return listed, problems


def main():
    if not os.path.isdir(SCRIPTS):
        print("CANNOT MEASURE: there is no folder %s, so no script was read." % SCRIPTS)
        return 2
    found = scripts()
    if not found:
        print("CANNOT MEASURE: no script was found under %s, so nothing was judged." % SCRIPTS)
        return 2
    listed, problems = listing()
    naming, through, excused = 0, 0, []
    for relative in found:
        named, uses = read_of(relative)
        if relative in listed:
            if named is None:
                problems.append("scripts/%s names no Swift file now, so take its line out of %s." % (relative, LISTED))
            elif uses:
                problems.append("scripts/%s reads Swift through %s now, so take its line out of %s."
                                % (relative, READER, LISTED))
            else:
                naming += 1
                excused.append(relative)
            continue
        if named is None:
            continue
        naming += 1
        if uses:
            through += 1
        else:
            problems.append("scripts/%s:%d names a Swift file and does not read it through %s."
                            % (relative, named, READER))
    for relative in sorted(set(listed) - set(found)):
        problems.append("scripts/%s is listed in %s and is not a script here, so take its line out."
                        % (relative, LISTED))

    if problems:
        print("REFUSED: %d problem(s) in how the scripts read Swift." % len(problems))
        for problem in problems:
            print("    " + problem)
        print("    A script that reads Swift for code reads it through %s, which leaves out" % READER)
        print("    comments and knows a string from code: python3 %s [--code-only] FILE prints" % READER)
        print("    one file, and --mirror FROM TO writes a folder of them for grep or awk. A script")
        print("    that names Swift files and reads none of them for code is listed in")
        print("    %s with its reason." % LISTED)
        return 1

    print("OK: %d script(s) name Swift files. %d read them through %s, and %d are listed as"
          % (naming, through, READER, len(excused)))
    print("    not reading through it, each for its reason:")
    for relative in excused:
        print("        scripts/%s  %s" % (relative, listed[relative]))
    return 0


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
