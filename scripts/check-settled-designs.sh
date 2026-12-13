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
holds every file in that folder to two things:

  - its seal holds, as `design_file.py --sealed` reads it, which also refuses a
    file whose decision map or frames block is missing or is not JSON;
  - `check-decision-map.py <file>` passes, so no decision is left with no owner.

BOTH ANSWERS COME FROM THE SKILL'S OWN TOOLS, never a copy here. The seal and the
map are the skill's rules, and a copied reader agrees with the writer only until
the writer changes (L370). The tools live beside the skill, which is on Dan's
Macs and on no CI runner. Without them a settled design cannot be read either
way, so this answers CANNOT MEASURE, its own code, and never passes it.

WHAT IS NOT JUDGED, with the reason (L233): a name starting with a dot, which is
the system's (macOS writes .DS_Store into every folder Finder shows, and git
ignores it), never a design. Anything else that is not an html file is refused,
a folder included, because nothing in this folder may escape both checks.

AN EMPTY OR MISSING FOLDER PASSES, AND SAYS SO. No screen has to be settled, so
having none is a real state rather than a broken check, and the line printed
says which of the two it found rather than reading as files verified.

Prints file names, the seal's reason and each refused decision's id, never a
decision's text, which quotes the screen. The refusal names the command that
prints a map's decisions in full.

Seams: OVATION_SETTLED_ROOT, the folder (default docs/design/settled), and
OVATION_DESIGN_ROUNDS, the skill's folder holding both tools (default
~/.claude/skills/design-rounds).

Exit codes, one per outcome (L11):
    0  every settled design holds, or there are none, and it says which
    1  a file was refused, naming it and why
    2  a tool answered in a way this check does not read, which is a fault here
    3  CANNOT MEASURE: the skill's tools are not on this machine
"""
import os
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.environ.get("OVATION_SETTLED_ROOT") or os.path.join(REPO, "docs", "design", "settled")
TOOLS = os.environ.get("OVATION_DESIGN_ROUNDS") or os.path.join(
    os.path.expanduser("~"), ".claude", "skills", "design-rounds")
SEAL_TOOL = os.path.join(TOOLS, "design_file.py")
MAP_TOOL = os.path.join(TOOLS, "check-decision-map.py")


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
    if done.returncode == 1:
        reason = said.splitlines()[-1] if said else ""
        if reason.startswith("not sealed: "):
            reason = reason[len("not sealed: "):]
        return reason or "design_file.py refused it and gave no reason"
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
        ids = []
        for line in lines:
            if line.startswith("DECISION-MAP "):
                continue
            words = line.split(" ", 2)
            if len(words) >= 2:
                ids.append("%s %s" % (words[0], words[1].rstrip(":")))
        return "its decision map is refused", ids
    if done.returncode == 2:
        why = next((l for l in lines if l.startswith("DECISION-MAP UNREADABLE: ")), "")
        why = why[len("DECISION-MAP UNREADABLE: "):].replace(path, os.path.basename(path))
        return "its decision map is unreadable: %s" % (why or "check-decision-map.py gave no reason"), []
    raise ToolFault("check-decision-map.py exited %d on %s: %s"
                    % (done.returncode, os.path.basename(path), (done.stdout or done.stderr).strip()[:300]))


def main():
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

    missing = [p for p in (SEAL_TOOL, MAP_TOOL) if not os.path.isfile(p)]
    if pages and missing:
        for name, reason, _ in refused:
            print("REFUSED: %s: %s" % (name, reason))
        print("CANNOT MEASURE: the design rounds skill's %s %s not at %s, so %d settled "
              "design(s) under %s went unmeasured. That is not a pass. Pull the shared "
              "config, or name the skill's folder with OVATION_DESIGN_ROUNDS."
              % (" and ".join(os.path.basename(p) for p in missing),
                 "is" if len(missing) == 1 else "are", TOOLS, len(pages), shown(ROOT)))
        return 1 if refused else 3

    try:
        for name in pages:
            path = os.path.join(ROOT, name)
            seal = seal_problem(path)
            if seal is not None:
                refused.append((name, "the seal does not hold: %s" % seal, []))
            mapped = map_problems(path)
            if mapped is not None:
                refused.append((name, mapped[0], mapped[1]))
    except ToolFault as fault:
        print("CHECK FAULT: %s" % fault)
        print("Nothing was decided about the settled designs. The skill's tools may have "
              "changed how they answer; read the output above against this check.")
        return 2

    if refused:
        for name, reason, detail in sorted(refused, key=lambda r: r[0]):
            print("REFUSED: %s: %s" % (name, reason))
            for line in detail:
                print("  %s" % line)
        print("%d problem(s) in the settled designs under %s. A settled design is changed "
              "only by running make-settled.py again from its round's spec, which reseals "
              "it; a decision is given its owner in that spec. To read a map's decisions "
              "in full: python3 %s <file>" % (len(refused), shown(ROOT), MAP_TOOL))
        return 1

    print("OK: %d settled design(s) under %s, each exactly as make-settled.py sealed it, "
          "with every decision owned." % (len(pages), shown(ROOT)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
