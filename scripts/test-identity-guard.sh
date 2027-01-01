#!/bin/bash
# The identity guard must find real names anywhere in the tree, must REFUSE when
# it has nothing to look for, and must not fire on ordinary prose.
#
# ovation#5. The repository is PUBLIC for the whole build, and Ovation's whole
# subject matter is real clients, real venues and real vendors.
#
# THE DESIGN THIS DELIBERATELY DOES NOT COPY. The port source's guard reads its
# needles from a machine local list. On this Mac that list did not exist, so it
# reported `noList`, examined nothing, and a real venue name sat in four test
# files the whole time (L217). Ovation DERIVES its needles from the populations
# that actually exist, and an empty derivation is a REFUSAL, not a clean report.
#
# FIXTURE NAMES CARRY A MARKER NO REAL BUSINESS WOULD USE, and that is not
# fussiness. The first version invented plausible names, and one of them,
# a two word seasonal one, COLLIDED with a real shoot name: the guard flagged this
# very file on its first real run against Dan's export. An invented fixture that
# looks realistic is one draw from the same distribution as the real data (L48).
#
# The colliding value is NOT named here either. Writing it into the comment that
# explains the collision puts it straight back into the tree, which is exactly
# what happened on the first attempt at this fix.
#
# Every case runs against throwaway trees and throwaway needle sources. Nothing
# reads Dan's real export except the one case that deliberately does, and that
# case prints counts only (L2, and the privacy floor in ovation#6).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "identity guard tests" 172

TARGET="scripts/check-identity-leaks.sh"
require_target "$TARGET"
harness_temp_dir WORK

# A stand-in export carrying the same field names as the real one.
make_export() {
    cat > "$1" <<JSON
{"version":3,"exportedAt":"2026-01-01T00:00:00Z",
 "clients":[{"id":"c1","displayName":"Zzfixture Chorale","contractEmail":"info@zzfixture-chorale.invalid","email":"x@y.com"},
            {"id":"c2","displayName":"Qqfixture Ensemble","contractEmail":"a@qqfixture-ensemble.invalid","email":""}],
 "venues":[{"id":"v1","name":"Zzfixture Hall"}],
 "bookings":[{"id":"b1","clientId":"c1","clientDisplayName":"Zzfixture Chorale","venueName":"Zzfixture Hall","shootName":"Zzfixture Concert"}]}
JSON
}
tree() { [ -n "$WORK" ] || exit 1; local d="$WORK/$1"; rm -rf "$d"; mkdir -p "$d"; printf '%s\n' "$d"; }
# Whether the output said a thing, as yes or no, so a check reads as a sentence.
says() { if grep -qiF "$2" <<< "$1"; then echo yes; else echo no; fi; }

EXPORT="$WORK/export.json"; make_export "$EXPORT"
# A fingerprint of a number reserved for fiction (555 0100 to 0199), never a real
# one: a suite holding a real private value would publish it (L155). Assembled
# from pieces so this file carries no ten digit run of its own.
FAKE_DIGITS="212""555""0199"
FINGERPRINTS="$WORK/fingerprints.txt"
python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest(), "a fictional number")' \
    "$FAKE_DIGITS" > "$FINGERPRINTS"
run_guard() {
    OVATION_GUARD_EXPORT="${2-$EXPORT}" \
    OVATION_GUARD_CUSTODY_DIR="${3-$WORK/nocustody}" \
    OVATION_GUARD_STORE="${4-$WORK/nostore/Ovation.store}" \
    OVATION_GUARD_QUEUE_DIR="${5-$WORK/noqueue}" \
    OVATION_GUARD_FINGERPRINTS="${6-$FINGERPRINTS}" \
    OVATION_GUARD_CUSTODY_NOTE="${7-$WORK/nonote.md}" \
    OVATION_GUARD_SCAN_ROOT="$1" \
        "./$TARGET" 2>&1
}

# A store shaped the way Core Data writes one: table per entity, prefixed and
# uppercased. Built through python's own sqlite3 so the suite needs no CLI, and
# so it runs wherever the guard itself runs.
make_store() {
    python3 - "$1" <<'PYSTORE'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("CREATE TABLE ZCLIENT (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT, ZEMAIL TEXT, ZCONTRACTEMAIL TEXT)")
db.execute("INSERT INTO ZCLIENT VALUES (1, 'Wwfixture Players', 'box@wwfixture-players.invalid', '')")
db.execute("CREATE TABLE ZEXPENSE (Z_PK INTEGER PRIMARY KEY, ZVENDOR TEXT)")
db.execute("INSERT INTO ZEXPENSE VALUES (1, 'Vvfixture Camera Supply')")
db.commit()
db.close()
PYSTORE
}

# 1. A clean tree passes, and says how many needles it actually used, so a run
#    that examined almost nothing cannot read as a thorough one.
T1="$(tree clean)"; printf 'ordinary source code\nlet x = 1\n' > "$T1/a.swift"
OUT1="$(run_guard "$T1")"; ST1=$?
check "a clean tree passes" "$ST1" "0" "$OUT1"
check "and it reports how many needles it derived" \
    "$(printf '%s' "$OUT1" | grep -cE '[0-9]+ needle')" "1"
check "and how many files it examined" \
    "$(printf '%s' "$OUT1" | grep -cE '[0-9]+ file')" "1"

# 1b. ovation#394. A HIT ONLY IN IGNORED OUTPUT NAMES ITS REMEDY. Browser snapshots
#     written into a gitignored folder carried real values off a rendered page, and
#     the refusal blocked every push ten days later, naming files nobody made
#     deliberately, with the remedy left for somebody to work out. It still refuses,
#     since the guard reads ignored files on purpose, but it says what to do.
T1B="$(tree ignored-output)"
( cd "$T1B" && git init -q -b main && printf '.playwright-mcp/\n' > .gitignore \
  && mkdir -p .playwright-mcp && printf 'snapshot of Zzfixture Chorale\n' > .playwright-mcp/page.md \
  && printf 'ordinary source\n' > a.swift ) >/dev/null 2>&1
OUT1B="$(run_guard "$T1B")"; ST1B=$?
check "a real identity only in gitignored output is still refused" \
    "$([ "$ST1B" -ne 0 ] && echo refused || echo passed)" "refused" "$OUT1B"
check "and it says every match is in files git ignores" \
    "$(says "$OUT1B" "every file named above is ignored by git")" "yes"
check "and it names the folder to delete" "$(says "$OUT1B" "rm -rf .playwright-mcp")" "yes"
( cd "$T1B" && printf 'let v = "Zzfixture Chorale"\n' > b.swift ) >/dev/null 2>&1
OUT1B2="$(run_guard "$T1B")"
check "and a match in a file that is not ignored gets no such advice" \
    "$(says "$OUT1B2" "every file named above is ignored by git")" "no"

# 2. A client name in a TRACKED file is caught.
T2="$(tree tracked)"; printf 'let venue = "Zzfixture Chorale"\n' > "$T2/a.swift"
OUT2="$(run_guard "$T2")"; ST2=$?
check "a client display name in the tree is caught" \
    "$([ "$ST2" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT2"
check "and it names the FILE" "$(printf '%s' "$OUT2" | grep -c "a.swift")" "1"

# 3. AND IT NEVER PRINTS THE NAME. The guard's own output goes into transcripts,
#    scrollback and the end of turn review, by a route no file scanner inspects
#    (L222). Counts, paths and field names only.
check "and it does NOT print the name it found" \
    "$(printf '%s' "$OUT2" | grep -c "Zzfixture")" "0"
check "nor the venue name" "$(printf '%s' "$OUT2" | grep -c "Zzfixture Hall")" "0"
check "nor a contract email" "$(printf '%s' "$OUT2" | grep -c "zzfixture-chorale")" "0"

# 4. A name in a GITIGNORED file is caught too. The highest risk content on this
#    disk is exactly what .gitignore excludes, and a guard built on `git
#    ls-files` reads "do not track" as "do not look" (L250, L234).
T4="$(tree ignored)"
mkdir -p "$T4/.receipt-samples"
printf '.receipt-samples\n' > "$T4/.gitignore"
printf 'vendor: Zzfixture Hall\n' > "$T4/.receipt-samples/r.txt"
OUT4="$(run_guard "$T4")"; ST4=$?
check "a name inside a gitignored file is still found" \
    "$([ "$ST4" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT4"

# 5. Nested checkouts are skipped BY NAME. A recursive walk otherwise scans a
#    second full copy of everything, and Overture's .claude/worktrees proves they
#    exist in this estate (L234).
T5="$(tree nested)"
mkdir -p "$T5/.git/objects" "$T5/.claude/worktrees/agent-1"
printf 'Zzfixture Chorale\n' > "$T5/.git/objects/blob"
printf 'Zzfixture Chorale\n' > "$T5/.claude/worktrees/agent-1/copy.swift"
printf 'clean\n' > "$T5/ok.swift"
OUT5="$(run_guard "$T5")"; ST5=$?
check "a nested checkout is not scanned" "$ST5" "0" "$OUT5"

# 6. THE REFUSAL THAT MATTERS MOST. An empty needle set must refuse NAMING the
#    emptiness. Through Phases 0b, 3 and 4, exactly when real receipts are on
#    this disk, a store derived needle set is near empty, and a guard that
#    reported clean would be examining almost nothing (L98, L214).
EMPTY="$WORK/empty.json"; printf '{"version":3,"clients":[],"venues":[],"bookings":[]}\n' > "$EMPTY"
T6="$(tree emptyneedles)"; printf 'Zzfixture Chorale\n' > "$T6/a.swift"
OUT6="$(run_guard "$T6" "$EMPTY")"; ST6=$?
check "a run that derived ZERO needles is refused" \
    "$([ "$ST6" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT6"
check "and it names the emptiness rather than reporting clean" \
    "$(printf '%s' "$OUT6" | grep -ci "no needles")" "1"
check "and it never claims nothing was found" \
    "$(printf '%s' "$OUT6" | grep -c "No derived identity appears")" "0"

# 7. An UNREADABLE source is CANNOT MEASURE, not a pass and not zero needles.
T7="$(tree unreadable)"
OUT7="$(run_guard "$T7" "$WORK/does-not-exist.json")"; ST7=$?
check "an unreadable needle source does not pass" \
    "$([ "$ST7" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT7"
check "and it says it could not measure, distinctly from finding nothing" \
    "$(printf '%s' "$OUT7" | grep -ci "cannot measure")" "1"

