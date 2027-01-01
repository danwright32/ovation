#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Refuse an entry point that does not run the store launch sequence.

ovation#88. This guard exists because of exactly what it guards against.
`StoreSchemaGuard` was written and fully tested by ovation#52 and then called by
NOTHING for as long as it took somebody to notice, because ovation#52 said the
sequence belonged with the launch presenter and ovation#59 shipped without it.
The refusal that stops Core Data creating its tables inside another app's
database was inert, while reading, to anyone auditing this repository, exactly
like a live safeguard. Built is not wired, and wired is not proven (L3).

WHY A SCRIPT RATHER THAN A TEST. `OvationApp.swift` carries `@main` and is the
one file the pure test target cannot compile, by design (project.yml), so no test
in the suite can reach the wiring. A guard that cannot be written as a test is
the case where a scan is the only instrument there is, and its absence is what
let the first omission last (L621: a behaviour each call site must opt into
cannot be enforced by asking politely).

WHAT IT CHECKS is the exit codes below, starting with whether the entry point CONSTRUCTS the
sequence and CALLS it. It cannot check that the order inside the sequence is
right, because that is `StoreLaunchSequenceTests`, and a scan that claimed to
verify the ordering would be claiming more than it measured (L11).

NOTHING SCANNED IS NOT A PASS (L98). An entry point file that is not there, or
that no longer carries @main, is its own refusal rather than a clean run.

Seams: OVATION_ENTRY_POINT.

Exit codes, one per outcome (L11):
    0  the entry point builds the sequence and runs it
    1  the entry point does not build it
    3  it builds the sequence and never runs it, which is the shape of the
       original defect: the parts present and the protection absent
    4  the entry point is not there, or does not carry @main
    5  it never takes the store the sequence opened, so the export control has
       nothing to run against and is a dead menu item
    6  it runs the launch outside a task, can run it twice, or keeps a heavy
       step on the main actor
    7  it offers no Settings scene, or one without the backups pane
    8  it never builds the sent folder check, or builds it and never starts it
    9  it never hands the window the sent folder check's sign in
   10  a sign in from the review sheet starts no look in the Sent folder
   11  it never checks for a second running copy, or checks and runs anyway

