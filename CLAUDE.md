# Ovation

A native macOS SwiftUI app for invoicing, for Dan Wright Photography. The full product spec is
`PRD.md`.

## Where things are

- `Ovation/` is the app. `OvationTests/` and `OvationHostedTests/` are its two test targets.
- `project.yml` is the source of truth for the Xcode project, which xcodegen generates from it.
  Edit the yml and regenerate; an edit to `Ovation.xcodeproj` is overwritten by the next run.
- `scripts/` holds every build, test and check entry point, one file each.
- `docs/` holds the project record and `integration/` the integration fixtures.

## Build and test

One command, and it is the same one CI runs:

    bash scripts/build-products.sh && bash scripts/run-tests.sh

`build-products.sh` builds Debug and Release, because the shipping build's bundle assertions are
the ones that caught a real security defect and they must run somewhere other than one Mac.
`run-tests.sh` runs everything.

To re-verify a branch just before merging it, run it as
`OVATION_TEST_LOCK_PRIORITY=merge bash scripts/run-tests.sh`, which queues it ahead of routine runs
for the lock the three apps share (ovation#598). Nothing sets that for you, because nothing local
runs before `gh pr merge` here.

## Merging from a worktree

Remove the worktree before merging, then merge (ovation#396). `gh pr merge
--delete-branch` cannot delete a branch a worktree has checked out, and then
leaves the remote branch as well. If a branch survives anyway, delete it on GitHub
with `gh api -X DELETE repos/danwright32/ovation/git/refs/heads/<branch>`.
`bash scripts/report-branches.sh` lists every branch beside its pull request's
state and deletes nothing, because this repository squash merges and no local git
question can tell a shipped branch from an unshipped one. It calls a merged branch
safe to clear only where its last commit is the one that merged (ovation#816).

## After a merge

Run `bash scripts/check-installed-build.sh`. It compares the Ovation installed in
/Applications with main and says how far behind it is (ovation#389). A BEHIND on
its own is not a reason to tell Dan anything. Ask him to reinstall
(`bash scripts/build-install.sh`, his to run) only when he has to, to do something
in the app: a step of his there needs a change the installed app lacks. Then the
reinstall goes beside that step, saying what it is for (Dan, 2026-12-16: "only ask
me to reinstall if I have to in order to do something in the app"). Exit 2 means
there is no install record, which is its own answer, not a current install.
The installer refuses a checkout that is behind main and prints the command that
brings it up to date (ovation#1263); `--this-commit` installs the commit it is on.

Then run `bash scripts/check-scheduled-runs.sh`, which asks GitHub whether each
scheduled workflow is still running (ovation#387). It is asked here as well as in
CI because GitHub switching schedules off for inactivity switches off whatever in
CI would notice. STOPPED names the workflow and, where GitHub disabled it, the
command that re-enables it. NOT STARTED names a workflow, on a schedule or not,
whose newest run on main, or for a pull request, GitHub refused before any job
began (ovation#1037).

## Scoring a screen against its settled design

A screen settled with the design rounds skill is done when `bash scripts/design-score.sh <screen>`
matches its settled design at 100% on both halves (ovation#760), and every pull request in a design
milestone posts that score with `--pr <number>`. Before scoring a screen, or adding or changing
anything in `docs/design/settled/` or `OvationHostedTests/DesignScore/`, read
`docs/design-score.md` whole. A settled design is never edited by hand: remake it, with
`InvoiceScreen/settle.py` where it shows the invoice screen and make-settled.py otherwise.

## What to know before editing

- Needs xcodegen and flock (`brew install xcodegen flock`) and the Xcode named in `.xcode-version`,
  which `scripts/select-xcode.sh` selects.
- Do not call xcodebuild directly. Three macOS apps share this Mac and two xcodebuild suites
  running at once corrupt both runs, so `run-tests.sh` takes both siblings' locks, by the mechanism
  each one uses, in a fixed order. A raw xcodebuild takes neither.
- Every script under `scripts/` carries the decision behind it in its own header, usually with the
  measurement and the failure it was written against. Read that header before changing what the
  script does, because the reason is normally the part that decides the change.
