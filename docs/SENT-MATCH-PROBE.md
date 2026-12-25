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
3. For reminders: send one reminder on a test invoice that has been sent and still has money owing.
   Send only one, because Ovation cannot tell two reminders of one invoice sent within ten minutes of
   each other apart, and the probe counts that as a miss.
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

The app settles all four kinds of email by one rule, in one file, and the probe compiles that same
file, so it measures the feature rather than a neighbor of it. The rule takes a message in the Sent
folder for a given send only when all of these hold:

- it was really sent: Gmail's labels hold `SENT` and not `DRAFT` (backstage's shared
  `GmailSentStatus.wasSentByUser`);
- its subject is the one that send went out under;
- it carries a PDF named as Ovation names that invoice's;
- it went to exactly the addresses that send went to, no more and no fewer;
- it is dated within ten minutes of that send beginning;
- for a reminder sent as a reply, it is in the thread it replied in;
- no other email Ovation recorded already holds it.

Where more than one send or email could fit, a send is settled only where its email is forced: no
other way of sharing the emails out among the sends would give it a different one. Where a second
send fits only one of the first send's two emails, for example, both are settled. Where nothing
forces which email is a send's, that send is not settled, with one exception: where two sends that
one email fits are first sends of one invoice that Dan marked unsent, the invoice did go out. The
app then records it Sent once if both kept the same charges and client, and records nothing if they
differ (PRD 10i).

For each invoice number it is given, the probe:

1. Searches the Sent folder AND the Drafts folder for `Invoice <number>`, and reads up to 50
   messages. This search is the probe's own and only collects what there is to judge, so a draft
   comes back and has to be told apart (L181).
2. Fetches each message restricted by Gmail's own `fields` parameter to its id, thread id,
   `labelIds`, `internalDate` and its To, Cc, Bcc, Subject and Message-ID headers, which is what the
   app asks for. No snippet and no body reaches the probe.
3. Takes each email Ovation sent, supposes its answer was lost, and hands that send to the app's own
   search and judgment, which have to come back with that same message.
4. Supposes a send that never happened, and hands that over too: a first send of a number that
   never went, at the time and to the address of each real email, and a send of each other kind at
   the time and to the address of each real email. The first must find nothing. The second may not
   take the email it was built from, and for an invoice in SENT BY OVATION, which was never corrected,
   looking for a correction must find nothing at all.

What a reminder or a copy is looked for by comes from the invoice's own latest send or correction in
Sent, a different message: the subject by the app's own rule (`SentSubject`), and a reminder's thread.
So a reminder under another subject, or outside that thread, is a miss.

**What it does not measure.** The probe is given numbers and reads no store. So who an email went to
and when it began are taken from the very message being looked for, and so are the shoots a first
send or a correction names. A difference between what Ovation recorded and what Gmail returns in any
of them would not show. The probe says so in its own output;
`OvationTests/OneSentMatchRuleTests.swift` covers them over a stand in for Gmail, for every kind. A
lost send itself is also not measured, because every send the probe reads went normally; that is
covered by `OvationTests/SentFolderCheckTests.swift`.

It prints the commit it was built from, or that the probe has uncommitted changes and so names
none. Then, per number, each message's id, booleans and kind, and which were found again, how many invoices each list held, each mark, the lines reported and not judged, a result line,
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
address differs. An invoice may be in the first list and in either of the last two. An invoice in
the first list must never have been corrected, because the probe looks for a correction of it and has
to find none.

## Pass marks

| Mark | What counts | Threshold |
| --- | --- | --- |
| Found | SENT BY OVATION numbers with a first send in Sent, every one of which the app's own rule finds again | every one of them |
| No false positives | KNOWN NOT SENT numbers for which the app's own rule finds an email, or cannot tell | zero |
| Drafts refused | messages carrying DRAFT that were taken as sent | zero |
| Drafts seen | messages carrying DRAFT, over all numbers | at least one, or the run is UNMEASURED |
| Labels present | messages with no `labelIds` field | zero (each one is reported by id) |
| Recipients present | messages taken as sent whose To, Cc and Bcc headers carried no address that could be read | zero (each one is reported by id) |
| Enough cases | numbers given in each needed list | at least 2 SENT BY OVATION and 3 KNOWN NOT SENT, or UNMEASURED |
| Reply details present | first sends and corrections with no thread id or no Message-ID | zero (each one is reported by id) |
| Kinds told apart | numbers where the app's own rule takes an email for one of another kind, or, looking for a correction of an invoice never corrected, answers anything but that there is none | zero |
| Correction found | CORRECTED BY OVATION numbers with a correction in Sent, every one of which the app's own rule finds again | every one of them |
| Reminder found | REMINDED BY OVATION numbers with a reminder in Sent, every one of which the app's own rule finds again | every one of them |
| Copy found | COPIED BY OVATION numbers with a copy in Sent, every one of which the app's own rule finds again | every one of them |

**Found needs the verdict the app settles on**: one Gmail gave no date, or one that another message
could equally be, is a send it could never settle.

Reply details present is what lets the next reminder reply in the invoice's own conversation after
Ovation finds a first invoice or a correction this way.

An invoice is UNMEASURED, never a miss, where more messages name it than the probe reads and not
every one of its kind was found again, or where a reminder or a copy had no earlier send of that
invoice to compare it with and every one that had was found again. Any other reason it was not found again is a miss, said in its own words
beside the message's id.

The first nine are judged on every run, the last three only where their list is given.

Reported and not judged: numbers named by more messages than the probe reads, and how many sent
messages Gmail dated to a fraction of a second. The ten minutes open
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
- **A miss under No false positives or Kinds told apart**: the rule accepts an email that is not the
  one asked about. Nothing is recorded, and the search stays closed, until that is understood.
- **A miss under Reply details present**: Gmail did not return a thread or a Message-ID, so the
  reminder after a found invoice would start a new conversation. Nothing is recorded until it does.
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
| 2 | UNMEASURED: every mark that could be judged was met, but a case count or the draft is short, or an email of any kind could not be judged |
| 3 | could not run: Gmail could not be read, there is no sign in, or the probe did not build, so nothing was judged |
| 4 | used wrongly: an argument is missing or malformed, or a run over a stand in for Gmail names no domain for its passes, or the installed app's own |
| 5 | every mark met, but a pass could not be recorded where Ovation reads it |

**A missed mark wins over UNMEASURED**, because the miss is a finding whatever else is short. A
run that could not read Gmail exits 3 even partway, and reports nothing as met.

A recorded result names the commit the probe ran from and how many invoices each list held, never
the numbers' clients.
