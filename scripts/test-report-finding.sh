#!/bin/bash
# Whether a finding reaches Dan once, and whether it stops being reported when
# it is over.
#
# ovation#339. Two workflows carried this logic inside a YAML step, so it only
# ever ran on a runner and nothing could judge it before it shipped. It is the
# half that decides whether a finding is seen at all, and every way it breaks is
# silent in the direction that loses the report: a lookup that matches nothing
# files a SECOND issue beside the first (L393), a title that stops matching
# duplicates the finding for ever, and a close that never fires leaves a finished
# finding reading as outstanding (L269).
#
# `gh` IS A SEAM, so every path below is driven against a stub that records what
# it was asked and answers from a file. Nothing here reaches the real tracker,
# and a suite that could only pass by reaching it would be asserting about the
# backlog rather than about this script (L2, L291).
#
# THE STUB ANSWERS AND RECORDS, which is both halves: a case asserting a write
# did NOT happen is satisfied by a stub that cannot write at all, so each case
# also reads the call log and says which calls were made (L159).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "report finding tests" 123

TARGET="scripts/report-finding.sh"
require_target "$TARGET"
harness_temp_dir WORK

# ---------------------------------------------------------------------------
# The stub. One file, answering from whichever directory STUB_DIR names, so a
# case stages an answer rather than rewriting the stub. It logs `issue create`,
# `issue comment`, `issue close` and `issue list` one per line, and every
# argument it was given one per line, so a case can assert on the text a write
# carried as well as on the fact that it happened.
# ---------------------------------------------------------------------------
BIN="$WORK/bin"; mkdir -p "$BIN"
#
# ITS BODY IS INDENTED, and that is not decoration. scripts/test-run-tests.sh
# refuses a suite that reads `$1` on a line of its own, because a suite taking a
# parameter is only ever run one way by the glob that finds it, and a heredoc's
# lines are read by that rule exactly like the suite's own (L135, ovation#71).
# Leading spaces mean nothing to the stub and keep the rule able to see what it
# is looking for.
cat > "$BIN/gh" <<'STUB'
#!/bin/bash
    D="${STUB_DIR:?the gh stub was run with no directory to answer from}"
    printf '%s %s\n' "${1:-}" "${2:-}" >> "$D/calls.log"
    for a in "$@"; do printf '%s\n' "$a" >> "$D/args.log"; done
    if [ "${1:-} ${2:-}" = "issue list" ] && [[ " $* " == *" closed "* ]]; then
        if [ -f "$D/closed.json" ]; then cat "$D/closed.json"; else echo '[]'; fi
        exit "$(cat "$D/closed.status" 2>/dev/null || echo 0)"
    fi
    if [ "${1:-} ${2:-}" = "issue list" ]; then
        [ -f "$D/list.json" ] && cat "$D/list.json"
        exit "$(cat "$D/list.status" 2>/dev/null || echo 0)"
    fi
    if [ "${1:-} ${2:-}" = "issue view" ]; then
        [ -f "$D/view.json" ] && cat "$D/view.json"
        exit "$(cat "$D/view.status" 2>/dev/null || echo 0)"
    fi
    # WHAT A WRITE CARRIED, read from the file it was handed, because a write
    # given a file the script composed names a path the case cannot predict.
    after_body=""
    for a in "$@"; do
        if [ -n "$after_body" ]; then cat "$a" >> "$D/written.log"; after_body=""; fi
        [ "$a" = "--body-file" ] && after_body=yes
    done
    exit "$(cat "$D/write.status" 2>/dev/null || echo 0)"
STUB
chmod +x "$BIN/gh"

# stage <name> <what the lookup prints> [lookup exit] [write exit]
stage() {
    STUB_DIR="$WORK/stub-$1"
    mkdir -p "$STUB_DIR"
    : > "$STUB_DIR/calls.log"
    : > "$STUB_DIR/args.log"
    printf '%s' "$2" > "$STUB_DIR/list.json"
    printf '%s' "${3:-0}" > "$STUB_DIR/list.status"
    printf '%s' "${4:-0}" > "$STUB_DIR/write.status"
    : > "$STUB_DIR/written.log"
    rm -f "$STUB_DIR/view.json" "$STUB_DIR/view.status"
    export STUB_DIR
}