# 8. THE FALSE POSITIVE MEASURED ON THIS REPOSITORY, 2026-09-05. A trial run over
#    the six tracked files matched once: a six character single word client name
#    that is also an ordinary English word, inside a sentence about something
#    else. A substring match over needles derived from real business names WILL
#    over match, and an over match reads exactly like the feature working (L104).
#    So the guard must be tested against what it has to PRESERVE.
STOPWORDS="$WORK/stop.json"
cat > "$STOPWORDS" <<'JSON'
{"version":3,"clients":[{"id":"c1","displayName":"Stored","contractEmail":"a@b.com","email":""}],
 "venues":[{"id":"v1","name":"Counted"}],"bookings":[]}
JSON
T8="$(tree prose)"
printf 'The value is stored in the database and counted once.\nSee storedProcedure and countedRows.\n' > "$T8/notes.md"
OUT8="$(run_guard "$T8" "$STOPWORDS")"; ST8=$?
check "ordinary prose containing a name-shaped common word does not fire" "$ST8" "0" "$OUT8"

# 9. But the SAME word as a genuine standalone occurrence still fires, so the
#    specificity rule cannot simply be "ignore short names".
T9="$(tree exact)"
printf 'client: Stored\n' > "$T9/x.txt"
OUT9="$(run_guard "$T9" "$STOPWORDS")"; ST9=$?
check "a short name is still caught where it stands alone" \
    "$([ "$ST9" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT9"

# 10. A multi word name is matched as a phrase, not as its separate words. Half a
#     name is not the name, and matching on it would fire constantly.
T10="$(tree partial)"
printf 'the ensemble met at the hall\n' > "$T10/y.txt"
OUT10="$(run_guard "$T10")"; ST10=$?
check "half of a multi word name does not fire" "$ST10" "0" "$OUT10"

# 11. The custody snapshot is a needle source too, because it carries the same
#     names as the live export and outlives it (plan 0.3).
CUST="$WORK/custody"; mkdir -p "$CUST"
make_export "$CUST/downbeat-export-v3-2026-09-05.json"
T11="$(tree custody)"; printf 'Qqfixture Ensemble\n' > "$T11/z.txt"
OUT11="$(run_guard "$T11" "$WORK/nosuch-but-custody-exists.json" "$CUST")"
ST11=$?
check "names are derived from the custody snapshot as well as the export" \
    "$([ "$ST11" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT11"

# 12. A PLACEHOLDER IS NOT AN IDENTITY, and must never become a needle.
#
#     Found on the first real run against Dan's data. The guard refused on
#     PRD.md, twice on one line. The needle was "TBD": one of the nineteen real
#     bookings carries venueName "TBD" because its venue is not decided yet, and
#     the PRD says TBD twice in ordinary prose meaning exactly that.
#
#     The fix is the RULE, not an exemption naming PRD.md (L362). A placeholder
#     is a value the data uses to mean "not set". It identifies nobody, it is by
#     construction a common word, and searching for it can only ever produce
#     noise, in every file, for ever.
PLACEHOLDER="$WORK/placeholder.json"
cat > "$PLACEHOLDER" <<'JSON'
{"version":3,"clients":[{"id":"c1","displayName":"Zzfixture Chorale","contractEmail":"a@zz.invalid","email":""}],
 "venues":[{"id":"v1","name":"TBD"}],
 "bookings":[{"id":"b1","clientId":"c1","clientDisplayName":"Zzfixture Chorale","venueName":"TBD","shootName":"N/A"}]}
JSON
T12="$(tree placeholder)"
printf 'The cost is TBD, see 9.1. The count is TBD, see 9.2.
Status: N/A
Owner: Unknown
' > "$T12/notes.md"
OUT12="$(run_guard "$T12" "$PLACEHOLDER")"; ST12=$?
check "placeholder values in the data do not become needles" "$ST12" "0" "$OUT12"
check "and the guard SAYS it dropped them, so coverage is not overstated" \
    "$(if grep -qi "placeholder" <<< "$OUT12"; then echo yes; else echo no; fi)" "yes"

# 13. But a real name in the SAME export is still caught, so the placeholder
#     filter cannot have simply emptied the needle set (L159).
T13="$(tree placeholder_real)"
printf 'client: Zzfixture Chorale
' > "$T13/x.txt"
OUT13="$(run_guard "$T13" "$PLACEHOLDER")"; ST13=$?
check "and a real name from that same export is still caught" \
    "$([ "$ST13" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT13"

# 14. An export of NOTHING BUT placeholders derives no needles at all, and that
#     is the refusal, not a clean report. Otherwise the filter becomes a way to
#     silently empty the guard.
ALLPLACEHOLDER="$WORK/allplaceholder.json"
cat > "$ALLPLACEHOLDER" <<'JSON'
{"version":3,"clients":[],"venues":[{"id":"v1","name":"TBD"}],
 "bookings":[{"id":"b1","venueName":"Unknown","shootName":"N/A"}]}
JSON
T14="$(tree allplaceholder)"; printf 'TBD
' > "$T14/y.txt"
OUT14="$(run_guard "$T14" "$ALLPLACEHOLDER")"; ST14=$?
check "an export of nothing but placeholders is REFUSED, not reported clean" \
    "$([ "$ST14" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT14"

# ---------------------------------------------------------------------------
# TWO KINDS OF CANNOT MEASURE, AND THEY ARE NOT THE SAME EVENT (ovation#135).
#
# The needles are derived from Dan's live Downbeat export and from the custody
# snapshots, both of which live OUTSIDE the repository. A machine that has
# neither, a fresh clone, a second Mac or a CI runner, cannot answer this
# question and never could. A machine that HAS them and still cannot read one has
# something wrong with it.
#
# Those were one outcome, exit 2, and the gate turned both into "a real identity
# appears in the tree. Push refused.", which is a refusal nobody can act on and
# the shape that teaches people to reach for an override (L11, L148, L36).
#
# So they are separate codes with separate sentences: 2 for a machine that was
# never equipped, which a gate may allow through while saying what went
# unchecked, and 4 for one that was and failed anyway, which a gate refuses.
NOEXPORT="$WORK/no-such-export.json"
NOCUSTODY="$WORK/no-such-custody"
T135="$(tree cannotmeasure)"; printf 'ordinary source\n' > "$T135/a.swift"

OUT135A="$(run_guard "$T135" "$NOEXPORT" "$NOCUSTODY")"; ST135A=$?
check "a machine with neither source answers CANNOT MEASURE, never equipped" "$ST135A" "2" "$OUT135A"
check "and it says this machine never had the sources" \
    "$(printf '%s' "$OUT135A" | grep -ci 'never')" "1"
check "and it does not read as a pass" \
    "$(printf '%s' "$OUT135A" | grep -c 'CANNOT MEASURE')" "1"

# EQUIPPED AND BROKEN: the custody directory is here, so this machine was
# expected to be able to answer, and a source it holds cannot be read.
CUSTODY135="$WORK/custody135"; rm -rf "$CUSTODY135"; mkdir -p "$CUSTODY135"
printf 'not json at all\n' > "$CUSTODY135/snapshot.json"
OUT135B="$(run_guard "$T135" "$NOEXPORT" "$CUSTODY135")"; ST135B=$?
check "a machine that HAS a source it cannot read is a different outcome" "$ST135B" "4" "$OUT135B"
check "and it says the sources are here, so the fault is on this machine" \
    "$(printf '%s' "$OUT135B" | grep -ci 'on this machine')" "1"

# AND THE MISSING LIVE EXPORT ON AN EQUIPPED MACHINE IS THAT SAME OUTCOME.
# Dan's Mac has the custody directory, so an absent export there means something
# is wrong rather than that this machine was never able to look.
CUSTODY135B="$WORK/custody135b"; rm -rf "$CUSTODY135B"; mkdir -p "$CUSTODY135B"
cp "$EXPORT" "$CUSTODY135B/snapshot.json"
OUT135C="$(run_guard "$T135" "$NOEXPORT" "$CUSTODY135B")"; ST135C=$?
check "an absent live export on a machine holding custody data is refused" "$ST135C" "4" "$OUT135C"
check "and it names the export as the source that was missing" \
    "$(printf '%s' "$OUT135C" | grep -ci 'export')" "1"

# THE TWO SENTENCES ARE DIFFERENT. Two outcomes given one wording are one
# outcome in practice, whatever their exit codes say (L11, L260).
check "the two cannot measure sentences are not the same words" \
    "$([ "$(printf '%s' "$OUT135A" | head -1)" = "$(printf '%s' "$OUT135B" | head -1)" ] \
        && echo same || echo different)" "different"


# ---------------------------------------------------------------------------
# THE GUARD SAYS WHICH POPULATIONS IT CONSULTED (ovation#23).
#
# It reported "Derived 110 needles, examined 37 files, no derived identity
# appears anywhere", which reads as thorough while saying nothing about WHICH
# populations it looked at. Three more arrive later (Ovation's own store, vendor
# names off receipts, the Downbeat handoff queue), and a guard that never started
# consulting one produces an identical looking pass over a shrinking share of the
# real names (L98, L389). So coverage is STATED rather than inferred.
# EVERY RECURSIVE DELETE BELOW IS UNDER $WORK, and that is checked once here
# rather than trusted four times: an empty $WORK turns `rm -rf "$WORK/store23"`
# into a delete at the root, and `set -u` does not catch it because an empty
# parameter is set (L5). `tree()` above guards itself for the same reason.
[ -n "${WORK:-}" ] || { echo "REFUSED: no temp directory"; exit 1; }

T23="$(tree populations)"; printf 'nothing here\n' > "$T23/a.txt"
OUT23A="$(run_guard "$T23")"; ST23A=$?
check "a clean run still passes" "$ST23A" "0" "$OUT23A"
check "and it names the export population" "$(says "$OUT23A" "downbeat-export")" "yes"
check "and the custody population" "$(says "$OUT23A" "custody")" "yes"
check "and Ovation's own store" "$(says "$OUT23A" "ovation-store")" "yes"
check "and the booking handoff queue" "$(says "$OUT23A" "booking-queue")" "yes"
check "a population with nothing here says so rather than reading as consulted" \
    "$(says "$OUT23A" "not present here")" "yes"

# THE STORE IS A NEEDLE SOURCE the moment one exists.
STORE23="$WORK/store23"; rm -rf "$STORE23"; mkdir -p "$STORE23"
make_store "$STORE23/Ovation.store"
T23B="$(tree storeleak)"; printf 'a note about Wwfixture Players\n' > "$T23B/a.txt"
OUT23B="$(run_guard "$T23B" "$EXPORT" "" "$STORE23/Ovation.store")"; ST23B=$?
check "a client name in Ovation's own store is a needle" "$ST23B" "1" "$OUT23B"
check "and the file that carries it is named" "$(says "$OUT23B" "a.txt")" "yes"
check "and the name itself is NOT printed" "$(says "$OUT23B" "Wwfixture")" "no"

