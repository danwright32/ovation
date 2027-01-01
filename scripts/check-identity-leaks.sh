#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Refuse if a real client, venue or vendor identity appears anywhere in the tree.

ovation#5. The repository is PUBLIC for the whole build and Ovation's entire
subject matter is real people and real businesses.

THE DESIGN THIS DELIBERATELY DOES NOT COPY. The port source's guard reads its
needles from a machine local list. On this Mac that list did not exist, so it
reported `noList`, examined nothing, and a real venue name sat in four test files
the whole time (L217). Here the needles are DERIVED from the populations that
actually exist at this phase, and an empty derivation is a REFUSAL.

WHAT IT NEVER DOES: print a name. Its output goes into transcripts, terminal
scrollback and the end of turn review, by a route no file scanner inspects
(L222). Counts, paths and field names only. Anything that has to be read by eye,
Dan reads on his own screen.

IT WALKS THE DIRECTORY, not `git ls-files`. The highest risk content on this disk
is exactly what .gitignore excludes, and overture#3161 records the shape: an
ignore entry meaning "per machine" read by a guard as "do not look" (L250, L234).

MATCHING IS ON WORD BOUNDARIES, measured rather than assumed. A trial run over
this repository's six tracked files on 2026-09-05 matched exactly once: a six
character single word client display name that is also an ordinary English word,
inside a sentence about something else. A substring match over needles derived
from real business names WILL over match, and an over match reads exactly like
the feature working (L104). A multi word name is matched as a phrase, because
half a name is not the name.

