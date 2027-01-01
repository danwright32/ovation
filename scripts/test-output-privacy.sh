#!/bin/bash
# No script may PRINT a real identity, and this is the half that had no
# enforcement at all.
#
# ovation#6, plan 0.1 steps 5 and 6. The .gitignore says what may be committed
# and scripts/check-custody-not-staged.sh enforces it. The identity guard says
# what may sit in a file and enforces that. Nothing said what may be PRINTED,
# and printed output reaches agent transcripts, terminal scrollback and the end
# of turn review by a route no file scanner inspects (L222). From there it goes
# wherever somebody pastes it.
#
# That is not hypothetical. On 2026-09-06 a full screen capture taken during
# this project's own work put roughly twenty real client names and their email
# addresses into a transcript in one action, and every file scanner in this
# repository was green throughout, correctly, because nothing had been written
# to a file.
#
# WHAT THIS DOES. It seeds a throwaway export carrying FABRICATED names in every
# field the guard derives identities from, points each check script at that
# fixture through the script's own seams, and asserts that none of those names
# appears in what the script prints. Counts, paths, ids and field names are
# fine. A display name, an address or a subject line is not.
#
# THE NEEDLES COME FROM THE GUARD'S OWN DERIVATION, imported rather than
# rewritten. A second copy of that logic would be a second definition of what
# counts as an identity, and it would drift in the flattering direction (L70,
# L107). Teaching the guard a new field therefore extends this suite's coverage
# on its own, with nobody having to remember.
#
# NOTHING HERE TOUCHES LIVE DATA. Every seam is pointed at a disposable fixture,
# and the fabricated names exist so that a leak in a test is a leak of nothing
# (L2, L155).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "output privacy tests" 195

require_target "scripts/check-identity-leaks.sh"
harness_temp_dir WORK

# ---------------------------------------------------------------------------
# The fixture. One fabricated identity in every field the guard reads.
# ---------------------------------------------------------------------------
CLIENT="Zzyzx Fictional Ensemble"
VENUE="Nowhere Concert Hall"
SHOOT="Winter Gala Of Nowhere"
DOMAIN="zzyzxfictional.example"

EXPORT="$WORK/export.json"
cat > "$EXPORT" <<JSON
{
  "version": 3,
  "clients": [
    {"id": "C1", "displayName": "$CLIENT",
     "email": "someone@$DOMAIN", "contractEmail": "contracts@$DOMAIN"}
  ],
  "venues": [{"id": "V1", "name": "$VENUE"}],
  "bookings": [
    {"id": "B1", "clientId": "C1", "clientDisplayName": "$CLIENT",
     "venueName": "$VENUE", "shootName": "$SHOOT",
     "startDate": "2026-10-25", "endDate": "2026-10-25"}
  ]
}
JSON

# Derived by the GUARD, not by this file. One needle per line.
NEEDLE_FILE="$WORK/needles.txt"
python3 -B - "$EXPORT" "$NEEDLE_FILE" <<'PY'
import importlib.util, sys
from importlib.machinery import SourceFileLoader
loader = SourceFileLoader("guard", "scripts/check-identity-leaks.sh")
spec = importlib.util.spec_from_loader("guard", loader)
guard = importlib.util.module_from_spec(spec)
loader.exec_module(guard)
problems = []
needles = guard.needles_from_export(sys.argv[1], "the fixture", problems)
needles = {n for n in needles if n.strip().lower() not in guard.PLACEHOLDERS}
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    for n in sorted(needles):
        fh.write(n + "\n")
sys.exit(1 if problems else 0)
PY
NEEDLE_COUNT="$(wc -l < "$NEEDLE_FILE" | tr -d ' ')"

# A run whose needle set is empty examines everything and finds nothing, which is
# indistinguishable from a clean tree (L98). So the set is asserted before it is
# used for anything.
check "the guard derives needles from the fixture at all" \
    "$([ "${NEEDLE_COUNT:-0}" -ge 5 ] && echo enough || echo "only ${NEEDLE_COUNT:-0}")" "enough"
check "and it reaches the venue, which only the venues list carries" \
    "$(grep -cxF "$VENUE" "$NEEDLE_FILE")" "1"
check "and the mail domain, which is derived rather than read" \
    "$(grep -cxF "$DOMAIN" "$NEEDLE_FILE")" "1"

# Does this text contain any derived identity? Word boundaries are NOT applied
# here, deliberately: this asks whether the name appears at all, in any form,
# and a looser question is the right one when the answer must be zero.
leaks_in() {
    local text="$1" n
    while IFS= read -r n; do
        [ -n "$n" ] || continue
        if grep -qiF -- "$n" <<< "$text"; then
            printf '%s' "LEAKED"
            return
        fi
    done < "$NEEDLE_FILE"
    printf '%s' "clean"
}

# ---------------------------------------------------------------------------
# SEEN TO FAIL FIRST (L1). A guard only ever seen to pass has not been seen to
# work, and the whole of this suite rests on leaks_in actually detecting one.
# ---------------------------------------------------------------------------
check "a script that prints a derived identity is caught" \
    "$(leaks_in "REFUSED: the booking for $CLIENT could not be read")" "LEAKED"
check "and one that prints a venue is caught" \
    "$(leaks_in "3 records, one at $VENUE")" "LEAKED"
check "while counts, ids and field names are not" \
    "$(leaks_in "PASS: 3 record(s), fields committedAt booking client, id B1")" "clean"

# ---------------------------------------------------------------------------
# EVERY check script, run so that it actually REPORTS something. A script that
# printed nothing would pass this suite while proving nothing about the branch
# that speaks (L98), so each is driven into a path that produces output.
# ---------------------------------------------------------------------------

# 1. The identity guard, driven into its REFUSED branch, which is the only one
#    that names the files it found and is therefore the one that could leak.
TREE="$WORK/tree"; mkdir -p "$TREE"
printf 'a file mentioning %s and %s\n' "$CLIENT" "$VENUE" > "$TREE/notes.md"
# EVERY SOURCE IS A FIXTURE (ovation#278). This run used to set three of the
# guard's five, so the store and the booking queue fell back to Dan's live ones
# on every push. The check at the end of this file refuses any guard run in any
# suite that leaves one unset.
# An empty fingerprint file: zero fingerprints is a valid state, and this run is
# about the identity branch rather than the fingerprint one.
: > "$WORK/fingerprints-none.txt"
OUT_GUARD="$(OVATION_GUARD_EXPORT="$EXPORT" \
    OVATION_GUARD_CUSTODY_DIR="$WORK/no-custody" \
    OVATION_GUARD_STORE="$WORK/no-store/Ovation.store" \
    OVATION_GUARD_QUEUE_DIR="$WORK/no-queue" \
    OVATION_GUARD_FINGERPRINTS="$WORK/fingerprints-none.txt" \
    OVATION_GUARD_CUSTODY_NOTE="$WORK/no-custody-note.md" \
    OVATION_GUARD_SCAN_ROOT="$TREE" \
    ./scripts/check-identity-leaks.sh 2>&1)"
check "the identity guard found the planted identity, so its reporting branch ran" \
    "$(printf '%s' "$OUT_GUARD" | grep -c 'REFUSED')" "1"
check "and the identity guard prints no identity" "$(leaks_in "$OUT_GUARD")" "clean"

# 1a. THE SAME GUARD, READING WHAT A PUSH ADDS (ovation#1275). It names a commit
#     and the part of it that holds an identity, and every part it can name is
#     planted here at once: a file, a message, the name of a folder a commit
#     adds, a file in that folder whose path is withheld, an author line, the
#     branch the push writes and the message of a tag it writes.
#     The folder is clean by the last commit, so everything this run reports
#     comes from the branch that reads commits. No case pushes: the guard is
#     handed the lines git would hand the gate.
PUSHED="$WORK/pushed"; mkdir -p "$PUSHED"
# The shoot's name as a branch would carry it: lower case, a hyphen for a space.
PUSHED_BRANCH="$(printf '%s' "$SHOOT" | tr 'A-Z ' 'a-z-')"
(
    cd "$PUSHED" && git init -q -b main && git config user.email builder@fixture.invalid \
    && git config user.name "Fixture Builder" \
    && printf 'ordinary\n' > a.txt && git add a.txt && git commit -qm start \
    && git tag -a v1 -m "the first cut for $SHOOT" \
    && printf 'a file mentioning %s\n' "$CLIENT" > notes.md && git add notes.md \
    && git commit -qm "notes for $VENUE" \
    && mkdir "$VENUE" && printf 'a plan for %s\n' "$CLIENT" > "$VENUE/plan.md" && git add "$VENUE" \
    && git commit -qm "add a plan" \
    && git commit -q --allow-empty --author="$CLIENT <someone@$DOMAIN>" -m "ordinary work" \
    && printf 'a file mentioning a client\n' > notes.md && git add notes.md && git rm -rq "$VENUE" \
    && git commit -qm "correct the notes"
) >/dev/null 2>&1
PUSHED_START="$(git -C "$PUSHED" rev-list --max-parents=0 HEAD)"
PUSHED_LINES="refs/heads/main $(git -C "$PUSHED" rev-parse HEAD) refs/heads/$PUSHED_BRANCH $PUSHED_START
refs/tags/v1 $(git -C "$PUSHED" rev-parse v1) refs/tags/v1 0000000000000000000000000000000000000000"
OUT_PUSHED="$(OVATION_GUARD_EXPORT="$EXPORT" \
    OVATION_GUARD_CUSTODY_DIR="$WORK/no-custody" \
    OVATION_GUARD_STORE="$WORK/no-store/Ovation.store" \
    OVATION_GUARD_QUEUE_DIR="$WORK/no-queue" \
    OVATION_GUARD_FINGERPRINTS="$WORK/fingerprints-none.txt" \
    OVATION_GUARD_CUSTODY_NOTE="$WORK/no-custody-note.md" \
    OVATION_GUARD_SCAN_ROOT="$PUSHED" \
    OVATION_PUSH_REMOTE="$WORK/no-remote.git" \
    OVATION_PUSH_LINES="$PUSHED_LINES" \
    ./scripts/check-identity-leaks.sh 2>&1)"
pushed_part() { printf '%s' "$OUT_PUSHED" | grep -c -- "$1"; }
check "the identity guard found an identity in a pushed file, a message, a folder's name, a file it does not name, an author line, a branch name and a tag's message" \
    "$(pushed_part "commit [0-9a-f]\{12\}  notes.md"):$(pushed_part "commit [0-9a-f]\{12\}  its message"):$(pushed_part "commit [0-9a-f]\{12\}  the name of a file or folder it adds"):$(pushed_part "commit [0-9a-f]\{12\}  a file whose own name is not printed here"):$(pushed_part "commit [0-9a-f]\{12\}  its author or committer line"):$(pushed_part 'the name of the branch or tag this push writes'):$(pushed_part 'the message or tagger line of the tag this push writes')" "1:1:1:1:1:1:1"
# The branch is asked for in its own spelling too: the question above looks for
# a name as the export writes it, which a hyphenated branch never is.
check "and the identity guard prints no identity for what a push adds, the branch as written included" \
    "$(leaks_in "$OUT_PUSHED"):$(printf '%s' "$OUT_PUSHED" | grep -ciF -- "$PUSHED_BRANCH")" "clean:0"

# 1b. THE EMBEDDED INVOICE PAGE CHECK (ovation#167). It reads the invoice PDF
#     design, whose fixtures carry client, venue and shoot names, and it reports
#     drift. The planted names sit in the design's page builder, which is what
#     reaches the drift branch, so the case prints from the one branch that could
#     carry them.
EMBED="$WORK/embedded-design"; mkdir -p "$EMBED"
cp docs/design/invoice-pdf.html docs/design/review-send.html "$EMBED/"
python3 - "$EMBED/invoice-pdf.html" "$CLIENT" "$VENUE" <<'PYEMBED'
import sys
path, client, venue = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
old = 'settled ? "Paid in full" : "Amount due"'
assert old in text, "the planted change matched nothing, so this case tests nothing"
open(path, "w", encoding="utf-8").write(text.replace(old, '"Due to %s at %s"' % (client, venue), 1))
PYEMBED
OUT_EMBED="$(OVATION_DESIGN_ROOT="$EMBED" ./scripts/check-design-embedded-page.sh 2>&1)"
check "the embedded page check reached its drift branch over a design carrying names" \
    "$(printf '%s' "$OUT_EMBED" | grep -c '^DRIFTED:')" "1"
check "and the embedded page check prints no identity" "$(leaks_in "$OUT_EMBED")" "clean"

# 2. The booking queue reader, in both the branch that passes and the branch
#    that names a bad record.
QUEUE="$WORK/queue"; mkdir -p "$QUEUE"
cat > "$QUEUE/B1D4F0E2-8C3A-4F1B-9E77-0A2C6D5E4F31.json" <<JSON
{"version": 3, "committedAt": "2026-09-06T15:00:00Z",
 "booking": {"id": "B1", "clientDisplayName": "$CLIENT", "venueName": "$VENUE",
             "shootName": "$SHOOT"},
 "client": {"id": "C1", "displayName": "$CLIENT", "email": "someone@$DOMAIN"}}
JSON
check "the queue reader prints no identity when it passes" \
    "$(leaks_in "$(OVATION_BOOKING_QUEUE="$QUEUE" ./scripts/check-booking-queue.sh 2>&1)")" "clean"
printf 'not json\n' > "$QUEUE/7A2E9C10-4B6D-4E88-A3F5-C1094D7E2B60.json"
check "and none when it refuses a record it cannot read" \
    "$(leaks_in "$(OVATION_BOOKING_QUEUE="$QUEUE" ./scripts/check-booking-queue.sh 2>&1)")" "clean"

# 3. The sibling install verdict, which reads the export directly.
REPO="$WORK/repo"; git init -q "$REPO" 2>/dev/null
git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty --no-verify -m first
GATE="$(git -C "$REPO" rev-parse HEAD)"
printf '{"commit":"%s","provenance":"main"}\n' "$GATE" > "$WORK/installed.json"
check "the sibling verdict prints no identity when it passes" \
    "$(leaks_in "$(OVATION_OVERTURE_BUILD_RECORD="$WORK/installed.json" \
        OVATION_OVERTURE_REPO="$REPO" OVATION_DOWNBEAT_EXPORT="$EXPORT" \
        OVATION_OVERTURE_GATE_COMMIT="$GATE" ./scripts/check-sibling-installs.sh 2>&1)")" "clean"

# 4. The custody staging check, run inside a throwaway repository.
CUSTODY_REPO="$WORK/custodyrepo"; mkdir -p "$CUSTODY_REPO/.receipt-samples"
git init -q "$CUSTODY_REPO" 2>/dev/null
cp "$EXPORT" "$CUSTODY_REPO/.receipt-samples/export.json"
check "the custody check prints no identity" \
    "$(leaks_in "$( cd "$CUSTODY_REPO" && OVATION_CUSTODY_PATHS=".receipt-samples" \
        "$OLDPWD/scripts/check-custody-not-staged.sh" 2>&1)")" "clean"

# 4b. The hooks path check (ovation#430), which prints a configured path.
check "the hooks path check prints no identity" \
    "$(leaks_in "$( cd "$CUSTODY_REPO" && git config core.hooksPath "$CUSTODY_REPO/scripts/git-hooks" \
        && "$OLDPWD/scripts/check-hooks-path.sh" 2>&1)")" "clean"

# 4c. The writers check (ovation#441), which prints type names and issue numbers.
check "the writers check prints no identity" \
    "$(leaks_in "$(./scripts/check-writers-wired.sh 2>&1)")" "clean"