# A STORE WHOSE NAME A URL WOULD CUT (ovation#666, L740). The copy is opened
# through an sqlite URI, where "#" ends the path and "?" starts the options, so a
# path pasted in unencoded opens a different, empty file and the store's names
# are never read.
STORE23H="$WORK/store23 #2"; rm -rf "$STORE23H"; mkdir -p "$STORE23H"
make_store "$STORE23H/Ovation #2 100% ?.store"
OUT23H="$(run_guard "$T23B" "$EXPORT" "" "$STORE23H/Ovation #2 100% ?.store")"; ST23H=$?
check "a store under a name with a hash, a percent and a question mark is still read" "$ST23H" "1" "$OUT23H"
check "and the leak it finds is the client name, in the file that carries it" \
    "$(says "$OUT23H" "a.txt")" "yes"

T23C="$(tree vendorleak)"; printf 'bought from Vvfixture Camera Supply\n' > "$T23C/a.txt"
OUT23C="$(run_guard "$T23C" "$EXPORT" "" "$STORE23/Ovation.store")"; ST23C=$?
check "a VENDOR name out of the store is a needle too" "$ST23C" "1" "$OUT23C"

T23D="$(tree storeclean)"; printf 'nothing to see\n' > "$T23D/a.txt"
OUT23D="$(run_guard "$T23D" "$EXPORT" "" "$STORE23/Ovation.store")"; ST23D=$?
check "a store with no leak still passes" "$ST23D" "0" "$OUT23D"
check "and the store is reported as consulted" "$(says "$OUT23D" "ovation-store: consulted")" "yes"

# A STORE THAT IS THERE AND CANNOT BE READ IS CANNOT MEASURE, NEVER ZERO. This is
# the whole shape the issue exists for: the sources it does read are real, so it
# never refuses, and it simply covers less than its output suggests.
BAD23="$WORK/badstore"; rm -rf "$BAD23"; mkdir -p "$BAD23"
printf 'not a database\n' > "$BAD23/Ovation.store"
OUT23E="$(run_guard "$T23D" "$EXPORT" "" "$BAD23/Ovation.store")"; ST23E=$?
check "a store present and unreadable REFUSES rather than scoring zero" "$ST23E" "4" "$OUT23E"
check "and it says which population it could not read" "$(says "$OUT23E" "ovation-store")" "yes"

# A STORE WITH NO RECOGNISABLE TABLE is the same answer, and it is the likeliest
# way this breaks: the guard reads Core Data's own table naming, and a schema
# that moves would otherwise silently derive nothing (L217).
EMPTY23="$WORK/emptystore"; rm -rf "$EMPTY23"; mkdir -p "$EMPTY23"
python3 -c "import sqlite3,sys; db=sqlite3.connect(sys.argv[1]); db.execute('CREATE TABLE ZSOMETHINGELSE (Z_PK INTEGER)'); db.commit()" "$EMPTY23/Ovation.store"
OUT23F="$(run_guard "$T23D" "$EXPORT" "" "$EMPTY23/Ovation.store")"; ST23F=$?
check "a store with no client table REFUSES rather than deriving nothing" "$ST23F" "4" "$OUT23F"

# THE LIVE STORE IS READ WITHOUT ANYTHING BEING WRITTEN BESIDE IT (ovation#276).
#
# The guard opened Dan's store with `mode=ro`, under a docstring saying a guard
# must not write to it. A read only connection to a store in WAL mode still
# rewrites the index file beside it, measured on the live store on 2026-09-13, so
# every push touched live data and another run's live data check refused.
#
# THE FIXTURE IS THE STATE THE APP LEAVES BEHIND, not a tidy database: a WAL
# holding a change the main file does not, and its index, with no connection
# open. A tidy store has no WAL to recover and passes whatever the guard does
# (L159). The name planted here exists ONLY in the WAL, so a fix that stops
# writing by ignoring the WAL, which SQLite's immutable flag does, fails the
# needle check instead of passing both (L215).
make_wal_store() {
    python3 - "$1" <<'PYWAL'
import os, shutil, sqlite3, sys
dest = sys.argv[1]
building = dest + ".building"
os.makedirs(building, exist_ok=True)
live = os.path.join(building, "Ovation.store")
db = sqlite3.connect(live)
db.execute("PRAGMA journal_mode=WAL")
db.execute("PRAGMA wal_autocheckpoint=0")
db.execute("CREATE TABLE ZCLIENT (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT, ZEMAIL TEXT, ZCONTRACTEMAIL TEXT)")
db.execute("CREATE TABLE ZEXPENSE (Z_PK INTEGER PRIMARY KEY, ZVENDOR TEXT)")
db.commit()
db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
db.execute("INSERT INTO ZCLIENT VALUES (1, 'Uufixture Walonly Quartet', '', '')")
db.commit()
# Copied while the writer is still open, so the copies keep the WAL and its index
# exactly as an app that persists its WAL leaves them after it closes.
for suffix in ("", "-wal", "-shm"):
    shutil.copy2(live + suffix, dest + suffix)
db.close()
shutil.rmtree(building)
PYWAL
}
# Every byte and modification time of the store, its WAL and its index, read as
# plain files, so taking the fingerprint cannot itself change them.
store_fingerprint() {
    python3 -c 'import hashlib, os, sys
p = sys.argv[1]
for suffix in ("", "-wal", "-shm"):
    f = p + suffix
    if os.path.exists(f):
        st = os.stat(f)
        print(suffix or "store", hashlib.sha256(open(f, "rb").read()).hexdigest(), st.st_mtime_ns, st.st_size)
    else:
        print(suffix or "store", "absent")' "$1"
}
WAL23="$WORK/walstore"; rm -rf "$WAL23"; mkdir -p "$WAL23"
make_wal_store "$WAL23/Ovation.store"
# The fixture's own shape, checked on a SCRATCH COPY, so nothing has opened the
# fixture itself before its fingerprint is taken.
SCRATCH23="$WORK/walscratch"; rm -rf "$SCRATCH23"; mkdir -p "$SCRATCH23"
cp -p "$WAL23/Ovation.store" "$WAL23/Ovation.store-wal" "$WAL23/Ovation.store-shm" "$SCRATCH23/"
check "the fixture store holds a change only in its WAL, as the app leaves its store" \
    "$(python3 -c 'import os, sqlite3, sys
p = sys.argv[1]
has_wal = os.path.getsize(p + "-wal") > 0 and os.path.exists(p + "-shm")
in_main_file = sqlite3.connect("file:%s?immutable=1" % p, uri=True).execute("SELECT count(*) FROM ZCLIENT").fetchone()[0]
print("yes" if has_wal and in_main_file == 0 else "no")' "$SCRATCH23/Ovation.store")" "yes"
BEFORE23="$(store_fingerprint "$WAL23/Ovation.store")"
T23W="$(tree walleak)"; printf 'a set by Uufixture Walonly Quartet\n' > "$T23W/a.txt"
OUT23W="$(run_guard "$T23W" "$EXPORT" "" "$WAL23/Ovation.store")"; ST23W=$?
AFTER23="$(store_fingerprint "$WAL23/Ovation.store")"
check "a name that exists only in the store's WAL is still a needle" "$ST23W" "1" "$OUT23W"
check "and the guard left the store, its WAL and its index exactly as they were" \
    "$([ "$BEFORE23" = "$AFTER23" ] && echo untouched || echo changed)" "untouched"
check "and the WAL-only name itself is not printed" "$(says "$OUT23W" "Uufixture")" "no"

# THE HANDOFF QUEUE, which is present on this machine already.
QUEUE23="$WORK/queue23"; rm -rf "$QUEUE23"; mkdir -p "$QUEUE23"
cat > "$QUEUE23/B1D4F0E2-8C3A-4F1B-9E77-0A2C6D5E4F31.json" <<'QJSON'
{"version":3,"committedAt":"2026-09-06T15:00:00Z",
 "booking":{"id":"B1D4F0E2-8C3A-4F1B-9E77-0A2C6D5E4F31","clientDisplayName":"Yyfixture Sinfonia","venueName":"Yyfixture Hall","shootName":"A concert"},
 "client":{"id":"c1","displayName":"Yyfixture Sinfonia","email":"box@yyfixture.invalid"}}
QJSON
T23G="$(tree queueleak)"; printf 'about Yyfixture Sinfonia\n' > "$T23G/a.txt"
OUT23G="$(run_guard "$T23G" "$EXPORT" "" "" "$QUEUE23")"; ST23G=$?
check "a client name in a queued booking is a needle" "$ST23G" "1" "$OUT23G"

printf 'not json at all\n' > "$QUEUE23/C2E5A1F3-9D4B-4A22-B5E6-1F2A3B4C5D6E.json"
OUT23H="$(run_guard "$T23D" "$EXPORT" "" "" "$QUEUE23")"; ST23H=$?
check "a queued record that cannot be read REFUSES rather than being skipped" "$ST23H" "4" "$OUT23H"

# ---------------------------------------------------------------------------
# A PRIVATE VALUE CAUGHT BY ITS FINGERPRINT (ovation#167).
#
# Dan's phone number sat in two committed design files of this public repository
# and nothing looked for it: every needle above comes from client, venue and
# vendor records, and Dan is in none of them. The guard cannot carry the number
# in order to look for it, because the guard is published too, so it carries a
# SHA-256 of the digits and compares every phone shaped run of digits in the tree
# against it.
#
# A FINGERPRINT NEEDS NO LOCAL DATA, so unlike the needles it is checked on every
# machine, a CI runner included, and a hit refuses there as well.
# ---------------------------------------------------------------------------
TF1="$(tree fingerprint)"; printf 'call (212) 555 0199 for access\n' > "$TF1/notes.md"
OUTF1="$(run_guard "$TF1" "$NOEXPORT" "$NOCUSTODY")"; STF1=$?
check "a fingerprinted number is refused on a machine with no needle source at all" "$STF1" "1" "$OUTF1"

TF2="$(tree fingerprintspacing)"
printf 'tel 212-555-0199\n' > "$TF2/a.txt"
printf 'tel 212.555.0199\n' > "$TF2/b.txt"
printf 'tel +1 212 555 0199\n' > "$TF2/c.txt"
printf 'tel %s\n' "$FAKE_DIGITS" > "$TF2/d.txt"
OUTF2="$(run_guard "$TF2" "$NOEXPORT" "$NOCUSTODY")"
check "and it is found however the number is spaced, in each of four files" \
    "$(printf '%s' "$OUTF2" | grep -cE '^ +[abcd]\.txt ')" "4"
