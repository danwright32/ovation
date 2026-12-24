# Probe 6: can an email Ovation sent be found again in Gmail

ovation#41, plan Phase 0b probe 6, PRD 5.10a. The pass marks live in this file and are fixed
before any run, so a result cannot be read as a pass whatever it says. Each mark is decided by
the probe's own output, so it can be measured again later by running the same command, rather
than read from a dated sentence (L316).

## What it is for

Sometimes Ovation hands an email to Gmail and loses touch before it hears back. It then looks in
Gmail's Sent folder, when it opens and every hour, and settles the email if it is there. A wrong
match would mark an unsent invoice sent, so Ovation settles nothing that way until this probe has
passed on Dan's own mailbox.

Dan never sends an invoice from outside Ovation (his decision, 2026-12-16), so the probe measures
Ovation's own sends and nothing else, and the app reads Gmail about nothing else.

## What Dan does before a run

The first two steps are enough to open the search for a lost first invoice. Each step after them
opens one more search, and any of them can wait for a later run.

1. In Ovation, with sending set to your test address, send a second test invoice. Invoice 1123 is
   the first one.
2. In Gmail, start a new email with the subject `Invoice 1123`, and leave it unsent as a draft.
3. For reminders: send a reminder on a test invoice that has been sent and still has money owing.
4. For corrections: send a third test invoice, then change it and send the correction. It must be
   a different invoice from the first two, because those have to stay uncorrected.

Then tell the session which invoice numbers these were. The session runs the probe.

**Copies are not tested this way.** Ovation offers a copy only of an invoice paid in full, and a test
invoice with a payment on it can be neither deleted nor canceled, so its money would stay in the
books. A run without `--copied` reports copies as not measured and leaves that search closed. The
first real copy Dan sends a client is what opens it: the probe is run again with that invoice under
`--copied`.

The pass is read by the installed Ovation only once it is a build that has this change, so
Ovation is installed again from the merged code first. The Gmail sign in is probably already
enough; if it is not, the probe says so, and the next Send in Ovation asks for it.

## What it measures

For each invoice number it is given, the probe runs THE SAME search and THE SAME judgment as the
app's hourly check, from the same source files, so it measures the feature rather than a neighbor
of it:

1. Search Gmail with the app's query for that number. The query covers the Sent folder AND the
   Drafts folder on purpose, so a draft comes back and the judgment has to tell it apart (L181).
2. Fetch each candidate restricted by Gmail's own `fields` parameter to the message id,
   `labelIds`, `internalDate` and its To, Cc and Bcc headers. A reminder or a copy is matched on
   more, so for those Gmail is also asked for the thread id, the Subject and the Message-ID, which
   are compared and dropped. No snippet and no body reaches the probe.
3. Judge each candidate with backstage's shared `GmailSentStatus.wasSentByUser`: `SENT` present
   and `DRAFT` absent, refusing when `labelIds` is missing.

A correction has its own search, `Corrected invoice <number>`, read and judged the same way. A
reminder or a copy is looked for by its exact subject, its recipients, its ten minutes, its PDF's
name and, for a reminder, its thread (`UnconfirmedResends`). For each invoice given the probe finds
the reminder or copy that is in Sent and asks the app's own search to find that same message again.
What to look for comes from the invoice's own latest send or correction in Sent, a different
message: the subject by the app's own rule (`SentSubject`), and a reminder's thread. So a reminder
under another subject, or outside that thread, is a miss.