check "the check of how scripts read Swift prints script names and reasons, and no identity" \
    "$(leaks_in "$(./scripts/check-swift-read-as-code.sh 2>&1)")" "clean"

# 4c2. The durable records check (ovation#368), which prints script paths, line
#      numbers and the reasons in its exemptions list.
check "the durable records check prints no identity" \
    "$(leaks_in "$(./scripts/check-durable-records.sh 2>&1)")" "clean"

# 4d. The two GitHub checks (ovation#350, ovation#387), driven by a stand in for gh
#     that answers the way GitHub does, so they print what they would in CI.
PRIV_GH="$WORK/priv-gh"
cat > "$PRIV_GH" <<'SH'
#!/bin/bash
case "$1 $2" in
  "pr view") echo CONFLICTING ;;
  "pr list") echo 7 ;;
  "run list") echo 2026-09-23T11:50:19Z ;;
  "pr comment") echo commented ;;
  *) echo active ;;
esac
SH
chmod +x "$PRIV_GH"
check "the mergeable check prints no identity" \
    "$(leaks_in "$(OVATION_GH="$PRIV_GH" OVATION_SLEEP=true ./scripts/check-pr-mergeable.sh 7 2>&1)")" "clean"
check "the scheduled runs check prints no identity" \
    "$(leaks_in "$(OVATION_GH="$PRIV_GH" OVATION_NOW=1790000000 ./scripts/check-scheduled-runs.sh 2>&1)")" "clean"

# 5. The ported artifact check, which reads source files rather than data.
check "the ported artifact check prints no identity" \
    "$(leaks_in "$(OVATION_PORT_SCAN_ROOT="$TREE" ./scripts/check-ported-artifacts.sh 2>&1)")" "clean"

# 6. The preconditions entry point, which RELAYS other checks' output indented
#    under their names. A relay is worth covering in its own right: it can leak
#    something none of the scripts it runs would have leaked on their own, and it
#    is the one a person actually invokes, so its output is the one that reaches
#    a transcript. The seams below are inherited by the checks it launches.
check "the preconditions entry point prints no identity when a check passes" \
    "$(leaks_in "$(OVATION_PRECONDITION_CHECKS="$PWD/scripts/check-booking-queue.sh" \
        OVATION_BOOKING_QUEUE="$QUEUE" ./scripts/check-preconditions.sh 2>&1)")" "clean"

# 7. The custody verifier. Its whole job is to touch files whose CONTENTS are
#    the most sensitive on this disk, so the assertion that it never opens one
#    for anything but hashing is the point rather than a formality.
CUSTODY_FILE="$WORK/recorded.json"
cp "$EXPORT" "$CUSTODY_FILE"
NOTE="$WORK/note.md"
{
    printf '# Custody records\n\n'
    printf '## recorded.json\n\n| Field | Value |\n| --- | --- |\n'
    printf '| Path | `%s` |\n' "$CUSTODY_FILE"
    printf '| SHA-256 | `%s` |\n' "$(shasum -a 256 "$CUSTODY_FILE" | cut -d' ' -f1)"
} > "$NOTE"
check "the custody verifier prints no identity when a file verifies" \
    "$(leaks_in "$(OVATION_CUSTODY_NOTE="$NOTE" ./scripts/check-custody-files.sh 2>&1)")" "clean"
printf 'changed\n' >> "$CUSTODY_FILE"
check "and none when it reports a hash mismatch" \
    "$(leaks_in "$(OVATION_CUSTODY_NOTE="$NOTE" ./scripts/check-custody-files.sh 2>&1)")" "clean"

MONEY_ROOT="$WORK/money-sources"
mkdir -p "$MONEY_ROOT"
cat > "$MONEY_ROOT/Pricing.swift" <<SWIFT
// The rate agreed with $CLIENT for the $SHOOT at $VENUE.
struct Pricing {
    let rate: Double
}
SWIFT
construct_guard() {
    OVATION_CONSTRUCT_SCAN_ROOT="$MONEY_ROOT" OVATION_CONSTRUCT_ALLOWLIST="" ./scripts/check-forbidden-constructs.sh 2>&1
}
MONEY_SAID="$(construct_guard)"; MONEY_ST=$?
check "the construct guard reaches the forbidden type and refuses it" "$MONEY_ST" "1" "$MONEY_SAID"
check "and names the file and the line it is on, so what it printed is about the finding" \
    "$(grep -cF 'Pricing.swift:3: Double' <<< "$MONEY_SAID")" "1" "$MONEY_SAID"
check "the construct guard prints no identity when it finds a forbidden type" "$(leaks_in "$MONEY_SAID")" "clean"
printf 'struct Pricing {\n    let rateInCents: Int64\n}\n' > "$MONEY_ROOT/Pricing.swift"
MONEY_SAID="$(construct_guard)"; MONEY_ST=$?
check "the construct guard reads clean sources to the end and passes them" "$MONEY_ST" "0" "$MONEY_SAID"
check "and none when the sources are clean" "$(leaks_in "$MONEY_SAID")" "clean"

WORDS_REPO="$WORK/words-repo"
mkdir -p "$WORDS_REPO"
( cd "$WORDS_REPO" && git init -q -b main && git config user.email builder@fixture.invalid \
  && git config user.name "Fixture Builder" && git commit -q --allow-empty -m start \
  && git commit -q --allow-empty -m "Tidy the gate" \
        -m "This does not close #12, which $CLIENT still waits on at $VENUE." ) >/dev/null 2>&1
closing_words() {
    OVATION_REPO_ROOT="$WORDS_REPO" OVATION_PUSH_REMOTE=origin \
        OVATION_PUSH_LINES="refs/heads/main $(git -C "$WORDS_REPO" rev-parse HEAD) refs/heads/main $(git -C "$WORDS_REPO" rev-parse HEAD~1)" \
        ./scripts/check-push-closing-keywords.sh 2>&1
}
WORDS_SAID="$(closing_words)"; WORDS_ST=$?
check "the push closing words check reaches the sentence that names a client and refuses it" "$WORDS_ST" "1" "$WORDS_SAID"
check "and prints no identity from the message it refuses" "$(leaks_in "$WORDS_SAID")" "clean"

# ---------------------------------------------------------------------------
# The motion owner guard (ovation#124). It walks Swift sources and prints paths,
# line numbers and construct names. A comment beside an animation is as good a
# place for a client's name as any other, so the line itself must never travel
# out with the refusal.
# ---------------------------------------------------------------------------
MOTION_ROOT="$WORK/motion-sources"
mkdir -p "$MOTION_ROOT/Roster" "$MOTION_ROOT/App"
cat > "$MOTION_ROOT/Roster/OvationMotion.swift" <<'SWIFT'
enum OvationMotion {
    static func animation(_ kind: Kind, reduceMotion: Bool) -> Animation? { nil }
}
SWIFT
cat > "$MOTION_ROOT/App/Screen.swift" <<SWIFT
// The pane $CLIENT opens for the $SHOOT at $VENUE.
func open() {
    withAnimation(.easeInOut) { showing = true }
}
SWIFT
check "the motion owner guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_MOTION_SCAN_ROOT="$MOTION_ROOT" ./scripts/check-motion-owner.sh 2>&1)")" \
    "clean"
check "and that refusal really did name the construct, so the case reached the line that prints" \
    "$(OVATION_MOTION_SCAN_ROOT="$MOTION_ROOT" ./scripts/check-motion-owner.sh 2>&1 \
        | grep -c 'App/Screen.swift:3: withAnimation')" "1"
printf 'struct Screen: View {\n    var body: some View { list.ovationMotion(.slide, value: open) }\n}\n' \
    > "$MOTION_ROOT/App/Screen.swift"
check "and none when every screen goes through the component" \
    "$(leaks_in "$(OVATION_MOTION_SCAN_ROOT="$MOTION_ROOT" ./scripts/check-motion-owner.sh 2>&1)")" \
    "clean"

# ---------------------------------------------------------------------------
# The isolation floor check. It walks Swift sources and prints paths, line
# numbers and resolver names. A comment on a resolver line is exactly where a
# client name would sit, so it must never print the line itself.
# ---------------------------------------------------------------------------
FLOOR_ROOT="$WORK/floor-sources"
mkdir -p "$FLOOR_ROOT/App"
cat > "$FLOOR_ROOT/Store.swift" <<SWIFT
enum Store {
    // Where the $CLIENT booking for the $SHOOT at $VENUE is kept.
    static func liveStoreURL() -> URL? { nil }
}
SWIFT
printf 'enum LiveDataFloor { static let entries: [Entry] = [] }\n' \
    > "$FLOOR_ROOT/App/LiveDataFloor.swift"
check "the isolation floor check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_FLOOR_SCAN_ROOT="$FLOOR_ROOT" \
        OVATION_FLOOR_REGISTER="$FLOOR_ROOT/App/LiveDataFloor.swift" \
        ./scripts/check-isolation-floor.sh 2>&1)")" "clean"
printf 'enum LiveDataFloor { static let entries = [Entry(name: "liveStoreURL")] }\n' \
    > "$FLOOR_ROOT/App/LiveDataFloor.swift"
check "and none when every resolver is registered" \
    "$(leaks_in "$(OVATION_FLOOR_SCAN_ROOT="$FLOOR_ROOT" \
        OVATION_FLOOR_REGISTER="$FLOOR_ROOT/App/LiveDataFloor.swift" \
        ./scripts/check-isolation-floor.sh 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The schema registration check. It prints TYPE NAMES and paths relative to the
# scan root, so a client name sitting in a model's source, which is exactly where
# one would sit, must not travel out with the refusal.
# ---------------------------------------------------------------------------
SCHEMA_ROOT="$WORK/schema-sources"
mkdir -p "$SCHEMA_ROOT/Persistence"
cat > "$SCHEMA_ROOT/Invoice.swift" <<SWIFT
@Model
final class Invoice {
    var client: String = "$CLIENT"
    var venue: String = "$VENUE"
}
SWIFT
printf 'enum OvationSchema { static let models: [any PersistentModel.Type] = [] }\n' \
    > "$SCHEMA_ROOT/Persistence/OvationSchema.swift"
check "the schema check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_SCHEMA_SCAN_ROOT="$SCHEMA_ROOT" \
        OVATION_SCHEMA_FILE="$SCHEMA_ROOT/Persistence/OvationSchema.swift" \
        ./scripts/check-schema-registered.sh 2>&1)")" "clean"
printf 'enum OvationSchema { static let models = [Invoice.self] }\n' \
    > "$SCHEMA_ROOT/Persistence/OvationSchema.swift"
check "and none when every model is registered" \
    "$(leaks_in "$(OVATION_SCHEMA_SCAN_ROOT="$SCHEMA_ROOT" \
        OVATION_SCHEMA_FILE="$SCHEMA_ROOT/Persistence/OvationSchema.swift" \
        ./scripts/check-schema-registered.sh 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The migration stage guard. It prints TYPE NAMES from the schema file and
# nothing else, so a client name sitting in a comment in that file must not
# reach the output, on the refusing path or the passing one.
# ---------------------------------------------------------------------------
STAGES_FILE="$WORK/stages.swift"
cat > "$STAGES_FILE" <<SWIFT
// A note about $CLIENT at $VENUE, which has no business in any output.
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self]
    }
    static var stages: [MigrationStage] { [] }
}
SWIFT
check "the migration stage guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_SCHEMA_FILE="$STAGES_FILE" \
        ./scripts/check-migration-stages.sh 2>&1)")" "clean"
cat > "$STAGES_FILE" <<SWIFT
// A note about $CLIENT at $VENUE, which has no business in any output.
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [OvationSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
SWIFT
check "and none when the versions and stages are in step" \
    "$(leaks_in "$(OVATION_SCHEMA_FILE="$STAGES_FILE" \
        ./scripts/check-migration-stages.sh 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The design self containment guard. It prints the FILE, the LINE and the name
# of the construct, never the line itself, so a client name sitting in a design
# file beside a forbidden reference must not reach the output.
# ---------------------------------------------------------------------------
DESIGN_ROOT="$WORK/design"
mkdir -p "$DESIGN_ROOT"
cat > "$DESIGN_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Archivo">
HTML
check "the design self containment guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$DESIGN_ROOT" \
        ./scripts/check-design-self-contained.sh 2>&1)")" "clean"
cat > "$DESIGN_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
HTML
check "and none when the record is self contained" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$DESIGN_ROOT" \
        ./scripts/check-design-self-contained.sh 2>&1)")" "clean"

# The settled design guard (ovation#928) names a refused decision by its id and
# never its text, because a decision quotes the screen. The fixture puts a client
# and a venue in an unowned decision's text. It judges with its vendored copies,
# so this reaches the refusal on every runner, and a skill folder whose copy
# differs makes it refuse on the copies instead, which must be as clean.
SETTLED_ROOT="$WORK/settled"
mkdir -p "$SETTLED_ROOT"
cat > "$SETTLED_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<script type="application/json" id="decision-map">{"decisions": [{"id": "D1", "decision": "$CLIENT at $VENUE"}]}</script>
HTML
check "the settled design guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_SETTLED_ROOT="$SETTLED_ROOT" \
        ./scripts/check-settled-designs.sh 2>&1)")" "clean"
mkdir -p "$WORK/moved-skill"
echo "# $CLIENT at $VENUE" > "$WORK/moved-skill/design_file.py"
check "and none when a vendored copy is behind the skill" \
    "$(leaks_in "$(OVATION_SETTLED_ROOT="$SETTLED_ROOT" OVATION_DESIGN_ROUNDS="$WORK/moved-skill" \
        ./scripts/check-settled-designs.sh 2>&1)")" "clean"

# The rule inlining guard reads a record of the same shape, and an earlier
# version of it QUOTED A LINE OF THE RULE back to say where the copy stopped
# matching, which is the one thing here that would print file CONTENT rather than
# a filename. So the fixture puts a client and a venue INSIDE the rule as well as
# inside the design file, and the guard now names the line number instead.
#
# ITS OWN ROOT, rather than the one above with a rules/ folder added and taken
# away again. The harness owns every removal in this suite (ovation#19), so a
# fixture that needs a different shape gets a different directory.
RULES_ROOT="$WORK/design-with-rules"
mkdir -p "$RULES_ROOT/rules"
cat > "$RULES_ROOT/rules/duration.js" <<JS
function who() {
  return "$CLIENT at $VENUE";
}
JS
cat > "$RULES_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<script>
function who() {
  return "somebody else entirely";
}
</script>
HTML
check "the rule inlining guard prints no identity when a copy has drifted" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$RULES_ROOT" \
        ./scripts/check-design-rules-inline.sh 2>&1)")" "clean"
check "and none when it cannot compare anything at all" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$RULES_ROOT/nowhere" \
        ./scripts/check-design-rules-inline.sh 2>&1)")" "clean"

# THE MEASUREMENT MARKING GUARD (ovation#201). It reads the design record's PROSE,
# which is where a client name would sit, and it QUOTES back the inside of a
# marking it could not read. So the fixture puts an identity in the prose, in the
# marking itself, and in the paragraph whose unmarked numbers get counted, which
# are the three places anything it prints could come from.
MARKS_ROOT="$WORK/design-with-markings"
mkdir -p "$MARKS_ROOT/lib"
printf '# A fixture inventory.\ncheck-nothing.sh\tgated\tA repo wide guard.\n' \
    > "$MARKS_ROOT/lib/script-roles.tsv"
cat > "$MARKS_ROOT/README.md" <<MD
# The design record