check "and the digits themselves are never printed" \
    "$(printf '%s\n%s' "$OUTF1" "$OUTF2" | grep -c '0199')" "0"

# WHAT IT MUST PRESERVE (L104): digits inside a longer number, an invoice number
# and a date are not a phone number, so a tree holding only those is not refused.
TF4="$(tree fingerprintpreserve)"
printf 'order 9%s1\ninvoice 1123\nissued 2026-09-14\n' "$FAKE_DIGITS" > "$TF4/a.txt"
OUTF4="$(run_guard "$TF4" "$NOEXPORT" "$NOCUSTODY")"; STF4=$?
check "digits inside a longer number, an invoice number and a date are not a match" "$STF4" "2" "$OUTF4"

# THE DEFAULT IS THE COMMITTED FILE, and it holds at least one fingerprint. Read
# through the guard's own module rather than by running it without the seam,
# because every run of the guard in a suite must point every source somewhere
# (test-output-privacy.sh, ovation#278).
check "by default the guard reads the committed fingerprint file, and it is not empty" \
    "$(env -u OVATION_GUARD_FINGERPRINTS python3 -B - "$TARGET" <<'PYDEFAULT'
import importlib.util, os, sys
from importlib.machinery import SourceFileLoader
loader = SourceFileLoader("guard", sys.argv[1])
spec = importlib.util.spec_from_loader("guard", loader)
guard = importlib.util.module_from_spec(spec)
loader.exec_module(guard)
problems = []
found = guard.read_fingerprints(guard.FINGERPRINTS, problems)
print(os.path.relpath(guard.FINGERPRINTS, os.getcwd()), "yes" if found and not problems else "no")
PYDEFAULT
)" "docs/privacy-fingerprints.txt yes"

# A MISSING FINGERPRINT FILE IS ITS OWN REFUSAL. It is committed, so its absence
# is a fault in the tree, never a machine that was not equipped (L11, L98).
TF6="$(tree fingerprintmissing)"; printf 'nothing\n' > "$TF6/a.txt"
OUTF6="$(run_guard "$TF6" "$EXPORT" "" "" "" "$WORK/no-such-fingerprints.txt")"; STF6=$?
check "a missing fingerprint file refuses as a fault rather than passing" "$STF6" "4" "$OUTF6"
check "and it says the fingerprints are what could not be read" \
    "$(printf '%s' "$OUTF6" | grep -c 'CANNOT MEASURE: the fingerprint file could not be read')" "1"

# CUSTODY CSV FILES ARE A NEEDLE SOURCE (ovation#67). The three QuickBooks
# exports and the Freshbooks history are CSV, recorded in docs/CUSTODY.md, and
# until this the guard read only the custody folder's JSON, so a client named in
# them alone could be committed with nothing looking. The files come from the
# NOTE, the same record check-custody-files.sh verifies, so there is no second
# list. The fixtures are synthetic and shaped like the measured exports: three
# preamble lines and an empty one above the header, "Name" on the invoice list,
# "Client full name" on the sales lines, "Client Name" on the Freshbooks file.
CSVDIR="$WORK/csvcustody"; mkdir -p "$CSVDIR"
printf 'Zzfixture Studio,,,,,,,\r\nInvoice List by Date,,,,,,,\r\n"January 1-September 29, 2026",,,,,,,\r\n\r\nDate,Transaction type,Num,Name,Memo,Due date,Amount,Open balance\r\n1/19/2026,Invoice,1001,"Yyfixture Consort, Ltd",,2/18/2026,100.00,0.00\r\nTOTAL,,,,,,$100.00,$0.00\r\n' \
    > "$CSVDIR/list.csv"
printf 'Zzfixture Studio,,,,,,,,,\r\nSales by Product/Service Detail,,,,,,,,,\r\n"January 1-September 29, 2026",,,,,,,,,\r\n\r\n,Transaction date,Transaction type,Num,Client full name,Description,Quantity,Sales price,Amount,Balance\r\nPhotography,,,,,,,,,\r\n,1/19/2026,Invoice,1001,Xxfixture Voices,an ordinary description,1.00,100.00,100.00,100.00\r\n' \
    > "$CSVDIR/lines.csv"
printf 'Client Name,Invoice #,Item Name\r\nUufixture Players,7,an ordinary item\r\n' > "$CSVDIR/history.csv"
# The Invoices and Received Payments shape: no name column, the client only in
# group headings, no TOTAL, then empty lines and a timestamp that names nobody.
printf 'Zzfixture Studio,,,,,\r\nInvoices and Received Payments,,,,,\r\n"January 1-September 30, 2026",,,,,\r\n\r\n,Date,Transaction type,Memo/Description,Transaction number,Amount\r\nTtfixture Sinfonia,,,,,\r\n,1/19/2026,Invoice,,1001,100.00\r\n,1/25/2026,Payment,,,100.00\r\n\r\n\r\n\r\n" Ordinary Weekday stamp",,,,,\r\n' \
    > "$CSVDIR/ledger.csv"
NOTE="$WORK/custody-note.md"
{
    printf '## list.csv\n\n| Field | Value |\n| --- | --- |\n| Path | `%s` |\n\n' "$CSVDIR/list.csv"
    printf '## lines.csv\n\n| Field | Value |\n| --- | --- |\n| Path | `%s` |\n\n' "$CSVDIR/lines.csv"
    printf '## history.csv\n\n| Field | Value |\n| --- | --- |\n| Path | `%s` |\n\n' "$CSVDIR/history.csv"
    printf '## ledger.csv\n\n| Field | Value |\n| --- | --- |\n| Path | `%s` |\n\n' "$CSVDIR/ledger.csv"
} > "$NOTE"

for planted in "Yyfixture Consort, Ltd" "Xxfixture Voices" "Uufixture Players" "Ttfixture Sinfonia"; do
    TC="$(tree "csv-$(printf '%s' "$planted" | cut -c1-2)")"
    printf 'let client = "%s"\n' "$planted" > "$TC/a.swift"
    OUTC="$(run_guard "$TC" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE")"; STC=$?
    check "a name only a recorded custody CSV holds is caught (${planted%% *})" "$STC" "1" "$OUTC"
    check "and the output names the file and never the name (${planted%% *})" \
        "$(says "$OUTC" "a.swift")$(says "$OUTC" "$planted")" "yesno"
done

TC2="$(tree csv-clean)"; printf 'an ordinary description of an ordinary item, stamped Ordinary Weekday stamp\n' > "$TC2/a.md"
OUTC2="$(run_guard "$TC2" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE")"; STC2=$?
check "a memo, description or item name is not a needle, so ordinary prose passes" "$STC2" "0" "$OUTC2"
check "and the coverage says the recorded CSV files were consulted" \
    "$(says "$OUTC2" "custody-csv: consulted")" "yes"

# RECORDED BUT ABSENT, which is every CI runner and fresh clone, is UNAVAILABLE by
# name, never "consulted" with nothing derived; and PRESENT WITH NO NAMES is a
# third state, said as itself (L98, L11).
NOTE_ABSENT="$WORK/custody-note-absent.md"
printf '## gone.csv\n\n| Path | `%s` |\n' "$CSVDIR/not-on-this-machine.csv" > "$NOTE_ABSENT"
OUTC5="$(run_guard "$TC2" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE_ABSENT")"
check "a recorded custody CSV absent from this machine is reported UNAVAILABLE by name" \
    "$(says "$OUTC5" "custody-csv: UNAVAILABLE, none of the 1 recorded custody CSV(s) is on this machine")" "yes"
check "and is not reported as consulted" "$(says "$OUTC5" "custody-csv: consulted")" "no"
# A NOTE THAT RECORDS NO CSV AT ALL is its own outcome, never "consulted 0 of 0",
# which is a pass that searched for nothing (L98).
NOTE_NONE="$WORK/custody-note-no-csv.md"
printf '## only.json\n\n| Path | `%s` |\n' "$WORK/only.json" > "$NOTE_NONE"
OUTC7="$(run_guard "$TC2" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE_NONE")"
check "a custody note recording no CSV says so by name" \
    "$(says "$OUTC7" "custody-csv: NONE RECORDED, the custody note records no CSV")" "yes"
check "and does not say it consulted anything" "$(says "$OUTC7" "custody-csv: consulted")" "no"
printf ',Date,Transaction type,Memo/Description,Transaction number,Amount\r\n' > "$CSVDIR/nameless.csv"
NOTE_EMPTY="$WORK/custody-note-nameless.md"
printf '## nameless.csv\n\n| Path | `%s` |\n' "$CSVDIR/nameless.csv" > "$NOTE_EMPTY"
OUTC6="$(run_guard "$TC2" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE_EMPTY")"
check "a recorded custody CSV that is present and names nobody says so, distinct from absent" \
    "$(says "$OUTC6" "custody-csv: consulted 1 of 1 recorded CSV(s), which name nobody")" "yes"

printf 'Date,Memo,Amount\r\n1/19/2026,Wwfixture memo,1.00\r\n' > "$CSVDIR/shapeless.csv"
NOTE2="$WORK/custody-note-shapeless.md"
printf '## shapeless.csv\n\n| Path | `%s` |\n' "$CSVDIR/shapeless.csv" > "$NOTE2"
OUTC3="$(run_guard "$TC2" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE2")"; STC3=$?
check "a recorded CSV with no identity column refuses rather than deriving nothing" "$STC3" "4" "$OUTC3"
check "and says which columns it looked for" \
    "$(says "$OUTC3" "none of the identity columns")" "yes"

# A NOTE THAT IS THERE AND UNREADABLE REFUSES, rather than reading as a note that
# records no CSV (L11).
#
# MEASURED, NOT ASSUMED (L411): mode 000 makes a file unreadable only for an
# ordinary user on a filesystem that honours modes. Root, or a filesystem that
# ignores them, still reads it, and then this case would go red for a reason that
# has nothing to do with the guard. So the premise is checked first, and where it
# does not hold the case says UNMEASURED by name rather than passing or failing.
NOTE3="$WORK/custody-note-unreadable.md"; cp "$NOTE" "$NOTE3"; chmod 000 "$NOTE3"
if cat "$NOTE3" >/dev/null 2>&1; then
    chmod 600 "$NOTE3"
    echo "UNMEASURED: the unreadable custody note case. A mode 000 file is still readable here"
    echo "            (running as root, or a filesystem that ignores modes), so the case cannot be set up."
    check "an unreadable custody note refuses (UNMEASURED here, see above)" "unmeasured" "unmeasured"
    check "and says the note is what could not be read (UNMEASURED here, see above)" "unmeasured" "unmeasured"
