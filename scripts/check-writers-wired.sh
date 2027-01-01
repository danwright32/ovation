''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a writer, or a writer's method, that the app never uses, unless it is listed with its issue.

    check-writers-wired.sh

ovation#441. InvoiceNumberAllocator, InvoiceCloser and PaymentAllocator were each
built as a @ModelActor with its own tests and called by nothing in the app, so each
read as done from every angle except the one that counts (L3: built is not wired),
and the backlog read through the domain layer said the milestone was further along
than it is. Found by accident, twice.

WHAT COUNTS AS USED: the type's name referenced, constructed or through a static
member, in a Swift file of the app other than its own. A test is not the app. A
type nothing in the app ever names cannot have a caller.

EACH METHOD OF A WRITER THE APP USES, ovation#957. A new method on a writer that is
already wired passed with nothing calling it. So every method a writer declares,
in its own braces or in an extension, that is not private is judged too. Method
names collide (`cancel`, `release` and `allocate` are all ordinary words), so a
call counts only where it can be the writer's: in a file that declares the writer
or extends it, `name(` alone or on `self`, `Self`, the type or a new writer, and in
another file of the app that names the writer or a protocol it adopts, `.name(`. Calls
are read from code alone, through scripts/lib/swift_code.py: a call in a comment
or a string is not one.

THE LIST OF THE LEGITIMATELY UNWIRED is scripts/unwired-writers.tsv, one writer, or
one `Writer.method`, per line with the issue that wires it and why: a writer
landing a commit before its screen is ordinary. An entry with no issue is refused,
because an exemption must say what ends it (L129, L233), and an entry for a writer
that is now wired, a method that is now called, or a method its writer no longer
declares is refused as stale, or the list would go on excusing what no longer
needs it (L346). Each listed writer and method is still printed, with its issue,
so the list is read.

A SEAM ONLY THE TESTS CALL is no screen's to call, so no issue ends it: a method
a suite uses to open a race on purpose (`PaymentAllocator.setBeforeWriting`). It
is listed with `tests` where the issue goes, and is refused once no test calls
it, since then nothing does, and once the app calls it. The tests are the Swift
under a folder named for tests, OvationTestSupport and vendor, which only the
test targets compile, so a call from any of them is not the app's.

THE SECOND HALF OF THE JOURNEY, ovation#485. A writer the app constructs can still
never reach Dan. Each invoice write is built in the app as a closure and passed
down by name, OvationApp to RootView to ShellView to the screen or the Edit menu,
and nil is a legitimate value at every layer, meaning this launch has no store. So
a layer that forgets one draws exactly the screen of a launch that cannot write,
and a lost menu action leaves an entry present, enabled and doing nothing. The
hops from RootView down are driven for real by
OvationHostedTests/WritersReachTheScreenTests.swift. The hop above it cannot be,
because an App's scene cannot be built in a test, so it is judged here:

  - every optional closure RootView declares, each write and also the reading of an
    invoice's screen and the opener behind Open PDF (ovation#949), is passed by
    every call that builds RootView, and not as a literal nil;
  - that call reads an invoice's screen, and passes it the documents folder the
    sent PDFs are kept in, not a literal nil;
  - that call passes the Edit menu's command object as `edits:`;
  - every action the menu's command object declares, InvoiceEditCommand's closure
    properties, is READ back through that same object in the file that builds
    RootView, which is where the menu is declared.

The list of writers is read off RootView and the list of actions off
InvoiceEditCommand, never typed here, so the next one added is judged without
anybody remembering to add it (L41, L96). The read is matched through the object
passed as `edits:` rather than by the action's bare name, because a writer's own
method shares it (`InvoiceReferralCreditWriter.applyReferralCredit`) and counting
that passed a menu action nothing reads.

