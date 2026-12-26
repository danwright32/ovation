#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
# Started with bash, the line above runs this file under python3 instead (ovation#257).
__doc__ = """Refuse a construct Ovation has ruled out, anywhere in its app sources,
and three more in its tests (rules nine, eleven and fourteen).

ovation#53 (plan 1.4) and ovation#54 (plan 1.5). ONE scanner, several rules.
The rules share the walk, the comment stripping, the word boundary matching, the
allowlist and every refusal; only the tokens and the sentence differ. A second
script for the second rule would have shared the DATA while copying the LOGIC,
which is not consolidation (L370).

RULE ONE, FLOATING POINT MONEY (plan 1.4). `Money` carries no floating point
constructor at all, so the mistake cannot be written INSIDE the money type. That
says nothing about a `Double` declared anywhere else, and a rule stated only in a
header is enforced by nothing while reading as binding (L27, L407).

RULE TWO, THE AMBIENT CALENDAR (plan 1.5). Every business date goes through
`BusinessCalendar`, pinned to America/New_York. The second calendar does not
arrive as a decision; it arrives inside a convenience somebody adds later (L39).

RULE THREE, BLOCKING WORK ON THE COOPERATIVE POOL (plan 1.9, ovation#85). Ported
IN SUBSTANCE from danwright32/downbeat Downbeat/DownbeatTests/
CooperativePoolTests.swift @ 66966ccf9bab12427fff9949cf566d188616bafe, and
deliberately NOT line by line, which is recorded here because a port that changes
shape has to say so.

Downbeat's is a Swift suite carrying its own file walk, its own comment stripper
borrowed from a third suite, and its own "there are sources to check" floor.
Ovation already has all three, here, and they are the parts most easily got
subtly wrong. Copying the suite would have shared the DATA (one token) while
copying the LOGIC beside it, which is not consolidation and is the exact defect
this file's own header cites (L370). What survives the port unchanged is
everything that MATTERS about the original: the token, the empty exemption list,
the reason each exemption must carry, comments stripped so the file explaining
the trap is not itself the first violation, and the scope.

THE SCOPE IS THE SAME AND SO IS ITS REASON. Downbeat scans app sources only,
because a test suite that starves itself fails loudly and immediately, which is
its own report, and the harm being guarded against is an app that goes quiet in
Dan's hands. Ovation's scan root is the app sources, so that holds without
anything being added.

WHY IT MATTERS HERE SPECIFICALLY, in the plan's own words: "Ovation runs Vision
on every receipt, so this defect is otherwise pre-ordained." Vision on a receipt
image blocks, and so does a keychain read (ovation#76).

RULE FOUR, DISK WORK WHILE DRAWING (ovation#255). Written after the same mistake
was made twice in one file in one evening, in the Settings window (ovation#247):
the archive list, which VERIFIES every backup by hashing every file in it, was
read from a view's body, and an archive's manifest was read from a confirmation
dialog's message. A body is re-evaluated constantly, on the main thread, so both
put disk work on the drawing thread on every redraw, which on a folder that syncs
to a NAS is a frozen window: the defect ovation#246 exists to prevent. Neither
was caught by anything, and the class reads as harmless at every call site,
because a body "just describes the screen" and a read there looks like a getter.

It is the one rule with a SCOPE rather than a token list, because the same call
is right in one place and wrong in another. It applies only in a file declaring
a SwiftUI view, and only inside the code that DRAWS: `body`, anything declared
to return `some View`, anything marked `@ViewBuilder`, and every computed
property, since those are what a body reads. Inside that, the closures a press
or an appearance runs are NOT drawing and are skipped: a Button's action,
`.task`, `.onAppear`, `.onDisappear`, `.onChange`, `.onReceive`, `.onSubmit`,
`.onTapGesture`, `.refreshable`, and anything passed as `action:`. A Button's
label still is drawing.

It names the READERS rather than every filesystem call: Ovation's own backup
and store readers, which are short, live here and are what actually cost
something, plus `FileManager` and a read `contentsOf:` a URL. Every reader in
its pattern has a call in `DRAWING_RULE["readers"]`, which the suite writes into
a body (refused) and into an action (allowed), so the scope is seen to fail in
both directions before it is trusted (L1).

Its known gaps, stated rather than discovered: a plain `func` a body calls is not
followed into; an extension of a view that does not restate the conformance is
not recognised as a view; a computed property on some OTHER type in a file that
also declares a view is treated as drawing; and a multi line string literal
holding a brace can end a region early. The alternative to all four is a Swift
parser.

RULE FIVE, THE INVOICE IS NOT THE SEND GATE (ovation#384). `Invoice.maySend`
was `refusals.isEmpty` over the invoice's own refusals, and since ovation#319
that is HALF the question: two of the reasons an invoice may not go out live in
Settings, on the footer, and the invoice cannot see them. Nothing in the app
used it, which is why this is a rule rather than a bug report: the harm was
entirely ahead, in ovation#42's send path, where somebody reaches for a property
called `maySend` and waves through an invoice whose page cannot say how to pay
it. The property is gone and the token is forbidden, because a comment saying it
is not the send gate is enforced by nothing while sitting there reading as
binding (L407), and the NAME is what a caller acts on (L263, L176).

RULE SIX, THE CHARGED AMOUNT ADDED UP ON ITS OWN (ovation#956). What an invoice
charges is `InvoicePricing.charged`, worked out once in `InvoiceCharges.pricing`
and read as `invoice.pricing` or `invoice.charges.pricing`. Adding up the stored
lines' own amounts gives a different figure: a line's own amount prices it through
the shoot it links to, and the charges price it through the shoot of that id among
the invoice's shoots, so where those differ a decision made on the sum disagrees
with the total the invoice prints.

It is a PATTERN rather than a token list, because the thing refused is a shape:
a collection of stored lines (`lineItems`, `orderedLineItems`) with an amount
read off each member on the same line, as `\\.amount` or `$0.amount`. One line's
amount on its own (`lineItems.first?.amount`) is not a total and is not refused.
Every shape in `CHARGED_SUM_RULE["shapes"]`
is planted by the suite and must be refused (L1).

Its known gaps, stated rather than discovered: a sum written across several
lines, a `for` loop adding each line's amount, a closure naming its parameter
(`{ line in line.amount }`), and the lines first bound to another name are all
missed. The alternative is a Swift parser.

RULE SEVEN, THE AMOUNT STILL OWED READ RAW (ovation#959). `amountOutstanding`
is the invoice's total less what is applied to it, and it goes below nothing
once more money is applied than the invoice comes to. What a person is shown is
`amountDue`, the same figure floored at $0.00 once on the invoice, so no two
surfaces can state two answers for one invoice. The raw figure is real money and stays where arithmetic and the record
need it: the token is refused in every file outside `Domain/` and `Export/`,
so a folder added for a new screen is covered without being named here. Every
shape in `RAW_OWED_RULE["shapes"]` is planted by the suite in folders that
refuse it and folders that allow it (L1).

Its known gaps, stated rather than discovered: the figure worked out again by
hand (`invoice.total - invoice.amountPaid`), a raw value carried out of Domain
under another name and shown, and a file in Domain or Export that draws for a
person are all missed. It reads the folder, not what the code does with it.

RULE EIGHT, A PICK FROM A LIST WITH NO ORDER (ovation#954). A SwiftData to-many
(`allocations`, `payments`, `invoices`, `lineItems`, `shoots`, `refunds`,
`sentMessages`, `referralEntries`, and `activeAllocations`, which filters one)
comes back in no fixed order, so `.first` or `.last` of it names whichever member
the store happened to give, and can name another on the next read. The Clients
screen's `Overpaid on invoice N` was one such pick.

It follows the EXPRESSION rather than the line: from a list's name, through each
`.member`, call, trailing closure and optional chain, across line breaks, to the
end of the expression. A `.first` or `.last` reached before any `sorted`, `min` or
`max` is refused, whether bare, `.first { }` or `.first(where:)`. One lookup is
let through: `first(where:)` whose whole closure is `$0.id == x` or
`$0.persistentModelID == x`, which names at most one member whatever the order.
Every shape in `UNORDERED_PICK_RULE["shapes"]` is planted by the suite and must be
refused, and every one in `["allowed"]` must pass (L1).

Its known gaps, stated rather than discovered: it reads NAMES, not types, so a
plain array that happens to carry one of these names is refused too, and is
written with its order named; a list bound to another name first
(`let shares = payment.allocations` then `shares.first`) is missed; a list read
without a dot inside its own model (`allocations.first` in `Payment`) is missed;
so are a subscript (`[0]`), `prefix`, `dropFirst` and `randomElement`, and a
`for` loop that breaks on its first member. The alternative is a Swift parser.

RULE NINE, A SCRATCH STORE DELETED BY HAND (ovation#973). One of the two rules
that read the TEST sources, rule eleven being the other, and no rule reading the
app reads them. A store's file closes late once
its container is released, so a test that removes its store's folder itself can
remove it while SQLite still has the file open. SQLite reports that as "vnode
unlinked while in use" and the test runner refuses the whole run, though every
case passed (ovation#967). `ScratchStore.with` runs a case and deletes its
folder only once nothing holds a file in it, so every test that puts a store on
disk runs inside it, and this rule keeps a second way of cleaning up from
coming back.

It is a PAIR rather than a token. A file under the test sources that opens a
store on disk (`ModelContainer(`, `container(at:`, `sqlite3_open`,
`EarlierVersionStore`) may not also delete by hand (`removeItem`, `trashItem`).
Each finding is a deletion, and the file opening a store is what puts it under
the rule. `ScratchStore.swift` at the top of a folder of tests is the helper,
where the one deletion lives. Every line in the rule's `opens` and `deletions`
is planted by the suite beside the plainest line of the other list (L1).

Its known gaps, stated rather than discovered: a store opened by a helper in
another file, so the file itself names no opener; a deletion made by a helper
in another file; a store file moved or written over rather than deleted; and a
container built in memory, which reads as one on disk, so a file building one
and deleting something else is refused until it carries an exemption with its
reason. It reads the file, not what the folder holds.

RULE TEN, BLOCKING WORK ON THE SHARED DISPATCH POOL (ovation#972). Dispatch's
global queues share one pool of threads, and it stops growing at a ceiling:
`kern.wq_max_constrained_threads`, 64 on the Mac this was measured on. Once
that many threads are waiting, nothing else queued on a global queue runs. A
thread that waits holds its place in that pool for as long as it waits, so the
rule refuses what puts blocking work there and what makes a thread wait:
`DispatchQueue.global`, the same queue written `.global(` where its type is
inferred or sits on the line above, `concurrentPerform`, a `.wait(` that is not
awaited (a semaphore's, a group's, a condition's), and `.sync` or
`.asyncAndWait` onto a queue. Work that blocks goes through `BlockingWork`,
which starts a thread for it.

NO FILE IS EXEMPT BY BEING THE HELPER. `App/BlockingWork.swift` holds none of
these, and it is read like every other file, so the pool cannot come back at
the one place every blocking call goes through. Every line in
`SHARED_POOL_RULE["shapes"]` is planted by the suite and must be refused, and
every one in `["allowed"]` must pass.

Its known gaps, stated rather than discovered: it reads NAMES, not types, so a
method of the app's own called `wait` or `sync` is refused too unless the line
awaits it; an `await` written on the line above its call reads as a wait that
blocks; a wait that follows another awaited call on one line is missed, and so
is a `sync` whose brace opens on the next line. A wait inside work that
`BlockingWork` already gave a thread is refused as well, because a line cannot
show where it runs, and takes an exemption with its reason. A method of the
app's own called `global` and given arguments is refused like the queue. It
does not look for a sleep, a child process waited on, a lock, a blocking read,
an `OperationQueue`, a global queue reached through a name of the app's own, or
a queue the app makes for itself.

RULE ELEVEN, A CLICK WHOSE FAILURE IS DISCARDED (ovation#922). Read in the test
sources, like rule nine. `RealClick.click` and `RealClick.sweep` throw
`NotDelivered` when a click could not reach a key window or the screen is
locked. A test that throws that away reads a click that never arrived as a
click that pressed nothing, so a case expecting no press passes on a click
nobody saw. The rule refuses a click under `try?` or `try!`: written directly
before it, with `await` or a line break between, or anywhere earlier in its
statement on that line (`#expect((try? RealClick.click(...)) != nil)`). It also
refuses a click inside a `do` block that has a `catch`, whatever the catch
holds, because a catch that records nothing passes the case and one that does
record is a second way of saying what `#expect(throws:)` already says. In the
file declaring `RealClick` a click is also read without the type's name, so the
helper cannot discard its own clicks. Every line in `["shapes"]` is planted and
must be refused, and every one in `["allowed"]` must pass (L1).

Its known gaps, stated rather than discovered: a click made by another helper
that itself discards it, unless that helper is written in the file declaring
`RealClick`; a click passed on as a function value and called later; a click
in a closure something else runs and whose error it drops (a `Task` nobody
awaits, a `Result` built and never read, a `try?` before a closure that is not
on the click's line); a `try?` cut off from its click by a `;` on the same line;
and `#expect(throws: (any Error).self)`, which accepts the click not arriving as
the outcome a case expects. A catch that rethrows or records the error is
refused too, and takes an exemption with its reason.

RULE TWELVE, A BARE SAVE (ovation#962, ovation#1013). Every write to the store
goes through `ModelContainer.saveUndoingOnFailure`, in `Persistence/UndoingSave.swift`,
which makes the write in a context of its own and drops that context when the
write throws or its save fails. A save written anywhere else saves a context the
caller keeps, so a save that fails leaves the change in it, and the caller's next
save stores it: a delete included, which `rollback()` cannot undo. The rule
refuses a call to `save()` with no arguments, by any receiver or none (`$0`,
`self`, a context), and `ModelContext.save` named without being called. The
helper's file is exempt by name, because its one save is the rule.

Its known gaps, stated rather than discovered: it reads NAMES, not types, so a
method of the app's own called `save` and taking no arguments is refused too and
takes an exemption with its reason; a save reached through another name for it
(a stored method reference made from an instance, `let commit = context.save`)
is missed, and so is one made by a framework on the app's behalf, such as a
context whose autosave is left on.

RULE THIRTEEN, A CONTEXT MADE BY HAND (ovation#1013). Every context the app
uses is made by one of two helpers in `Persistence/`: `saveUndoingOnFailure`
for a write, and `ModelContainer.reading` (or `readingAcrossAwaits`) for a read.
Each hands its context to a closure, so the context lives at least as long as
the code using what it fetched, and each turns autosave off. A context made
anywhere else is one more place that has to remember both, and the rule refuses
`ModelContext(` in the app outside the two helpers' files, which are exempt by
name. A context SwiftData itself hands the app, as a migration stage's is, is
never made with the call and so is not refused.

RULE FOURTEEN, A HOSTED SUITE WITHOUT THE WINDOW GUARD (ovation#1050). Read in the
hosted tests only, the folder whose cases put up real windows. A window a case
leaves open is handed key by AppKit where the test app is active, so a later
case's click only makes its own window key and is never answered: a case fails
for what an earlier one left (ovation#1050). `.leavesNoWindow` closes every
window a case put up however it ends and fails a case that leaves any other
window open, but only in a suite carrying it, so a suite without it is exempt
from the guard meant to catch it (L96). The rule refuses an `@Suite` whose traits
do not include `.leavesNoWindow`, and a file holding an `@Test` and no `@Suite`
at all. Every line in `["shapes"]` is planted as a file and must be refused, and
every one in `["allowed"]` must pass (L1).

Its known gaps, stated rather than discovered: a type holding an `@Test` with no
`@Suite` of its own, in a file where another type carries one, is not seen; and
a nested `@Suite` is refused without the trait, though it would inherit its
enclosing suite's.

RULE FIFTEEN, A PANEL CLOSED AS IT ASKS FOR A CHANGE (ovation#1014). A panel that
closes in the same breath it hands a change away has nowhere to say the refusal
that comes back, and what was typed in it is gone with it. The rule
reads each closure or function body, the branches of an `if` or a `switch` in it
counted as its own, and refuses one that both closes a panel and calls a closure
the same file declares as returning nothing, which is how a panel hands a change
away. A close is a call to `close` or to a function whose name starts with it, or
`nil` or `false` given to a name ending in `IsOpen`, `BeingChanged` or `Asking`.
`listIsOpen` is a list in a popover, which closes on its choice by design, and is
not a panel. A close after an `await` in the same body is on the answer, and
passes. The way to wait is `PanelAnswer`.

Its known gaps, stated rather than discovered: a closure handed in under a type
alias, or declared in another file and called by a bare name, is not seen as
handing a change away; a panel's open state under a name the endings above do not
cover is not seen as closing it; and a brace opened inside the condition of an
`if` is read as a closure of its own.

RULE SIXTEEN, A SENT MESSAGE READ AROUND ITS DOOR (ovation#1150). A reminder or
copy writes its `SentMessage` row before Gmail is asked, marked unconfirmed, so
the row names its kept PDF while the send is unknown. No reader may count it as
sent, so every read goes through the doors in `Domain/SentMessage.swift`, which
leave such a row out, and the record keepers take the door that says it holds
every row. The rule refuses the relationship `sentMessages` and a
`FetchDescriptor` of `SentMessage` in every app file but that one and the frozen
schema shapes under `Persistence/`, and lets through the relationship's own
declaration (`var sentMessages:`), which is not a read. Every line in
`["shapes"]` is planted and refused, and every one in `["allowed"]` passes (L1).

Its known gaps, stated rather than discovered: a read through a key path built
at run time, a `@Query`, or a fetch of every model by `Schema` is not seen, so
adding any of those reads around the door unrefused.

WHAT IT NEVER PRINTS: the source line. It reports the file, the line number and
the type name only. Printing the line would put whatever that line says into
transcripts and terminal scrollback, and a comment on a money line is exactly
where a client name would sit (L222).

COMMENTS ARE NOT CODE, and they are stripped from INSIDE each line rather than
the line being judged by how it starts, because one line routinely carries code
and then a comment about it (L361). This scanner has to NAME the types it
forbids in order to forbid them, and so does every file explaining the rule, so
without that the rule's own documentation would be its first violation (L245).

The known gap, stated rather than discovered: `//` inside a string literal
truncates that line early, so a forbidden construct written AFTER such a string
on the same line is missed. That is a false negative in a shape no declaration
takes, and the alternative is a Swift parser.

NOTHING SCANNED IS NOT A PASS (L98). A scanner that walks an empty or absent
root exits 0 and reads as coverage, and Ovation's own tree was five files old
when this was written.

Seams: OVATION_CONSTRUCT_SCAN_ROOT, OVATION_CONSTRUCT_ALLOWLIST and
OVATION_CONSTRUCT_TEST_ROOTS, the folders of tests rules nine, eleven and fourteen read, one to a
line. Under a seamed scan root the tests are read only where that seam names
them, so a throwaway app root never brings the real tests with it.

Exit codes, one per outcome (L11):
    0  scanned, and clean
    1  a forbidden construct is present
    2  nothing was scanned: no root, or no Swift files under it, or the same
       for a folder of tests
    3  the allowlist itself is bad
"""
import os
import re
import sys

