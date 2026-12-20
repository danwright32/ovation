# Probe 6: can a sent invoice be found in Gmail and told apart from a draft

ovation#41, plan Phase 0b probe 6, PRD 5.10a. The pass marks live in this file and are fixed
before any run, so a result cannot be read as a pass whatever it says. Each mark is
stated as something the probe's own output decides, so it can be measured again later by
running the same command, rather than read from a dated sentence (L316).

## What it measures

For each invoice number it is given, the probe runs THE SAME search and THE SAME judgment the
app's found in the mailbox route runs (ovation#45), from the same source file, so the probe
measures the feature rather than a neighbor of it:

1. Search Gmail with the app's query for that number. The query covers the Sent folder AND
   the Drafts folder on purpose, so abandoned drafts come back and the judgment has to tell
   them apart, which is the half the feature rests on (L181, L246).
2. Fetch each candidate in a format that returns `labelIds`, restricted by Gmail's own
   `fields` parameter to the message id, `labelIds`, `internalDate` and its To, Cc and Bcc
   headers, so no subject, snippet or body ever reaches the probe. The recipient headers
   are the app's to compare with a client's addresses (below); the probe reads only whether
   a sent message carried an address in them, and keeps and prints none.
3. Judge each candidate with backstage's shared `GmailSentStatus.wasSentByUser`: `SENT`
   present and `DRAFT` absent, refusing when `labelIds` is missing.