# ONE RUN PER CASE, its output and its exit code both kept. Running the script
# twice to read one and then the other would double every entry in the call log
# and quietly make each write assertion about two invocations.
OUT=""
STATUS=""
run_report() {
    OUT="$(OVATION_GH="$BIN/gh" "./$TARGET" "$@" 2>&1)"
    STATUS=$?
}
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }
calls() { grep -cx -- "$1" "$STUB_DIR/calls.log"; }
call_count() { grep -c . "$STUB_DIR/calls.log"; }
carried() { if grep -qxF -- "$1" "$STUB_DIR/args.log"; then echo yes; else echo no; fi; }

TITLE="A staged finding that nothing real carries"
NEW="$WORK/new.md";     printf 'The body of a newly filed finding.\n' > "$NEW"
AGAIN="$WORK/again.md"; printf 'Still true today.\n' > "$AGAIN"
CLOSE="$WORK/close.md"; printf 'It is over, so this is closed.\n' > "$CLOSE"

# A tracker holding one open issue with exactly this title, and one whose title
# merely resembles it. `gh issue list --search "in:title ..."` is a FUZZY search
# and returns both, which is why the exact filter exists at all.
EXACT='[{"number":44,"title":"A staged finding that nothing real carries"}]'
RESEMBLES='[{"number":12,"title":"A staged finding that nothing real carries any more"}]'
BOTH='[{"number":12,"title":"A staged finding that nothing real carries any more"},
       {"number":44,"title":"A staged finding that nothing real carries"}]'
TWICE='[{"number":44,"title":"A staged finding that nothing real carries"},
        {"number":91,"title":"A staged finding that nothing real carries"}]'

# ---------------------------------------------------------------------------
# 1. NOTHING OPEN AND NOTHING LATELY CLOSED, so the finding is filed. This is the path that must not run
#    when an issue already stands, and the one every other case is measured
#    against.
# ---------------------------------------------------------------------------
stage opened '[]'
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" \
    --milestone Ungrouped --label priority-p1 --label ci-hygiene
check "a finding with no open issue is filed" "$STATUS" "0" "$OUT"
check "and it says so in its own word" "$(says "$OUT" "OPENED")" "yes"
check "and gh was asked to create exactly one issue" "$(calls 'issue create')" "1"
check "and it was never asked to comment" "$(calls 'issue comment')" "0"
check "and the body came from the file, never an inline string" "$(carried "$NEW")" "yes"
check "and the milestone the caller named went with it" "$(carried "Ungrouped")" "yes"
check "and both labels the caller named went with it" \
    "$(grep -cx -- '--label' "$STUB_DIR/args.log")" "2"

# ---------------------------------------------------------------------------
# 2. ONE ALREADY OPEN, so it is commented on rather than duplicated (L393).
# ---------------------------------------------------------------------------
stage commented "$EXACT"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" \
    --milestone Ungrouped --label priority-p1
check "a finding whose issue is already open is commented on" "$STATUS" "1" "$OUT"
check "and it says so in its own word" "$(says "$OUT" "COMMENTED")" "yes"
check "and it names the issue it commented on" "$(says "$OUT" "44")" "yes"
check "and gh was asked to comment exactly once" "$(calls 'issue comment')" "1"
check "and it was never asked to create a second issue" "$(calls 'issue create')" "0"
check "and the comment came from the file the caller gave" "$(carried "$AGAIN")" "yes"
check "and with no verdict given it never read the issue's thread" "$(calls 'issue view')" "0"

# ---------------------------------------------------------------------------
# 3. THE LOOKUP IS FUZZY AND THE MATCH IS NOT. `in:title` is a search, not an
#    equality, so it returns titles that merely resemble the marker. Acting on
#    one of those would comment on somebody else's issue and leave this finding
#    unreported for ever.
# ---------------------------------------------------------------------------
stage resembles "$RESEMBLES"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "an issue whose title only resembles the marker is not this finding" "$STATUS" "0" "$OUT"
check "so the finding is filed rather than left on somebody else's issue" \
    "$(calls 'issue create')" "1"