else
    OUTC4="$(run_guard "$TC2" "$EXPORT" "" "" "" "$FINGERPRINTS" "$NOTE3")"; STC4=$?
    chmod 600 "$NOTE3"
    check "an unreadable custody note refuses rather than deriving nothing" "$STC4" "4" "$OUTC4"
    check "and says the note is what could not be read" "$(says "$OUTC4" "custody note could not be read")" "yes"
fi

# ---------------------------------------------------------------------------
# WHAT A PUSH ADDS IS READ COMMIT BY COMMIT (ovation#1275).
#
# The guard read the folder as it stands, so a name added in one commit and
# corrected in the next passed, and the push published the earlier commit with
# the name still in it. The push gate now hands the guard the lines git handed
# it, and the guard reads what each added commit adds to a file, the name of each
# file and folder it adds, each message, each author and committer line, and the
# name of each branch or tag the push writes.
#
# EVERY CASE IS A REAL REPOSITORY WITH A REAL REMOTE, because which commits a
# push adds is git's answer and a fixture that only looked like one would test
# the fixture (L82). NO CASE PUSHES. The remote takes commits by fetching them
# and the clone then fetches the remote, which leaves both exactly as a push
# does: the remote's branch, and this clone's record of it. A suite that pushes
# behind a folder held in a variable cannot be run by a session at all, because
# the session's merge gate cannot place the push, and this suite must stay one a
# session can run.
# ---------------------------------------------------------------------------
ZEROS="0000000000000000000000000000000000000000"
remote_takes() {
    git -C "$1-remote.git" fetch -q "$1" "+refs/heads/$2:refs/heads/$2" >/dev/null 2>&1
    git -C "$1" fetch -q origin >/dev/null 2>&1
}
push_repo() {
    [ -n "$WORK" ] || exit 1
    local r="$WORK/$1"; rm -rf "$r" "$r-remote.git"; mkdir -p "$r"
    git init -q --bare "$r-remote.git" >/dev/null 2>&1
    ( cd "$r" && git init -q -b main && git config user.email builder@fixture.invalid \
      && git config user.name "Fixture Builder" && git remote add origin "$r-remote.git" \
      && printf 'ordinary\n' > a.txt && git add a.txt && git commit -qm start ) >/dev/null 2>&1
    remote_takes "$r" main
    printf '%s\n' "$r"
}
commit_text() {
    ( cd "$1" && mkdir -p "$(dirname "$2")" && printf '%s\n' "$3" > "$2" && git add "$2" \
      && git commit -qm "$4" ) >/dev/null 2>&1
    git -C "$1" rev-parse HEAD
}
push_guard() { OVATION_PUSH_LINES="$2" OVATION_PUSH_REMOTE="${3-origin}" run_guard "$1"; }
short() { printf '%s' "$1" | cut -c1-12; }

check "a run no push was described to says it read the folder only" \
    "$(says "$OUT1" "No push was described")" "yes"

# R1. Added in one commit, taken out in the next: the folder is clean and the
# push is refused, for the commit that held it.
P1="$(push_repo push-then-fixed)"; START1="$(git -C "$P1" rev-parse HEAD)"
ADD1="$(commit_text "$P1" notes.md "a note about Zzfixture Chorale" "add a note")"
FIX1="$(commit_text "$P1" notes.md "a note about a client" "correct the note")"
OUTP1="$(push_guard "$P1" "refs/heads/main $FIX1 refs/heads/main $START1")"; STP1=$?
check "a name one pushed commit adds and the next takes out is refused" "$STP1" "1" "$OUTP1"
check "and the folder itself is clean, so the commit is what refused" \
    "$(says "$OUTP1" "No derived identity appears anywhere under the scan root")" "yes"
check "and the refusal names the commit that added it and the file, never the name" \
    "$(says "$OUTP1" "$(short "$ADD1")  notes.md")$(says "$OUTP1" "Zzfixture")" "yesno"
check "and never the commit that took it out" "$(says "$OUTP1" "$(short "$FIX1")")" "no"
check "and says how to take it out of commits that are not pushed yet" \
    "$(says "$OUTP1" "git rebase -i $(short "$ADD1")~1")" "yes"

# STILL POSSIBLE: the name taken out of the unpushed commits themselves.
( cd "$P1" && git reset -q --soft "$START1" && git commit -qm "add a note" ) >/dev/null 2>&1
REDO1="$(git -C "$P1" rev-parse HEAD)"
OUTP1B="$(push_guard "$P1" "refs/heads/main $REDO1 refs/heads/main $START1")"; STP1B=$?
check "and once it is out of the unpushed commits themselves the push goes through" "$STP1B" "0" "$OUTP1B"

# STILL POSSIBLE: commits that never held one.
P2="$(push_repo push-clean)"; START2="$(git -C "$P2" rev-parse HEAD)"
commit_text "$P2" notes.md "a note about a client" "add a note" >/dev/null
TIP2="$(commit_text "$P2" more.md "another ordinary note" "add another")"
OUTP2="$(push_guard "$P2" "refs/heads/main $TIP2 refs/heads/main $START2")"; STP2=$?
check "a push whose commits never held a name goes through" "$STP2" "0" "$OUTP2"
check "and it says how many commits, file versions and names it read" \
    "$(says "$OUTP2" "Read 2 commit(s) this push adds: 2 changed file version(s), 2 added file name(s), each message and author line, and 1 branch or tag name(s)")" "yes"

# R2. The message is published with the commit.
P3="$(push_repo push-message)"; START3="$(git -C "$P3" rev-parse HEAD)"
MSG3="$(commit_text "$P3" notes.md "an ordinary note" "notes for Zzfixture Chorale")"
OUTP3="$(push_guard "$P3" "refs/heads/main $MSG3 refs/heads/main $START3")"; STP3=$?
check "a name in a pushed commit's message is refused" "$STP3" "1" "$OUTP3"
check "and the refusal names the commit and its message, never the name" \
    "$(says "$OUTP3" "$(short "$MSG3")  its message")$(says "$OUTP3" "Zzfixture")" "yesno"

# And so are the author and committer lines.
P10="$(push_repo push-author)"; START10="$(git -C "$P10" rev-parse HEAD)"
( cd "$P10" && printf 'x\n' > b.txt && git add b.txt \
  && git -c user.name="Zzfixture Chorale" commit -qm "ordinary" ) >/dev/null 2>&1
AUTH10="$(git -C "$P10" rev-parse HEAD)"
OUTP10="$(push_guard "$P10" "refs/heads/main $AUTH10 refs/heads/main $START10")"; STP10=$?
check "a name on a pushed commit's author or committer line is refused" "$STP10" "1" "$OUTP10"
check "and the refusal names the commit and the line, never the name" \
    "$(says "$OUTP10" "$(short "$AUTH10")  its author or committer line")$(says "$OUTP10" "Zzfixture")" "yesno"

# R3. The name the push writes on the remote, read as written and with its
# separators opened into spaces, so a two word name joined by hyphens is found.
P4="$(push_repo push-branch)"
( cd "$P4" && git checkout -q -b fix-zzfixture-chorale-invoice ) >/dev/null 2>&1
TIP4="$(commit_text "$P4" notes.md "an ordinary note" "an ordinary change")"
OUTP4="$(push_guard "$P4" "refs/heads/fix-zzfixture-chorale-invoice $TIP4 refs/heads/fix-zzfixture-chorale-invoice $ZEROS")"; STP4=$?
check "a name in the branch name a push writes is refused" "$STP4" "1" "$OUTP4"
check "and the refusal says the branch name holds it, without printing that name" \
    "$(says "$OUTP4" "the name of the branch or tag this push writes at $(short "$TIP4")")$(says "$OUTP4" "zzfixture")" "yesno"
check "and says how to rename it" "$(says "$OUTP4" "git branch -m")" "yes"

# A tag is published the same way: its name, and the message of an annotated one.
( cd "$P2" && git tag -a v1 -m "a release for Zzfixture Chorale" ) >/dev/null 2>&1
TAG9="$(git -C "$P2" rev-parse v1)"
OUTP9="$(push_guard "$P2" "refs/tags/v1 $TAG9 refs/tags/v1 $ZEROS")"; STP9=$?
check "a name in the message of a pushed tag is refused" "$STP9" "1" "$OUTP9"
check "and the refusal says the tag's message holds it, never the name" \
    "$(says "$OUTP9" "the message or tagger line of the tag this push writes at $(short "$TIP2")")$(says "$OUTP9" "Zzfixture")" "yesno"

# COMMITS ALREADY ON THE REMOTE ARE NOT READ AGAIN, so an old commit never blocks
# a new push. The name here was added and taken out before the push under test.
P5="$(push_repo push-old)"
commit_text "$P5" notes.md "a note about Zzfixture Chorale" "add a note" >/dev/null
commit_text "$P5" notes.md "a note about a client" "correct the note" >/dev/null
remote_takes "$P5" main
START5="$(git -C "$P5" rev-parse HEAD)"
TIP5="$(commit_text "$P5" more.md "another ordinary note" "add another")"
OUTP5="$(push_guard "$P5" "refs/heads/main $TIP5 refs/heads/main $START5")"; STP5=$?
check "a commit already on the remote is not read again" "$STP5" "0" "$OUTP5"
check "and only the one commit the push adds was read" \
    "$(says "$OUTP5" "Read 1 commit(s) this push adds")" "yes"
# A REMOTE THIS CLONE HOLDS NO RECORD OF HAS NONE OF IT. The same commits sent as
# a new branch to a remote with no name here are all new to it, so they are all
# read, and what another remote already holds says nothing about this one.
OUTP5B="$(push_guard "$P5" "refs/heads/main $TIP5 refs/heads/main $ZEROS" "$WORK/elsewhere.git")"; STP5B=$?
check "what one remote holds is not taken as held by another" "$STP5B" "1" "$OUTP5B"

# A MERGE OF MAIN INTO A BRANCH DOES NOT READ MAIN'S COMMITS AGAIN.
P6="$(push_repo push-merge)"
( cd "$P6" && git checkout -q -b side ) >/dev/null 2>&1
SIDE6="$(commit_text "$P6" side.md "ordinary side work" "side work")"
( cd "$P6" && git checkout -q main ) >/dev/null 2>&1
commit_text "$P6" notes.md "a note about Zzfixture Chorale" "add a note" >/dev/null
commit_text "$P6" notes.md "a note about a client" "correct the note" >/dev/null
remote_takes "$P6" main
( cd "$P6" && git checkout -q side && git merge -q --no-edit origin/main ) >/dev/null 2>&1
TIP6="$(git -C "$P6" rev-parse HEAD)"
OUTP6="$(push_guard "$P6" "refs/heads/side $TIP6 refs/heads/side $ZEROS")"; STP6=$?
check "main merged into a branch is not read again" "$STP6" "0" "$OUTP6"
check "and the branch's own commit and the merge were the two read" \
    "$(says "$OUTP6" "Read 2 commit(s) this push adds")" "yes"