# One rule per thing Ovation has ruled out. The suite derives its per token cases
# from this, rather than restating the tokens, so adding one here extends the
# coverage on its own and cannot leave a construct forbidden by a check nothing
# exercises (L41, L217).
RULES = (
    {
        "name": "floating point money",
        "tokens": ("Double", "Float", "Float32", "Float64", "Decimal", "NSDecimalNumber"),
        "because": (
            "Money is Int64 minor units and hours are HUNDREDTHS of an hour (plan 1.4, "
            "corrected by ovation#127). A single "
            "conversion through a floating point type is a rounding error small "
            "enough to survive review and large enough to matter across a tax year."
        ),
    },
    {
        "name": "blocking work on the cooperative pool",
        "tokens": ("Task.detached",),
        "because": (
            "The cooperative pool is about one thread per core and does not grow, "
            "so work that BLOCKS a thread never gives it back and enough of them "
            "starve every other await in the app (L241, plan 1.9). Task.detached "
            "reads like 'run this somewhere else', and somewhere else is that same "
            "fixed pool. Run work that blocks through BlockingWork, which gives it a "
            "thread of its own. Ovation runs Vision on every receipt and reads the "
            "keychain, which is exactly this shape, so the rule is that the tree "
            "stays free of it."
        ),
    },
    {
        "name": "the invoice is not the send gate",
        "tokens": ("maySend",),
        "because": (
            "The one send gate is ReviewGate.refusal(for:footer:launch:), which takes "
            "the invoice, the footer AND the launch day. Several of the reasons an invoice "
            "may not go out live in Settings rather than on the invoice, so anything "
            "reading the invoice alone answers half the question while its NAME "
            "answers all of it, and the name is what a caller acts on (L263, L176, "
            "ovation#384). Ask ReviewGate, or ask Invoice.refusals for the narrow "
            "question and say in the call site that it is the narrow one."
        ),
    },
    {
        "name": "a second Gmail call site",
        "tokens": ("GmailAuthManager(",),
        "because": (
            "ovation#425: Ovation constructs a Gmail auth manager in exactly one "
            "place, OvationGmail.authManager, which is where the approved scope "
            "list is applied and where the live credentials directory is refused "
            "for a disposable launch and for a Debug build. A second construction "
            "carries its own scope argument and its own idea of which directory to "
            "use, and neither is checked by anything: the scopes test asserts what "
            "ONE manager resolved, so a second site asking for gmail.modify would "
            "leave it green (L531, L621). Call OvationGmail.authManager, and if it "
            "refuses what you need, add the scope to its approved list knowing what "
            "that costs."
        ),
    },
    {
        "name": "a key taken from a memory address",
        "tokens": ("ObjectIdentifier",),
        "because": (
            "ovation#685 (L1019): an address names an object only while it lives, "
            "and the allocator hands it to the next object once the first is freed, "
            "which then inherits whatever was keyed on it. The invoice screen's "
            "refresh was keyed on the list's address, so a list built after a write "
            "could compare equal to the one before it and the refresh was skipped. "
            "Key on a value the object stores, a `let id = UUID()` or a counter, "
            "never on where it happens to sit in memory."
        ),
    },
    {
        "name": "a member read through an optional client",
        "tokens": (".client?.",),
        "because": (
            "ovation#497: reading `invoice.client?.member` makes the compiler lose "
            "Client's own Hashable conformance whenever the reading file and "
            "InvoiceListPresenter land in one compile job without Invoice.swift, "
            "and which files share a job moves every time an app file is added or "
            "removed. So the build fails on three lines of InvoiceListPresenter "
            "that nobody touched, as it did for ovation#510's screen. Bind the "
            "client first, `let client = invoice.client`, then read `client?.member`, "
            "which compiles in every grouping measured."
        ),
    },
    {
        "name": "ambient calendar",
        "tokens": ("Calendar.current", "NSCalendar.current", "TimeZone.current", "Locale.current"),
        "because": (
            "Every business date goes through BusinessCalendar, pinned to "
            "America/New_York (plan 1.5). The host's zone is a setting, and a tax "
            "year boundary decided by it moves when Dan travels."
        ),
    },
    {
        "name": "a long lived context beside the undoing save",
        "tokens": ("modelContext",),
        "because": (
            "ovation#1013: every write is made in a context of its own through "
            "ModelContainer.saveUndoingOnFailure, so a @ModelActor's own modelContext, "
            "and a view's environment one, is never written through. A refusal read "
            "there is a read the write never sees, made before an await in which "
            "another write can run. Ask what decides a write again inside the write, "
            "against the context it is handed, and read anything else through "
            "modelContainer.reading, which makes a context for that read."
        ),
    },
    {
        "name": "a platform date control",
        "tokens": ("DatePicker", "NSDatePicker"),
        "because": (
            "ovation#1079: a day or a time is typed into the settled design's digits "
            "field, never into the platform's own control. Use DateDigitsField for a day "
            "and TimeDigitsField for a time."
        ),
    },
    {
        "name": "a platform tooltip on the invoice screen",
        "tokens": (".help(", "toolTip", "addToolTip", "setToolTip"),
        "under": "Invoices/",
        "because": (
            "ovation#1185: why a word on the invoice screen cannot be pressed is said in "
            "the settled design's own tip, which the pointer, the keyboard and a screen "
            "reader all reach. Draw the word with FootWaitingWord."
        ),
    },
    {
        "name": "a context made by hand",
        "tokens": ("ModelContext(",),
        "because": (
            "ovation#1013: a context is made by saveUndoingOnFailure for a write and by "
            "ModelContainer.reading or readingAcrossAwaits for a read. Each hands it to "
            "a closure, so it lives as long as the code using what it fetched, with "
            "autosave off. Read inside modelContainer.reading { context in ... } instead."
        ),
    },
)

