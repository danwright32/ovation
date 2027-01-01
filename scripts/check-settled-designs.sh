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
holds every file in that folder to six things:

  - its seal holds, as `design_file.py --sealed` reads it, which also refuses a
    file whose decision map or frames block is missing or is not JSON;
  - `check-decision-map.py <file>` passes, so no decision is left with no owner;
  - a hosted suite draws it: a design called team-capacity.html needs a struct
    TeamCapacityDesignScoreTests under OvationHostedTests, found by the rule
    scripts/design-score.sh finds it by, lib/design-score-suite.sh. With none,
    design-score.sh gives no score, so a design could be settled and never
    scored with nothing to say so (ovation#1172);
  - its score has something to check: `score/design_score.py score` counts at
    least one decision left to check, over a capture with no frames. A design
    whose every decision rests on the picture, is proven elsewhere or is excepted
    can only ever be given no score, so its Match issue could never be confirmed
    (ovation#1195). So could one holding a decision or an exception the score
    cannot read, however many others it can check;
  - each requirement it copies reads as PRD.md does now, or is named in
    scripts/settled-requirement-differences.tsv (ovation#965);
  - where it shows the invoice screen, that screen is drawn by the one drawing,
    OvationHostedTests/DesignScore/InvoiceScreen/drawing.js, as that file and its
    styles, drawing.css beside it, are now (ovation#1178). A settled page
    carries its builder and its captured page as the text of a script, so both are
    read there, where they ship: a quoted run of class names holding a part the
    drawing draws (each `part("div", "<name>")` call in it, so the list is the
    drawing's own) anywhere but in the drawing's text is the page drawing that part
    itself, and is refused, naming the parts. A style rule or a selector naming a
    part draws nothing and is not refused. A page that uses the drawing is held to
    the drawing, its styles and each rule it reads (docs/design/rules/hours-figure.js)
    EXACTLY AS THOSE FILES ARE NOW, by the record InvoiceScreen/settle.py seals into
    it: one statement giving the SHA-256 of each file it joined. The check asks
    settle.py for that statement over the files as they are (--made-from) and
    refuses a page whose record is any other, or that carries none, until it is
    remade with settle.py. Holding the text is not enough to pass: a file shortened
    at its start or its end is still found whole inside every page made before, so
    a rule deleted from the end of drawing.css would leave each of them passing.
    The text is looked for as well, so a record copied onto a page that does not
    hold what it names is refused too. The styles are held as the drawing is
    because a rule changed in drawing.css moves every design's pixels as surely as
    a line changed in drawing.js, and a page left on the old rules would go on
    being scored as the design. A page that shows no invoice screen is not held to
    any of this.

It also refuses a page the invoice PDF's positions were read from,
docs/design/invoice-pdf.html or docs/design/settled/edit-and-resend.html, made
again since OvationTests/Fixtures/invoice-pdf-positions.json recorded its
fingerprint, and names the command that reads the positions again (ovation#1246).

THE SEAL, THE MAP AND THE COUNT COME FROM THE SKILL'S OWN TOOLS, never logic
written here. They are the skill's rules, and a reader written again agrees with
the writer only until the writer changes. The skill is on Dan's Macs and on no
CI runner, so the tools are vendored, verbatim, in vendor/design-rounds/, each at
the path the skill keeps it at, with what they import beside them, and
this runs those copies, which is what lets CI measure it. A copy is held to the
skill's file by the rule design-score.sh holds its adapter to
(lib/vendor-copy.sh): on a machine that has the skill, a copy that differs is
refused before anything is judged with it, naming the cp that refreshes it.
Where the skill is not there, that is said, and the copies still judge.

EACH COPY OF A PRD REQUIREMENT SAYS WHAT THE PRD SAYS, ovation#965. A settled
design lists the requirements its decisions belong to, each with its text copied
in, and on ovation#964 the PRD's 11h changed while edit-and-resend.html kept the
old wording until a review happened to read both. So each copy is compared with
the requirement of that number in PRD.md, by scripts/lib/settled_requirements.py:
the requirement's leading bold heading and any source in parentheses (one naming
an ovation issue, or Dan and a date) are the PRD's own and are left out, and the
rest must agree word for word. A copy that differs, or whose number the PRD no
longer holds, is refused naming the design, the number and both texts. The
differences Dan has yet to settle are listed in
scripts/settled-requirement-differences.tsv: each is printed on every run, and a
line is refused once its design no longer differs, so the list cannot outlive
what it excuses.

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
suites are looked for in (default OvationHostedTests); OVATION_INVOICE_DRAWING, the
one drawing of the invoice screen, OVATION_INVOICE_DRAWING_STYLES, its styles
(default drawing.css beside the drawing), OVATION_INVOICE_DRAWING_RULES, the
rule files it reads, separated as a PATH is, and OVATION_INVOICE_SETTLE, the
settle.py that is asked what a design is made from now, which is handed the
three above as this check resolved them; OVATION_INVOICE_PDF_POSITIONS, the
positions file, and OVATION_INVOICE_PDF_DESIGNS, the two pages it was read from,
separated as a PATH is; OVATION_PRD, the PRD the copied requirements are compared
with (default PRD.md), and OVATION_SETTLED_DIFFERENCES, the list of known
differences.

Exit codes, one per outcome. There is no CANNOT MEASURE: the tools are in
the tree, and the python3 they need is the one running this.
    0  every settled design holds, or there are none, and it says which
    1  refused: a file, naming it and why, a vendored copy missing or behind, or
       positions read from a page that has since been made again
    4  a tool answered in a way this check does not read, the system would not
       hand over a file or folder, or this check stopped on an error it did not
       expect: a fault here, which the push gate refuses as a fault on this
       machine rather than a refused design.
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "scripts", "lib"))
import settled_requirements  # noqa: E402

PRD = os.environ.get("OVATION_PRD") or os.path.join(REPO, "PRD.md")
KNOWN_DIFFERENCES = os.environ.get("OVATION_SETTLED_DIFFERENCES") or os.path.join(
    REPO, "scripts", "settled-requirement-differences.tsv")
ROOT = os.environ.get("OVATION_SETTLED_ROOT") or os.path.join(REPO, "docs", "design", "settled")
SKILL = os.environ.get("OVATION_DESIGN_ROUNDS") or os.path.join(
    os.path.expanduser("~"), ".claude", "skills", "design-rounds")
COPIES = os.environ.get("OVATION_VENDORED_DESIGN_ROUNDS") or os.path.join(REPO, "vendor", "design-rounds")
VENDORED = ("design_file.py", "check-decision-map.py",
            os.path.join("score", "design_score.py"), os.path.join("score", "pngio.py"))
VENDOR_LIB = os.path.join(REPO, "scripts", "lib", "vendor-copy.sh")
SEAL_TOOL = os.path.join(COPIES, "design_file.py")
MAP_TOOL = os.path.join(COPIES, "check-decision-map.py")
SCORE_TOOL = os.path.join(COPIES, "score", "design_score.py")
SUITES = os.environ.get("OVATION_DESIGN_SCORE_SUITES") or os.path.join(REPO, "OvationHostedTests")
SUITE_LIB = os.path.join(REPO, "scripts", "lib", "design-score-suite.sh")
DRAWING = os.environ.get("OVATION_INVOICE_DRAWING") or os.path.join(
    REPO, "OvationHostedTests", "DesignScore", "InvoiceScreen", "drawing.js")
DRAWING_STYLES = os.environ.get("OVATION_INVOICE_DRAWING_STYLES") or os.path.join(
    os.path.dirname(DRAWING), "drawing.css")
DRAWING_RULES = (os.environ.get("OVATION_INVOICE_DRAWING_RULES") or os.path.join(
    REPO, "docs", "design", "rules", "hours-figure.js")).split(os.pathsep)
SETTLE = "OvationHostedTests/DesignScore/InvoiceScreen/settle.py"
SETTLE_TOOL = os.environ.get("OVATION_INVOICE_SETTLE") or os.path.join(REPO, SETTLE)
REMAKE = "Remake it with python3 %s <its settled.json> <a new file>, then copy that file in" % SETTLE
DRAWING_NAME = "InvoiceDrawing"
POSITIONS = os.environ.get("OVATION_INVOICE_PDF_POSITIONS") or os.path.join(
    REPO, "OvationTests", "Fixtures", "invoice-pdf-positions.json")
POSITION_PAGES = (os.environ.get("OVATION_INVOICE_PDF_DESIGNS") or os.pathsep.join(
    [os.path.join(REPO, "docs", "design", "invoice-pdf.html"),
     os.path.join(REPO, "docs", "design", "settled", "edit-and-resend.html")])).split(os.pathsep)
READ_POSITIONS = "node OvationTests/Fixtures/invoice-pdf-positions.mjs"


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


def score_problem(path):
    name = os.path.basename(path)
    with tempfile.TemporaryDirectory(prefix="ovation-settled-count-") as folder:
        with open(os.path.join(folder, "capture.json"), "w", encoding="utf-8") as handle:
            json.dump({"format": "design-capture", "version": 1, "designFile": os.path.abspath(path),
                       "frames": []}, handle)
        done = subprocess.run([sys.executable, SCORE_TOOL, "score", folder],
                              capture_output=True, text=True, errors="replace")
        try:
            with open(os.path.join(folder, "score.json"), encoding="utf-8") as handle:
                score = json.load(handle)
            counted, rows = score["decisions"]["of"], score["decisions"]["rows"]
            resting = ["%s %s" % (row["id"], row["status"]) for row in rows]
        except (OSError, ValueError, KeyError, TypeError) as error:
            raise ToolFault("design_score.py exited %d on %s and left no count of its decisions (%s): %s"
                            % (done.returncode, name, type(error).__name__,
                               (done.stderr or done.stdout).strip()[:300]))
    if not resting:
        said = "; ".join(str(why) for why in score.get("unmeasured") or []).replace(os.path.abspath(path), name)
        if not said:
            raise ToolFault("design_score.py read no decision from %s and gave no reason" % name)
        return "its score cannot be read: %s" % said[:300], []
    if type(counted) is not int or counted < 0:
        raise ToolFault("design_score.py counted %r decisions to check in %s" % (counted, name))
    unread = [row for row in resting if row.endswith(" unreadable")]
    if unread:
        return ("its score can never reach a verdict, since the score cannot tell how a decision is "
                "checked. Give its \"verify\" as check, picture or elsewhere, with \"provenBy\" beside "
                "elsewhere"), unread
    if counted:
        return None
    return ("its score has nothing to check, since every decision rests on the picture, is proven "
            "elsewhere or is excepted, so the score can never reach a verdict. Give it a decision "
            "checked against the built screen"), resting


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


def invoice_drawing():
    texts = []
    for path in [DRAWING, DRAWING_STYLES] + DRAWING_RULES:
        if not os.path.isfile(path):
            raise ToolFault("the invoice screen's drawing, its styles or a rule it reads is not at "
                            "%s, so no settled design could be held to it" % shown(path))
        with open(path, encoding="utf-8") as handle:
            texts.append(handle.read())
    parts = sorted(set(re.findall(r'\bpart\(\s*"[a-z0-9]+"\s*,\s*"([a-z][a-z0-9-]*)"', texts[0])))
    if DRAWING_NAME not in texts[0] or not parts:
        raise ToolFault("%s names no part of the invoice screen (no part(\"div\", \"<name>\") call "
                        "under %s), so no design drawing one itself could be refused"
                        % (shown(DRAWING), DRAWING_NAME))
    return texts[0], texts[1:], parts, made_from_now()


def made_from_now():
    asked = dict(os.environ, OVATION_INVOICE_DRAWING=DRAWING, OVATION_INVOICE_DRAWING_STYLES=DRAWING_STYLES,
                 OVATION_INVOICE_DRAWING_RULES=os.pathsep.join(DRAWING_RULES))
    done = subprocess.run([sys.executable, SETTLE_TOOL, "--made-from"], env=asked,
                          capture_output=True, text=True, errors="replace")
    said = done.stdout.strip()
    if done.returncode != 0 or not re.fullmatch(r"var [A-Za-z]+ = \{[^;{}]*\};", said):
        raise ToolFault("%s --made-from exited %d and gave no record of what a design of the "
                        "invoice screen is made from now: %s"
                        % (shown(SETTLE_TOOL), done.returncode, (said or done.stderr.strip())[:300]))
    return said


UNQUOTE = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f"}


def unquoted(text):
    def one(match):
        code = match.group(1)
        if code[0] == "u" and len(code) == 5:
            return chr(int(code[1:], 16))
        return UNQUOTE.get(code, code)
    return re.sub(r"\\(u[0-9a-fA-F]{4}|.)", one, text, flags=re.S)


def drawing_problem(path, drawing, shipped, parts, now):
    with open(path, encoding="utf-8", errors="replace") as handle:
        page = unquoted(handle.read())
    held = False
    if DRAWING_NAME in page:
        recorded = re.findall(re.escape(now.split("{", 1)[0]) + r"\{[^;{}]*\};", page)
        if not recorded:
            return ("it does not record the invoice drawing it was made from, as every design "
                    "%s writes does, so nothing says it was made from %s, its styles in %s and "
                    "the rules it reads as they are now. %s"
                    % (SETTLE, shown(DRAWING), shown(DRAWING_STYLES), REMAKE)), False
        if any(record != now for record in recorded):
            return ("it was made from an older invoice drawing: %s, its styles in %s or a rule it "
                    "reads has changed since. %s" % (shown(DRAWING), shown(DRAWING_STYLES), REMAKE)), False
        held = drawing in page and all(text in page for text in shipped)
        if not held:
            return ("it records the invoice drawing as it is now and does not hold the text of "
                    "%s, of its styles in %s or of a rule it reads. %s"
                    % (shown(DRAWING), shown(DRAWING_STYLES), REMAKE)), False
    drawn = set()
    for run in re.findall(r"""["']([A-Za-z0-9_ -]+)["']""", page.replace(drawing, "")):
        drawn.update(name for name in run.split() if name in parts)
    if drawn:
        return ("it draws the invoice screen itself (%s), in its own builder or its captured "
                "page. A design that shows the invoice screen draws it with %s, composed in by "
                "%s, so one drawing carries every decision"
                % (", ".join(sorted(drawn)), shown(DRAWING), SETTLE)), held
    return None, held


def requirement_problems(pages):
    sys.path.insert(0, COPIES)
    from design_file import find_blocks
    return settled_requirements.judge(
        [(name, os.path.join(ROOT, name)) for name in pages], PRD, KNOWN_DIFFERENCES, find_blocks)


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


def position_fingerprint(path):
    """The fingerprint invoice-pdf-positions.mjs records for a page, and InvoicePDFPositionTests compares."""
    with open(path, encoding="utf-8", newline="") as handle:
        drawn = re.sub(r'<section class="record">[\s\S]*?</section>', "", handle.read())
    return hashlib.sha256(drawn.encode("utf-8")).hexdigest()


def remade_since_measured():
    try:
        with open(POSITIONS, encoding="utf-8") as handle:
            measured = json.load(handle)
        recorded = [measured[key] for key in ("design", "correctedDesign")]
    except (ValueError, KeyError, TypeError) as error:
        raise ToolFault("%s does not name the pages it was read from (%s: %s)"
                        % (shown(POSITIONS), type(error).__name__, error))
    return [page for page, was in zip(POSITION_PAGES, recorded) if position_fingerprint(page) != was]


def check_positions():
    remade = remade_since_measured()
    for page in remade:
        print("REFUSED: %s was made again since the invoice PDF's positions were read from it." % shown(page))
    if remade:
        print("InvoicePDFPositionTests would fail. Read the positions again and commit %s:\n  %s"
              % (shown(POSITIONS), READ_POSITIONS))
    return 1 if remade else 0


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
        drawing, shipped, parts, now = invoice_drawing() if pages else ("", [], [], "")
        from_drawing = 0
        for name in pages:
            path = os.path.join(ROOT, name)
            seal = seal_problem(path)
            if seal is not None:
                refused.append((name, "the seal does not hold: %s" % seal, []))
            mapped = map_problems(path)
            if mapped is not None:
                refused.append((name, mapped[0], mapped[1]))
            unscored = score_problem(path) if seal is None and mapped is None else None
            if unscored is not None:
                refused.append((name, unscored[0], unscored[1]))
            undrawn = suite_problem(name)
            if undrawn is not None:
                refused.append((name, undrawn, []))
            own, held = drawing_problem(path, drawing, shipped, parts, now)
            from_drawing += 1 if held and own is None else 0
            if own is not None:
                refused.append((name, own, []))
        differing, known = requirement_problems(pages)
        refused.extend(differing)
        for line in known:
            print(line)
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
              "an edit to the design. A design that shows the invoice screen is remade with "
              "%s in make-settled.py's place."
              % (len(refused), shown(ROOT), MAP_TOOL, SETTLE))
        return 1

    print("OK: %d settled design(s) under %s, each exactly as make-settled.py sealed it, "
          "with every decision owned, one or more left for its score to check, and a score "
          "suite drawing it; %d of them made from the "
          "invoice drawing, and no other draws the invoice screen."
          % (len(pages), shown(ROOT), from_drawing))
    return 0


def run():
    """main, with a file or folder the system will not hand over read as a fault here,
    so it never reaches the push gate as a refused design."""
    try:
        designs = main()
    except OSError as error:
        print("CHECK FAULT: %s" % error)
        print("Nothing was decided about the settled designs.")
        return 4
    try:
        return max(designs, check_positions())
    except (OSError, ToolFault) as fault:
        print("CHECK FAULT: %s" % fault)
        print("Nothing was decided about the invoice PDF's positions.")
        return 4


# An error nobody named is a fault here too, never python's own 1, which the
# push gate reads as a refused design (ovation#1294).
if __name__ == "__main__":
    try:
        sys.exit(run())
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