**What it does not measure: who a message was addressed to** (ovation#1017, PRD 1g). The
app's hourly check also ignores a sent message none of whose recipients is the address of
the invoice's client, so a test email left in Gmail Sent cannot settle a real invoice that
later takes its number. That judgment is `ClientAddresses.areAmong`, compiled into the
probe with the match and covered by `OvationTests/SentFolderMatchTests.swift`. The probe is
given numbers and reads no store, so it knows no client and asks about nobody: a number it
reports as sent is one the app records as sent only where that message went to the client.
So a test send, which went to an address of Dan's own, is found by the probe and ignored
by the app.

**What it measures in its place: that Gmail returns the recipients.** The app can only
compare what Gmail hands back, and a sent message with no recipient it can read is one the
app records nothing from. So the probe reads each sent message's To, Cc and Bcc headers as
the app does, and the Recipients present mark is missed where any sent message carried no
address in them. A pass recorded before this mark existed did not measure it.

It prints first the commit it was built from, or that the probe has uncommitted changes and
so names none. Then, per number: the count of candidates and what the reading came to with
the addressee not judged, and per candidate its message id and four booleans (labelIds
present, SENT present, DRAFT present, accepted as sent), then whether its recipients were
read, which a message not accepted as sent is never asked. Then the totals, each mark met,
missed or UNMEASURED, the lines reported and not judged (below), a result line, and on
every mark met a line saying the pass was recorded (below). It prints no subject, address,
snippet or body. Scope `gmail.readonly` only, and no mode returns message content
(docs/PRIVACY-FLOOR.md; `scripts/test-output-privacy.sh` covers it).

## Inputs, and why the probe needs to be told what is true

A count of matches says nothing about whether they are right. The probe is given three lists,
and counts each apart:

- **SENT FROM OUTSIDE OVATION**: numbers of invoices Dan knows he sent from Spark or from Gmail
  itself, outside Ovation. These are the case ovation#45 exists for, and the only list that
  measures it: their subject and attachment were written by hand or by another tool, so
  whether the search finds them at all is exactly what is unknown. They must be real sends,
  never one made for the run, because a staged message would copy Ovation's own wording and
  prove nothing about how Dan's real sends are written.
- **SENT BY OVATION**: numbers of invoices Ovation sent itself (route `ovation-sent-it`).
  Gmail's send places the message in Sent by construction, with Ovation's own subject, so
  these are the control: they show the search and the judgment work at all, and they can
  never stand in for the list above.
- **KNOWN NOT SENT**: numbers of numbered drafts Dan confirms never went.

**A correction's own search, and a fourth list** (ovation#1002, Dan's Q4 on ovation#952). A
correction Ovation began sending and never heard back about is settled by the hourly check
when the correction's own search finds it in Sent: `SentFolderMatch.readCorrection`, the
phrase `Corrected invoice <number>` in Sent and Drafts, judged as above. The app also counts
only a message sent after that correction's send began, to an address it went to; the probe
knows neither, so it asks from any moment and about nobody. It is measured only where the
fourth list is given:

- **CORRECTED BY OVATION** (`--corrected`, optional): numbers of invoices Ovation sent a
  correction for that went. The correction's search must find a sent message for each.

Given it, the correction's search is also run for every number in the three lists above,
which must therefore be invoices never corrected, and it must find no sent message for any of
them: that is the measure of the first send, whose subject is the same phrase without
`Corrected`, never answering for a correction.

**The draft control.** Unless the mailbox already holds an abandoned draft for one of the
sent numbers, Dan makes one by hand before the run: a new Gmail draft whose subject is
`Invoice <one sent number>`, left unsent. Without at least one draft candidate, the
half of the question about drafts is unmeasured, never passed.

## Pass marks

Each mark is decided from the totals the probe prints.

| Mark | What counts | Threshold |
| --- | --- | --- |
| Found outside Ovation | SENT FROM OUTSIDE OVATION numbers with at least one candidate accepted as sent | every one of them (zero misses) |
| Found, control | SENT BY OVATION numbers with at least one candidate accepted as sent | every one of them (zero misses) |
| No false positives | KNOWN NOT SENT numbers with any candidate accepted as sent | zero |
| Drafts refused | candidates carrying DRAFT that were accepted as sent | zero |
| Drafts seen | candidates carrying DRAFT, over all numbers | at least one, or the run is UNMEASURED |
| Labels present | candidate responses with no `labelIds` field | zero (each one is reported by id) |
| Recipients present | candidates accepted as sent whose To, Cc and Bcc headers carried no address that could be read | zero (each one is reported by id) |
| Enough cases | numbers given in each list, counted apart | at least 3 SENT FROM OUTSIDE OVATION, at least 2 SENT BY OVATION, at least 3 KNOWN NOT SENT, or UNMEASURED |
| Correction found | CORRECTED BY OVATION numbers whose correction search has at least one candidate accepted as sent | every one of them (zero misses); judged only where the list is given |
| Correction told apart | numbers of the three lists above whose correction search has any candidate accepted as sent | zero; judged only where CORRECTED BY OVATION is given |

The candidates of a correction search are held to Drafts refused, Labels present and
Recipients present, and counted toward Drafts seen, as every other candidate is.

No count of Ovation's own sends makes up for too few sent from outside it: the control
and the outside lists are never added together.

Reported and not judged: numbers with more than one candidate accepted as sent (replies and
reminders carry the same subject; the app takes the earliest), and numbers whose search
returned more candidates than the app reads in one pass. A third line says, as words and
not a count, that who each sent message was addressed to is the app's to judge.

## The pass the app waits for

The app's hourly Gmail check (ovation#45) reads Gmail but records nothing until this probe has
passed on the Mac it runs on (Dan, 2026-12-13). Until then a failed or never run probe leaves
every invoice as it was, and an invoice stuck for over a day is named in the problems list
with a sentence saying Ovation is waiting for its Gmail check to be confirmed, never that
anything is wrong.

On every mark met, and on nothing less, the probe records the pass in the installed app's own
defaults domain (`com.danwright.ovation`, key `mail.sent-match-probe.passed-at`, the time it
passed), which is where the app's standard defaults live. It reads the value back through
`defaults`, as another process, before printing `Recorded the pass where Ovation reads it`,
because the process that wrote it reports its own copy whether or not the write landed. The
open app sees it at its next hourly check; a Debug build reads its own domain and never sees
it. The key and the domain live in `Ovation/Mail/SentMatchProbePass.swift`, which the app reads
and the probe compiles through a symlink. A missed mark, an UNMEASURED run, or a run that
could not read Gmail records nothing.

**A lost correction waits on a pass of its own** (ovation#1002). The hourly check settles a
lost correction from Gmail only once a run given CORRECTED BY OVATION numbers has met every
mark, its two about the correction's search included. That run records a second key beside the
first, `mail.sent-match-probe.corrections-passed-at`, read back the same way, and prints
`Recorded the corrections' pass where Ovation reads it`. A run given none records the first key
only and prints `Corrections: not measured`, and until a run records the second, a lost
correction stays waiting for Dan's answer on the invoice.

## What each outcome decides (the plan's kill conditions)

- **Every mark met**: the found in the mailbox route ships as PRD 5.10a writes it, and the
  pass is recorded, so the app starts recording what its hourly check finds.
- **A miss under Found outside Ovation**: 5.10a goes back to Dan. The derived route would
  leave invoices sent from Spark looking like drafts, which is the gap L162 describes, and it
  is not closed by quietly shipping. This holds however well the control did.
- **Fewer than 3 SENT FROM OUTSIDE OVATION numbers exist to give**: UNMEASURED, and the half
  of 5.10a the route exists for is unproven. Whether to ship the route on the control alone is
  Dan's decision, never a reading of this run as a pass.
- **A miss under Found, control**: the search or the judgment is broken for Ovation's own
  wording, and nothing ships until that is found.
- **A false positive among non drafts**: the route additionally requires a PDF attachment and
  a recipient on the invoice before it accepts a message, and the probe is extended to report
  those two booleans.
- **A draft accepted, or a missing `labelIds` field**: the shared predicate or the requested
  format is wrong, and nothing ships on it until that is fixed in backstage.
- **A miss under Recipients present**: Gmail did not return the To, Cc and Bcc headers, so
  Ovation would record nothing from Gmail Sent. Nothing ships on that path until it does.
- **UNMEASURED**: not a pass. Add the cases or the draft control and run again.

## How to run it again

The command, its exit codes and its header are the probe's own (`scripts/measure-sent-match.sh`,
ovation#41; named `measure-` so `scripts/test-output-privacy.sh` counts it among the scripts it
must cover). Each list is invoice numbers separated by commas, or `""` for none:

    bash scripts/measure-sent-match.sh --outside <numbers> --ovation <numbers> --not-sent <numbers> \
        --corrected <numbers>

`--corrected` may be left out, which leaves the correction's search unmeasured (above).

What the reading came to beside each number is reported and not judged. It is the reading
with the addressee not judged, so it is not what the app would record: the app also ignores a
sent message that did not go to the invoice's client. One code per
outcome (L11):

| Exit | Meaning |
| --- | --- |
| 0 | every mark met |
| 1 | a mark missed |
| 2 | UNMEASURED: every mark that could be judged was met, but a case count or the draft control is short |
| 3 | could not run: Gmail could not be read, there is no sign in, or the probe did not build, so nothing was judged |
| 4 | used wrongly: an argument is missing or malformed, or a run over a stand in for Gmail names no domain for its pass |
| 5 | every mark met, but the pass, or the corrections' pass, could not be recorded where Ovation reads it |

**A missed mark wins over UNMEASURED.** A run that misses a mark and is also short of cases
exits 1, because the miss is a finding whatever else is short, and an exit of 2 would hide it
behind a request for more cases. A run that could not read Gmail exits 3 even partway, and
reports nothing as met.

A recorded result names the commit the probe ran from and the three lists' sizes, never the
numbers' clients.