# RULE FOUR, which is scoped rather than tokenised (see the header). `readers` is
# one call per reader, written the way it appears in code, and the suite puts each
# into a body and into an action. A reader added to the pattern belongs here too,
# or it is forbidden by a check nothing exercises (L217).
DRAWING_RULE = {
    "name": "disk work while drawing",
    "readers": (
        "restore.archives()",
        "service.verify(archive: url)",
        "service.manifest(of: url)",
        "restore.consequence(of: name)",
        "restore.restore(name)",
        "service.takeBackup(now: now)",
        "service.reverifyOneArchive(now: now)",
        "service.folderBytes()",
        "service.preRestoreSnapshots()",
        "FileManager.default.fileExists(atPath: path)",
        "Data(contentsOf: url)",
        "String(contentsOf: url)",
        "StoreDocumentReferences.read(from: store)",
    ),
    "pattern": re.compile(
        r"\.(archives|verify|manifest|consequence|restore|takeBackup|reverifyOneArchive"
        r"|folderBytes|preRestoreSnapshots)\s*\("
        r"|\b(FileManager)\b"
        r"|\b(Data|String)\s*\(\s*contentsOf\s*:"
        r"|\b(StoreDocumentReferences)\b"
    ),
    "because": (
        "A SwiftUI body, anything returning some View, and the computed properties a "
        "body reads are evaluated on every redraw, on the main thread. Reading files "
        "or verifying backups there freezes the window, and worst on a folder that "
        "syncs to a NAS (ovation#255, ovation#246). Do the work once, where a press "
        "or an appearance starts it, off the main actor where it is heavy, and draw "
        "what it stored."
    ),
}

# RULE FIVE, A SCREEN WRITING THE STORE (ovation#133). Scoped like rule four, but
# to the WHOLE body of a view type rather than to the code that draws, because the
# danger here lives in exactly the place rule four skips: the closure a Button
# runs.
#
# MEASURED, 2026-09-19, macOS 26.5.1, and the measurement is why this rule and not
# a cheaper one. A context holding an object from before another context wrote to
# it clobbers that write on its next save. Fetching again REPAIRS the held object,
# but only while the context has no unsaved changes of its own; with one pending
# edit the same fetch does nothing, the held object still reads the old value, and
# the save puts it back while the screen's own edit lands, so the surface reports
# success. The standing cases are in `SwiftDataBehaviourTests` with every observed
# value in `OvationSchemaProbe`.
#
# So "screens re-read before they write" works exactly where nothing was at stake
# and fails in the one state a screen is in while Dan is working in it. The shape
# that survives is that a screen never holds a context that can write these fields
# at all: it holds what Dan is typing, and hands it to an actor at a definite
# moment. Dan chose that moment on 2026-09-20: when he leaves the field.
#
# IT IS TRUE TODAY AND THAT IS WHY IT IS WRITTEN NOW. No view in the tree holds a
# `ModelContext` or calls `save`; every store write is already inside a
# `@ModelActor` or in the launch sequence. ovation#133 says the decision has to be
# settled BEFORE a screen writes rather than after, and a rule that only lives in
# an issue is enforced by nothing (L27, L407, L621).
VIEW_STORE_RULE = {
    "name": "a screen writing the store",
    "readers": (
        "ModelContext(container)",
        "modelContext",
        "context.save()",
    ),
    "pattern": re.compile(
        r"\b(ModelContext)\s*\("
        r"|\b(modelContext)\b"
        r"|\.\s*(save)\s*\(\s*\)"
    ),
    "because": (
        "A screen that holds a writable context over an invoice puts back "
        "everything it was holding when it saves, including the fields an actor "
        "wrote while Dan was typing: the allocated invoice number, a closure, a "
        "sent observation. Nothing throws and the screen's own edit lands, so the "
        "surface reports success and the only later sign is an invoice with no "
        "number, or the same number handed out twice (ovation#133, ovation#37). "
        "A screen holds what is being typed and hands it to a @ModelActor when the "
        "field is left; it does not hold the context."
    ),
}

# RULE SIX, A TOTAL OF THE STORED LINES (ovation#956). A pattern over each line of
# code, in every file. `shapes` is one expression per line, written as it would
# appear in code, and the suite plants each one; a shape added to the pattern
# belongs here too, or it is forbidden by a check nothing exercises (L217).
CHARGED_SUM_RULE = {
    "name": "a charged amount added up on its own",
    "shapes": (
        "Money.sum(of: invoice.lineItems.map(\\.amount))",
        "Money.sum(of: invoice.orderedLineItems.map { $0.amount })",
        "invoice.lineItems.reduce(Money.zero) { $0 + $1.amount }",
    ),
    "pattern": re.compile(
        r"\b(lineItems|orderedLineItems)\b[^\n]*?(?:\\\.amount\b|\$\d+\.amount\b)"
    ),
    "because": (
        "What an invoice charges is InvoicePricing.charged, read as invoice.pricing "
        "or invoice.charges.pricing. Adding up the stored lines' own amounts prices "
        "each line through the shoot it links to, where the invoice prices it "
        "through the shoot of that id among its own shoots, so the two can differ "
        "and the figure checked is then not the figure printed (ovation#956). Read "
        "the pricing."
    ),
}

# RULE SEVEN, THE AMOUNT STILL OWED READ RAW (ovation#959). A token, refused in
# every file outside `allowed_under`. `shapes` is one line each, written as it
# would appear in code, and the suite plants each one; a shape the token stops
# catching belongs here too, or it is refused by a check nothing exercises (L217).
RAW_OWED_RULE = {
    "name": "the amount still owed read raw",
    "tokens": ("amountOutstanding",),
    "allowed_under": ("Domain/", "Export/"),
    "shapes": (
        "PDFText.money(invoice.amountOutstanding)",
        "PDFText.amount(invoice.amountOutstanding)",
        "invoice.amountOutstanding > .zero",
    ),
    "because": (
        "amountOutstanding goes below nothing once more money is applied than the "
        "invoice comes to, so two surfaces reading it raw and floored state two "
        "answers for one invoice. What a person is shown, and any decision about what "
        "to show, reads invoice.amountDue, floored once on the invoice. The raw "
        "figure is read only in Domain and Export, where it is arithmetic or the "
        "record."
    ),
}

# RULE SIXTEEN, A SENT MESSAGE READ AROUND ITS DOOR (ovation#1150). A pattern,
# refused in every app file but `door` and the frozen shapes, and not on a line
# that is the relationship's declaration. `shapes` are refused and `allowed` pass,
# one line each as it would appear in code, and the suite plants each (L217).
SENT_MESSAGE_DOOR_RULE = {
    "name": "a sent message read around its door",
    "pattern": re.compile(r"(\bsentMessages\b|\bFetchDescriptor\s*<\s*SentMessage\s*>)"),
    "declaration": re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*var\s+sentMessages\s*:"),
    "door": "Domain/SentMessage.swift",
    "frozen": re.compile(r"^Persistence/OvationSchemaV\d+Shape\.swift$"),
    "shapes": (
        "let all = invoice.sentMessages",
        "for message in invoice.sentMessages where message.kind == .reminder {",
        "let count = invoices.flatMap(\\.sentMessages).count",
        "guard !sentMessages.isEmpty else { return nil }",
        "let rows = try context.fetch(FetchDescriptor<SentMessage>())",
        "let rows = try context.fetch(FetchDescriptor< SentMessage >(predicate: nil))",
    ),
    "allowed": (
        "var sentMessages: [SentMessage] = []",
        "let all = invoice.orderedSentMessages",
        "let rows = try SentMessages.confirmed(in: context)",
        "let every = invoice.everySentMessageRow",
    ),
    "because": (
        "a reminder or copy writes its SentMessage row before Gmail answers, marked "
        "unconfirmed, so a read of the relationship or a fetch of the model counts a "
        "message that may never have gone. Read through Invoice.orderedSentMessages or "
        "SentMessages.confirmed, which leave it out, or, for a record keeper whose "
        "harmless answer counts a message that may have gone, everySentMessageRow or "
        "SentMessages.everyRow, all in Domain/SentMessage.swift."
    ),
}

