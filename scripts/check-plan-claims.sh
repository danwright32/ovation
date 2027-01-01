#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Report which of the plan's claims about the sibling repositories have drifted.

    check-plan-claims.sh

ovation#16. `docs/IMPLEMENTATION-PLAN.md` is built almost entirely on measured
facts about two other repositories that change daily, and the last milestone it
describes is months away. Nothing re-checked any of it. A recorded fact about
something living OUTSIDE this repository has no action inside it to hang a
re-read on, so it goes stale invisibly and its silence reads as an assurance
(L175, L244, L210).

Measured in one session on 2026-09-05, eight of its claims had already drifted,
and the two expensive ones were the entire premise of three plan steps: the
installed Overture was said to LACK the version gate fix and to be an older
commit, and the installed Downbeat was said to emit a version 2 export. Acting
on either would have meant reinstalling two working apps for no reason.

IT REPORTS, IT DOES NOT EDIT. A claim that has drifted needs a person to decide
what the correction is: the plan may be wrong, or the sibling may have
regressed, and only a reader can tell which.

NOTHING IS DERIVED TWICE. The citations and the literals that anchor them are
read out of the plan itself rather than kept in a table beside it, because a
list maintained next to the thing it describes is the drift this exists to find
(L41, L96). Adding a citation to the plan therefore adds it to this check, and
there is no second file anybody can forget.

HOW A CLAIM IS ANCHORED. Each citation sits in a row that also QUOTES what the
plan says is there. Those quoted literals are the anchor: the line number alone
is worthless, since a sibling's file moves under it constantly, so what is
checked is whether the quoted thing is still in the file and WHERE it is now.

AN AMBIGUOUS PATH IS REFUSED rather than guessed. `run-tests.sh` exists in
Ovation and in Downbeat, `build-install.sh` in all three, and a checker that
picked one would report confidently about a file the plan was not talking about
(L237, L320). The plan is expected to write a path that names its repository.

Outcomes, one per citation, each said differently because they need different
work (L11):

    HELD        the quoted literal is still inside the lines the plan cites
    MOVED       still there, at a different line, which the report names
    UNANCHORED  nothing in the row could be found in the file, so this citation
                was not checked either way
    ABSENT      the file the plan cites does not exist
    SHORT       the file exists and is shorter than the line cited
    AMBIGUOUS   the path resolves in more than one repository

WHY MOVED IS REPORTED AND NOT REFUSED, which is the one judgement here worth
arguing about. These are OTHER repositories and they change daily: a line number
in them is out of date within the week, permanently, and a check that went red
for it would be a standing red, which makes every other failure in the same list
unreadable (L538). What the plan actually claims is the CONTENT, so the content
being there is the pass and the line having moved is information. `--strict`
refuses on it, for whoever is bringing the plan back into step.

WHY SHORT IN A SIBLING IS REPORTED THE SAME WAY, ovation#915. On 2026-12-12
Downbeat cut its CLAUDE.md to 146 lines, two plan rows cited lines 185 to 187,
and every Ovation push was refused from then on for a change nobody here made.
A sibling cutting a file is the plan being out of date, exactly as a moved line
is, so it is reported on every run and refused only under `--strict`. A file of
THIS repository shorter than the line the plan cites still refuses: that one a
push here can have caused, and can fix.

WHY UNANCHORED IS REPORTED AND NOT REFUSED EITHER, and this was measured rather
than reasoned: the plan quotes what is NOT there as often as what is. Row 41
quotes `dirtyFiles` and `signingIdentity` precisely to say Overture's installer
writes neither. So "none of the plan's literals is in the file" is the CORRECT
answer for such a row, and calling it a failure would refuse the plan for being
accurate. It is counted instead, so a row nothing can check is visible rather
than passing as health (L98).

Exit codes:

    0  every citation was checked and none is absent, ambiguous or past the end
       of a file of this repository
    1  refused, under one of two verdicts. DRIFTED: a citation is absent,
       ambiguous or past the end of a file of this repository, a field claim is
       derivable or uncarried, a cited commit is not on its main, the install
       check refused, the export disagrees with the plan, or --strict and
       something moved or a sibling's file is short. INCOMPLETE:
       nothing drifted, but the install check could not measure, so what it
       covers went unchecked
    2  nothing could be compared, which is not a pass
    3  a sibling repository is not on this machine, so most of the plan's
       claims could not be looked at either way
    4  this check stopped on an error it did not expect, so nothing was decided

IT NEVER PRINTS A SOURCE LINE. It prints paths, line numbers and the plan's own
quoted literals, which are already in a committed document here. The sibling
files carry comments, and a comment beside a booking is exactly where a client
name would sit (L222, docs/PRIVACY-FLOOR.md).