# What the merge commit ITSELF adds, in neither parent, is the merge's to answer for.
( cd "$P6" && git checkout -q -b side2 "$SIDE6" && git merge -q --no-commit --no-ff origin/main \
  && printf 'merged, with a word about Zzfixture Chorale\n' > side.md && git add side.md \
  && git commit -qm "merge main" ) >/dev/null 2>&1
EVIL6="$(git -C "$P6" rev-parse HEAD)"
OUTP6B="$(push_guard "$P6" "refs/heads/side2 $EVIL6 refs/heads/side2 $ZEROS")"; STP6B=$?
check "a name the merge commit itself adds is refused" "$STP6B" "1" "$OUTP6B"
check "and the refusal names the merge commit and the file" \
    "$(says "$OUTP6B" "$(short "$EVIL6")  side.md")" "yes"

# A COMMIT ANSWERS FOR WHAT IT ADDS, NOT FOR WHAT WAS THERE. The file here holds a
# name the remote already has. A commit that edits another line of it added
# nothing, so with the name gone again by the end of the push it goes through,
# and a commit that writes the name a second time is refused for that one.
P13="$(push_repo push-kept)"
commit_text "$P13" notes.md "a note about Zzfixture Chorale" "add a note" >/dev/null
remote_takes "$P13" main
START13="$(git -C "$P13" rev-parse HEAD)"
commit_text "$P13" notes.md "a note about Zzfixture Chorale
and a second line" "add a line" >/dev/null
TIP13="$(commit_text "$P13" notes.md "a note about a client
and a second line" "correct the note")"
OUTP13="$(push_guard "$P13" "refs/heads/main $TIP13 refs/heads/main $START13")"; STP13=$?
check "a commit that only keeps a name the remote already holds is not accused of it" "$STP13" "0" "$OUTP13"
P14="$(push_repo push-twice)"
commit_text "$P14" notes.md "a note about Zzfixture Chorale" "add a note" >/dev/null
remote_takes "$P14" main
START14="$(git -C "$P14" rev-parse HEAD)"
MORE14="$(commit_text "$P14" notes.md "a note about Zzfixture Chorale
and again, Zzfixture Chorale" "say it twice")"
TIP14="$(commit_text "$P14" notes.md "a note about a client" "correct the note")"
OUTP14="$(push_guard "$P14" "refs/heads/main $TIP14 refs/heads/main $START14")"; STP14=$?
check "a commit that writes such a name once more is refused" "$STP14" "1" "$OUTP14"
check "for the one occurrence it added, not the one that was there" \
    "$(says "$OUTP14" "$(short "$MORE14")  notes.md  (1 occurrence(s))")" "yes"

# ONE READ OF EACH FILE VERSION A COMMIT CHANGES, never one walk of the tree per
# commit: twenty commits over a tree of forty files read twenty file versions.
P12="$(push_repo push-many)"
( cd "$P12" && mkdir bulk && for i in $(seq 1 40); do printf 'ordinary %s\n' "$i" > "bulk/f$i.txt"; done \
  && git add bulk && git commit -qm bulk ) >/dev/null 2>&1
remote_takes "$P12" main
START12="$(git -C "$P12" rev-parse HEAD)"
for i in $(seq 1 20); do commit_text "$P12" "bulk/f$i.txt" "changed $i" "change $i" >/dev/null; done
TIP12="$(git -C "$P12" rev-parse HEAD)"
OUTP12="$(push_guard "$P12" "refs/heads/main $TIP12 refs/heads/main $START12")"; STP12=$?
check "twenty commits changing one file each read twenty file versions, not the tree twenty times" \
    "$STP12:$(says "$OUTP12" "Read 20 commit(s) this push adds: 20 changed file version(s)")" "0:yes" "$OUTP12"

# R6. THE NAME OF A FILE OR FOLDER IS PUBLISHED WITH THE COMMIT THAT ADDS IT.
# A commit is read for the path of each file it adds, a rename's new path
# included, as written and with its separators opened into spaces, the way a
# branch name is. The refusal never prints the path: the path is the name.
P20="$(push_repo push-file-name)"; START20="$(git -C "$P20" rev-parse HEAD)"
ADD20="$(commit_text "$P20" "notes/zzfixture-chorale-invoice.md" "an ordinary note" "add a note")"
( cd "$P20" && git mv notes/zzfixture-chorale-invoice.md notes/client-invoice.md \
  && git commit -qm "rename the note" ) >/dev/null 2>&1
FIX20="$(git -C "$P20" rev-parse HEAD)"
OUTP20="$(push_guard "$P20" "refs/heads/main $FIX20 refs/heads/main $START20")"; STP20=$?
check "a name in the name of a file one pushed commit adds and the next renames is refused" "$STP20" "1" "$OUTP20"
check "and the refusal names the commit and says a file or folder's name holds it, never the path" \
    "$(says "$OUTP20" "$(short "$ADD20")  the name of a file or folder it adds")$(says "$OUTP20" "zzfixture")" "yesno"
check "and says to rename it in that commit" "$(says "$OUTP20" "rename it in that commit")" "yes"
check "and never accuses the commit that renamed it away" "$(says "$OUTP20" "$(short "$FIX20")")" "no"
check "and says how many added file names it read" \
    "$(says "$OUTP20" "Read 2 commit(s) this push adds: 2 changed file version(s), 2 added file name(s)")" "yes"

P21="$(push_repo push-folder-name)"; START21="$(git -C "$P21" rev-parse HEAD)"
ADD21="$(commit_text "$P21" "clients/Zzfixture Chorale/readme.md" "an ordinary note" "add a readme")"
OUTP21="$(push_guard "$P21" "refs/heads/main $ADD21 refs/heads/main $START21")"; STP21=$?
check "a name in the name of a folder a pushed commit adds is refused" "$STP21" "1" "$OUTP21"
check "and the folder's name is not printed either" \
    "$(says "$OUTP21" "$(short "$ADD21")  the name of a file or folder it adds")$(says "$OUTP21" "zzfixture")" "yesno"

# AN IMAGE'S CONTENTS ARE LEFT UNREAD AND ITS NAME IS NOT.
P22="$(push_repo push-image-name)"; START22="$(git -C "$P22" rev-parse HEAD)"
( cd "$P22" && mkdir art && printf 'not really a picture\n' > art/zzfixture-chorale.png \
  && git add art && git commit -qm "add a picture" ) >/dev/null 2>&1
ADD22="$(git -C "$P22" rev-parse HEAD)"
OUTP22="$(push_guard "$P22" "refs/heads/main $ADD22 refs/heads/main $START22")"; STP22=$?
check "a name in the name of an image a pushed commit adds is refused" \
    "$STP22:$(says "$OUTP22" "$(short "$ADD22")  the name of a file or folder it adds")" "1:yes" "$OUTP22"
check "though the image's contents were not read, and it says so by its counts" \
    "$(says "$OUTP22" "Read 1 commit(s) this push adds: 0 changed file version(s), 1 added file name(s)")" "yes"

# A FILE WHOSE NAME AND CONTENTS BOTH HOLD ONE IS TWO FINDINGS, and the finding
# about its contents does not print its name either.
P23="$(push_repo push-name-and-contents)"; START23="$(git -C "$P23" rev-parse HEAD)"
ADD23="$(commit_text "$P23" "notes/zzfixture-chorale.md" "a note about Zzfixture Chorale" "add a note")"
OUTP23="$(push_guard "$P23" "refs/heads/main $ADD23 refs/heads/main $START23")"; STP23=$?
check "a file whose name and contents both hold a name is refused in two places" \
    "$STP23:$(says "$OUTP23" "holds a real identity in 2 place(s)")" "1:yes" "$OUTP23"
check "and its contents are reported without its name" \
    "$(says "$OUTP23" "$(short "$ADD23")  a file whose own name is not printed here")$(says "$OUTP23" "zzfixture")" "yesno"
check "and the folder's own finding about that file says how to find a file it does not name" \
    "$(says "$OUTP23" "1 file(s) above are not named")$(says "$OUTP23" "git status --short --ignored")" "yesyes"

# STILL POSSIBLE: a file the remote already holds is not accused again. An edit
# to a file whose name was published long ago goes through, and so does a rename
# AWAY from such a name. A NEW file in a folder named long ago is a new path
# with that name in it, and is refused.
P24="$(push_repo push-old-file-name)"
commit_text "$P24" "notes/zzfixture-chorale-invoice.md" "an ordinary note" "add a note" >/dev/null
commit_text "$P24" "clients/zzfixture-chorale/first.md" "an ordinary note" "add a client note" >/dev/null
remote_takes "$P24" main
START24="$(git -C "$P24" rev-parse HEAD)"
EDIT24="$(commit_text "$P24" "notes/zzfixture-chorale-invoice.md" "an ordinary note, edited" "edit the note")"
OUTP24="$(push_guard "$P24" "refs/heads/main $EDIT24 refs/heads/main $START24")"; STP24=$?
check "an edit to a file whose name the remote already holds is not accused of that name" "$STP24" "0" "$OUTP24"
NEXT24="$(commit_text "$P24" "clients/zzfixture-chorale/second.md" "an ordinary note" "add a second note")"
OUTP24B="$(push_guard "$P24" "refs/heads/main $NEXT24 refs/heads/main $EDIT24")"; STP24B=$?
check "a new file in a folder whose name the remote already holds is refused: its path is new" \
    "$STP24B:$(says "$OUTP24B" "$(short "$NEXT24")  the name of a file or folder it adds")" "1:yes" "$OUTP24B"
( cd "$P24" && git mv notes/zzfixture-chorale-invoice.md notes/client-invoice.md \
  && git commit -qm "rename the note" ) >/dev/null 2>&1
AWAY24="$(git -C "$P24" rev-parse HEAD)"
OUTP24C="$(push_guard "$P24" "refs/heads/main $AWAY24 refs/heads/main $NEXT24")"; STP24C=$?
check "a rename away from a name the remote already holds goes through" "$STP24C" "0" "$OUTP24C"