The band for $CLIENT at $VENUE was 318px wide, \`measured $CLIENT\`.

$SHOOT drew 12 rows at 1246px and nothing behind it.
MD
check "the measurement marking guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$MARKS_ROOT" OVATION_SCRIPTS_ROOT="$MARKS_ROOT" \
        ./scripts/check-design-measurements-marked.sh 2>&1)")" "clean"
check "and that refusal really did reach the line that quotes a marking" \
    "$(OVATION_DESIGN_ROOT="$MARKS_ROOT" OVATION_SCRIPTS_ROOT="$MARKS_ROOT" \
        ./scripts/check-design-measurements-marked.sh 2>&1 | grep -c 'UNREADABLE DATE line 3')" "1"
check "and none when it is only counting the numbers nothing marks" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$MARKS_ROOT" OVATION_SCRIPTS_ROOT="$MARKS_ROOT" \
        ./scripts/check-design-measurements-marked.sh 2>&1 | grep unmarked)")" "clean"

# The shell inlining guard (ovation#120) has the same three ways of speaking
# about a file it disagrees with, and one more the rules guard does not have: it
# repeats the file's OWN SENTENCE back when the file declares it carries no
# shell. A design file's prose is where a client name would sit, so the fixture
# puts one in the declaration as well as in the CSS and in the page.
SHELL_ROOT="$WORK/design-with-shell"
mkdir -p "$SHELL_ROOT/shell"
cat > "$SHELL_ROOT/shell/window.css" <<CSS
.win { content: "$CLIENT at $VENUE"; }
CSS
cat > "$SHELL_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<style>
.win { content: "somebody else entirely"; }
</style>
HTML
check "the shell inlining guard prints no identity when a copy has drifted" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$SHELL_ROOT" \
        ./scripts/check-design-shell-inline.sh 2>&1)")" "clean"
cat > "$SHELL_ROOT/invoice-list.html" <<HTML
<style>
/* NOT SHELLED: window.css, this page is for $CLIENT at $VENUE and draws no window. */
.unrelated { color: red; }
</style>
HTML
check "and none when it repeats a file's own reason for carrying no shell" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$SHELL_ROOT" \
        ./scripts/check-design-shell-inline.sh 2>&1)")" "clean"
check "and none when it cannot compare anything at all either" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$SHELL_ROOT/nowhere" \
        ./scripts/check-design-shell-inline.sh 2>&1)")" "clean"

# The dead rule guard, ovation#166. It names a SELECTOR and the classes in it,
# both of which are things we wrote in a stylesheet, and never the element's
# text, which is where a client name would sit. The fixture puts a name in the
# page's prose, in a class attribute and in a declaration, because the check
# reads all three and prints from none of them.
DEAD_ROOT="$WORK/design-dead"
mkdir -p "$DEAD_ROOT"
cat > "$DEAD_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<style>
.gone { content: "$CLIENT at $VENUE"; }
.here { color: #111; }
</style>
<div class="here">$CLIENT at $VENUE</div>
HTML
check "the dead rule guard prints no identity when it refuses a rule" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$DEAD_ROOT" \
        python3 ./scripts/check-design-dead-rules.sh 2>&1)")" "clean"
cat > "$DEAD_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<style>
.here { color: #111; }
</style>
<div class="here">x</div>
HTML
check "and none on the clean run either" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$DEAD_ROOT" \
        python3 ./scripts/check-design-dead-rules.sh 2>&1)")" "clean"
check "and none when it cannot measure at all" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$DEAD_ROOT/nowhere" \
        python3 ./scripts/check-design-dead-rules.sh 2>&1)")" "clean"

# The shared component guard, ovation#149. It names a CLASS and a file, both of
# which are things we wrote, and never any element's text. The fixture puts a
# name in the page's prose and in a class attribute.
COMPONENT_ROOT="$WORK/design-components"
mkdir -p "$COMPONENT_ROOT"
cat > "$COMPONENT_ROOT/invoice-list.html" <<HTML
<h1>$CLIENT at $VENUE</h1>
<style>
.choicelist { position: absolute; }
.choicelist button { display: block; }
</style>
<div class="choicelist">$CLIENT at $VENUE</div>
HTML
check "the shared component guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$COMPONENT_ROOT" \
        python3 ./scripts/check-design-shared-components.sh 2>&1)")" "clean"
check "and none when it cannot measure" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$COMPONENT_ROOT/nowhere" \
        python3 ./scripts/check-design-shared-components.sh 2>&1)")" "clean"

# The design record's open list, ovation#172. It prints issue numbers and line
# numbers, and never the sentence, which is prose and is where a client or a
# venue would be named. The fixture puts one in the section it reads.
OPENLIST="$WORK/design-openlist"
mkdir -p "$OPENLIST"
cat > "$OPENLIST/README.md" <<MD
# The design record

## What is still open

The screen for $CLIENT at $VENUE is ovation#100 and ovation#101.
MD
cat > "$WORK/openlist-reader.sh" <<'SH'
#!/bin/bash
  [ "$1" = "100" ] && { printf 'OPEN'; exit 0; }
  printf 'CLOSED'
SH
chmod +x "$WORK/openlist-reader.sh"
check "the design record status check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$OPENLIST" \
        OVATION_ISSUE_STATE_COMMAND="bash $WORK/openlist-reader.sh {n}" \
        OVATION_DECISION_LIST_COMMAND="echo 102" \
        python3 ./scripts/check-design-record-open.sh 2>&1)")" "clean"
check "and none when it cannot measure" \
    "$(leaks_in "$(OVATION_DESIGN_ROOT="$OPENLIST/nowhere" \
        OVATION_DECISION_LIST_COMMAND="echo 102" \
        python3 ./scripts/check-design-record-open.sh 2>&1)")" "clean"

# The plan issue mapping, ovation#180. Issue titles and bodies are where a
# client's name would sit, and it prints only numbers and the plan's own
# milestone names, so an issue carrying one is fed in and must not come out.
PLANMAP="$WORK/planmap"
mkdir -p "$PLANMAP"
printf '## Phase 4, expenses\n\nMilestone: `Expenses`.\n\n### 4.1 Slice\n' > "$PLANMAP/plan.md"
printf 'open\tExpenses\n' > "$PLANMAP/milestones.tsv"
printf '[{"number":5,"state":"OPEN","title":"Invoice %s","body":"At %s, plan 4.1.","milestone":{"title":"Expenses"}},{"number":6,"state":"OPEN","title":"%s","body":"%s again","milestone":{"title":"Expenses"}}]' \
    "$CLIENT" "$VENUE" "$CLIENT" "$VENUE" > "$PLANMAP/issues.json"
PLANMAP_SAID="$(OVATION_PLAN="$PLANMAP/plan.md" \
    OVATION_PLAN_ISSUES_COMMAND="cat $PLANMAP/issues.json" \
    OVATION_PLAN_MILESTONES_COMMAND="cat $PLANMAP/milestones.tsv" \
    ./scripts/check-plan-issues.sh 2>&1)"
check "the plan issue mapping prints no identity when it refuses" "$(leaks_in "$PLANMAP_SAID")" "clean"
check "and that refusal really did name the issue, so the case reached it" \
    "$(printf '%s' "$PLANMAP_SAID" | grep -c 'UNMAPPED   ovation#6')" "1"
check "and none when it cannot measure" \
    "$(leaks_in "$(OVATION_PLAN="$PLANMAP/plan.md" OVATION_PLAN_ISSUES_COMMAND="echo '$CLIENT'" \
        OVATION_PLAN_MILESTONES_COMMAND="cat $PLANMAP/milestones.tsv" \
        ./scripts/check-plan-issues.sh 2>&1)")" "clean"

# The flaky job count, ovation#493. A run's title is a commit message or a pull
# request title, where a client's name could sit; it prints the workflow's and
# the job's names from the public workflow files, and never a run's title.
FLAKY="$WORK/flaky"
mkdir -p "$FLAKY"
cat > "$FLAKY/gh" <<SH
#!/bin/bash
case "\$2" in
  *runs?created=*) printf '{"total_count":1,"workflow_runs":[{"id":7,"run_attempt":2,"workflow_id":1,"name":"CI","head_sha":"abcdef0123","display_title":"$CLIENT at $VENUE"}]}' ;;
  *attempts/1/*) printf '{"total_count":1,"jobs":[{"id":1,"name":"Shell","conclusion":"failure","display_title":"$CLIENT"}]}' ;;
  *) printf '{"total_count":1,"jobs":[{"id":2,"name":"Shell","conclusion":"success"}]}' ;;
esac
SH
chmod +x "$FLAKY/gh"
FLAKY_SAID="$(OVATION_GH="$FLAKY/gh" OVATION_FLAKY_TODAY=2026-09-29 ./scripts/check-flaky-jobs.sh 2>&1)"
check "the flaky job count prints no identity when it finds one" "$(leaks_in "$FLAKY_SAID")" "clean"
check "and that run really did find it, so the case reached the printing" \
    "$(printf '%s' "$FLAKY_SAID" | grep -c 'FLAKY  CI: Shell')" "1"
check "and none when it cannot measure" \
    "$(leaks_in "$(OVATION_GH="false" OVATION_FLAKY_TODAY=2026-09-29 ./scripts/check-flaky-jobs.sh 2>&1)")" "clean"

CI_STATE="$WORK/ci-state"; mkdir -p "$CI_STATE"
cat > "$CI_STATE/gh" <<SH
#!/bin/bash
case "\$*" in
  *commits/main*) printf '{"commit":{"message":"$CLIENT","committer":{"name":"$CLIENT","date":"2026-09-09T10:00:00Z"}}}' ;;
  "run list"*) printf '[{"databaseId":7,"status":"completed","conclusion":"failure","updatedAt":"2026-09-09T10:00:00Z","displayTitle":"$CLIENT at $VENUE"}]' ;;
esac
SH
chmod +x "$CI_STATE/gh"
CI_STATE_SAID="$(OVATION_GH="$CI_STATE/gh" ./scripts/read-ci-state.sh 2>&1)"
check "what CI last said is read and printed with no identity" "$(leaks_in "$CI_STATE_SAID")" "clean"
check "and it really was read, so the case reached the printing" \
    "$(printf '%s' "$CI_STATE_SAID" | grep -c '^newest_run=failure')" "1"
check "and none when GitHub did not answer" \
    "$(leaks_in "$(OVATION_GH="false" ./scripts/read-ci-state.sh 2>&1)")" "clean"

# The CI liveness watcher, ovation#155. It prints two instants, a grace period
# and a verdict, and it is in the set for the reason above rather than because
# anybody thought a date could name a client. The dates are fed in, so all three
# of its outcomes are reachable here.
check "the CI liveness watcher prints no identity when it passes" \
    "$(leaks_in "$(OVATION_CI_NOW=2026-09-09T12:00:00Z \
        OVATION_CI_LAST_SUCCESS=2026-09-09T11:00:00Z \
        OVATION_CI_LAST_COMMIT=2026-09-09T10:00:00Z \
        ./scripts/check-ci-liveness.sh 2>&1)")" "clean"
check "and none when it refuses" \
    "$(leaks_in "$(OVATION_CI_NOW=2026-09-09T12:00:00Z \
        OVATION_CI_LAST_SUCCESS=2026-09-01T11:00:00Z \
        OVATION_CI_LAST_COMMIT=2026-09-08T10:00:00Z \
        ./scripts/check-ci-liveness.sh 2>&1)")" "clean"
check "and none when it cannot measure" \
    "$(leaks_in "$(OVATION_CI_NOW=2026-09-09T12:00:00Z \
        ./scripts/check-ci-liveness.sh 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The live data bracket. It prints watched PATHS relative to Application
# Support, which are Ovation's own filenames, never a client's.
# ---------------------------------------------------------------------------
LIVE_ROOT="$WORK/live-support"
mkdir -p "$LIVE_ROOT/Ovation"
printf 'a receipt for %s\n' "$CLIENT" > "$LIVE_ROOT/Ovation/problems.jsonl"
# Both of the guard's machine seams are stubs, so this case never asks this Mac
# whether Ovation is open or when it was last launched (L284, ovation#591), and
# the change below is refused as a leak, the outcome that prints the most.
printf '#!/bin/bash\nexit 0\n' > "$WORK/live-no-processes"
printf '#!/bin/bash\nprintf "(null)"\n' > "$WORK/live-never-launched"
chmod +x "$WORK/live-no-processes" "$WORK/live-never-launched"
OVATION_LIVE_DATA_ROOT="$LIVE_ROOT" OVATION_LIVE_DATA_PROCESS_LIST="$WORK/live-no-processes" \
    OVATION_LIVE_DATA_LAST_USED="$WORK/live-never-launched" ./scripts/check-live-data-untouched.sh \
    snapshot "$WORK/live.json" >/dev/null 2>&1
printf 'and another for %s at %s\n' "$CLIENT" "$VENUE" >> "$LIVE_ROOT/Ovation/problems.jsonl"
check "the live data bracket prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_LIVE_DATA_ROOT="$LIVE_ROOT" \
        OVATION_LIVE_DATA_PROCESS_LIST="$WORK/live-no-processes" \
        OVATION_LIVE_DATA_LAST_USED="$WORK/live-never-launched" \
        ./scripts/check-live-data-untouched.sh compare "$WORK/live.json" 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The launch sequence wiring guard. It prints the PATH of the entry point and
# nothing from inside it, so a client name sitting in that file must not reach
# the output even when the guard refuses.
# ---------------------------------------------------------------------------
WIRED_ROOT="$WORK/wired"
mkdir -p "$WIRED_ROOT"
{
    printf '@main\n'
    printf 'struct OvationApp: App {\n'
    printf '    // A note about %s at %s, which has no business in any output.\n' "$CLIENT" "$VENUE"
    printf '    init() {}\n'
    printf '}\n'
} > "$WIRED_ROOT/OvationApp.swift"
check "the launch wiring guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_ENTRY_POINT="$WIRED_ROOT/OvationApp.swift" \
        ./scripts/check-launch-sequence-wired.sh 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The icon currency guard. It prints FILENAMES and PATHS, which the privacy floor
# permits, and never the content of anything. The fixture puts a client name
# where the guard would have to reach in order to leak it: inside the catalog, as
# a stray file's own bytes, on the path that NAMES a file no derivation produces.
# ---------------------------------------------------------------------------
ICON_WORK="$WORK/icon"
mkdir -p "$ICON_WORK/catalog"
python3 -c 'import sys
from PIL import Image
Image.new("RGB", (1254, 1254), (12, 34, 56)).save(sys.argv[1] + "/art.png")' \
    "$ICON_WORK" 2>/dev/null || true
printf 'a note about %s at %s\n' "$CLIENT" "$VENUE" > "$ICON_WORK/catalog/stray.txt"
check "the icon currency guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_ICON_SOURCE="$ICON_WORK/art.png" \
        OVATION_ICON_CATALOG="$ICON_WORK/catalog" \
        ./scripts/check-app-icon-current.sh 2>&1)")" "clean"
check "and none when it cannot measure at all" \
    "$(leaks_in "$(OVATION_ICON_SOURCE="$ICON_WORK/nowhere.png" \
        OVATION_ICON_CATALOG="$ICON_WORK/catalog" \
        ./scripts/check-app-icon-current.sh 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# The invoice history tool. It is the one script here that opens Dan's REAL
# records, so it is the one where a leak would be a real client rather than a
# fixture. It prints counts and shares only.
# ---------------------------------------------------------------------------
HISTORY="$WORK/history.csv"
cat > "$HISTORY" <<CSV
Invoice #,Invoice Status,Client Name,Item Name,Quantity,Line Subtotal,Discount Percentage,Tax 1 Amount,Date Issued
1101,Paid,$CLIENT,$VENUE,2,500,0,44.38,2026-01-04
1102,Sent,$CLIENT,$VENUE,1,250,0,22.19,2026-01-06
CSV
check "the invoice history tool prints no identity from a real export" \
    "$(leaks_in "$(./scripts/measure-invoice-history.py "$HISTORY" 2>&1)")" "clean"
printf 'Invoice #,Invoice Status,Client Name,Item Name,Quantity,Line Subtotal,Discount Percentage,Tax 1 Amount,Date Issued\n1103,Draft,%s,%s,1,250,0,0,2026-01-06\n' \
    "$CLIENT" "$VENUE" > "$HISTORY"
check "and none when it refuses because nothing was issued" \
    "$(leaks_in "$(./scripts/measure-invoice-history.py "$HISTORY" 2>&1)")" "clean"

# The photographed receipt probe, ovation#74. It reads Dan's real receipts and
# prints counts only. Reading needs Vision, which Linux does not have, so this
# drives the half that SPEAKS, the summary, from a results file whose every
# receipt field carries a name. The results are built by the probe's own
# interpretation of a fabricated reading rather than written out here, so a
# field the probe adds later is in the fixture without anybody remembering it
# (L41).
RECEIPT_RESULTS="$WORK/receipt-results.json"
python3 - "$RECEIPT_RESULTS" "$CLIENT" "$VENUE" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("probe", "scripts/measure-receipt-reads.py")
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)
out, client, venue = sys.argv[1:4]
def seen(text, x, y):
    return {"candidates": [{"text": text, "confidence": 1.0}, {"text": text + " 2", "confidence": 0.3}],
            "topLeft": [x, y + 0.05], "topRight": [x + 0.2, y + 0.05],
            "bottomLeft": [x, y], "bottomRight": [x + 0.2, y]}
raw = {"index": 1, "readable": True, "pixelWidth": 900, "pixelHeight": 900,
       "barcodes": [{"symbology": "VNBarcodeSymbologyQR", "payload": client}],
       "observations": [seen(client, 0.2, 0.9), seen("10/25/2026", 0.3, 0.8),
                        seen(venue, 0.05, 0.6), seen("41.00", 0.75, 0.6),
                        seen("TOTAL", 0.05, 0.5), seen("41.00", 0.75, 0.5)]}
receipt = probe.interpret(raw, client + ".png", "0")
assert receipt["vendor"]["value"] == client, "the fixture did not put the name where the vendor is read"
json.dump({"folder": "/" + venue, "reader": {"osVersion": "Version 26.6.2", "textRecognitionRevision": 3,
           "barcodeRevision": 4}, "receipts": [receipt]}, open(out, "w"))
PY
RECEIPT_OUT="$(./scripts/measure-receipt-reads.py --summarise "$RECEIPT_RESULTS" 2>&1)"
check "the receipt probe's summary really spoke, so the next check judges output" \
    "$(printf '%s\n' "$RECEIPT_OUT" | grep -c '^PILOT, n=1, NOT A VERDICT$')" "1"
check "and it prints no vendor, filename or line from a receipt" "$(leaks_in "$RECEIPT_OUT")" "clean"
mkdir -p "$WORK/receipts-none"
printf 'x' > "$WORK/receipts-none/.$CLIENT.png"
check "and none when it refuses an empty receipt folder" \
    "$(leaks_in "$(./scripts/measure-receipt-reads.py --folder "$WORK/receipts-none" --results "$WORK/receipt-out" 2>&1)")" "clean"

# The Downbeat export measurement, ovation#121. It opens the file that carries
# every real client, shoot, venue and hosting site name in plain text, and
# prints counts and shares only. The fixture puts a name in every field it
# reads, including the ones it groups by.
BOOKINGS="$WORK/bookings.json"
cat > "$BOOKINGS" <<JSON
{ "version": 3, "exportedAt": "2026-08-29T15:07:27Z", "blockedDates": [],
  "venues": [{"id": "v1", "name": "$VENUE"}],
  "bookings": [{"id": "b1", "clientDisplayName": "$CLIENT",
                "shootName": "$VENUE", "venueName": "$VENUE",
                "startsAt": "2026-10-25T19:00:00Z", "endsAt": "2026-10-25T20:00:00Z"}],
  "clients": [{"id": "c1", "displayName": "$CLIENT", "hostingSite": "$VENUE",
               "email": "$CLIENT", "contractEmail": "$VENUE",
               "specialBehaviors": ["$CLIENT"]}] }
JSON
BOOKINGS_SHA="$(shasum -a 256 "$BOOKINGS" | cut -d' ' -f1)"
check "the booking export measurement prints no identity when it measures" \
    "$(leaks_in "$(./scripts/measure-booking-export.py "$BOOKINGS" "$BOOKINGS_SHA" 2>&1)")" "clean"
check "and none when the hash does not match" \
    "$(leaks_in "$(./scripts/measure-booking-export.py "$BOOKINGS" \
        0000000000000000000000000000000000000000000000000000000000000000 2>&1)")" "clean"
# THE LIVE COMPARISON (ovation#216) reads a second file carrying every real
# client, and prints field names and differences. The live fixture differs from
# the snapshot in a name, a count and a field whose NAME is harmless and whose
# value is an identity, so every line the comparison can print is reached.
BOOKINGS_LIVE="$WORK/bookings-live.json"
cat > "$BOOKINGS_LIVE" <<JSON
{ "version": 3, "exportedAt": "2026-09-13T15:07:27Z", "blockedDates": [],
  "venues": [{"id": "v1", "name": "$VENUE", "notes": "$SHOOT"}],
  "bookings": [{"id": "b1", "clientDisplayName": "$CLIENT",
                "startsAt": "2026-10-25T19:00:00Z", "endsAt": "2026-10-25T20:00:00Z"},
               {"id": "b2", "clientDisplayName": "$CLIENT", "shootName": "$SHOOT",
                "startsAt": "2026-10-26T19:00:00Z", "endsAt": "2026-10-26T21:00:00Z"}],
  "clients": [{"id": "1D6F2C3A-0000-4000-8000-000000000001", "displayName": "$CLIENT",
               "email": "$CLIENT", "contractEmail": "$VENUE", "isTaxExempt": true,
               "hostingSite": "$VENUE", "specialBehaviors": ["$CLIENT"]}] }
JSON
LIVE_OUT="$(./scripts/measure-booking-export.py "$BOOKINGS" "$BOOKINGS_SHA" --live "$BOOKINGS_LIVE" 2>&1)"
check "and none when it compares the live export with the snapshot" "$(leaks_in "$LIVE_OUT")" "clean"
check "and it really did compare them, so the case reached every line that prints" \
    "$(printf '%s' "$LIVE_OUT" | grep -c 'figure(s) differ, and')" "1"
printf 'not json at all, it is about %s\n' "$CLIENT" > "$BOOKINGS"
check "and none when the file cannot be read at all" \
    "$(leaks_in "$(./scripts/measure-booking-export.py "$BOOKINGS" \
        "$(shasum -a 256 "$BOOKINGS" | cut -d' ' -f1)" 2>&1)")" "clean"

SENT_MAILBOX="$WORK/sent-mailbox.json"
cat > "$SENT_MAILBOX" <<JSON
{ "messages": {
    "m1": { "pdf": "Invoice 1201.pdf", "message": {
        "id": "m1", "labelIds": ["SENT"], "internalDate": "1700000000000", "threadId": "t1",
        "snippet": "$CLIENT at $VENUE", "payload": { "headers": [
            { "name": "To", "value": "someone@$DOMAIN" },
            { "name": "Subject", "value": "Invoice 1201, $CLIENT" } ] } } },
    "m2": { "pdf": "Invoice 1201.pdf", "message": {
        "id": "m2", "labelIds": ["SENT"], "internalDate": "1700003600000", "threadId": "another",
        "snippet": "$CLIENT at $VENUE", "payload": { "headers": [
            { "name": "To", "value": "someone@$DOMAIN" },
            { "name": "Subject", "value": "Re: Invoice 1201, $CLIENT" } ] } } },
    "m3": { "message": { "id": "m3", "labelIds": ["DRAFT"], "internalDate": "1700000000000", "snippet": "$SHOOT",
        "payload": { "headers": [ { "name": "Subject", "value": "Invoice 1201, $SHOOT" } ] } } } } }
JSON
mkdir -p "$WORK/sent-no-sign-in"
SENT_MATCH_SAID="$(OVATION_SENT_MATCH_BUILD_DIR="$WORK/sent-build" OVATION_SENT_MATCH_FIXTURE="$SENT_MAILBOX" \
    OVATION_SENT_MATCH_CREDENTIALS_DIR="$WORK/sent-no-sign-in" OVATION_SENT_MATCH_PASS_DOMAIN="$WORK/sent-pass" \
    ./scripts/measure-sent-match.sh --ovation 1201 --not-sent "" --reminded 1201 2>&1)"
check "the sent match probe prints no identity when it reads a mailbox" "$(leaks_in "$SENT_MATCH_SAID")" "clean"
ON_A_MAC=0
if [ "$(uname -s)" = "Darwin" ]; then ON_A_MAC=1; fi
check "and on a Mac, the only place it runs, it did read this mailbox (1 = yes)" \
    "$(if grep -q '^  message m1:' <<< "$SENT_MATCH_SAID"; then echo 1; else echo 0; fi)" "$ON_A_MAC"
check "and none when it refuses a name given in place of a number" \
    "$(leaks_in "$(OVATION_SENT_MATCH_BUILD_DIR="$WORK/sent-build" \
        OVATION_SENT_MATCH_CREDENTIALS_DIR="$WORK/sent-no-sign-in" OVATION_SENT_MATCH_PASS_DOMAIN="$WORK/sent-pass" \
        ./scripts/measure-sent-match.sh --ovation "$CLIENT" --not-sent "" 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# THE PAYMENT TERMS GUARD (ovation#98 round D). It compares the term list the
# Clients screen offers against the one the invoice screen offers, and its
# refusal PRINTS the terms that do not agree.
#
# THE NEEDLE IS IN THE PROSE, NOT IN THE TERMS, and that is the case worth
# testing rather than a way around one. The terms are PRD 7's fixed vocabulary,
# four constants in code; a client's name can never be one. What a design file
# genuinely does carry is prose, paragraphs of it, and that is where a name
# would sit. So the fixture puts one in each file's prose and in a comment
# beside the very declaration the guard reads, and the claim is that a guard
# which prints part of a file prints only the part it is about.
# ---------------------------------------------------------------------------
TERMS_DIR="$WORK/terms"
mkdir -p "$TERMS_DIR"
cat > "$TERMS_DIR/clients.html" <<HTML
<p>The Clients screen, drawn from the roster $CLIENT is on, photographed at $VENUE.</p>
<script>
/* $CLIENT asked for these terms after the shoot at $VENUE. */
var TERMS = ["On receipt", "7 days", "14 days", "21 days", "30 days"];
</script>
HTML
cat > "$TERMS_DIR/invoice.html" <<HTML
<p>The invoice screen, as sent to $CLIENT for the run at $VENUE.</p>
<script>
/* $CLIENT is invoiced on these. */
var TERMS = [["On receipt", 0], ["7 days", 7], ["14 days", 14], ["30 days", 30]];
</script>
HTML
check "the payment terms guard prints no identity when the two lists disagree" \
    "$(leaks_in "$(./scripts/check-design-terms-agree.sh \
        "$TERMS_DIR/clients.html" "$TERMS_DIR/invoice.html" 2>&1)")" "clean"
# AND IT REALLY DID REFUSE, naming the term. Without this the case above would
# pass just as well on a guard that printed nothing at all, having never reached
# the line that prints anything (L159).
check "and that refusal really did name the term, so the case reached it" \
    "$(./scripts/check-design-terms-agree.sh \
        "$TERMS_DIR/clients.html" "$TERMS_DIR/invoice.html" 2>&1 | grep -c '21 days')" "1"
# The other thing it prints is a file it cannot read, and it names that file by
# PATH. A path is permitted output in this repository, alongside counts, ids and
# field names, so the fixture does not plant a name in one: an assertion that a
# guard may not print a path it was HANDED would be stricter than the rule, and
# would be answered by making the refusal say less rather than by making it safe.
# What is asserted is that a guard which cannot read its subject still prints
# nothing OUT of it.
check "and none when it cannot read a file" \
    "$(leaks_in "$(./scripts/check-design-terms-agree.sh \
        "$TERMS_DIR/clients.html" "$TERMS_DIR/not-there.html" 2>&1)")" "clean"

# ---------------------------------------------------------------------------
# THE PRD CITATION GUARD (ovation#199). It reads every file git tracks, which on
# Dan's machine includes the design record and the issues, and it refuses by
# naming a FILE, a LINE NUMBER and a requirement number. It never prints the line
# it found, and that is the property asserted here: the fixture puts an identity
# on the very line that carries the bad citation, so a refusal that quoted its
# context would fail this.
# ---------------------------------------------------------------------------
# The word is held in a variable for the reason check-prd-citations.sh records:
# a file that spells a broken citation is refused by the check it is driving.
CITE_WORD="PRD"
CITE="$WORK/citetree"
mkdir -p "$CITE"
cp PRD.md "$CITE/PRD.md"
cat > "$CITE/notes.md" <<MD
Agreed with $CLIENT at $VENUE during $SHOOT, recorded at ${CITE_WORD} 999.
MD
( cd "$CITE" && git init -q -b main . && git add -A ) >/dev/null 2>&1
check "the PRD citation guard prints no identity when it refuses" \
    "$(leaks_in "$(./scripts/check-prd-citations.sh "$CITE" 2>&1)")" "clean"
# AND IT REALLY DID REFUSE, naming the citation, or the case above would pass on
# a guard that printed nothing at all, having never reached the line that prints
# anything (L159).
check "and that refusal really did name the citation, so the case reached it" \
    "$(./scripts/check-prd-citations.sh "$CITE" 2>&1 | grep -c "notes.md:1 cites ${CITE_WORD} 5.999")" "1"

# ---------------------------------------------------------------------------
# THE PLAN CLAIMS GUARD (ovation#181). It became a gated check when the push gate
# learned to treat its exit 3 as "no siblings here", and a gated check is one this
# suite must cover. It reads TWO OTHER CHECKOUTS, whose files carry comments, and
# a comment beside a booking is exactly where a client name sits (L222). What it
# prints is paths, line numbers and the PLAN's own quoted literals, and the
# fixture below puts an identity in each of the three places it could leak from:
# the sibling source it reads, the plan row it quotes, and the file name itself.
# ---------------------------------------------------------------------------
PLANDIR="$WORK/planclaims"
# BOTH siblings have to be present or the guard answers "no Overture here" and
# never opens the file carrying the name, which would pass this case without
# reaching anything (L159).
mkdir -p "$PLANDIR/siblings/Downbeat/Downbeat" "$PLANDIR/siblings/Overture"
cat > "$PLANDIR/siblings/Downbeat/Downbeat/Booking.swift" <<SWIFT
// Booked by $CLIENT for $SHOOT at $VENUE.
let marker = "anchored"
SWIFT
cat > "$PLANDIR/plan.md" <<MD
# A plan

| what | where | says |
| --- | --- | --- |
| the booking | \`Downbeat/Downbeat/Booking.swift:2\` | \`anchored\`, written for $CLIENT |
| the missing one | \`Downbeat/Downbeat/$VENUE.swift:9\` | \`gone\` |
MD
# THE FIFTH KIND READS THREE MORE PLACES A NAME SITS (ovation#215): the record's
# prose around a claim, Downbeat's contract, and the live export, whose values
# are every real client. Each carries one here, and the claim is one that
# refuses, so the lines that print field names are the ones reached.
mkdir -p "$PLANDIR/siblings/Downbeat/Downbeat/Integration/OvertureExport"
printf '# Contract\n\nWritten for %s. OvertureClient: `id`, `isTaxExempt` (bool).\n' "$CLIENT" \
    > "$PLANDIR/siblings/Downbeat/Downbeat/Integration/OvertureExport/CONTRACT.md"
printf 'The Downbeat export has no field for a tax status, which %s asked about at %s.\n' \
    "$CLIENT" "$VENUE" > "$PLANDIR/record.md"
printf '{"version": 3, "clients": [{"id": "c1", "displayName": "%s", "isTaxExempt": true}]}\n' \
    "$CLIENT" > "$PLANDIR/live.json"
PLAN_OUT="$(OVATION_PLAN="$PLANDIR/plan.md" OVATION_SIBLING_ROOT="$PLANDIR/siblings" \
    OVATION_SIBLING_INSTALL_CHECK="/nonexistent" OVATION_BOOKING_EXPORT="/nonexistent" \
    OVATION_EXPORT_RECORDS="$PLANDIR/record.md" OVATION_LIVE_EXPORT="$PLANDIR/live.json" \
    ./scripts/check-plan-claims.sh 2>&1)"
check "the plan claims guard prints no identity" "$(leaks_in "$PLAN_OUT")" "clean"
# AND IT REALLY DID READ THE ESTATE, or the case above would pass on a guard that
# printed nothing at all, having never reached the line that prints anything
# (L159). The anchored row is the one it can only answer by opening the sibling
# file that carries the name.
check "and it really did anchor a row in the sibling file, so the case reached it" \
    "$(printf '%s' "$PLAN_OUT" | grep -c 'HELD')" "1"
check "and it really did judge the record against the contract and the live export" \
    "$(printf '%s' "$PLAN_OUT" | grep -c 'DERIVABLE .*CONTRACT.md:3.*the live export')" "1"

# ---------------------------------------------------------------------------
# THE SIX RENDERING CHECKS (ovation#214). They were declared `tool` while
# .github/workflows/ci.yml was running them, and `tool` is the one role in the
# inventory this suite does not cover. Declaring them truthfully brought them
# into the set, which is the obligation working rather than a side effect: these
# READ A PAGE AND QUOTE WHAT THEY FOUND ON IT, and they print into a CI log of a
# repository that is public on purpose, which is a more public place than a
# terminal, not a less public one.
#
# ONE PLANTED PAGE TRIPS THE FIRST SIX, and it carries a fabricated client and venue in
# its visible text, which is where a rendered reading would pick them up: it
# names a token nothing defines, throws on load, draws almost nothing, carries no
# sidebar card, and declares no app window.
# ---------------------------------------------------------------------------
DESIGN="$WORK/design"; mkdir -p "$DESIGN"
cat > "$DESIGN/staged.html" <<HTML
<!doctype html>
<title>A staged design file</title>
<style>.win { color: var(--nowhere-defined); }</style>
<div class="win">A shoot for $CLIENT at $VENUE</div>
<script>notAFunction();</script>
HTML

# WHICH PATH THE RUN TOOK, so a case cannot pass on the branch that speaks about
# nothing. Without a browser every one of these refuses at the lookup, before it
# has read a page, and a clean output there says nothing at all about the branch
# that quotes one (L98, L411).
verdict_of() {
    case "$1" in
        *"CANNOT MEASURE"*) printf 'no browser' ;;
        *REFUSED*|*FAIL*|*UNRESOLVED*|*"NO CARD"*) printf 'read the page' ;;
        *) printf 'said nothing either way' ;;
    esac
}
# DETECTED, NOT ASSUMED, and through the same lookup the checks themselves use,
# so the expectation cannot disagree with what they will do (L70).
STAGED_BROWSER="$(python3 -B -c 'import sys; sys.path.insert(0, "scripts/lib"); import design_render; print(design_render.find_browser() or "")' 2>/dev/null)"
if [ -n "$STAGED_BROWSER" ]; then
    RENDER_PATH="read the page"
else
    RENDER_PATH="no browser"
    echo "NOTE: there is no headless browser here, so the nine rendering checks below"
    echo "      were driven into their CANNOT MEASURE path. Their output was clean,"
    echo "      and the branch that quotes a page was not reached on this machine."
fi

OUT="$(OVATION_DESIGN_ROOT="$DESIGN" ./scripts/check-design-draws.sh 2>&1)"
check "the every file rendering check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and it took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

OUT="$(OVATION_DESIGN_ROOT="$DESIGN" ./scripts/check-design-tokens-resolve.sh 2>&1)"
check "the token resolution check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and it too took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

OUT="$(OVATION_DESIGN_ROOT="$DESIGN" ./scripts/check-design-sidebar-card.sh 2>&1)"
check "the sidebar card check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the card check took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

OUT="$(OVATION_DESIGN_ROOT="$DESIGN" ./scripts/check-design-window-top.sh 2>&1)"
check "the window ceiling check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the ceiling check took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

# THE INSET CHECK MEASURES ONLY AN APP SCREEN, which the staged page above does not
# draw, so it gets a screen of its own: one panel whose one control, carrying the
# fabricated client's name, sits against its edge (ovation#625).
INSET="$WORK/design-inset"; mkdir -p "$INSET"
cat > "$INSET/staged.html" <<HTML
<!doctype html>
<style>.panel { background: #DDD6CC; padding: 12px 12px 12px 0; } .panel button { border: 1px solid #555; }</style>
<div class="screen"><div class="panel"><button>$CLIENT at $VENUE</button></div></div>
HTML
OUT="$(OVATION_DESIGN_ROOT="$INSET" OVATION_INSET_EXEMPTIONS="$WORK/no-such-exemptions.tsv" \
    ./scripts/check-design-control-inset.sh 2>&1)"
check "the control inset check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the inset check took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

# AND THE DECISIONS CHECK READS THE RECORD'S PROSE, where a press is a fixture's
# words, so its claim presses the fabricated client by name (ovation#197).
CLAIMED="$WORK/design-claims"; mkdir -p "$CLAIMED"
cp "$INSET/staged.html" "$CLAIMED/staged.html"
printf '# Record\n\n### A decision about %s, settled 2026-09-10\n\nDrawn: `staged.html` pressing `%s at %s` shows `.nowhere` reading `%s`.\n' \
    "$CLIENT" "$CLIENT" "$VENUE" "$VENUE" > "$CLAIMED/README.md"
OUT="$(OVATION_DESIGN_ROOT="$CLAIMED" ./scripts/check-design-decisions-drawn.sh 2>&1)"
check "the decisions check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the decisions check took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

# AND THE THEME CHECK, whose screen here inherits the page's ink, so the element
# carrying the fabricated name is the one it refuses.
THEMED="$WORK/design-theme"; mkdir -p "$THEMED"
cat > "$THEMED/staged.html" <<HTML
<!doctype html>
<style>:root { --page-ink: #111; } :root[data-theme="dark"] { --page-ink: #EEE; } body { color: var(--page-ink); }</style>
<div class="screen"><div class="win"><span class="who">$CLIENT at $VENUE</span></div></div>
HTML
OUT="$(OVATION_DESIGN_ROOT="$THEMED" OVATION_THEME_EXEMPTIONS="$WORK/no-such-exemptions.tsv" \
    ./scripts/check-design-window-theme.sh 2>&1)"
check "the window theme check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the theme check took the path this machine can reach" "$(verdict_of "$OUT")" "$RENDER_PATH"

# These two take the file as an argument rather than a root, and they print the
# path they rendered, which is a path and not an identity. The fixture is named
# for nobody so that stays true.
OUT="$(./scripts/check-invoice-screen-draws.sh "$DESIGN/staged.html" 2>&1)"
check "the invoice screen check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the invoice screen check took the path this machine can reach" \
    "$(verdict_of "$OUT")" "$RENDER_PATH"

OUT="$(./scripts/check-clients-screen-draws.sh "$DESIGN/staged.html" 2>&1)"
check "the clients screen check prints no identity" "$(leaks_in "$OUT")" "clean"
check "and the clients screen check took the path this machine can reach" \
    "$(verdict_of "$OUT")" "$RENDER_PATH"

# ---------------------------------------------------------------------------
# THE BACKUP GRANT RECORD (ovation#232). It prints dates and verdicts, and the
# record it reads deliberately carries no path, because this repository is
# public and where Dan's records are copied to is his business. Covered like
# every other gated script, because the rule is that every one is checked, not
# every one somebody thought was risky (L129, L96).
# ---------------------------------------------------------------------------
GRANT="$WORK/grant.tsv"
printf '# header\n2026-09-12\tlapsed\t%s at %s\n' "$CLIENT" "$VENUE" > "$GRANT"
check "the backup grant check prints no identity, even from a record somebody edited" \
    "$(leaks_in "$(OVATION_GRANT_RECORD="$GRANT" ./scripts/check-backup-grant.sh 2>&1)")" "clean"
check "and it really did report a verdict, so the case reached the line that prints" \
    "$(OVATION_GRANT_RECORD="$GRANT" ./scripts/check-backup-grant.sh 2>&1 | grep -c 'BLOCKED')" "1"

# ---------------------------------------------------------------------------
# THE PROBLEM KINDS CHECK (ovation#262). It prints file names, line numbers and
# kind names, never a source line, and the line it refuses here carries a client
# and a venue, which is exactly where a sentence about a real booking would sit.
# ---------------------------------------------------------------------------
KINDS="$WORK/kinds"
mkdir -p "$KINDS"
printf 'extension ProblemKind {\n    static let folderMissing = ProblemKind("backup.folder-missing")\n}\n' \
    > "$KINDS/Problem.swift"
printf 'for p in problems.open where p.kind == .folderMissing { note("%s at %s") }\n' \
    "$CLIENT" "$VENUE" > "$KINDS/Settings.swift"
check "the problem kinds check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_KINDS_SCAN_ROOT="$KINDS" ./scripts/check-problem-kinds-raised.sh 2>&1)")" "clean"
check "and that refusal really did print a finding, so the case reached the line that prints" \
    "$(OVATION_KINDS_SCAN_ROOT="$KINDS" ./scripts/check-problem-kinds-raised.sh 2>&1 | grep -c 'matched here, raised nowhere')" "1"

# ---------------------------------------------------------------------------
# THE PULL REQUEST DESCRIPTION CHECK (ovation#261). It reads a description a
# person wrote, which is exactly where a sentence about a real booking sits, and
# it prints into the log of a repository that is public on purpose. It prints the
# reference it refused and its corrected spelling, never the line around it.
# ---------------------------------------------------------------------------
PR_BODY="$WORK/pr-body.md"
printf 'The invoice for %s at %s was wrong. Closes ovation#9.\n' "$CLIENT" "$VENUE" > "$PR_BODY"
check "the pull request description check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_PR_BODY_FILE="$PR_BODY" ./scripts/check-pr-closing-keywords.sh 2>&1)")" "clean"
check "and that refusal really did name the reference, so the case reached the line that prints" \
    "$(OVATION_PR_BODY_FILE="$PR_BODY" ./scripts/check-pr-closing-keywords.sh 2>&1 | grep -c 'Closes ovation#9')" "1"

# ---------------------------------------------------------------------------
# THE XCODE SELECTOR (ovation#270). It prints versions and paths, and the one
# thing it quotes that a person wrote is the pin file. A pin carrying a sentence
# rather than a version is refused, and the refusal quotes it, so that is the
# path this drives: covered because every workflow script is, not because this
# one looked risky (L129, L96).
# ---------------------------------------------------------------------------
XPIN="$WORK/xcode-version"
printf '%s at %s\n' "$CLIENT" "$VENUE" > "$XPIN"
XSEL_OUT="$(OVATION_XCODE_VERSION_FILE="$XPIN" OVATION_XCODE_APPS_DIR="$WORK" \
    OVATION_XCODE_SELECT_COMMAND=/nonexistent OVATION_XCODEBUILD=/nonexistent \
    ./scripts/select-xcode.sh 2>&1)"
check "the Xcode selector prints no identity, even from a pin somebody edited" \
    "$(leaks_in "$XSEL_OUT")" "clean"
check "and it really did refuse the pin, so the case reached the line that quotes one" \
    "$(printf '%s' "$XSEL_OUT" | grep -c 'CANNOT MEASURE')" "1"

# ---------------------------------------------------------------------------
# THE INVOICE FOOTER SOURCE CHECK (ovation#319). It reads every Swift file under
# the app and prints the PATHS of the ones that read the shipped footer text. It
# must never print a LINE of any of them: the file it is refusing is the one that
# builds an invoice, so the lines around the match are where a real client's name
# would sit if one were ever written into a fixture or a comment.
# ---------------------------------------------------------------------------
FOOTER_TREE="$WORK/footer-tree"
mkdir -p "$FOOTER_TREE/Ovation/App" "$FOOTER_TREE/Ovation/Document"
printf 'struct InvoiceFooter {}\n' > "$FOOTER_TREE/Ovation/Document/InvoiceDocument.swift"
printf '// the page for %s at %s\nlet d = InvoiceFooter.fixed\n' \
    "$CLIENT" "$VENUE" > "$FOOTER_TREE/Ovation/App/InvoiceScreen.swift"
FOOTER_OUT="$(OVATION_REPO_ROOT="$FOOTER_TREE" ./scripts/check-invoice-footer-source.sh 2>&1)"
check "the invoice footer source check prints no identity from the file it refuses" \
    "$(leaks_in "$FOOTER_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$FOOTER_OUT" | grep -c 'REFUSED')" "1"

WORD_TREE="$WORK/action-word-tree"
mkdir -p "$WORD_TREE/Ovation/Invoices"
printf 'struct ActionWord: View { static let quiet = ActionWord(treatment: .heldBack); var body: some View { Text("x").underline().textRenderer(Line()) } }\n' \
    > "$WORD_TREE/Ovation/Invoices/ActionWord.swift"
printf '// the row for %s at %s\nText(action).underline()\nActionWord(word: "Change", treatment: .heldBack)\n' \
    "$CLIENT" "$VENUE" > "$WORD_TREE/Ovation/Invoices/InvoiceListView.swift"
WORD_OUT="$(OVATION_REPO_ROOT="$WORD_TREE" ./scripts/check-one-action-word.sh 2>&1)"
check "the one action word check prints no identity from the file it refuses" \
    "$(leaks_in "$WORD_OUT")" "clean"
check "and it really did refuse both faults, naming the file and each line and nothing of either" \
    "$(printf '%s' "$WORD_OUT" | grep -c 'REFUSED'):$(printf '%s\n' "$WORD_OUT" | grep 'InvoiceListView' | tr -d ' ' | tr '\n' ' ')" \
    "2:Ovation/Invoices/InvoiceListView.swift:3 Ovation/Invoices/InvoiceListView.swift:2 "

TYPE_TREE="$WORK/type-style-tree"
mkdir -p "$TYPE_TREE/Ovation/Roster" "$TYPE_TREE/Ovation/Document" "$TYPE_TREE/Ovation/Invoices"
printf 'enum OvationType { case body }\n' > "$TYPE_TREE/Ovation/Roster/OvationType.swift"
printf 'let faces = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)\n' \
    > "$TYPE_TREE/Ovation/Document/InvoicePDF.swift"
printf 'Text("%s at %s").font(.system(size: 13))\n' \
    "$CLIENT" "$VENUE" > "$TYPE_TREE/Ovation/Invoices/InvoiceListView.swift"
TYPE_OUT="$(OVATION_REPO_ROOT="$TYPE_TREE" ./scripts/check-type-styles.sh 2>&1)"
check "the type style check prints no identity from the file it refuses" \
    "$(leaks_in "$TYPE_OUT")" "clean"
check "and it really did refuse, naming the file and the line and nothing of the line" \
    "$(printf '%s' "$TYPE_OUT" | grep -c 'REFUSED'):$(printf '%s' "$TYPE_OUT" | grep -c 'InvoiceListView.swift:1  a system font$')" "1:1"

ROOT_TREE="$WORK/type-root-tree"
mkdir -p "$ROOT_TREE/Ovation/Roster" "$ROOT_TREE/Ovation/Document" "$ROOT_TREE/Ovation/App"
printf 'enum OvationType { case body }\n' > "$ROOT_TREE/Ovation/Roster/OvationType.swift"
printf 'let faces = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)\n' \
    > "$ROOT_TREE/Ovation/Document/InvoicePDF.swift"
printf 'Window("%s at %s", id: "main") {\n    RootView()\n}\n' \
    "$CLIENT" "$VENUE" > "$ROOT_TREE/Ovation/App/OvationApp.swift"
ROOT_OUT="$(OVATION_REPO_ROOT="$ROOT_TREE" ./scripts/check-type-styles.sh 2>&1)"
check "the type style check prints no identity from a window it refuses" \
    "$(leaks_in "$ROOT_OUT")" "clean"
check "and it really did refuse the window, naming its file and line and nothing of the line" \
    "$(printf '%s' "$ROOT_OUT" | grep -c 'REFUSED'):$(printf '%s' "$ROOT_OUT" | grep -c 'OvationApp.swift:1  a window with no .typeRoot() on its root$')" "1:1"

SPELLING_TREE="$WORK/spelling-tree"
mkdir -p "$SPELLING_TREE/Ovation/Invoices"
printf 'let said = "The invoice for %s at %s was cancelled."\n' \
    "$CLIENT" "$VENUE" > "$SPELLING_TREE/Ovation/Invoices/InvoiceListView.swift"
SPELLING_OUT="$(OVATION_REPO_ROOT="$SPELLING_TREE" ./scripts/check-american-spelling.sh 2>&1)"
check "the spelling check prints no identity from the literal it refuses" \
    "$(leaks_in "$SPELLING_OUT")" "clean"
check "and it really did refuse, naming the file, the line and the word and nothing else of the line" \
    "$(printf '%s' "$SPELLING_OUT" | grep -c 'REFUSED'):$(printf '%s' "$SPELLING_OUT" | grep -c 'InvoiceListView.swift:1  cancelled, write canceled$')" "1:1"

# ---------------------------------------------------------------------------
# THE ONE TAX CHIP CHECK (ovation#480). It reads every Swift file under the app
# and the design files' stylesheets, and prints PATHS, LINE NUMBERS and CSS
# selectors. It must never print a line of the Swift it refuses: the roster pass
# and the invoice screen are where a real client's name would sit if one were
# ever written into a preview or a comment.
# ---------------------------------------------------------------------------
CHIP_TREE="$WORK/tax-chip-tree"
mkdir -p "$CHIP_TREE/Ovation/Invoices" "$CHIP_TREE/Ovation/Roster" "$CHIP_TREE/docs/design"
printf 'struct TaxAnswerChips: View { let answers: [TaxStatus]\n var body: some View { ForEach(answers, id: \\.self) { a in Text(a.exportLabel) } } }\n' \
    > "$CHIP_TREE/Ovation/Invoices/TaxAnswerChips.swift"
printf '<!doctype html>\n<style>\n.taxpick { padding: 2px 9px; }\n.taxpick:hover { color: red; }\n.taxpick:focus-visible { color: blue; }\n</style>\n' \
    > "$CHIP_TREE/docs/design/invoice.html"
printf '// the row for %s at %s\nForEach(TaxStatus.answers, id: \\.self) { s in Button(s.exportLabel) {} }\n' \
    "$CLIENT" "$VENUE" > "$CHIP_TREE/Ovation/Roster/RosterPassView.swift"
CHIP_OUT="$(OVATION_REPO_ROOT="$CHIP_TREE" ./scripts/check-one-tax-chip.sh 2>&1)"
check "the one tax chip check prints no identity from the file it refuses" \
    "$(leaks_in "$CHIP_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$CHIP_OUT" | grep -c 'REFUSED')" "1"

# ---------------------------------------------------------------------------
# THE WHOLE TARGET CHECK (ovation#615). It reads every Swift file under the app
# and prints the PATHS and LINE NUMBERS of plain style buttons. It must never
# print a LINE of any of them: a button's label is where a client's name sits in
# a row, and a preview or a comment beside it is where a real one would be.
# ---------------------------------------------------------------------------
TARGET_TREE="$WORK/whole-target-tree"
mkdir -p "$TARGET_TREE/Ovation/App" "$TARGET_TREE/Ovation/Clients"
printf 'struct WholeTarget { func b() -> some View { Button {} label: { l.contentShape(area) }.buttonStyle(.plain) } }\n' \
    > "$TARGET_TREE/Ovation/App/WholeTarget.swift"
printf '// the row for %s at %s\nButton("%s") {}.buttonStyle(.plain)\n' \
    "$CLIENT" "$VENUE" "$CLIENT" > "$TARGET_TREE/Ovation/Clients/ClientsView.swift"
TARGET_OUT="$(OVATION_REPO_ROOT="$TARGET_TREE" ./scripts/check-whole-target.sh 2>&1)"
check "the whole target check prints no identity from the file it refuses" \
    "$(leaks_in "$TARGET_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$TARGET_OUT" | grep -c 'REFUSED')" "1"

PICTURE_TREE="$WORK/picture-tree"
mkdir -p "$PICTURE_TREE/OvationHostedTests/DesignScore/ChromePicture" "$PICTURE_TREE/OvationHostedTests/DesignScore/Panel"
cp OvationHostedTests/DesignScore/ChromePicture/window-corner.mjs "$PICTURE_TREE/OvationHostedTests/DesignScore/ChromePicture/"
printf 'say("%s at %s", parseFloat(read) || 0);\n' "$CLIENT" "$VENUE" \
    > "$PICTURE_TREE/OvationHostedTests/DesignScore/Panel/chrome-picture.mjs"
PICTURE_OUT="$(OVATION_REPO_ROOT="$PICTURE_TREE" ./scripts/check-picture-reads.sh 2>&1)"
check "the picture reads check prints no identity from the script it refuses" \
    "$(leaks_in "$PICTURE_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$PICTURE_OUT" | grep -c 'REFUSED')" "1"

LOAD_TREE="$WORK/load-tree"
mkdir -p "$LOAD_TREE/.claude"
printf '# %s\n\n@%s at %s\n' "$CLIENT" "$CLIENT" "$VENUE" > "$LOAD_TREE/CLAUDE.md"
printf '{"enableArtifact": "%s", "enabledPlugins": {"cloudflare@cloudflare": "%s"}}\n' "$CLIENT" "$VENUE" \
    > "$LOAD_TREE/.claude/settings.json"
LOAD_OUT="$(OVATION_REPO_ROOT="$LOAD_TREE" ./scripts/check-session-load.sh 2>&1)"
check "the session load check prints no identity from the rules and settings it refuses" \
    "$(leaks_in "$LOAD_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$LOAD_OUT" | grep -c 'REFUSED')" "3"

WAITS_TREE="$WORK/waits-tree"
mkdir -p "$WAITS_TREE/Ovation/Roster" "$WAITS_TREE/scripts"
printf 'struct ShellView {\n    func save() { changesBeingSaved.save(on: invoice) { nil } }\n    func bill() { Task { await write("%s", at: "%s") } }\n}\n' \
    "$CLIENT" "$VENUE" > "$WAITS_TREE/Ovation/Roster/ShellView.swift"
printf '# nothing goes around the wait\n' > "$WAITS_TREE/scripts/outside-the-review-wait.tsv"
WAITS_OUT="$(OVATION_REPO_ROOT="$WAITS_TREE" ./scripts/check-review-waits.sh 2>&1)"
check "the review waits check prints no identity from the file it refuses" \
    "$(leaks_in "$WAITS_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$WAITS_OUT" | grep -c 'REFUSED')" "1"

CLOCK_TREE="$WORK/clock-tree"
mkdir -p "$CLOCK_TREE/Ovation/App" "$CLOCK_TREE/Ovation/Document"
printf 'let progress = LaunchProgress(now: Date.init)\n' > "$CLOCK_TREE/Ovation/App/OvationApp.swift"
printf 'let sample = Sample(client: "%s", venue: "%s", sentAt: Date())\n' \
    "$CLIENT" "$VENUE" > "$CLOCK_TREE/Ovation/Document/Sample.swift"
CLOCK_OUT="$(OVATION_REPO_ROOT="$CLOCK_TREE" ./scripts/check-clock-from-root.sh 2>&1)"
check "the clock from root check prints no identity from the file it refuses" \
    "$(leaks_in "$CLOCK_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a file" \
    "$(printf '%s' "$CLOCK_OUT" | grep -c 'REFUSED')" "1"

# ---------------------------------------------------------------------------
# THE HOSTED TIME LIMIT CHECK (ovation#652). It reads every hosted test file and
# prints the PATH, LINE and TYPE NAME of a suite with no time limit. It must never
# print a test's display name or anything beside it: a hosted test's name and its
# fixtures are where a client's name and venue sit.
# ---------------------------------------------------------------------------
LIMIT_TREE="$WORK/hosted-limit-tree"
mkdir -p "$LIMIT_TREE/OvationHostedTests"
printf '// drawn for %s at %s\nstruct RowTests {\n    @Test("%s pays at %s") func pays() {}\n}\n' \
    "$CLIENT" "$VENUE" "$CLIENT" "$VENUE" > "$LIMIT_TREE/OvationHostedTests/RowTests.swift"
LIMIT_OUT="$(OVATION_REPO_ROOT="$LIMIT_TREE" ./scripts/check-hosted-time-limits.sh 2>&1)"
check "the hosted time limit check prints no identity from the file it refuses" \
    "$(leaks_in "$LIMIT_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a suite" \
    "$(printf '%s' "$LIMIT_OUT" | grep -c 'REFUSED')" "1"

ASKS_TREE="$WORK/github-asks-tree"
mkdir -p "$ASKS_TREE/scripts"
printf 'gh api "repos/o/r/commits/main" --jq "%s at %s"\n' "$CLIENT" "$VENUE" > "$ASKS_TREE/scripts/staged.sh"
ASKS_OUT="$(OVATION_REPO_ROOT="$ASKS_TREE" ./scripts/check-github-asks.sh 2>&1)"
check "the GitHub asks check prints no identity from the line it refuses" \
    "$(leaks_in "$ASKS_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a script" \
    "$(printf '%s' "$ASKS_OUT" | grep -c 'REFUSED')" "1"

WORDS_TREE="$WORK/suite-words-tree"
mkdir -p "$WORDS_TREE/scripts"
printf 'OUT="$(./tool)"; ST=$?\ncheck "%s at %s passes" "$ST" "0"\n' "$CLIENT" "$VENUE" > "$WORDS_TREE/scripts/test-staged.sh"
WORDS_OUT="$(OVATION_REPO_ROOT="$WORDS_TREE" ./scripts/check-script-test-words.sh 2>&1)"
check "the suite words check prints no identity from the line it refuses" \
    "$(leaks_in "$WORDS_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a suite" \
    "$(printf '%s' "$WORDS_OUT" | grep -c 'REFUSED')" "1"

TIMING_TREE="$WORK/suite-timing-tree"; NAP=sleep
mkdir -p "$TIMING_TREE/scripts"
printf '%s 5; echo "%s at %s"\n' "$NAP" "$CLIENT" "$VENUE" > "$TIMING_TREE/scripts/test-staged.sh"
TIMING_OUT="$(OVATION_REPO_ROOT="$TIMING_TREE" ./scripts/check-script-test-timing.sh 2>&1)"
check "the suite timing check prints no identity from the line it refuses" \
    "$(leaks_in "$TIMING_OUT")" "clean"
check "and it really did refuse, so the case reached the lines that name a suite" \
    "$(printf '%s' "$TIMING_OUT" | grep -c 'REFUSED')" "1"

PARTS_TREE="$WORK/suite-parts-tree"
mkdir -p "$PARTS_TREE/scripts" "$PARTS_TREE/.github/workflows" "$PARTS_TREE/records/shell-suite-part-1"
cp .github/workflows/ci.yml "$PARTS_TREE/.github/workflows/ci.yml"
printf 'echo "%s at %s"\n' "$CLIENT" "$VENUE" > "$PARTS_TREE/scripts/test-staged.sh"
printf '1\n' > "$PARTS_TREE/scripts/shell-suite-floor.txt"
printf '%s at %s\n' "$CLIENT" "$VENUE" > "$PARTS_TREE/scripts/shell-suite-parts.tsv"
printf '%s at %s\n' "$CLIENT" "$VENUE" > "$PARTS_TREE/records/shell-suite-part-1/suites.tsv"
PARTS_OUT="$(OVATION_REPO_ROOT="$PARTS_TREE" ./scripts/check-shell-suite-parts.sh 2>&1)"
check "the suite parts check prints no identity from the line it refuses" \
    "$(leaks_in "$PARTS_OUT")" "clean"
check "and it really did refuse that line" \
    "$(printf '%s' "$PARTS_OUT" | grep -c 'line 1 is not a suite')" "1"
RUNS_OUT="$(OVATION_REPO_ROOT="$PARTS_TREE" ./scripts/check-shell-suite-runs.sh \
    --records "$PARTS_TREE/records" --result success 2>&1)"
check "the check that closes the parts prints no identity from a record it refuses" \
    "$(leaks_in "$RUNS_OUT")" "clean"
check "and it really did refuse that record" \
    "$(printf '%s' "$RUNS_OUT" | grep -c 'holds a line that is no suite')" "1"

# ---------------------------------------------------------------------------
# THE WAITING SENTENCE GUARD (ovation#117). Its whole subject is COPY: the
# sentences the app says to Dan and the design record's own words for them. When
# they disagree it prints the sentence that is missing, which is the one thing
# here that prints CONTENT by design rather than a filename.
#
# THAT IS SAFE AND IS ASSERTED RATHER THAN ASSUMED. Neither file holds client
# data: `waiting.js` is a rule in the design record and `ReviewGate.swift` is
# app source. But nothing stops somebody putting a real name in an example, and
# this is the case that would find it, so the fixture PUTS ONE THERE and requires
# the guard to stay clean about everything except the sentence itself (L129).
# ---------------------------------------------------------------------------
WAIT_JS="$WORK/waiting-leak.js"
cat > "$WAIT_JS" <<JS
function waitingOnFor(start, end) {
  if (start === null) {
    return { reason: "start", says: "Needs it",
             tip: "Waiting on the time the shoot started." };
  }
  return null;
}
JS
WAIT_SWIFT="$WORK/gate-leak.swift"
printf 'enum ReviewGate {
    // the draft for %s at %s
    static func sentence() -> String {
        return "Waiting on something else entirely."
    }
}
' \
    "$CLIENT" "$VENUE" > "$WAIT_SWIFT"
WAIT_OUT="$(./scripts/check-waiting-sentences-agree.sh "$WAIT_JS" "$WAIT_SWIFT" 2>&1)"
check "the waiting sentence guard prints no identity from the file it refuses" \
    "$(leaks_in "$WAIT_OUT")" "clean"
check "and it really did refuse, so the case reached the line that quotes a sentence" \
    "$(printf '%s' "$WAIT_OUT" | grep -c 'DRIFTED')" "1"

# ---------------------------------------------------------------------------
# THE RUNNER XCODE WATCHER (ovation#320). It reads three things it did not write
# and prints about all three: the pin, the CI workflow, and a manifest fetched
# from GitHub. It runs only in a workflow, so its log is published, which is why
# it is covered here rather than because any one path looked risky (L129).
#
# ALL THREE ARE DRIVEN, because covering whichever seemed likeliest is how the
# other two come to have no reviewer at all. Each case also asserts its branch was
# REACHED, since a refusal earlier than the line that prints would leave this
# passing while covering nothing (L159).
# ---------------------------------------------------------------------------
RX_PIN="$WORK/runner-xcode-pin"
printf '%s at %s\n' "$CLIENT" "$VENUE" > "$RX_PIN"
RX_FETCH="$WORK/runner-xcode-fetch"
printf '#!/bin/bash\nprintf "### Xcode\\n| Version | Build |\\n| 26.6 (default) | %s at %s |\\n"\n' \
    "$CLIENT" "$VENUE" > "$RX_FETCH"
chmod +x "$RX_FETCH"
RX_WF_ONE="$WORK/runner-xcode-ci.yml"
printf '# CI for %s at %s\njobs:\n  mac:\n    runs-on: macos-26\n' "$CLIENT" "$VENUE" > "$RX_WF_ONE"
RX_WF_TWO="$WORK/runner-xcode-ci-two.yml"
printf '# CI for %s at %s\njobs:\n  a:\n    runs-on: macos-26\n  b:\n    runs-on: macos-15\n' \
    "$CLIENT" "$VENUE" > "$RX_WF_TWO"
RX_GOOD_PIN="$WORK/runner-xcode-good-pin"
printf '26.6\n' > "$RX_GOOD_PIN"

RX_PIN_OUT="$(OVATION_XCODE_VERSION_FILE="$RX_PIN" OVATION_CI_WORKFLOW="$RX_WF_ONE" \
    OVATION_RUNNER_MANIFEST_COMMAND="$RX_FETCH" ./scripts/check-runner-xcode.sh 2>&1)"
check "the runner Xcode watcher prints no identity from a pin somebody edited" \
    "$(leaks_in "$RX_PIN_OUT")" "clean"
check "and it really did refuse that pin, so the case reached the line about one" \
    "$(printf '%s' "$RX_PIN_OUT" | grep -c 'CANNOT MEASURE')" "1"

# THE MANIFEST IS THE ONE IT DOES NOT CONTROL AT ALL. A build column carrying a
# sentence is what a changed upstream format looks like, and the versions it
# reads back are the only part of that document it may repeat.
RX_MAN_OUT="$(OVATION_XCODE_VERSION_FILE="$RX_GOOD_PIN" OVATION_CI_WORKFLOW="$RX_WF_ONE" \
    OVATION_RUNNER_MANIFEST_COMMAND="$RX_FETCH" ./scripts/check-runner-xcode.sh 2>&1)"
check "and it prints no identity from the manifest it fetched" \
    "$(leaks_in "$RX_MAN_OUT")" "clean"
check "and it really did read that manifest, so the case reached the lines that list it" \
    "$(printf '%s' "$RX_MAN_OUT" | grep -c 'is the newest')" "1"

# AND THE WORKFLOW, whose refusal prints back the runner names it found there.
RX_WF_OUT="$(OVATION_XCODE_VERSION_FILE="$RX_GOOD_PIN" OVATION_CI_WORKFLOW="$RX_WF_TWO" \
    OVATION_RUNNER_MANIFEST_COMMAND="$RX_FETCH" ./scripts/check-runner-xcode.sh 2>&1)"
check "and it prints no identity from the workflow it read" \
    "$(leaks_in "$RX_WF_OUT")" "clean"
check "and it really did refuse over the two runners, so the case reached that list" \
    "$(printf '%s' "$RX_WF_OUT" | grep -c 'REFUSED')" "1"

# ---------------------------------------------------------------------------
# THE BACKSTAGE RELEASE WATCH (ovation#576). It reads project.yml, which carries
# comments about real work, and a tag listing from another repository it does not
# control, and it runs only in a workflow, so its log is published. Each of the
# three lines it can print back is driven, and each case asserts its branch was
# REACHED (L159).
# ---------------------------------------------------------------------------
BR_SPEC_BAD="$WORK/backstage-spec-bad.yml"
printf 'packages:\n  BackstageGoogle:\n    # for %s at %s\n    exactVersion: "%s at %s"\n' \
    "$CLIENT" "$VENUE" "$CLIENT" "$VENUE" > "$BR_SPEC_BAD"
BR_SPEC="$WORK/backstage-spec.yml"
printf 'packages:\n  BackstageGoogle:\n    # for %s at %s\n    exactVersion: "0.3.0"\n' \
    "$CLIENT" "$VENUE" > "$BR_SPEC"
BR_SPEC_GONE="$WORK/backstage-spec-gone.yml"
printf 'packages:\n  BackstageGoogle:\n    exactVersion: "0.4.1"\n' > "$BR_SPEC_GONE"
BR_TAGS="$WORK/backstage-tags"
# A TAG NAME CANNOT HOLD A SPACE, so the identity it carries is the domain, which
# is a needle on its own and has none.
printf '#!/bin/bash\nprintf "aaaa\\trefs/tags/0.3.0\\nbbbb\\trefs/tags/0.5.0\\ncccc\\trefs/tags/%s\\n"\n' \
    "$DOMAIN" > "$BR_TAGS"
chmod +x "$BR_TAGS"

# THE PROBE'S MANIFEST (ovation#1081), one per pin the cases below stage, so each
# case reaches the line it is about rather than the probe's own refusal.
br_manifest() {
    printf '.package(url: "https://github.com/danwright32/backstage", exact: "%s"),\n' "$1" > "$WORK/backstage-manifest-$1.swift"
    printf '%s' "$WORK/backstage-manifest-$1.swift"
}

BR_PIN_OUT="$(OVATION_PROJECT_SPEC="$BR_SPEC_BAD" OVATION_BACKSTAGE_TAGS_COMMAND="$BR_TAGS" \
    ./scripts/check-backstage-release.sh 2>&1)"
check "the backstage release watch prints no identity from a pin somebody edited" \
    "$(leaks_in "$BR_PIN_OUT")" "clean"
check "and it really did refuse that pin, so the case reached the line about one" \
    "$(printf '%s' "$BR_PIN_OUT" | grep -c 'CANNOT MEASURE')" "1"

BR_NEW_OUT="$(OVATION_PROJECT_SPEC="$BR_SPEC" OVATION_SENT_MATCH_MANIFEST="$(br_manifest 0.3.0)" \
    OVATION_BACKSTAGE_TAGS_COMMAND="$BR_TAGS" \
    ./scripts/check-backstage-release.sh 2>&1)"
check "and it prints no identity from the tags it listed" "$(leaks_in "$BR_NEW_OUT")" "clean"
check "and it really did find a newer release, so the case reached the lines that list them" \
    "$(printf '%s' "$BR_NEW_OUT" | grep -c 'releases/tag/0.5.0')" "1"

BR_GONE_OUT="$(OVATION_PROJECT_SPEC="$BR_SPEC_GONE" OVATION_SENT_MATCH_MANIFEST="$(br_manifest 0.4.1)" \
    OVATION_BACKSTAGE_TAGS_COMMAND="$BR_TAGS" \
    ./scripts/check-backstage-release.sh 2>&1)"
check "and none from the release list it prints when the pin names no tag" \
    "$(leaks_in "$BR_GONE_OUT")" "clean"
check "and it really did refuse the missing pin, so the case reached that list" \
    "$(printf '%s' "$BR_GONE_OUT" | grep -c 'REFUSED')" "1"

# ---------------------------------------------------------------------------
# THE XCODE PROJECT CURRENCY CHECK (ovation#206). It prints file paths and
# counts, never a line of the project file or of project.yml, and both of those
# carry a client and a venue here, which is where a comment about a real booking
# would sit.
# ---------------------------------------------------------------------------
PROJTREE="$WORK/projtree"
mkdir -p "$PROJTREE/App" "$PROJTREE/Ovation.xcodeproj"
printf '# sources for %s at %s\ntargets:\n  Ovation:\n    sources:\n      - path: App\n' \
    "$CLIENT" "$VENUE" > "$PROJTREE/project.yml"
printf 'struct Listed {}\n' > "$PROJTREE/App/Listed.swift"
printf 'struct Unlisted {}\n' > "$PROJTREE/App/Unlisted.swift"
printf '// %s at %s\n{\n\t\t000000000000000000000001 /* Listed.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Listed.swift; sourceTree = "<group>"; };\n}\n' \
    "$CLIENT" "$VENUE" > "$PROJTREE/Ovation.xcodeproj/project.pbxproj"
check "the Xcode project currency check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_REPO_ROOT="$PROJTREE" OVATION_XCODE_PROJECT="$PROJTREE/Ovation.xcodeproj" ./scripts/check-xcode-project-current.sh 2>&1)")" "clean"
check "and that refusal really did name a file, so the case reached the line that prints" \
    "$(OVATION_REPO_ROOT="$PROJTREE" OVATION_XCODE_PROJECT="$PROJTREE/Ovation.xcodeproj" ./scripts/check-xcode-project-current.sh 2>&1 | grep -c 'App/Unlisted.swift')" "1"

# ---------------------------------------------------------------------------
# THE PACKAGE RESOLUTION CHECK (ovation#421). It prints package identities,
# versions and short revisions, never a line of the file and never a package's
# location, which is a URL and the one free text field in it. The identity is
# planted in the location and in a field SwiftPM does not define, and a
# revision is moved so the refusal reaches the lines that print.
# ---------------------------------------------------------------------------
PRTREE="$WORK/resolutiontree"
PRFILE="Ovation.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
mkdir -p "$PRTREE/$(dirname "$PRFILE")"
git init -q -b main "$PRTREE"
pr_resolution() {
    printf '{\n  "note" : "%s at %s",\n  "pins" : [ { "identity" : "viewinspector", "kind" : "remoteSourceControl", "location" : "https://example.invalid/%s", "state" : { "revision" : "%s", "version" : "0.10.3" } } ],\n  "version" : 3\n}\n' \
        "$CLIENT" "$VENUE" "$CLIENT" "$1" > "$PRTREE/$PRFILE"
}
pr_resolution e9a06346499a3a889165647e3f23f8a7b2609a1c
git -C "$PRTREE" add -- "$PRFILE"
git -C "$PRTREE" -c user.name=Test -c user.email=test@example.invalid commit -q -m resolution
pr_resolution 0000000000000000000000000000000000000abc
check "the package resolution check prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_REPO_ROOT="$PRTREE" ./scripts/check-package-resolution.sh 2>&1)")" "clean"
check "and that refusal really did name the package that moved, so the case reached the line that prints" \
    "$(OVATION_REPO_ROOT="$PRTREE" ./scripts/check-package-resolution.sh 2>&1 | grep -c 'viewinspector: committed at')" "1"

# ---------------------------------------------------------------------------
# THE FINDING REPORTER (ovation#339). It is handed a TITLE and a BODY FILE that
# a workflow composed, and both are free text that could carry anything, so this
# plants an identity in each and asserts that what the script itself prints
# carries neither. It prints issue numbers and counts, which name the finding
# exactly and carry nothing (L15). The tracker is an injected stub that answers
# from a file and writes nowhere, so this reaches nothing real (L2).
# ---------------------------------------------------------------------------
REPORT="$WORK/report"; mkdir -p "$REPORT/bin"
cat > "$REPORT/bin/gh" <<'STUB'
#!/bin/bash
# Answers the lookup with two issues carrying one marker title, so the run takes
# the MANY refusal: that is the outcome which prints the most about what it
# found, and it writes nothing.
    [ "${1:-} ${2:-}" = "issue list" ] && printf '%s' "$OVATION_TEST_LIST_JSON"
    exit 0
STUB
chmod +x "$REPORT/bin/gh"
printf 'A finding about %s at %s.\n' "$CLIENT" "$VENUE" > "$REPORT/body.md"
REPORT_OUT="$(OVATION_GH="$REPORT/bin/gh" \
    OVATION_TEST_LIST_JSON='[{"number":44,"title":"A finding naming '"$CLIENT"'"},{"number":91,"title":"A finding naming '"$CLIENT"'"}]' \
    ./scripts/report-finding.sh stands --title "A finding naming $CLIENT" \
        --body-file "$REPORT/body.md" --comment-file "$REPORT/body.md" 2>&1)"
check "the finding reporter prints no identity from the title or the body it was given" \
    "$(leaks_in "$REPORT_OUT")" "clean"
check "and it really did report a refusal, so the case reached the lines that print" \
    "$(printf '%s' "$REPORT_OUT" | grep -c 'MANY')" "1"

# ---------------------------------------------------------------------------
# THE BROWSER RESTART REPORTER (ovation#352). It prints the run it read, the
# artifact it looked for and how many restarts it found, and it PASSES ON the
# record's own lines to the reporter rather than printing them. The record is
# written by the renderer and names pages under docs/design/, but a run this
# public repository publishes must be checked rather than reasoned about, so the
# record here carries an identity in the one field that is free text (L129). The
# tracker and the reporter are stubs, so this reaches nothing real (L2).
# ---------------------------------------------------------------------------
RESTART="$WORK/restart"; mkdir -p "$RESTART/bin" "$RESTART/payload"
cat > "$RESTART/bin/gh" <<'STUB'
#!/bin/bash
# Lists the artifact and unpacks the staged record. Indented for the reason the
# stub above is: a heredoc's lines are read like a suite's own (L135).
    if [ "${1:-}" = "api" ]; then printf '{"total_count":1,"artifacts":[{"id":1,"name":"browser-restarts"}]}'; exit 0; fi
    dir=""
    while [ "$#" -gt 0 ]; do
        [ "$1" = "--dir" ] && dir="${2:-}"
        shift
    done
    [ -n "$dir" ] && mkdir -p "$dir" && cp "$OVATION_TEST_RECORD" "$dir/browser-restarts.tsv"
    exit 0
STUB
chmod +x "$RESTART/bin/gh"
printf '#!/bin/bash\nexit 1\n' > "$RESTART/bin/reporter"
chmod +x "$RESTART/bin/reporter"
printf '2026-09-15T10:00:00Z\tPage.navigate\t%s at %s\n' "$CLIENT" "$VENUE" > "$RESTART/record.tsv"
RESTART_OUT="$(OVATION_GH="$RESTART/bin/gh" \
    OVATION_REPORT_FINDING="$RESTART/bin/reporter" \
    OVATION_RESTART_RECORD_DIR="$RESTART/out" \
    OVATION_RESTART_RUN_ID=4242 OVATION_RESTART_RUN_BEGAN=2026-09-15T09:00:00Z \
    OVATION_TEST_RECORD="$RESTART/record.tsv" \
    GITHUB_REPOSITORY="danwright32/ovation" \
    ./scripts/report-browser-restarts.sh 2>&1)"
check "the browser restart reporter prints no identity from the record it read" \
    "$(leaks_in "$RESTART_OUT")" "clean"
check "and it really did report an occurrence, so the case reached the lines that print" \
    "$(printf '%s' "$RESTART_OUT" | grep -c 'reported on the issue')" "1" "$RESTART_OUT"

# ---------------------------------------------------------------------------
# THE REVIEW SAMPLES CHECK (ovation#318). It prints the terms it found in a product,
# and those terms are read out of the SOURCES, so a source that named a real client
# would put that name in a CI log of a public repository. The identity is planted in
# the sample source here and the check is driven over staged products, so nothing
# real is read and nothing is built (L2).
# ---------------------------------------------------------------------------
SAMPLES="$WORK/samples"; mkdir -p "$SAMPLES/Ovation/Document" \
    "$SAMPLES/products/Debug/Ovation.app/Contents/MacOS" \
    "$SAMPLES/products/Release/Ovation.app/Contents/MacOS"
printf '#if DEBUG\nlet sample = "%s at %s"\n#endif\n' "$CLIENT" "$VENUE" \
    > "$SAMPLES/Ovation/Document/ReviewSamples.swift"
printf '#if DEBUG\nlet world = "Autumn Concert"\n#endif\n' \
    > "$SAMPLES/Ovation/Document/ReviewSampleWorld.swift"
printf 'x%s at %sx\nxAutumn Concertx\n' "$CLIENT" "$VENUE" \
    > "$SAMPLES/products/Debug/Ovation.app/Contents/MacOS/Ovation"
printf 'x%s at %sx\n' "$CLIENT" "$VENUE" \
    > "$SAMPLES/products/Release/Ovation.app/Contents/MacOS/Ovation"
SAMPLES_OUT="$(OVATION_REPO_ROOT="$SAMPLES" OVATION_PRODUCTS_DIR="$SAMPLES/products" \
    ./scripts/check-review-samples-absent.sh 2>&1)"
check "the review samples check prints no identity from the sources it read" \
    "$(leaks_in "$SAMPLES_OUT")" "clean"
check "and it really did report a leak, so the case reached the lines that print" \
    "$(printf '%s' "$SAMPLES_OUT" | grep -c 'reached the Release')" "1"

# ---------------------------------------------------------------------------
# THE PRIVATE PACKAGE CREDENTIAL (ovation#424). This one holds an actual SECRET,
# which no other script in the set does, and it runs in a workflow whose logs are
# published because this repository is public on purpose. So the question here is
# not only whether it prints Dan's identity, it is whether it prints the TOKEN.
#
# BOTH PATHS ARE DRIVEN, because the refusing one quotes the NAME of the secret
# and the configuring one is handed its VALUE. A test of only the refusal would
# never hold a token at all and would pass without measuring anything (L159).
#
# HOME IS A THROWAWAY, so `git config --global` writes into the temp directory
# and this case cannot touch the real machine's git config (L2).
# ---------------------------------------------------------------------------
PKG_TOKEN="ghp_NOTAREALTOKEN000000000000000000000000"
mkdir -p "$WORK/pkgauth" "$WORK/pkgauth2"
PKG_OUT="$(env HOME="$WORK/pkgauth" CI=1 BACKSTAGE_READ_TOKEN="$PKG_TOKEN" \
    ./scripts/configure-private-package-access.sh 2>&1)"
check "the private package credential step never prints the token it was given" \
    "$(printf '%s' "$PKG_OUT" | grep -c "$PKG_TOKEN")" "0"
check "and it really did configure, so the case reached the line that holds one" \
    "$(grep -c 'insteadOf' "$WORK/pkgauth/.gitconfig" 2>/dev/null)" "1"
check "and it prints no identity either" "$(leaks_in "$PKG_OUT")" "clean"
PKG_REFUSED="$(env HOME="$WORK/pkgauth2" CI=1 BACKSTAGE_READ_TOKEN= \
    ./scripts/configure-private-package-access.sh 2>&1)"
check "the refusal names the secret, and cannot leak a value it never had" \
    "$(printf '%s' "$PKG_REFUSED" | grep -c 'BACKSTAGE_READ_TOKEN is not set')" "1"
check "and the refusal prints no identity" "$(leaks_in "$PKG_REFUSED")" "clean"

# COMPLETENESS, derived from the script inventory rather than from a hand
# written list (ovation#86). A list somebody maintains silently exempts whatever
# nobody remembered to add, and the exempted one is the one this suite exists for
# (L96, L247). The inventory says which scripts can print about real data:
# everything `gated`, because a guard reads the tree and Dan's own files, and
# everything `reads-real-data`. A new one of either fails HERE until it is
# pointed at a fixture above.
# ---------------------------------------------------------------------------
. scripts/lib/script-roles.sh
# WORKFLOW SCRIPTS ARE IN THE SET TOO (ovation#172). This repository is
# PUBLIC on purpose, so a CI log is a published document and a script that
# only ever runs in a workflow prints somewhere MORE public than a gated one,
# not less. Leaving them out was a habit rather than a decision, and a
# category exempted for no recorded reason has no reviewer at all (L129).
MUST_BE_COVERED="$( { roles_with gated; roles_with reads-real-data; roles_with workflow; } | sort -u | tr '\n' ' ' | sed 's/ $//')"
# What this suite actually exercises, read from its own text rather than
# declared beside it, so the two cannot drift (L70).
#
# `select-` IS IN THE PATTERN BECAUSE A ROLE, NOT A NAME, PUTS A SCRIPT IN THE
# SET (ovation#270). scripts/select-xcode.sh is run by a workflow and so must be
# covered, and it is not called check-: it CHANGES which Xcode a machine builds
# with, and a name that reads like an inspection must not modify anything
# (L206). A pattern blind to it would refuse a script this suite covers (L63).
# `report-` joined it for the same reason (ovation#339): scripts/report-finding.sh
# is run by two workflows, so the inventory puts it in the set, and it WRITES to
# the tracker rather than inspecting anything.
# `configure-` joined it on 2026-09-20 for the third instance of the same thing
# (ovation#424): scripts/configure-private-package-access.sh is run by both macOS
# jobs, so the inventory puts it in the set, and it CONFIGURES a credential rather
# than inspecting anything. It is also the only script in the set that holds a
# secret, which is the strongest reason for it to be covered here, not the
# weakest.
EXERCISED="$(grep -oE './scripts/(check|configure|measure|read|report|select)-[a-z-]+\.(sh|py)' "$0" \
    | sed 's|^./scripts/||' | sort -u | tr '\n' ' ' | sed 's/ $//')"
check "every script that can print about real data is covered by this suite" \
    "$EXERCISED" "$MUST_BE_COVERED"

# ---------------------------------------------------------------------------
# THE CI WORKFLOW GUARD (ovation#143). It reads a YAML file and prints job names,
# file names and counts. A workflow is an unlikely place for a client name, which
# is exactly why it is covered: the rule is that every gated script is checked,
# not every gated script somebody thought was risky (L129, L96).
# ---------------------------------------------------------------------------
WF="$WORK/workflows"
mkdir -p "$WF"
# The job key is a plain token ON PURPOSE, because the guard's refusal PRINTS
# the job name and a key with spaces in it would not parse as one: the case would
# then pass without ever reaching the line that prints anything (L159).
cat > "$WF/ci.yml" <<YML
name: A run for $CLIENT at $VENUE
jobs:
  a-job:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - run: echo "$CLIENT at $VENUE"
YML
check "the CI workflow guard prints no identity when it refuses" \
    "$(leaks_in "$(OVATION_WORKFLOW_DIR="$WF" ./scripts/check-ci-workflow.sh 2>&1)")" "clean"
check "and that refusal really did print a job name, so the case reached it" \
    "$(OVATION_WORKFLOW_DIR="$WF" ./scripts/check-ci-workflow.sh 2>&1 | grep -c 'NO TIMEOUT: a-job')" "1"

# ---------------------------------------------------------------------------
# EVERY TEST RUN OF THE IDENTITY GUARD POINTS EVERY SOURCE AT A FIXTURE
# (ovation#278).
#
# This suite promises at its head that it touches no live data, and its own
# guard run above set three of the guard's five sources, so the other two fell
# back to Dan's live store and booking queue on every push. A run that sets SOME
# of a script's seams runs every unset one for real, and nothing looked (L284,
# L2).
#
# So this is the class rather than the instance (L30): every place any suite
# RUNS the real guard must set every source the guard reads. The list is read
# from the guard's own environment lookups rather than typed out here, so a
# source added to the guard tomorrow is covered without anybody remembering
# (L41). The guard's name is assembled from pieces, because a scanner that
# spells out what it hunts for finds itself (L245).
# ---------------------------------------------------------------------------
unfixtured_guard_runs() {
    python3 -B - "$1" "scripts/check-identity-leaks.sh" <<'PYSEAMS'
import glob, os, re, sys
scan_dir, guard_path = sys.argv[1], sys.argv[2]
seams = sorted(set(re.findall(r'os\.environ\.get\("(OVATION_GUARD_[A-Z_]+)"',
                              open(guard_path, encoding="utf-8").read())))
if not seams:
    # A scanner that found no seams would pass every run it reads, which is the
    # silence this check exists to end, so it says so instead (L98).
    print("NO SEAMS FOUND in " + guard_path)
    sys.exit(0)
name = "check-" + "identity-leaks.sh"
direct = ["./scripts/" + name, "bash scripts/" + name, "python3 scripts/" + name]
found = []
for path in sorted(glob.glob(os.path.join(scan_dir, "test-*.sh"))):
    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    target_is_guard = any(re.match(r'^\s*TARGET="scripts/' + re.escape(name) + '"', l)
                          for l in lines)
    for i, line in enumerate(lines):
        if line.lstrip().startswith("#"):
            continue
        runs = any(d in line for d in direct) or bool(
            target_is_guard and re.search(r'\./\$TARGET\b', line))
        if not runs:
            continue
        # The whole command, continuation lines and all, because that is where a
        # run sets its environment.
        start = i
        while start > 0 and lines[start - 1].rstrip().endswith("\\"):
            start -= 1
        command = " ".join(l.strip() for l in lines[start:i + 1])
        missing = [s for s in seams if s + "=" not in command]
        if missing:
            found.append("%s:%d %s" % (os.path.basename(path), i + 1,
                         ",".join(s[len("OVATION_GUARD_"):] for s in missing)))
print(" ".join(found))
PYSEAMS
}

# SEEN TO FAIL, on a staged suite, before it is trusted on the real tree (L1).
SEAMSCAN="$WORK/seamscan"; mkdir -p "$SEAMSCAN"
GUARD_CALL="./scripts/check-""identity-leaks.sh"
printf 'OUT="$(OVATION_GUARD_EXPORT=x \\\n    OVATION_GUARD_SCAN_ROOT=y \\\n    %s 2>&1)"\n' \
    "$GUARD_CALL" > "$SEAMSCAN/test-offender.sh"
printf 'OUT="$(OVATION_GUARD_EXPORT=x \\\n    OVATION_GUARD_CUSTODY_DIR=x \\\n    OVATION_GUARD_STORE=x \\\n    OVATION_GUARD_QUEUE_DIR=x \\\n    OVATION_GUARD_FINGERPRINTS=x \\\n    OVATION_GUARD_CUSTODY_NOTE=x \\\n    OVATION_GUARD_SCAN_ROOT=y \\\n    %s 2>&1)"\n' \
    "$GUARD_CALL" > "$SEAMSCAN/test-clean.sh"
# The custody note arrived with ovation#67. The seam list is DERIVED from the
# guard's own lookups, so it is covered without being named here; this staged run
# sets every source but the note, and proves that derivation reached it (L41).
printf 'OUT="$(OVATION_GUARD_EXPORT=x \\\n    OVATION_GUARD_CUSTODY_DIR=x \\\n    OVATION_GUARD_STORE=x \\\n    OVATION_GUARD_QUEUE_DIR=x \\\n    OVATION_GUARD_FINGERPRINTS=x \\\n    OVATION_GUARD_SCAN_ROOT=y \\\n    %s 2>&1)"\n' \
    "$GUARD_CALL" > "$SEAMSCAN/test-note-unset.sh"
SEAMS_SCANNED="$(unfixtured_guard_runs "$SEAMSCAN")"
check "a guard run that leaves a source unset is reported" \
    "$(printf '%s' "$SEAMS_SCANNED" | grep -c 'test-offender.sh')" "1"
check "a guard run that leaves only the custody note unset is reported, naming it" \
    "$(printf '%s' "$SEAMS_SCANNED" | grep -o 'test-note-unset.sh:[0-9]* CUSTODY_NOTE' | wc -l | tr -d ' ')" "1"
check "and a guard run that sets every source is not" \
    "$(printf '%s' "$SEAMS_SCANNED" | grep -c 'test-clean.sh')" "0"
check "every suite that runs the identity guard points every source at a fixture" \
    "$(unfixtured_guard_runs "scripts")" ""

# ---------------------------------------------------------------------------
# THE MERGED TREE RUN (ovation#1068). It prints which main commit a branch
# breaks, and a commit subject is free text, so it prints the commit's short id,
# date and pull request number and never the subject. Here main's subject and
# the file it refuses carry the fabricated names, and its fixture check prints
# the path only, so anything else that reached the output came from the run.
# ---------------------------------------------------------------------------
# The fixture's check is written from inside its scripts folder, so this file
# never spells a path the coverage assertion above would read as a script it runs.
MERGED_TREE="$WORK/merged-tree"
mkdir -p "$MERGED_TREE/scripts/git-hooks"
(
    cd "$MERGED_TREE/scripts" || exit 1
    printf '#!/bin/bash\ncd "$(dirname "$0")/.." || exit 4\n[ -e app/rule ] && [ -e app/b.txt ] && { echo "REFUSED: app/b.txt"; exit 1; }\nexit 0\n' \
        > check-rule.sh
    chmod +x check-rule.sh
)
printf 'gate_check check-rule.sh "x."\ngate_check check-merged-with-main.sh "y."\n' > "$MERGED_TREE/scripts/git-hooks/pre-push"
printf 'check-rule.sh\tmerged\tReads app/.\ncheck-merged-with-main.sh\texcluded\tIt is this check.\n' \
    > "$MERGED_TREE/scripts/merged-tree-checks.tsv"
# app/ is made again on the branch: checking it out removes the folder main's
# only file in it sat in.
(
    git init -q --bare -b main "$MERGED_TREE.git" && cd "$MERGED_TREE" && git init -q -b main && git remote add origin "$MERGED_TREE.git" && git config user.email t@t && git config user.name t \
        && git config commit.gpgsign false && git add -A && git commit -qm base && git branch feature \
        && mkdir -p app && printf '%s\n' "$CLIENT" > app/rule && git add -A \
        && git commit -qm "Rule for $CLIENT at $VENUE (#7)" \
        && git -C "$MERGED_TREE.git" fetch -q "$MERGED_TREE" main:main && git checkout -q feature \
        && mkdir -p app && printf '%s at %s\n' "$CLIENT" "$VENUE" > app/b.txt && git add -A \
        && git commit -qm "Add $CLIENT"
) >/dev/null 2>&1
MERGED_OUT="$(env -u OVATION_MERGE_WITH -u OVATION_GATE_UNMEASURED OVATION_REPO_ROOT="$MERGED_TREE" ./scripts/check-merged-with-main.sh 2>&1)"
check "the merged tree run prints no identity from main's commit or the file it refuses" \
    "$(leaks_in "$MERGED_OUT")" "clean"
check "and it really did refuse, naming the commit by its pull request" \
    "$(printf '%s' "$MERGED_OUT" | grep -c '^REFUSED'):$(printf '%s' "$MERGED_OUT" | grep -c '(#7)$')" "1:1"

harness_end