stage both "$BOTH"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "the exact match is taken even when a resembling one comes back first" "$STATUS" "1" "$OUT"
check "and it is the exact one's number, not the first the search returned" \
    "$(says "$OUT" "44")" "yes"

# ---------------------------------------------------------------------------
# 4. THE CONDITION CLEARS, so the issue is closed. A finding left open after it
#    stops being true reads as outstanding and teaches everyone to skim the next
#    one (L269).
# ---------------------------------------------------------------------------
stage closed "$EXACT"
run_report cleared --title "$TITLE" --comment-file "$CLOSE"
check "a finding that is over closes its issue" "$STATUS" "2" "$OUT"
check "and it says so in its own word" "$(says "$OUT" "CLOSED")" "yes"
check "and gh was asked to close exactly once" "$(calls 'issue close')" "1"
check "and it named the issue it closed" "$(carried "44")" "yes"
check "and the closing comment came from the file" \
    "$(carried "It is over, so this is closed.")" "yes"

# ---------------------------------------------------------------------------
# 5. NOTHING TO CLOSE. This is what a condition that never fired looks like, and
#    it is not a fault: saying nothing at all here would make it indistinguishable
#    from a close that failed (L11, L98).
# ---------------------------------------------------------------------------
stage nothing '[]'
run_report cleared --title "$TITLE" --comment-file "$CLOSE"
check "a condition that never fired has nothing to close" "$STATUS" "3" "$OUT"
check "and it says that rather than reporting a close" \
    "$(says "$OUT" "NOTHING TO CLOSE")" "yes"
check "and nothing beyond the lookup was asked of gh" "$(call_count)" "1"

# ---------------------------------------------------------------------------
# 6. TWO ISSUES CARRY THE MARKER. That means an earlier run already duplicated
#    the finding, so picking one of them hides the very fault this script exists
#    to prevent. Many matches is its own refusal (L521).
# ---------------------------------------------------------------------------
stage many "$TWICE"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "two issues carrying one marker title is refused" "$STATUS" "4" "$OUT"
check "and it says so rather than acting on one of them" "$(says "$OUT" "MANY")" "yes"
check "and it names the first of them so a person can merge them" "$(says "$OUT" "44")" "yes"
check "and the second as well, not just the one it would have used" \
    "$(says "$OUT" "91")" "yes"
check "and nothing was written while the tracker is in that state" "$(call_count)" "1"

stage many-cleared "$TWICE"
run_report cleared --title "$TITLE" --comment-file "$CLOSE"
check "and closing refuses on the same state rather than closing whichever it saw" \
    "$STATUS" "4" "$OUT"
check "and closes nothing" "$(calls 'issue close')" "0"

# ---------------------------------------------------------------------------
# 7. THE LOOKUP ITSELF FAILS. No token, no network, a rate limit. Reading that
#    as "no such issue" files a duplicate beside the one already open, which is
#    the loudest way this can go wrong (L393, L214).
# ---------------------------------------------------------------------------
stage cannot-ask '' 1
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a lookup that failed is not read as no such issue" "$STATUS" "5" "$OUT"
check "and it says the lookup could not be made" "$(says "$OUT" "CANNOT ASK")" "yes"
check "and it files nothing on the strength of an answer it did not get" \
    "$(call_count)" "1"

stage garbled 'not json at all'
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "an answer that cannot be read is refused the same way" "$STATUS" "5" "$OUT"

stage untitled '[{"title":"A staged finding that nothing real carries"}]'
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a matching row carrying no number is refused rather than dropped" "$STATUS" "5" "$OUT"

# ---------------------------------------------------------------------------
# 8. THE LOOKUP ANSWERS AND THE WRITE FAILS. The finding was measured and nobody
#    was told, which is a different fact from not being able to ask (L11).
# ---------------------------------------------------------------------------
stage create-fails '[]' 0 1
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a creation that failed is not reported as a finding filed" "$STATUS" "6" "$OUT"
check "and it says nobody was told" "$(says "$OUT" "COULD NOT SAY IT")" "yes"

stage comment-fails "$EXACT" 0 1
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a comment that failed is reported the same way" "$STATUS" "6" "$OUT"