# A RENAME ONTO A NAME ADDS IT: the new path is new to the remote.
P26="$(push_repo push-rename-onto)"
commit_text "$P26" "notes/client.md" "an ordinary note" "add a note" >/dev/null
remote_takes "$P26" main
START26="$(git -C "$P26" rev-parse HEAD)"
( cd "$P26" && git mv notes/client.md notes/zzfixture-chorale.md \
  && git commit -qm "rename the note" ) >/dev/null 2>&1
ONTO26="$(git -C "$P26" rev-parse HEAD)"
OUTP26="$(push_guard "$P26" "refs/heads/main $ONTO26 refs/heads/main $START26")"; STP26=$?
check "a rename onto a name is refused, for the commit that renamed it" \
    "$STP26:$(says "$OUTP26" "$(short "$ONTO26")  the name of a file or folder it adds")" "1:yes" "$OUTP26"

# MAIN MERGED INTO A BRANCH BRINGS MAIN'S FILE NAMES, and the merge did not add them.
P27="$(push_repo push-merge-names)"
( cd "$P27" && git checkout -q -b side ) >/dev/null 2>&1
commit_text "$P27" side.md "an ordinary note" "side work" >/dev/null
( cd "$P27" && git checkout -q main ) >/dev/null 2>&1
commit_text "$P27" "notes/zzfixture-chorale.md" "an ordinary note" "add a note" >/dev/null
remote_takes "$P27" main
( cd "$P27" && git checkout -q side && git merge -q --no-commit --no-ff origin/main \
  && printf 'an ordinary note, changed by hand in the merge\n' > notes/zzfixture-chorale.md \
  && git add notes && git commit -qm "merge main" ) >/dev/null 2>&1
TIP27="$(git -C "$P27" rev-parse HEAD)"
OUTP27="$(push_guard "$P27" "refs/heads/side $TIP27 refs/heads/side $ZEROS")"; STP27=$?
check "a merge that changes a file main already holds is not accused of that file's name" \
    "$STP27:$(says "$OUTP27" "Read 2 commit(s) this push adds: 2 changed file version(s), 1 added file name(s)")" "0:yes" \
    "$OUTP27"
( cd "$P27" && git checkout -q -b side2 'side~1' && git merge -q --no-commit --no-ff origin/main \
  && printf 'an ordinary note\n' > notes/qqfixture-ensemble.md \
  && git add notes && git commit -qm "merge main" ) >/dev/null 2>&1
ADDS27="$(git -C "$P27" rev-parse HEAD)"
OUTP27B="$(push_guard "$P27" "refs/heads/side2 $ADDS27 refs/heads/side2 $ZEROS")"; STP27B=$?
check "a merge that itself adds a file named after a client is refused for that name" \
    "$STP27B:$(says "$OUTP27B" "$(short "$ADDS27")  the name of a file or folder it adds")$(says "$OUTP27B" "qqfixture")" "1:yesno" \
    "$OUTP27B"

# A PUSH WHOSE ADDED COMMITS CANNOT BE WORKED OUT REFUSES, and never passes as
# read: a commit this clone does not hold, and a push whose list could not be read.
OUTP7="$(push_guard "$P2" "refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main $START2")"; STP7=$?
check "a pushed commit this clone does not hold refuses" "$STP7" "4" "$OUTP7"
check "and says what this push adds could not be worked out" \
    "$(says "$OUTP7" "what this push adds could not be worked out")" "yes"
OUTP7B="$(push_guard "$P2" "")"; STP7B=$?
check "a push whose list of refs could not be read refuses" "$STP7B" "4" "$OUTP7B"
check "and says no ref was read" "$(says "$OUTP7B" "handed over no ref")" "yes"

# A MACHINE WITH NO NAME SOURCE STILL READS THE COMMITS FOR FINGERPRINTS, and says
# that is all it read them for, in the outcome the gate allows and names.
push_guard_no_sources() {
    OVATION_PUSH_LINES="$2" OVATION_PUSH_REMOTE=origin run_guard "$1" "$WORK/absent.json" "$WORK/nocustody"
}
OUTP8="$(push_guard_no_sources "$P2" "refs/heads/main $TIP2 refs/heads/main $START2")"; STP8=$?
check "with no name source the pushed commits are still unmeasured for names, as the folder is" "$STP8" "2" "$OUTP8"
check "and it says they were read for fingerprints only" \
    "$(says "$OUTP8" "2 commit(s) this push adds were read for fingerprints only")" "yes"
P8="$(push_repo push-fingerprint)"; START8="$(git -C "$P8" rev-parse HEAD)"
ADD8="$(commit_text "$P8" contact.md "call $FAKE_DIGITS" "add a contact")"
FIX8="$(commit_text "$P8" contact.md "call the studio" "correct the contact")"
OUTP8B="$(push_guard_no_sources "$P8" "refs/heads/main $FIX8 refs/heads/main $START8")"; STP8B=$?
check "and a fingerprinted value one pushed commit adds and the next takes out is refused there too" "$STP8B" "1" \
    "$OUTP8B"
check "naming the commit and the file, never the value" \
    "$(says "$OUTP8B" "$(short "$ADD8")  contact.md")$(says "$OUTP8B" "$FAKE_DIGITS")" "yesno"

# A NAME THAT HOLDS A SEPARATOR ITSELF is read in the same opened form as the
# path or ref it is looked for in. A hyphenated surname in a two word name,
# written into a file or branch name with hyphens for its spaces, has three
# parts joined alike, and matched neither reading while only the path was opened.
HYPHENATED="$WORK/export-hyphenated.json"
cat > "$HYPHENATED" <<'JSON'
{"version":3,"exportedAt":"2026-01-01T00:00:00Z",
 "clients":[{"id":"c1","displayName":"Avery Zzfix-Ture","contractEmail":"","email":""}],
 "venues":[{"id":"v1","name":"St. Qqfix Hall"}],
 "bookings":[]}
JSON
push_guard_hyphenated() {
    OVATION_PUSH_LINES="$2" OVATION_PUSH_REMOTE=origin run_guard "$1" "$HYPHENATED"
}
P40="$(push_repo push-hyphenated)"; START40="$(git -C "$P40" rev-parse HEAD)"
FILE40="$(commit_text "$P40" "notes/avery-zzfix-ture.md" "an ordinary note" "add a note")"
OUTP40="$(push_guard_hyphenated "$P40" "refs/heads/main $FILE40 refs/heads/main $START40")"; STP40=$?
check "a hyphenated name written with hyphens for its spaces is found in a file's name" \
    "$STP40:$(says "$OUTP40" "$(short "$FILE40")  the name of a file or folder it adds")$(says "$OUTP40" "zzfix")" "1:yesno" \
    "$OUTP40"
P41="$(push_repo push-hyphenated-folder)"; START41="$(git -C "$P41" rev-parse HEAD)"
DIR41="$(commit_text "$P41" "st-qqfix-hall/readme.md" "an ordinary note" "add a readme")"
OUTP41="$(push_guard_hyphenated "$P41" "refs/heads/main $DIR41 refs/heads/main $START41")"; STP41=$?
check "a name with a dot in it, written with hyphens, is found in a folder's name" \
    "$STP41:$(says "$OUTP41" "$(short "$DIR41")  the name of a file or folder it adds")$(says "$OUTP41" "qqfix")" "1:yesno" \
    "$OUTP41"
P42="$(push_repo push-hyphenated-ref)"; START42="$(git -C "$P42" rev-parse HEAD)"
WORK42="$(commit_text "$P42" work.md "ordinary work" "ordinary work")"
OUTP42="$(push_guard_hyphenated "$P42" "refs/heads/main $WORK42 refs/heads/avery-zzfix-ture $ZEROS")"; STP42=$?
check "and in a branch's name" \
    "$STP42:$(says "$OUTP42" "the name of the branch or tag this push writes at $(short "$WORK42")")$(says "$OUTP42" "zzfix")" "1:yesno" \
    "$OUTP42"
OUTP42B="$(push_guard_hyphenated "$P42" "refs/heads/main $WORK42 refs/tags/avery_zzfix_ture $ZEROS")"; STP42B=$?
check "and in a tag's name, joined by underscores" \
    "$STP42B:$(says "$OUTP42B" "the name of the branch or tag this push writes at $(short "$WORK42")")" "1:yes" \
    "$OUTP42B"
OUTP42C="$(push_guard_hyphenated "$P42" "refs/heads/main $WORK42 refs/heads/avery-notes $ZEROS")"; STP42C=$?
check "while half of such a name in a branch's name is still not one" "$STP42C" "0" "$OUTP42C"

# A FINGERPRINT FINDING ON A MACHINE THAT COULD READ ONLY SOME OF ITS NAMES still
# withholds the path of a file named after a client it did read.
P43="$(push_repo push-partial-names)"; START43="$(git -C "$P43" rev-parse HEAD)"
ADD43="$(commit_text "$P43" "notes/zzfixture-chorale.md" "call $FAKE_DIGITS" "add a contact")"
OUTP43="$(OVATION_PUSH_LINES="refs/heads/main $ADD43 refs/heads/main $START43" OVATION_PUSH_REMOTE=origin \
    run_guard "$P43" "$EXPORT" "$CUSTODY135")"; STP43=$?
check "with one name source unreadable, a private value in a file named after a client is refused" \
    "$STP43:$(says "$OUTP43" "a private value appears in 1 file(s)")" "1:yes" "$OUTP43"
check "and neither the folder's finding nor the commit's prints that file's path" \
    "$(says "$OUTP43" "$(short "$ADD43")  a file whose own name is not printed here")$(says "$OUTP43" "zzfixture")" "yesno"

# WHAT THE FOLDER HOLDS IS SAID BEFORE A PUSH THAT CANNOT BE READ REFUSES.
UNKNOWN="1111111111111111111111111111111111111111"
OUTP44="$(push_guard "$P23" "refs/heads/main $UNKNOWN refs/heads/main $START23")"; STP44=$?
check "a push that cannot be read still refuses as itself when the folder holds a name" \
    "$STP44:$(says "$OUTP44" "what this push adds could not be worked out")" "4:yes" "$OUTP44"
check "and the folder's finding is said first, not lost" \
    "$(says "$OUTP44" "a real identity appears in 1 file(s)")" "yes"
OUTP44B="$(push_guard_no_sources "$P43" "refs/heads/main $UNKNOWN refs/heads/main $START43")"; STP44B=$?
check "and so is a private value the folder holds, on a machine with no name source" \
    "$STP44B:$(says "$OUTP44B" "what this push adds could not be worked out")$(says "$OUTP44B" "a private value appears in 1 file(s)")" "4:yesyes" \
    "$OUTP44B"

