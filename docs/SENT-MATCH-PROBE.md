# Probe 6: can a sent invoice be found in Gmail and told apart from a draft

ovation#41, plan Phase 0b probe 6, PRD 5.10a. This file holds the pass marks, written before
the probe exists or runs, so a result cannot be read as a pass whatever it says. Each mark is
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
   `fields` parameter to the message id, `labelIds` and `internalDate`, so no subject,
   address, snippet or body ever reaches the probe.
3. Judge each candidate with backstage's shared `GmailSentStatus.wasSentByUser`: `SENT`
   present and `DRAFT` absent, refusing when `labelIds` is missing.

It prints, per number: the count of candidates, and per candidate its message id and four
booleans (labelIds present, SENT present, DRAFT present, accepted as sent). Then totals.
Nothing else. Scope `gmail.readonly` only, and no mode returns message content
(docs/PRIVACY-FLOOR.md; `scripts/test-output-privacy.sh` covers it).

## Inputs, and why the probe needs to be told what is true

A count of matches says nothing about whether they are right. The probe is given two lists:

- **KNOWN SENT**: numbers of invoices known to have reached a client. Every invoice Ovation
  sent itself (route `ovation-sent-it`) belongs here, because Gmail's send places the message
  in Sent by construction. Add any number Dan knows he sent from Spark.
- **KNOWN NOT SENT**: numbers of numbered drafts Dan confirms never went.

**The draft control.** Unless the mailbox already holds an abandoned draft for one of the
KNOWN SENT numbers, Dan makes one by hand before the run: a new Gmail draft whose subject is
`Invoice <one KNOWN SENT number>`, left unsent. Without at least one draft candidate, the
half of the question about drafts is unmeasured, never passed.

## Pass marks

Each mark is decided from the totals the probe prints.

| Mark | What counts | Threshold |
| --- | --- | --- |
| Found | KNOWN SENT numbers with at least one candidate accepted as sent | every one of them (zero misses) |
| No false positives | KNOWN NOT SENT numbers with any candidate accepted as sent | zero |
| Drafts refused | candidates carrying DRAFT that were accepted as sent | zero |
| Drafts seen | candidates carrying DRAFT, over all numbers | at least one, or the run is UNMEASURED |
| Labels present | candidate responses with no `labelIds` field | zero (each one is reported by id) |
| Enough cases | KNOWN SENT numbers given, KNOWN NOT SENT numbers given | at least 5, at least 3, or UNMEASURED |

Reported and not judged: numbers with more than one candidate accepted as sent (replies and
reminders carry the same subject; the app takes the earliest), and numbers whose search
returned more candidates than the app reads in one pass.

## What each outcome decides (the plan's kill conditions)

- **Every mark met**: the found in the mailbox route ships as PRD 5.10a writes it.
- **A miss under Found**: 5.10a goes back to Dan. The derived route would leave invoices sent
  from Spark looking like drafts, which is the gap L162 describes, and it is not closed by
  quietly shipping.
- **A false positive among non drafts**: the route additionally requires a PDF attachment and
  a recipient on the invoice before it accepts a message, and the probe is extended to report
  those two booleans.
- **A draft accepted, or a missing `labelIds` field**: the shared predicate or the requested
  format is wrong, and nothing ships on it until that is fixed in backstage.
- **UNMEASURED**: not a pass. Add the cases or the draft control and run again.

## How to run it again

The command, its exit codes and its header are the probe's own (`scripts/measure-sent-match.sh`,
ovation#41; named `measure-` so `scripts/test-output-privacy.sh` counts it among the scripts it
must cover). Exit 0 means every mark met, 1 a mark missed, 2 unmeasured or could not run. A
recorded result names the commit the probe ran from and the two lists' sizes, never the
numbers' clients.