AND THREE MORE KINDS OF CLAIM, each checked where it can be and DELEGATED where
another script already answers it, rather than implemented twice (L370).

    COMMITS       every sibling commit the plan names, asserted to still be an
                  ancestor of that sibling's main. A hex string no checkout
                  knows is reported and not refused: the plan names one such
                  commit on purpose, a branch HEAD it records as a moment in
                  time and says explicitly is "not knowable in advance".

    INSTALLS      what is installed on this machine, by running
                  `scripts/check-sibling-installs.sh` and carrying its verdict.
                  Those two claims were the expensive ones: acting on them when
                  they had drifted would have meant reinstalling two working
                  apps.

    THE EXPORT    the version and the booking count the plan asserts about
                  snapshot 2, read out of the plan's own sentence and compared
                  with the custody file through `measure-booking-export.py`.

    FIELDS        what the record (the PRD, this plan and the design README)
                  says the export does and does not carry, against Downbeat's
                  `Integration/OvertureExport/CONTRACT.md`, the custody snapshot
                  and the live export (ovation#215). The PRD said the export had
                  no field for a client's tax status while the contract declared
                  `isTaxExempt` and the export carried it on 6 of 31 clients. A
                  claim that something is ABSENT never fails on its own, so this
                  is the one kind that exists to fail when a figure the record
                  calls impossible becomes derivable (L460, L182).

                    FIELDS      the claim holds against every source read
                    DERIVABLE   the record says a field is absent and a source
                                declares or carries one, which REFUSES
                    UNCARRIED   the record says a backticked field is carried
                                and no source has it, which REFUSES
                    UNPARSED    the subject names no field ("no field for it"),
                                reported and not checked either way

                  A claim is a sentence naming an export and saying it carries
                  nothing about a thing, no field for it, or no such thing, or
                  that it carries a backticked field. So the record is corrected
                  IN PLACE: a note restating the false sentence in order to say
                  it was false is read as the sentence, which is the point,
                  because a correction standing over a contradicting body is
                  read as the body.

WHAT IT DELIBERATELY DOES NOT DO, said rather than left to be assumed from its
name (L400). It does not map the plan's numbered sub-steps to filed issues.
That is the fifth thing ovation#16 asks for and it is a different job: the
plan's numbering and the tracker are two vocabularies, Phase 0's scope is
frozen, and a coverage report full of legitimately unissued sub-steps is one
nobody reads. It is scripts/check-plan-issues.sh (ovation#180), a sibling rather
than a section here because it asks GitHub, and this check runs in the push gate,
where a network lookup would refuse every push from a machine without one.

Seams: OVATION_PLAN, OVATION_SIBLING_ROOT, OVATION_SIBLING_INSTALL_CHECK,
OVATION_BOOKING_EXPORT, OVATION_EXPORT_RECORDS (records, joined by the path
separator), OVATION_LIVE_EXPORT.
"""
import json
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
THIS_REPOSITORY = "Ovation"
PLAN = os.environ.get("OVATION_PLAN") or os.path.join(REPO, "docs", "IMPLEMENTATION-PLAN.md")

# Where the sibling checkouts live. One variable moves the whole estate for a
# test, so no case here has to reach the real ones (L2).
#
# OTHERWISE IT IS ASKED OF `scripts/lib/repo-git.sh`, the one place this is
# worked out (ovation#314). It used to be the parent of this checkout, which from
# a worktree is the worktrees folder: the siblings were never found, this check
# answered CANNOT MEASURE, and the gate lets that through, so on nearly every
# push the plan went unchecked (L668). The library is run through bash rather
# than restated here, because a second implementation in a second language is
# two things doing one job (L263).
def sibling_root():
    """The folder holding Ovation's primary checkout, or None and why not."""
    library = os.path.join(REPO, "scripts", "lib", "repo-git.sh")
    if not os.path.isfile(library):
        print("REFUSED: %s is missing, so the plan was not checked." % library, file=sys.stderr)
        sys.exit(70)
    done = subprocess.run(["bash", "-c", '. "$1" && sibling_root "$2"', "sibling_root",
                           library, REPO], capture_output=True, text=True)
    answer = done.stdout.strip()
    if done.returncode != 0 or not answer:
        return None, done.stderr.strip() or "the library printed nothing and exited %d" % done.returncode
    return answer, None


if os.environ.get("OVATION_SIBLING_ROOT"):
    SIBLING_ROOT, SIBLING_ROOT_REFUSAL = os.environ["OVATION_SIBLING_ROOT"], None
else:
    SIBLING_ROOT, SIBLING_ROOT_REFUSAL = sibling_root()

CITATION = re.compile(r'`([A-Za-z0-9_./-]+\.(?:swift|sh|py|json|yml|md)):([0-9]+)(?:-([0-9]+))?')
QUOTED = re.compile(r'`([^`\n]{2,90})`')
# A literal worth anchoring on. The plan's rows also quote shell commands and
# prose in backticks, and neither is a thing to look for inside a file, so what
# is taken is anything that is not itself a citation and not a command line.
NOT_A_LITERAL = re.compile(r"^(?:grep|ls|find|git|rg|cat|sed|awk|xcodebuild|bash|python3?)\b")

SKIP_DIRS = {".git", "build", ".build", "DerivedData", "node_modules", ".swiftpm"}

# A commit the plan names. Eight hex characters is how this estate writes them.
COMMIT = re.compile(r"`([0-9a-f]{8}(?:[0-9a-f]{32})?)`")
# The plan's assertion about SNAPSHOT 2, in its own words. It is scoped to the
# sentence that names that snapshot, because the plan states a version and a
# booking count for snapshot 1 as well and taking the first match compared the
# v3 custody file against snapshot 1's "version 2, 20 bookings" and reported a
# healthy export as drift.
EXPORT_CLAIM = re.compile(r"version (\d+), (\d+) bookings")
EXPORT_SUBJECT = "snapshot 2"

# THE FIFTH KIND, ovation#215. A sentence naming an export and saying it carries
# nothing about a thing, no field for it, or no such thing, is a claim that the
# thing cannot be re-derived from it; one saying it carries a backticked field is
# the opposite claim. A sentence naming ANOTHER export is not about Downbeat's:
# the record says "the FreshBooks export carries no payment amounts" and means it.
# NOT INSIDE A NAME. `measure-booking-export.py` contains the word, and read as
# one it made every sentence citing that script a claim about the export.
EXPORT_WORD = re.compile(r"(?<![-/\w])export\b", re.I)
OTHER_EXPORTS = re.compile(r"FreshBooks|QuickBooks|year end|accountant|\bCSV", re.I)
# SINGULAR VERBS ONLY, because the export is one file. Measured on the real
# record: PRD 5b says "Measured against the live export, 25 of 31 clients carry
# no tax status", which names an export and is a count of CLIENTS, and taking
# "carry" read it as a claim that the export has no tax field.
LACKS = re.compile(r"\b(?:carries|has|holds)\s+(?:nothing about|no field for|no)"
                   r"\s+([^.,;:()]+?)(?=\s+(?:at all|and|or|so|which|because|but|since|while)\b|[.,;:()]|$)",
                   re.I)
CARRIES = re.compile(r"\b(?:carries|holds)\s+(`[A-Za-z][A-Za-z0-9]*`)")
# Words that say what KIND of thing is missing rather than which thing, so a
# subject of "a tax status" is matched on tax alone.
GENERIC_WORDS = {"field", "status", "value", "record", "data", "information",
                 "amount", "figure", "the", "any", "all", "its", "their", "either",
                 "them", "one", "this", "that", "such", "kind"}
IDENTIFIER = re.compile(r"^[A-Za-z][A-Za-z0-9]{0,39}$")
CONTRACT_PATH = "Downbeat/Integration/OvertureExport/CONTRACT.md"


def repositories():
    """The checkouts this plan talks about, by name."""
    found = {}
    for name in ("Ovation", "Downbeat", "Overture"):
        own = name == THIS_REPOSITORY and not os.environ.get("OVATION_SIBLING_ROOT")
        at = REPO if own else os.path.join(SIBLING_ROOT, name)
        if os.path.isdir(at):
            found[name] = at
    return found


def index(root):
    """Every file under a checkout, by basename, ignoring build output."""
    by_name = {}
    for here, directories, files in os.walk(root):
        # A FOLDER CARRYING ITS OWN `.git` IS ANOTHER CHECKOUT, not part of this
        # one: an agent's worktree under Overture/.claude/worktrees held a second
        # copy of every Overture file on 2026-10-01, and every Overture citation
        # was refused as ambiguous (L234). A plain second copy has no `.git` and
        # is still a real ambiguity, so only a checkout is left out.
        directories[:] = [d for d in directories if d not in SKIP_DIRS
                          and not os.path.exists(os.path.join(here, d, ".git"))]
        for name in files:
            by_name.setdefault(name, []).append(os.path.join(here, name))
    return by_name


def resolve(path, repos, indexes):
    """(repo, absolute path) for a cited path, or a refusal.

    THE PLAN'S PATHS ARE SHORT FORMS, and that is measured rather than assumed:
    it writes `Downbeat/DownbeatApp.swift` where the file is at
    `Downbeat/Downbeat/DownbeatApp.swift`, because Downbeat's app sources sit two
    levels down. So the tail of the cited path is matched against the real tree
    rather than joined to a root.
    """
    wanted = path.split("/")
    # A PATH THAT NAMES ITS REPOSITORY IS RESOLVED THERE AND NOWHERE ELSE. The
    # plan writes `Downbeat/CLAUDE.md` for a file at that checkout's root and
    # `mac/...` for one inside Overture's, so the first segment is often the
    # answer to which repository this is. Without this, `Downbeat/CLAUDE.md`
    # matched Overture's CLAUDE.md too, by basename, and was reported ambiguous
    # while the plan had already said which.
    inside = dict(repos)
    if len(wanted) > 1:
        for name in repos:
            if wanted[0].lower() == name.lower():
                inside = {name: repos[name]}
                wanted = wanted[1:]
                break
    hits = []
    for name, root in inside.items():
        for candidate in indexes[name].get(wanted[-1], []):
            relative = os.path.relpath(candidate, root).split("/")
            if relative[-len(wanted):] == wanted or wanted[-1] == relative[-1]:
                hits.append((name, candidate, relative[-len(wanted):] == wanted))
    exact = [h for h in hits if h[2]]
    if exact:
        hits = exact
    seen = {(name, at) for name, at, _ in hits}
    if not seen:
        return None, "ABSENT"
    if len({name for name, _ in seen}) > 1:
        return sorted({name for name, _ in seen}), "AMBIGUOUS"
    if len(seen) > 1:
        return sorted(at for _, at in seen), "AMBIGUOUS"
    name, at = next(iter(seen))
    return (name, at), None


def literals(row):
    out = []
    for found in QUOTED.finditer(row):
        said = found.group(1)
        if CITATION.match("`" + said):
            continue
        if NOT_A_LITERAL.match(said.strip()):
            continue
        out.append(said)
    return out


def paragraphs(text):
    """(paragraph text, first line number, line start offsets) per paragraph.

    THE DESIGN RECORD IS HARD WRAPPED and the PRD is one line per requirement, so
    a sentence is read across the lines of its paragraph rather than line by line.
    The false sentence ovation#215 would have caught in docs/design/README.md
    starts on one line and names its subject on the next."""
    out, lines, first = [], [], None
    for number, line in enumerate(text.split("\n") + [""], 1):
        if line.strip():
            if first is None:
                first = number
            lines.append(line.strip())
            continue
        if lines:
            starts, joined = [], ""
            for piece in lines:
                starts.append(len(joined))
                joined += piece + " "
            out.append((joined, first, starts))
        lines, first = [], None
    return out


def words_of(text):
    """The significant words of a subject or a key, lower cased and singular.

    A KEY IS SPLIT INTO ITS OWN WORDS, so `isTaxExempt` is is, tax and exempt,
    and a subject matches only WHOLE words of it. Matching letters would read
    "tax" inside `syntaxNote` and refuse a record for being right (L104)."""
    found = re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])", text)
    out = set()
    for word in found:
        word = word.lower()
        # "status" is not a plural, and made singular it became "statu", which
        # no key ever holds, so every claim about a tax status matched nothing.
        if len(word) > 3 and word.endswith("s") and not word.endswith(("ss", "us")):
            word = word[:-1]
        if len(word) >= 3 and word not in GENERIC_WORDS:
            out.add(word)
    return out