# RULE EIGHT, A PICK FROM A LIST WITH NO ORDER (ovation#954). Followed through the
# expression in each file (see the header). `shapes` are refused and `allowed` pass,
# one expression per line as it would appear in code, and the suite plants each;
# a shape the follower learns belongs in one list or the other (L217).
UNORDERED_PICK_RULE = {
    "name": "a pick from a list with no order",
    "lists": ("allocations", "activeAllocations", "payments", "invoices", "lineItems",
              "shoots", "refunds", "sentMessages", "referralEntries"),
    "picks": ("first", "last"),
    "orders": ("sorted", "min", "max"),
    "shapes": (
        "payment.allocations.first",
        "invoice.lineItems.last",
        "client.payments.first { $0.amount > .zero }",
        "payment.allocations.first { $0.importBatchID == batch }?.invoice?.number",
        "invoice.allocations.first(where: { $0.isHeldMoney })",
        "invoice.shoots.first?.name",
        "payment.activeAllocations.filter { !$0.isHeldMoney }.compactMap { $0.invoice?.number }.first",
        "client.payments.first!.amount",
        "invoice.refunds.map(\\.amount).last ?? .zero",
    ),
    "allowed": (
        "invoice.orderedLineItems.first",
        "client.payments.sorted { $0.id.uuidString < $1.id.uuidString }.first",
        "payment.allocations.filter { !$0.isHeldMoney }.min { $0.id.uuidString < $1.id.uuidString }",
        "client.invoices.compactMap(\\.number).max()",
        "invoice.shoots.first(where: { $0.id == shootID })",
        "invoice.lineItems.first { $0.persistentModelID == lineID }",
        "if let shoot = invoice.shoots.first(where: { $0.id == id }) { use(shoot) }",
        "invoice.allocations.isEmpty ? nil : invoice.number",
        "invoice.refunds.count",
        "(shoot.invoice?.lineItems ?? []).count",
    ),
    "because": (
        "A SwiftData to-many comes back in no fixed order, so its first or last member "
        "is whichever the store gave this time, and a label, a choice or a refusal built "
        "on it can change between two reads of the same data (ovation#954). Name the "
        "order: sort it, or take min or max by a key that tells every member apart."
    ),
}
_UNORDERED_LIST = re.compile(
    r"\.\s*(" + "|".join(UNORDERED_PICK_RULE["lists"]) + r")\b(?!\s*[:=(])")
_IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_IDENTITY_LOOKUP = re.compile(
    r"^\(?\s*(?:where\s*:\s*)?\{\s*(?:\$0\.(?:id|persistentModelID)\s*==\s*[^{}&|?]+"
    r"|[^{}&|?]+==\s*\$0\.(?:id|persistentModelID))\s*\}\s*\)?$"
)


def _closing(text, start, opening, closing):
    depth = 0
    for index in range(start, len(text)):
        if text[index] == opening:
            depth += 1
        elif text[index] == closing:
            depth -= 1
            if depth == 0:
                return index
    return len(text) - 1


def _chain(code, index):
    """The members read off an expression from `index`, each with the text of the
    call or closure right after it, up to where the expression ends."""
    members = []
    while index < len(code):
        char = code[index]
        if char == "(":
            end = _closing(code, index, "(", ")")
            if members:
                members[-1] = (members[-1][0], members[-1][1] + code[index:end + 1])
            index = end + 1
            continue
        if char in "?!":
            following = code[index + 1:index + 2]
            if following == "." or (char == "!" and following not in ("=",)):
                index += 1
                continue
            break
        ahead = index
        while ahead < len(code) and code[ahead] in " \t\n":
            ahead += 1
        if ahead >= len(code):
            break
        if code[ahead] == ".":
            name = _IDENTIFIER.match(code, ahead + 1)
            if not name:
                break
            members.append((name.group(0), ""))
            index = name.end()
            continue
        # A trailing closure opens on the same line as what it follows. After a
        # call's own argument list, a brace opens the statement's body instead.
        if code[ahead] == "{" and "\n" not in code[index:ahead]:
            if members and members[-1][1].endswith(")"):
                break
            end = _closing(code, ahead, "{", "}")
            if members:
                members[-1] = (members[-1][0], members[-1][1] + code[ahead:end + 1])
            index = end + 1
            continue
        break
    return members


def unordered_pick_findings(lines):
    """(line number, list.pick) for every first or last member taken from a list
    with no order before anything ordered it."""
    code = blank_strings("\n".join(text for _, text in strip_comments(lines)))
    findings = []
    for hit in _UNORDERED_LIST.finditer(code):
        for member, argument in _chain(code, hit.end()):
            if member in UNORDERED_PICK_RULE["orders"]:
                break
            if member in UNORDERED_PICK_RULE["picks"]:
                if member == "first" and _IDENTITY_LOOKUP.match(argument.strip()):
                    break
                findings.append((code.count("\n", 0, hit.start()) + 1, f"{hit.group(1)}.{member}"))
                break
    return findings

# The folders of tests rules nine, eleven and fourteen read, and no other rule does.
TEST_ROOTS = ("OvationTests", "OvationHostedTests", "OvationTestSupport")

# RULE NINE, A SCRATCH STORE DELETED BY HAND (ovation#973). Read in the test
# sources only, as rule eleven is. A file is under it once it names
# an opener, and every deleter in such a file is a finding. `opens` and
# `deletions` are one line each, written as they would appear in a test, and the
# suite plants each one; a token added to either pattern belongs in its list too,
# or it is refused by a check nothing exercises (L217).
SCRATCH_STORE_RULE = {
    "name": "a scratch store deleted by hand",
    "helper": "ScratchStore.swift",
    "openers": ("ModelContainer(", "container(at:", "sqlite3_open", "sqlite3_open_v2",
                "sqlite3_open16", "EarlierVersionStore"),
    "opens": (
        "try OvationSchema.container(at: url)",
        "try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))",
        "sqlite3_open(url.path, &handle)",
        "sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)",
        "sqlite3_open16(url.path, &handle)",
        "try EarlierVersionStore.write(OvationSchemaV1.self, at: url) { _ in }",
    ),
    "deleters": ("removeItem", "trashItem"),
    "deletions": (
        "try? FileManager.default.removeItem(at: folder)",
        "try FileManager.default.removeItem(atPath: folder.path)",
        "try FileManager.default.trashItem(at: folder, resultingItemURL: nil)",
    ),
    "because": (
        "A store's file closes late once its container is released, so a folder a "
        "test removes itself can go while SQLite still has the store open. SQLite "
        "reports that as 'vnode unlinked while in use' and the test runner refuses "
        "the whole run though every case passed (ovation#967). Run the case "
        "inside ScratchStore.with, which deletes its folder only once nothing holds "
        "a file in it. A deletion that takes away something other than a store's "
        "folder belongs in a file that opens no store on disk, or carries an "
        "exemption saying what it deletes."
    ),
}

# RULE TEN, BLOCKING WORK ON THE SHARED DISPATCH POOL (ovation#972). A pattern
# over each line of code, in every app file, strings blanked. `shapes` are
# refused and `allowed` pass, one line each as it would appear in code, and the
# suite plants each; a shape the pattern learns belongs in one list or the
# other, or it is judged by a check nothing exercises.
SHARED_POOL_RULE = {
    "name": "blocking work on the shared dispatch pool",
    "shapes": (
        "DispatchQueue.global().async { copy() }",
        "DispatchQueue.global(qos: .userInitiated).async { copy() }",
        "semaphore.wait()",
        "_ = semaphore.wait(timeout: .now() + 5)",
        "group.wait()",
        "condition.wait(until: limit)",
        "queue.sync { total += 1 }",
        "DispatchQueue.main.sync { redraw() }",
        "queue.sync(execute: work)",
        "queue.sync(flags: .barrier) { total = 0 }",
        "queue.asyncAndWait { total += 1 }",
        "group.notify(queue: .global()) { copy() }",
        "let pool: DispatchQueue = .global(qos: .userInitiated)",
        ".global(qos: .utility).async { copy() }",
        "DispatchQueue.concurrentPerform(iterations: 64) { index in copy(index) }",
    ),
    "allowed": (
        "let outcome = await answer.wait()",
        "guard await gate.wait() == .asked else { return }",
        "try await gate.wait()",
        "queue.async { copy() }",
        "DispatchQueue.main.async { redraw() }",
        "group.notify(queue: .main) { redraw() }",
        "process.waitUntilExit()",
        "defaults.synchronize()",
        "await BlockingWork.untilItAnswers { copy() }",
        "let frame = proxy.frame(in: .global)",
    ),
    "pattern": re.compile(
        r"\b(DispatchQueue\s*\.\s*global)\b"
        r"|\.\s*(wait)\s*\("
        r"|\.\s*(sync|asyncAndWait)\s*[({]"
        # Where the type is inferred, or sits on the line above. The paren keeps
        # SwiftUI's `.global` coordinate space out of it.
        r"|\.\s*(global)\s*\("
        r"|\b(concurrentPerform)\b"
    ),
    "because": (
        "Dispatch's global queues share one pool of threads that stops growing at "
        "a ceiling (64 on the Mac this was measured on), and every block on a "
        "global queue in the app waits behind it, AppKit's own included. Work that "
        "blocks there, and a thread made to wait on a semaphore, a group or a sync "
        "onto a queue, holds its place for as long as it waits, so enough of them "
        "stop everything else with no error on screen (ovation#972). Run work that "
        "blocks through BlockingWork, which gives it a thread of its own, and await "
        "an answer where this waits for one."
    ),
}
_AWAITED = re.compile(r"\bawait\b")