stage close-fails "$EXACT" 0 1
run_report cleared --title "$TITLE" --comment-file "$CLOSE"
check "and a close that failed too" "$STATUS" "6" "$OUT"

# ---------------------------------------------------------------------------
# 9. USED WRONGLY. A missing argument must never fall back to a default: a
#    finding reported under the wrong title is a finding nobody will ever match
#    again (L168, L320).
# ---------------------------------------------------------------------------
stage wrong '[]'
run_report
check "no command at all is refused" "$STATUS" "7" "$OUT"
check "and it says the script was used wrongly" "$(says "$OUT" "USED WRONGLY")" "yes"
run_report shout --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a command this script does not have is refused" "$STATUS" "7" "$OUT"
run_report stands --body-file "$NEW" --comment-file "$AGAIN"
check "a finding with no title is refused rather than given one" "$STATUS" "7" "$OUT"
run_report stands --title "$TITLE" --comment-file "$AGAIN"
check "a finding with no body file is refused" "$STATUS" "7" "$OUT"
run_report stands --title "$TITLE" --body-file "$WORK/no-such-body.md" --comment-file "$AGAIN"
check "a body file that is not there is refused before anything is written" "$STATUS" "7" "$OUT"
run_report cleared --title "$TITLE" --comment-file "$CLOSE" --label priority-p1
check "an option the close path has no use for is refused, not ignored" "$STATUS" "7" "$OUT"

# ---------------------------------------------------------------------------
# 10. THE DEFAULT IS THE REAL gh, and that is asserted without reaching it: the
#     stub is put on PATH under the name `gh` and the seam is left unset, so what
#     is proved is which NAME the script reaches for (L2).
# ---------------------------------------------------------------------------
stage default '[]'
OUT="$(PATH="$BIN:$PATH" env -u OVATION_GH "./$TARGET" stands --title "$TITLE" \
    --body-file "$NEW" --comment-file "$AGAIN" 2>&1)"
STATUS=$?
check "with no seam set it reaches for the command named gh" "$STATUS" "0" "$OUT"
check "and that is the command it actually ran" "$(calls 'issue create')" "1"

# ---------------------------------------------------------------------------
# 11. IT PRINTS NUMBERS, NOT THE WORDS THE CALLER COMPOSED. This repository is
#     public on purpose, so a workflow log is a published document, and the title
#     and body are text a caller could put anything into (docs/PRIVACY-FLOOR.md).
#     The issue number names the finding exactly and carries nothing.
# ---------------------------------------------------------------------------
stage quiet '[]'
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "it does not print the title back" "$(says "$OUT" "$TITLE")" "no"
check "and it does not print the body it was given" \
    "$(says "$OUT" "The body of a newly filed finding.")" "no"

# ---------------------------------------------------------------------------
# 12. A CALLER THAT MAY NOT OPEN AN ISSUE AT ALL (ovation#332).
#
#     `stands` reopens a lately closed one or files one, which is right for a condition a
#     workflow measures and nobody has asked about. A RECURRENCE COUNT is the
#     other shape: Dan opens the issue that carries it, deliberately, and the
#     workflow adds one comment each time it happens. An automated write that
#     opens an issue on a public tracker is his decision to make, not this
#     script's, and he made it on 2026-09-15.
#
#     NOTHING OPEN IS ITS OWN OUTCOME, never a quiet success. A recurrence that
#     was measured and reported to nobody is exactly the silent loss this script
#     exists to prevent, so it refuses and says which title it looked for is not
#     open (L98, L11).
# ---------------------------------------------------------------------------
stage recurred "$EXACT"
run_report recurred --title "$TITLE" --comment-file "$AGAIN"
check "a recurrence on an open issue is commented on" "$STATUS" "1" "$OUT"
check "and it says so in its own word" "$(says "$OUT" "COMMENTED")" "yes"
check "and gh was asked to comment exactly once" "$(calls 'issue comment')" "1"
check "and it was never asked to create anything" "$(calls 'issue create')" "0"

stage recurred-none '[]'
run_report recurred --title "$TITLE" --comment-file "$AGAIN"
check "a recurrence with no issue open refuses rather than filing one" "$STATUS" "8" "$OUT"
check "and it says there is nothing open carrying it" \
    "$(says "$OUT" "NOTHING OPEN")" "yes"