def keys_in(value, into):
    """Every object key anywhere in a parsed export. Keys only, never a value."""
    if isinstance(value, dict):
        for key, inner in value.items():
            into.add(key)
            keys_in(inner, into)
    elif isinstance(value, list):
        for inner in value:
            keys_in(inner, into)
    return into


def fields_claims(repos, indexes, custody_export):
    """The fifth kind: what the record says the Downbeat export does and does
    not carry, against Downbeat's contract and against real exports.

    Returns (refusals, claims found). Prints one line per claim."""
    records = os.environ.get("OVATION_EXPORT_RECORDS")
    records = records.split(os.pathsep) if records else [
        os.path.join(REPO, "PRD.md"), PLAN, os.path.join(REPO, "docs", "design", "README.md")]

    found = []
    for path in records:
        if not os.path.isfile(path):
            print("  FIELDS     CANNOT MEASURE: no record at %s, so what it says the "
                  "export carries was not read" % path)
            continue
        shown = os.path.relpath(path, REPO)
        if shown.startswith(".."):
            shown = os.path.basename(path)
        text = open(path, encoding="utf-8", errors="replace").read()
        for joined, first, starts in paragraphs(text):
            for sentence in re.finditer(r"[^.!?]+(?:[.!?]+|$)", joined):
                said = sentence.group(0)
                mention = EXPORT_WORD.search(said)
                if not mention or OTHER_EXPORTS.search(said):
                    continue
                after = said[mention.end():]
                offset = sentence.start() + mention.end()
                for kind, pattern in (("lacks", LACKS), ("carries", CARRIES)):
                    for match in pattern.finditer(after):
                        at = offset + match.start()
                        line = first + max(i for i, s in enumerate(starts) if s <= at)
                        subject = match.group(match.lastindex)
                        found.append((shown, line, kind, subject))

    if not found:
        return 0, 0

    # THE SOURCES. The contract is what Downbeat PROMISES and the exports are
    # what it WROTE, and either one carrying a field makes an absence claim
    # false: an optional field the contract has not caught up with is still in
    # the file (ovation#215).
    sources, unread = [], []
    where, refusal = resolve(CONTRACT_PATH, {"Downbeat": repos["Downbeat"]},
                             {"Downbeat": indexes["Downbeat"]})
    if refusal:
        unread.append("the contract (%s)" % refusal.lower())
    else:
        declared = {}
        for number, line in enumerate(open(where[1], encoding="utf-8",
                                           errors="replace").read().split("\n"), 1):
            for ident in re.findall(r"`([A-Za-z][A-Za-z0-9]*)`", line):
                declared.setdefault(ident, number)
        label = os.path.relpath(where[1], repos["Downbeat"])
        sources.append(({k: "declared at %s:%d" % (label, n) for k, n in declared.items()}))
    live = os.environ.get("OVATION_LIVE_EXPORT") or os.path.expanduser(
        "~/Library/Application Support/Overture/downbeat-export.json")
    for name, path in (("the custody snapshot", custody_export), ("the live export", live)):
        if not os.path.isfile(path):
            unread.append("%s (absent)" % name)
            continue
        try:
            keys = keys_in(json.load(open(path, encoding="utf-8")), set())
        except (ValueError, OSError) as err:
            unread.append("%s (%s)" % (name, type(err).__name__))
            continue
        sources.append({k: "carried in %s" % name for k in keys})

    if not sources:
        print("  FIELDS     CANNOT MEASURE: the record makes %d claim(s) about what the "
              "export carries, and no source could be read: %s. Nothing was "
              "compared, so none of them holds either way" % (len(found), "; ".join(unread)))
        return 0, len(found)

    bad = 0
    tail = "; not read: %s" % "; ".join(unread) if unread else ""
    for shown, line, kind, subject in found:
        ident = re.fullmatch(r"\s*`([A-Za-z][A-Za-z0-9]*)`\s*", subject)
        wanted = None if ident else words_of(subject)
        if not ident and not wanted:
            print("  UNPARSED   %s:%d  an export claim whose subject names no field, "
                  "so it was not checked either way" % (shown, line))
            continue
        carriers = {}
        for source in sources:
            for key, how in source.items():
                if not IDENTIFIER.match(key):
                    continue
                if (ident and key == ident.group(1)) or (wanted and wanted <= words_of(key)):
                    carriers.setdefault(key, []).append(how)
        said = " and ".join("`%s` %s" % (k, ", ".join(v)) for k, v in sorted(carriers.items()))
        if kind == "lacks" and carriers:
            bad += 1
            print("  DERIVABLE  %s:%d  says an export carries no such field, and %s. "
                  "The figure can be re-derived, so the record is corrected in place; "
                  "if the sentence means another export, it must name that export"
                  % (shown, line, said))
        elif kind == "lacks":
            print("  FIELDS     %s:%d  no source carries a field matching the claim, as "
                  "stated%s" % (shown, line, tail))
        elif carriers:
            print("  FIELDS     %s:%d  %s, as stated" % (shown, line, said))
        else:
            bad += 1
            print("  UNCARRIED  %s:%d  says the export carries `%s`, and no source "
                  "declares or carries it%s" % (shown, line, ident.group(1), tail))
    return bad, len(found)