IT ALSO READS WHAT A PUSH ADDS, when the push gate describes one (ovation#1275).
The folder shows only the newest state, so a name added in one commit and taken
out in the next passed here and was published in the earlier commit. Told which
refs a push sends, it reads what each added commit adds to a file, the name of
each file or folder it adds, each message, each author and committer line, and
the name of each branch or tag the push writes. The reasoning is beside the
code, under WHAT A PUSH ADDS.
"""
import csv
import hashlib
import json
import os
import pathlib
import re
import subprocess
import shutil
import sqlite3
import sys
import tempfile

EXPORT = os.environ.get("OVATION_GUARD_EXPORT",
                        os.path.expanduser("~/Library/Application Support/Overture/downbeat-export.json"))
CUSTODY = os.environ.get("OVATION_GUARD_CUSTODY_DIR",
                         os.path.expanduser("~/Library/Application Support/Ovation/custody"))
STORE = os.environ.get("OVATION_GUARD_STORE",
                       os.path.expanduser("~/Library/Application Support/Ovation/Ovation.store"))
QUEUE = os.environ.get("OVATION_GUARD_QUEUE_DIR",
                       os.path.expanduser("~/Library/Application Support/Ovation/booking-queue"))
# THE CUSTODY NOTE, which records every custody file wherever it lives, CSV files
# included (ovation#67). Read for its CSV entries: the JSON snapshots are found by
# listing the custody folder, and a CSV may live outside it (the Freshbooks file).
CUSTODY_NOTE = os.environ.get("OVATION_GUARD_CUSTODY_NOTE",
                              os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                                           "docs", "CUSTODY.md"))
SCAN_ROOT = os.environ.get("OVATION_GUARD_SCAN_ROOT",
                           os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# PRIVATE VALUES THAT ARE NOT IN ANY RECORD, CAUGHT BY FINGERPRINT (ovation#167).
#
# Every needle above is derived from client, venue and vendor records, and Dan is
# in none of them, so his own phone number sat in two committed design files of
# this public repository with nothing looking for it. The guard cannot carry the
# number to search for it, because the guard is published too, so the committed
# file holds a SHA-256 of the digits and the tree is searched for phone shaped
# runs of digits whose fingerprint matches.
#
# IT NEEDS NO LOCAL DATA, which is the difference that matters: the needles can
# only be derived on a machine holding Dan's records, while a fingerprint is
# checked on every machine, a CI runner included, and a hit refuses there too.
FINGERPRINTS = os.environ.get("OVATION_GUARD_FINGERPRINTS",
                              os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                                           "docs", "privacy-fingerprints.txt"))

# A North American number however it is spaced: an optional +1, three digits in
# optional brackets, three, four, separated by a space, dot or hyphen or nothing.
# Never inside a longer run of digits, so an order number or an identifier that
# happens to contain the same ten digits is not a phone number (L104).
PHONE_SHAPED = re.compile(r"(?<![0-9])(?:\+?1[\s.\-]?)?\(?[0-9]{3}\)?[\s.\-]?[0-9]{3}[\s.\-]?[0-9]{4}(?![0-9])")
FINGERPRINT_LINE = re.compile(r"^([0-9a-f]{64})(?:\s+.*)?$")

# Directories a recursive walk must never descend into, BY NAME. A nested
# checkout holds a full second copy of everything.
SKIP_DIRS = {".git", "worktrees", "node_modules", "DerivedData", "build", ".build"}

# Binary and generated shapes there is no point reading.
SKIP_SUFFIXES = (".png", ".jpg", ".jpeg", ".pdf", ".zip", ".store", ".xcuserstate")

# A PLACEHOLDER IS NOT AN IDENTITY.
#
# Found on the guard's first real run against Dan's data. It refused on PRD.md,
# twice on one line, and the needle was "TBD": one of the nineteen real bookings
# carries venueName "TBD" because its venue is not decided yet, and the PRD says
# TBD twice in ordinary prose meaning exactly that.
#
# This is the RULE rather than an exemption naming that file (L362). A
# placeholder is a value the data uses to mean "not set". It identifies nobody,
# it is by construction an ordinary word or abbreviation, and searching for it
# can only ever produce noise, in every file, for ever.
#
# Dropped needles are COUNTED AND REPORTED, so a run whose needle set was thinned
# by this cannot read as a run that searched for everything (L98).
PLACEHOLDERS = {
    "tbd", "t.b.d.", "tba", "n/a", "na", "none", "null", "nil", "unknown",
    "unnamed", "untitled", "test", "example", "placeholder", "-", "?", "??",
    "pending", "not set", "no venue", "to be decided", "to be confirmed",
}


def add_address(out, value):
    """An address, and the business name inside its domain."""
    value = (value or "").strip()
    if "@" not in value:
        return
    out.add(value)
    domain = value.split("@", 1)[1].strip()
    # The domain without its public suffix is the business name, and it is what
    # turns up in prose and in test fixtures.
    if domain:
        out.add(domain)


def add_client(out, client):
    """The identities one client object carries, wherever it came from.

    ONE FUNCTION FOR BOTH SHAPES. The export carries arrays of these and a
    handoff record carries one, and the FIELDS are the same because they are the
    same wire types (Downbeat's CONTRACT.md). Two readers picking their own
    fields would be one rule applied twice, and the copy that fell behind would
    be the one nobody was looking at (L370).
    """
    if not isinstance(client, dict):
        return
    name = (client.get("displayName") or "").strip()
    if name:
        out.add(name)
    for key in ("contractEmail", "email"):
        add_address(out, client.get(key))


def add_venue(out, venue):
    if not isinstance(venue, dict):
        return
    name = (venue.get("name") or "").strip()
    if name:
        out.add(name)


def add_booking(out, booking):
    if not isinstance(booking, dict):
        return
    for key in ("clientDisplayName", "venueName", "shootName"):
        value = (booking.get(key) or "").strip()
        if value:
            out.add(value)


def needles_from_export(path, source_name, problems):
    """Client, venue and booking identities out of one export shaped file."""
    out = set()
    if not os.path.exists(path):
        return out
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception as exc:
        # An unreadable source is its own outcome. It is NOT zero needles, and it
        # is NOT a pass: reporting either would let a source that silently stopped
        # being readable look like a source with nothing in it (L98, L11).
        problems.append("%s could not be read (%s)" % (source_name, type(exc).__name__))
        return out
    for client in data.get("clients", []) or []:
        add_client(out, client)
    for venue in data.get("venues", []) or []:
        add_venue(out, venue)
    for booking in data.get("bookings", []) or []:
        add_booking(out, booking)
    return out


def needles_from_queue(directory, source_name, problems):
    """Every queued booking handoff record (ovation#23, arrives with phase 6).

    Each file is ONE record rather than arrays, and it carries the client and
    venue as they were at commit, so it is a needle source in its own right: a
    client edited or removed in Downbeat since is still named here.

    A RECORD THAT CANNOT BE READ IS A PROBLEM, never a skipped file. A queue
    whose records stopped parsing would otherwise derive nothing while reading
    exactly like a queue that is empty (L98).
    """
    out = set()
    for name in sorted(os.listdir(directory)):
        if not name.endswith(".json"):
            continue
        try:
            with open(os.path.join(directory, name), encoding="utf-8") as fh:
                record = json.load(fh)
        except Exception as exc:
            problems.append("%s: a queued record could not be read (%s)"
                            % (source_name, type(exc).__name__))
            continue
        if not isinstance(record, dict):
            problems.append("%s: a queued record is not an object" % source_name)
            continue
        add_booking(out, record.get("booking"))
        add_client(out, record.get("client"))
        add_venue(out, record.get("venue"))
    return out


# The tables Core Data writes for Ovation's own entities, and the columns on them
# that hold an identity. Named rather than discovered, because taking every TEXT
# column would sweep up enum raw values and turn ordinary words into needles
# (L104). A schema that MOVES makes this wrong, so a store with none of these
# tables is a refusal rather than an empty derivation (L217).
STORE_COLUMNS = {
    "ZCLIENT": ("ZNAME",),
    "ZEXPENSE": ("ZVENDOR",),
}
STORE_ADDRESS_COLUMNS = {
    "ZCLIENT": ("ZEMAIL", "ZCONTRACTEMAIL"),
}


def needles_from_store(path, source_name, problems):
    """Client and vendor identities out of Ovation's own store (ovation#23).

    READ FROM A COPY, NEVER FROM THE LIVE FILES (ovation#276). This is Dan's live
    database and a guard must not be the thing that writes beside it. It used to
    open the store with `mode=ro`, and a read only connection to a store in WAL
    mode still rewrites the index file beside it: measured on the live store on
    2026-09-13, where every push touched live data and a concurrent run's live
    data check refused.

    So the store, its WAL and its index are copied into a temporary directory and
    only the COPY is opened, which may recover its WAL and rewrite its index as it
    likes. The WAL is copied too, because a change the app has not yet folded into
    the main file is still a name. SQLite's immutable flag would also write
    nothing, and it reads none of the WAL either (L215).

    A copy that fails is a problem, never an empty set, because an empty
    derivation from a store that exists reads exactly like a clean one (L98).
    """
    with tempfile.TemporaryDirectory(prefix="ovation-guard-store-") as scratch:
        copy = os.path.join(scratch, os.path.basename(path))
        try:
            for suffix in ("", "-wal", "-shm"):
                if suffix == "" or os.path.exists(path + suffix):
                    shutil.copyfile(path + suffix, copy + suffix)
        except Exception as exc:
            problems.append("%s could not be copied to be read (%s)"
                            % (source_name, type(exc).__name__))
            return set()
        return needles_from_store_copy(copy, source_name, problems)


def needles_from_store_copy(path, source_name, problems):
    """The identities in a store COPY that needles_from_store made.

    Never point this at the live files: opening a store, even read only, can
    write beside it. It is a separate function so that the one place allowed to
    open a store is only ever handed a copy.
    """
    out = set()
    try:
        # ENCODED, NOT PASTED after "file:": in a URI "#" ends the path and "?"
        # starts the options, so a store named with either opened a different,
        # empty file and its names were never read (ovation#666, L740).
        connection = sqlite3.connect(pathlib.Path(os.path.abspath(path)).as_uri() + "?mode=ro",
                                     uri=True)
    except Exception as exc:
        problems.append("%s could not be opened (%s)" % (source_name, type(exc).__name__))
        return out
    try:
        tables = {row[0].upper() for row in connection.execute(
            "SELECT name FROM sqlite_master WHERE type='table'")}
    except Exception as exc:
        problems.append("%s is present and is not a readable database (%s)"
                        % (source_name, type(exc).__name__))
        return out
    finally_tables = tables & set(STORE_COLUMNS)
    if not finally_tables:
        # The store exists and holds none of the tables this knows how to read.
        # Either the schema moved or this is not Ovation's store; both mean the
        # guard is blind to a population that exists, which is the failure this
        # issue was written about.
        problems.append("%s holds none of the tables this reads (%s)"
                        % (source_name, ", ".join(sorted(STORE_COLUMNS))))
        connection.close()
        return out

    for table in sorted(finally_tables):
        try:
            present = {row[1].upper() for row in connection.execute(
                "PRAGMA table_info(%s)" % table)}
        except Exception as exc:
            problems.append("%s: %s could not be read (%s)"
                            % (source_name, table, type(exc).__name__))
            continue
        wanted = [c for c in STORE_COLUMNS.get(table, ()) if c in present]
        addresses = [c for c in STORE_ADDRESS_COLUMNS.get(table, ()) if c in present]
        if not wanted and not addresses:
            problems.append("%s: %s holds none of the columns this reads"
                            % (source_name, table))
            continue
        columns = wanted + addresses
        try:
            rows = connection.execute("SELECT %s FROM %s" % (", ".join(columns), table))
        except Exception as exc:
            problems.append("%s: %s could not be queried (%s)"
                            % (source_name, table, type(exc).__name__))
            continue
        for row in rows:
            for column, value in zip(columns, row):
                if not isinstance(value, str):
                    continue
                if column in addresses:
                    add_address(out, value)
                else:
                    value = value.strip()
                    if value:
                        out.add(value)
    connection.close()
    return out


def read_fingerprints(path, problems):
    """The fingerprints in the committed file, or an empty set and a problem.

    AN EMPTY FILE IS ZERO FINGERPRINTS, stated in the output, and not a fault. A
    file that cannot be read, or a line that is not a SHA-256 followed by a label,
    is a fault, because the file is committed with the tree it guards (L11).
    """
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except OSError as err:
        problems.append("the fingerprint file is not readable at %s (%s)"
                        % (path, type(err).__name__))
        return set()
    out = set()
    for number, line in enumerate(lines, 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        match = FINGERPRINT_LINE.match(stripped.lower())
        if not match:
            problems.append("line %d of the fingerprint file is not a SHA-256 followed by a label"
                            % number)
            continue
        out.add(match.group(1))
    return out


def fingerprint_matches(text, fingerprints):
    """How many phone shaped runs of digits in the text carry a fingerprint.

    The digits are compared, never the spelling, so a number is caught whether it
    is written with brackets, dots, hyphens, spaces, a leading +1 or nothing.
    """
    if not fingerprints:
        return 0
    found = 0
    for match in PHONE_SHAPED.finditer(text):
        digits = re.sub(r"[^0-9]", "", match.group(0))
        if len(digits) == 11 and digits.startswith("1"):
            digits = digits[1:]
        if len(digits) == 10 and hashlib.sha256(digits.encode()).hexdigest() in fingerprints:
            found += 1
    return found


PRIVATE = "private value"


def found_in(text, matchers, fingerprints, opened=False):
    """What one text holds: how often each needle appears, by the needle's place
    in the matchers, and how many fingerprinted values under PRIVATE. Only what
    was found is listed, so an empty answer is a text that holds nothing. With
    opened, the text is one whose separators were opened into spaces, and each
    needle is looked for in that same form.

    ONE SEARCH FOR THE FOLDER AND FOR WHAT A PUSH ADDS, so a file on disk and the
    same file in a commit can never be judged by two rules (L370)."""
    found = {}
    for index, (_name, as_written, as_opened) in enumerate(matchers):
        count = len((as_opened if opened else as_written).findall(text))
        if count:
            found[index] = count
    owned = fingerprint_matches(text, fingerprints)
    if owned:
        found[PRIVATE] = owned
    return found


# A PATH THAT HOLDS SOMETHING ITSELF IS NOT PRINTED (ovation#1275). A finding is
# reported by its path, and a file named after a client would publish the name
# through the report raised about it. Only a file that has a finding is asked.
NAME_IN_PATH = set()
REF_SEPARATORS = re.compile(r"[-_/.]+")
NEVER_MATCHES = re.compile(r"(?!)")
UNNAMED_FILE = "a file whose own name is not printed here"


def read_name(text, matchers, fingerprints):
    """A name people chose (a branch, a tag, a file, a folder), read as written
    and with its separators opened into spaces: a two word identity in one is
    joined by them. BOTH SIDES ARE OPENED for the second reading. An identity
    that holds a separator itself, a hyphenated surname, is three parts joined
    alike once it is written into a path, and matches only a needle opened the
    same way. The larger count of each thing found is kept."""
    one = found_in(text, matchers, fingerprints)
    other = found_in(REF_SEPARATORS.sub(" ", text), matchers, fingerprints, opened=True)
    return {key: max(one.get(key, 0), other.get(key, 0)) for key in set(one) | set(other)}


def shown(rel):
    return UNNAMED_FILE if rel in NAME_IN_PATH else rel


def report_unnamed():
    """How to find a file the report would not name."""
    if NAME_IN_PATH:
        print()
        print("    %d file(s) above are not named, because the name of the file or of a folder"
              % len(NAME_IN_PATH))
        print("    it is in holds one too. Find each among what git status --short --ignored")
        print("    and git ls-files list, and rename it as well as correcting what it holds.")


def scan_tree(matchers, fingerprints, known=None):
    """ONE walk of the tree: identity hits by file, private value hits by file,
    and how many files were read. One walk rather than two, so a file skipped by
    one search cannot be read by the other (L70). known is every name this run
    derived, where that is more than it searches for: a path is withheld by it."""
    files = 0
    hits = {}
    private = {}
    for root, dirs, filenames in os.walk(SCAN_ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS and not d.startswith("agent-")]
        for fn in filenames:
            if fn.endswith(SKIP_SUFFIXES):
                continue
            full = os.path.join(root, fn)
            rel = os.path.relpath(full, SCAN_ROOT)
            try:
                with open(full, encoding="utf-8", errors="ignore") as fh:
                    text = fh.read()
            except Exception:
                continue
            files += 1
            found = found_in(text, matchers, fingerprints)
            owned = found.pop(PRIVATE, 0)
            count = sum(found.values())
            if count:
                hits[rel] = count
            if owned:
                private[rel] = owned
            if (count or owned) and read_name(rel, matchers if known is None else known,
                                              fingerprints):
                NAME_IN_PATH.add(rel)
    return files, hits, private


def ignored_output_remedy(paths):
    """The remedy, when EVERY path refused is output git ignores (ovation#394).

    Browser snapshots written into a gitignored folder carried real values off a
    rendered page, and this refused every push ten days later naming files nobody
    made on purpose, with the remedy left for somebody to work out (L148, L406).
    The guard reads ignored files deliberately, so it still refuses; what changes
    is that it says what to do. Only when every path is ignored: a tracked or
    untracked file among them is a real change, and advice to delete a folder
    would be wrong about it. Nothing is deleted here."""
    if not paths or NAME_IN_PATH.intersection(paths):
        return None
    try:
        answered = subprocess.run(["git", "check-ignore", "--no-index", "--stdin"],
                                  cwd=SCAN_ROOT, input="\n".join(paths) + "\n",
                                  capture_output=True, text=True)
    except OSError:
        return None
    ignored = {line.strip() for line in answered.stdout.splitlines() if line.strip()}
    if ignored != set(paths):
        return None
    folders = sorted({p.split("/", 1)[0] for p in paths})
    return ["",
            "    Every file named above is ignored by git: local output, such as a browser",
            "    tool's snapshots, not anything committed. Delete it and push again:",
            "        rm -rf " + " ".join(folders)]


def report_private(private):
    """Paths and counts only: the value is neither stored here nor printed."""
    print()
    print("REFUSED: a private value appears in %d file(s)." % len(private))
    print("    Matched by fingerprint against docs/privacy-fingerprints.txt, so the")
    print("    value itself is neither stored in this repository nor printed here.")
    for rel in sorted(private):
        print("    %s  (%d occurrence(s))" % (shown(rel), private[rel]))


# ---------------------------------------------------------------------------
# WHAT A PUSH ADDS (ovation#1275).
#
# A push publishes every commit it adds, not the folder. On 2026-12-30 this
# guard refused a push for a name in one test file, and a correcting commit
# would have satisfied it while the push published the earlier commit with the
# name still in it. So when the push gate describes a push, each part of it that
# reaches the remote is read:
#
#   what each added commit ADDS to a file. Every file version a commit changes
#   is searched, and a version that holds something is compared with the version
#   each parent held: more of a needle than every parent had is the commit's own
#   addition. So a commit that only keeps what was there is not accused of it,
#   and a merge answers for what it holds that neither side did.
#   the path of each file a commit ADDS, a rename's new path among them, read
#   the way a branch name is below. A file's name is published whether or not
#   its contents can be read, so an image's is read too. A path is one the
#   commit adds when no parent held a file at it, so an edit to a file the
#   remote already holds is never accused of that file's name. The whole path
#   is read, its folders with it: a new file in a folder named long ago puts
#   that name in a new path, and is refused. A finding of this kind never
#   prints the path, and neither does a finding about the contents of a file
#   whose path holds something, in a commit or in the folder: the path is the
#   name. Measured on 2026-12-31: none of the 1,231 paths main has ever added
#   matches any of the 180 names, read either way.
#   each message, and each author and committer line, which hold a name and an
#   address and are published with the commit.
#   the name of each branch or tag the push writes ON THE REMOTE, as written and
#   with its hyphens, underscores, slashes and dots opened into spaces, because
#   a two word name in a branch name is joined by them. A name that holds one
#   of them itself (a hyphenated surname, a dot) is opened the same way for
#   that reading, in a branch, a tag, a file or a folder. A single word name is
#   still matched only as it is capitalised, by the rule in build_matcher.
#   the message and tagger line of an annotated tag, and the name the tag was
#   first made under where that is not the name being pushed (ovation#1298).
#   The tag keeps that name in a line of its own, a rename leaves it there, and
#   it is published with the tag. It is read the way a branch name is.
#
# WHAT IS READ IS WHAT THE REMOTE RECEIVES (ovation#1298). git replace makes
# every command that reads an object read another in its place, and a push sends
# the original. A commit corrected that way read clean here and was published
# as it was first written. So every question about a push is asked with
# --no-replace-objects, here in repo_git and again in the library below.
#
# WHICH COMMITS A PUSH ADDS is scripts/lib/pushed-commits.sh's answer, the one
# the push gate also uses. Commits the remote already holds are never read
# again, so an old commit cannot block a new push.
#
# THE CONTENTS OF THE SAME FILES ARE LEFT UNREAD AS IN THE FOLDER: the binary
# and generated suffixes above, images, PDFs and zips among them. A name inside
# a picture or a PDF is not found by this guard, here or in the folder. Their
# paths are read like any other. The folders the walk skips by name are NOT
# skipped here. They
# are skipped on disk because a nested checkout is a second copy of everything,
# and a file a commit adds under one of those names is published like any other.
#
# THE COST IS THE FILE VERSIONS THE PUSH CHANGES, never the tree once per commit.
# One git log describes every added commit, and one cat-file reads each changed
# version once, however many commits carry it. Measured on this repository on
# 2026-12-31, with 180 names to look for: about 2.8 seconds of processor time
# for each million bytes of changed file versions, the same rate the folder
# scan runs at (93 seconds for its 32 million). The 116 branches in this clone
# with 1 to 20 commits change a median of half a million bytes (under 2
# seconds), 2.5 million at the ninetieth (7 seconds) and 12.7 million at the
# most (36 seconds). The newest 20 commits of main, each a whole merged pull
# request with its settled designs, change 50 million and took 139 seconds.
#
# THERE IS NO CAP ON HOW MANY COMMITS IT READS, because a commit it skipped
# would be published unread. The most it can meet is every commit there is: a
# first push to a remote this clone holds no record of. That was 583 commits
# and 236 million bytes on the same day, about 11 minutes by the rate above,
# estimated and not run. The lever not pulled: one combined search ahead of the
# 180 separate ones took 35 seconds where they took 92 over the same folder.
# It would change how the names are matched, so it is its own change.
#
# IT REFUSES WHAT IT CANNOT WORK OUT. A push whose refs were not handed over, a
# commit this clone does not hold, or an answer from git that does not account
# for every commit asked about raises PushUnreadable, which is exit 4: this
# machine had what it needed, and a push that was not read is not a pass (L98).
#
# THE TWO SETTINGS ARE NOT NAMED LIKE THE SOURCES ABOVE, deliberately. Every
# OVATION_GUARD_ setting is a source that falls back to Dan's live records when
# a test run leaves it unset, and the output privacy suite refuses any run that
# sets only some of them. These describe a push. Unset means no push was
# described, which reads nothing live.
# ---------------------------------------------------------------------------
PUSH_LINES = os.environ.get("OVATION_PUSH_LINES")
PUSH_REMOTE = os.environ.get("OVATION_PUSH_REMOTE", "")
SCRIPTS = os.path.dirname(os.path.abspath(__file__))
PUSHED_COMMITS = os.path.join(SCRIPTS, "lib", "pushed-commits.sh")
REPO_GIT = os.path.join(SCRIPTS, "lib", "repo-git.sh")
COMMIT_FIELDS = "%x00%H%x00%P%x00%an%x00%ae%x00%cn%x00%ce%x00%B%x00"
GONE = "000000"
NOT_A_FILE = (GONE, "160000")


class PushUnreadable(Exception):
    """What this push adds could not be worked out. Its text is the reason."""


def repo_git(arguments):
    """The command that asks git about the scan root through clean_git in
    scripts/lib/repo-git.sh, the one place git's inherited environment is
    cleared: git exports GIT_DIR to its hooks, and an inherited one outranks the
    folder a command is pointed at. Asked of the objects themselves, never of
    what git replace stands in for them: the remote receives the objects."""
    return ["bash", "-c", '. "$1"; shift; clean_git "$@"', "clean_git", REPO_GIT,
            "--no-replace-objects", "-C", SCAN_ROOT] + list(arguments)


def pushed_refs():
    """The refs a push sends and the commits it adds, each commit once."""
    if not PUSH_LINES.strip():
        raise PushUnreadable("the push gate handed over no ref of this push, "
                             "so the list git gave it was not read")
    try:
        answered = subprocess.run(["bash", "-c", '. "$1"; shift; pushed_report_with "$@"',
                                   "pushed_report_with", PUSHED_COMMITS, PUSH_REMOTE]
                                  + repo_git([]),
                                  input=(PUSH_LINES.rstrip("\n") + "\n").encode(),
                                  capture_output=True)
    except OSError as err:
        raise PushUnreadable("scripts/lib/pushed-commits.sh could not be run (%s)"
                             % type(err).__name__)
    if answered.returncode != 0:
        said = answered.stderr.decode("utf-8", errors="replace").strip().splitlines()
        raise PushUnreadable(said[-1] if said else
                             "scripts/lib/pushed-commits.sh gave no reason")
    refs, commits, seen = [], [], set()
    for line in answered.stdout.decode("utf-8", errors="replace").splitlines():
        fields = line.split("\t")
        if fields[0] == "ref" and len(fields) == 4:
            refs.append({"name": fields[1], "object": fields[2], "tip": fields[3]})
        elif fields[0] == "commit" and len(fields) == 2:
            if fields[1] not in seen:
                seen.add(fields[1])
                commits.append(fields[1])
        else:
            raise PushUnreadable("scripts/lib/pushed-commits.sh answered a line "
                                 "that is neither a ref nor a commit")
    return refs, commits


def pushed_records(commits):
    """One record for each added commit, from ONE git log: its parents, its
    message, its author and committer line, and each file version it changes
    beside the version each parent held. A merge lists only the files that
    differ from every parent, which is what the merge itself changed."""
    if not commits:
        return []
    try:
        answered = subprocess.run(
            repo_git(["-c", "log.showSignature=false", "-c", "log.showRoot=true",
                      "-c", "core.quotePath=false", "log", "--no-walk=unsorted", "--stdin",
                      "--format=" + COMMIT_FIELDS, "--raw", "-c", "--no-abbrev",
                      "--no-renames", "--no-color", "--encoding=UTF-8"]),
            input=("\n".join(commits) + "\n").encode(), capture_output=True)
    except OSError as err:
        raise PushUnreadable("git log could not be run (%s)" % type(err).__name__)
    if answered.returncode != 0:
        raise PushUnreadable("git log answered %d for the commits this push adds"
                             % answered.returncode)
    parts = answered.stdout.decode("utf-8", errors="replace").split("\0")
    if len(parts) != 1 + 8 * len(commits):
        raise PushUnreadable("git log did not describe each of the %d commit(s) this push adds"
                             % len(commits))
    records = []
    for position, commit in enumerate(commits):
        named, parents, author, author_at, committer, committer_at, message, raw = \
            parts[1 + 8 * position:9 + 8 * position]
        if named != commit:
            raise PushUnreadable("git log described another commit than the one asked about")
        changes, added = [], []
        for line in raw.splitlines():
            if not line.strip():
                continue
            meta, tab, path = line.partition("\t")
            width = len(meta) - len(meta.lstrip(":"))
            fields = meta.lstrip(":").split()
            if not width or not tab or len(fields) != 2 * width + 3:
                raise PushUnreadable("git log listed a change of commit %s in a form "
                                     "this guard does not read" % commit[:12])
            # A path no parent held is one this commit adds, whatever sits at it:
            # a rename's new path, an image, a nested repository.
            if fields[width] != GONE and all(fields[side] == GONE for side in range(width)):
                added.append(path)
            if fields[width] in NOT_A_FILE:
                continue
            changes.append({"path": path, "blob": fields[2 * width + 1],
                            "parents": [fields[width + 1 + side] for side in range(width)
                                        if fields[side] not in NOT_A_FILE]})
        records.append({"commit": commit, "root": not parents.strip(),
                        "merge": len(parents.split()) > 1, "message": message,
                        "people": "%s <%s>\n%s <%s>" % (author, author_at, committer, committer_at),
                        "changes": changes, "added": added})
    return records


def read_objects(objects, kind):
    """The bytes of each object, through ONE git cat-file however many are asked
    for. An object git does not hold, or one of another kind, is unreadable."""
    try:
        reader = subprocess.Popen(repo_git(["cat-file", "--batch"]), stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError as err:
        raise PushUnreadable("git cat-file could not be run (%s)" % type(err).__name__)
    try:
        for name in objects:
            reader.stdin.write(name.encode() + b"\n")
            reader.stdin.flush()
            header = reader.stdout.readline().decode("ascii", errors="replace").split()
            if len(header) != 3 or header[1] != kind or not header[2].isdigit():
                raise PushUnreadable("git holds no %s at %s, which this push adds"
                                     % (kind, name[:12]))
            body = reader.stdout.read(int(header[2]))
            reader.stdout.read(1)
            if len(body) != int(header[2]):
                raise PushUnreadable("git answered part of the %s at %s" % (kind, name[:12]))
            yield name, body
    finally:
        reader.stdin.close()
        reader.stdout.close()
        reader.wait()


def added_to(new, olds):
    """What a file version holds beyond what every parent's version held."""
    added = {}
    for key, count in new.items():
        before = max((old.get(key, 0) for old in olds), default=0)
        if count > before:
            added[key] = count - before
    return added


def scan_push(matchers, fingerprints, known=None):
    """What the described push adds, or None when no push was described.

    Each finding is a label naming the commit and the part, how many identities
    and how many private values it holds, the commit where it is one, which
    kind of part it is, and whether a path was withheld from its label. Never
    the text that matched. known is as in scan_tree."""
    if PUSH_LINES is None:
        return None
    refs, commits = pushed_refs()
    records = pushed_records(commits)
    findings = []

    def note(found, label, commit, part, withheld=False):
        found = dict(found)
        owned = found.pop(PRIVATE, 0)
        names = sum(found.values())
        if names or owned:
            findings.append({"label": label, "names": names, "private": owned,
                             "commit": commit, "part": part, "withheld": withheld})

    def search(text):
        return found_in(text, matchers, fingerprints)

    held = {}

    def read_into(blobs):
        wanted = [blob for blob in dict.fromkeys(blobs) if blob not in held]
        for blob, body in read_objects(wanted, "blob"):
            held[blob] = search(body.decode("utf-8", errors="ignore"))

    versions = [(record, change) for record in records for change in record["changes"]
                if not change["path"].rstrip('"').endswith(SKIP_SUFFIXES)]
    read_into(change["blob"] for _record, change in versions)
    # A parent's version is read only where the commit's own holds something,
    # which on an ordinary push is nowhere.
    read_into(parent for _record, change in versions if held[change["blob"]]
              for parent in change["parents"])

    def name_holds(text):
        return read_name(text, matchers, fingerprints)

    for record, change in versions:
        found = held[change["blob"]]
        if found:
            withheld = bool(read_name(change["path"], matchers if known is None else known,
                                      fingerprints))
            note(added_to(found, [held[parent] for parent in change["parents"]]),
                 "commit %s  %s" % (record["commit"][:12],
                                    UNNAMED_FILE if withheld else change["path"]),
                 record["commit"], "file", withheld)
    names_read = 0
    for record in records:
        in_names = {}
        for path in record["added"]:
            names_read += 1
            for key, count in name_holds(path).items():
                in_names[key] = in_names.get(key, 0) + count
        note(in_names, "commit %s  the name of a file or folder it adds" % record["commit"][:12],
             record["commit"], "path")
    for record in records:
        note(search(record["message"]), "commit %s  its message" % record["commit"][:12],
             record["commit"], "message")
        note(search(record["people"]),
             "commit %s  its author or committer line" % record["commit"][:12],
             record["commit"], "people")
    for ref in refs:
        written = ref["name"]
        for prefix in ("refs/heads/", "refs/tags/"):
            if written.startswith(prefix):
                written = written[len(prefix):]
        note(name_holds(written),
             "the name of the branch or tag this push writes at %s" % ref["tip"][:12],
             None, "name")
        tag, depth = ref["object"], 0
        while tag != ref["tip"]:
            depth += 1
            if depth > 16:
                raise PushUnreadable("a tag this push writes does not lead to its commit")
            for _name, body in read_objects([tag], "tag"):
                headers, _blank, message = body.decode("utf-8", errors="ignore").partition("\n\n")
            tagger = "\n".join(line[len("tagger "):] for line in headers.splitlines()
                               if line.startswith("tagger "))
            note(search(message + "\n" + tagger),
                 "the message or tagger line of the tag this push writes at %s" % ref["tip"][:12],
                 None, "tag")
            # The same name as the one being pushed is the finding above, once.
            for first in re.findall(r"^tag (.+)$", headers, re.MULTILINE):
                if first != written:
                    note(name_holds(first),
                         "the first name of the tag this push writes at %s, which the tag "
                         "itself still carries" % ref["tip"][:12], None, "first name")
            marked = re.search(r"^object ([0-9a-f]+)$", headers, re.MULTILINE)
            if not marked:
                raise PushUnreadable("a tag this push writes does not say what it marks")
            tag = marked.group(1)
    return {"refs": len(refs), "commits": commits, "versions": len(versions),
            "paths": names_read, "findings": findings,
            "tips": sorted({ref["tip"] for ref in refs}),
            "roots": {record["commit"] for record in records if record["root"]},
            "merges": {record["commit"] for record in records if record["merge"]}}


def push_read_line(pushed, names_searched):
    """What was read of the push, said in every outcome, so a run that read no
    commit cannot read as one that did (L98)."""
    if pushed is None:
        return ("No push was described to this run, so no commit, message or branch name "
                "was read: only the folder.")
    read = ("%d changed file version(s), %d added file name(s), each message and author line, "
            "and %d branch or tag name(s)" % (pushed["versions"], pushed["paths"], pushed["refs"]))
    if names_searched:
        return "Read %d commit(s) this push adds: %s." % (len(pushed["commits"]), read)
    return ("%d commit(s) this push adds were read for fingerprints only: %s."
            % (len(pushed["commits"]), read))


def pushed_remedy(pushed, refused):
    """How to take it out of commits the remote does not hold. Only the kinds of
    part that were found are spoken to, and a merge is never sent to a rebase
    that would make it again: followed in a throwaway repository on 2026-12-31,
    for a merge at the tip and for one with commits after it."""
    lines = ["",
             "    A later commit that takes it out does not help: a push publishes every",
             "    commit it adds, and the earlier one stays readable for good."]
    named = sorted({finding["commit"] for finding in refused if finding["commit"]},
                   key=pushed["commits"].index)
    if named:
        lines += ["    This guard read what this clone last saw of the remote, which can be out of",
                  "    date. After git fetch, git branch -r --contains <commit> lists the remote",
                  "    branches that hold a commit. Where it lists one, stop: that commit is",
                  "    published, and rewriting it is a decision of its own. Where it lists none,",
                  "    correct the commit itself and push again."]
        tip = pushed["tips"][0][:12] if len(pushed["tips"]) == 1 else "<the tip as it is now>"
        if pushed["merges"].intersection(named):
            lines += ["    A commit named above is a merge. A rebase would make a merge again, without",
                      "    what was changed by hand in it, so correct each commit where it stands,",
                      "    one at a time, in this order (newest first: correcting a commit gives",
                      "    new ids to the commits after it, never to those before it):"]
            for commit in named:
                lines += ["        git switch --detach " + commit[:12],
                          "        correct it, then git commit --amend",
                          "        git rebase --rebase-merges --onto HEAD %s <your branch>" % commit[:12]]
        else:
            start = "--root" if named[-1] in pushed["roots"] else named[-1][:12] + "~1"
            lines += ["        git rebase -i %s%s" % ("--rebase-merges " if pushed["merges"] else "", start),
                      "    In the list that opens, change pick to edit on each commit named above",
                      "    (reword where only its message is named), correct it, then",
                      "    git commit --amend and git rebase --continue. Where only the newest",
                      "    commit is named, correcting it and git commit --amend is enough."]
        if pushed["merges"]:
            lines += ["    A merge that comes after a corrected commit is made again by the rebase.",
                      "    Where it stops in conflict, resolve it as it was resolved before. When",
                      "    all is done, git diff %s HEAD must show your corrections and nothing else:" % tip,
                      "    bring back anything else with git checkout %s -- <file>, and commit it." % tip]
    if any(finding["part"] == "path" for finding in refused):
        lines += ["    The name of a file or folder: rename it in that commit (git mv <old> <new>,",
                  "    then git commit --amend). The files a commit adds, whole paths, are listed by",
                  "        git show --name-status --no-renames --diff-filter=A --format= <commit>"]
    if any(finding["withheld"] for finding in refused):
        lines += ["    A file not named above has a name that holds one too, so it is withheld.",
                  "    git show --name-status --no-renames --format= <commit> lists every file that commit changes."]
    if any(finding["part"] == "people" for finding in refused):
        lines += ["    An author or committer line is rewritten by git commit --amend --reset-author",
                  "    on that commit, once git config user.name and user.email hold what should",
                  "    be published."]
    if any(finding["part"] == "name" for finding in refused):
        lines += ["    A branch name: git branch -m <new name>, then push the new name. A tag name:",
                  "    git tag -d <tag>, then make the tag again under another name."]
    if any(finding["part"] == "tag" for finding in refused):
        lines += ["    A tag's message or tagger line: git tag -d <tag>, then make the tag again."]
    if any(finding["part"] == "first name" for finding in refused):
        lines += ["    A tag's first name: the tag was renamed and still holds the name it was made",
                  "    under. git tag -d <tag>, then make the tag again with git tag -a, which",
                  "    writes the name it is given."]
    return lines


def report_pushed(pushed):
    """Commits, parts and counts only. True when the push is refused."""
    names = [finding for finding in pushed["findings"] if finding["names"]]
    private = [finding for finding in pushed["findings"] if finding["private"]]
    if names:
        print()
        print("REFUSED: what this push adds holds a real identity in %d place(s)." % len(names))
        print("    Commits and parts only. The names themselves are NOT printed:")
        print("    this output reaches transcripts and scrollback (L222).")
        for finding in names:
            print("    %s  (%d occurrence(s))" % (finding["label"], finding["names"]))
    if private:
        print()
        print("REFUSED: what this push adds holds a private value in %d place(s)." % len(private))
        print("    Matched by fingerprint against docs/privacy-fingerprints.txt, so the")
        print("    value itself is neither stored in this repository nor printed here.")
        for finding in private:
            print("    %s  (%d occurrence(s))" % (finding["label"], finding["private"]))
    if names or private:
        for line in pushed_remedy(pushed, names + private):
            print(line)
    return bool(names or private)


def scan_for_private_values(fingerprints, known=()):
    """The folder and what a push adds, searched for fingerprints alone, for the
    three outcomes that have no names to search for. It reports what it finds,
    and answers the files read, what was read of the push, and whether to refuse.
    known is whatever names this run did derive: they are not searched for, and
    a path that holds one is still withheld. The folder's findings are printed
    before the push is read, so a push that cannot be read does not lose them."""
    known = build_matcher(known)
    files, _hits, private = scan_tree([], fingerprints, known)
    if private:
        report_private(private)
        report_unnamed()
    pushed = scan_push([], fingerprints, known)
    refused = bool(private)
    if pushed is not None and report_pushed(pushed):
        refused = True
    return files, pushed, refused


def build_matcher(needles):
    """One regex per needle, anchored on word boundaries.

    A multi word name is matched as a PHRASE with flexible whitespace, so a line
    break inside it still matches, and so that half a name never does.
    """
    def phrase(words, flags):
        if not words:
            return NEVER_MATCHES
        return re.compile(r"(?<![0-9A-Za-z])" + r"\s+".join(re.escape(w) for w in words)
                          + r"(?![0-9A-Za-z])", flags)

    matchers = []
    for n in sorted(needles):
        parts = n.split()
        if not parts:
            continue
        # SPECIFICITY COMES FROM ONE OF TWO THINGS, and this is the rule the
        # measured false positive forced.
        #
        # A MULTI WORD name, or one carrying an @ or a dot, is specific enough on
        # its own, so it matches case insensitively: "brightwater chorale" in
        # lowercase prose is still that client.
        #
        # A SINGLE WORD name matches CASE SENSITIVELY. Real business names are
        # capitalised and ordinary prose is not, so "Stored" as a client name is
        # caught where it stands as a name and ignored in "the value is stored".
        # Measured on this repository 2026-09-05: a six character single word
        # client name matched once inside a sentence about something else, and a
        # case insensitive rule would fire on it for ever (L104).
        #
        # THE COST, STATED RATHER THAN DISCOVERED: a single word name at the
        # start of a sentence is capitalised too, so that one case can still fire.
        # That is the direction to fail in, and the guard prints paths rather than
        # names so a false positive costs a glance and never a disclosure.
        specific = len(parts) > 1 or "@" in n or "." in n
        flags = re.IGNORECASE if specific else 0
        # The opened form keeps the rule the needle earned as written, so a
        # single word that holds a hyphen is still matched only as capitalised.
        matchers.append((n, phrase(parts, flags),
                         phrase(REF_SEPARATORS.sub(" ", n).split(), flags)))
    return matchers


# The CSV columns that hold a person or a business, by the header each export
# writes. NAMED rather than every column, for the reason STORE_COLUMNS is named:
# a memo, a description or an item name is ordinary prose, and taking it would
# turn common words into needles that fire for ever (L104). QuickBooks writes
# "Name" on its invoice list and payments and "Client full name" on its sales
# lines; Freshbooks writes "Client Name". A recorded CSV carrying NONE of them is
# a refusal, never zero needles, because a changed export would otherwise stop
# being searched for while reading as clean (L217).
CSV_IDENTITY_COLUMNS = ("Name", "Client full name", "Client Name")

# A report that names its client only in GROUP HEADINGS, rows whose first cell
# is filled and every other empty, under a header whose first cell is empty.
# MEASURED on the Invoices and Received Payments export (2026-09-30): it has no
# name column at all, so without this its clients are in custody and searched
# for by nothing. Named by its whole header, because the sales lines report
# groups the same way by PRODUCT, and product names are ordinary words (L104).
CSV_CLIENT_HEADED_HEADERS = (
    ("", "Date", "Transaction type", "Memo/Description", "Transaction number", "Amount"),
)


def recorded_csv_paths(note, problems=None):
    """Every `.csv` path docs/CUSTODY.md records, home expanded.

    DERIVED FROM THE NOTE, the same record scripts/check-custody-files.sh
    verifies the files against, so recording a custody CSV there is what makes
    it a needle source and there is no second list to forget (L41, ovation#67).
    """
    try:
        with open(note, encoding="utf-8") as fh:
            text = fh.read()
    except OSError as exc:
        # A note that is THERE and cannot be read is a problem, never an empty
        # list: an empty list reads exactly like a note recording no CSV (L11).
        if problems is not None:
            problems.append("the custody note could not be read (%s)" % type(exc).__name__)
        return []
    paths = []
    for match in re.finditer(r"^\|\s*Path\s*\|\s*`([^`]+)`\s*\|", text, re.MULTILINE):
        path = match.group(1)
        if path.lower().endswith(".csv"):
            paths.append(os.path.expanduser(path))
    return paths


def needles_from_csv(path, source_name, problems):
    """The identity columns of one custody CSV.

    The header is found as the first row carrying an identity column, because
    QuickBooks writes three preamble lines and an empty one above its header.
    """
    out = set()
    try:
        with open(path, encoding="utf-8-sig", newline="") as fh:
            rows = list(csv.reader(fh))
    except Exception as exc:
        problems.append("%s: a recorded CSV could not be read (%s)" % (source_name, type(exc).__name__))
        return out
    columns = None
    client_headed = False
    for row in rows:
        if columns is None:
            if tuple(cell.strip() for cell in row) in CSV_CLIENT_HEADED_HEADERS:
                columns, client_headed = [], True
                continue
            found = [i for i, cell in enumerate(row) if cell.strip() in CSV_IDENTITY_COLUMNS]
            if found:
                columns = found
            continue
        if client_headed:
            # The body ends at its first empty row; what follows is the report
            # timestamp, which has a heading's shape and names nobody.
            if not any(cell.strip() for cell in row):
                break
            if row and row[0].strip() and not any(cell.strip() for cell in row[1:]):
                out.add(row[0].strip())
            continue
        for i in columns:
            if i < len(row):
                value = row[i].strip()
                if value:
                    out.add(value)
    if columns is None:
        problems.append("%s: a recorded CSV has none of the identity columns this reads (%s)"
                        % (source_name, ", ".join(CSV_IDENTITY_COLUMNS)))
    return out


def read_custody_csvs(note, source_name, problems):
    """Every recorded custody CSV that is on this machine.

    One that is recorded and absent is NOT a problem here: its absence is
    scripts/check-custody-files.sh's finding, and a second refusal for one fact
    would be two alarms about one event (L36).
    """
    out = set()
    recorded = recorded_csv_paths(note, problems)
    present = [path for path in recorded if os.path.exists(path)]
    for path in present:
        out |= needles_from_csv(path, source_name, problems)
    # WHICH OF THREE STATES, kept for the coverage line: none of them here (a CI
    # runner, a fresh clone), some here, or here and naming nobody. Each reads
    # differently, because "consulted, 0 new needles" said of files that are not
    # on this machine is a pass that searched for nothing (L98, L11).
    CSV_COVERAGE.update(recorded=len(recorded), present=len(present), names=len(out))
    return out


# Filled by read_custody_csvs, read by the coverage report in main().
CSV_COVERAGE = {}


def custody_csv_state(count):
    """The coverage line's state for the custody CSV population."""
    recorded = CSV_COVERAGE.get("recorded", 0)
    present = CSV_COVERAGE.get("present", 0)
    if not recorded:
        return ("NONE RECORDED, the custody note records no CSV, so no custody CSV name "
                "was searched for")
    if recorded and not present:
        return ("UNAVAILABLE, none of the %d recorded custody CSV(s) is on this machine, "
                "so their names were not searched for" % recorded)
    if present and not CSV_COVERAGE.get("names", 0):
        return "consulted %d of %d recorded CSV(s), which name nobody" % (present, recorded)
    return "consulted %d of %d recorded CSV(s), %d new needle(s)" % (present, recorded, count)


def read_custody(path, source_name, problems):
    out = set()
    for name in sorted(os.listdir(path)):
        if name.endswith(".json"):
            out |= needles_from_export(os.path.join(path, name), source_name, problems)
    return out


# EVERY POPULATION OF REAL NAMES, NAMED, WITH THE PHASE IT ARRIVES AT
# (ovation#23).
#
# The guard used to report "derived 110 needles, examined 37 files, nothing
# found", which reads as thorough while saying nothing about WHICH populations it
# consulted. Three more arrive after the two it started with, and a guard that
# never started consulting one produces an identical looking pass while
# protecting a shrinking share of the real names (L98, L389). So the list is
# here, the output says the state of each, and coverage is stated rather than
# inferred.
#
# A SOURCE THAT IS PRESENT AND UNREADABLE REFUSES. A source that is not on this
# machine is reported as such and refuses nothing: a fresh clone and a CI runner
# have none of them, and neither ever could (L11).
#
# The arrives entry is the issue that makes the source exist, so the gap is visible
# rather than absent from a list nobody maintains. Vendor names have no entry of
# their own: they live in the same store as the clients, on the expense rows, and
# a second entry reading the same file would be two answers about one population.
POPULATIONS = [
    {"key": "downbeat-export",
     "what": "Downbeat's live export: clients, venues, bookings",
     "arrives": None,
     "path": lambda: EXPORT,
     "present": lambda p: os.path.exists(p),
     "read": needles_from_export},
    {"key": "custody",
     "what": "the custody snapshots, which hold real records deliberately",
     "arrives": None,
     "path": lambda: CUSTODY,
     "present": lambda p: os.path.isdir(p),
     "read": read_custody},
    {"key": "custody-csv",
     "what": "the CSV files docs/CUSTODY.md records: QuickBooks and Freshbooks client names",
     "arrives": None,
     "path": lambda: CUSTODY_NOTE,
     "present": lambda p: os.path.exists(p),
     "read": read_custody_csvs},
    {"key": "ovation-store",
     "what": "Ovation's own store: client names, contract emails, vendor names",
     "arrives": "ovation#68 imports the clients, ovation#82 the vendors",
     "path": lambda: STORE,
     "present": lambda p: os.path.exists(p),
     "read": needles_from_store},
    {"key": "booking-queue",
     "what": "the Downbeat handoff queue: client and venue names per booking",
     "arrives": "ovation#32 drains it",
     "path": lambda: QUEUE,
     "present": lambda p: os.path.isdir(p),
     "read": needles_from_queue},
]


def main():
    """The verdict, with a push that could not be read refused as itself: exit 4,
    in every outcome, a machine with no name source included. Such a machine
    still reads what a push adds for fingerprints, so a push it cannot work out
    is one it did not read (L98)."""
    try:
        return judge()
    except PushUnreadable as why:
        print()
        print("CANNOT MEASURE: what this push adds could not be worked out.")
        print("    " + str(why))
        print("    So no commit, message or branch name of this push was read, and a push")
        print("    that was not read is not a pass.")
        return 4


def judge():
    # THE FINGERPRINTS ARE READ FIRST, because they need nothing from this machine
    # and every branch below, the cannot measure ones included, still searches for
    # them before it answers.
    fingerprint_problems = []
    fingerprints = read_fingerprints(FINGERPRINTS, fingerprint_problems)
    if fingerprint_problems:
        print("CANNOT MEASURE: the fingerprint file could not be read.")
        for p in fingerprint_problems:
            print("    " + p)
        print("    It is committed with the repository, so this is a fault in the tree")
        print("    rather than a machine that was never equipped. Nothing was verified.")
        return 4

    problems = []
    needles = set()
    coverage = []

    for population in POPULATIONS:
        path = population["path"]()
        if not population["present"](path):
            coverage.append((population["key"], "not present here", 0))
            continue
        before = len(needles)
        needles |= population["read"](path, population["key"], problems)
        coverage.append((population["key"], "consulted", len(needles) - before))


    # TWO KINDS OF CANNOT MEASURE, AND THEY ARE NOT THE SAME EVENT (ovation#135).
    #
    # Both sources live OUTSIDE the repository. A machine that has NEITHER, a
    # fresh clone, a second Mac, a CI runner, cannot answer this and never could.
    # A machine that HAS one and cannot read it has something wrong with it.
    # Those were one outcome, and the gate turned both into "a real identity
    # appears in the tree. Push refused.", which is a refusal nobody can act on
    # and the shape that teaches people to reach for an override (L11, L148).
    #
    # 2 says nothing here could ever have answered, and a gate may allow the push
    # while naming what went unchecked. 4 says this machine had what it needed
    # and the answer still could not be got, which a gate refuses. Each has its
    # own sentence, because two outcomes given one wording are one outcome
    # however different their exit codes are (L260).
    export_present = os.path.exists(EXPORT)
    custody_present = os.path.isdir(CUSTODY)

    if not export_present and not custody_present:
        files, pushed, refused = scan_for_private_values(fingerprints)
        if refused:
            return 1
        print("CANNOT MEASURE: no needle source exists on this machine.")
        print("    the live export is not at: " + EXPORT)
        print("    the custody directory is not at: " + CUSTODY)
        print("    Nothing was verified, and nothing here ever could have been.")
        print("    This machine never held the sources, so this is not evidence")
        print("    of a clean tree and not a fault in the tree either.")
        print("    Checked %d fingerprint(s) across %d file(s), and none appears."
              % (len(fingerprints), files))
        print("    " + push_read_line(pushed, False))
        return 2

    # An absent live export on a machine that HOLDS custody data is this second
    # case, not the first. Until now it passed: the needles came from custody
    # alone and a smaller population found nothing, which is what a clean tree
    # looks like (L98).
    if not export_present:
        problems.append("the live export is not at the configured path")

    if problems:
        files, pushed, refused = scan_for_private_values(
            fingerprints, {n for n in needles if n.strip().lower() not in PLACEHOLDERS})
        if refused:
            return 1
        print("CANNOT MEASURE: a needle source is present here and could not be read.")
        for p in problems:
            print("    " + p)
        print("    Nothing was verified. The sources are on this machine, so this")
        print("    is a fault here rather than a machine that never had them.")
        print("    This is not a pass.")
        print("    Checked %d fingerprint(s) across %d file(s), and none appears."
              % (len(fingerprints), files))
        print("    " + push_read_line(pushed, False))
        return 4

    # WHAT WAS ACTUALLY CONSULTED, said before any verdict, so a pass can never
    # read as more thorough than the populations behind it (ovation#23).
    #
    # It prints AFTER the two cannot measure branches above deliberately: those
    # refusals have to be readable as themselves, and a coverage block above them
    # would put the words "on this machine" into every run whether or not that was
    # what happened. So the wording here is "not present here" and the refusals
    # keep their own sentences (L11, L260).
    print("Populations:")
    for key, state, count in coverage:
        if state == "consulted" and key == "custody-csv":
            print("    %s: %s" % (key, custody_csv_state(count)))
        elif state == "consulted":
            print("    %s: consulted, %d new needle(s)" % (key, count))
        else:
            # NAMING WHAT WILL FILL IT is what makes the gap visible rather than
            # absent from a list nobody maintains. The issue that ships the
            # population is the issue that has to add its source here.
            arrives = next((p["arrives"] for p in POPULATIONS if p["key"] == key), None)
            if arrives:
                print("    %s: not present here (%s)" % (key, arrives))
            else:
                print("    %s: not present here" % key)

    dropped = sorted(n for n in needles if n.strip().lower() in PLACEHOLDERS)
    needles = {n for n in needles if n.strip().lower() not in PLACEHOLDERS}
    if dropped:
        print("Dropped %d placeholder value(s) that identify nobody." % len(dropped))

    if not needles:
        _files, pushed, refused = scan_for_private_values(fingerprints)
        if refused:
            return 1
        print("REFUSED: no needles could be derived, so nothing was searched for.")
        print("    Populations consulted: "
              + ", ".join(k for k, state, _c in coverage if state == "consulted"))
        print("    A guard with nothing to look for examines everything and finds")
        print("    nothing, which is indistinguishable from a clean tree.")
        print("    " + push_read_line(pushed, False))
        return 3

    matchers = build_matcher(needles)
    files, hits, private = scan_tree(matchers, fingerprints)
    unread = None
    try:
        pushed = scan_push(matchers, fingerprints)
    except PushUnreadable as why:
        pushed, unread = None, why

    print("Derived %d needle(s) from %d population(s) present here."
          % (len(needles), sum(1 for _k, state, _c in coverage if state == "consulted")))
    print("Examined %d file(s) under %s." % (files, SCAN_ROOT))
    print("Checked %d fingerprint(s)." % len(fingerprints))
    if unread is None:
        print(push_read_line(pushed, True))

    if private:
        report_private(private)

    if hits:
        print()
        print("REFUSED: a real identity appears in %d file(s)." % len(hits))
        print("    Paths and counts only. The names themselves are NOT printed:")
        print("    this output reaches transcripts and scrollback (L222).")
        for rel in sorted(hits):
            print("    %s  (%d occurrence(s))" % (shown(rel), hits[rel]))

    if hits or private:
        report_unnamed()
        remedy = ignored_output_remedy(sorted(set(hits) | set(private)))
        if remedy:
            for line in remedy:
                print(line)
    else:
        print("No derived identity appears anywhere under the scan root.")

    if unread is not None:
        raise unread

    # THE FOLDER AND THE PUSH ARE TWO VERDICTS, each said, because a clean folder
    # is exactly what a name taken out by a later commit leaves behind.
    refused_push = pushed is not None and report_pushed(pushed)
    if hits or private or refused_push:
        return 1
    if pushed is not None:
        print("Nothing this push adds holds one either.")
    return 0


# AN ERROR NOBODY NAMED IS NOT A NAME THIS FOUND (ovation#1294). Left to python
# it ended in exit 1, which the push gate reads as a real identity in the tree,
# and printed the error's own words, which can quote a record. So it answers 4,
# could not measure on a machine that has what it needs, and says the kind of
# error and the line that raised it, never its words.
if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        at = error.__traceback__
        while at.tb_next is not None:
            at = at.tb_next
        print()
        print("CHECK FAULT: this check stopped on an error it did not expect: %s, at line %d of %s."
              % (type(error).__name__, at.tb_lineno,
                 os.path.basename(at.tb_frame.f_code.co_filename)))
        print("    Nothing was decided, and a check that stopped is not a pass. Only the kind of")
        print("    error is said: its own words can quote what was being read.")
        sys.exit(4)