check "and nothing at all was written" \
    "$(($(calls 'issue create') + $(calls 'issue comment') + $(calls 'issue close')))" "0"

# AND THE REFUSALS IT SHARES WITH THE OTHER COMMANDS STILL ANSWER (L151).
stage recurred-many "$TWICE"
run_report recurred --title "$TITLE" --comment-file "$AGAIN"
check "a recurrence with two issues carrying the title refuses as MANY" "$STATUS" "4" "$OUT"
stage recurred-cannot '[]' 1
run_report recurred --title "$TITLE" --comment-file "$AGAIN"
check "a recurrence whose lookup failed refuses as CANNOT ASK" "$STATUS" "5" "$OUT"
stage recurred-mute "$EXACT" 0 1
run_report recurred --title "$TITLE" --comment-file "$AGAIN"
check "a recurrence whose comment failed says nobody was told" "$STATUS" "6" "$OUT"

# A BODY IS AN OPTION THIS COMMAND HAS NO USE FOR, and an option that is ignored
# rather than refused is how a caller believes it can open one after all (L320).
stage recurred-body "$EXACT"
run_report recurred --title "$TITLE" --comment-file "$AGAIN" --body-file "$NEW"
check "a recurrence given a body to file with is refused, not quietly obeyed" "$STATUS" "7" "$OUT"
check "and it names the option this command has no use for" \
    "$(says "$OUT" "--body-file")" "yes"

# ---------------------------------------------------------------------------
# 13. SAID ONCE PER VERDICT, never once per run (ovation#512).
#
#     A finding that stands was commented on every time its workflow ran. On
#     2026-09-23 the design record workflow put five identical comments on
#     ovation#376, which held 53 comments carrying four distinct verdicts, so the
#     one that said something new was buried in the ones that did not (L36).
#
#     With --verdict-file the script stamps what it writes with a fingerprint of
#     that verdict, reads the thread, and comments only when the newest
#     fingerprint on it differs. The fingerprint rather than the text, because the
#     caller's words around the verdict carry a date and differ on every run, and
#     cutting the verdict back out of them would depend on how the caller laid it
#     out.
# ---------------------------------------------------------------------------
VERDICT="$WORK/verdict.txt"; printf '  CLOSED  ovation#318\nREFUSED: 1 of 4.\n' > "$VERDICT"
OTHER="$WORK/other.txt";     printf '  CLOSED  ovation#318\n  CLOSED  ovation#40\nREFUSED: 2 of 4.\n' > "$OTHER"
EMPTY="$WORK/empty.txt";     : > "$EMPTY"
stamp() { printf '<!-- report-finding verdict %s -->' "$(shasum -a 256 "$1" | cut -d' ' -f1)"; }
# thread <body> <comment>... prints what `gh issue view --json body,comments` does
thread() {
    python3 -c 'import json,sys; print(json.dumps({"body": sys.argv[1], "comments": [{"author": {"login": "a"}, "body": c} for c in sys.argv[2:]]}))' "$@"
}
view() { printf '%s' "$1" > "$STUB_DIR/view.json"; printf '%s' "${2:-0}" > "$STUB_DIR/view.status"; }

stage unchanged "$EXACT"
view "$(thread "Opened. $(stamp "$VERDICT")" "Still true. $(stamp "$VERDICT")")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a verdict the thread already carries is not said again" "$STATUS" "9" "$OUT"
check "and it says so in its own word" "$(says "$OUT" "UNCHANGED")" "yes"
check "and it names the issue that already carries it" "$(says "$OUT" "44")" "yes"
check "and it read that issue's thread to find out" "$(calls 'issue view')" "1"
check "and nothing was written" \
    "$(($(calls 'issue create') + $(calls 'issue comment') + $(calls 'issue close')))" "0"

stage changed "$EXACT"
view "$(thread "Opened. $(stamp "$OTHER")" "Still true. $(stamp "$OTHER")")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a verdict that differs from the thread's newest is commented" "$STATUS" "1" "$OUT"
check "and exactly once" "$(calls 'issue comment')" "1"
check "and the comment carries the caller's words" \
    "$(says "$(cat "$STUB_DIR/written.log")" "Still true today.")" "yes"
