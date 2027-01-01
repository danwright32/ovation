# The design record

## How a number in this record is marked

This record argues from measured numbers, and some of them are asserted by a check while most are
not. On the page the two look exactly alike, so a number nothing owns goes stale the first time the
thing it measures changes and goes on reading as though something were still watching it. Two
markings tell them apart, and `scripts/check-design-measurements-marked.sh` refuses one that points
at nothing (ovation#201).

**A number a check OWNS names that check**, like this: `asserted by check-design-draws.sh`. Go and
read it, because what is enforced is whatever that check actually asserts and not the sentence
beside it.

**A number nothing owns says when it was measured**, like this: `measured 2026-09-10`. It was true
on that day and nothing has looked since.

**A marking covers the paragraph it sits in**, which is a block Markdown itself separates, so
nothing has to guess where one argument ends.

**Most numbers here carry neither marking yet, and that is expected.** The check COUNTS those and
says which paragraphs they are in; it never refuses them. A sweep that refused until every number
was marked would be answered by marking numbers to silence it, which is worse than the gap. The
count is what says whether the gap is closing.

## The invoice list

`invoice-list.html` is the agreed design for Ovation's main screen, settled with Dan
on 2026-09-06 over eleven rounds. **Open it in any browser.** It is one self contained
file with no build step, committed here rather than left at a hosted URL so it outlives
whatever service rendered it.

**It is a RENDERING, not the app.** It is HTML standing in for a SwiftUI window, so
three things in it are web idioms that must be translated rather than copied:

1. The action words are underlined. **They should not be.** Downbeat already ships the
   right control: `DBPlainButtonStyle` in `Downbeat/UI/Components/DownbeatButtonStyles.swift`,
   a word with padding, no border and no underline, used in 18 places. Ovation's quiet
   tier is that, not a link.
2. The window chrome, the traffic lights and the menu bar are drawn by hand here and are
   drawn by the system in the real app.
3. Type is drawn by the system in a real app. Here the faces are **embedded in the file**,
   so it needs no network at all (see below).

## What the design settles

| | |
| --- | --- |
| Shell | One window. Invoices, Expenses, Clients. Export and Import are File menu commands, Settings is in the app menu. Single window is a hard rule (PRD 41b), asserted by a test. |
| Sidebar | A full height panel in espresso running to the top of the window with the traffic lights on it, which is the macOS pattern when a sidebar carries colour. The title bar exists only over the content. |
| Window title | None. The Instrument Serif heading in the content names the screen, and the title bar carries no title, hidden as macOS apps with a large content heading do (Dan, 2026-09-23, ovation#123). The title bar keeps its height and its back control; only the title text went. The SwiftUI window hides its title to match. |
| The list | No group headings and no per row chips. Both said what the action word on the right already says. The groups still decide ORDER, they are simply not drawn (see ovation#49). |
| Column headers | Five, one per column: Shoot, Shoot date, Invoice, Amount, Action. Added 2026-09-09 at Dan's request, then chosen against three lighter sets. They reuse the sidebar card's label treatment and share the rows' own `--cols` grid, so a label cannot drift from its column. |
| A row's first column | The SHOOT carries the weight and the client goes quiet, always, not only where a client has several shoots (Dan, 2026-09-09). |
| An amount that is not a figure | An unpriced draft says `no price` and a comped invoice says `comped`, both quiet, in the amount column. Before this both drew `0.00` and read as one row while needing opposite actions (ovation#117). |
| A row | One line at 29px: client and shoot name, shoot date, invoice number or draft, amount, action. Venue and shoot times are deliberately absent and need a home (ovation#95). Where one invoice covers several shoots it names the LAST one, counts the rest, and shows a date span. |
| Actions | A word, not a button. "Mark cleared", never "Cleared": a control says what it does. There are two questions, and each opens the invoice: "Did it go?", on an invoice or a correction whose send may have gone out (ovation#1003, ovation#41), and "Which went?", on an invoice whose email could be more than one of its sends (Dan, 2026-12-25, ovation#41). |
| Selection | A tint only, no left bar. A bar flush against the espresso sidebar is invisible, and a tint is what macOS uses anyway. |
| Counts | Five, in the sidebar card, each appearing exactly once, and every one of them a count of INVOICES. Four until `To place` was added on 2026-09-10 (ovation#190, PRD 46d). No inventory counts: a number in the chrome only ever means this many things need you. |
| Money held | A figure, in dollars, on its own line UNDER the card rather than a fifth count in it, in the colour the rail's status lines use. Settled 2026-09-10 (ovation#187, PRD 46b), and drawn only when there is some. |
| Money waiting to be placed | A group at the TOP of the list, open and labelled, holding the invoices a client's held money could settle where it can settle more than one and Ovation will not choose (PRD 14j, 46d). Settled 2026-09-10 (ovation#190). |
| Idle invoices | Disclosures at the foot, with Sent awaiting payment open by default. No "Nothing to do" label above them: the group names already say it. |
| A late check | A check not cleared 7 days after it was recorded LEADS the list, under the waiting group, with no mark of its own. Settled 2026-09-29 (ovation#546, PRD 46h). |
| Search | Narrows the bands in place: a band with matches stays, its count narrowed and opened, and a band with none is not drawn. A search finding nothing says so. The card is not narrowed. Settled 2026-09-29 (ovation#449, PRD 39a); the field's own look is not settled. |
| Colour | Espresso `#3B2B21`. Light mode only, deliberately (PRD 43). No red anywhere (PRD 45). |

### Waiting on you to place money, settled 2026-09-10 (ovation#190)

**The case that needs Dan was the one nothing announced.** PRD 14j settles that where a client
with held money has more than one invoice open, Ovation applies it to neither and offers `Use it
here` on each. That offer was the whole surface: you met it by already being on one of those
invoices. The rail's held money figure was deliberately taken out of the Needs you card
(ovation#187), rightly, because most held money needs nobody, which also left the subset that
does need somebody with no count, no group and no route from the screen Dan works from.

**It was measured before it was drawn, and the measurement changed what the round was about.**
24 of 129 payments across 2019 to 2024 arrived while another of that client's invoices was still
open, 18.6%, and it happened to 3 of the 41 clients. So it is not a twice a decade case, and it is
concentrated. `scripts/measure-invoice-history.py` produces it, and the section it prints says in
the same breath that it is an upper bound: the export carries no payment amounts, so nothing in it
can say how often money was actually left over.

**Dan took the group AND the count**, over the list unchanged and over the group with no count.
The two are one option rather than two because PRD 46a says acting on a card line takes you to the
groups it rolls up, so a count with nowhere to go was never a candidate. `To place` counts
INVOICES, not clients, which is what keeps every line in that card counting one unit. The card is
chrome, so the line is on every screen that draws it, and `check-design-sidebar-card.sh` is what
holds them together.

**Two faults reached Dan in the round itself, and both are recorded because the fix is the
design.** The group COPIED its rows rather than moving them, so two invoices were drawn twice
under a header saying 2, and every row read correctly on its own: the fault existed only in the
list as a whole. And the band had nothing closing it, so the thirteen rows below it read as its
contents. `check-design-draws.sh` now refuses a list that draws one numbered invoice twice, which
is the first of those two, and the first ordinary row after the group carries the rule and air the
idle block already uses, which is the second. The round's own harness check had proved every
addition was inside the list and had never asked whether an invoice was now in it twice.

**One of the two invoices in the first fixture was a DRAFT**, which cannot have money placed on it
at all: PRD 14h is about OPEN invoices. The fixture now carries one client with two issued, open
invoices, which this list had none of, because a branch no fixture can reach is the branch that
ships untested.

**That reading was reversed on 2026-09-23, and the fixture now draws the reversal** (ovation#453,
ovation#656, PRD 14j). Dan decided a draft counts as an open invoice for 14j: a client with money
on account and more than one open invoice, drafts included, has it applied to none of them, and
their drafts join this group. The built list moved Cedar Hill's draft, `Side by Side concert`, into
the group from then on, while this file went on drawing it below as a draft to send, because the
file named its waiting rows by invoice number and a draft has none. It now names them by client
and shoot, the group holds three, and the card follows from the same rows: `To place 3` and
`To send 3` on all five screens that draw the rail. An unpriced draft still stays out (ovation#595),
and one whose send could not be settled is neither a draft nor sent and is not counted.

**Money held against a client with NO open invoice gets nothing here, and that is a decision**
(second round, same day, PRD 46e). It has no invoice to group, so the candidates were different:
nothing at all, a second quiet line under the rail's `Money held` figure naming the part with no
invoice open, and a `To return` count in the card. Dan kept nothing.

**Both rejected options are recorded with their reasons, because a no is only reversible if the
reasons are.** The split rail line states a fact where the fact already is and asks nothing of
anybody, which is both its case and why it is easy to look past. The `To return` count claims the
money is WORK, which is what every other line in that card means, and it would have to lead
somewhere, which today is the Clients screen.

**The cost is real and is stated rather than implied: nothing in Ovation ever prompts a return.**
After this the money is visible only where the client is. **No requirement says such money is owed
back**, which was checked rather than repeated: ovation#190's body said PRD 5.14a does, and 14a says
nothing of the kind. What is recorded is that a refund names the payment it came out of and held
money is netted against refunds (14e). Whether unused money is owed back at all is undecided, and
this round did not decide it. Frequency in front of him: 6 of 171 invoices across 2015 to 2024 were paid before
they were issued, median 11 days early, a floor rather than a total because the export carries no
payment amounts at all.

Drawn: `invoice-list.html` shows `.disc.open .lead` reading `Waiting on you to place money`.

Drawn: `invoice-list.html` shows `nav.side .card .ln` reading `To place`.

## The review and send screen

`review-send.html` is the agreed design for what Dan sees before an invoice leaves under his name,
settled with him over six rounds on 2026-09-09 (ovation#101). **Open it in any browser.** One self
contained file, no build step, nothing fetched.

**Press Send.** It runs, counts the seconds, and the sheet becomes the outcome. Three switches under
the record change what the invoice is and whether the send is refused: none of these states can be
seen from a still, which is why the file behaves rather than only draws.

| | |
| --- | --- |
| Where it lives | A sheet floating centred over the invoice screen, every corner rounded, which stays behind it (PRD 48a; it hung from the title bar until ovation#547). Nothing to navigate back from. Rejected: the document as a full screen with the recipients in a rail, and a third place in the invoice screen's own language. |
| The document | The settled invoice page at 47% of actual size, 380px of 816, in an 800px sheet, opening to 81% when pressed. |
| The recipients | The address and nothing else, unless it is not the person who booked the shoot, and then it names who was passed over. Silent on 30 of 31. |
| The sending states | The sheet becomes the outcome. The document and the recipients are replaced by one statement and one way onward. Working carries the elapsed seconds. |
| The warnings | A band across the sheet. The due date being past is information and carries no control; a shared address is a question and carries `That is right`, which stays answered. |
| Copying somebody | A row under Going to, on every email the sheet sends. Add someone becomes a field in the row, each address added is a line with Remove beside it, and one that cannot be read stays in its field with the reason under it while the Send is grayed. Settled over two rounds on 2026-12-25 as `settled/copy-to.html` (PRD 52l to 52o, ovation#1231). |
| The message | Editable in place, and an EMPTY one refuses the send: the reason is said under the message, the Send is greyed, and the greyed control carries what it is waiting for. |

### The preview is the attachment, and that is a requirement rather than a rendering detail

PRD 10c, settled by Dan during round 2: **in the built app there is ONE render.** The PDF is made
once, those bytes are shown, and the same bytes are attached. Requirement 10 already said "the exact
PDF", and an implementer can satisfy a reading of that with a faithful redrawing of the invoice on
screen beside a separately generated file. That is what this forbids. Two renderers agree on the day
they are written and then drift, and the drift is silent in the worst direction: the preview goes on
looking correct while the client receives something else, and the only person who could notice is
the one who never sees the file. It is tracked as ovation#167, and the guard it needs is a test
that the bytes displayed and the bytes sent are the same bytes, driven from ONE render, because a
test that renders twice and compares two outputs would pass while proving nothing.

**Round 2 was run twice because of it.** The first preview was a redrawing that re-typeset itself at
every size, so one option appeared to stop the line descriptions wrapping. A real page does not
re-wrap when you zoom it, so the choice had been offered on a picture that lied about what changes.
The preview in this file is the settled `invoice-pdf.html`, carried whole and handed to a frame, and
every size is that same page scaled.

### Two corrections this design makes to things already settled

**The invoice screen's foot says Review, not Send.** It opens this sheet, and a control that says
Send should send. `invoice.html` still says `Send` and has to change with this, or the two files
disagree (ovation#111).

**A rule that came out of it:** every figure on a surface keeps ONE right edge. The totals block was
a fixed width sitting in a narrower column, so it hung 16px past the line amounts. Capped at the
content width the two share an edge by construction rather than by two numbers happening to agree.
`check-invoice-screen-draws.sh` already claims this for the invoice screen; it is now a rule for
every surface that draws money.

### What it does not answer

The message is now Dan's own wording (PRD 52f1). The subject and all three sending sentences still
owe their cold read, rendered, in the state that produces each (PRD 41a). None has had it. Their
wording was held identical across every option in every round precisely so that no sentence could be
chosen for how it read, which means none of them has been chosen at all.

## The Expenses screen and the receipts to file

`receipts.html` is the agreed design for the Expenses screen, settled with Dan on 2026-09-29 over
six rendered rounds (`ovation#100`, `ovation#626`, `ovation#82`). **Open it in any browser.** One
self contained file, no build step, nothing fetched, carrying the shell from `shell/` and the rail's
foot from `rules/rail-foot.js` verbatim like every file that draws the window. The decision record
is inside it, each decision with its reason and the words Dan chose it by; this is the summary.

**Four switches draw every state the record describes**: ROUTE (Expenses from the rail, or the
card's Receipts to file line), OPEN (the receipt beside the list: an unsure amount, a possible
duplicate, a likely asset), WINDOW (1064, or the 860 point minimum) and the rail's settled day.

| | |
| --- | --- |
| The place | ONE screen. Expenses in the rail opens the receipts waiting to be filed with the filed expenses under them in the same list, each under a band; the card's Receipts to file line opens the same screen narrowed to the queue. Rejected: a queue and a filed list as two screens. |
| The layout | The list beside the receipt, the open receipt's fields beside the list. Rejected: a full width list opening the receipt in its place, and one receipt at a time with Previous and Next. |
| The row | Newest first, one line, and every row's word is File, so the Action column is 48 points. A filed row keeps the queue's columns and puts its category under the vendor. |
| At 860 points | The vendor gives way: 5 of the 20 receipts shorten and every row stays one line (`measured 2026-09-29`). Rejected: the date under the vendor, which made the 20 rows need 1,395 points against 988. |
| An unsure field | The quiet word `unsure` in its cell; the readings are beside the empty field in the receipt. Rejected: both readings in the row, and a blank. |
| A possible duplicate | Both answers, Both are real and Delete this one, under the flag on each row of the pair. Rejected: in the receipt panel, and a pairing view. |
| A likely asset | A line under the Amount naming the 2,500.00 threshold with PRD 9.4's per item caveat, then Asset Yes and No. Rejected: a quiet word, and a suggestion with no reason. |
| Categories and threshold | PRD 19's list as it stands; the threshold is a field in a pane of the standard Mac Settings window. |

**Two corrections to what the rounds drew, both said in the file.** A filed row names its CATEGORY
(Software), where the round printed the Schedule C line it maps to (Office expense). And the fifteen
filed expenses are drawn a month earlier than the round drew them, because at its dates eleven of
them had the same vendor, day and amount as a receipt still waiting, which the duplicate rule would
flag against each other.

**The card now has rows behind its last line.** `Receipts to file` is counted from the twenty queue
rows, each stamped with the line, and `check-design-sidebar-card.sh` compares them; the other four
files carry the same 20, up from a 7 that nothing counted, because the card is chrome.

What it does not answer is listed in the file under `What is deliberately still open`: what a pair
of rows shows once answered, what File in the receipt waits on, the Settings pane itself, and two
layout calls that are Claude's rather than Dan's.

## The shell every file carries

**`shell/` holds the six parts that are the same in every file that draws the app**, and
`scripts/check-design-shell-inline.sh` refuses any file whose copy has drifted from them. It runs
in the ordinary suite and on every push. The parts are `fonts.css` (the four embedded faces),
`reset.css` (box sizing), `chrome.css` (the desktop and the menu bar), `palette.css` (the twenty
seven colour tokens), `window.css` (the window, the espresso sidebar with its card and status,
the title bar, and the content area's toolbar and scroll region) and `page.css` (the record page
the rendering sits on: the page palette in light and dark, the body in Archivo, the eyebrow, and the
heading in Instrument Serif).

**`page.css` is the one part that is not the window** (ovation#165, 2026-09-29). ovation#120 lifted
the screen's shell out and left the page around it alone, and it had already diverged:
`invoice.html` was set in the system typeface on a warm grey with a plain 26px heading, beside three
files in the settled faces. Dan saw a before and after of that page and could not see the difference,
so this was a tidy up rather than a design choice. It carries type and colour and no layout: the list
files lay their page out as a flex column with generous gaps, and that layout applied to
`invoice.html` verbatim put its window 506px down (`measured 2026-09-29`), past the ceiling below.
So each file keeps its own layout rules beside the part. `invoice-pdf.html` declares it carries none,
because its page is set in the paper's own faces.

**THE SHELL IS THE WINDOW CHROME, AND NOT ANY SCREEN'S CONTENT** (ovation#179, settled 2026-09-09).
`window.css` used to hold the invoice list's column headers, rows, run marks and disclosures, and
`palette.css` held `--cols`, the column widths they are laid out on. So settling a question about
ONE screen was an edit to a file every screen copies: four rounds on the invoice list on 2026-09-09
changed two shell parts and had to be pasted into three files the change could not affect.

Measured rather than argued, by rendering each file and asking the browser which of those rules
matched anything: `.row` drew 13 rows in `invoice-list.html` and nothing at all in `clients.html`,
`invoice.html` or `review-send.html`. Those 29 rules and `--cols` now live in the one file that
draws them, with the rounds' own reasoning beside them. `.toolbar`, `.scroll` and `.act` stayed in
the shell, because Clients draws all three.

Nothing moved: every element of all five files was rendered before and after and compared on box,
colour, background, type, weight, borders and grid columns. The rejected run mark option `.N2` went
with the move, because outside the shell's exemption `check-design-dead-rules.sh` could see it, and
only `N3` is ever applied.

**Each file carries its own VERBATIM copy rather than a `<link>`**, because a design file may reach
outside itself never, which the check above enforces. Two copies of one thing with nothing comparing
them is what this is for.

**And something WRITES it.** `scripts/write-design-shell.sh` puts each part into every file that
declares it, so keeping five copies in step is a command rather than careful copying. It patches the
CODE lines by diff and leaves everything else where it is, because these copies are not plain
copies: `invoice-list.html` interleaves its rounds' own decision records among the shell's rules,
and a wholesale replacement would delete the most expensive thing in the file. A copy it cannot
locate is a refusal rather than an insertion at a guessed place. The check above names it in its
refusal; it used to end with "paste the part back into the file", and nothing pasted (ovation#177).

**Nothing was harmonised to build it.** The parts were measured out of the three files as the runs
they already agreed on, byte for byte, so the extraction moved no CSS and all four files render
pixel for pixel identically to how they rendered before it (checked, not assumed: each was rendered
headless before and after and the images hashed).

## Something measures what these files DRAW

**`scripts/check-design-draws.sh` renders every file at 1440px and 1280px and asserts what is true
of every one of them** (ovation#141, `asserted by check-design-draws.sh`). Until it existed the
record was checked for source properties and no rendered ones: one check asserts a file reaches
outside itself never, one asserts its copy of each rule matches `rules/`, one runs 150 executable
cases (`asserted by test-design-rules.sh`). Every one reads TEXT, so the class of fault a design
record exists to catch was the class nothing could see. Five were found by a person looking on
2026-09-08 alone.

**Two widths, because a list judged at one size is half judged.** 1440 is the window these files
were designed in and 1280 is the narrowest laptop they are opened on
(`asserted by check-design-draws.sh`).

What it claims, each seen to fail on a planted defect before it was believed:

1. **The console is silent at rest**, with the catcher installed before the page's own scripts,
   because a page that threw on the way up renders as a blank white sheet that reads as a layout
   problem.
2. **The page drew something.** Without this every claim below passes over an empty page.
3. **Nothing is cut off with no way to reach it.** Measured in bounding rects rather than
   `scrollWidth`, so a scaled preview is not accused and an ellipsis is not called clipping, and
   against the NEAREST clipping ancestor only, so a pane parked flush with the window's edge is not
   reported against the stage behind it.
4. **The page does not scroll sideways.**
5. **Every figure in a block that says its figures line up does**, within a pixel. The block is
   MARKED with `data-one-edge`, carrying the selector for its own figures, because `invoice.html`
   spells them `.fig` and `invoice-pdf.html` spells them `.num` and `.amt`.
6. **The console is still silent after every control on the page has been pressed.** A design file
   shows one state at rest and carries several, and the state it opens on is the only one every
   other check has ever seen. This is what ovation#170 needed: the invoice PDF threw on any line
   carrying an explicitly empty hours value, and the only fixture with one was three buttons away.
   **Each control is pressed from the page at rest, in a page of its own** (ovation#184). They used
   to be pressed in one page in document order, so a control an earlier press had removed was
   pressed while off the page, where a handler listening on the document never hears it: on
   2026-09-14 five of the invoice screen's fourteen controls and five of the review sheet's sixteen
   were gone by the time the pass reached them. A floor on the number pressed could not have seen
   it, since a control off the page still counted as pressed. It costs a page per control, 78 across
   the record at both widths, which took the check from 0.78s to 5.80s on the one browser renderer.

**A claim that could never fail was written and then deleted rather than kept.** "The app window is
drawn at its declared width" cannot be made from a rendering, because `getComputedStyle` returns the
USED width: a squeezed window reports the squeezed number as its declaration and the two always
agree. The fault it was aimed at is claim 3.

**It runs in the Linux CI parts as well as on Dan's Mac** (ovation#160). Before that, the rendered
checks ran on exactly one machine and both CI jobs answered CANNOT MEASURE, so a push from anywhere
else was judged without them.

**A failed rendered case says what the check printed** (ovation#282). The suites used to render a
damaged file once for its exit status and again for the names of the claims that fired, keeping
nothing of the second run but the lines one pattern matched. On 2026-09-13 on CI one run refused and
the next came back as an empty string, with no record of what it had said. Every rendered suite now
renders each case once through `scripts/lib/rendered-run.sh`, and a status, a claim list or a
sentence that does not match quotes the run, saying whether it printed nothing at all or printed
something that named no claim. The renderer likewise tells a browser that returned no page from one
that returned a page with no report in it. It was not reproduced: 286 renders of the same damaged
file, serial and up to forty at once, all named the one claim.

**A check starts one browser, however many files it renders** (ovation#183). Every render used to
start its own browser, and the start was most of the cost: 0.13s of a 0.16s render of `invoice.html`.
Now a check opens one browser and renders each file, at each width, as a fresh page in it. A fresh
page each time rather than every probe injected into one page, because the probes are not
independent: one presses every control and two drive their screens, so a shared page would measure
what another probe pressed. Before the change every probe was run against every committed file both
ways and all 27 reports were identical, and every check printed the same words. Measured back to
back on 2026-09-14, three samples each, fastest shown: `check-design-draws.sh` 1.79s to 0.78s, the
token check 0.86s to 0.43s, the sidebar check 0.72s to 0.41s, the window ceiling check 0.87s to
0.46s, and the six rendering suites together 34.9s to 23.2s, which also counts rendering each case
once. The one thing that moved with it: the old renderer ran the page's timers forward on a virtual
clock before taking the page, and this reads the report as soon as the page has loaded and the probe
has written it. No probe writes later than that, and the record's only timer starts when Send is
pressed.

**Each page is asked for as a new window of its size**, because the Linux runner's browser refused
a size given to an ordinary page after accepting it once or twice, which the Mac browser never did,
so only CI could see it. Asked for that way, all 27 reports still matched the old renderer's. And
**every tool that renders gets its browser through one call** that answers CANNOT MEASURE when there
is none: the window ceiling check had asked for a browser and never looked at the answer, so on a
machine without one it died with a traceback instead, and its suite could not reach its own
CANNOT MEASURE either.

## Each file's own list of what it does not answer is checked too

**`scripts/check-design-record-open.sh` now reads each design file's own open list as well as this
record's** (ovation#200). Three files carry a list about themselves, and until then nothing checked
any of them. One was false on the day the issue was filed: `invoice-list.html` told its reader that
money held against a client had no surface there, which PRD 46b and 46d had made untrue the same
day. It was found by hand, while looking for something else.

**They carried three different headings and now carry one.** `What is left`, `What this still is
not` and `What is deliberately still open` were one kind of list under three names, so nothing could
find them all. They are all `What is deliberately still open` now.

**A file that carries none is named rather than passed over.** `invoice.html` and `invoice-pdf.html`
keep their records here in the README, so having none is right; a file that LOST its list would
otherwise look the same.

**The first run found one stale citation and a second entry beside it.** `invoice-list.html` still
listed the app icon as outstanding, citing an issue closed weeks ago, and listed review and send as
a screen still to be designed when its file sits in this folder. Both corrected in place.

**What it still cannot catch is the larger half.** These lists are prose, so what is checkable is
what they CITE. The entry that caused the issue named nothing at all, and would pass. Requiring a
citation per entry was considered and not done, because splitting prose into entries is a guess
about markup and a guard that guesses is one whose refusals cannot be trusted.

## The card is a rollup, and its figures are counted rather than typed

**`scripts/check-design-sidebar-card.sh` now also compares each card line against the rows the same
file draws under it** (ovation#198, PRD 46a). Until then it proved the four files draw the SAME
card, line for line, and nothing proved any of those figures agreed with the screen it sits on. The
only thing keeping them in step was that a person wrote both, which is the fault Dan found on
2026-09-10 in the invoice list: a band saying 2 above a list that did not hold 2
(`asserted by check-design-sidebar-card.sh`).

**The mapping lives in `invoice-list.html`, not in the check.** `CARD_LINES` names, for each line,
the row ACTIONS it rolls up. The card's figure is counted from that, and every row is stamped with
the line it was counted into as it is built, so the check compares two readings of one derivation
rather than the file's idea of the mapping against a second one written beside the checker.

**Five lines can be judged and twenty cannot, and the check says so rather than passing over
them.** `Receipts to file` is judged in `receipts.html`, which draws the receipts it counts, and in
no other file; and the files that are not a list draw the card without drawing any rows beneath it. A run that judged five lines and a run that judged none would otherwise end with
the same sentence.

**Two drafts belong to no line, deliberately.** The one waiting for a date and the one waiting for
an hours figure cannot be sent, so they are not `To send`, and the card has no line for them. It is
recorded because a row in no line looks exactly like a row somebody forgot to map.

## The settled day is drawn on every screen that draws the rail (ovation#193)

**Every file that draws the rail carries a switch for a settled day**, and
`scripts/check-design-sidebar-card.sh` presses it in each one and compares the rails in both states.
Until 2026-09-13 only `clients.html` could draw a settled day, so on three of the four screens it had
never been drawn at all, and the comparison ran only in the state each file opens in. The rail is
chrome: whatever the settled day looks like, it looks like that everywhere.

**Nothing new was designed.** The settled rail is the one round 3 settled on the Clients screen:
`Nothing waiting` in place of the counts, and no held money line, because a quantity of nothing is
not drawn (PRD 46b). Its one CSS rule, `.card .quiet`, moved from `clients.html` into
`shell/window.css`, since it belongs to the card and every file carries the card. Each switch uses
its own file's existing idiom: the Clients tab in `invoice-list.html`, a group on the first state row
in `invoice.html`, and a row of the sheet's switches in `review-send.html`. Only the rail moves. What
the invoice list, the invoice and the sheet look like on a day with nothing waiting was never
designed, and a switch is not the place to design it.

**The rule is judged before the rails are compared**, because files agreeing on a held line
drawn at zero agree perfectly. A settled card that says nothing at all is refused too, since a card
drawing nothing reads as one that failed to draw. A file whose switch cannot reach a settled day is
refused by name rather than passed over.

**Where the invoice screen's switch went was measured, not chosen.** On its own row it would have
cost 40px above a window already starting 437px down, and on the second state row it wrapped that
row and put the window at 477px (`measured 2026-09-14`), past the 460px ceiling
(`asserted by check-design-window-top.sh`). On the first row it fits.

## The window comes before the reading, and something measures it

**`scripts/check-design-window-top.sh` renders every file in an 800px laptop window and refuses one
whose app window starts more than 460px down the page** (ovation#192,
`asserted by check-design-window-top.sh`). The number cannot be read
from any stylesheet: it is the sum of whatever masthead, prose, notice and switches happen to sit
above the window, at that width, in whatever the browser makes of them.

**The ceiling is derived from a decision this record already held, rather than invented.**
`invoice.html` cut two prose blocks from above its window because carrying all three took the top of
the design from 380px down the page to 514px, which is more than half an 800px screen gone before
the thing the page exists to show. 380 was the state that decision accepted and 514 the state it
rejected; 460 sits between them. It is a GROWTH guard: it says a page may not drift back into a
shape that was looked at and refused, not that any page is well composed.

**Nothing enforced it, and everything had drifted.** Measured on 2026-09-10, the first time anything
looked: `invoice-list.html` 340px, `invoice.html` 437px, `clients.html` 830px and
`review-send.html` 1574px. Two of the four put a whole laptop screen, or two, of reading in front of
the design. The fault had already cost a red build: one extra row of state switches added about 40px
above the invoice window, the Linux runner renders the page taller than this Mac, the due date terms
opened below the fold, and `check-invoice-screen-draws.sh` refused an unrelated claim saying it
could not measure them. The refusal was correct and named the wrong subject.

**What changed in the two files, said plainly because it is a change to a settled record.** No
screen was touched: `.screen` and everything inside it is byte for byte what it was. What moved is
the reading matter around it. `clients.html` keeps its masthead above the window and its reading
notice and driving instructions now sit beneath it. `review-send.html` keeps its eyebrow and
heading above and its whole record, including why the screen exists and what to press, now sits
beneath. Both now read the way `invoice.html` already did: the thing, then the argument for it.

**And `invoice.html` was trimmed back rather than the ceiling moved** (ovation#205, 2026-09-29). It
had drifted 57px back towards the state the decision refused, leaving 23px of headroom, so the next
row of switches would have stopped a build in the middle of something else. Only how to drive the
screen and its switches now sit above the window; where the record came from, and the verdict of the
rules the page carries, sit below it. With the shared page (ovation#165) and no panel around the
stage, the window starts at 285px (`measured 2026-09-29`), under the 380px that decision accepted.

## A control keeps its container's inset, and something measures it

**A control inside a table cell or panel keeps the same inset from the container's edge as the
other controls there** (Dan, 2026-09-29, ovation#625, PRD 48c). He made it a standing rule on the
ovation#489 round, where the chosen type's chooser sat against the left edge of its cell with its
rounded border touching the column's edge. A control touching its container reads as spilling out
of it, and one held further in than its neighbours reads as a slip rather than a layout. The
chooser's own fix, the adding row's tint reaching past the columns, is recorded under the invoice
screen below.

**`scripts/check-design-control-inset.sh` measures it in a rendering**, at rest and after each
control on the page is pressed, because the fault lived in a row that exists only after `Add a
line`, and at both the declared window and the app's minimum one, the half screen Dan works at. The edge is one anybody can see: a background unlike what is behind it, a shadow, or a
border on that side, so an unpainted column edge is not an edge and a field drawing only a rule
beneath it has no left edge. A borderless word is measured by its words, since its padding is
invisible. It refuses a control at its edge on any side, and controls pushed against one
container's left and right edges at insets that differ by more than a pixel. Run against
`invoice.html` as it stood before the ovation#489 fix, it refuses the chooser and the amount field
at 0px, which is the fault Dan saw.

**It found three more on its first run, and each is filed rather than fixed here**, because each
is a look rather than a slip: the rail foot's first `Read` runs past the inset the other foot
controls keep because its short name does not give way (ovation#633, shell chrome, so all three
files that draw the rail); the review sheet's page preview is wider than its column's padding
leaves, so it sits far closer to the right edge than the left (ovation#634); and the review
sheet's `Cancel` starts further in than `Send` ends (ovation#635). Each is exempted in
`scripts/design-inset-exemptions.tsv` under its issue, and the check refuses the line as stale the
day its difference is gone.

**The rail foot is fixed** (ovation#633, 2026-10-08). The name running long was the second one,
`Backup 3 days behind`, not the first: nothing let a name shrink, so it pushed its `Read` 3.2px
past the 21px the foot's other controls keep. The name now gives way with an ellipsis and `Read`
does not shrink, which is "Shortened beside Read" (PRD 44c) as decided, in `shell/window.css` and
so in every file that draws the rail, and the four exemption lines went with it. The app's rail
does not have the fault, for a stronger reason: every short name it can draw is measured to fit
whole beside `Read`, by `RailFootTests` in the foot's face against the column it really has and by
`ShellViewTests`, which lays `RailFootLine` out for each name, so no name has to give way there.

**The review sheet's page fits its column** (ovation#634, 2026-10-08). The page is 380px, 816 at
47% (PRD 52b), in a 402px column with a 1px rule on its right, and the column's 18px sides left it
365px, so it ran 14px into the right padding. The page was not shrunk and the column was not
widened, since both numbers were settled: the column's sides are now what the page leaves,
10.5px each, which is where the app already puts it, a 380 point page centred in its 402 point
stage (`ReviewSheet`, `measured 2026-10-08` by reading its frame, not by a rendering). Its
exemption line went with it.

## The page's theme stops at the screen, and something measures it

**Each design file is a record page drawn around an app screen, and only the page follows the
reader's light or dark setting.** The app is pinned to light (ovation#479), so nothing inside
`.screen` may change with the page's `--page-*` tokens. Twice on 2026-09-29 it did, both in
`review-send.html`: the message editor was painted from `--page-panel`, and the title bar's words
set no colour of their own and inherited the page's ink, so in a dark page the screen drew dark on
dark. The second named no token at all, which is why this is measured rather than searched for.

**`scripts/check-design-window-theme.sh` renders every file with the page forced light and again
forced dark**, at rest and after each control is pressed, and refuses a screen that paints any
background, drawn border, shadow or words differently between the two. The review sheet's two are
exempted in `scripts/design-theme-exemptions.tsv` under ovation#547, whose branch is fixing that
file, and the lines go when it merges, since the check refuses them as stale from then on.

## Every decision says where it is drawn, and something draws it

**A settled decision in this record carries a `Drawn:` line naming the file and the presses that
show it** (Dan, 2026-09-29, ovation#197, the claim per decision shape). Twice on 2026-09-10 the
state a round was judging could not be drawn by its own file: `clients.html` opened on a client
holding no money, and `invoice-list.html` had no client with two open invoices, which is the whole
subject of PRD 14j. Every other check asserts things about what IS drawn, so a state no fixture
reaches was invisible to all of them. A claim reads:

    Drawn: `invoice.html` pressing `sent` then `2 invoices open` shows `.heldoffer .heldbtn` reading `Use it here`.

Each press is the exact words of one drawn element, pressed where they sit, and `words @ selector`
names which when the words are on more than one. `shows` is a selector at least one element of
which must be drawn after the last press, and `reading` is optional. A decision is a heading
carrying `settled <YYYY-MM-DD>`, which is how every decision here is already headed, and its claims
are the ones under that heading.

**`scripts/check-design-decisions-drawn.sh` renders every claim and refuses one that does not
draw**, and refuses a decision settled after 2026-09-29 that carries none. A decision settled on
or before that day is counted by line rather than refused, so the rule never demanded the whole
record at once; every decision in the record was given a claim with the check anyway, so that
count starts at nothing. A claim proves its state can be drawn, never that it is drawn right,
which is still the other checks' and Dan's.

## One popup list, and something that keeps it the only one

**`scripts/check-design-shared-components.sh` refuses a second hand rolled copy of a component the
record shares** (ovation#149). Today that is one component: `.poplist`, the popup list of choices,
used twice on the invoice screen. It was built as TWO, `.typelist` and `.duelist`, and merged in the
same change; what shipped without it was the guard that keeps it the only one. A shared component
created to end N copies converts the site in front of whoever built it and leaves the rest standing,
and the next screen either copies it by eye or invents its own. The receipts queue, the review and
send screen and the Clients screen are each going to want a short list of choices.

**A copy is recognised by its SHAPE, not its name**, because the name is the thing a copy changes: a
class that positions itself absolutely and has rules for the choices inside it. That is what a hand
rolled copy has to declare in order to work at all. Measured across the record, exactly one class
matches. The near misses are asserted too, because a guard that accused them is one people learn to
skip: a veil that is positioned and holds no choices is not a popup list, and a sidebar of buttons
that is not positioned is not one either.

**`scripts/check-design-collisions.py` is the round tool beside it** (ovation#132), and it now has a
suite. It takes a settled stylesheet and one round's, and refuses a class name the round redefined
without declaring. Two outcomes it did not have: a reuse entry naming a class NEITHER sheet defines
is refused, which is the long list its own header warns about caught one entry at a time, and a
stylesheet that is not there is refused rather than read as an empty one, which would report a clean
round for a mistyped path.

**`scripts/lift-design-harness.sh` is the other round tool** (ovation#196), and it does the step
before the switcher. A round redraws a screen that is already settled here, so it starts by getting
that screen OUT of its design file: the stylesheet and the builder pulled out, the rules that belong
to the page retargeted onto the screen, the file's own mounting code left behind, and one variable
per value the round moves wired through a `buildScreen(variant)` that picks its fixture by label and
refuses a label that is not on exactly one. That was done by hand twice on 2026-09-10, for
ovation#191 and ovation#98.

**What it adds is the proof the lift was faithful**, which is the half that was skipped both times.
A lifted screen loses whatever it was inheriting from the page around it SILENTLY, because the
extracted copy still renders and still looks finished, so `--check` renders the design file and the
harness in one browser and compares option 1 element by element, tag, classes and box. The harness is
drawn in a page the screen has never met, with its own `body` rule declared after the lifted
stylesheet, so a page rule the lift left behind loses there exactly as it would lose to the
switcher's chrome. What may legitimately differ is a PARAMETER rather than a constant, because the
two harnesses lifted so far differ in it: the spec names a tolerance in pixels and the selectors
whose elements are not compared, every run prints both, and a selector that matches nothing is
refused rather than passed. The same comparison is what found ovation#194, where two renderings
differed by 3px in one row and the cause was the document mode rather than the lift.

**And it proves each move moves something** (ovation#407). The faithfulness comparison draws option
1, the one option where a moved value still holds its original, so it cannot see a move that does
nothing. One did nothing on 2026-09-19: `invoice-list.html` held its rows in a literal evaluated once
at load, the lift turned a word inside it into a variable nobody read while building, and a round
offered a choice between two copies of one screen with the lift and `--check` both green. So every
move in the spec lists the `values` the round's options give it, and `--check` draws option 1's
fixture once per value, markup and boxes, and refuses with exit 8 when two draw the same screen.

**A move can be a stylesheet rule** (ovation#560). Every round of ovation#110 moved a CSS value, and
because the lift moved builder values only, each was a hand built frame embedding the whole design
file, which shipped an empty frame, a window cut off by a scroll that did not happen, and a readout
that did not match its drawing. A move naming a `rule` and a `property` rewrites that declaration as
a custom property whose fallback is the file's own value, and `buildScreen` sets it on the screen it
builds, so options drawn side by side cannot reach each other's value. The proof that it moves
anything compares computed style as well as markup and boxes, since a colour moves neither, and
leaves the lift's own custom property out of the markup, so a declaration a later rule overrides is
refused as inert rather than passed.

**And a round can frame the design file instead of lifting it.** A spec whose `mode` is `frame`
writes a builder that draws the committed file itself in a frame showing only its `.win`, with each
option's stylesheet moves set inside its own frame and an optional round script run after the file's
own. It is the frame those rounds built by hand, with their three faults made its job: every closing
tag in the embedded page is escaped, so it cannot end the switcher's script; the frame is as tall as
its page and placed by the window's measured position, so it never relies on a scroll; and its caption,
the window's width and the scale it is drawn at, is measured in the switcher's own page. `--check`
draws it the way the switcher does and refuses, with exit 9, an empty frame, a frame showing anything
but the window, and a caption that disagrees with the drawing. The frame is also pinned to the top of
the stage, since the switcher's centring left about 250 points of empty stage above a framed window,
and it is fitted again whenever its stage changes size, so an option built while hidden is measured
when its tab is shown; `--check` refuses both.

## Nothing carries CSS for a screen it does not draw

**`scripts/check-design-dead-rules.sh` refuses a rule the file that holds it can never apply.** Each
design file was built by copying the last one, so the largest of them carried 109 rules for other
screens: the Clients rows and panels, the invoice list's row treatments, the switcher chrome left
behind when the chooser was stripped out, and the CSS of an option round 1 rejected. Every one had a
docstring, which is what made them read as considered choices rather than leftovers. One of them,
`.nrow`, is the class name collision ovation#120 exists for.

**The predicate is source level and deliberately narrower than "matches no element".** A rule is
dead when the classes in its selector are named nowhere in the file outside its own stylesheets, and
the only two places that count are a `class` attribute and a STRING LITERAL in the script that
builds the markup. That is where a class name has to be written to reach an element, so a rule for a
state nothing has pressed yet is still alive, while the record's prose and the script's own comments
cannot rescue anything. `check-design-tokens-resolve.sh` reports a much larger set, DRAWN BY
NOTHING, which includes every `:hover`, every `:focus-visible` and every menu that is only in the
DOM while it is open; deleting on that reading would delete live rules.

**A rule the file carries verbatim from `shell/` is not judged here**, because a shell part is one
unit and the check above requires it whole. Whether the shell is cut into the right parts is
ovation#179.

**208 rules and 24 orphaned comments were deleted on 2026-09-09 and nothing moved.** Proved rather
than assumed: every element of all four files was rendered before and after and compared on its box,
its colour, its background, its type, its weight and its borders. 142, 183, 269 and 181 elements,
every one identical.

**One thing was fixed, and it is the whole reason ovation#120 existed.** The palette was moved off
`.win` and onto `.screen` in `invoice.html` on 2026-09-08, because every rule OUTSIDE the app window
resolved `var(--anything)` to nothing. `invoice-list.html` and `clients.html` never received that
fix and went on carrying the palette on `.win` for as long as nothing compared them. They have it
now. It changed no colour that was already working, which is why the images are identical.

**`invoice-pdf.html` carries none of the shell and says so in its own words**, one line per part
with the reason: it is an A4 page a stranger receives, set in Merriweather and Lato, with no
desktop, no menu bar and no window. The escape is a sentence in that file rather than a list of
exempt filenames inside the guard, because a guard naming its exceptions stops covering the moment
a second file satisfies the same reason. A file that declares it carries no shell and then carries
it anyway is refused, so the exemption cannot outlive its reason.

**A second guard came out of that fix**, `scripts/check-design-tokens-resolve.sh`. It renders every
design file and asks each element what the colour tokens its rules NAME actually resolved to, because
a token that is referenced but never defined leaves no error and no mark: the declaration goes on
reading as correct and the fault is that something is not drawn. **It would not have caught the
original fault, and that was measured rather than assumed.** Both files were rebuilt with the palette
put back on `.win` and both passed: `invoice-list.html` because nothing outside the window names a
token at all, and `invoice.html` because the Edit chip that named `var(--accent)` is only in the page
while the menu is OPEN, and a file rendered at rest does not draw it. What it does hold is every
token named by a rule that is drawing right now, which is the same fault on the surface a person is
actually looking at. Closing the rest means driving each file into the states it can be in before
measuring, which belongs to ovation#141.

**It also counts the rules that match nothing**, and the count is large: 154 in `invoice.html` and 16
in `invoice-list.html` on 2026-09-09. Some are states the file is not currently in, and some are the
switcher's own chrome (`.tab`, `.notice`, `.readout`, `.verdict`) left behind when the chooser was
stripped out, which is ovation#148.

**What is not done yet is ovation#132**, the other half: nothing stops a screen redefining a shell
class, which is how `.nrow` (already the Clients names column) came to be reused by the narrowed
invoice list and reached rows it was never written for. Measured on 2026-09-09, against the shell's
55 class names: `invoice-list.html` reuses none, `clients.html` reuses 9 and `invoice.html` reuses
14. Some of those are deliberate inheritance and some are the `.nrow` fault again, and telling them
apart is what that issue is.
## Four rounds on 2026-09-09

Run with the `design-rounds` skill and its `make-switcher.py`, each option measured in a
real browser before it was shown and again after it was applied.

1. **What the amount column says when there is no amount.** Two rows can hold no money and
   mean opposite things. Dan took `no price` and `comped` over three lighter options,
   including leaving either to be inferred from a figure.
2. **Which columns carry a label.** He asked for headers, then chose every column over the
   four data columns, the two ambiguous ones, and the amount alone. He named the first
   column `Shoot`.
3. **What carries the weight in the first column.** Shown on a client holding three separate
   invoices for three shoots, beside a single invoice covering two, because those two look
   alike and are not the same thing. He chose the shoot, and stated the rule rather than the
   case: "this is always, not just when they have several shoots."
4. **Where the space for the shoot title comes from.** The bold shoot stopped fitting.
   He chose the action column, which was then measured to its true floor of 84px rather
   than the 100px first offered, because the widest thing it ever holds is `Mark cleared`
   at 80px. That takes the first column to 384px, and the worst row needs 393px, so the
   longest titles still shorten. He was shown two ways to close the last 9px, the client
   giving way and a wider window, and took neither.

**What that costs, deliberately.** `Uncle Vanya, opening night` ellipsises in the committed
file. It is left visible in the record rather than shortened out of the fixture, because a
design record that hides the cost it accepted is not a record.

**Three faults were caught by reading the browser back rather than by looking**, and each
would have shipped: a rule at `.said` that loses on specificity to `.row .amt` and paints
nothing; an option that widened the screen while `.win` kept its own fixed width, so three
options drew at one size under a readout naming three; and a date column narrowed to 96px
where the span did not shorten but overflowed 17px into the invoice number.

## Every file declares a doctype, and something asserts it

**A file with no doctype is rendered in QUIRKS mode by every browser**, and until 2026-09-10 three
of these five had none while two had one, so the record was written in two different sets of layout
rules without anybody knowing. The two modes lay out a line box differently: in the invoice screen's
history pane, the same markup, the same stylesheet, the same embedded faces and every computed
property identical measured 37.95px in one mode and 41.06px in the other.

**It matters because these files are compared with each other and with themselves.** The rail is
compared across every one that draws it, the committed picture is compared with the layout its file draws, and
a design round lifts a screen out of a file and has to prove the lift still draws the same screen.
Every one of those was measuring the document mode as well as the design.

**`check-design-draws.sh` asserts the MODE, not the declaration**, because a file can carry the
string and still land in quirks. Its suite plants the defect by deleting the doctype from a file
that has one. Found while building a round for ovation#191, by comparing a lifted screen against
the file it came from and getting a refusal nobody had asked for (ovation#194).

## It needs nothing external

**Zero network requests, and `scripts/check-design-self-contained.sh` is what keeps that true.**
It runs in the ordinary suite and on every push, and refuses any file here that reaches the network
OR names another file on disk. Until ovation#114 this paragraph was a claim with nothing behind it:
a `<link>` to a font service added by anyone would have made it false with no symptom at all, since
the file goes on rendering perfectly on a machine with a network and fails only years later,
offline, which is the exact scenario the embedding exists for.

The three typefaces are embedded as base64 inside the file, so it
renders identically with no internet, forever. `scripts/embed-web-fonts.py` is what does the
embedding (ovation#115), so the step is the same for every file rather than as good as whoever did
it that day: it takes a Google Fonts CSS URL, keeps the latin subset, folds a variable font served
as one file into a single face with a weight range, and REFUSES a face it could not verify rather
than emitting one. A face that quietly fails to embed falls back to a system font and the page
still looks finished. Latin subset only, since the page is pure
ASCII. Archivo is a variable font and Google serves one identical file for all four weights,
verified by hash, so it is embedded once with a weight range rather than four times, which
saved 105KB. All three families are open licensed (OFL), so embedding is permitted. The file
is 119KB as a result, up from 30KB, which is the price of the record being self contained.

`invoice-list.png` is a rendering of the same file at 2x, framed to the window, for when an
image is more convenient than opening the page. **`scripts/build-design-screenshot.sh` makes it,
and `--check` says when it has gone stale** (ovation#178). Nothing produced it until 2026-09-09,
and it had silently described a screen four settled rounds out of date; it was noticed only because
the fixture happened to change.

The crop is the `.screen` rect read out of the rendering, so a screen that changes size is framed
correctly without anybody adjusting a number. `--check` compares the LAYOUT rather than the pixels,
recorded in `invoice-list.png.layout` beside it: two machines do not produce identical PNGs, so a
byte comparison would be red everywhere but the machine that last rendered it. It does not move
when the prose around the screen is edited, which is what makes it a check people can keep, and it
moves the moment the screen is drawn differently.

## Type

Instrument Serif for the window title. Archivo for everything else. IBM Plex Mono for
every figure, date and invoice number, always with tabular figures so money aligns.

## Motion

**There is ONE curve and there are TWO durations, and every number here is quoted from a file that
draws it rather than from a sentence about it** (ovation#124, L638). Nothing recorded how movement
works until this was written, so the first transition was about to become the precedent by accident
and the next screen would have copied it by eye.

**The slide is 280ms on `cubic-bezier(.32,.72,0,1)`.** `docs/design/invoice.html:852` draws it, on
the invoice's audit history pane: the pane's own width goes from 0 to 300px, so it arrives from the
right edge and the invoice beside it gives up width to the left rather than being covered (Dan,
2026-09-07, "it should push the invoice over, not cover it", PRD 51d). It was measured rather than
trusted once the width was settled: the browser reported the slide running 3ms to 278ms against the
280 it is written to take, recorded under the invoice screen below.

**The list to invoice arrival is written as THAT SAME motion, and no committed file draws it.** The
invoice screen's own table says the list stands aside to the left by 18% while the invoice comes in
from the right, 280ms; `docs/design/invoice.html:803` says the pane slides "with the same easing as
the list to invoice transition settled in round 1b, so the app has one motion rather than two"; and
PRD 51d says it a third time. None of the three is a rendering. So the easing of the arrival has
exactly one written value anywhere in this repository, the pane's, and that is the one the app
carries. It is said here rather than left for the next reader, because three sentences citing each
other are not a measurement.

**The fade is 120ms linear.** `docs/design/invoice.html:643` draws it, on the tip that names what a
refused Send is waiting on. That is the whole vocabulary: something arriving in place fades, and
something that displaces its neighbour slides. A screen that needs a third duration is a decision
rather than a detail, and belongs in a round.

**REDUCE MOTION TURNS BOTH OFF, AND IT IS NOT A RULE EACH SCREEN IS ASKED TO FOLLOW.** Each of the
two rules in the design file carries its own `prefers-reduced-motion: reduce` counterpart, at
`docs/design/invoice.html:855` and `:647`, and both remove the transition outright rather than
shortening it. In the app, `Ovation/Roster/OvationMotion.swift` holds the two durations, the curve
and the reading of the environment's `accessibilityReduceMotion`, and `scripts/check-motion-owner.sh`
refuses an animation written anywhere else under `Ovation/`. A rule living only in a document is
followed by whoever read it (L27, L621), and this is the one nobody notices being skipped, because
the person who asked their Mac to reduce motion is not the person building the screen.

## Every measurement in it was checked, not eyeballed

Contrast was audited across all candidate palettes and then re-measured in a live browser,
not just computed on paper. The rail palettes cleared 4.5 to 1 on 72 pairs, worst 4.83
(`measured 2026-09-06`).
Two faults were caught that way and would not have been caught by looking: a sidebar that
rendered fully transparent because a stale rule pointed at a variable the new palettes did
not define, and a disclosure triangle that arrived as broken characters because it was a
typed glyph rather than a drawn one. **The triangle is now drawn in CSS and the whole file
is pure ASCII**, so no pipe between here and a browser can mangle it.

**The section below is the one place in this record that carries STATUS rather than decisions, and
it is checked rather than trusted.** `scripts/check-design-record-open.sh` reads every `ovation#`
the section names and asks the tracker whether that issue is still open; one that is closed is a
refusal naming the line it is on. It exists because the section went on calling the invoice screen
and the review and send screen "not designed yet" after both were settled, closed and recorded
further down this same file, and the same drift put a false claim into an issue body: see
ovation#172, which is why this paragraph sits ABOVE the heading rather than inside it. The check
runs in CI rather than on every push, because it asks GitHub and a gate that refuses on every
machine without a network is one people learn to skip.

## A decision of 2026-10-08, and where it is drawn

**Both ends of the review sheet's foot sit 24px in** (`ovation#635`, PRD 48c). The control inset
check found `Cancel`'s letters 24px from the foot's left edge and `Send`'s edge 20px from its right,
and which way it resolved was a look, so it was Dan's. Three options, only the foot moving between
them, rendered at 1330 and 868 wide: "Both at 20", where Cancel's letters move out; "Both at 24",
where the foot's right padding grows so Send's edge comes in; and "As today", the control. **Dan
chose both at 24.** Cancel does not move, which also leaves `Start over` alone, since the outcome
draws it with the same class. It is drawn in `review-send.html`'s `.rs-foot`, with the question
beside the rule, and `check-design-control-inset.sh` now holds the two ends equal, its exemption
line gone (`asserted by check-design-control-inset.sh`).

**The app has the same foot** (ovation#695). `ReviewFoot` holds `Cancel` and `Send`, and both ends
read the one `ReviewFoot.inset`.

## Two decisions of 2026-09-29, and where each is drawn

**Both were made by Dan from a rendered round moving one variable**, and each is now in
`invoice-list.html`, with the round's question and his answer beside the code it produced, and in
the PRD as a numbered requirement. The rounds' own working files were not committed: the chooser is
not the design.

**A search narrows the bands in place** (`ovation#449`, PRD 39a). Two options, the search field, its
query and every row it finds held identical in both: "Narrow the bands in place" against "Replace
with one flat list". A band holding a match stays, with its count narrowed and opened so the
matches show, and a band with no match is not drawn. Each match keeps the band it came from, so a
search needs no separate state filter to reach every state, which is how the filters half of PRD 39
was settled: by not building one. The flat list was rejected because it dropped the bands' own
facts, the money held and the paid total, for as long as the search was on. The card is not
narrowed. The file's `SEARCH` control steps through no search, the round's search and a search that
finds nothing; the sentence that last one says was drafted with the app, not chosen in a round.
**The file's search is narrower than the app's, and says so**: the closed groups are counted here
rather than listed, so the paid rows a search opens are named for Cedar Hill alone, and any other
query matching a paid invoice draws none. The app holds every row and searches all of them.
**The look of the search field was not part of the question and is not settled.** The file draws a
stand in; the app draws the platform's own `NSSearchField`, because SwiftUI's `.searchable` puts its
field in the window's toolbar and this window deliberately has none (ovation#123, ovation#593).

**A check not cleared 7 days after it was recorded moves to the top of the list** (`ovation#546`,
PRD 46h). Dan asked on 2026-09-25 for something to stop him forgetting to mark a check cleared, and
chose 7 days over 10 and 14, because by then it was likely never deposited or it bounced. Three
options, one mark each, no red in any: "Moved to the top of the list", "A line under To confirm" in
the sidebar card, and "A line in the sidebar's foot". He took the first: the late check leaves its
place among the checks and leads the invoices that need him, under the waiting group, with no mark
of its own, so position is the whole callout. A fourth, an age word before `Mark cleared` the way
`34d` sits before `Remind`, was drawn and left out because it does not fit: the action column is
84px, `Mark cleared` alone takes 80, and `9d` beside it ran into the amount, measured 2026-09-29.
The round's second check, recorded 3 days before, is not in the file, because one more invoice to
confirm would move the figure in all five files that draw this rail.

## Seven decisions of 2026-09-26, and where each is drawn

**Each was made by Dan by looking at a rendered round, or by a picker, and each is now in the file
it governs**, with the question he was asked and his answer quoted beside the code it produced
(L249), and in the PRD as a numbered requirement (`ovation#580`). The rounds' own working files were
not committed: the chooser is not the design.

**The foot of the rail** (`ovation#99`, `ovation#566`, PRD 44c to 44g). Four rounds, all drawn in the
invoice window with the real sentences. The first problem is a one line short name with `Read`
beside it ("Shortened beside Read"); a notice that arrives while an invoice is open goes there
rather than over the content ("In the sidebar's foot"); `Read` opens a popover anchored to it with
the whole sentence and `I have read this` ("Popover from Read"); and the foot counts nothing, naming
each open thing on its own line, newest first, two at most and then `and N more`, and draws no such
line when nothing is open ("Name each open thing"); and `and N more` is a control like `Read`
that opens a popover listing every open thing with its sentence and `I have read this` ("Opens a
list pop-up"). A third open item, the drafted bookings notice under the app's own short name `Bookings
drafted`, is in the fixture so that line is drawn and can be pressed. Both popovers start just past
the sidebar's edge, about 16 points right of where the round drew Read's; that placement is
Claude's layout call, not Dan's. A notice unread at LAUNCH is no different: asked "When Ovation opens
with an unread notice waiting, what happens?", he answered "Foot, like the rest", so it goes in the
foot with `Read` and Ovation opens straight onto the shell, retiring the rule from `ovation#564`
that gave the window to an unread launch notice (PRD 44g). And on 2026-09-27, asked whether a day
with nothing open should still say when Ovation last looked for bookings and receipts, "Keep that
line": the zero rule takes away the problem and notice lines only, and the last looked line stays
every day (PRD 44f, 32). It is one rule, `rules/rail-foot.js`, carried
verbatim by `invoice-list.html`, `invoice.html` and `clients.html`, because the rail is chrome, and
`scripts/check-design-rules-inline.sh` holds each copy to it; its cases run in
`scripts/test-design-rules.sh`. Its look is in `shell/window.css`. Retired with it: `1 other problem`
and `1 more to read`.

**One tax status chip** (`ovation#480`, PRD 5a2). "Invoice chip": `invoice.html`'s `.taxpick` is the
chip wherever the question is asked, so `clients.html` now carries it verbatim for the roster pass
and the client page, as a real button, and its old `.chip` is deleted. `scripts/check-one-tax-chip.sh`
refuses a copy that differs from the owner's, the old `.chip` returning, and, in the app, any screen
drawing the answers itself instead of `TaxAnswerChips`.

**Correcting a tax status** (`ovation#482`, PRD 51j1). "Follow the terms precedent": on the client's
page the Sales tax value is the control, as the payment terms value is (round D), and it opens the
chip pair. A change to a status already recorded first says how many invoices already sent to that
client were charged under it, counted from the invoices the page lists. The wording of that sentence
was drafted in the file, not chosen in a round, and `clients.html` lists it as open.

**The duration spelling in two more files** (`ovation#565`, PRD 51k1). "Just apply it":
`review-send.html` writes `2.5` and `billed as 2.5 hours`, and `clients.html` writes referral credit
as `1.0 hr`. Both now carry `rules/hours-figure.js` and are named on its carried by line. The unit
is written once, as `hoursWithUnit` in that rule, which the PDF's `hours` now draws on too, and the
invoice screen's own money formatter is `screenMoney`, no longer sharing the PDF rule's name.

## What is still open

Three questions wait on Dan, each asked on its issue:

- **How a long past address and its count fit on a client's page** (`ovation#1143`).
- **Whether a sent invoice's row in the list says how long ago it was sent** (`ovation#1203`).
- **Whether the check of a settled design's requirements passes over the PRD's leading heading and
  source** (`ovation#965`).

Every open issue carrying the `design-decision` label is named here, and
`scripts/check-design-record-open.sh` refuses the record when one is not. The label goes on an
issue that is a design decision waiting on Dan, and comes off when he has made it. When nothing
carries it, this section says so in the sentence above rather than standing empty.

## What was open here and is now settled

**Everything below was in the section above and is not any more.** It is kept rather than deleted,
because what a decision REPLACED is part of the decision, and moved rather than left, because the
heading above is read as a list of what is outstanding.

**Whether screens with interlocking state should use a reducer** (`ovation#745`, settled 2027-01-01
on the evaluation recorded there): only what the main window remembers about the open invoice moves
into one, with no library, and the other screens stay as they are. `ovation#1314` builds it.

**The seven design questions open on 2026-09-29 are all settled, each by Dan on that day and each
recorded as the latest comment on its issue.** Most of the issues stay open because the building is not
done; only the design is. The receipts queue closed once its design file was committed, because a
design file is all it asked for.

- **The receipts queue** (`ovation#100`): at the 860 point window the vendor column gives way and
  every row stays one line; a field Ovation was unsure of shows the quiet word "unsure". Committed
  as `receipts.html`, with `ovation#626`'s one screen, which closed both.
- **How a combined invoice's header names several shoots** (`ovation#147`): each shoot on its own
  line under the client, with its own date; the times sit on each shoot's photography line.
- **How a chosen type looks while it stays changeable** (`ovation#489`): the chooser is drawn
  shaded with no border, a soft patch of the selection shade with the triangle.
- **Cancelling an invoice** (`ovation#47`): the band reads "Canceled" and the date, and cancelling
  a sent invoice with a payment on it is refused in favour of Edit and resend.
- **Editing and resending** (`ovation#46`): the invoice unlocks in place and keeps its number, the
  resend email says it replaces the earlier one, and a payment names its version only when totals
  could confuse.
- **Expense categories** (`ovation#82`): a suspected duplicate is settled on the rows themselves,
  and a likely asset is said by a line naming the threshold under the Amount.
- **The page each design file is written on** (`ovation#165`): Dan could not see the difference,
  so it is a tidy-up rather than a design choice: one shared page stylesheet.

**The Clients detail pane no longer scrolls sideways at a narrow window** (`ovation#110`, closed
2026-09-26). Dan decided on 2026-09-23 that the window's minimum is measured and must reach half
his screen, 860 points, and on 2026-09-26 that below a 1020 point window a client's invoice row puts
its shoot on a line of its own (PRD 47c), which `clients.html` records beside the rule.

**Where the venue and the real shoot times live is settled and shipped** (`ovation#95`, closed
2026-09-22). The invoice screen carries both, and draws them the same on a dark Mac.

**How the review and send sheet arrives and leaves is settled with the sheet** (`ovation#318`,
closed 2026-09-16). It was listed here as the one surface carrying motion no file draws; the sheet
was built with its Debug preview, and the shared address band it had been carrying moved to
`ovation#362`.

**How money held on a client appears is settled** (`ovation#98`, `ovation#109`, `ovation#96`, five
rounds on 2026-09-10, recorded under "The Clients screen" and "The invoice screen" below). It was
listed here as waiting for the Clients screen to be settled as a whole, and settling it took the
question off this screen entirely: the money is SHOWN under Clients and APPLIED on the invoice, so
the surface that displays it and the surface that acts on it are different screens. That was Dan's
call in round B, put to him with the frequency behind it (6 of 171 invoices across 2015 to 2024
were paid before they were issued), because a rare action has to earn its place rather than be
assumed onto a screen.

**`ovation#18`, the app icon, is settled and shipped (2026-09-07).** It was listed here as
waiting on the palette, and the palette is what it waited for: the artwork is a cream paper
`O` with a receipt curling out of it, on espresso, over a faint bar chart, drawn to sit
inside the colour this file settled rather than the other way round. That inversion was the
point. Downbeat and Overture each derived their palette FROM their icon; Ovation chose the
design language first.

**A Debug build carries its own variant** (ovation#103, 2026-09-09). Everything Ovation does to keep
a development run apart from the resident copy, a separate bundle identity, its own data directory,
its own permission grants, its own URL scheme, is invisible in the Dock, which is the one surface a
person actually looks at before clicking, and both builds used to carry the same icon.

It is a second DERIVATION rather than second artwork, so there is nothing to redraw when the icon
changes: `scripts/build-app-icon.sh` produces both catalogs from the one source. The Debug treatment
is the whole artwork desaturated AND a band across the lower corner, because at 16 points a corner
mark alone is four pixels and a desaturation alone could be read as somebody's screen; the pair is
unmistakeable at every size. The band's violet appears nowhere else in Ovation, deliberately: a
marker for a special mode built out of the ordinary palette reads as chrome and is looked past by
exactly the person it is warning.

The source artwork is `icon/ovation-app-icon.png` and both shipped catalogs are derived from it
by `scripts/build-app-icon.sh`, never by hand. **No drop shadow is composited into the
artwork**, deliberately: macOS draws its own, and a fabricated one inside a build script is
a design decision nobody would ever find to argue with. If the icon should carry one of its
own, that decision belongs here.

**ovation#97 is answered. Its answers opened three things, one of which is now settled.**
It was listed here as blocking on whether a three night run is one invoice or three. It was
not blocking: the PRD had answered it, in three places. What the interview of 2026-09-06
found instead is that the recorded answer was WRONG, and correcting it changes this design
rather than unblocking it.

1. ~~A row assumes one shoot~~ **Settled 2026-09-07 and built into the file.** The row names
   the LAST shoot, counts the others ("+1 shoot"), and shows a span where the days differ.
   Fixing it exposed two faults nothing else would have caught, both found by measuring in a
   browser rather than by looking: the span did not fit the date column, so the row silently
   WRAPPED to two lines and broke the one line rule, and sizing that column to its content
   instead broke the alignment of every column after it, because each row is its own grid.
   See PRD 47a and 47b.
2. ~~Dismissing a draft needs a word on the row~~ **Settled 2026-09-07: it is not on this
   screen at all.** Four placements were rendered, from both actions at equal weight down to
   a right click menu on the row, and Dan rejected all four on one principle: space on the
   main list is earned by frequency, and deciding not to bill is rare. It lives inside the
   invoice instead, so this list is unchanged. See PRD 5.1c, which also records what that
   costs.
3. ~~Money held against a client has no surface~~ **Settled 2026-09-07 as far as it can be
   here: it lives under Clients, not on this list.** It belongs to a client rather than to
   any invoice. How it appears is deliberately left until the Clients screen is designed as
   a whole, rather than deciding one element of a screen that does not exist and settling
   the screen by accident. Tracked as ovation#98. See PRD 5.14a.

## The invoice PDF

`invoice-pdf.html` is the agreed design for the document a client receives, settled with Dan
on 2026-09-07 over five rounds, tracked as `ovation#93`. **Open it in a browser.** The buttons
above the page switch which invoice is shown, which is behaviour rather than a chooser: the
rules only become visible under the six inputs that exercise them.

**It answers to the LETTERHEAD, not to the app.** This is the only Ovation surface a client
ever sees, so it obeys Dan Wright Photography's stationery rather than the espresso interface
language every other file here shares. It also has to survive being printed in black and white,
opened in a mail preview pane, and read by an accounts department.

**The brand kit and the letterhead disagree, and the letterhead won.** The kit (v1.0, 2025)
specifies Deep Teal Blue `#2E5866` and Warm Cream `#F5E6D3`. Measured from a render of
`Letterhead.psd`, the actual stationery uses neither: header band `#9FD4C6`, footer bar
`#7FA99E`, banner `#221F20`, ground `#F7F5F2`. Dan chose the letterhead, so the kit is the
thing that is out of date; correcting that document is outside this repository. The kit's
typography stands, because the letterhead does not contradict it.

| | |
| --- | --- |
| Shape | Statement. What is owed and by when, answered at the top right at 25px before anything else. |
| The total | Said twice on purpose, once at 25px at the top and once at 10.5px closing the arithmetic. |
| A line | Description, Hours, Rate, Amount. The client sees the rate and can reconstruct every figure. |
| Identity | The real mark alone, 218px wide. No contact details beside it and no signature. |
| Contact | At the foot, beside the payment terms. The email address only: no phone number is printed (Dan, 2026-09-14, PRD 50d). |
| The foot's three sentences | Payment instructions, the note and the contact come from Settings rather than from the source (ovation#319, PRD 9), so what a client reads is what Dan typed. A block with nothing in it is left off the page rather than drawn as a heading over a gap; an empty payment line or contact stops every send, each naming Settings rather than the invoice in front of him; the note is optional. The wording was read cold on the rendered page on 2026-09-17 (PRD 41a). The note became `delivered within two weeks after the shoot`, because `five business days` promised a delivery from no stated starting point and was already untrue on any invoice sent a fortnight after the performance. `Payment instructions available upon request.` was read in place and kept as it stands (Dan, 2026-09-17), and is now his to change without a code change. |
| Tax | Drawn on every invoice. Reads `$0.00` and names the reason where the client is exempt. |
| Referral credit | Its own block above the subtotal (PRD 8), chosen for the PDF over a line among the charges by looking at both on the real page (Dan, 2026-09-14, ovation#131). The lines are totalled as `Services`, the credit comes off beneath that, then the subtotal; the label was chosen by looking at four side by side (Dan, 2026-09-14, ovation#167). With no credit, only the subtotal is drawn. |
| Colour | One bar at the foot in `#7FA99E`. Nothing else on the document carries colour. |
| Type | Merriweather for the title and the amount, Lato for everything else, both embedded. |

**The decisions with code consequences are in the PRD as requirements 50 to 50f**, so the PRD
stays the single alignment document.

### Three things worth knowing before changing it

**The ordinary invoice is ONE line.** 16 of 19 real bookings are a single one hour shoot
(`scripts/measure-booking-export.py`), so
its content stops around 550px down a 1056px page. Every shape was judged on that rather than
on a full one. A change judged on the busy fixture is judged on a case that does not occur.

**Two repetitions are deliberate and are not to be tidied away.** The total appears at both
ends, and on an ordinary invoice `$250.00` appears three times, as the rate, the amount and
the subtotal. Both were measured and put in front of Dan in those words before he chose them.
An invoice is not a screen: restating a figure across a calculation is how a reader checks it.

**A measured zero is drawn; an absence is not.** The exempt client's tax line reads `$0.00`
rather than disappearing, because an accounts department has to be able to tell a deliberate
exemption from an oversight. This is the second recorded exception to the zero rule the
Clients screen settled, after the comped invoice totalling `$0.00`. A first draft removed the
line by analogy with the sidebar counts, which was that rule applied outside the domain it was
written for.

### Two faults the measuring caught that looking would not have

A colour option built its class as `c-barRules` while the stylesheet asked for `c-barrules`,
and CSS class matching is case sensitive, so that option rendered identically to its neighbour
and would have read as a design finding rather than as a bug. And on the full stationery
option the small label on the mint band measured 3.40 to 1, under the 4.5 to 1 body text
needs. Neither was the option chosen, but both were live when Dan looked.

### What it does not yet answer

The wording `Sales tax (exempt)` is Claude's rather than Dan's, and along with the note to
customer and the payment line it still owes the cold read PRD 41a requires of every outbound
sentence. Nothing has been checked on a real printer. And `ovation#112` bears on the line
directly: Downbeat derives a booking's end time from its start, so on 16 of 19 real bookings
(`scripts/measure-booking-export.py`)
the duration that prices the invoice is a default rather than a measurement.

## The Clients screen

`clients.html` is the Clients screen in progress, ovation#98. It reuses the invoice list's
shell, type and palette byte for byte, so a round moves one variable and nothing else.
**Open it in a browser.** `#R1` to `#R4` in the address bar select a position directly.

### Round 1, settled 2026-09-07: names on the left, one client on the right

Three shapes were built at the real count of 31 clients (`scripts/measure-booking-export.py`), carrying the distribution measured
against the live export on 2026-08-28: six with a tax status, one with no contract email, two
sharing one address.

**Dan chose the two pane shape from the descriptions before the renderings were put in front
of him**, which is recorded because it is the opposite of how every other round here was
decided, and because it means the shape has been chosen rather than seen. It was opened for
him immediately afterwards and stands unless looking at it changes it.

What the shape buys: money held and referral credit get room to be LABELLED, rather than
being two columns whose units the reader has to know, and the client's invoices are on the
same screen. What it spends, stated plainly rather than discovered later: **the left column
carries names and nothing else, so the screen cannot answer who owes what without clicking
each client**, and at 31 clients **15 are visible at once**, measured, so half the roster is
below the fold at any moment.

The other two shapes and what killed them: a flat A to Z list of all 31 put money held in a
column that is empty on 28 rows. A "what needs you first" list, which is the invoice list's
own idea, collapses at these numbers: 27 of 31 rise to the top, because a missing tax status
is the norm rather than the exception until the roster clean up in ovation#40 has been run.
That is the shape working exactly as designed and still being wrong for the data.

Drawn: `clients.html` shows `.split .names .nrow.sel`.

Drawn: `clients.html` shows `.split .detail h5` reading `Drayton Wind Ensemble`.

### Round 2, settled 2026-09-07: BOTH, on the name and in the sidebar

Four positions on one axis, from the pane alone up to a line in the sidebar card that reaches
every screen. Three of the 31 clients hold money, $1,837.50 between them.

Dan took two of the four together: the amount rides beside the client in the list, so the
screen can say WHICH clients without a click, and a line in the sidebar card carries it to
every screen including Invoices. He added a rule with it: **it must not say Money held 0.**

**One argument put to him against the sidebar line was wrong and is recorded as wrong.** It
was argued that held money is a fact about a client rather than a thing that needs you, and so
did not belong in a card whose every number means this many things need you. Dan's question,
whether applying a deposit to an invoice clears it from this screen, is what exposed it: it
does, so held money counts DOWN as it is dealt with, exactly like the other four, and it fits
the card's rule rather than breaking it.

**That reversed three days later, and the argument recorded as wrong turned out to be right for
a reason nobody had on 2026-09-07** (ovation#187, settled with Dan 2026-09-10 over two rounds,
PRD 46b). What made held money count down was Dan applying it. Round C of ovation#109 then
settled that **Ovation applies it ITSELF** whenever the client has exactly one open invoice
(PRD 14h), so for almost every balance nothing is waiting on him at all: the number stopped
marking work and went back to marking money sitting, which is precisely what the rejected
argument said it was. Two other things had come apart from the card at the same time. It was
the only line counting CLIENTS where the other four count invoices, with nothing on screen
saying so, so `3` meant either. And PRD 46a still described four lines and mapped four, so the
fifth had no mapping and the card could not be reproduced from the requirement.

So the money came out of the card and sits beneath it as a FIGURE, in the colour the status
lines at the foot of the rail use. Dan's rule from round 2 survives untouched and is now the
general one: a quantity of nothing is not drawn, so on a day when nothing is held there is no
line. Four options were rendered in the first round, from taking it off the chrome entirely to
recounting it as the clients whose money could not be placed automatically; the second round
moved only how loud the line is, against the card's own label and figure colours and against
the figure alone at the card's brightness.

**The line is summed from the same list the money boxes are drawn from**, never written beside
them. A second copy of a figure this screen computes is a second definition and it drifts in
whichever direction flatters the reading (L107).

**It aligns with the card by construction rather than by two numbers agreeing.** The card is
3px of margin, 1px of border and 11px of padding; the line is 3px of margin and 12px of
padding. Both come to 15px on each side, so the label starts where the card's labels start and
the figure ends where the card's figures end. Measured in a rendering at 249 and 420, and
`scripts/check-design-sidebar-card.sh` measures it on every design file at every run.

Two costs were measured in the browser rather than guessed, and both are named on the page
itself rather than left for the implementer to find: putting the amount on the name cuts
"Ashgrove Chamber Players" short in a 240px column, and the strip above the list costs 43px,
which in a real window comes out of the list and drops it from 15 visible clients to 14.

Drawn: `clients.html` shows `.nrow.hasheld .nheld` reading `$1,250.00`.

Drawn: `clients.html` shows `nav.side .railheld` reading `Money held`.

### Round 3, settled 2026-09-07: a count of nothing is not drawn, and one line says so

Nothing in the PRD or in this record has ever decided what a sidebar count does at zero, so
Dan's rule lands on a card that already holds four other lines. Three positions: only the
money line obeys it, every line obeys it and the card disappears, or every line obeys it and
one line says nothing is waiting.

The cost is movement, measured between a busy day and a quiet one as how far Invoices,
Expenses and Clients shift: **26px, 180px and 106px**. None of the three holds perfectly still,
because the money line comes and goes in all of them, and a first draft of the page claimed Z1
did hold still until it was measured.

**Settled on Z3:** one rule for every line in the card, and when it takes all five the card says
`Nothing waiting` rather than disappearing, because a card that draws nothing on the healthy day
is indistinguishable from one that failed to draw.

**The card line is a COUNT of clients, not the total held** (Dan, 2026-09-07, overruling the
amount it first carried). The argument put for the amount was that three clients holding $87.50
between them and one holding $5,000.00 are the same count. The argument that won is the card's
own rule: its four neighbours are counts of things needing you, and a sum among them is a second
kind of number in one small object. The amounts are not lost, they are beside the clients in the
list, which is where the count sends you.

Drawn: `clients.html` pressing `A day with work waiting` then `A day with the address fixed` shows `nav.side .card .quiet` reading `Nothing waiting`.

### Round 4, settled 2026-09-07: a quantity of nothing is not drawn, anywhere

Four treatments were rendered for keeping money held apart from referral credit, because PRD
5.14c says they must never read as one balance: drawn alike, credit nobody paid could settle an
invoice. Dan took the third, credit drawn only where there is any, **and extended it to money
held in the same breath**: "I basically don't need to ever see a $0 there."

**That is the same rule for the third time**, after the sidebar card in round 3 and credit in
this one, so it is promoted out of the Clients screen and written down once:

> **A quantity of nothing is not drawn.**

**It is a rule about ABSENCE and not about zero**, and that distinction is load bearing rather
than pedantic. Two places in the product would break under the blunt version, and both were
checked before the rule was written:

1. **A comped shoot invoiced at nothing totals $0.00 and that total is always drawn.** PRD 5.1b
   makes a zero invoice legitimate and says no guard may refuse one. It is a measured value that
   happens to be zero, not an absence.
2. **An absence meaning something is MISSING is still drawn.** A client with no tax status reads
   `Not recorded`, out loud, on 25 of the 31, because that is work waiting rather than nothing to
   do (PRD 5, 5a).

So the rule is: an absence meaning *nothing is waiting here* is not drawn. An absence meaning
*something should be here and is not* is drawn.

**The second half was Claude's inference and Dan confirmed it on 2026-09-07**, which is recorded
because it decides what 25 of the 31 clients look like. He said only that a quantity of nothing
is not drawn; the exception for a missing value was read out of PRD 5 and 5a and put to him
separately. Without it the roster gaps go invisible until ovation#40 gives them a surface.

**The screen was judged at ONE window width and that was not enough.** Narrowing it shows the
shoot names truncating at 1004px and the detail pane scrolling sideways at 874px, which is the
fault the invoice list record celebrates having removed. Filed as ovation#110.

Measured at the real count: 3 of the 31 hold money, 5 carry credit, 1 has both, and **24 of 31
show no money row at all**.

**The switcher is stripped from the committed file**, which the earlier rounds' versions were
not: what is left is the design, plus two things that are behaviour rather than choice. Clicking
a name changes the client, which is what the real screen does and is the only way to see the
rule at work. The day switch shows the quiet state, which is where the zero rule is visible.

Drawn: `clients.html` shows `.detail .taxval.absent` reading `Not recorded`.

### Round 5, settled 2026-09-07: the roster gets its own screen, and it is not there when it is empty

Four places were rendered for the roster clean up. Dan took the first, its own screen holding
everything that stops an invoice going out, **and added two rules with it**: only show that
screen when there are clients needing fixing, and put broken addresses above tax statuses because
a broken address matters more.

**The premise had to be corrected first, and it shrank the job to almost nothing.** The round was
built on ovation#40's framing, that an empty contract email is a gap. Dan: "not having a contract
email is the default. Most clients don't have this because the person that hired me is the person
I email the contract/invoices to." So a client has TWO addresses, the second is an override, and
its absence is ordinary. Then, reading the result: "I should be allowed to do two addresses in one
field. There's nothing stopping me from invoicing 2 emails at the same company at the same time
for the same event."

Re-measured against the real export under those corrections, counts only:

| | |
| --- | --- |
| Clients | 31 |
| With no address at all | 0 |
| With one address | 29 |
| With two addresses on purpose | 1 |
| Genuinely broken, being text rather than an address | **1** |
| Overrides that are an exact copy of the main address | 30 |
| Genuine overrides | 1 (invented for this fixture; the real count is 0) |
| Sharing one address | 2 |
| With no tax status | 25 |

So the pass is **one address and 25 tax statuses**, not the mixed pile of four or five problems
the issue described. Three of the four problem kinds turned out not to be problems.

**The table above is this round's measurement and is kept as it was taken. The address figure is
now 0**, because Dan corrected that value in Downbeat on 2026-09-11, **and so is the tax status
figure**, because Downbeat answered all 25 on 2026-09-12; see the later entries.

**Ordered by cost, not by count.** One broken address sits above 25 missing statuses. Frequency
earns real estate on a list read daily; consequence earns it on a list cleared once.

**The zero rule now reaches a whole place in the app.** Once the roster is clear, `Settle the
roster` is gone from the sidebar rather than sitting there saying zero. Use the day switch to see
it. That is the same rule as every count in the card and as money held, stated for the fourth
time and now applying to navigation.

**A place you are standing in does not vanish underneath you** (Dan, 2026-09-07). The roster
screen leaves the sidebar once it is empty, but if you are ON it when you answer the last
question it stays, says `Nothing left to settle`, and goes only when you do. Answering the last
one is the moment you most deserve to be told you finished, and the worst possible moment for the
screen to disappear. This is a general rule rather than a Clients one, and it is the second time
the zero rule has needed an exception written beside it: the first was that an absence meaning
something is MISSING is still drawn.

**The committed file is the design, not the chooser.** What is left is behaviour: the sidebar
navigates between the two screens and clicking a name changes the client, both of which the real
window does.

Drawn: `clients.html` pressing `Settle the roster` shows `.scroll.pass .passhead`.

Drawn: `clients.html` shows `nav.side .item` reading `Settle the roster`.

### Round A, settled 2026-09-10: both boxes stay, and the FIGURES tell them apart

PRD 5.14c is the requirement with a real consequence behind it: held money and referral credit
drawn alike would let credit nobody paid settle an invoice. Four options were rendered, from the
two identical boxes the file drew that morning, through demoting the credit to a standing fact
beside Sales tax, through moving it down to the head of the invoice list where it is spent. Dan
kept BOTH boxes and separated them by kind: money held is dollars in the mono tabular face,
referral credit is hours in the body face.

**The rule is recorded narrowly, and that correction was made in front of him.** The readout that
sold him the option said mono tabular figures are "the money face in this design". Measured across
the other four design files, that is false: the sidebar counts, the invoice's date panel and its
event history are all mono and none of them is money. Asked whether to sweep the product to make
the broad rule true, or to record the narrow one, he chose narrow. **So the rule is: inside the
client's money boxes, a dollar figure is mono and a balance that is not dollars is not.** It says
nothing about dates or counts anywhere else.

One thing rode along rather than being tested: the credit's note said it "comes off an invoice as a
line", which PRD 8 corrected on 2026-09-07 to its own BLOCK above the subtotal. Leaving the stale
sentence in would have made the round about a wording nobody was proposing.

Drawn: `clients.html` pressing `Harborlight Ballet` shows `.money .mbox .mval.notmoney` reading `3.0 hrs`.

### Round B, settled 2026-09-10: applying held money is NOT on this screen

`ovation#109` asked where the control lives, and it was put to Dan as whether it belongs here at
all, with the frequency in front of him: across 2015 to 2024, 6 of 171 invoices were paid before
they were issued, median 11 days early. That is a floor rather than a total, since the FreshBooks
export carries no payment amounts and no balances at all, so an overpayment leaves no trace in it.
Roughly one every other year either way.

He chose the invoice. **So this screen SHOWS the money and never moves it**, and the line in the
design record that read as a defect ("nothing on the screen is an ACTION") was the design until
2026-12-23, when Record a payment and Draft again were put here (PRD 14q, 14r). The
sidebar count still counts down, because applying happens on the invoice. What the invoice does
with it is recorded under "The invoice screen" below.

Drawn: `clients.html` pressing `Ashgrove Chamber Players` shows `.money .mbox .mval` reading `$500.00`.

### Round D, settled 2026-09-10: the payment terms value is the control

PRD 51h settled on 2026-09-08 that a client's STANDING terms are set here and never on an invoice,
and nothing had drawn the control: the row stated `14 days` as a plain fact. Three were rendered.
Four chips always shown was rejected because it spends the row on every one of 31 clients for
something changed on almost none; a read only value with a Change word beside it was rejected as
one more press for the same list. **The value itself opens the four terms**, which are the same
four the invoice's due date control opens.

The two files hold two copies of that list, because a design file may reach outside itself never,
so `scripts/check-design-terms-agree.sh` compares them and the push gate refuses a disagreement.
That guard exists because the claim that the two lists cannot drift was made to Dan while he was
choosing the control, and on the day it was said nothing compared them.

Drawn: `clients.html` pressing `14 days` shows `.termlist .termitem` reading `On receipt`.

### Round E, settled 2026-09-10: the box names the arrival, and lists them when there is more than one

`ovation#96` asked whether a deposit is told apart from an overpayment at all, and answering no
would still have been a decision. Dan took the third option: the box names where the money came
from (`Deposit received 3 Sep`, `Overpaid on invoice 1126`), and where a balance is made of more
than one arrival it lists them with their amounts.

**A single arrival is never broken down**, in any state. One row restating the figure standing
directly above it is the same number twice, which is the fault this screen has rejected before.

Drawn: `clients.html` pressing `Harborlight Ballet` shows `.money .arrivals .arrival` reading `Overpaid on invoice 1126`.

Drawn: `clients.html` pressing `Ashgrove Chamber Players` shows `.money.single .mnote` reading `Deposit received`.

### Deposits and deleted bookings, settled 2026-12-23 (ovation#96, ovation#692)

Dan chose the quietest place on the screen each addition belongs to, over a version where a payment
starts from the money and the sheet shows where it will go.

- **On a client's page, Record a payment sits beside the client's name**, the same place on every
  client (PRD 14q).
- **A deleted draft's booking is a row among that client's invoices, by the day it was booked for**,
  reading `draft`, the shoot, the date, `deleted` and Draft again (PRD 14r). It has no chevron because it does not
  open, and its columns stay in line with the rows that do. Once drafted again it reads
  `Drafted again` with nothing to press.
  The sentence a tax correction opens with counts sent invoices only, so this row is never in it.
- **On an unsent draft, Record a payment sits in the foot, beside Review** (PRD 14p). Review keeps
  the weight.
- **The invoice list does not change.** A part paid row keeps `560.00 owed of 960.00`.

Both ways in open the payment sheet a sent invoice already has (PRD 51m). The settled design is
`settled/deposits.html`; `invoice.html` does not draw the draft's foot yet.

Drawn: `clients.html` shows `.dname .act` reading `Record a payment`.

Drawn: `clients.html` pressing `Gallowmere Brass Band` shows `.drow.deleted .act` reading `Draft again`.

Drawn: `clients.html` pressing `Calder Street Theatre` then `Not exempt` then `Exempt` shows `.taxask` reading `4 invoices already sent to this client`.

### Round F, settled 2026-09-10: the row keeps its figure, except beside the box (ovation#98)

**`Money held` was stated three times on this screen** and the duplication existed only in the
composition, which is the one place nobody reads (L605): the rail's all client total, a figure on
every name row that has one, and the selected client's own box. Whenever a client holding money is
the one selected, two of those three are the same client's money, side by side.

**The rail was not a candidate, and that is PRD 46c from an hour earlier.** It settled that the
rail's line is the same on every screen, so offering to move it here would have been offering
something already decided. What was left was the row, and three options were rendered: all three
as they are, no figure on any row, and no figure on the row whose box is open. Dan took the third.

**What the rejected option would have cost is why the middle one is not obviously right.** Taking
the figure off every row makes the list say nothing about balances at all, so finding who is
holding money means clicking through 31 names. Three of the 31 hold money, measured, so the figure
is drawn on three rows and moves as the selection moves.

**THE ROW NOW DEPENDS ON THE SELECTION, WHICH THE REPAINT DID NOT.** The screen's repaint toggled
the selection class and replaced the detail pane and never touched the rows, so the obvious way to
write this rule, where the row is BUILT, draws correctly on load and never again: the figure stays
missing from whoever was selected when the page opened and stays drawn on whoever is pressed. That
version reads as correct in the source and passes every check that does not press anything.

So the rule arrived with `scripts/check-clients-screen-draws.sh`, which renders the file, presses
the rows and asserts the figure moves, and with a suite that plants four defects: the rule written
only where the row is built, the rule inverted, the figure taken off every row, and the money box
removed. The last two are there because a check about where a figure is NOT is otherwise satisfied
by a file that draws it nowhere (L98), and because what the row gives up has to be stated somewhere,
which makes this a move rather than a deletion. It was the first thing that DROVE this screen, and
the rest of what ovation#186 asked for is recorded below, under "Something drives this screen now".

**It made five browser starts in the CI step that proves the design checks can measure**, where
there were four, which ovation#183 counted as a cost worth removing. Since ovation#183 each check
starts one browser however many files it renders, so that step starts six browsers, one per check,
where it used to start twenty six, one per render.

Drawn: `clients.html` pressing `Ashgrove Chamber Players` shows `.nrow.hasheld .nheld` reading `$1,250.00`.

### The roster pass holds what blocks, settled 2026-09-10 (ovation#40)

**Two of the 31 clients share one address, and it stays where PRD 38c put it, on the client.** The
pass exists to unblock sending, a shared address can never stop an invoice going out, so the pass is
two sections: the one address that cannot be sent to, and the 25 missing tax statuses. Rejected, and
both were rendered at the real count rather than described: a third section counted in the pass's
total, which makes the screen mean every roster question rather than every blocker, and the same
section sitting there uncounted.

**The cost is kept rather than dropped: the one screen built to be cleared once does not hold every
question about the roster.** This file used to carry that sentence as a gap in its own closing list.
It is a decision now, and the list says so.

**The round could not be judged until the fixture changed, which is ovation#197 in miniature.** Both
of the file's shared clients also lack a tax status, so they sit in the pass either way and counting
them changes nothing: two of the three options drew the identical screen. The round gave one of them
a status. For the real pair the export does say, because it carries `isTaxExempt` (PRD 5a0,
ovation#215): in the 2026-09-05 snapshot neither client of the pair holds a value, so both sat in
the pass, as they do in the file.

Drawn: `clients.html` pressing `Settle the roster` shows `.scroll.pass .passhead` reading `Sales tax status`.

### The address half emptied itself, 2026-09-11 (ovation#40)

**Dan fixed the one unsendable address in Downbeat, at source, and the pass is now 25 tax statuses
and nothing else.** He was shown the value on his own screen and chose to correct it where client
records are kept rather than have Ovation edit one, which settles a question this file could not
answer: **nothing in Ovation edits an address, and nothing needs to.** The roster row drew the fault
in a read only field and the Clients detail pane draws it the same way, so until that morning the
pass showed a blocker it offered no way to clear, and could never have reached `Nothing left to
settle`.

**A section with nothing in it is not drawn.** The file drew both section headers unconditionally,
so with the fix in place the screen would have said `Addresses that cannot be sent to  0`, which is
the rule this very screen extended to a whole place in the app. It is the same zero rule as every
count in the card, as money held, and as the roster's own presence in the rail, and this is the
fifth time it has been stated.

**Zero is a fact about today's data, never about the rule.** The address section, the check behind
it and its fixture all stay, because a client typed into Ovation by hand can still carry a value
that is not an address, and the export could carry one again tomorrow. Re-derive the figure from
the current export with `scripts/measure-booking-export.py`, never from this paragraph (L175).

### The tax half emptied too, 2026-09-14 (ovation#298)

**The live export answers a tax status for 31 of 31 clients, so on the real roster the pass has
nothing to ask.** Downbeat answered every client it held no status for as exempt on 2026-09-12 and
starts every client added there as exempt (downbeat#488). Measured 2026-09-13: 30 exempt and 1 not
exempt, and Ovation's store already holds the same. Dan confirmed the values are intended.

**The pass stays, and so does this file's day with work** (Dan, 2026-09-14, choosing this over
retiring the pass). Its 25 missing statuses are the 2026-09-05 snapshot, kept because a pass with
work is the case the screen has to draw, not because it is today's roster. On the real roster the
screen is the settled day: not in the rail, and back the moment a client has no status.

### The rail ships with the first screen, settled 2026-09-11 (ovation#40, PRD 44a)

The roster pass is the first product screen Ovation draws in SwiftUI, and the window it lands in
did not exist. Three were rendered at the real count, 31 clients and 25 needing a status, with the
screen itself byte identical in all three and only the shell moving.

**Dan took the rail as PRD 44 describes it, with `Invoices`, `Expenses` and `Clients` present and
marked `not built yet`.** Three of the four entries lead nowhere for months, which is the stated
cost. What it buys is that the two rules round 5 settled have somewhere to be true: the roster is
in the rail only while something blocks, and it stays while you are standing on it.

**Rejected: the window holding the pass alone, with no rail.** Drawing it surfaced a consequence
nobody had written down, which is that the rail carries the launch notices and the backup status as
well, so a screen taking the whole window takes their surface with it. **Rejected: the rail with
the Clients screen finished beside it**, which ships both halves of this file at once but draws
money held and referral credit before either has data behind it.

**Two things the round had to fix in itself, both recorded because both are the kind that read as
finished.** The traffic lights are drawn inside the rail, so the option with no rail had none at
all and read as an unfinished window for a reason that has nothing to do with the question; they
move to the title bar there, which is what macOS does when the sidebar is not carrying colour. And
the sidebar card was drawn with the invoice list's fixture counts, which would have shown `To send
4` in an app holding no invoices; it says `Nothing waiting`, which is what is true on day one.

**The placeholder treatment was deliberately not settled by the round.** It was drawn plain so the
round stayed about whether the rail is there at all. Dan chose to keep it as drawn rather than run
a second round, on the stated grounds that it is four words in one place.

Drawn: `clients.html` pressing `Settle the roster` shows `nav.side .item` reading `Invoices`.

### What the screen still is not

The roster pass does not cover the shared contract email: two clients share one, and that is asked
about on the client rather than in the pass, so the one screen that exists to be cleared once does
not hold every question about the roster. A first attempt drew a shared email one shade quieter,
which measured as no difference at all on screen and was removed rather than left as a distinction
the page claims and does not draw.

### Something drives this screen now (ovation#186, ovation#209)

**`scripts/check-clients-screen-draws.sh` presses this file the way a person does and claims what the
rounds above settled**, where until 2026-09-13 only round F's rule was driven and every other claim
here about what this file DRAWS had been measured by hand on the day and by nothing since. It now
also claims the two balances are told apart by their computed faces (PRD 14f), a single arrival is
never broken down while a balance of two is (PRD 14l), the payment terms value opens the four terms
and a choice changes the value, closes the list and keeps the client (PRD 51j), the roster pass
reports the clients it started with, the roster leaves the rail once empty and stays while you stand
on it, and a quantity of nothing is not drawn anywhere on the screen or the rail. Its suite plants
the defect each claim exists for and asserts that exactly that claim fires. They are claims in the
existing check rather than a new one, because a second check is another browser start in the CI
step ovation#183 counted, and a check still starts its own browser.

**The day switch has a third day, `A day with the address fixed`** (ovation#209). A section with
nothing in it is not drawn (PRD 5a), and until this the file could not draw that case at all: its
one broken address was on every day that had a roster. The switch now cycles through the day with
work, the day the address was fixed at source, and the settled day, and the check presses it to
the middle day and refuses a section heading over no rows. It is only believed when that day
really draws fewer sections than the day with work, since a pass drawing the same sections on both
would satisfy every word of the claim.

## The invoice screen

`invoice.html` is the agreed design for the screen where an invoice is built, settled with Dan on
2026-09-07 over nine rounds, tracked as `ovation#111`. **Open it in any browser.** It needs nothing
external, and that is enforced rather than asserted: `scripts/check-design-self-contained.sh` refuses
a file that reaches out (ovation#114). Zero network requests, all four typefaces embedded.

The switch above the window is BEHAVIOUR rather than a chooser, the same as the quiet day switch on
the Clients screen: an invoice passes through all of these states and none of them can be seen from a
still.

**The file has one today** (ovation#629). It used to have three: the menu bar clock said 7 Sep, the
payment sheet started at 26 Sep, and the history had the invoice Sent on 12 Sep, after the clock.
Each was right alone and together they drew a timeline that cannot happen. Now `TODAY` is declared
once, 2 Oct 2026, the latest event the paid history already carried, and every fixture date is
counted back from it: the history, the shoot the invoice is dated from, the clock, the payment
sheet's starting date and a check marked cleared. `check-invoice-screen-draws.sh` refuses any
history event dated after it in all three states, one with no date it can compare, and a clock that
shows another day.

**Every decision below with a code consequence is also a numbered PRD requirement, 51 to 51e**, the
same way the invoice list's are 43 to 49 and the client's PDF is 50 to 50f. That is the deliverable
rule for a settled design and not a habit: this record is where a decision is explained, and the PRD
is what the implementation is built from, so a decision living only here is one the build never
sees. Set the two times, answer the tax status, press History in the header, and take a discount or
a referral credit from the Edit menu.

It shipped on 2026-09-08 as two files, `invoice-being-priced.html` and `invoice-after-sending.html`,
which was a decision made at midnight rather than a design decision: rounds 1 to 8 built the draft
being priced and round 9 built what it becomes after sending, and they always shared a shell, a
fixture and every rule. Merging them was measured rather than attempted blind, and it was safe: 216
of the roughly 240 selectors were already byte identical and only five differed, four of those being
a block declared twice over rather than a decision. What the merge deleted was the CSS of options the
rounds REJECTED, which nothing drew any more.

### What the nine rounds settled

| | |
| --- | --- |
| Shape | The invoice takes the whole content area. The list gives way and the title bar carries the way back. |
| Arriving | A push: the list stands aside to the left by 18% while the invoice comes in from the right, 280ms. |
| The hours | Derived from the shoot's real start and end times, which sit beside the shoot. Never typed directly. |
| Rounding | To the nearest quarter hour, with the one hour minimum, and spelled out: `1h 32m, billed as 1.5 hours, rounded to the nearest quarter`. An invoice with several shoots says each one's without the reason. |
| Unpriced | `Needs hours` where the amount goes. Never `$0.00`, which is a legitimate comped invoice. |
| Refusals | One at a time, in order: the date of the work, the hours of a Photography line that has none yet, the times, the tax status, and last a booked shoot's missing date. A greyed Review shows a tip naming what it waits on only where the line above the foot does not already say it (Dan, 2026-12-24, ovation#1185). |
| Tax | No figure and no total until the status is answered. Exempt draws the line at `0.00` and names the reason. |
| Discount | Reached from the Edit menu, never on the screen until there is one. Below the subtotal, dollars or percent. |
| Referral credit | Its own block above the subtotal, out of the line items. Contradicts PRD 5.8, deliberately (ovation#126). |
| After sending | The action for the state with the next most likely beside it, and the audit history in a pane that pushes the invoice across. |

### Three things worth knowing before changing it

**The time control is not the browser's.** It is segmented, hour, minute and meridiem, because the
macOS control is and because a single typed field has to resolve "7:30", which is ambiguous. In the
real app this is Ovation's own `TimeDigitsField` (ovation#1079), drawn with the same field the due
date uses, and `scripts/check-forbidden-constructs.sh` refuses a platform date control anywhere.

**Every rule behind this screen is executable, and the screen RUNS the rules rather than resembling
them.** `rules/` holds them as functions with their cases, run by `scripts/test-design-rules.sh` as
part of the ordinary suite, across the duration, the time field and its typing, the tax
line, the money, and what the invoice is waiting on. They exist so whoever ports this to Swift has something to port AGAINST rather
than a description to interpret.

A design file must be one self contained document (ovation#114), so it cannot load `rules/` at render
time and carries its own copy instead. That is two copies of one rule with nothing comparing them,
and it had already gone wrong: `a12b32a` fixed a real NaN defect in `typeDigit` in
`rules/time-field.js`, added a case for it, and left the identical copy in the design file untouched.
The suite stayed green, because the suite reads `rules/`. The screen the design record IS still held
the defect and nothing could have said so. **`scripts/check-design-rules-inline.sh` now refuses a
design file whose copy of a rule has drifted**, comparing each rule as a contiguous run of lines
rather than as lines that merely all occur somewhere. The rules block in `invoice.html` was copied
from `rules/` by a script rather than typed, and nothing stops the next person editing one side
alone: what stops it SHIPPING is the guard, in the push gate. Change the rule in `rules/`, and copy
it back.

**It compares what the rule SAYS as well as what it does** (ovation#144, 2026-09-09). Until then it
compared the code with comments stripped, deliberately, because a design file rewraps a rule's prose
when it is pasted into its script. The consequence was that the guard enforced the code being
identical and let the REASONING diverge, and these comments are not decoration: a rule file's comment
is where the decision, its measurement and the person who made it are recorded. `rules/duration.js`
carries who chose the 12 hour cap and what it was chosen against; `rules/waiting.js` carries the
workflow in Dan's own words. It was not hypothetical: the cap's provenance was added to `rules/`
on 2026-09-08 and copied into `invoice.html` BY HAND, with the guard green before and after.

A comment is now one token with its whitespace collapsed across line breaks, so the same sentence
wrapped differently is still fine and a CHANGED sentence is not. **`REASONING DRIFTED` is its own
outcome**, because comparing the comments alone reports "no design file carries any of it" for a
rule whose first line is a comment somebody reworded, which is the wrong diagnosis for a rule that is
inlined and running.

**A rule more than one design file runs names them** (ovation#413, 2026-09-26). Held to its best
copy anywhere, the PDF carrying a rule exactly would answer for the screen's copy too. So a rule
whose comment reads `CARRIED BY:` and a list of design files is held in each of them on its own, and
a named file that is not in the record is a refusal. `rules/hours-figure.js` is the first: the
number a duration is written as, which `invoice.html` draws in its Hours cell and `invoice-pdf.html`
draws before the unit (PRD 51k), so the two cannot write one duration as two numbers. Its figures
are in `rules/pdf-text.cases.json` beside the PDF's text, which the app's `PDFText.hoursFigure` is
held to as well.

The page prints its own verdict line above the window, and it reports the same 150 across the same 6
suites that `scripts/test-design-rules.sh` reports (`asserted by check-design-rules-inline.sh`,
which is what makes the two copies one). Two numbers that must agree, from two places,
which is the cheapest possible check that the copy is the copy.

**The 12 hour cap above which a duration prices nothing is Dan's**, settled 2026-09-08 against 8, 7
and no cap at all, with the measurement in front of him: his longest ever billed is 6.25 hours and
his median is 1.625. He took the loosest of the four that still refuses something, accepting that a
mistyped meridiem on an evening job comes to 10 hours and is priced rather than caught. It had been
Claude's until then.

**The history pane is 300px wide, and that is Dan's**, settled 2026-09-08 against 220, 272 and 330
with each option's consequence measured and drawn beside it. 300 is the first width at which every
entry settles to two lines, including the one carrying a client's real email address, which is the
longest thing the pane ever holds. Past it the invoice keeps giving up width and the entries stop
improving, so 330 was drawn and is dominated. It was 272 until that day, which was Claude's, and at
272 the sent entry still wrapped to three lines. The invoice works at 556px as well as at 856px, and
that is measured rather than assumed.

**At half screen the pane covers the right of the invoice instead of pushing it, and that is Dan's**,
settled 2026-09-28 (ovation#597) from a round drawing four behaviours in the real 860 window, each
also at 1064: the push, which leaves the invoice 352 wide with every description cut to its first
letter; covering the right of the invoice below its head; taking the invoice's place; and a push at
a narrower 240. He chose covering, with a shadow, the invoice keeping its full width underneath and
the head staying whole. The width left to the invoice beside the pane decides it: 556 or more
pushes, less covers.

**The entries say what the SYSTEM did, and that is Dan's too**, settled 2026-09-08 by keeping it
against three alternatives drawn beside it at the same 300px and judged at one entry and at four: the
same events said as what HAPPENED rather than as what the record did (Booked, Invoiced, Paid, Cleared
the bank), the same events said as tersely as possible, and the two tier shape dropped for one
sentence a line. Keeping a thing after seeing what it is not is a decision. Keeping it because nobody
drew the alternatives is an accident, and until that day this was the second.

**The control opens from the invoice header, and that is Dan's**, settled 2026-09-08 by keeping it
against the foot beside the actions, a vertical pull on the invoice's own edge that slid aside as the
pane opened, and the View menu with nothing on the invoice at all. All four started closed and
carried the same label, so the position was what was judged. The View menu option was put to him as a
real one rather than assumed wrong, because the frequency argument that kept dismissing a draft off
the invoice list applies here too.

**Nothing about this pane is Claude's any more.** Its existence, where it opens from, that it pushes,
its width, its wording and its control's placement are all Dan's, each settled against alternatives
he saw.

**That round could not be run on the first attempt**, which is worth recording because it is how the
worst defect of the day was found. Dan opened the four options and answered "I can't see the history
pane at all in the rendo": his browser window was narrower than the record needs, and rather than
scrolling, the page was deleting the right hand side of the app window and saying nothing. See below.

### Four things found by looking, every one of them invisible to the suite

**The history pane's own file said twice that it OVERLAYS the invoice**, once in the page's visible
copy and once in a code comment, when Dan had chosen the push ("it should push the invoice over, not
cover it") and the CSS implemented the push. Corrected. Measured after the width was settled: the
invoice goes from 856px to 556px and the browser reports the slide running 3ms to 278ms, the 280 it
is written to take.

**THE SCREEN WAS CUTTING ITS OWN RIGHT HAND SIDE OFF, SILENTLY.** Found by Dan, who could not see the
history pane in a round about the history pane. Measured at a 1100px browser window: the stage
squeezed the 1120px screen to 1002, the 1064px window inside it overflowed by 62px, `.screen`'s own
`overflow: hidden` cut those 62px off, and the page reported no horizontal scroll at all. The pane
sits exactly in that band. Even at 1440 the screen had been 1082 rather than its declared 1120, so it
had never once been drawn at its own size.

The cause was this merge: `invoice.html` inherited `display: flex` on its stage from the two round
files it was built from, where centring mattered because they were choosers rather than screens, and
a flex item shrinks. `invoice-list.html` and `clients.html` have a plain block stage and never had
this. The fix is their treatment, not a new one, and the near miss is the part worth keeping: the
obvious remedy is `overflow-x: auto` on the stage, and `invoice-list.html` carries a comment saying
that exact thing was tried and rejected, because setting overflow on one axis makes the other compute
to auto too and the stage starts clipping its own bottom while the page looks finished (L566). It was
very nearly shipped here before that comment was found (L542).

**The rounding sentence was never drawn as round 4 settled it.** The round's own record gives two
sentences, `1h 32m, billed as 1.50 hours, rounded to the nearest quarter` and, at the floor,
`billed as 1.00 hours, the one hour minimum`. Both files stopped at "billed as 1.50", so the reason
the figure had moved was on the page nowhere, and `durationBetween` had returned `atMinimum` since
the day it was written with nothing ever reading it. Both sentences are drawn now. Drawing the second
one immediately exposed a third fault: an elapsed time under an hour read as `0h 40m`, which neither
file could ever have shown, because both fixtures were an hour and a half.

**The payment in the audit history named a constant, `$408.28`,** which was true only while the total
could not change. It is the invoice's own total now, because a history contradicting the invoice it
belongs to is worse than one that says less.

### Money held on the client, settled 2026-09-10 over four rounds

`ovation#109` reached this screen from the Clients rounds: round B settled that applying held money
lives on the invoice and not under Clients. Four rounds settled what the invoice does with it, and
the whole of it is one rule: **Ovation applies it itself where there is one answer, and asks where
there is more than one.**

**Round C. There is no offer, on an invoice that is the only one open.** Four were rendered, an
offer under the Total, an offer in the foot beside the action, an offer inside the history pane,
and no offer at all with the money already applied. Dan took the last: a deposit exists in order to
be used. The pane option was drawn with the pane open, because the pane is closed by default and an
offer inside it does not exist until somebody opens it, which is what that option costs.

**Round C1. The way back out is called `Remove`.** Dan rejected "Put it back" on sight. `Remove` is
already this screen's word for taking a discount off, so it is one vocabulary rather than a second.
`Undo` was deliberately not offered: the Edit menu has one, and two things named Undo on one screen
would mean different things.

**Round C2. `Remove` sits beside the words it acts on**, on the held money line itself. On its own
line under Outstanding it named nothing: "it's not clear what I'm removing there". Three placements
were rendered and all three were measured against the fault this exact row already has a history of,
because the discount's controls do NOT fit the totals row's 208px label column and two attempts to
widen it put the discount's figure off the one shared right edge, once 24px left and once 24px
right. `Remove` fits: the row stays 318px (`measured 2026-09-10`) and all five figures keep the edge
at 1246px (`asserted by check-design-draws.sh`).

**Round C3. With more than one invoice open, nothing is applied to either.** Two allocations of one
payment may never both fit (PRD 5.14b), so something has to choose, and a chooser nobody can see is
worse than a question. Both invoices offer `Use it here` and say why. Rejected: naming which invoice
took it, and saying nothing at all.

**THE RESULT NEVER TOUCHES THE SUBTOTAL.** A payment is not a price reduction. The referral credit
sits INSIDE the subtotal because it changes what is being charged; this sits below the
Total, so nothing it does reaches the tax base. That is invisible in the source, since the block
would look equally correct appended a few lines higher, and the wrong one produces a wrong invoice
rather than a wrong screen. `check-invoice-screen-draws.sh` presses `Remove` and compares the
subtotal, the tax and the Total before and after, and the suite plants exactly that defect.

**Round 189, settled 2026-09-10: Outstanding carries the weight and Total drops to an ordinary
line.** An invoice carrying held money drew two heavy figures two lines apart, `Total` and, two
lines below it, `Outstanding`, both in the same treatment, and nothing said which one the eye was
meant to land on. The question had never been asked: round C moved where the OFFER lives and held
the result constant in all four options on purpose, so the treatment of the result itself was the
one thing not being judged. They answer different questions and are read at different moments,
which is what decides it: Total is what the invoice is for and is the figure the client sees on
the PDF, and Outstanding is what is still owed and is what the chase and the sidebar's To chase
count are timed from. So the heavy figure is always what is still OWED. Rejected: both heavy,
which is what it drew, and Total carrying with Outstanding beneath it.

**The half that matters most is the invoice with no held money**, which is almost every invoice:
it has no Outstanding line at all, Total is what is owed, and it is unchanged. The quietening is
scoped to a totals block that actually drew an Outstanding line, rather than written on the Total
row, because a rule quietening Total everywhere would have been judged on the rare invoice and
would have shipped on the common one. Both halves are asserted from a rendering, and the suite
plants both mistakes: a rule aimed at a class nothing carries, which leaves the markup and the
stylesheet reading exactly as they do now, and the scope dropped, which is the one that would
have shipped.

**THE ROUND NEEDED A FIXTURE THE FILE COULD NOT DRAW.** With `$500.00` held against a `408.28`
invoice the balance covers all of it, so the file could reach `Outstanding 0.00` and could not
reach a partial one at all, and a partial is the case where three figures are on screen at once.
A switch for the amount was added with the round and kept, `$150.00` or `$500.00`. A branch no
fixture can reach is the branch that ships untested, which is the same reason the two invoice
switch beside it exists.

**It shares that switch's ROW, and the first attempt did not.** A third statebar cost 40px above
the window (`measured 2026-09-10`), and it broke the CI check that presses the due date and measures
where the terms are
painted: on the Linux runner the page renders about 40px taller than it does here, so the list
opened below the fold and the claim refused, correctly, because it could not measure it. That is
this file's own recorded decision arriving again from the other side, since two prose blocks were
cut from above the window for exactly the same reason. Folded onto one row the page is back to
the height it was, measured at 1440, 1280, 1180 and 1024 and identical at all four
(`measured 2026-09-10`). Each group
marks its own buttons: one row holding two vocabularies cannot be marked by position, because a
loop over every button in it would index the amounts against the counts and light the wrong
pair.

**One thing here was decided by Claude rather than by Dan, and is flagged as such.** An invoice
smaller than the balance uses part of it, and PRD 5.14e is explicit that a partial leaves exactly
the rest held. Nothing said what happened to the rest, so the line now reads `$59.06 stays held on
the client`. It follows from round C's own logic, that Ovation applies it and SAYS so, but it was
not put to him.

Drawn: `invoice.html` pressing `sent` shows `.heldline .heldback` reading `Remove`.

Drawn: `invoice.html` pressing `sent` then `2 invoices open` shows `.heldoffer .heldbtn` reading `Use it here`.

Drawn: `invoice.html` pressing `sent` then `$150.00` shows `.invsum.hasout .outline` reading `Outstanding`.

### The rail's held money line, settled 2026-09-10 (ovation#191)

**It stays, unchanged, on a screen that already names one client's held money.** The rail's figure
is every client's, `1,837.50`. The invoice's own `Held money applied` and `$91.72 stays held on the
client` are Cedar Hill's alone, a few inches away. Two figures, both labelled about held money,
meaning different things, on one page. The line itself was judged on the invoice LIST (PRD 46b),
where no per client figure exists, so this composition had never been in front of anybody, and the
rule it appeared to break is a rule about the COMPOSITION rather than about either element (L605).

**Three whole alternatives were rendered beside it and Dan kept the screen as it is.**

1. **Drop the line wherever the page already says it.** Its cost was drawn rather than argued:
   whether the invoice carries a held figure of its own is a STATE, not a property of the screen,
   because a paid invoice draws neither the applied line nor the offer (PRD 14h) and neither does a
   client holding nothing. So the rail would gain and lose a line as one invoice moves through its
   life, which is chrome changing shape under the person.
2. **Word it for scope**, `Held, all clients` against the invoice's `Held money applied`.
3. **Take it off the chrome entirely**, leaving held money only where it is about one client. PRD
   46b had already turned that down on its own grounds; this round put it beside the case that
   motivates it.

**PRD 46c carries the decision**, which matters more than usual here: what was settled is that no
screen may suppress the line for what is on the page under it, and a rule of that shape is only
enforceable if it is written down. `scripts/check-design-sidebar-card.sh` already asserts it, by
requiring every rail to agree, and until now that agreement was a fact about nobody having
tried rather than a requirement.

**The round was run against a harness lifted out of this file, and the lift was proved rather than
assumed.** One builder drew all four options with the rail's line as the only thing that moved:
option 1 rendered identically to `invoice.html`, 118 elements compared, and the options that remove
the line move nothing outside the rail, with the spacer absorbing the freed 26px so the rail stays
560px tall in all four. **That proof is what turned up ovation#194**, which is not this round's to
fix: three of the five design files declare no doctype and two do, so they render under two
different layout modes, and the same markup measured 37.95px in one and 41.06px in the other.

**The Clients screen was deliberately NOT settled by this** (Dan's call, put to him before the round
was built). It says `Money held` three times rather than twice, the rail's total, a figure on every
name row, and the selected client's box, and a figure repeated down a list is a different question
from one standing beside a total. It gets its own round.

Drawn: `invoice.html` pressing `sent` shows `nav.side .railheld` reading `Money held`.

### What is deliberately still open

What the sidebar counts do about an invoice that cannot be sent (ovation#129).

**Both controls this screen was supposed to carry and did not draw are now settled**, over four
rounds on 2026-09-08: how a line is added, how a service type that does not exist yet is created,
how the due date is changed, and how the screen asks before a rare, consequential action. They
are recorded below. This section claimed for a few hours that
the sidebar counts were the whole remaining list, which was wrong, and it was wrong because the
claim was written from the rounds that had just been run rather than checked against ovation#111's
own list of what the PRD had already decided must live here.

### A new service type, settled 2026-09-08

**The list's last entry opens a panel**, kept against an entry that turns the row's description into
a name field and against a list searched rather than read, where a name matching nothing is offered
as the thing to create. It is the only option where making a type is a separate act from using it,
and so the only one that can ask a second question.

**It asks one: what the type usually charges.** That is a thing a `ServiceType` genuinely carries
(`defaultUnitAmount`) and none of the starting ones has, and the answer is READ: it prefills the
amount on the line the type is used for. A panel asking a question nothing reads would be a field
with a writer and no reader, so the check now creates a type with a usual amount and asserts the
line comes back carrying it.

**No option asked whether the new type is hourly**, and that is a domain fact rather than a
simplification. The name is Dan's; the role is not. Exactly one type is the hourly photography line
and code has to know which, so a second would make the invoice's own pricing ambiguous
(`Ovation/Domain/LineItem.swift` says so in its own docstring).

**This round had no measurement behind it and that was said up front.** FreshBooks kept the show's
name in the line description rather than a service type, so the 130 invoice history can say how
often a second line appears and nothing at all about how often a new type would be wanted.

**Two things follow from the panel rather than being chosen in it.** It sits below the header rather
than at the top of the window, because there it covered the client's name, the shoot and the start
time, which is the fault already recorded here once about a panel over this same header. And Create
looks inert until a name is typed, because a control that does nothing and gives no reason leaves
pressing it again as the only diagnosis (L109). Both are written here so they can be reversed.

Drawn: `invoice.html` pressing `Add a line` then `Choose a type` then `New type...` shows `.newpanel` reading `A new service type`.

### Adding a line item, settled 2026-09-08

**The word appends a row and the type is chosen inside it**, so the line is built where it is going
to live. Dan kept it against three whole alternatives, each of them drawn and clickable rather than
described: choosing the type from a list at the word before any row exists, an empty row sitting
permanently at the end of the table on every invoice, and nothing on the lines at all with the
action in the Edit menu.

**The Edit menu was a real candidate rather than a formality**, because round 5 settled that the
rare things live there and this screen already sends the discount and the referral credit to it. It
is not rare enough. **26 of 130 issued invoices carry more than one line, 20%**, against 5 of 130
carrying a discount, and half of those extra lines are a second event on one invoice while half are
a second service on one event. That is `scripts/measure-invoice-history.py` against the FreshBooks
history in `docs/CUSTODY.md`, run rather than remembered.

**The types are `Ovation/Domain/LineItem.swift`'s `ServiceType`**, the five that `ServiceTypeSeed`
puts into a new store (ovation#107, ovation#1266): Photography, Print sale, Licensing, Rush turnaround
and Preview images. A Photography line takes hours and a rate, and its amount is worked out and never
typed (PRD 51f). None of the others carries a default amount anywhere, so each has an amount to type
whichever way it was added, and the field draws no placeholder reading `0.00`: a zero total is a legitimate comped invoice (PRD 5.1b), so a
figure the screen has not been given is never drawn as one. An amount it cannot read leaves the row
where it is rather than committing a line worth nothing.

Drawn: `invoice.html` pressing `Add a line` shows `.lrow.newrow .typebtn` reading `Choose a type`.

### Leaving a line being added, and changing its type, settled 2026-09-29 (ovation#489)

**Before this, a line being added could only leave the screen by being written.** `invoice.html`
drew no way out and the round of 8 September drew none, so it was the design as agreed rather than a
fault in building it, and it was put to Dan as a design question. On 2026-09-23 he answered both
halves: Escape clears a half added line, a quiet Cancel word does the same for the mouse, and the
type can be changed until the amount is written. The rest was settled on 2026-09-29, three rendered
rounds and one set of written answers, each recorded here with what it was kept against.

**Cancel takes Add a line's place, in the same spot**, while a line is being added, and Add a line
comes back when the row is written or cancelled. Kept against Cancel beside Choose a type and Cancel
in the row's empty Rate cell. The word that opened the row is the word that closes it, and the row
itself is unchanged. It is the same quiet word, and it writes nothing whatever is typed. In the app
it is drawn whenever a row is, because a row with no way out is the defect this was filed for.

**Leaving the amount field commits a readable amount, as it always did, and leaves the row open
otherwise.** Leaving it for the row's own open list is not leaving the line: without that exception a
blur on the way to the list would write the line at the very moment Dan was changing its type. The
same holds for a press on the chooser or on Cancel, which in the design file take no focus from the
field (`keepsFocus`), as the app's plain buttons take none when clicked. Found while building it: a
redraw takes the focused field off the page and the browser blurs it as it goes, which committed the
line on any redraw, so the file now ignores a blur during a redraw.

**Changing the type replaces the amount only while it is still the old type's usual amount.** An
amount that came from the old type was never Dan's figure, and keeping it would price the new line at
the wrong type's rate; an amount he typed is his. Compared as amounts rather than text, so `150` is
still the usual `150.00`, and with no type yet the usual is an empty field, so an amount typed before
the type was chosen counts as his.

**Escape with the type list open closes the list, and a second Escape cancels the line**, the order a
person backs out of anything, the innermost thing first. The first field to fill, the hours on a
Photography line and the amount on any other, takes focus when the row appears and whenever the list
closes, which is where the next keystroke belongs and what lets Escape
reach the row at all, since the chooser is a plain button that a click does not focus. `invoice.html`
draws the amount only; a Photography line's hours and rate are drawn in `settled/hours-and-rate.html`.

**A chosen type stays the chooser.** Kept against plain text that reopens the list, which reads as a
line already written with nothing at rest saying it can be pressed. Dan then objected to the bordered
rounded button in two ways, its edge touching the column's and the border itself, and a further round
held the inset fixed and moved only the treatment: **shaded with no border**, a soft rounded patch of
`--selbg` with the triangle and the name in `--soft` (`.typebtn.chosen`), kept against an underlined
name and a square hairline outline. Before a type is chosen the bordered button asks a question; after
it, the shade says the answer can still be changed without asking again.

**The inset is 8px on every side, reached by the shading rather than by moving the controls.** Measured
in the file before it: the chooser and the amount field sat 0px from the shaded row's edge while the
row gave them 8px above and below, because `.lrow` has no side padding. So the adding row's tint now
reaches 8px past the columns on each side and nothing leaves the column edges the other lines use,
the amount's one right edge included. `asserted by check-invoice-screen-draws.sh`, which also drives
Cancel, both Escapes and a change of type with and without a typed amount, each refused by name on a
damaged copy in `scripts/test-invoice-screen-draws.sh`.

Drawn: `invoice.html` pressing `Add a line` shows `.invlines .laddbtn` reading `Cancel`.

Drawn: `invoice.html` pressing `Add a line` then `Choose a type` then `Rush turnaround` shows `.lrow.newrow .typebtn.chosen` reading `Rush turnaround`.

### The due date, settled 2026-09-08

**The date in the foot opens the terms an invoice is written on**, each showing the date it lands
on, with another date at the end for anything else. Kept against typing the date in the foot, and
against nothing on the foot at all with the action in the Edit menu. A term is only meaningful as
the date it produces, so every term names it: that is the whole of what this option was kept for
over typing a date, and the check asserts it.

**It moves THIS invoice only.** PRD 7 makes the due date overridable per client as well, and Dan
settled where that lives rather than leaving it to be discovered: the client's standing terms are
set on the Clients screen and never here, against offering the standing change in this list and
against offering it after the change. **That is a decision the Clients screen now owes**
(ovation#98), and it is written here because nothing on that screen exists yet to carry it.

**Nothing measured how often a due date is moved, and that was said before the round rather than
filled in with a plausible number.** The FreshBooks history has no due date column at all, so the
130 invoices cannot answer it. This one is a judgement.

**Another date opens the panel a new service type already uses**, rather than a second panel that
would have to be kept looking like the first.

**A date it cannot read is refused, and says why.** `31 Sep 2026` rolls forward to 1 Oct in
JavaScript's own date arithmetic, so an unguarded reader accepts a date nobody typed, and the due
date is what every chase and every overdue count is timed from. The field says what it could not
read and shows the shape it wants, because a control that does nothing on Enter leaves pressing it
again as the only diagnosis (L109, L148).

**Both dates in this file are now derived from one fact.** The invoice is dated its shoot and due a
term later, so the header's `29 Aug 2026` and the foot's two dates all come from one stamp rather
than being typed in three places that can disagree. It is UTC throughout, since a date built in
local time and read back in another is off by one for half of every day (L39).

Drawn: `invoice.html` pressing `12 Sep 2026` shows `.poplist .plast` reading `Another date`.

### Asking before a rare, consequential action, settled 2026-09-08

**The panel this screen already has asks**, so there is one treatment for every question it puts.
Kept against asking in the foot with nothing covered, against a macOS sheet dropping from the
window's title bar, and against not asking at all and offering an undo afterwards.

**It was rendered on dismissing a draft and what it settles is not only that.** Three rare actions
sat in the Edit menu with their placement settled and their behaviour undrawn: dismissing, combining
two drafts, and cancelling a sent invoice. They are different acts and cannot share a round, but
they share the thing nobody had decided, which is how this screen asks. Combining and cancelling are
now written to this.

**The sentence says what happens in the domain, and names this shoot.** Dismissing is not a delete
(PRD 1b): the invoice stays in the list, recorded as not billed on the day it was said, which is
what finally lets Ovation tell a comped shoot from an invoice that was forgotten. A confirmation
saying the invoice will be removed would be describing a different product, and a warning that reads
the same on every dismissal carries no information (L180).

**Afterwards the invoice is drawn as what it now is**: the lines and the totals go quiet, the foot
states the recorded decision and its date in place of the dated line and the Send, and the history
pane stays. That last part is why the pane is a shared function now rather than the tail of one
path: `buildInvoice` has two endings, and an invoice losing its history depending on which ending it
took is a defect nothing on screen would explain.

**There is no way back from a dismissal, and that is a decision rather than an omission.** A
`Bill it after all` was drawn in the Edit menu on the reasoning that a recorded decision nothing can
revisit is a dead end, and Dan took it out the same day for a reason worth keeping: it was a control
he had never been shown. Everything else on this screen was chosen from renderings, and one arrived
at by argument does not get to sit beside them. So the dead end stays real and visible rather than
papered over by a guess, and undoing a dismissal is ovation#150. The after state itself was not a
round either, and what the LIST does when you come back is ovation#125.

**The destructive word is not drawn like the ordinary one, and saying so took a measurement.**
Written as a bare class it lost to the panel's own more specific rule and came out in exactly the
accent that CONFIRMS things, in three of the four options. The check now compares it against both
the quiet word beside it and the accent an ordinary confirm uses: against the quiet word alone,
removing the destructive colour altogether still passed, because the button fell back to the accent,
which differs from quiet just as much. That is a check agreeing with the right answer for the wrong
reason, and it was caught by running the mutation rather than by reading it.

Drawn: `invoice.html` pressing `Edit` then `Delete this draft` shows `.askpanel`.

### One component came out of the four rounds

**There is one popup list, used twice.** The service types hang off the row's description cell and
the due date's terms hang off the foot, and they are the same object: a short list of choices with
an optional trailing entry that asks a question, drawn upward when it opens from the foot. They were
built as two and merged in the same change rather than left as a cleanup, because the second copy is
what stops the first being the single site (L370, L613). Its face is set rather than inherited: both
call sites sit inside something with its own face, the foot being monospace, so `font: inherit`
silently drew the terms in the wrong one.

### Five things the two rounds found in the settled screen, none of them a design question

1. **The photography row was showing the LINES TOTAL rather than its own amount.** The two are the
   same number while an invoice can only have one line, so the defect could not exist until this
   round added a second: a 375.00 line read as 450.00 with a 75.00 line beneath it, and the invoice
   contradicted its own arithmetic. Found by reading the rendered rows back, not by looking (L101).
2. **The Edit menu opened 46px to the left of Edit, under File.** It was positioned by `left: 96px`
   against the screen, a constant that was right when it was written and that the menu bar's wording
   moved out from under. Nothing could ever have reported it, because a menu drawn in the wrong
   place still draws. It now hangs off the Edit item itself, so there is no constant to keep in step.
3. **Choosing anything in that menu left it standing**, so adding a discount left the menu covering
   the invoice it had just changed, which is the one thing you would look at to see whether it had
   worked. It closes on a choice now.
4. **The palette was defined on the app window rather than on the screen**, so every rule outside
   that window resolved `var(--anything)` to nothing. The Edit chip in the menu bar and the
   highlighted row in its menu both declare `background: var(--accent)` and both computed to
   `rgba(0, 0, 0, 0)`: neither had ever painted (L585, L437). Everything inside the window inherits
   exactly as before. Swept: neither `clients.html` nor `invoice-list.html` has a rule outside
   `.win` that uses a token, this file being the only one with a menu.
5. **The type list round A settled was clipped away by its own cell.** `.ldesc` sets
   `overflow: hidden` so a long description ellipsises, and an absolutely positioned box inside a
   clipping one is clipped by it (L566). The list was in the DOM carrying all three types and the
   TOTALS BLOCK was what got painted at its coordinates, so the whole of what round A settled was
   invisible for a day. It passed the new check because that check read the DOM, and the list really
   was there.

**So the check measures paint as well as presence**, which is the distinction ovation#141 exists
for. `scripts/check-invoice-screen-draws.sh` renders this file and reads back what it drew;
`scripts/test-invoice-screen-draws.sh` damages a copy in six ways and asserts the check refuses each
one by name. The paint claims refuse rather than answer when the thing is outside the window, since
`elementFromPoint` returns null for anything below the viewport and would report a perfectly drawn
list as missing: that is not hypothetical, it is how the first measurement of the clipping bug was
taken, and it agreed with the right answer for the wrong reason.

**The discount's edit line is Dan's, settled 2026-09-08.** It had been chosen to solve a layout
problem rather than designed, and he kept it against three alternatives: the percentage edited where
it already sits so nothing is added below the row, the controls appearing only on hover or focus, and
nothing on the invoice at all with changing and removing in the Edit menu. Every option was checked
for the thing round 5 measured twice to protect, that every figure in the totals keeps one right
edge, and all four hold it.

**One duplication came out of that round rather than being chosen in it.** With the edit line always
on screen when a discount exists, the Edit menu's `Remove the discount` was the same action offered
twice, and the copy in the menu is the one further from the thing it acts on (L605). The menu now
ADDS a discount and never removes one. That follows from two decisions Dan made, round 5 putting the
rare things in the menu and this round keeping the line, rather than being a decision of its own, and
it is written here so it can be reversed if he disagrees. The referral credit keeps its menu entry,
because it has no controls of its own anywhere.

**The history pane came off it on 2026-09-08**, over three rounds in one sitting: its width settled
at 300px against three alternatives, its wording kept against three, and its control's placement kept
against three. Two of those three changed nothing in the file, and were committed anyway, because
keeping a thing after seeing what it is not is a decision while keeping it because nobody drew the
alternatives is an accident.

**The hours are never typed, settled 2026-09-08.** The question had been whether they stay separately
typable for a shoot whose times were never noted, and Dan's answer removed it rather than choosing
between the four renderings: "I plan to create drafts with no end time (although I can put the start
time in from the creation). When I go to send the invoice I will always know the end time." He always
has both times at the moment it matters, so there is no case for a second way in, and a second way in
would be a second source of truth for one number.

**What his answer did produce is `rules/waiting.js`,** because the state he described is the ordinary
state of every draft and the screen was drawing it as the empty one. A draft carrying a start time
and no end time said `Needs the times`, with one of them plainly on screen, and its greyed main action read
`Waiting on the shoot's start and end times` while waiting on one. No fixture had ever reached it,
because every fixture had both times or neither (L101). The screen now asks the rule what it is
waiting on and gets a reason with the two sentences that carry it, so what is drawn beside the times
and what the Send says cannot disagree about one invoice.

That rule also closed the cap's surface question, which this section named as open a few hours
earlier. Both times present and 23 hours apart is not the same fact as no times at all, so it has its
own reason: the screen says `Longer than a shoot` where the figure would be, and the Send says
`That is more than 12 hours, so it prices nothing. Check the times.` PRD 5.3b asks for such a value
to be refused BY NAME, and that is the name.

The referral credit and the discount ARE drawn now, above and below the subtotal as PRD 5.4a and 5.8
settle them, using treatments the screen already had. Nobody has approved how they look: Dan chose on
2026-09-08 to leave them drawn and settle their treatment in the discount round rather than take them
back out, so read them as the starting point for that round and not as agreed.