**What it does not measure.** The app also ignores a message that did not go to an address the
lost send went to (ovation#1017), or that went more than ten minutes after that send began. The
probe is given numbers and reads no store, so it knows neither for a first send or a correction:
a number it reports as sent is one the app settles only where that message fits the lost send.
Those two rules are covered by `OvationTests/SentFolderMatchTests.swift`. For a reminder or a copy,
who it went to and when it began are taken from the very message being looked for, so a difference
between what Ovation recorded and what Gmail returns in either would not show. The probe says so in
its own output; `OvationTests/UnconfirmedResendTests.swift` covers both. A lost send itself is
also not measured, because every send the probe reads went normally; that is covered by
`OvationTests/SentFolderCheckTests.swift` over a stand in for Gmail.

It prints the commit it was built from, or that the probe has uncommitted changes and so names
none. Then, per number, what the reading came to and per candidate its message id and booleans,
how many invoices each list held, each mark, the lines reported and not judged, a result line,
and which passes were recorded. It prints no subject, address, snippet or body. Scope
`gmail.readonly` only (docs/PRIVACY-FLOOR.md; `scripts/test-output-privacy.sh` covers it).

## Inputs

A count of matches says nothing about whether they are right, so the probe is told what is true.

| List | What goes in it | Needed |
| --- | --- | --- |
| SENT BY OVATION, `--ovation` | invoices Ovation sent, never corrected | yes |
| KNOWN NOT SENT, `--not-sent` | numbers no email ever went out under: 9001, 9002 and 9003 | yes |
| CORRECTED BY OVATION, `--corrected` | invoices Ovation sent a correction for | for corrections |
| REMINDED BY OVATION, `--reminded` | invoices Ovation sent a reminder for | for reminders |
| COPIED BY OVATION, `--copied` | invoices Ovation sent a copy of | for copies |

Test sends count: Ovation writes a test send exactly as it writes a real one, and only the
address differs. An invoice may be in the first list and in either of the last two. Given
corrected invoices, the correction's search is also run for every number in the first two lists
and must find nothing there, which is what shows a first send never answers for a correction.

## Pass marks

| Mark | What counts | Threshold |
| --- | --- | --- |
| Found | SENT BY OVATION numbers the app's own judgment came to sent for | every one of them |
| No false positives | KNOWN NOT SENT numbers with any candidate accepted as sent | zero |
| Drafts refused | candidates carrying DRAFT that were accepted as sent | zero |
| Drafts seen | candidates carrying DRAFT, over all numbers | at least one, or the run is UNMEASURED |
| Labels present | candidate responses with no `labelIds` field | zero (each one is reported by id) |
| Recipients present | candidates accepted as sent whose To, Cc and Bcc headers carried no address that could be read | zero (each one is reported by id) |
| Enough cases | numbers given in each needed list | at least 2 SENT BY OVATION and 3 KNOWN NOT SENT, or UNMEASURED |
| Correction found | CORRECTED BY OVATION numbers whose correction search the app's own judgment came to sent for | every one of them |
| Correction told apart | numbers of the first two lists whose correction search has any candidate accepted as sent | zero |
| Reminder found | REMINDED BY OVATION numbers with a reminder in Sent that the app's own judgment would confirm | every one of them |
| Copy found | COPIED BY OVATION numbers with a copy in Sent that the app's own judgment would confirm | every one of them |

**Found needs the verdict the app settles on**, never only a message accepted as sent: one Gmail
gave no date, or a number with more matches than the app reads, is a send it could never settle.
The marks that must find nothing are held to any message accepted as sent, which is stricter there.

A reminder or a copy is UNMEASURED, never a miss, where the messages naming its invoice are more
than the probe reads and none it read was found again, or where no earlier send of that invoice was
there to compare it with. Any other reason it was not found again is a miss, said in its own words
beside the message's id.

The first seven are judged on every run, the last four only where their list is given. The
candidates of a correction search are held to the marks about drafts, labels and recipients as
every other candidate is.

Reported and not judged: numbers with more than one candidate accepted as sent, and numbers whose
search returned more candidates than the app reads in one pass. Also how many sent candidates of
the invoice and correction searches Gmail dated to a fraction of a second. The ten minutes open
at the start of the whole second a send began in, in case Gmail drops the fraction; the first run
on Dan's mailbox says whether it does.

## The passes the app waits for

There is one pass for each kind of email: first sends, corrections, reminders and copies. On
every mark met, and on nothing less, the probe records a pass for each kind the run measured, in
the installed app's own defaults domain (`com.danwright.ovation`, keys
`mail.sent-match-probe.own-sends.first-send`, `.correction`, `.reminder` and `.copy`). It reads
each one back through `defaults`, as another process, before printing `Recorded the pass for`
that kind, because the process that wrote it reports its own copy whether or not the write
landed. The open app sees it at its next hourly check.

**A pass names the marks it was judged against** (Dan, 2026-12-18). The app asks each pass for the
marks it needs today, and one that lacks any of them counts as no pass, so a mark added later
closes the search until the probe is run again. A pass recorded under the older keys, which
measured sends from outside Ovation, is never read. The keys, the marks and which kind needs
which live in `Ovation/Mail/SentMatchProbePass.swift`, which the app reads and the probe compiles
through a symlink.

**Until a kind has its pass**, the app looks for no lost email of that kind. A first invoice stays
in the invoice list reading Did it go?, counted under To confirm, and is marked unsent on its own screen. A correction waits for Dan's
answer on the invoice. A reminder or a copy stays unconfirmed with its PDF kept, and an empty
search never drops one (Dan, 2026-12-21).

## What each outcome decides

- **Every mark met**: the app starts settling the kinds that were measured.
- **A miss under Found, Correction found, Reminder found or Copy found**: the search does not find
  Ovation's own wording, so a lost email of that kind would wait for Dan for ever. Nothing is
  recorded until that is understood.
- **A miss under No false positives or Correction told apart**: the search accepts an email that is
  not the one asked about. Nothing ships on it until the match also reads the subject and the PDF.
- **A draft accepted, or a missing `labelIds` field**: the shared predicate or the requested format
  is wrong, and nothing ships on it until that is fixed in backstage.
- **A miss under Recipients present**: Gmail did not return the To, Cc and Bcc headers, so Ovation
  would settle nothing. Nothing ships on that path until it does.
- **UNMEASURED**: not a pass. Add the cases or the draft and run again.

## How to run it again

The command, its exit codes and its header are the probe's own (`scripts/measure-sent-match.sh`).
Each list is invoice numbers separated by commas, or `""` for none, and the last three may be
left out:

    bash scripts/measure-sent-match.sh --ovation 1123,<second> --not-sent 9001,9002,9003 \
        --corrected <third> --reminded <number> --copied <number>

| Exit | Meaning |
| --- | --- |
| 0 | every mark met |
| 1 | a mark missed |
| 2 | UNMEASURED: every mark that could be judged was met, but a case count or the draft is short, or a reminder or copy could not be judged |
| 3 | could not run: Gmail could not be read, there is no sign in, or the probe did not build, so nothing was judged |
| 4 | used wrongly: an argument is missing or malformed, or a run over a stand in for Gmail names no domain for its passes, or the installed app's own |
| 5 | every mark met, but a pass could not be recorded where Ovation reads it |

**A missed mark wins over UNMEASURED**, because the miss is a finding whatever else is short. A
run that could not read Gmail exits 3 even partway, and reports nothing as met.

A recorded result names the commit the probe ran from and how many invoices each list held, never
the numbers' clients.