check "and the new verdict's fingerprint, so the next run can tell" \
    "$(says "$(cat "$STUB_DIR/written.log")" "$(stamp "$VERDICT")")" "yes"

# THE NEWEST IS WHAT COUNTS. A verdict that went A, B and back to A is a change
# on the third run, so an older comment carrying A must not silence it.
stage went-back "$EXACT"
view "$(thread "Opened. $(stamp "$VERDICT")" "Still true. $(stamp "$OTHER")")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a verdict only an OLDER comment carries is a change, and is said" "$STATUS" "1" "$OUT"

# AND A PERSON'S COMMENT IS NOT A VERDICT. Somebody writing "looking into it"
# under the finding must not make the next run repeat what was last said.
stage person-spoke "$EXACT"
view "$(thread "Opened." "Still true. $(stamp "$VERDICT")" "Looking into it.")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a person's comment after the last verdict does not make it repeat" "$STATUS" "9" "$OUT"

stage body-only "$EXACT"
view "$(thread "Opened. $(stamp "$VERDICT")")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "with no comments yet the body's verdict is the one compared" "$STATUS" "9" "$OUT"

# A THREAD WRITTEN BEFORE THE FINGERPRINT EXISTED carries none, and says it once
# more, stamped, rather than staying silent about a verdict nobody can compare.
stage unstamped "$EXACT"
view "$(thread "Opened." "Still true.")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a thread carrying no fingerprint at all is commented on" "$STATUS" "1" "$OUT"

stage filed-stamped '[]'
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a finding filed with a verdict is filed as before" "$STATUS" "0" "$OUT"
check "and without reading a thread that does not exist" "$(calls 'issue view')" "0"
check "and its body carries the caller's words" \
    "$(says "$(cat "$STUB_DIR/written.log")" "The body of a newly filed finding.")" "yes"
check "and the fingerprint, so the first run after it can stay silent" \
    "$(says "$(cat "$STUB_DIR/written.log")" "$(stamp "$VERDICT")")" "yes"

closed_ago() {
    python3 -c 'import datetime, json, sys
now = datetime.datetime.now(datetime.timezone.utc)
print(json.dumps([{"number": int(n), "title": t, "closedAt": (now - datetime.timedelta(days=float(d))).strftime("%Y-%m-%dT%H:%M:%SZ")}
                  for n, d, t in zip(sys.argv[1::3], sys.argv[2::3], sys.argv[3::3])]))' "$@" > "$STUB_DIR/closed.json"
}
writes() { grep -E '^issue (create|comment|close|reopen)$' "$STUB_DIR/calls.log" | tr '\n' ' '; }

stage came-back '[]'
closed_ago 40 6 "$TITLE" 44 1 "$TITLE" 45 0.5 "$TITLE any more"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a finding back a day after its issue was closed reopens that issue and files none" "$(writes)" "issue reopen "
check "the newest one carrying the title, never one that only resembles it" "$(carried 44):$(carried 40):$(carried 45)" "yes:no:no"
check "saying what was measured, stamped with its verdict" \
    "$(grep -c '^Still true today.' "$STUB_DIR/args.log"):$(grep -cF "$(stamp "$VERDICT")" "$STUB_DIR/args.log")" "1:1"
check "and that is an outcome of its own" "$STATUS:$(says "$OUT" "REOPENED: ovation#44")" "11:yes" "$OUT"

stage long-gone '[]'
closed_ago 44 30 "$TITLE"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a finding back a month after its issue was closed is filed afresh" "$STATUS:$(writes)" "0:issue create " "$OUT"
check "and the new issue names the last one" "$(grep -c 'ovation#44' "$STUB_DIR/written.log")" "1"

stage closed-unread '[]'
echo 1 > "$STUB_DIR/closed.status"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "when the closed issues cannot be listed nothing is filed" "$STATUS:$(writes)" "5:" "$OUT"
stage reopen-fails '[]' 0 1
closed_ago 44 1 "$TITLE"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN"
check "a reopening that failed says nobody was told" "$STATUS:$(says "$OUT" "COULD NOT SAY IT")" "6:yes" "$OUT"