# WHAT WAS READ OF THE PUSH IS SAID WHERE NO NAME COULD BE DERIVED TOO.
OUTP45="$(OVATION_PUSH_LINES="refs/heads/main $TIP2 refs/heads/main $START2" OVATION_PUSH_REMOTE=origin \
    run_guard "$P2" "$ALLPLACEHOLDER")"; STP45=$?
check "a run that derived no name still says what it read of the push" \
    "$STP45:$(says "$OUTP45" "2 commit(s) this push adds were read for fingerprints only")" "3:yes" "$OUTP45"

# THE REMEDY CLAIMS ONLY WHAT WAS MEASURED, AND EACH STEP CAN BE FOLLOWED.
check "the remedy does not say the commits are not on the remote, which nothing measured" \
    "$(says "$OUTP1" "None of the commits named is on the remote")$(says "$OUTP1" "git branch -r --contains")" "noyes"
check "a file's name is found by listing the files the commit adds, whole paths and added only" \
    "$(says "$OUTP20" "git show --name-status --no-renames --diff-filter=A")$(says "$OUTP20" "git show --stat")" "yesno"
P46="$(push_repo push-withheld-edit)"
commit_text "$P46" "notes/zzfixture-chorale.md" "an ordinary note" "add a note" >/dev/null
remote_takes "$P46" main
START46="$(git -C "$P46" rev-parse HEAD)"
EDIT46="$(commit_text "$P46" "notes/zzfixture-chorale.md" "a note about Qqfixture Ensemble" "edit the note")"
OUTP46="$(push_guard "$P46" "refs/heads/main $EDIT46 refs/heads/main $START46")"; STP46=$?
check "a name added to a file whose own name the remote already holds is refused without its path" \
    "$STP46:$(says "$OUTP46" "$(short "$EDIT46")  a file whose own name is not printed here")$(says "$OUTP46" "zzfixture")" "1:yesno" \
    "$OUTP46"
check "and the remedy says how to find a file it did not name" \
    "$(says "$OUTP46" "lists every file that commit changes")" "yes"

# A MERGE IS CORRECTED WHERE IT STANDS. A rebase makes a merge again, without
# what was changed by hand in it, and gives no line to stop on.
check "the remedy for a merge commit corrects it where it stands" \
    "$(says "$OUTP6B" "git switch --detach $(short "$EVIL6")")$(says "$OUTP6B" "git rebase --rebase-merges --onto HEAD")" "yesyes"
check "and does not tell anyone to change pick to edit on a line a merge does not have" \
    "$(says "$OUTP6B" "change pick to edit")" "no"
P47="$(push_repo push-merge-after)"
( cd "$P47" && git checkout -q -b side ) >/dev/null 2>&1
ADD47="$(commit_text "$P47" notes.md "a note about Zzfixture Chorale" "add a note")"
commit_text "$P47" notes.md "a note about a client" "correct the note" >/dev/null
( cd "$P47" && git checkout -q main ) >/dev/null 2>&1
commit_text "$P47" main.md "ordinary main work" "main work" >/dev/null
remote_takes "$P47" main
( cd "$P47" && git checkout -q side && git merge -q --no-edit origin/main ) >/dev/null 2>&1
TIP47="$(git -C "$P47" rev-parse HEAD)"
OUTP47="$(push_guard "$P47" "refs/heads/side $TIP47 refs/heads/side $ZEROS")"; STP47=$?
check "a commit named ahead of a merge is corrected by a rebase that keeps the merge" \
    "$STP47:$(says "$OUTP47" "git rebase -i --rebase-merges $(short "$ADD47")~1")" "1:yes" "$OUTP47"
check "and the remedy says the merge is made again, and how to check nothing else changed" \
    "$(says "$OUTP47" "git diff $(short "$TIP47") HEAD must show your corrections and nothing else")" "yes"

# WHAT IS READ IS WHAT THE REMOTE RECEIVES (ovation#1298). git replace makes
# every command that reads an object read another in its place, and a push sends
# the original. Read through the replacement, a commit corrected that way is
# clean here and published as it was. One case for each read the guard makes of
# a push: the commit, the file version, and which commits the push adds. In each
# the folder holds the corrected text, so the push is what refuses.
P50="$(push_repo push-replaced-commit)"; START50="$(git -C "$P50" rev-parse HEAD)"
ADD50="$(commit_text "$P50" notes.md "a note about Zzfixture Chorale" "add a note")"
( cd "$P50" && git checkout -q --detach "$START50" ) >/dev/null 2>&1
CLEAN50="$(commit_text "$P50" notes.md "a note about a client" "add a note")"
( cd "$P50" && git checkout -q main && git replace "$ADD50" "$CLEAN50" && git reset -q --hard ) >/dev/null 2>&1
OUTP50="$(push_guard "$P50" "refs/heads/main $ADD50 refs/heads/main $START50")"; STP50=$?
check "a commit git replace stands in for is read as the remote receives it" "$STP50" "1" "$OUTP50"
check "and the folder was clean, and the refusal names the commit pushed and its file" \
    "$(says "$OUTP50" "No derived identity appears anywhere under the scan root")$(says "$OUTP50" "$(short "$ADD50")  notes.md")$(says "$OUTP50" "Zzfixture")" \
    "yesyesno"
P51="$(push_repo push-replaced-file)"; START51="$(git -C "$P51" rev-parse HEAD)"
ADD51="$(commit_text "$P51" notes.md "a note about Zzfixture Chorale" "add a note")"
HELD51="$(git -C "$P51" rev-parse "$ADD51:notes.md")"
printf 'a note about a client\n' > "$P51/notes.md"
( cd "$P51" && git replace "$HELD51" "$(git hash-object -w notes.md)" ) >/dev/null 2>&1
OUTP51="$(push_guard "$P51" "refs/heads/main $ADD51 refs/heads/main $START51")"; STP51=$?
check "a file version git replace stands in for is read as the remote receives it" \
    "$STP51:$(says "$OUTP51" "$(short "$ADD51")  notes.md")" "1:yes" "$OUTP51"
P52="$(push_repo push-replaced-parent)"; START52="$(git -C "$P52" rev-parse HEAD)"
ADD52="$(commit_text "$P52" notes.md "a note about Zzfixture Chorale" "add a note")"
FIX52="$(commit_text "$P52" notes.md "a note about a client" "correct the note")"
STAND52="$(git -C "$P52" commit-tree "$FIX52^{tree}" -p "$START52" -m "correct the note" 2>/dev/null)"
git -C "$P52" replace "$FIX52" "$STAND52" >/dev/null 2>&1
OUTP52="$(push_guard "$P52" "refs/heads/main $FIX52 refs/heads/main $START52")"; STP52=$?
check "a commit hidden behind one git replace stands in for is still read" \
    "$STP52:$(says "$OUTP52" "$(short "$ADD52")  notes.md")" "1:yes" "$OUTP52"
check "and both commits the push sends were read" \
    "$(says "$OUTP52" "Read 2 commit(s) this push adds")" "yes"
P53="$(push_repo push-replaced-clean)"; START53="$(git -C "$P53" rev-parse HEAD)"
ADD53="$(commit_text "$P53" notes.md "an ordinary note" "add a note")"
( cd "$P53" && git checkout -q --detach "$START53" ) >/dev/null 2>&1
OTHER53="$(commit_text "$P53" notes.md "another ordinary note" "add a note")"
( cd "$P53" && git checkout -q main && git replace "$ADD53" "$OTHER53" && git reset -q --hard ) >/dev/null 2>&1
OUTP53="$(push_guard "$P53" "refs/heads/main $ADD53 refs/heads/main $START53")"; STP53=$?
check "STILL POSSIBLE: a replaced commit that never held a name goes through" "$STP53" "0" "$OUTP53"

# A RENAMED TAG STILL CARRIES ITS FIRST NAME (ovation#1298). An annotated tag is
# an object of its own, and the name it was made under is written inside it.
# Renaming the tag changes the ref and leaves that line, which is published
# with the tag. It is read the way a branch name is, separators opened.
P54="$(push_repo push-renamed-tag)"
TIP54="$(commit_text "$P54" notes.md "an ordinary note" "an ordinary change")"
( cd "$P54" && git tag -a zzfixture-chorale-v1 -m "a release" && git tag v2 zzfixture-chorale-v1 \
  && git tag -d zzfixture-chorale-v1 ) >/dev/null 2>&1
TAG54="$(git -C "$P54" rev-parse v2)"
check "the renamed tag is still the tag first made, so the case is set up" \
    "$(git -C "$P54" cat-file -t "$TAG54")" "tag"
OUTP54="$(push_guard "$P54" "refs/tags/v2 $TAG54 refs/tags/v2 $ZEROS")"; STP54=$?
check "a name a renamed tag still carries as its first name is refused" "$STP54" "1" "$OUTP54"
check "and the refusal says the tag's first name holds it, never the name" \
    "$(says "$OUTP54" "the first name of the tag this push writes at $(short "$TIP54")")$(says "$OUTP54" "zzfixture")" "yesno"
check "and says how to make the tag again" "$(says "$OUTP54" "A tag's first name")" "yes"
( cd "$P54" && git tag -a first-v1 -m "a release" && git tag v3 first-v1 && git tag -d first-v1 \
  && git tag -a zzfixture-chorale-v9 -m "a release" ) >/dev/null 2>&1
TAG54B="$(git -C "$P54" rev-parse v3)"
OUTP54B="$(push_guard "$P54" "refs/tags/v3 $TAG54B refs/tags/v3 $ZEROS")"; STP54B=$?
check "STILL POSSIBLE: a renamed tag whose first name holds nothing goes through" "$STP54B" "0" "$OUTP54B"
TAG54C="$(git -C "$P54" rev-parse zzfixture-chorale-v9)"
OUTP54C="$(push_guard "$P54" "refs/tags/zzfixture-chorale-v9 $TAG54C refs/tags/zzfixture-chorale-v9 $ZEROS")"; STP54C=$?
check "a tag pushed under the name it was made with is refused for that name once, not twice" \
    "$STP54C:$(says "$OUTP54C" "holds a real identity in 1 place(s)")" "1:yes" "$OUTP54C"

# A GUARD THAT STOPPED HAS NOT FOUND A NAME (ovation#1294). An error the guard
# did not expect ended it with python's exit 1, which the push gate reads as a
# real identity in the tree and sends the reader looking for a name that is not
# there. Python also printed the error's words, and an error raised while
# reading Dan's records can quote one. The error here is raised where the
# verdict is worked out, past the one error the guard names for itself.
T60="$(tree stopped)"
printf 'ordinary prose\n' > "$T60/notes.md"
check_unexpected_error judge run_guard "$T60"

harness_end