# RULE ELEVEN, A CLICK WHOSE FAILURE IS DISCARDED (ovation#922). Read in the test
# sources only, over each file's code with comments stripped and strings blanked.
# `shapes` are refused and `allowed` pass, one line each as it would appear in a
# test, and the suite plants each; a shape the patterns learn belongs in one list
# or the other, or it is judged by a check nothing exercises.
DISCARDED_CLICK_RULE = {
    "name": "a click whose failure is discarded",
    "shapes": (
        "try? RealClick.click(at: point, in: window)",
        "try! RealClick.click(at: point, in: window)",
        "_ = try? RealClick.click(at: point, in: window)",
        "try? await RealClick.click(at: point, in: window)",
        "try? RealClick.sweep(x: x, in: window) {}",
        "let sent = try? RealClick.sweep(x: x, in: window, step: 4) {}",
        "_ = try! RealClick.sweep(x: x, in: window) {}",
        "#expect((try? RealClick.click(at: point, in: window)) != nil)",
        "_ = try? withoutFailing { try RealClick.click(at: point, in: window) }",
        "do { try RealClick.click(at: point, in: window) } catch {}",
        "do { try RealClick.sweep(x: x, in: window) {} } catch { print(error) }",
        "do { try RealClick.click(at: point, in: window) } catch let error as RealClick.NotDelivered { print(error) }",
    ),
    "allowed": (
        "try RealClick.click(at: point, in: window)",
        "try await RealClick.click(at: point, in: window)",
        "let sent = try RealClick.sweep(x: x, in: window, step: 4) {}",
        "#expect(throws: RealClick.NotDelivered.self) { try RealClick.click(at: point, in: window) }",
        "do { try RealClick.click(at: point, in: window) }",
        "let window = try? RealClick.host(view, size: size)",
        "let posted = try? RealClick.clicksPosted()",
        "try? panel.click(at: point)",
        "let data = try? Data(contentsOf: url); try RealClick.click(at: point, in: window)",
    ),
    "call": re.compile(r"\bRealClick\s*\.\s*(?:click|sweep)\b"),
    # Inside the helper, `click(` and `Self.click(` reach the same function.
    "call_in_helper": re.compile(
        r"(?:\b(?:RealClick|Self|self)\s*\.\s*|(?<![.\w]))(?:click|sweep)\b(?=\s*\()"),
    "declares": re.compile(r"\b(?:enum|struct|class|extension)\s+RealClick\b"),
    "declared": re.compile(r"\bfunc\s+\Z"),
    "forced_on_line": re.compile(r"\btry\s*([?!])"),
    # A try? ending the line above, with an await between, still covers the call.
    "forced_before": re.compile(r"\btry\s*([?!])(?:\s|\bawait\b)*\Z"),
    "do_block": re.compile(r"\bdo\s*\{"),
    "then_catch": re.compile(r"\s*catch\b"),
    "because": (
        "RealClick.click and RealClick.sweep throw NotDelivered when a click could "
        "not reach a key window or the screen is locked. Under try?, try! or a "
        "catch, a click that never arrived reads as one that pressed nothing, so "
        "a case expecting no press passes on a click nobody saw (ovation#922). "
        "Call it with a plain try, so the case fails naming why, or expect the "
        "failure with #expect(throws: RealClick.NotDelivered.self)."
    ),
}

# RULE TWELVE, A BARE SAVE (ovation#962, ovation#1013). A pattern over each line
# of code, in every app file, strings blanked. `shapes` are refused and `allowed`
# pass, one line each as it would appear in code, and the suite plants each; a
# shape the pattern learns belongs in one list or the other.
BARE_SAVE_RULE = {
    "name": "a bare save",
    "shapes": (
        "try context.save()",
        "try modelContext.save()",
        "try? context.save()",
        "try! modelContext.save()",
        "if changed > 0 { try context.save() }",
        "static let savingRecord: RecordSave = { try $0.save() }",
        "try save()",
        "try self.save()",
        "try context.save( )",
        "let commit = ModelContext.save",
    ),
    "allowed": (
        "try modelContainer.saveUndoingOnFailure { context in return {} }",
        "try await modelContainer.saveUndoingOnFailureAcrossAwaits { _ in {} }",
        "self.save = save",
        "save(read)",
        "setting.save(edited)",
        "let saved = saves.object(forKey: container)?.save",
    ),
    "pattern": re.compile(
        r"\b(save)\s*\(\s*\)"
        r"|\b(ModelContext\s*\.\s*save)\b"
    ),
    "because": (
        "A save written here saves a context its caller keeps, so when the save fails "
        "the change stays in that context and the caller's next save stores it, a "
        "delete included, which rollback() cannot undo (ovation#962, ovation#1013). "
        "Write through modelContainer.saveUndoingOnFailure, which makes the write in "
        "a context of its own and drops it when the write throws or its save fails."
    ),
}

# RULE FOURTEEN, A HOSTED SUITE WITHOUT THE WINDOW GUARD (ovation#1050). Read in the
# hosted tests only, over each file's code with comments stripped and strings
# blanked. Its shapes are refused and its allowed lines pass, one file each, and the
# suite plants each; a shape the patterns learn belongs in one list or the other, or it
# is judged by a check nothing exercises.
UNGUARDED_SUITE_RULE = {
    "name": "a hosted suite without the window guard",
    "folder": "OvationHostedTests",
    "shapes": (
        "@Suite struct PaneTests { @Test func drawn() {} }",
        "@Suite(.timeLimit(.minutes(1))) struct PaneTests { @Test func drawn() {} }",
        "@Suite(\"the pane\") struct PaneTests { @Test func drawn() {} }",
        "@Suite(.timeLimit(.minutes(1))) /* .leavesNoWindow */ struct PaneTests { @Test func drawn() {} }",
        "@Suite(.serialized, .leavesNoWindowLater) struct PaneTests { @Test func drawn() {} }",
        "struct PaneTests { @Test func drawn() {} }",
        "@Test func drawn() {}",
        "@Suite(.leavesNoWindow) struct PaneTests { @Suite struct Inner { @Test func drawn() {} } }",
    ),
    "allowed": (
        "@Suite(.timeLimit(.minutes(1)), .leavesNoWindow) struct PaneTests { @Test func drawn() {} }",
        "@Suite(.leavesNoWindow) struct PaneTests { @Test func drawn() {} }",
        "@Suite(\"the pane\", .leavesNoWindow) struct PaneTests { @Test func drawn() {} }",
        "enum Fixture { static let size = 40 }",
        "let hint = \"@Suite @Test\"",
    ),
    "suite": re.compile(r"@Suite\b"),
    "test": re.compile(r"@Test\b"),
    "guard": re.compile(r"\.leavesNoWindow\b"),
    "because": (
        "A window a hosted case leaves open is handed key where the test app is "
        "active, so a later case's click is swallowed and that case fails for what "
        "this one left (ovation#1050). .leavesNoWindow closes every window a case "
        "put up however it ends and fails a case that leaves another open, but only "
        "in a suite that carries it. Add .leavesNoWindow to the suite's @Suite "
        "traits, and give a file of tests an @Suite."
    ),
}

# RULE FIFTEEN, A PANEL CLOSED AS IT ASKS FOR A CHANGE (ovation#1014). Read in the
# app sources over each file's code with comments stripped and strings blanked.
# Its shapes are refused and its allowed lines pass, one file each written on one
# line, and the suite plants each.
CLOSED_AS_ASKED_RULE = {
    "name": "a panel closed as it asks for a change",
    "shapes": (
        "struct Panel { let save: (Int) -> Void; let close: () -> Void; func press() { save(1); close() } }",
        "struct Screen { var create: ((String) -> Void)?; @State private var panelIsOpen = true; "
        "func commit() { create?(\"Travel\"); panelIsOpen = false } }",
        "struct Panel { let remove: () -> Void; let close: () -> Void; func press() { close(); remove() } }",
        "struct Screen { static func sheet(change: @escaping (Int) -> Void, close: @escaping () -> Void) "
        "-> some View { Panel(save: { n in switch n { case 0: change(0) default: change(n) }; close() }) } }",
        "struct Screen { let change: (Int) -> Void; @State private var lineBeingChanged: Int?; "
        "func press() { change(1); lineBeingChanged = nil } }",
        "struct Shell { let discard: () -> Void; var correctionAsking: Int?; "
        "mutating func press() { discard(); correctionAsking = nil } }",
        "struct Screen { let save: (Int) -> Void; func press() { save(1); closeThePanels() } }",
        "struct Panel { let save: (Int) -> Void; let close: () -> Void; func press() { Task { save(1) }; close() } }",
        "struct Screen { struct Controls { var record: (Int) -> Void; var close: () -> Void }; var payment: Controls; "
        "func press() { payment.record(1); payment.close() } }",
        "struct Panel { let save: (Int) -> Void; let close: () -> Void; "
        "func press(_ n: Int) { if n > 0 { save(n) }; close() } }",
    ),
    "allowed": (
        "struct Shell { let write: (Int) async -> Void; @State var panelIsOpen = true; "
        "func saved() async { await write(1); panelIsOpen = false } }",
        "struct Panel { let save: (Int) -> Void; let close: () -> Void; func cancel() { close() } }",
        "struct Panel { let save: (Int) -> Void; let close: () -> Void; func press() { save(1) } }",
        "struct List { let choose: (Int) -> Void; @State var listIsOpen = true; "
        "func pick() { listIsOpen = false; choose(1) } }",
        "struct Shell { let openInvoice: (Int) -> Int?; var deletingIsOpen = true; "
        "mutating func keep() { deletingIsOpen = false; _ = openInvoice(1) } }",
        "struct Screen { static func sheet(change: @escaping (Int) -> Void, close: @escaping () -> Void) "
        "-> some View { Panel(save: { change($0) }, close: { close() }) } }",
        "struct Screen { let save: (Int) -> Void; @State private var panelIsOpen = false; func press() { save(1) } }",
        "struct Screen { let save: (Int) -> Void; private func closeThePanels() { panelIsOpen = false } }",
    ),
    # A closure the file declares as returning nothing: a property, or a parameter.
    "hands_off": re.compile(
        r"\b(\w+)\s*:\s*(?:@\w+\s+)*\(\(?[^=\n{}]*?\)\s*(?:async\s+)?(?:throws\s+)?->\s*(?:Void\b|\(\s*\))"
    ),
    "closes": re.compile(
        r"(?<![\w.])(?:[\w?]+\.)*(close\w*)\s*\(\s*\)"
        r"|(?<![\w.])(?:[\w?]+\.)*(\w*(?:IsOpen|BeingChanged|Asking))\s*=\s*(?:false|nil)\b"
    ),
    # A brace that opens a branch rather than a body, read from the start of its
    # statement, a closure's own parameters skipped.
    "branch": re.compile(
        r"^\s*(?:[\w\s,()]+\bin\s+)?(?:else|if|guard|switch|for|while|repeat|do|catch|defer)\b"
    ),
    "not_a_panel": ("listIsOpen",),
    "because": (
        "A panel that closes as it hands a change away has nowhere to say the refusal "
        "that comes back, and what was typed in it is lost (ovation#1014). Leave the "
        "panel open while the change is out and close it on the answer: hold a "
        "PanelAnswer where the answer lands, close the panel when its saved count "
        "moves, and say its refusal inside the panel."
    ),
}

VIEW_TYPE = re.compile(r"\b(?:struct|class|extension)\s+\w+[^{]*?:\s*[^{]*?\bView\b[^{]*\{")
DRAWING_REGIONS = (
    re.compile(r"\bvar\s+\w+\s*:\s*some\s+View\s*\{"),
    re.compile(r"\bfunc\s+\w+\s*\([^{]*?\)\s*->\s*some\s+View\s*\{"),
    re.compile(r"@ViewBuilder\s+(?:(?:private|fileprivate|internal|public)\s+)?(?:var|func)\s[^{]*\{"),
    # A computed property of any other type in a view is read by the body.
    re.compile(r"\bvar\s+\w+\s*:\s*[^={}\n]+\{"),
)
# The closures a press or an appearance runs. Each ends at the brace that opens
# the closure, and everything from there to its matching brace is skipped.
ACTION_OPENERS = re.compile(
    r"(?:\bButton\s*(?:\((?:[^()]|\([^()]*\))*\))?\s*"
    r"|\.(?:task|onAppear|onDisappear|onSubmit|onTapGesture|refreshable)"
    r"\s*(?:\((?:[^()]|\([^()]*\))*\))?\s*"
    r"|\.(?:onChange|onReceive)\s*\((?:[^()]|\([^()]*\))*\)\s*"
    r"|\baction\s*:\s*)\{"
)