def main(argv=()):
    strict = "--strict" in argv
    if not os.path.isfile(PLAN):
        print("CANNOT MEASURE: no plan at %s, so no claim was checked." % PLAN)
        return 2
    if SIBLING_ROOT is None:
        # Its own sentence, because "the siblings are not in that folder" and "no
        # folder could be worked out at all" need different remedies (L11). Still
        # exit 3: a copy with no primary checkout has nothing to stand beside,
        # which is a sibling not on this machine as far as the gate is concerned.
        print("CANNOT MEASURE: where Downbeat and Overture live could not be worked "
              "out, so no claim this plan makes about them was looked at: %s. Set "
              "OVATION_SIBLING_ROOT to the folder holding them." % SIBLING_ROOT_REFUSAL)
        return 3
    repos = repositories()
    if "Downbeat" not in repos or "Overture" not in repos:
        missing = [n for n in ("Downbeat", "Overture") if n not in repos]
        print("CANNOT MEASURE: %s is not under %s, so almost every claim this "
              "plan makes could not be looked at either way. That is not a pass: "
              "a checker reporting green because it found nothing to check is "
              "worse than no checker, because the green is read as confirmation."
              % (" and ".join(missing), SIBLING_ROOT))
        return 3
    indexes = {name: index(root) for name, root in repos.items()}

    rows = open(PLAN, encoding="utf-8").read().split("\n")
    claims = []
    for number, row in enumerate(rows, 1):
        found = list(CITATION.finditer(row))
        if not found:
            continue
        anchors = literals(row)
        for match in found:
            # A RANGE IS A RANGE. The plan cites `:92-99` far more often than a
            # single line, and reading only the first number reported a claim as
            # having moved seven lines when the thing it quotes sits INSIDE the
            # range it gives.
            claims.append((number, match.group(1), int(match.group(2)),
                           int(match.group(3) or match.group(2)), anchors))
    # A PLAN THAT CITES NO FILE IS NOT NECESSARILY A PLAN THAT CLAIMS NOTHING.
    # It can still name commits and still assert what the export holds, and an
    # early refusal here skipped both: the suite caught it by staging a plan
    # whose only claim was about the export and getting "cannot measure" (L530).
    # The refusal is made at the END instead, over everything that was asked.

    verdicts = {}
    short_in_a_sibling = 0
    for plan_line, path, cited, cited_to, anchors in claims:
        where, refusal = resolve(path, repos, indexes)
        if refusal == "ABSENT":
            verdicts.setdefault("ABSENT", []).append(
                (plan_line, path, cited, "no file of that name in any checkout"))
            continue
        if refusal == "AMBIGUOUS":
            verdicts.setdefault("AMBIGUOUS", []).append(
                (plan_line, path, cited,
                 "resolves in %s, so the plan must write a path that names one"
                 % ", ".join(str(w) for w in where)))
            continue
        name, at = where
        lines = open(at, encoding="utf-8", errors="replace").read().split("\n")
        if cited > len(lines):
            verdicts.setdefault("SHORT", []).append(
                (plan_line, path, cited,
                 "%s has %d line(s)" % (name, len(lines))))
            short_in_a_sibling += name != THIS_REPOSITORY
            continue
        # THE NEAREST OCCURRENCE, NOT THE FIRST. A symbol usually appears in the
        # comment above its declaration as well as in the declaration, and
        # taking the first match reported `CommitOrchestrator.swift:14` as
        # having moved to line 8 when the declaration is still at 14 and line 8
        # is the comment that introduces it (L237).
        present = {}
        for anchor in anchors:
            where = [n for n, line in enumerate(lines, 1) if anchor in line]
            if not where:
                # A SWIFT SIGNATURE IS QUOTED IN SHORTHAND. The plan writes
                # `labelIds(of:)` where the source says `labelIds(of message:`,
                # which is how Swift is talked about and is not a literal
                # anywhere. So a literal that is not found whole is retried as
                # the CALL it names: the identifier before its first bracket,
                # followed by that bracket. It reported `ReplyDetection.swift:114`
                # as having moved 19 lines when the function is exactly where the
                # plan says.
                #
                # ONLY WHERE THE LITERAL IS A CALL, and this is the second time
                # that mattered. A looser fallback on the first word matched
                # `Overture` in a comment for the quoted `Overture.store`, which
                # is a claim about a DIFFERENT file entirely, and reported a
                # correct citation as moved (L237).
                call = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*\(", anchor)
                if call and len(call.group(1)) >= 4:
                    needle = call.group(1) + "("
                    where = [n for n, line in enumerate(lines, 1)
                             if needle in line.replace(" (", "(")]
            if where:
                present[anchor] = min(where, key=lambda n: abs(n - cited))
        if not anchors:
            verdicts.setdefault("UNANCHORED", []).append(
                (plan_line, path, cited,
                 "the plan's row quotes nothing to look for, so the line number "
                 "is the only claim and a line number alone cannot be checked"))
            continue
        if not present:
            verdicts.setdefault("UNANCHORED", []).append(
                (plan_line, path, cited,
                 "%s is there and none of the %d literal(s) this row quotes is "
                 "in it, which is the right answer for a row that quotes what is "
                 "ABSENT. Nothing about this citation was checked either way"
                 % (name, len(anchors))))
            continue
        def distance(n):
            if cited <= n <= cited_to:
                return 0
            return min(abs(n - cited), abs(n - cited_to))

        nearest = min(present.values(), key=distance)
        if distance(nearest) <= 3:
            verdicts.setdefault("HELD", []).append((plan_line, path, cited, name))
        else:
            verdicts.setdefault("MOVED", []).append(
                (plan_line, path, cited,
                 "now at line %d in %s, %+d" % (nearest, name, nearest - cited)))

    # ----------------------------------------------------------------- commits
    named = {}
    for number, row in enumerate(rows, 1):
        for found in COMMIT.finditer(row):
            named.setdefault(found.group(1), number)
    commits_bad = 0
    for sha, plan_line in sorted(named.items(), key=lambda kv: kv[1]):
        homes = []
        for name, root in repos.items():
            if subprocess.run(["git", "-C", root, "cat-file", "-e", sha + "^{commit}"],
                              capture_output=True).returncode == 0:
                homes.append((name, root))
        if not homes:
            print("  UNPLACED   plan:%d  commit %s is in no checkout here, so its "
                  "ancestry could not be looked at either way" % (plan_line, sha))
            continue
        for name, root in homes:
            ancestor = subprocess.run(
                ["git", "-C", root, "merge-base", "--is-ancestor", sha, "main"],
                capture_output=True).returncode == 0
            if ancestor:
                print("  ANCESTOR   plan:%d  commit %s is on %s's main"
                      % (plan_line, sha, name))
            else:
                commits_bad += 1
                print("  UNMERGED   plan:%d  commit %s is in %s and is NOT an "
                      "ancestor of its main" % (plan_line, sha, name))

    # ---------------------------------------------------------------- installs
    installs = os.environ.get("OVATION_SIBLING_INSTALL_CHECK") or os.path.join(
        REPO, "scripts", "check-sibling-installs.sh")
    installs_bad, installs_why = 0, ""
    if os.path.isfile(installs):
        done = subprocess.run(["bash", installs], capture_output=True, text=True)
        said = [l.strip() for l in (done.stdout + done.stderr).strip().splitlines()]
        # ITS VERDICT LINE, not its last line. The last line is the second half
        # of a wrapped sentence, and a report that prints "and the Downbeat
        # export is version 3" without the PASS in front of it has dropped the
        # answer and kept the detail (L351).
        verdict = next((l for l in said
                        if l.split(":")[0] in ("PASS", "BLOCKED", "CANNOT MEASURE",
                                               "REFUSED", "FAIL")), None)
        print("  INSTALLS   %s" % (verdict or (said[-1] if said else "said nothing")))
        # A REFUSAL AND A MISSING MEASUREMENT ARE TOLD APART in the summary,
        # because only the first says something is wrong with an install
        # (L11, L260). The install check exits 1 to refuse and 2 when it could
        # not measure; anything else is read as not measured either.
        if done.returncode == 1:
            installs_bad, installs_why = 1, "refused"
        elif done.returncode != 0:
            installs_bad, installs_why = 1, "could not measure"
    else:
        print("  INSTALLS   CANNOT MEASURE: %s is not there, so what is actually "
              "installed was not looked at" % installs)
        installs_bad, installs_why = 1, "could not measure"

    # ------------------------------------------------------------------ export
    export_bad = 0
    export = os.environ.get("OVATION_BOOKING_EXPORT") or os.path.expanduser(
        "~/Library/Application Support/Ovation/custody/"
        "downbeat-export-v3-2026-09-05.json")
    stated = None
    for number, row in enumerate(rows, 1):
        if EXPORT_SUBJECT not in row.lower():
            continue
        found = EXPORT_CLAIM.search(row)
        if found:
            stated = (number, int(found.group(1)), int(found.group(2)))
            break
    if stated is None:
        print("  EXPORT     CANNOT MEASURE: the plan states no version and booking "
              "count for the export, so there was nothing to compare")
    elif not os.path.isfile(export):
        print("  EXPORT     CANNOT MEASURE: no custody export at that path, so the "
              "plan's stated version %d and %d booking(s) were not checked"
              % (stated[1], stated[2]))
    else:
        # AN UNREADABLE EXPORT IS ITS OWN OUTCOME. Handed a truncated or
        # half written file this raised a traceback and exited 1, which is the
        # code for "the plan has drifted": the one thing this script exists to
        # tell apart, reported as the other (L11). Found by a fixture that
        # happened to write invalid JSON.
        try:
            measured = json.load(open(export, encoding="utf-8"))
        except (ValueError, OSError) as err:
            print("  EXPORT     CANNOT MEASURE: the custody export could not be "
                  "read (%s), so the plan's stated version %d and %d booking(s) "
                  "were not checked against anything"
                  % (type(err).__name__, stated[1], stated[2]))
            measured = None
        if measured is None:
            version, bookings = None, None
        else:
            version = measured.get("version")
            bookings = len(measured.get("bookings") or [])
        if measured is None:
            pass
        elif (version, bookings) == (stated[1], stated[2]):
            print("  EXPORT     plan:%d  version %s and %d booking(s), as stated"
                  % (stated[0], version, bookings))
        else:
            export_bad = 1
            print("  EXPORT     plan:%d  the plan states version %d and %d "
                  "booking(s); the export is version %s with %d"
                  % (stated[0], stated[1], stated[2], version, bookings))

    fields_bad, field_claims = fields_claims(repos, indexes, export)

    order = ["ABSENT", "AMBIGUOUS", "SHORT", "MOVED", "UNANCHORED", "HELD"]
    for kind in order:
        for plan_line, path, cited, detail in verdicts.get(kind, []):
            if kind == "HELD":
                print("  HELD       plan:%d  %s:%d in %s" % (plan_line, path, cited, detail))
            else:
                print("  %-10s plan:%d  %s:%d  %s" % (kind, plan_line, path, cited, detail))

    missing = sum(len(verdicts.get(k, [])) for k in ("ABSENT", "AMBIGUOUS", "SHORT")) - short_in_a_sibling
    broken = missing + commits_bad + installs_bad + export_bad + fields_bad
    if not claims and not named and stated is None and not field_claims:
        print("CANNOT MEASURE: the plan cites no file, names no commit and states "
              "nothing about the export, so this compared nothing. A plan that "
              "stopped citing its sources and one whose sources all still agree "
              "must not report the same thing.")
        return 2
    moved = len(verdicts.get("MOVED", []))
    unanchored = len(verdicts.get("UNANCHORED", []))
    held = len(verdicts.get("HELD", []))
    elsewhere = moved + short_in_a_sibling
    refused = broken or (strict and elsewhere)
    # DRIFTED IS SAID ONLY OF A CLAIM THAT DRIFTED. An install check that could
    # not measure leaves part of the plan unchecked, so the run still refuses,
    # but nothing in it was found to have drifted and the verdict word must not
    # claim that it was (L11, L440).
    unmeasured_only = installs_why == "could not measure"
    drifted = broken - (installs_bad if unmeasured_only else 0) or (strict and elsewhere)
    verdict = "DRIFTED" if drifted else ("INCOMPLETE" if refused else "OK")
    print("%s: %d citation(s) checked. %d held where the plan says, %d moved, "
          "%d unanchored, %d past the end of a sibling's file, %d absent, ambiguous "
          "or past the end of a file of this repository."
          % (verdict, len(claims), held, moved, unanchored, short_in_a_sibling, missing))
    if commits_bad:
        print("%d cited commit(s) are not on their main, see the UNMERGED lines above."
              % commits_bad)
    if installs_bad:
        print("And the install check %s, see its INSTALLS line above." % installs_why)
    if export_bad:
        print("And the export disagrees with the plan, see its EXPORT line above.")
    if field_claims:
        print("%d claim(s) about the fields the export carries, %d refused as "
              "derivable or uncarried." % (field_claims, fields_bad))
    if drifted:
        print("The plan is corrected by a PERSON, not by this check: a claim that "
              "has drifted may mean the plan is wrong or the sibling has "
              "regressed, and only a reader can tell which.")
    if moved and not strict:
        print("A moved line is information rather than a fault: these are other "
              "repositories and they change daily. Run with --strict to refuse "
              "on it, which is what bringing the plan back into step wants.")
    if short_in_a_sibling and not strict:
        print("A sibling's file shorter than the line the plan cites is information "
              "rather than a fault, the way a moved line is: the sibling cut the file "
              "and the plan has not caught up. Run with --strict to refuse on it. A "
              "file of this repository shorter than the line cited still refuses.")
    if unanchored:
        print("An unanchored row quotes nothing that is IN the file it cites, "
              "which is correct for a row saying what is absent. Nothing about "
              "those citations was checked either way.")
    return 1 if refused else 0


# An error nobody named is not this check's finding: it answers 4, which the
# push gate reads as could not measure, never python's own 1 (ovation#1294).
if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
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
