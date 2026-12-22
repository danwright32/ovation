#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Refuse a settled design that is not exactly what make-settled.py wrote.

    check-settled-designs.sh

ovation#928. A settled design is the one file a design round leaves behind:
written by the design rounds skill's make-settled.py from the round's builder and
the captured chrome, sealed with the SHA-256 of every byte above its last line,
and carrying a decision map that gives every decision an owner. It is what the
design score judges the build against, so a hand edit to it moves the target the
build is scored on, with nothing to say so.

Settled designs live in docs/design/settled/, apart from the hand drawn record,
because they are a different kind of file: drawn inside the captured chrome
rather than the record's window shell, so the record checks, which list only
docs/design/*.html, would refuse every one. This check is theirs instead, and
holds every file in that folder to three things:

  - its seal holds, as `design_file.py --sealed` reads it, which also refuses a
    file whose decision map or frames block is missing or is not JSON;
  - `check-decision-map.py <file>` passes, so no decision is left with no owner;
  - a hosted suite draws it: a design called team-capacity.html needs a struct
    TeamCapacityDesignScoreTests under OvationHostedTests, found by the rule
    scripts/design-score.sh finds it by, lib/design-score-suite.sh. With none,
    design-score.sh gives no score, so a design could be settled and never
    scored with nothing to say so (ovation#1172).

BOTH ANSWERS COME FROM THE SKILL'S OWN TOOLS, never logic written here. The seal
and the map are the skill's rules, and a reader written again agrees with the
writer only until the writer changes. The skill is on Dan's Macs and on no
CI runner, so the two tools are vendored, verbatim, in vendor/design-rounds/, and
this runs those copies, which is what lets CI measure it. A copy is held to the
skill's file by the rule design-score.sh holds its adapter to
(lib/vendor-copy.sh): on a machine that has the skill, a copy that differs is
refused before anything is judged with it, naming the cp that refreshes it.
Where the skill is not there, that is said, and the copies still judge.

WHAT IS NOT JUDGED, with the reason: a name starting with a dot, which is
the system's (macOS writes .DS_Store into every folder Finder shows, and git
ignores it), never a design. Anything else that is not an html file is refused,
a folder included, because nothing in this folder may escape both checks.

AN EMPTY OR MISSING FOLDER PASSES, AND SAYS SO. No screen has to be settled, so
having none is a real state rather than a broken check, and the line printed
says which of the two it found rather than reading as files verified.

Prints file names, the seal's reason and each refused decision's id, never a
decision's text, which quotes the screen. The refusal names the command that
prints a map's decisions in full.

Seams: OVATION_SETTLED_ROOT, the folder (default docs/design/settled);
OVATION_DESIGN_ROUNDS, the skill's folder the copies are compared with (default
~/.claude/skills/design-rounds); OVATION_VENDORED_DESIGN_ROUNDS, the copies
(default vendor/design-rounds); OVATION_DESIGN_SCORE_SUITES, the folder the
suites are looked for in (default OvationHostedTests).

Exit codes, one per outcome. There is no CANNOT MEASURE: the tools are in
the tree, and the python3 they need is the one running this.
    0  every settled design holds, or there are none, and it says which
    1  refused: a file, naming it and why, or a vendored copy missing or behind
    4  a tool answered in a way this check does not read, or the system would not
       hand over a file or folder: a fault here, which the push gate refuses as a
       fault on this machine rather than a refused design.
"""
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.environ.get("OVATION_SETTLED_ROOT") or os.path.join(REPO, "docs", "design", "settled")
SKILL = os.environ.get("OVATION_DESIGN_ROUNDS") or os.path.join(
    os.path.expanduser("~"), ".claude", "skills", "design-rounds")
COPIES = os.environ.get("OVATION_VENDORED_DESIGN_ROUNDS") or os.path.join(REPO, "vendor", "design-rounds")
VENDORED = ("design_file.py", "check-decision-map.py")
VENDOR_LIB = os.path.join(REPO, "scripts", "lib", "vendor-copy.sh")
SEAL_TOOL = os.path.join(COPIES, "design_file.py")
MAP_TOOL = os.path.join(COPIES, "check-decision-map.py")
SUITES = os.environ.get("OVATION_DESIGN_SCORE_SUITES") or os.path.join(REPO, "OvationHostedTests")
SUITE_LIB = os.path.join(REPO, "scripts", "lib", "design-score-suite.sh")


def refusal_kinds():
    """The kinds of refusal the vendored map tool writes, read from its own code, so a
    refresh of the copy that adds a kind needs no edit here."""
    with open(MAP_TOOL, encoding="utf-8") as handle:
        kinds = set(re.findall(r'problems\.append\("([A-Z][A-Z-]*) ', handle.read()))
    if not kinds:
        raise ToolFault("no kind of refusal could be read from %s" % shown(MAP_TOOL))
    return kinds


class ToolFault(Exception):
    pass


def shown(path):
    """A path as a reader of this repository would type it."""
    if path == REPO or path.startswith(REPO + os.sep):
        return os.path.relpath(path, REPO)
    return path


def seal_problem(path):
    """None when the seal holds, else design_file.py's own reason."""
    with open(path, "rb") as handle:
        done = subprocess.run([sys.executable, SEAL_TOOL, "--sealed"], stdin=handle,
                              capture_output=True, text=True, errors="replace")
    said = done.stdout.strip()
    if done.returncode == 0:
        return None
    # Python also exits 1 when the tool crashes, so a refusal is only an exit 1 whose
    # last line is the tool's own "not sealed: " reason.
    reason = said.splitlines()[-1] if said else ""
    if done.returncode == 1 and reason.startswith("not sealed: "):
        return reason[len("not sealed: "):]
    raise ToolFault("design_file.py --sealed exited %d on %s: %s"
                    % (done.returncode, os.path.basename(path), (said or done.stderr.strip())[:300]))


def map_problems(path):
    """None when the decision map passes, else (headline, the refused decisions by kind and id)."""
    done = subprocess.run([sys.executable, MAP_TOOL, path],
                          capture_output=True, text=True, errors="replace")
    lines = done.stdout.splitlines()
    if done.returncode == 0:
        return None
    if done.returncode == 1:
        # A decision's text is printed raw after its id and can hold a newline, so only
        # a line opening with a kind the tool writes names a decision.
        kinds = refusal_kinds()
        ids = []
        for line in lines:
            words = line.split(" ", 2)
            if len(words) >= 2 and words[0] in kinds:
                ids.append("%s %s" % (words[0], words[1].rstrip(":")))
        if not ids:
            raise ToolFault("check-decision-map.py refused %s, and no line it printed opened with "
                            "a kind of refusal it writes" % os.path.basename(path))
        return "its decision map is refused", ids
    if done.returncode == 2:
        why = next((l for l in lines if l.startswith("DECISION-MAP UNREADABLE: ")), "")
        why = why[len("DECISION-MAP UNREADABLE: "):].replace(path, os.path.basename(path))
        return "its decision map is unreadable: %s" % (why or "check-decision-map.py gave no reason"), []
    raise ToolFault("check-decision-map.py exited %d on %s: %s"
                    % (done.returncode, os.path.basename(path), (done.stdout or done.stderr).strip()[:300]))


def suite_problem(name):
    """None when a hosted suite draws the design, else the refusal naming the suite it needs."""
    screen = re.sub(r"\.html?$", "", name, flags=re.IGNORECASE)
    named = subprocess.run(["bash", "-c", '. "$1" && design_score_suite "$2"', "bash", SUITE_LIB, screen],
                           capture_output=True, text=True)
    suite = named.stdout.strip()
    if named.returncode != 0 or not re.fullmatch(r"[A-Za-z0-9_]+DesignScoreTests", suite):
        raise ToolFault("lib/design-score-suite.sh named no suite for %s: %s"
                        % (name, (suite or named.stderr.strip())[:300]))
    drawn = subprocess.run(["bash", "-c", '. "$1" && design_score_suite_drawn "$2" "$3"', "bash",
                            SUITE_LIB, suite, SUITES], capture_output=True, text=True)
    if drawn.returncode == 0:
        return None
    if drawn.returncode == 1:
        return ("no score suite draws it; add %s to %s/DesignScore, drawing each of its "
                "frames, so scripts/design-score.sh %s can score it" % (suite, shown(SUITES), screen))
    raise ToolFault("lib/design-score-suite.sh could not read %s for %s (exit %d)"
                    % (shown(SUITES), name, drawn.returncode))


def copies_problems():
    """Each vendored copy that is missing or no longer the skill's file, as refusal lines."""
    problems = []
    compared = 0
    for name in VENDORED:
        copy = os.path.join(COPIES, name)
        shared = os.path.join(SKILL, name)
        if not os.path.isfile(copy):
            problems.append("REFUSED: %s is missing, so nothing here can read a settled design. "
                            "Restore it from git, or copy it from the design rounds skill." % shown(copy))
            continue
        if not os.path.isfile(shared):
            continue
        compared += 1
        done = subprocess.run(["bash", "-c", '. "$1" && vendor_copy_current "$2" "$3"', "bash",
                               VENDOR_LIB, shared, copy], capture_output=True, text=True)
        refresh = done.stdout.strip()
        if done.returncode == 0:
            continue
        if done.returncode == 1 and refresh.startswith("cp "):
            problems.append("REFUSED: %s differs from the design rounds skill's file, so settled "
                            "designs would be judged by rules the skill no longer holds. Refresh "
                            "it with:\n  %s" % (shown(copy), refresh))
            continue
        raise ToolFault("lib/vendor-copy.sh exited %d comparing %s: %s"
                        % (done.returncode, name, (refresh or done.stderr.strip())[:300]))
    if compared == 0 and not problems:
        print("NOTE: the design rounds skill is not at %s, so the copies in %s were not compared "
              "with it. They still judge." % (SKILL, shown(COPIES)))
    return problems


def main():
    try:
        behind = copies_problems()
    except ToolFault as fault:
        print("CHECK FAULT: %s" % fault)
        return 4
    if behind:
        for line in behind:
            print(line)
        print("Nothing was judged with copies that are missing or behind.")
        return 1

    if not os.path.isdir(ROOT):
        print("OK: no settled designs under %s (there is no such folder), so there was "
              "nothing to check." % shown(ROOT))
        return 0
    names = sorted(n for n in os.listdir(ROOT) if not n.startswith("."))
    if not names:
        print("OK: no settled designs under %s (the folder is empty), so there was "
              "nothing to check." % shown(ROOT))
        return 0

    refused = []   # (name, reason, detail lines)
    pages = []
    for name in names:
        path = os.path.join(ROOT, name)
        if not os.path.isfile(path) or not name.lower().endswith((".html", ".htm")):
            refused.append((name, "not an html file, and only settled designs belong here", []))
        else:
            pages.append(name)

    try:
        if pages and not os.path.isdir(SUITES):
            raise ToolFault("there is no folder %s to look for the score suites in" % shown(SUITES))
        for name in pages:
            path = os.path.join(ROOT, name)
            seal = seal_problem(path)
            if seal is not None:
                refused.append((name, "the seal does not hold: %s" % seal, []))
            mapped = map_problems(path)
            if mapped is not None:
                refused.append((name, mapped[0], mapped[1]))
            undrawn = suite_problem(name)
            if undrawn is not None:
                refused.append((name, undrawn, []))
    except ToolFault as fault:
        print("CHECK FAULT: %s" % fault)
        print("Nothing was decided about the settled designs. The vendored tools may have "
              "changed how they answer; read the output above against this check.")
        return 4

    if refused:
        for name, reason, detail in sorted(refused, key=lambda r: r[0]):
            print("REFUSED: %s: %s" % (name, reason))
            for line in detail:
                print("  %s" % line)
        print("%d problem(s) in the settled designs under %s. A settled design is changed "
              "only by running make-settled.py again from its round's spec, which reseals "
              "it; a decision is given its owner in that spec. To read a map's decisions "
              "in full: python3 %s <file>. A design no suite draws needs that suite, never "
              "an edit to the design." % (len(refused), shown(ROOT), MAP_TOOL))
        return 1

    print("OK: %d settled design(s) under %s, each exactly as make-settled.py sealed it, "
          "with every decision owned and a score suite drawing it." % (len(pages), shown(ROOT)))
    return 0


def run():
    """main, with a file or folder the system will not hand over read as a fault here,
    so it never reaches the push gate as a refused design."""
    try:
        return main()
    except OSError as error:
        print("CHECK FAULT: %s" % error)
        print("Nothing was decided about the settled designs.")
        return 4


if __name__ == "__main__":
    sys.exit(run())