# CGFloat IS DELIBERATELY NOT IN THE FIRST RULE. It is a layout quantity, SwiftUI
# is full of it, and forbidding it would fire on every view Ovation ever writes
# while saying nothing about money.
#
# `Date()` IS DELIBERATELY NOT IN THE SECOND ONE, yet. Reading the clock at the
# point of use is its own defect (L74), but Ovation has no injected clock to
# offer instead, so the rule would be a refusal with no remedy. It becomes worth
# adding the day something owns "now", which is the export run record's staleness
# report (ovation#64).

# THE EXEMPTION LIST STARTS EMPTY FOR RULE THREE TOO, and that is a finding
# rather than an oversight: no Ovation source uses `Task.detached` at all today,
# so the rule is that it stays that way. An inherited exemption carrying no
# written reason is evidence nobody reasoned about it rather than evidence it was
# considered (L233), so nothing was carried across from the sibling.
#
# EMPTY ON PURPOSE, and it stays that way until something earns a place.
# Each entry is "<path relative to the scan root> : <rule name> # <the reason>",
# a test file being named from its folder of tests (`OvationTests/<file>`),
# and it lifts THAT rule from THAT file and nothing else (ovation#210). An entry
# with no reason is refused rather than honoured: an exemption carrying no
# written reason, sitting beside neighbours that have one, is evidence nobody
# reasoned about it (L233). An entry naming no rule, or one that does not exist,
# is refused too.
DEFAULT_ALLOWLIST = (
    # A COLOUR CHANNEL IS NOT MONEY, and this is the one place the distinction
    # has to be written down. The rule above forbids floating point because
    # Ovation's money is Int64 minor units and its hours are hundredths, and a
    # single conversion through a Double is a rounding error small enough to
    # survive review. `Color(.sRGB, red:green:blue:opacity:)` takes Doubles and
    # there is no integer form of it, so drawing the agreed palette at all
    # requires three of them.
    #
    # THE HONEST ALTERNATIVES WERE BOTH WORSE. Writing the channels as bare
    # decimal literals removes the word `Double` and passes this check while
    # changing nothing about the arithmetic, and it would throw away the hex the
    # design record is written in, which is what keeps this file comparable with
    # docs/design/shell/palette.css. Converting through `CGFloat` passes for the
    # same empty reason: it is not in the token list above and it is still
    # floating point. Either would be evading the rule by spelling.
    #
    # THIS EXEMPTION IS WRONG THE MOMENT THAT FILE HOLDS ANYTHING BUT COLOUR.
    # It is scoped to one file that contains nothing else, and the parser above
    # refuses an entry naming a file that is not there, so the reason cannot
    # outlive what it exempts.
    "Roster/OvationPalette.swift : floating point money # colour channels, not money: SwiftUI's Color "
    "takes Doubles and has no integer form, and this file holds nothing but the "
    "palette quoted from docs/design/shell/palette.css",
    # THE ONE GMAIL CALL SITE, which is the rule rather than an exception to it.
    # The rule above exists to make this file the only construction in the tree,
    # so the file it names has to be exempt from it or the rule refuses the very
    # thing it is protecting. It is scoped to that one file, and the parser
    # refuses an entry naming a file that is not there, so this cannot outlive
    # the call site it exempts.
    "Mail/OvationGmail.swift : a second Gmail call site # this IS the one call site: "
    "it owns the approved scope list and the refusal of a disposable launch and of a "
    "Debug build, and the rule exists to keep every other construction out",
    # THE ONE SAVE, which is the rule rather than an exception to it: every other
    # write goes through the function in this file, and this file holds nothing
    # else. The parser refuses an entry naming a file that is not there, so this
    # cannot outlive the helper.
    "Persistence/UndoingSave.swift : a bare save # this IS the undoing save: the one "
    "save every write goes through, in a context made for that write and dropped when "
    "it fails",
    # THE TWO PLACES A CONTEXT IS MADE, which are the rule rather than exceptions
    # to it: every other read and write takes its context from one of them.
    "Persistence/UndoingSave.swift : a context made by hand # the undoing save makes the "
    "context each write is made in, and drops it when the write fails",
    "Persistence/StoreReads.swift : a context made by hand # the read helper makes the "
    "context each read is made in, with autosave off, alive until the read returns",
    # A MIGRATION STAGE SAVES THE CONTEXT THE MIGRATION HANDS IT. No container is
    # open yet to make another context on, and a stage that throws stops the
    # migration, so its context is never saved again.
    "Persistence/OvationSchema.swift : a bare save # a migration stage saves the context "
    "SwiftData's migration hands it, before any container is open, and a stage that "
    "throws stops the migration with that context",
    # A BACKUP CASE TAKES FILES AWAY ON PURPOSE. Each deletion in that file is the
    # loss or damage a case is about: a store file, a document, a manifest or the
    # backups folder gone before the service is asked about it. None of them is a
    # cleanup, and no container opens a store there.
    #
    # THIS EXEMPTION IS WRONG THE MOMENT A CONTAINER OPENS A STORE IN THAT FILE,
    # or a case there removes its own folder when it ends. Its stores are made
    # up bytes, or real ones written and read through a sqlite3 handle closed
    # before the function that opened it returns.
    "OvationTests/BackupTests.swift : a scratch store deleted by hand # each deletion is a "
    "file or folder a case takes away to model loss or damage, never a cleanup, and no "
    "container opens a store in this file",
)

def _bounded(token):
    """One token, with a word boundary only at an end that is a word character.

    A TOKEN ENDING IN PUNCTUATION MUST NOT CARRY A TRAILING `\\b`, and this is a
    real hole rather than tidiness. `\\b` matches between a word character and a
    non word one, so `GmailAuthManager(\\b` needs a word character AFTER the
    paren: it matches `GmailAuthManager(credentialsDirectory:` and does NOT match
    a call whose paren ends the line, which is how every long call in this
    codebase is written. The rule would have read as working and been defeated by
    a line break (L135, L673). The same is true at the front for a token starting
    with punctuation.
    """
    start = r"\b" if token[:1].isalnum() or token[:1] == "_" else ""
    end = r"\b" if token[-1:].isalnum() or token[-1:] == "_" else ""
    return start + re.escape(token) + end


for _rule in RULES:
    _rule["pattern"] = re.compile(
        "(" + "|".join(_bounded(t) for t in _rule["tokens"]) + ")"
    )
RAW_OWED_RULE["pattern"] = re.compile(
    "(" + "|".join(_bounded(t) for t in RAW_OWED_RULE["tokens"]) + ")"
)
SCRATCH_STORE_RULE["opens_pattern"] = re.compile(
    "(" + "|".join(_bounded(t) for t in SCRATCH_STORE_RULE["openers"]) + ")"
)
SCRATCH_STORE_RULE["pattern"] = re.compile(
    "(" + "|".join(_bounded(t) for t in SCRATCH_STORE_RULE["deleters"]) + ")"
)


def strip_comments(lines):
    """Yield (line number, code only text) with comments removed."""
    in_block = False
    for number, raw in enumerate(lines, start=1):
        text = ""
        index = 0
        while index < len(raw):
            if in_block:
                end = raw.find("*/", index)
                if end == -1:
                    index = len(raw)
                else:
                    in_block = False
                    index = end + 2
                continue
            block = raw.find("/*", index)
            line_comment = raw.find("//", index)
            if line_comment != -1 and (block == -1 or line_comment < block):
                text += raw[index:line_comment]
                break
            if block != -1:
                text += raw[index:block]
                in_block = True
                index = block + 2
                continue
            text += raw[index:]
            break
        yield number, text


def blank_strings(code):
    """The same text with every single line string literal's contents blanked, so
    a brace inside a string is not counted, and every offset still lines up."""
    out = []
    in_string = False
    escaped = False
    for ch in code:
        if in_string:
            if escaped:
                escaped = False
                out.append(" ")
            elif ch == "\\":
                escaped = True
                out.append(" ")
            elif ch == '"' or ch == "\n":
                in_string = False
                out.append(ch)
            else:
                out.append(" ")
        else:
            if ch == '"':
                in_string = True
            out.append(ch)
    return "".join(out)