Exit codes: 0 every writer and method used or listed and every closure passed on,
1 an unwired writer or uncalled method unlisted, a listing with no issue, a stale
listing, or a closure or menu action the app drops, 2 nothing could be judged,
4 this check stopped on an error it did not expect.
"""
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
import swift_code  # noqa: E402

ROOT = os.environ.get("OVATION_WRITERS_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISTING = os.path.join(ROOT, "scripts", "unwired-writers.tsv")
SKIP_DIRS = {".git", "DerivedData", "build", "worktrees", "node_modules", "scripts", "docs"}
ONLY_THE_TESTS_COMPILE = {"OvationTestSupport", "vendor"}
SEAM = "tests"
WRITER = re.compile(r'@ModelActor\s+(?:public\s+|final\s+)*(?:actor|class)\s+([A-Z][A-Za-z0-9_]*)')
METHOD = re.compile(r'[{}]|\bfunc\s+([A-Za-z_][A-Za-z0-9_]*)')
HIDDEN = re.compile(r'\b(?:private|fileprivate)\b')


def bodies(code, name):
    found = []
    opening = re.compile(r'\b(?:actor|class|extension)\s+' + re.escape(name) + r'\b([^{;]*)\{')
    for match in opening.finditer(code):
        depth, index = 1, match.end()
        while index < len(code) and depth:
            depth += {"{": 1, "}": -1}.get(code[index], 0)
            index += 1
        adopted = re.findall(r'[A-Z][A-Za-z0-9_]*', match.group(1).split(" where ")[0])
        found.append((adopted, code[match.end():index - 1]))
    return found


def methods_of(body):
    names, depth = set(), 0
    for match in METHOD.finditer(body):
        if match.group(0) == "{":
            depth += 1
        elif match.group(0) == "}":
            depth -= 1
        elif depth == 0:
            line = body[body.rfind("\n", 0, match.start()) + 1:match.start()]
            if not HIDDEN.search(line):
                names.add(match.group(1))
    return names


def judge_methods(code, tests, writers, unwired, listed, problems):
    judged = 0
    declared = {}
    for name in sorted(writers):
        if name in unwired:
            continue
        own, adopted, methods = set(), set(), set()
        for path, text in code.items():
            for protocols, body in bodies(text, name):
                own.add(path)
                adopted.update(protocols)
                methods.update(methods_of(body))
        declared[name] = methods
        names_it = re.compile(r'\b(?:' + "|".join(re.escape(each) for each in sorted(adopted | {name})) + r')\b')
        for method in sorted(methods):
            judged += 1
            itself = r'\b(?:self|Self|%s(?:\s*\((?:[^()]|\([^()]*\))*\))?)' % re.escape(name)
            inside = re.compile(r'(?:(?<![\w.])|' + itself + r'\s*[?!]?\s*\.\s*)' + re.escape(method) + r'\s*[({]')
            outside = re.compile(r'\.' + re.escape(method) + r'\s*[({]')
            called = any(
                not re.search(r'\bfunc\s+\Z', text[:match.start()])
                for path in own for text in [code[path]] for match in inside.finditer(text)
            ) or any(
                outside.search(text) and names_it.search(text)
                for path, text in code.items() if path not in own
            )
            entry = "%s.%s" % (name, method)
            if called and entry in listed:
                problems.append("%s is called by the app now, so remove it from scripts/unwired-writers.tsv." % entry)
            elif not called and entry in listed:
                if listed[entry][0] == SEAM and not any(outside.search(text) for text in tests):
                    problems.append("%s is listed as a seam the tests call and no test calls it, so nothing "
                                    "calls it at all. Remove the method, or list it with the issue that "
                                    "will call it." % entry)
                    continue
                print("  UNCALLED, LISTED  %s: %s (%s)" % ((entry,) + listed[entry]))
            elif not called:
                problems.append("%s is a writer method nothing in the app calls. Call it from the screen it "
                                "is for, or list it in scripts/unwired-writers.tsv as %s with the issue "
                                "that will." % (entry, entry))
    for entry in sorted(listed):
        name, dot, method = entry.partition(".")
        if dot and name in declared and method not in declared[name]:
            problems.append("%s declares no %s that is not private, so remove %s from "
                            "scripts/unwired-writers.tsv." % (name, method, entry))
        elif dot and name in unwired and name in listed:
            problems.append("%s is listed whole, so remove %s from scripts/unwired-writers.tsv. The writer's "
                            "own line covers every method it has." % (name, entry))
        elif name not in writers:
            problems.append("%s is not a writer the app declares, so remove %s from "
                            "scripts/unwired-writers.tsv." % (name, entry))
    return judged


def swift_sources(of_the_app):
    def walk(folder, in_tests):
        for entry in sorted(os.scandir(folder), key=lambda each: each.name):
            if entry.is_dir(follow_symlinks=False):
                if entry.name not in SKIP_DIRS:
                    yield from walk(entry.path, in_tests or entry.name.endswith("Tests")
                                    or entry.name in ONLY_THE_TESTS_COMPILE)
            elif entry.name.endswith(".swift") and in_tests != of_the_app:
                yield entry.path
    return walk(ROOT, False)


def app_sources():
    return swift_sources(True)


def declaring(sources, pattern, what):
    """The one source declaring `what`, or an exit code. More than one is refused
    rather than picking one, because two declarations means this cannot tell which
    the app uses (L521)."""
    found = [path for path, text in sources.items() if re.search(pattern, text)]
    if len(found) != 1:
        print("CANNOT MEASURE: expected one declaration of %s, found %d, so the closures it "
              "passes down were not judged." % (what, len(found)))
        return 2
    return found[0]


def call_arguments(text, name):
    """The argument text of every call `name(...)` in `text`, by counting brackets.
    Comments are already gone, and a bracket inside a string literal is rare here."""
    calls = []
    for match in re.finditer(r'\b' + re.escape(name) + r'\s*\(', text):
        depth, start = 1, match.end()
        for index in range(start, len(text)):
            if text[index] in "([{":
                depth += 1
            elif text[index] in ")]}":
                depth -= 1
                if depth == 0:
                    calls.append(text[start:index])
                    break
    return calls


def judge_passed_down(sources):
    """ovation#485. The problems with the closures the app passes RootView and the
    menu actions it reads back, or an exit code where it could not judge."""
    root = declaring(sources, r'\bstruct\s+RootView\b', "RootView")
    if isinstance(root, int):
        return root
    command = declaring(sources, r'\bclass\s+InvoiceEditCommand\b', "InvoiceEditCommand")
    if isinstance(command, int):
        return command

    # EVERY OPTIONAL CLOSURE, not only the ones named write (ovation#949): the opener
    # behind Open PDF and the reading of an invoice's screen travel the same way and
    # are lost the same way. A closure with a default is not optional and is not
    # matched, because the app need not pass it.
    writers = sorted(set(re.findall(r'\bvar\s+([a-z][A-Za-z0-9_]*)\s*:\s*\(\(', sources[root])))
    if not writers:
        print("CANNOT MEASURE: RootView declares no closure the app must pass, so none was judged.")
        return 2
    actions = sorted(set(re.findall(r'\bvar\s+([a-z][A-Za-z0-9_]*)\s*:\s*\(\(', sources[command])))
    if not actions:
        print("CANNOT MEASURE: InvoiceEditCommand declares no action, so none was judged.")
        return 2

    problems = []
    builders = [(path, call) for path, text in sources.items() if path != root
                for call in call_arguments(text, "RootView")]
    if not builders:
        return ["Nothing in the app builds RootView, so no writer can reach the screen."]
    for path, call in builders:
        where = os.path.relpath(path, ROOT)
        for name in writers:
            given = re.search(r'\b' + name + r'\s*:\s*(\S+)', call)
            if not given or re.match(r'nil\b', given.group(1)):
                problems.append("%s builds RootView without passing %s, so the control it "
                                "is for is never drawn, or is drawn and does nothing "
                                "(ovation#485)." % (where, name))
        # ovation#949. WHERE THE SENT PDFS ARE KEPT is handed to the reading of an
        # invoice's screen, inside the closure that opens one. Nil there is a
        # legitimate value, a launch that may touch nothing real, so a literal nil
        # draws a history in which every kept PDF says there is no documents folder.
        screens = call_arguments(call, "screen")
        if not screens:
            problems.append("%s reads no invoice's screen where it builds RootView, so the "
                            "documents folder that screen is given was not judged "
                            "(ovation#949)." % where)
        for screen in screens:
            folder = re.search(r'\bdocumentsRoot\s*:\s*(\S+)', screen)
            if not folder or re.match(r'nil\b', folder.group(1)):
                problems.append("%s reads an invoice's screen without passing documentsRoot, "
                                "so no kept PDF could be opened from its history "
                                "(ovation#949)." % where)
        edits = re.search(r'\bedits\s*:\s*([A-Za-z_][A-Za-z0-9_]*)', call)
        if not edits or edits.group(1) == "nil":
            problems.append("%s builds RootView without passing the Edit menu's command as "
                            "edits:, so the menu cannot act on the invoice on screen." % where)
            continue
        for action in actions:
            read = re.compile(r'\b' + re.escape(edits.group(1)) + r'\??\.' + action
                              + r'\b(?!\s*=[^=])')
            if not read.search(sources[path]):
                problems.append("%s never reads %s.%s, so that Edit menu entry does nothing "
                                "when pressed (ovation#485)." % (where, edits.group(1), action))
    return problems


def main():
    sources = {}
    code = {}
    for path in app_sources():
        try:
            with open(path, encoding="utf-8") as handle:
                read = swift_code.Source(handle.read())
            sources[path] = read.without_comments()
            code[path] = read.code_only()
        except (OSError, UnicodeDecodeError) as why:
            print("CANNOT MEASURE: %s could not be read: %s" % (path, why))
            return 2
    writers = {}
    for path, text in sources.items():
        for match in WRITER.finditer(text):
            writers[match.group(1)] = path
    if not writers:
        print("CANNOT MEASURE: no @ModelActor writer was found under %s, so nothing was judged." % ROOT)
        return 2

    listed = {}
    problems = []
    if os.path.exists(LISTING):
        with open(LISTING, encoding="utf-8") as handle:
            for number, line in enumerate(handle, 1):
                line = line.rstrip("\n")
                if not line.strip() or line.startswith("#"):
                    continue
                cells = line.split("\t")
                name = cells[0].strip()
                issue = cells[1].strip() if len(cells) > 1 else ""
                reason = cells[2].strip() if len(cells) > 2 else ""
                a_seam = issue == SEAM and "." in name
                if not (re.match(r'^ovation#[0-9]+$', issue) or a_seam) or not reason:
                    problems.append("scripts/unwired-writers.tsv line %d lists %s with no issue that wires it, or no reason."
                                    % (number, name or "a writer"))
                    continue
                listed[name] = (issue, reason)

    unwired = []
    for name, own in sorted(writers.items()):
        used = re.compile(r'\b' + re.escape(name) + r'\s*[(.]')
        if any(used.search(text) for path, text in sources.items() if path != own):
            if name in listed:
                problems.append("%s is used by the app now, so remove it from scripts/unwired-writers.tsv." % name)
            continue
        unwired.append(name)

    for name in unwired:
        if name in listed:
            issue, reason = listed[name]
            print("  UNWIRED, LISTED  %s: %s (%s)" % (name, issue, reason))
        else:
            problems.append("%s is a writer nothing in the app uses. Wire it, or list it in "
                            "scripts/unwired-writers.tsv with the issue that will." % name)

    tests = []
    if any(issue == SEAM for issue, _ in listed.values()):
        tests = [swift_code.code_only(swift_code.read(path)) for path in swift_sources(False)]
    methods = judge_methods(code, tests, writers, set(unwired), listed, problems)

    passed_down = judge_passed_down(sources)
    if isinstance(passed_down, int):
        return passed_down
    problems.extend(passed_down)

    if problems:
        for problem in problems:
            print("  REFUSED  " + problem)
        print("REFUSED: %d problem(s) with the app's writers." % len(problems))
        return 1
    print("OK: %d writer(s) judged; every one is used by the app or listed with its issue." % len(writers))
    print("OK: %d method(s) judged on the writers the app uses; every one is called by the app or "
          "listed with its issue." % methods)
    print("OK: every closure RootView is given is passed by the app, the invoice's screen is read "
          "with its documents folder, and every Edit menu action is read.")
    return 0


# An error nobody named is not this check's finding: it answers 4, which the
# push gate reads as could not measure, never python's own 1 (ovation#1294).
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