# A THREAD THAT COULD NOT BE READ IS NOT A THREAD WITHOUT THE VERDICT (L214).
# Reading it as "no verdict" would repeat, which is the fault being fixed, and
# reading it as "same verdict" would lose a change, so neither is guessed.
stage view-fails "$EXACT"
view '' 1
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a thread that could not be read refuses as CANNOT ASK" "$STATUS" "5" "$OUT"
check "and writes nothing on the strength of it" "$(calls 'issue comment')" "0"

stage view-garbled "$EXACT"
view '{"body": "Opened.", "comments": "not a list"}'
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$VERDICT"
check "a thread that cannot be parsed refuses the same way" "$STATUS" "5" "$OUT"

stage verdict-empty "$EXACT"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$EMPTY"
check "an empty verdict is refused rather than compared" "$STATUS" "7" "$OUT"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$AGAIN" --verdict-file "$WORK/no-such-verdict.txt"
check "a verdict file that is not there is refused" "$STATUS" "7" "$OUT"
run_report cleared --title "$TITLE" --comment-file "$CLOSE" --verdict-file "$VERDICT"
check "and closing, which has no verdict to compare, refuses the option" "$STATUS" "7" "$OUT"

# THE WORKFLOWS PASS THEIR VERDICT AND ACCEPT THE NEW OUTCOME. A caller that
# enumerates its accepted codes and was not told about UNCHANGED would fail every
# quiet day (L184), and one that never passes its verdict goes on commenting on
# every run. Asserted by RUNNING each reporting step, not by searching its file:
# a whole file search is satisfied by one occurrence anywhere in it, while a
# second step beside it still comments on every run (L135). The step's script is
# cut out of the workflow and run in a scratch directory whose
# scripts/report-finding.sh is a stub recording what it was handed, so nothing
# reaches the tracker (L2).
step_script() {  # step_script <workflow> <step name>: prints the step's run script
    awk -v want="      - name: $2" '
        $0 == want { inside = 1; next }
        inside && /^      - / { exit }
        inside && /^        run: \|/ { body = 1; next }
        inside && body { print }
    ' "$1" | sed 's/^          //'
}
STEP_DIR="$WORK/step"; mkdir -p "$STEP_DIR/scripts"
cat > "$STEP_DIR/scripts/report-finding.sh" <<'REPORTER'
    for a in "$@"; do printf '%s\n' "$a" >> args.log; done
    exit "${REPORTER_EXIT:?}"
REPORTER
printf '  a verdict line\nREFUSED: a verdict.\n' > "$STEP_DIR/verdict.txt"
STEP_STATUS=""
run_step() {  # run_step <workflow> <step name> <reporter exit> [VAR=value]...
    local wf="$1" name="$2" code="$3"; shift 3
    step_script "$wf" "$name" > "$STEP_DIR/step.sh"
    : > "$STEP_DIR/args.log"
    # What the step said is kept, and shown when its status is not the one a
    # check expects (ovation#540).
    STEP_SAID="$(cd "$STEP_DIR" && env GH_TOKEN=unused TITLE="A title" REPORTER_EXIT="$code" "$@" \
        bash step.sh 2>&1)"
    STEP_STATUS=$?
}
# The step's status when it is the one expected, otherwise the status and what
# the step said, so a red case carries the step's own reason.
step_status() {
    if [ "$STEP_STATUS" = "$1" ]; then printf '%s' "$STEP_STATUS"
    else printf '%s, and it said: %s' "$STEP_STATUS" "$(head -n 20 <<< "$STEP_SAID")"; fi
}
handed_verdict() {
    if grep -A1 -x -- '--verdict-file' "$STEP_DIR/args.log" | grep -qx 'verdict.txt'; then
        echo yes; else echo no; fi
}
# every_stands_step <workflow> <label> <step name> [VAR=value]...: four checks
every_stands_step() {
    local wf="$1" label="$2" name="$3"; shift 3
    run_step "$wf" "$name" 9 "$@"
    check "$label passes its verdict to the reporter" "$(handed_verdict)" "yes"
    check "$label accepts UNCHANGED rather than failing on it" "$(step_status 0)" "0"
    run_step "$wf" "$name" 11 "$@"
    check "$label accepts REOPENED as well" "$(step_status 0)" "0"
    run_step "$wf" "$name" 5 "$@"
    check "$label still fails the job on a refusal" "$(step_status 5)" "5"
}
every_stands_step .github/workflows/design-record.yml "the design record step" "Say so, once"
every_stands_step .github/workflows/runner-xcode.yml "the dropped Xcode step" \
    "Say so when the image has dropped the pinned Xcode"