An error this check did not expect answers 4 as well (ovation#1294). 4 is the
code the push gate reads as could not measure, and a check that stopped decided
nothing; what it prints says which of the two it was.
"""
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import swift_code  # noqa: E402

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENTRY = os.environ.get("OVATION_ENTRY_POINT",
                       os.path.join(REPO_ROOT, "Ovation", "App", "OvationApp.swift"))

CONSTRUCTS = re.compile(r"\bStoreLaunchSequence\s*\(")
RUNS = re.compile(r"\.run\s*\(\s*now\s*:")
# ovation#84. The second copy check has the same shape of problem as the sequence
# itself: it lives in the one file no test can compile, and it is only a
# safeguard if the entry point both ASKS and HONOURS the answer.
ASKS_ABOUT_SECOND_COPY = re.compile(r"\bSecondInstance\.check\s*\(")
HONOURS_SECOND_COPY = re.compile(r"\bmayRun\b")
# ovation#162. The export control runs over the store this sequence opened, and
# `onOpened` is the only way it can have it: opening a second container would be
# a second writer over one file, which is what the check above exists to prevent.
# Without this wiring the menu item is there and does nothing, which is the same
# shape as building the sequence and never running it.
TAKES_THE_OPENED_STORE = re.compile(r"\.onOpened\s*=")
# ovation#246. The sequence now runs from a task once the window exists, so a
# launch can SAY what it is doing. Two things have to be true and neither is
# visible to any test, because this file is the one the pure target cannot
# compile:
#
#   it runs from a task     if it went back into init, the window would be absent
#                           again while it works, and a slow backup and an app
#                           that will not start would look identical (L98)
#   it runs ONCE            a re-entered launch opens a second container over one
#                           file, which is two writers: the exact thing the second
#                           copy check above exists to prevent (ovation#84)
RUNS_FROM_A_TASK = re.compile(r"\.task\s*\{")
RUNS_ONLY_ONCE = re.compile(r"\bhasLaunched\b")
# ovation#246, the other half. Copying and hashing everything Ovation holds is
# the slowest thing a launch does, and on a folder that syncs to a NAS it is one
# to two orders of magnitude slower per file than the local disk the only
# measurement was taken on (L522). Run on the main actor it leaves the window up
# and FROZEN, which is a different defect from the one showing a window fixed, and
# it is invisible here until somebody with a slow volume meets it.
# NOT `Task.detached`, which `check-forbidden-constructs.sh` refuses in this
# tree and which caught this in the writing: the cooperative pool is about one
# thread per core and does not grow, so blocking work on it starves every other
# await. `BlockingWork` is Downbeat's helper, ported for this, and it runs the
# work on a thread of its own, under a deadline.
#
# ovation#507: THE BACKUP'S OWN HELPERS COUNT. `LaunchBackupOutcome.run` and
# `.reverify` are BlockingWork with the wait sized for what is copied, and they
# are how the launch reaches it now. Until then the re-check's own direct call
# was the only thing in the file this matched, so the backup had been passing
# on a neighbour's line (L135). Their going through BlockingWork is proved by
# LaunchBackupOutcomeTests, which reads back the deadline each wait was given.
#
# ovation#559: AND EACH ONE IN ITS OWN CLOSURE. One match anywhere in the file
# is satisfied by any single heavy step, so a change moving the backup back onto
# the main actor stayed green while the re-check's line answered for it. Each
# closure the sequence is given is found by its label, `takeBackup:` as the
# entry point passes it or `.takeBackup =` as a fixture assigns it, its body is
# read to its own closing brace, and the match must be inside that body. Both
# are required by StoreLaunchSequence's initializer, so a closure this cannot
# find is refused rather than passed: it has moved somewhere this does not read.
HEAVY_WORK_LEAVES_THE_MAIN_ACTOR = re.compile(
    r"\b(?:BlockingWork\.run|LaunchBackupOutcome\.(?:run|reverify))\b")
HEAVY_CLOSURES = ("takeBackup", "reverifyAnArchive")


def insides(code, opening, opens, closes):
    bodies = []
    for found in re.finditer(opening, code):
        start = found.end()
        depth, i, in_string = 1, start, False
        while i < len(code) and depth:
            c = code[i]
            if in_string:
                if c == "\\":
                    i += 1
                elif c == '"':
                    in_string = False
            elif c == '"':
                in_string = True
            elif c == opens:
                depth += 1
            elif c == closes:
                depth -= 1
            i += 1
        bodies.append(code[start:i - 1] if depth == 0 else code[start:])
    return bodies


def closure_bodies(code, label):
    return insides(code, r"\b%s\s*[:=]\s*\{" % re.escape(label), "{", "}")


def window_calls(code):
    return insides(code, r"\bRootView\s*\(", "(", ")")


# ovation#231, ovation#247. BOTH SHIPPED WITH TESTS AND NOTHING PRESENTED EITHER.
# BackupSettingsPresenter had seven passing cases and no window, so a backup
# folder could not be chosen and no backup had ever been taken; RestorePresenter
# had seven more and no view at all. That is built is not wired (L3), and it
# survived because a surface nothing presents is invisible to every test that is
# not about presenting it (L546). This is the only thing that can see it.
# ovation#45. The hourly look in Gmail is the only way a send that lost touch
# is ever settled by itself, and SentFolderCheck's own tests run it through
# `run()`, so they pass whether or not anything starts it. The start lives here,
# in the one file no test compiles. The object built must be the one started:
# another object's `.start()` does not answer for it.
BUILDS_THE_SENT_FOLDER_CHECK = re.compile(r"\b(\w+)\s*=\s*SentFolderCheck\s*\(")
HANDS_ON_THE_SIGN_IN = re.compile(r"\bsignIn:\s*(\w+)\??\.signIn\b")
OFFERS_SETTINGS = re.compile(r"\bSettings\s*\{")
OFFERS_THE_BACKUP_PANE = re.compile(r"\bBackupSettingsPresenter\s*\(")


def fail(code, message):
    print("check-launch-sequence-wired: " + message, file=sys.stderr)
    sys.exit(code)


def main():
    if not os.path.isfile(ENTRY):
        fail(4, "the entry point is not at %s, so nothing was checked. That is not "
                "a clean run: it means this guard has lost its subject." % ENTRY)

    with open(ENTRY, encoding="utf-8") as handle:
        source = handle.read()

    code = swift_code.code_only(source)

    if "@main" not in code:
        fail(4, "%s carries no @main, so it is not the entry point any more and this "
                "guard is pointed at the wrong file." % ENTRY)

    if not CONSTRUCTS.search(code):
        fail(1, "%s never builds a StoreLaunchSequence. The store is opened without "
                "identifying it first, which is how Core Data creates its tables "
                "inside another app's database and reports nothing wrong." % ENTRY)

    if not RUNS.search(code):
        fail(3, "%s builds a StoreLaunchSequence and never calls run(now:). That is "
                "the exact shape of the defect this guard exists for: the parts "
                "present, the protection absent." % ENTRY)

    # ovation#84. Two copies over one store are two writers of Dan's invoices,
    # and every serialized writer Ovation has serializes within ONE process, so
    # nothing inside them can see a second one. ASKING is not enough: the answer
    # has to gate the sequence, because standing aside AFTER checkpointing,
    # backing up and opening is standing aside after doing the dangerous part.
    if not ASKS_ABOUT_SECOND_COPY.search(code):
        fail(11, "%s never asks SecondInstance.check whether another copy is running. "
                "Two copies over one store are two writers of the same invoices, and "
                "the serialized writers cannot see each other across processes." % ENTRY)

    if not HONOURS_SECOND_COPY.search(code):
        fail(11, "%s asks whether another copy is running and never reads the answer. "
                "The check is present and the protection is absent, which is the same "
                "shape as building the sequence and not running it." % ENTRY)

    if not TAKES_THE_OPENED_STORE.search(code):
        fail(5, "%s never takes the store the sequence opened, so nothing after launch "
                "can read it. The year end export control would be a menu item that "
                "does nothing, and opening a second container instead would be a "
                "second writer over one file." % ENTRY)

    if not RUNS_FROM_A_TASK.search(code):
        fail(6, "%s runs the launch sequence without a task, so it is back inside "
                "init and the window does not exist while it works. A slow backup "
                "and an app that will not start then look identical, and there is "
                "nowhere to say which it is (ovation#246)." % ENTRY)

    if not RUNS_ONLY_ONCE.search(code):
        fail(6, "%s runs the launch from a task and nothing stops it running twice. "
                "A second run opens a second container over one file, which is two "
                "writers of Dan's invoices: the thing the second copy check exists "
                "to prevent, arriving from inside one process (ovation#84)." % ENTRY)

    for label in HEAVY_CLOSURES:
        bodies = closure_bodies(code, label)
        if not bodies:
            fail(6, "%s gives the launch sequence no %s closure this guard can find, "
                    "so whether that step leaves the main actor was not judged. The "
                    "sequence requires one, so it has moved somewhere this does not "
                    "read, and that is not a pass (ovation#559)." % (ENTRY, label))
        for body in bodies:
            if not HEAVY_WORK_LEAVES_THE_MAIN_ACTOR.search(body):
                fail(6, "%s keeps the heavy work of its %s closure on the main actor: "
                        "nothing in that closure reaches BlockingWork or a "
                        "LaunchBackupOutcome helper, so a slow copy leaves the window "
                        "up and frozen. Another step leaving the main actor does not "
                        "answer for this one (ovation#246, ovation#559)." % (ENTRY, label))

    if not OFFERS_SETTINGS.search(code):
        fail(7, "%s has no Settings scene, so there is nowhere to choose a backup "
                "folder. Without one no backup is ever taken and most of the "
                "backup milestone is inert (ovation#231)." % ENTRY)

    if not OFFERS_THE_BACKUP_PANE.search(code):
        fail(7, "%s has a Settings scene that never builds the backups pane, so the "
                "folder still cannot be chosen. The presenter passing its own tests "
                "says nothing about whether anything presents it (L3, L546)." % ENTRY)

    built = BUILDS_THE_SENT_FOLDER_CHECK.findall(code)
    if not built:
        fail(8, "%s never builds a SentFolderCheck, so Gmail is never read for a "
                "send that lost touch with it, and one that went out waits for Dan "
                "(ovation#45)." % ENTRY)
    if not any(re.search(r"\b%s\??\.start\s*\(\s*\)" % re.escape(name), code) for name in built):
        fail(8, "%s builds a SentFolderCheck and never starts it. Its tests run it "
                "directly, so they pass while the app never reads Gmail again at all "
                "(ovation#45)." % ENTRY)

    kept = set(built) | {
        keeper for name in built
        for keeper in re.findall(r"\b(\w+)\s*=\s*%s\b(?!\s*[.(?])" % re.escape(name), code)}
    handed = {name for call in window_calls(code) for name in HANDS_ON_THE_SIGN_IN.findall(call)}
    if not kept & handed:
        fail(9, "%s never hands the window the sent folder check's sign in, so Gmail "
                "signed out is said with no way to sign in beside it, and every view "
                "test still passes because each hands one over itself (ovation#1224)." % ENTRY)

    if not any(re.search(r"\b%s\??\.lookIfSignedInSince\s*\(\s*\)" % re.escape(name), body)
               for name in kept for body in closure_bodies(code, "loadSignature")):
        fail(10, "%s starts no look when the review sheet signs in to Gmail, so an "
                 "email waiting to be found waits up to an hour longer, and Gmail "
                 "signed out stands beside a sign in that worked (ovation#1224)." % ENTRY)

    print("OK: the entry point builds the launch sequence, runs it once from a task, "
          "keeps the heavy work off the main actor, stands aside for a second "
          "running copy, takes the store it opened, offers the backups pane, "
          "starts the sent folder check, hands the window its sign in, and looks "
          "again when the review sheet signs in.")


# An error nobody named is not this check's finding: it answers 4, which the
# push gate reads as could not measure, never python's own 1 (ovation#1294).
try:
    main()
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