def matching_brace(text, open_index):
    depth = 0
    for index in range(open_index, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return index
    return len(text) - 1


def drawing_findings(lines):
    """(line number, reader) for every reader inside code that draws, in a file
    declaring a view. Nothing at all for a file that declares none."""
    code = blank_strings("\n".join(text for _, text in strip_comments(lines)))
    if not VIEW_TYPE.search(code):
        return []

    regions = []
    for pattern in DRAWING_REGIONS:
        for match in pattern.finditer(code):
            start = match.end() - 1
            regions.append((start, matching_brace(code, start)))
    regions.sort()
    outermost = []
    for start, end in regions:
        if outermost and start <= outermost[-1][1]:
            continue
        outermost.append((start, end))

    findings = []
    for start, end in outermost:
        drawn = list(code[start:end + 1])
        text = "".join(drawn)
        for opener in ACTION_OPENERS.finditer(text):
            brace = opener.end() - 1
            for index in range(brace, matching_brace(text, brace) + 1):
                if drawn[index] != "\n":
                    drawn[index] = " "
        for reader in DRAWING_RULE["pattern"].finditer("".join(drawn)):
            token = next(group for group in reader.groups() if group)
            findings.append((code.count("\n", 0, start + reader.start()) + 1, token))
    return findings


def view_store_findings(lines):
    """(line number, token) for every store write anywhere inside a type that
    draws a screen. Nothing at all for a file that declares none.

    THE WHOLE TYPE, not the drawing regions. Rule four deliberately skips what a
    press runs, because a Button's action is not drawing; this rule is about that
    action above all, since a screen that writes the store writes it from there
    (ovation#133).
    """
    code = blank_strings("\n".join(text for _, text in strip_comments(lines)))
    findings = []
    seen = []
    for match in VIEW_TYPE.finditer(code):
        start = match.end() - 1
        # A nested view type is already inside the one before it, so its hits are
        # not counted twice.
        if seen and start <= seen[-1]:
            continue
        end = matching_brace(code, start)
        seen.append(end)
        for hit in VIEW_STORE_RULE["pattern"].finditer(code, start, end + 1):
            token = next(group for group in hit.groups() if group)
            findings.append((code.count("\n", 0, hit.start()) + 1, token))
    return findings


def scratch_store_findings(lines):
    """(line number, token) for every hand deletion in a file that opens a store
    on disk. Nothing at all for a file that opens none.

    Strings are blanked as well as comments, because a test quoting a message or
    a piece of source that names a deletion has deleted nothing.
    """
    code = [(number, blank_strings(text)) for number, text in strip_comments(lines)]
    if not any(SCRATCH_STORE_RULE["opens_pattern"].search(text) for _, text in code):
        return []
    return [(number, match.group(1)) for number, text in code
            for match in SCRATCH_STORE_RULE["pattern"].finditer(text)]


def shared_pool_findings(lines):
    """(line number, token) for every global queue, wait that blocks, and sync
    onto a queue. A `.wait(` the same line awaits is async and holds no thread.

    Strings are blanked as well as comments, because a sentence naming one of
    these has made nothing wait.
    """
    findings = []
    for number, text in strip_comments(lines):
        code = blank_strings(text)
        for match in SHARED_POOL_RULE["pattern"].finditer(code):
            if match.group(1):
                token = "DispatchQueue.global"
            elif match.group(2):
                if _AWAITED.search(code, 0, match.start()):
                    continue
                token = ".wait("
            elif match.group(3):
                token = "." + match.group(3)
            elif match.group(4):
                token = ".global("
            else:
                token = "concurrentPerform"
            findings.append((number, token))
    return findings


def discarded_click_findings(lines):
    """(line number, how it is discarded) for every click under `try?`, `try!` or
    a `do` block with a `catch`.

    Strings are blanked as well as comments, because a sentence naming a
    discarded click has discarded nothing.
    """
    rule = DISCARDED_CLICK_RULE
    code = blank_strings("\n".join(text for _, text in strip_comments(lines)))
    in_helper = rule["declares"].search(code) is not None
    calls = rule["call_in_helper"] if in_helper else rule["call"]
    caught = []
    for match in rule["do_block"].finditer(code):
        start = match.end() - 1
        end = matching_brace(code, start)
        if rule["then_catch"].match(code, end + 1):
            caught.append((start, end))
    findings = []
    for call in calls.finditer(code):
        start = call.start()
        line_start = code.rfind("\n", 0, start) + 1
        if in_helper and rule["declared"].search(code, line_start, start):
            continue
        statement = code[line_start:start]
        statement = statement[statement.rfind(";") + 1:]
        forced = rule["forced_on_line"].findall(statement)
        if not forced:
            before = rule["forced_before"].search(code, max(0, start - 300), start)
            forced = [before.group(1)] if before else []
        if forced:
            token = "try" + forced[-1]
        elif any(open_at < start < close_at for open_at, close_at in caught):
            token = "catch"
        else:
            continue
        findings.append((code.count("\n", 0, start) + 1, token))
    return findings


def bare_save_findings(lines):
    """(line number, token) for every save with no arguments, and every
    `ModelContext.save` named without being called.

    Strings are blanked as well as comments, because a sentence naming a save has
    saved nothing.
    """
    findings = []
    for number, text in strip_comments(lines):
        for match in BARE_SAVE_RULE["pattern"].finditer(blank_strings(text)):
            findings.append((number, "save()" if match.group(1) else "ModelContext.save"))
    return findings


def sent_message_door_findings(lines):
    """(line number, token) for every read of `sentMessages` or fetch of
    `SentMessage`. On the relationship's declaration only what follows the name
    is read, so a declaration that also reads is still refused."""
    findings = []
    for number, text in strip_comments(lines):
        code = blank_strings(text)
        declared = SENT_MESSAGE_DOOR_RULE["declaration"].match(code)
        rest = code[declared.end():] if declared else code
        for match in SENT_MESSAGE_DOOR_RULE["pattern"].finditer(rest):
            findings.append((number, match.group(1)))
    return findings


def unguarded_suite_findings(lines):
    """(line number, what is unguarded) for every @Suite without the window
    guard among its traits, and for the first @Test of a file with no @Suite."""
    rule = UNGUARDED_SUITE_RULE
    code = blank_strings("\n".join(text for _, text in strip_comments(lines)))
    findings = []
    suites = list(rule["suite"].finditer(code))
    for suite in suites:
        after = suite.end()
        while after < len(code) and code[after] in " \t\n":
            after += 1
        traits = ""
        if code[after:after + 1] == "(":
            traits = code[after:_closing(code, after, "(", ")") + 1]
        if not rule["guard"].search(traits):
            findings.append((code.count("\n", 0, suite.start()) + 1, "@Suite"))
    if not suites:
        test = rule["test"].search(code)
        if test:
            findings.append((code.count("\n", 0, test.start()) + 1, "@Test"))
    return findings


def _statement_start(code, index):
    """Where the statement holding `index` starts: just past the last `;`, brace
    or line break before it."""
    return max(code.rfind(mark, 0, index) for mark in ";{}\n") + 1


def closed_as_asked_findings(lines):
    """(line number, the close) for every panel closed in a body that also hands
    a change away, and not after an `await` in that body."""
    rule = CLOSED_AS_ASKED_RULE
    code = blank_strings("\n".join(text for _, text in strip_comments(lines)))
    handed = sorted({match.group(1) for match in rule["hands_off"].finditer(code)
                     if not match.group(1).startswith("close")})
    if not handed:
        return []
    hands_off = re.compile(r"(?<![\w])(?<!func )(?:" + "|".join(map(re.escape, handed))
                           + r")\s*\??\s*\(")

    bodies = []
    opened = []
    for index, ch in enumerate(code):
        if ch == "{":
            opened.append(index)
        elif ch == "}" and opened:
            start = opened.pop()
            if not rule["branch"].match(code[_statement_start(code, start):start]):
                bodies.append((start, index))

    findings = []
    for close in rule["closes"].finditer(code):
        name = close.group(1) or close.group(2)
        if name in rule["not_a_panel"]:
            continue
        # A declaration names a close without making one.
        if re.search(r"\b(?:func|var|let)\s", code[_statement_start(code, close.start()):close.start()]):
            continue
        holding = [body for body in bodies if body[0] < close.start() < body[1]]
        if not holding:
            continue
        start, end = max(holding)
        if re.search(r"\bawait\b", code[start:close.start()]):
            continue
        if hands_off.search(code, start, end):
            findings.append((code.count("\n", 0, close.start()) + 1,
                             re.sub(r"\s+", " ", close.group(0))))
    return findings


def test_file_name(test_root, path):
    """A test file as a finding and an exemption name it: its folder of tests,
    then its path inside that folder."""
    return (os.path.basename(test_root) + "/"
            + os.path.relpath(path, test_root).replace(os.sep, "/"))


def rule_names():
    """Every rule an exemption can name, the scoped one included, in order."""
    return ([rule["name"] for rule in RULES]
            + [DRAWING_RULE["name"], VIEW_STORE_RULE["name"], CHARGED_SUM_RULE["name"],
               RAW_OWED_RULE["name"], UNORDERED_PICK_RULE["name"],
               SCRATCH_STORE_RULE["name"], SHARED_POOL_RULE["name"],
               DISCARDED_CLICK_RULE["name"], BARE_SAVE_RULE["name"],
               UNGUARDED_SUITE_RULE["name"], CLOSED_AS_ASKED_RULE["name"],
               SENT_MESSAGE_DOOR_RULE["name"]])


def parse_allowlist(entries, root, problems, test_roots=()):
    """The (file, rule name) pairs the allowlist exempts.

    A file is named from the scan root, or, for a test, from beside its folder of
    tests (`OvationTests/BackupTests.swift`), which is how a finding names it.

    AN ENTRY NAMES A RULE AS WELL AS A FILE (ovation#210). It used to name only a
    file, and the scan skipped that file entirely, so an exemption written for one
    rule silently lifted all of them: the palette's, written for floating point
    colour channels, took the file out of the Task and calendar rules too, and the
    scanned count dropping by one was the only sign. An entry naming no rule is
    refused rather than read as covering every rule, because that reading is the
    defect, and an entry naming a rule that does not exist is refused because it
    exempts nothing while reading as an exemption.
    """
    known = rule_names()
    allowed = set()
    unknown_rule = False
    for entry in entries:
        entry = entry.strip()
        if not entry:
            continue
        target, separator, reason = entry.partition("#")
        path, colon, rule = target.partition(":")
        path, rule = path.strip(), rule.strip()
        if not separator or not reason.strip():
            problems.append(f"the allowlist entry '{path or entry}' carries no reason")
            continue
        if not colon or not rule:
            problems.append(
                f"the allowlist entry '{path}' names no rule, and an exemption from "
                "every rule is not one anybody reasoned about: write it as "
                "'<file> : <rule> # <reason>'"
            )
            continue
        if rule not in known:
            problems.append(f"the allowlist entry '{path}' names a rule that does not exist, '{rule}'")
            unknown_rule = True
            continue
        in_the_tests = any(
            path.startswith(os.path.basename(test_root) + "/")
            and os.path.isfile(os.path.join(os.path.dirname(test_root), path))
            for test_root in test_roots)
        in_the_app = os.path.isfile(os.path.join(root, path))
        if not in_the_app and not in_the_tests:
            problems.append(
                f"the allowlist entry '{path}' names a file that is not there, "
                "so its reason has outlived it"
            )
            continue
        # A rule never reads the other folder, so pairing a file with it there
        # exempts nothing while reading as an exemption, as an unknown rule does.
        test_only = rule in (SCRATCH_STORE_RULE["name"], DISCARDED_CLICK_RULE["name"],
                             UNGUARDED_SUITE_RULE["name"])
        if in_the_tests and not in_the_app and not test_only:
            problems.append(
                f"the allowlist entry '{path}' exempts a test file from '{rule}', "
                "which never reads the tests"
            )
            continue
        if in_the_app and not in_the_tests and test_only:
            problems.append(
                f"the allowlist entry '{path}' exempts an app file from '{rule}', "
                "which reads only the tests"
            )
            continue
        allowed.add((path, rule))
    if unknown_rule:
        problems.append("the rules are: " + ", ".join(known))
    return allowed


def main(argv):
    if "--list" in argv:
        for rule in RULES:
            if "under" in rule:
                continue
            for token in rule["tokens"]:
                print(token)
        return 0
    if "--list-drawing" in argv:
        for reader in DRAWING_RULE["readers"]:
            print(reader)
        return 0
    if "--list-view-store" in argv:
        for reader in VIEW_STORE_RULE["readers"]:
            print(reader)
        return 0
    if "--list-charged-sum" in argv:
        for shape in CHARGED_SUM_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-raw-owed" in argv:
        for shape in RAW_OWED_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-unordered-pick" in argv:
        for shape in UNORDERED_PICK_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-unordered-pick-allowed" in argv:
        for shape in UNORDERED_PICK_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-store-opens" in argv:
        for line in SCRATCH_STORE_RULE["opens"]:
            print(line)
        return 0
    if "--list-store-deletions" in argv:
        for line in SCRATCH_STORE_RULE["deletions"]:
            print(line)
        return 0
    if "--list-shared-pool" in argv:
        for shape in SHARED_POOL_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-shared-pool-allowed" in argv:
        for shape in SHARED_POOL_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-discarded-click" in argv:
        for shape in DISCARDED_CLICK_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-discarded-click-allowed" in argv:
        for shape in DISCARDED_CLICK_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-bare-save" in argv:
        for shape in BARE_SAVE_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-bare-save-allowed" in argv:
        for shape in BARE_SAVE_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-unguarded-suite" in argv:
        for shape in UNGUARDED_SUITE_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-unguarded-suite-allowed" in argv:
        for shape in UNGUARDED_SUITE_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-closed-as-asked" in argv:
        for shape in CLOSED_AS_ASKED_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-closed-as-asked-allowed" in argv:
        for shape in CLOSED_AS_ASKED_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-sent-message-door" in argv:
        for shape in SENT_MESSAGE_DOOR_RULE["shapes"]:
            print(shape)
        return 0
    if "--list-sent-message-door-allowed" in argv:
        for shape in SENT_MESSAGE_DOOR_RULE["allowed"]:
            print(shape)
        return 0
    if "--list-test-roots" in argv:
        for name in TEST_ROOTS:
            print(name)
        return 0
    if "--list-rules" in argv:
        for name in rule_names():
            print(name)
        return 0

    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    root = os.environ.get("OVATION_CONSTRUCT_SCAN_ROOT") or os.path.join(repo_root, "Ovation")

    if not os.path.isdir(root):
        print(f"CANNOT SCAN: {root} is not a directory, so nothing was checked.")
        print("             That is not a pass. Point OVATION_CONSTRUCT_SCAN_ROOT at the sources.")
        return 2

    named_test_roots = os.environ.get("OVATION_CONSTRUCT_TEST_ROOTS")
    if named_test_roots is not None:
        test_roots = [line.strip() for line in named_test_roots.splitlines() if line.strip()]
    elif os.environ.get("OVATION_CONSTRUCT_SCAN_ROOT"):
        test_roots = []
    else:
        test_roots = [os.path.join(repo_root, name) for name in TEST_ROOTS]
    test_roots = [os.path.abspath(test_root) for test_root in test_roots]
    for test_root in test_roots:
        if not os.path.isdir(test_root):
            print(f"CANNOT SCAN: {test_root} is not a directory, so its tests were not checked.")
            print("             That is not a pass. Point OVATION_CONSTRUCT_TEST_ROOTS at the tests.")
            return 2

    raw_allowlist = os.environ.get("OVATION_CONSTRUCT_ALLOWLIST")
    entries = raw_allowlist.splitlines() if raw_allowlist is not None else list(DEFAULT_ALLOWLIST)
    problems = []
    allowed = parse_allowlist(entries, root, problems, test_roots)
    if problems:
        print("BAD ALLOWLIST: an exemption cannot be honoured.")
        for problem in problems:
            print(f"  {problem}")
        return 3

    scanned = 0
    findings = []
    for directory, _, filenames in os.walk(root):
        for filename in sorted(filenames):
            if not filename.endswith(".swift"):
                continue
            path = os.path.join(directory, filename)
            relative = os.path.relpath(path, root)
            # Only the rules this file is not exempt from. A file exempt from
            # EVERY rule was not scanned at all, and is not counted as scanned, so
            # an allowlist that has grown to cover everything still reads as
            # nothing checked rather than as a clean tree (L98).
            applying = [rule for rule in RULES if (relative, rule["name"]) not in allowed
                        and relative.replace(os.sep, "/").startswith(rule.get("under", ""))]
            drawing_applies = (relative, DRAWING_RULE["name"]) not in allowed
            view_store_applies = (relative, VIEW_STORE_RULE["name"]) not in allowed
            charged_sum_applies = (relative, CHARGED_SUM_RULE["name"]) not in allowed
            # Scoped by folder rather than exempted: the raw figure belongs in
            # these folders, and a file in them was never under this rule.
            raw_owed_applies = ((relative, RAW_OWED_RULE["name"]) not in allowed
                                and not relative.replace(os.sep, "/").startswith(
                                    RAW_OWED_RULE["allowed_under"]))
            unordered_pick_applies = (relative, UNORDERED_PICK_RULE["name"]) not in allowed
            shared_pool_applies = (relative, SHARED_POOL_RULE["name"]) not in allowed
            bare_save_applies = (relative, BARE_SAVE_RULE["name"]) not in allowed
            closed_as_asked_applies = (relative, CLOSED_AS_ASKED_RULE["name"]) not in allowed
            # Scoped by file rather than exempted: the door and the frozen shapes
            # are where the relationship is meant to be named.
            slash_relative = relative.replace(os.sep, "/")
            door_applies = ((relative, SENT_MESSAGE_DOOR_RULE["name"]) not in allowed
                            and slash_relative != SENT_MESSAGE_DOOR_RULE["door"]
                            and not SENT_MESSAGE_DOOR_RULE["frozen"].match(slash_relative))
            if (not applying and not drawing_applies and not view_store_applies
                    and not charged_sum_applies and not raw_owed_applies
                    and not unordered_pick_applies and not shared_pool_applies
                    and not bare_save_applies and not closed_as_asked_applies
                    and not door_applies):
                continue
            scanned += 1
            with open(path, "r", encoding="utf-8", errors="replace") as handle:
                lines = handle.read().splitlines()
            for number, code in strip_comments(lines):
                for rule in applying:
                    for match in rule["pattern"].finditer(code):
                        findings.append((relative, number, match.group(1), rule["name"]))
                if charged_sum_applies:
                    for match in CHARGED_SUM_RULE["pattern"].finditer(code):
                        findings.append((relative, number, match.group(1),
                                         CHARGED_SUM_RULE["name"]))
                if raw_owed_applies:
                    for match in RAW_OWED_RULE["pattern"].finditer(code):
                        findings.append((relative, number, match.group(1),
                                         RAW_OWED_RULE["name"]))
            if drawing_applies:
                for number, token in drawing_findings(lines):
                    findings.append((relative, number, token, DRAWING_RULE["name"]))
            if view_store_applies:
                for number, token in view_store_findings(lines):
                    findings.append((relative, number, token, VIEW_STORE_RULE["name"]))
            if unordered_pick_applies:
                for number, token in unordered_pick_findings(lines):
                    findings.append((relative, number, token, UNORDERED_PICK_RULE["name"]))
            if shared_pool_applies:
                for number, token in shared_pool_findings(lines):
                    findings.append((relative, number, token, SHARED_POOL_RULE["name"]))
            if bare_save_applies:
                for number, token in bare_save_findings(lines):
                    findings.append((relative, number, token, BARE_SAVE_RULE["name"]))
            if closed_as_asked_applies:
                for number, token in closed_as_asked_findings(lines):
                    findings.append((relative, number, token, CLOSED_AS_ASKED_RULE["name"]))
            if door_applies:
                for number, token in sent_message_door_findings(lines):
                    findings.append((relative, number, token, SENT_MESSAGE_DOOR_RULE["name"]))

    if scanned == 0:
        print(f"CANNOT SCAN: no Swift files under {root}.")
        print("             That is not a pass: a scanner with nothing to read reports")
        print("             exactly what a clean tree does.")
        return 2

    # The tests, under rules nine, eleven and fourteen alone. A file exempt from
    # every one of them is not read and not counted. The scratch store helper,
    # where the deletion lives, is left out of rule nine only, and rule fourteen
    # reads the hosted tests' folder only.
    tested = 0
    for test_root in test_roots:
        seen = 0
        read_here = 0
        for directory, _, filenames in os.walk(test_root):
            for filename in sorted(filenames):
                if not filename.endswith(".swift"):
                    continue
                seen += 1
                path = os.path.join(directory, filename)
                name = test_file_name(test_root, path)
                scratch_store_applies = (
                    path != os.path.join(test_root, SCRATCH_STORE_RULE["helper"])
                    and (name, SCRATCH_STORE_RULE["name"]) not in allowed)
                discarded_click_applies = (name, DISCARDED_CLICK_RULE["name"]) not in allowed
                unguarded_suite_applies = (
                    os.path.basename(test_root) == UNGUARDED_SUITE_RULE["folder"]
                    and (name, UNGUARDED_SUITE_RULE["name"]) not in allowed)
                if (not scratch_store_applies and not discarded_click_applies
                        and not unguarded_suite_applies):
                    continue
                tested += 1
                read_here += 1
                with open(path, "r", encoding="utf-8", errors="replace") as handle:
                    lines = handle.read().splitlines()
                if scratch_store_applies:
                    for number, token in scratch_store_findings(lines):
                        findings.append((name, number, token, SCRATCH_STORE_RULE["name"]))
                if discarded_click_applies:
                    for number, token in discarded_click_findings(lines):
                        findings.append((name, number, token, DISCARDED_CLICK_RULE["name"]))
                if unguarded_suite_applies:
                    for number, token in unguarded_suite_findings(lines):
                        findings.append((name, number, token, UNGUARDED_SUITE_RULE["name"]))
        if seen == 0:
            print(f"CANNOT SCAN: no Swift files under {test_root}.")
            print("             That is not a pass: a scanner with nothing to read reports")
            print("             exactly what a clean tree does.")
            return 2
        if read_here == 0:
            print(f"CANNOT SCAN: no Swift file under {test_root} was read: each one is")
            print("             exempt from every rule reading the tests. That is not a")
            print("             pass, for the same reason.")
            return 2

    if findings:
        print(f"FOUND: forbidden constructs in {scanned + tested} scanned file(s).")
        for relative, number, token, rule_name in findings:
            print(f"  {relative}:{number}: {token} ({rule_name})")
        # A sentence per rule that actually fired, because two rules forbidding
        # different things for different reasons are two findings, not one
        # (L11). A rule nobody tripped says nothing.
        fired = [rule for rule in RULES + (DRAWING_RULE, VIEW_STORE_RULE, CHARGED_SUM_RULE,
                                           RAW_OWED_RULE, UNORDERED_PICK_RULE,
                                           SCRATCH_STORE_RULE, SHARED_POOL_RULE,
                                           DISCARDED_CLICK_RULE, BARE_SAVE_RULE,
                                           UNGUARDED_SUITE_RULE, CLOSED_AS_ASKED_RULE,
                                           SENT_MESSAGE_DOOR_RULE)
                 if any(f[3] == rule["name"] for f in findings)]
        for rule in fired:
            print(f"{rule['name']}: {rule['because']}")
        print(f"{len(findings)} occurrence(s). If one of these is genuinely outside the")
        print("rule, add it to DEFAULT_ALLOWLIST in this script, naming the file AND the")
        print("rule, WITH ITS REASON.")
        return 1

    if test_roots:
        print(f"OK: scanned {scanned} Swift file(s) under {root} and {tested} test file(s), "
              "no forbidden constructs.")
    else:
        print(f"OK: scanned {scanned} Swift file(s) under {root}, no forbidden constructs.")
        print("    No test sources were named, so the rules reading the tests read none.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