every_stands_step .github/workflows/runner-xcode.yml "the newer Xcode step" \
    "Say so when the image has gained a newer Xcode"
every_stands_step .github/workflows/ci-liveness.yml "the CI FAILING step" "Say so, once" STATUS=3

# BLOCKED IS LEFT AS IT WAS, and that is asserted rather than left to drift. Its
# verdict counts hours since the newest commit, which grow on every run, so its
# fingerprint would differ every time; which part of it is the measurement is a
# judgement this change does not make.
run_step .github/workflows/ci-liveness.yml "Say so, once" 1 STATUS=1
check "the CI BLOCKED step passes no verdict, since its hour counts change every run" \
    "$(handed_verdict)" "no"
check "and still reports as before" "$(step_status 0)" "0"

# ---------------------------------------------------------------------------
# 14. A CRASH IS NOT A COMMENT. Python exits 1 on an uncaught exception, and 1
#     is COMMENTED, which every `stands` caller accepts as success. So a script
#     that broke halfway read as a finding said. Any unexpected failure now exits
#     10 BROKE, which no caller accepts. The crash staged here is the one the
#     close path really had: a comment file that exists, passes the argument
#     check, and cannot be read as text.
# ---------------------------------------------------------------------------
UNREADABLE="$WORK/unreadable.md"; printf '\377\376 not text\n' > "$UNREADABLE"
stage crash-cleared "$EXACT"
run_report cleared --title "$TITLE" --comment-file "$UNREADABLE"
check "a crash on the close path does not exit as COMMENTED" "$STATUS" "10" "$OUT"
check "and it says it broke rather than printing only a traceback" "$(says "$OUT" "BROKE")" "yes"
check "and it closed nothing" "$(calls 'issue close')" "0"

stage crash-stands "$EXACT"
view "$(thread "Opened.")"
run_report stands --title "$TITLE" --body-file "$NEW" --comment-file "$UNREADABLE" --verdict-file "$VERDICT"
check "and a crash preparing a stamped comment is the same refusal" "$STATUS" "10" "$OUT"
check "and commented nothing" "$(calls 'issue comment')" "0"

# ---------------------------------------------------------------------------
# 15. THE ROLES FILE NAMES EVERY CALLER. Its sentence for this script said
#     "and by nothing else" while two more callers had arrived. The callers are
#     derived here, as every non-test file under .github/workflows and scripts
#     that names this script on a line that is not a comment, so the next caller
#     fails this until the sentence names it.
# ---------------------------------------------------------------------------
check "every step that files a finding accepts one reopened" \
    "$(grep -c 'report-finding.sh stands' .github/workflows/*.yml | awk -F: '{ n += $2 } END { print n }')" \
    "$(grep -cF '0|1|9|11) ;;' .github/workflows/*.yml | awk -F: '{ n += $2 } END { print n }')"

ROLE_LINE="$(grep '^report-finding.sh	' scripts/lib/script-roles.tsv)"
CALLERS="$(grep -l -E '^[^#]*report-finding\.sh' .github/workflows/*.yml scripts/*.sh \
    | grep -v -E '(^|/)test-|scripts/report-finding\.sh$')"
check "the caller derivation finds the seven callers known today" \
    "$(printf '%s
' "$CALLERS" | grep -c .)" "7"
UNNAMED=""
for caller in $CALLERS; do
    grep -qF -- "$caller" <<< "$ROLE_LINE" || UNNAMED="$UNNAMED $caller"
done
check "and the roles file names every one of them" "${UNNAMED:-none}" "none"
check "and no longer claims there is nothing else" \
    "$(says "$ROLE_LINE" "and by nothing else")" "no"

harness_end
