"""The one list of every shell suite: the CI part that runs it, or the Mac. And what each part recorded.

It is names and never a count: two branches that each add a suite write the same new
count, and git merges that cleanly one short (ovation#891).
"""
import glob
import os
import re

from repo_root import ROOT

PARTS_FILE = os.path.join(ROOT, "scripts", "shell-suite-parts.tsv")
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "ci.yml")
MAC_MARKER = "# ovation-runs-on: macos"
CLOSING_NAME = "Shell suites on Linux"
PART_NAME = "Shell suites part "
CLOSING_SCRIPT = "scripts/check-shell-suite-runs.sh"
RECORD_FOLDER = "shell-suite-part-"
DEAL_COMMAND = "bash scripts/deal-shell-suites.sh"
SETUP = "setup"
MAC = "mac"
UNMEASURED = "-"


class Unreadable(Exception):
    pass


def read_text(path):
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        raise Unreadable("%s could not be read" % os.path.relpath(path, ROOT))


def suites():
    linux, mac = set(), set()
    for path in glob.glob(os.path.join(ROOT, "scripts", "test-*.sh")):
        marked = MAC_MARKER in read_text(path).split("\n")
        (mac if marked else linux).add(os.path.basename(path))
    if not linux:
        raise Unreadable("scripts holds no shell suite that runs on Linux")
    return linux, mac


class Deal:
    def __init__(self):
        self.part_of = {}
        self.mac = set()
        self.seconds = {}
        self.setup = {}
        self.twice = []
        self.malformed = []

    def gone(self, here):
        return sorted((set(self.part_of) | self.mac) - here)

    def suites_in(self, part):
        return sorted(name for name, dealt in self.part_of.items() if dealt == part)

    def cost(self, name):
        measured = [value for value in self.seconds.values() if value is not None]
        typical = sum(measured) / len(measured) if measured else 1
        value = self.seconds.get(name)
        return (typical if value is None else value) + 0.5

    def load(self, part):
        return self.setup.get(part, 0) + sum(self.cost(name) for name in self.suites_in(part))

    def write(self):
        lines = ["%s\t%d\t%d" % (SETUP, part, value) for part, value in sorted(self.setup.items())]
        for name in sorted(set(self.part_of) | self.mac):
            value = self.seconds.get(name)
            lines.append("%s\t%s\t%s" % (name, self.part_of.get(name, MAC),
                                         UNMEASURED if value is None else value))
        with open(PARTS_FILE + ".new", "w", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n")
        os.replace(PARTS_FILE + ".new", PARTS_FILE)


SUITE_NAME = r"test-[^\t]+\.sh"
LINE = re.compile(r"(setup|%s)\t([1-9]\d*)\t(\d+|-)$" % SUITE_NAME)
MAC_LINE = re.compile(r"(%s)\t%s\t%s$" % (SUITE_NAME, MAC, UNMEASURED))
RAN = re.compile(r"(%s)\t(\d+)\t(\d+)$" % SUITE_NAME)


def read_deal():
    deal = Deal()
    for number, line in enumerate(read_text(PARTS_FILE).split("\n"), 1):
        if not line:
            continue
        match = LINE.match(line) or MAC_LINE.match(line)
        if not match:
            deal.malformed.append(number)
            continue
        name = match.group(1)
        if name in deal.part_of or name in deal.mac:
            deal.twice.append(name)
            continue
        if match.re is MAC_LINE:
            deal.mac.add(name)
            continue
        part = int(match.group(2))
        value = None if match.group(3) == UNMEASURED else int(match.group(3))
        if name == SETUP:
            deal.setup[part] = value or 0
        else:
            deal.part_of[name], deal.seconds[name] = part, value
    return deal


def listing_faults(deal, linux, mac):
    faults = ["%s is in no part, so the Linux check would never run it" % name
              for name in sorted(linux - set(deal.part_of))]
    faults += ["%s needs a Mac and is not listed" % name
               for name in sorted(mac - deal.mac - set(deal.part_of))]
    return faults + ["%s is listed and is not in scripts" % name for name in deal.gone(linux | mac)]


def remedy(gone, options=""):
    """Dealing is never the remedy for a missing suite: it would take the name off the list."""
    if gone:
        return ["Put it back, then run this again. Only a suite removed on purpose has its line",
                "taken out of scripts/shell-suite-parts.tsv, by hand."]
    return ["Run this, then commit scripts/shell-suite-parts.tsv:",
            "    %s%s" % (DEAL_COMMAND, options)]


class Job:
    def __init__(self, key):
        self.key = key
        self.lines = []

    def value(self, key):
        for line in self.lines:
            if line.startswith("    %s:" % key):
                return line.split(":", 1)[1].split(" #")[0].strip()
        return None

    @property
    def text(self):
        return "\n".join(self.lines)


def jobs():
    found, inside = [], False
    for line in read_text(WORKFLOW).split("\n"):
        if line.lstrip().startswith("#"):
            continue
        if line.startswith("jobs:"):
            inside = True
        elif inside and re.match(r"  [A-Za-z0-9_-]+:\s*$", line):
            found.append(Job(line.strip(" :")))
        elif inside and found:
            found[-1].lines.append(line)
    return found


def part_job():
    named = [job for job in jobs() if (job.value("name") or "").startswith(PART_NAME)]
    if len(named) != 1:
        raise Unreadable("ci.yml has %d jobs named '%s', not one" % (len(named), PART_NAME.strip()))
    return named[0]


def parts_in_workflow():
    listed = re.search(r"^ +part: \[([\d, ]+)\]$", part_job().text, re.M)
    if not listed:
        raise Unreadable("ci.yml's '%s' job lists no parts as part: [1, 2]" % PART_NAME.strip())
    return [int(part) for part in listed.group(1).split(",")]


def part_limit_seconds():
    limit = part_job().value("timeout-minutes") or ""
    if not limit.isdigit():
        raise Unreadable("ci.yml's '%s' job has no time limit" % PART_NAME.strip())
    return int(limit) * 60


class Record:
    def __init__(self, folder):
        self.ran = []
        self.total = None
        began, ended = self.moment(folder, "began"), self.moment(folder, "ended")
        if began is not None and ended is not None and ended >= began:
            self.total = ended - began
        try:
            with open(os.path.join(folder, "suites.tsv"), encoding="utf-8") as handle:
                lines = handle.read().splitlines()
        except OSError:
            lines = []
        for line in lines:
            match = RAN.match(line)
            if not match:
                raise Unreadable("the record in %s holds a line that is no suite"
                                 % os.path.basename(folder))
            self.ran.append((match.group(1), int(match.group(2)), int(match.group(3))))

    @staticmethod
    def moment(folder, name):
        try:
            with open(os.path.join(folder, name), encoding="utf-8") as handle:
                text = handle.read().strip()
        except OSError:
            return None
        return int(text) if text.isdigit() else None


def read_records(folder):
    records = {}
    for path in glob.glob(os.path.join(folder, RECORD_FOLDER + "*")):
        part = os.path.basename(path)[len(RECORD_FOLDER):]
        if part.isdigit() and os.path.isdir(path):
            records[int(part)] = Record(path)
    return records
