#!/bin/bash
# The suite for scripts/check-forbidden-constructs.sh.
#
# ovation#53, plan 1.4. Money is Int64 minor units and the type carries no
# floating point constructor, which makes the mistake impossible to write INSIDE
# the money type. It does nothing about a `Double` declared anywhere else in the
# app, and a rule that lives only in a header is enforced by nothing (L27, L407).
#
# Every case runs against a THROWAWAY scan root through the script's own seam.
# The real default root is exercised once, deliberately, because a seam that
# hides the real path from every test leaves the real path untested (L246).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"

TARGET="scripts/check-forbidden-constructs.sh"

# The per type cases are DERIVED from the script's own list, so a type added
# there arrives with a case rather than being forbidden by a check nothing
# exercises (L41, L217). The declared total is derived from the same count, so
# the two numbers cannot drift (L70).
FORBIDDEN="$([ -x "./$TARGET" ] && "./$TARGET" --list 2>/dev/null)"
FORBIDDEN_COUNT="$(printf '%s\n' "$FORBIDDEN" | grep -c .)"
# The drawing rule's readers are a SECOND list, one call per line as it would be
# written, because that rule only applies inside the code that draws a screen and
# a bare token in a struct is exactly where it must NOT fire (ovation#255).
DRAWING="$([ -x "./$TARGET" ] && "./$TARGET" --list-drawing 2>/dev/null)"
DRAWING_COUNT="$(printf '%s\n' "$DRAWING" | grep -c .)"
# The store rule's readers are a THIRD list (ovation#133), derived the same way so
# a reader added to that rule arrives with its own cases rather than being
# forbidden by a check nothing exercises (L41, L217). Each one is put in a view's
# body, in a Button's action, and in a type that is not a view at all.
VIEWSTORE="$([ -x "./$TARGET" ] && "./$TARGET" --list-view-store 2>/dev/null)"
VIEWSTORE_COUNT="$(printf '%s\n' "$VIEWSTORE" | grep -c .)"
# The charged sum rule's shapes are a FOURTH list (ovation#956), one expression
# per line, each planted in a plain type and refused.
CHARGED="$([ -x "./$TARGET" ] && "./$TARGET" --list-charged-sum 2>/dev/null)"
CHARGED_COUNT="$(printf '%s\n' "$CHARGED" | grep -c .)"
# The raw owed rule's shapes are a FIFTH list (ovation#959), one expression per
# line, each planted in the folders that refuse it and the folders that allow it.
RAWOWED="$([ -x "./$TARGET" ] && "./$TARGET" --list-raw-owed 2>/dev/null)"
RAWOWED_COUNT="$(printf '%s\n' "$RAWOWED" | grep -c .)"
# The scratch store rule reads the TEST sources and has two lists (ovation#973),
# one line each as it would be written: the ways a test opens a store on disk, and
# the ways it deletes by hand. Every one is planted beside the plainest of the
# other list and refused.
STOREOPENS="$([ -x "./$TARGET" ] && "./$TARGET" --list-store-opens 2>/dev/null)"
STOREOPENS_COUNT="$(printf '%s\n' "$STOREOPENS" | grep -c .)"
STOREDELETES="$([ -x "./$TARGET" ] && "./$TARGET" --list-store-deletions 2>/dev/null)"
STOREDELETES_COUNT="$(printf '%s\n' "$STOREDELETES" | grep -c .)"

# The unordered pick rule's shapes are a SIXTH and SEVENTH list (ovation#954): the
# picks it must refuse and the reads it must let through, one expression per line.
PICKS="$([ -x "./$TARGET" ] && "./$TARGET" --list-unordered-pick 2>/dev/null)"
PICKS_COUNT="$(printf '%s\n' "$PICKS" | grep -c .)"
ORDERED="$([ -x "./$TARGET" ] && "./$TARGET" --list-unordered-pick-allowed 2>/dev/null)"
ORDERED_COUNT="$(printf '%s\n' "$ORDERED" | grep -c .)"

# The shared pool rule's shapes are an EIGHTH and NINTH list (ovation#972): the
# waits and global queues it must refuse and the lines it must let through, one
# line each as it would be written.
POOLED="$([ -x "./$TARGET" ] && "./$TARGET" --list-shared-pool 2>/dev/null)"
POOLED_COUNT="$(printf '%s\n' "$POOLED" | grep -c .)"
UNPOOLED="$([ -x "./$TARGET" ] && "./$TARGET" --list-shared-pool-allowed 2>/dev/null)"
UNPOOLED_COUNT="$(printf '%s\n' "$UNPOOLED" | grep -c .)"

# The discarded click rule's shapes are a TENTH and ELEVENTH list (ovation#922):
# the clicks whose failure to arrive is thrown away, and the clicks and other
# lines it must let through, one line each as it would be written in a test.
DISCARDED="$([ -x "./$TARGET" ] && "./$TARGET" --list-discarded-click 2>/dev/null)"
DISCARDED_COUNT="$(printf '%s\n' "$DISCARDED" | grep -c .)"
CLICKS_KEPT="$([ -x "./$TARGET" ] && "./$TARGET" --list-discarded-click-allowed 2>/dev/null)"
CLICKS_KEPT_COUNT="$(printf '%s\n' "$CLICKS_KEPT" | grep -c .)"

# The bare save rule's shapes are a TWELFTH and THIRTEENTH list (ovation#962): the
# saves it must refuse and the lines it must let through, one line each as it
# would be written.
BARESAVES="$([ -x "./$TARGET" ] && "./$TARGET" --list-bare-save 2>/dev/null)"
BARESAVES_COUNT="$(printf '%s\n' "$BARESAVES" | grep -c .)"
UNDOINGSAVES="$([ -x "./$TARGET" ] && "./$TARGET" --list-bare-save-allowed 2>/dev/null)"
UNDOINGSAVES_COUNT="$(printf '%s\n' "$UNDOINGSAVES" | grep -c .)"

# The window guard rule's files are a FOURTEENTH and FIFTEENTH list (ovation#1050):
# the hosted suites it must refuse and the files it must let through, each one
# file written on one line.
UNGUARDED="$([ -x "./$TARGET" ] && "./$TARGET" --list-unguarded-suite 2>/dev/null)"
UNGUARDED_COUNT="$(printf '%s\n' "$UNGUARDED" | grep -c .)"
GUARDED="$([ -x "./$TARGET" ] && "./$TARGET" --list-unguarded-suite-allowed 2>/dev/null)"
GUARDED_COUNT="$(printf '%s\n' "$GUARDED" | grep -c .)"

# The closed panel rule's shapes are a SIXTEENTH and SEVENTEENTH list (ovation#1014):
# the panels that close in the breath they ask for a change, and the code it must
# let through, each one file written on one line.
CLOSEDASKED="$([ -x "./$TARGET" ] && "./$TARGET" --list-closed-as-asked 2>/dev/null)"
CLOSEDASKED_COUNT="$(printf '%s\n' "$CLOSEDASKED" | grep -c .)"
WAITSASKED="$([ -x "./$TARGET" ] && "./$TARGET" --list-closed-as-asked-allowed 2>/dev/null)"
WAITSASKED_COUNT="$(printf '%s\n' "$WAITSASKED" | grep -c .)"

# The door rule's shapes are an EIGHTEENTH and NINETEENTH list (ovation#1150): the
# reads around the door it must refuse and the reads through it it must let pass.
DOORREADS="$([ -x "./$TARGET" ] && "./$TARGET" --list-sent-message-door 2>/dev/null)"
DOORREADS_COUNT="$(printf '%s\n' "$DOORREADS" | grep -c .)"
DOORTHROUGH="$([ -x "./$TARGET" ] && "./$TARGET" --list-sent-message-door-allowed 2>/dev/null)"
DOORTHROUGH_COUNT="$(printf '%s\n' "$DOORTHROUGH" | grep -c .)"

harness_begin "forbidden construct tests" \
    $((54 + FORBIDDEN_COUNT + 16 + 2 * DRAWING_COUNT + 7 + 3 * VIEWSTORE_COUNT + 6 + CHARGED_COUNT + 6 + 5 * RAWOWED_COUNT
       + 5 + PICKS_COUNT + ORDERED_COUNT
       + 27 + STOREOPENS_COUNT + STOREDELETES_COUNT
       + 20 + 2 * POOLED_COUNT + UNPOOLED_COUNT
       + 18 + 2 * DISCARDED_COUNT + CLICKS_KEPT_COUNT
       + 11 + 2 * BARESAVES_COUNT + UNDOINGSAVES_COUNT
       + 12 + 2 * UNGUARDED_COUNT + GUARDED_COUNT
       + 13 + 2 * CLOSEDASKED_COUNT + WAITSASKED_COUNT
       + 7 + 2 * DOORREADS_COUNT + DOORTHROUGH_COUNT
       + 2))
require_target "$TARGET"
harness_temp_dir WORK

run_on() {
    OVATION_CONSTRUCT_SCAN_ROOT="$1" OVATION_CONSTRUCT_ALLOWLIST="${2-}" "./$TARGET" 2>&1
}
status_on() {
    OVATION_CONSTRUCT_SCAN_ROOT="$1" OVATION_CONSTRUCT_ALLOWLIST="${2-}" "./$TARGET"
}
check "the folders of tests it reads by default are every one project.yml compiles into a test target" \
    "$("./$TARGET" --list-test-roots 2>/dev/null | sort)" \
    "$(sed -n 's/^ *- path: \(Ovation[A-Za-z]*\)$/\1/p' project.yml | grep -v -x 'Ovation' | sort -u)"

# The test sources are a second seam, one folder per line, beside a clean app root.
tests_run_on() {
    OVATION_CONSTRUCT_SCAN_ROOT="$STORE_APP" OVATION_CONSTRUCT_TEST_ROOTS="$1" \
        OVATION_CONSTRUCT_ALLOWLIST="${2-}" "./$TARGET" 2>&1
}
tests_status_on() {
    OVATION_CONSTRUCT_SCAN_ROOT="$STORE_APP" OVATION_CONSTRUCT_TEST_ROOTS="$1" \
        OVATION_CONSTRUCT_ALLOWLIST="${2-}" "./$TARGET"
}

# ---------------------------------------------------------------------------
# DISK WORK WHILE DRAWING (ovation#255).
#
# Written after the same mistake was made twice in one file in one evening, in
# the Settings window (ovation#247): the archive list, which VERIFIES every
# backup by hashing every file in it, was read from a view's body, and an
# archive's manifest was read from a confirmation dialog's message. A body is
# re-evaluated constantly, so both put disk work on the drawing thread on every
# redraw, which on a folder that syncs to a NAS is a frozen window. Neither was
# caught by anything; both were found by reading the code back (L27).
#
# THE LINE IS WHERE THE CODE RUNS, not what file it is in. An action closure runs
# once per press, which is where this work belongs, so the same call is refused in
# a body and allowed in a Button action, and every case below is one of the two.
# ---------------------------------------------------------------------------
check "the drawing rule still names the archive list" \
    "$(printf '%s\n' "$DRAWING" | grep -c 'archives()')" "1"
check "the drawing rule still names the manifest read behind a confirmation" \
    "$(printf '%s\n' "$DRAWING" | grep -c 'consequence(of:')" "1"

n=0
while IFS= read -r SNIPPET; do
    [ -n "$SNIPPET" ] || continue
    n=$((n + 1))
    INBODY="$WORK/drawing-body-$n"
    INACTION="$WORK/drawing-action-$n"
    mkdir -p "$INBODY" "$INACTION"
    printf 'import SwiftUI\nstruct Pane: View {\n    var body: some View {\n        let _ = %s\n        Text("pane")\n    }\n}\n' \
        "$SNIPPET" > "$INBODY/Pane.swift"
    printf 'import SwiftUI\nstruct Pane: View {\n    var body: some View {\n        Button("Go") {\n            _ = %s\n        }\n    }\n}\n' \
        "$SNIPPET" > "$INACTION/Pane.swift"
    check_exit "$SNIPPET in a view's body is refused" 1 status_on "$INBODY"
    check_exit "$SNIPPET in a Button's action is allowed" 0 status_on "$INACTION"
done <<< "$DRAWING"

# The two real instances, in the shapes they were written in.
LISTED="$WORK/drawing-listed"
mkdir -p "$LISTED"
cat > "$LISTED/Settings.swift" <<'SWIFT'
import SwiftUI
struct Settings: View {
    var restore: Restore?
    var body: some View {
        ForEach((try? restore?.archives()) ?? []) { row in
            Text(row.name)
        }
    }
}
SWIFT
check_exit "the archive list read while drawing is refused" 1 status_on "$LISTED"
check "and the refusal names the file and the line" \
    "$(run_on "$LISTED" | grep -c 'Settings.swift:5')" "1"
check "and names the rule, which forbids something the others do not" \
    "$(run_on "$LISTED" | grep -c '^disk work while drawing: ')" "1"
check "and does not print the source line" \
    "$(run_on "$LISTED" | grep -c 'ForEach')" "0"

DIALOG="$WORK/drawing-dialog"
mkdir -p "$DIALOG"
cat > "$DIALOG/Settings.swift" <<'SWIFT'
import SwiftUI
struct Settings: View {
    var restore: Restore
    @State private var confirming: String?
    var body: some View {
        Text("pane")
            .confirmationDialog("Put this back?", isPresented: .constant(true),
                                presenting: confirming) { name in
                Button("Restore", role: .destructive) { restore.restore(name) }
            } message: { name in
                Text((try? restore.consequence(of: name)) ?? "")
            }
    }
}
SWIFT
check "a manifest read inside a dialog's message is refused, though its button's action is not" \
    "$(run_on "$DIALOG" | grep -cE 'Settings.swift:[0-9]+: ')" "1"

COMPUTED="$WORK/drawing-computed"
mkdir -p "$COMPUTED"
cat > "$COMPUTED/Pane.swift" <<'SWIFT'
import SwiftUI
struct Pane: View {
    private var exists: Bool {
        FileManager.default.fileExists(atPath: "/tmp")
    }
    var body: some View {
        Text(exists ? "yes" : "no")
    }
}
SWIFT
check_exit "a computed property the body reads is part of drawing" 1 status_on "$COMPUTED"

BUILDER="$WORK/drawing-builder"
mkdir -p "$BUILDER"
cat > "$BUILDER/Pane.swift" <<'SWIFT'
import SwiftUI
struct Pane: View {
    var body: some View { row(URL(fileURLWithPath: "/tmp")) }
    private func row(_ url: URL) -> some View {
        Text(String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self))
    }
}
SWIFT
check_exit "a function that returns some View is part of drawing" 1 status_on "$BUILDER"

LABEL="$WORK/drawing-label"
mkdir -p "$LABEL"
cat > "$LABEL/Pane.swift" <<'SWIFT'
import SwiftUI
struct Pane: View {
    var restore: Restore
    var body: some View {
        Button {
            restore.restore("x")
        } label: {
            Text((try? restore.consequence(of: "x")) ?? "")
        }
    }
}
SWIFT
check "a Button's LABEL is drawing even though its action is not" \
    "$(run_on "$LABEL" | grep -cE 'Pane.swift:[0-9]+: ')" "1"

BRACE="$WORK/drawing-brace"
mkdir -p "$BRACE"
cat > "$BRACE/Pane.swift" <<'SWIFT'
import SwiftUI
struct Pane: View {
    var body: some View {
        Text("}")
        Text((try? String(contentsOf: URL(fileURLWithPath: "/tmp"))) ?? "")
    }
}
SWIFT
check_exit "a brace inside a string does not end the body early" 1 status_on "$BRACE"

for MODIFIER in 'task' 'onAppear' 'onChange(of: tick)'; do
    SAFE="$WORK/drawing-$(printf '%s' "$MODIFIER" | tr -cd 'A-Za-z')"
    mkdir -p "$SAFE"
    printf 'import SwiftUI\nstruct Pane: View {\n    var tick: Int\n    var restore: Restore\n    var body: some View {\n        Text("pane")\n            .%s {\n                _ = try? restore.archives()\n            }\n    }\n}\n' \
        "$MODIFIER" > "$SAFE/Pane.swift"
    check_exit "the same read inside .$MODIFIER runs once, not per redraw, so it is allowed" \
        0 status_on "$SAFE"
done

SERVICE="$WORK/drawing-service"
mkdir -p "$SERVICE"
cat > "$SERVICE/Reader.swift" <<'SWIFT'
import Foundation
struct Reader {
    var body: Data? { try? Data(contentsOf: URL(fileURLWithPath: "/tmp")) }
}
SWIFT
check_exit "a file declaring no view is not drawing, whatever its members are called" \
    0 status_on "$SERVICE"

MENTION="$WORK/drawing-mention"
mkdir -p "$MENTION"
cat > "$MENTION/Pane.swift" <<'SWIFT'
import SwiftUI
struct Pane: View {
    var body: some View {
        // Never call restore.archives() here: it verifies every backup.
        Text("pane")
    }
}
SWIFT
check_exit "a comment inside a body naming a reader is not a finding" 0 status_on "$MENTION"

# ---------------------------------------------------------------------------
# A clean tree.
# ---------------------------------------------------------------------------
CLEAN="$WORK/clean"
mkdir -p "$CLEAN/Domain"
cat > "$CLEAN/Domain/Money.swift" <<'SWIFT'
struct Money {
    let cents: Int64
}
SWIFT
cat > "$CLEAN/Domain/Hours.swift" <<'SWIFT'
struct Hours {
    let tenths: Int64
}
SWIFT

# THE RULES THEMSELVES ARE ASSERTED, not only the cases derived from them.
# Deriving both the loop and the declared total from the script's own list means
# DELETING a rule shrinks the coverage and the expectation together, and the run
# stays green while the rule is gone (L70). These two are the floor.
check "the money rule is still declared" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c '^Double$')" "1"
check "the calendar rule is still declared" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c '^Calendar\.current$')" "1"
check "the cooperative pool rule is still declared" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c '^Task\.detached$')" "1"
check "the send gate rule is still declared" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c '^maySend$')" "1"
check "the batched client read rule is still declared (ovation#497)" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c -F -x '.client?.')" "1"
check "the memory address key rule is still declared (ovation#685)" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c -F -x 'ObjectIdentifier')" "1"
check "the writer's own context rule is still declared (ovation#1013)" \
    "$(printf '%s\n' "$FORBIDDEN" | grep -c -F -x 'modelContext')" "1"

check_exit "a tree with no floating point types passes" 0 status_on "$CLEAN"
check "and it says how many files it actually looked at" \
    "$(run_on "$CLEAN" | grep -c 'scanned 2')" "1"

# ---------------------------------------------------------------------------
# Each forbidden type, one case each, because a check written for one of them
# is satisfied by finding any of them.
# ---------------------------------------------------------------------------
for TYPE in $FORBIDDEN; do
    BAD="$WORK/bad-$TYPE"
    mkdir -p "$BAD"
    printf 'struct Charge {\n    let amount: %s\n}\n' "$TYPE" > "$BAD/Charge.swift"
    check_exit "a $TYPE in the sources is refused" 1 status_on "$BAD"
done

# ---------------------------------------------------------------------------
# A TOKEN THAT ENDS IN PUNCTUATION, which the loop above cannot exercise (ovation#425).
#
# Its fixture writes the token as a type annotation, so whatever follows
# `GmailAuthManager(` is a newline. That is exactly the shape a trailing `\b`
# fails on, and it is not a contrived one: every long call in this codebase puts
# its first argument on the next line. The loop above therefore ALREADY covers the
# hole, and these two cases say so out loud, because a case that only passes by
# accident of how its fixture is written is one the next edit removes.
# ---------------------------------------------------------------------------
PUNCT="$WORK/bad-multiline-call"
mkdir -p "$PUNCT"
printf 'enum Sneaky {\n    static func make() throws -> GmailAuthManager {\n        try GmailAuthManager(\n            credentialsDirectory: URL(filePath: "/tmp"), scopes: ["s"])\n    }\n}\n' \
    > "$PUNCT/Sneaky.swift"
check_exit "a construction whose opening paren ends the line is still refused" \
    1 status_on "$PUNCT"
check "and the refusal names the Gmail rule rather than another" \
    "$(run_on "$PUNCT" | grep -c '^a second Gmail call site: ')" "1"

ALLOWED="$WORK/allowed-gmail-call-site"
mkdir -p "$ALLOWED/Mail"
cp "$PUNCT/Sneaky.swift" "$ALLOWED/Mail/OvationGmail.swift"
check_exit "and the one call site named in the allowlist is not refused" \
    0 status_on "$ALLOWED" "Mail/OvationGmail.swift : a second Gmail call site # the one call site"

BAD="$WORK/bad-Double"
check "the refusal names the file and the line" \
    "$(run_on "$BAD" | grep -c 'Charge.swift:2')" "1"
check "the refusal names the type it found" \
    "$(run_on "$BAD" | grep -c 'Double')" "1"
check "the refusal names WHICH rule fired, because the two forbid different things" \
    "$(run_on "$BAD" | grep -c '^floating point money: ')" "1"
check "and says nothing about the rule that did not fire" \
    "$(run_on "$BAD" | grep -c '^ambient calendar: ')" "0"
check "the refusal does NOT print the source line, which is how a comment would leak" \
    "$(run_on "$BAD" | grep -c 'struct Charge')" "0"

# ---------------------------------------------------------------------------
# Comments. The scanner has to NAME the types it forbids in order to forbid
# them, and so does every file explaining the rule, so prose is not code (L245).
# It is stripped from INSIDE the line rather than the whole line being judged by
# how it starts, because one line routinely mixes the two (L361).
# ---------------------------------------------------------------------------
COMMENTS="$WORK/comments"
mkdir -p "$COMMENTS"
cat > "$COMMENTS/Notes.swift" <<'SWIFT'
// There is deliberately no Double constructor on Money.
/* Nor any Decimal, for the same reason.
   Nor Float. */
struct Money {
    let cents: Int64 // never a Double
}
SWIFT
check_exit "a mention in a line comment is not a finding" 0 status_on "$COMMENTS"

TRAILING="$WORK/trailing"
mkdir -p "$TRAILING"
printf 'let amount: Double = 1 // a comment\n' > "$TRAILING/Bad.swift"
check_exit "code before a comment on the same line is still scanned" \
    1 status_on "$TRAILING"

IDENT="$WORK/identifiers"
mkdir -p "$IDENT"
printf 'struct DoubleEntryLedger {\n    let myDoubleCheck: Int64\n    let floatingDock: Int64\n}\n' \
    > "$IDENT/Ledger.swift"
check_exit "a longer identifier that merely contains the word is not a finding" \
    0 status_on "$IDENT"

# ---------------------------------------------------------------------------
# NOTHING SCANNED IS NOT A PASS (L98).
# ---------------------------------------------------------------------------
EMPTY="$WORK/empty"
mkdir -p "$EMPTY"
check_exit "a root holding no Swift files refuses rather than passing" 2 status_on "$EMPTY"
check "and says that it scanned nothing" \
    "$(run_on "$EMPTY" | grep -c 'no Swift files')" "1"
check_exit "a root that is not there refuses with its own exit code" \
    2 status_on "$WORK/not-here"

# ---------------------------------------------------------------------------
# The allowlist. An entry names a FILE AND THE RULE it is exempt from
# (ovation#210), carries a written reason (L233), and names a file that is there
# and a rule that exists, or it has outlived its reason.
#
# An entry used to name only a file, and the scan skipped that file entirely, so
# an exemption written for one rule silently covered all of them. The first real
# one, for the palette's colour channels, took a whole file out of the Task and
# calendar rules as well, and the scanned file count dropping by one was the
# only sign.
# ---------------------------------------------------------------------------
ALLOWED="$WORK/allowed"
mkdir -p "$ALLOWED"
printf 'let progress: Double = 0\n' > "$ALLOWED/Animation.swift"
printf 'struct Money { let cents: Int64 }\n' > "$ALLOWED/Money.swift"
check_exit "an allowlisted file and rule with a written reason is not reported" \
    0 status_on "$ALLOWED" "Animation.swift : floating point money # a SwiftUI animation fraction, never money"
check_exit "an allowlist entry with no reason is refused" \
    3 status_on "$ALLOWED" "Animation.swift : floating point money"
check_exit "an allowlist entry naming a file that is not there is refused" \
    3 status_on "$ALLOWED" "Gone.swift : floating point money # a reason for a file that no longer exists"

# AN ENTRY NAMING NO RULE IS REFUSED, rather than read as covering every rule,
# which is the reading this issue was filed against.
check_exit "an allowlist entry naming a file but no rule is refused" \
    3 status_on "$ALLOWED" "Animation.swift # a SwiftUI animation fraction, never money"
check "and the refusal says the entry names no rule" \
    "$(run_on "$ALLOWED" "Animation.swift # a SwiftUI animation fraction, never money" \
        | grep -c "^  the allowlist entry 'Animation.swift' names no rule")" "1"
check_exit "an allowlist entry naming a rule that does not exist is refused" \
    3 status_on "$ALLOWED" "Animation.swift : floating money # a misspelt rule"
check "and the refusal lists the rules an entry can name" \
    "$(run_on "$ALLOWED" "Animation.swift : floating money # a misspelt rule" \
        | grep -c '^  the rules are: floating point money, ')" "1"

# THE CLASS, not the instance: an exemption from one rule leaves every other
# rule applying to that file.
MIXED="$WORK/allowed-mixed"
mkdir -p "$MIXED"
printf 'let progress: Double = 0\nlet zone = TimeZone.current\n' > "$MIXED/Animation.swift"
check_exit "an exemption from one rule does not exempt the file from another" \
    1 status_on "$MIXED" "Animation.swift : floating point money # a SwiftUI animation fraction, never money"
check "and the rule still applying is the one reported" \
    "$(run_on "$MIXED" "Animation.swift : floating point money # a SwiftUI animation fraction, never money" \
        | grep -c '^  Animation.swift:2: TimeZone.current (ambient calendar)$')" "1"
check "and the exempted rule is not" \
    "$(run_on "$MIXED" "Animation.swift : floating point money # a SwiftUI animation fraction, never money" \
        | grep -c '(floating point money)$')" "0"

# An allowlist that has grown to cover EVERYTHING has scanned nothing, and that
# is the state in which a scanner reports exactly what a clean tree does (L98).
# With exemptions per rule, everything means every rule that reads the app for
# every app file, so the entries are derived from the rules the script declares
# rather than typed here. The rules that read only the tests are left out,
# since an app file cannot be exempted from them.
EVERYTHING="$WORK/everything-allowed"
mkdir -p "$EVERYTHING"
printf 'let progress: Double = 0\n' > "$EVERYTHING/Animation.swift"
EVERY_RULE="$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null \
    | grep -v -x 'a scratch store deleted by hand' \
    | grep -v -x 'a click whose failure is discarded' \
    | grep -v -x 'a hosted suite without the window guard' \
    | sed 's/^\(.*\)$/Animation.swift : \1 # the only file, and it is exempt from this rule/')"
check_exit "an allowlist covering every rule for every file refuses rather than passing" \
    2 status_on "$EVERYTHING" "$EVERY_RULE"

check "a refused allowlist says which entry it refused" \
    "$(OVATION_CONSTRUCT_SCAN_ROOT="$ALLOWED" \
        OVATION_CONSTRUCT_ALLOWLIST="Gone.swift : floating point money # a reason" \
        "./$TARGET" 2>&1 | grep -c "^  the allowlist entry 'Gone.swift' names a file that is not there")" "1"

# ---------------------------------------------------------------------------
# WHAT THE DEFAULT ALLOWLIST ACTUALLY COSTS, measured rather than assumed.
#
# An entry names a file AND A RULE since ovation#210, so the palette's exemption
# from the money rule no longer lets a `Task.detached` or a `Calendar.current`
# through: the cases above prove that for every entry, not only this one.
#
# What this case still holds is the exemption's REASON. The palette is scanned
# with the allowlist EMPTY and the money rule is asserted to be the only one it
# trips, so it fails the day anything else goes in the file, which is when the
# comment claiming it holds nothing but colour stops being true (L129).
# ---------------------------------------------------------------------------
PALETTE="$WORK/palette"
mkdir -p "$PALETTE"
cp "Ovation/Roster/OvationPalette.swift" "$PALETTE/"
check_exit "the exempted palette is genuinely found, so this case measures something" \
    1 status_on "$PALETTE" ""
check "and it trips no OTHER rule, which is what its exemption silently covers" \
    "$(OVATION_CONSTRUCT_SCAN_ROOT="$PALETTE" OVATION_CONSTRUCT_ALLOWLIST="" \
        "./$TARGET" 2>&1 | grep -cE 'ambient calendar|cooperative pool')" "0"


# ---------------------------------------------------------------------------
# A SCREEN WRITING THE STORE (ovation#133).
#
# Scoped to the WHOLE body of a view type rather than to the code that draws,
# which is the one way it differs from the rule above and the reason it exists:
# the danger lives in the closure a press runs, and the drawing rule skips that
# deliberately. So each reader is asserted to be refused in a Button's action,
# which is exactly where the drawing rule lets it through.
#
# MEASURED, 2026-09-19 (SwiftDataBehaviourTests, OvationSchemaProbe). A screen
# holding a stale context puts its whole snapshot back on save, so the invoice
# number an actor allocated while Dan was typing is silently overwritten. Fetching
# again repairs the held object only while the context has nothing unsaved, which
# is never true of a screen somebody is working in.
# ---------------------------------------------------------------------------
check "the store rule still names the context constructor" \
    "$(printf '%s\n' "$VIEWSTORE" | grep -c 'ModelContext(')" "1"
check "and still names save, which is what actually loses the write" \
    "$(printf '%s\n' "$VIEWSTORE" | grep -c 'save()')" "1"

n=0
while IFS= read -r SNIPPET; do
    [ -n "$SNIPPET" ] || continue
    n=$((n + 1))
    VSBODY="$WORK/store-body-$n"
    VSACTION="$WORK/store-action-$n"
    VSPLAIN="$WORK/store-plain-$n"
    mkdir -p "$VSBODY" "$VSACTION" "$VSPLAIN"
    printf 'import SwiftUI\nstruct Pane: View {\n    var body: some View {\n        let _ = %s\n        Text("pane")\n    }\n}\n' \
        "$SNIPPET" > "$VSBODY/Pane.swift"
    printf 'import SwiftUI\nstruct Pane: View {\n    var body: some View {\n        Button("Go") {\n            _ = %s\n        }\n    }\n}\n' \
        "$SNIPPET" > "$VSACTION/Pane.swift"
    printf 'import SwiftData\n@ModelActor actor Allocator {\n    func write() {\n        _ = %s\n    }\n}\n' \
        "$SNIPPET" > "$VSPLAIN/Allocator.swift"
    check_exit "$SNIPPET in a view's body is refused" 1 status_on "$VSBODY"
    check_exit "$SNIPPET in a Button's ACTION is refused too, where the drawing rule allows it" \
        1 status_on "$VSACTION"
    # The bare save, long lived context and hand made context rules refuse these
    # in an actor for their own reasons, so all three are lifted here: this case
    # measures the screen rule's scope.
    check_exit "$SNIPPET in an actor is not this rule's business" \
        0 status_on "$VSPLAIN" "$(printf '%s\n%s\n%s' \
            "Allocator.swift : a bare save # planted to measure the screen rule's scope" \
            "Allocator.swift : a long lived context beside the undoing save # planted to measure the screen rule's scope" \
            "Allocator.swift : a context made by hand # planted to measure the screen rule's scope")"
done <<< "$VIEWSTORE"

# The shape ovation#133 is actually about, written out whole: a press that
# allocates a number through a context the screen holds.
ISSUING="$WORK/store-issuing"
mkdir -p "$ISSUING"
cat > "$ISSUING/InvoiceScreen.swift" <<'SWIFT'
import SwiftData
import SwiftUI
struct InvoiceScreen: View {
    var container: ModelContainer
    var invoice: Invoice
    var body: some View {
        Button("Issue") {
            let context = ModelContext(container)
            invoice.number = 1_123
            try? context.save()
        }
    }
}
SWIFT
check_exit "a press that writes the invoice through its own context is refused" \
    1 status_on "$ISSUING"
check "and the refusal names the file and the line the context was made on" \
    "$(run_on "$ISSUING" | grep -c 'InvoiceScreen.swift:8: .*(a screen writing the store)')" "1"
check "and names the rule, which forbids something the others do not" \
    "$(run_on "$ISSUING" | grep -c '^a screen writing the store: ')" "1"
check "and does not print the source line" \
    "$(run_on "$ISSUING" | grep -c '1_123')" "0"

# The positive control for the scoping (L159). The same three tokens in a file
# that declares no view are not this rule's business, and if they were, every
# @ModelActor in the tree would trip it and the case above would pass for the
# wrong reason.
NOTAVIEW="$WORK/store-not-a-view"
mkdir -p "$NOTAVIEW"
cat > "$NOTAVIEW/Allocator.swift" <<'SWIFT'
import SwiftData
@ModelActor
actor InvoiceNumberAllocator {
    func allocate(_ invoice: Invoice) throws {
        invoice.number = 1_123
        try modelContext.save()
    }
}
SWIFT
check_exit "an actor doing exactly this work is not refused, so the scope is real" \
    0 status_on "$NOTAVIEW" "$(printf '%s\n%s' \
        "Allocator.swift : a bare save # planted to measure the screen rule's scope" \
        "Allocator.swift : a long lived context beside the undoing save # planted to measure the screen rule's scope")"

# A LONG LIVED CONTEXT BESIDE THE UNDOING SAVE (ovation#1013), in the shape it
# took: a writer reading its refusal through its own context while the write
# goes through a context of its own.
STALEREAD="$WORK/long-lived-context"
mkdir -p "$STALEREAD/Mail"
cat > "$STALEREAD/Mail/InvoiceSender.swift" <<'SWIFT'
import SwiftData
@ModelActor
actor InvoiceSender {
    func send(_ id: PersistentIdentifier) throws {
        guard let invoice = try modelContext.fetch(FetchDescriptor<Invoice>()).first else { return }
        guard invoice.sentStatus == .notSent else { return }
        try modelContainer.saveUndoingOnFailure { context in return {} }
    }
}
SWIFT
check "a refusal read through the actor's own context is refused, naming the file and the line" \
    "$(run_on "$STALEREAD" | grep -c -F -x '  Mail/InvoiceSender.swift:5: modelContext (a long lived context beside the undoing save)')" "1"
# A CONTEXT MADE BY HAND (rule thirteen). The shape this branch first wrote, a
# local context made for the call, is refused: nothing in the shape keeps it
# alive or turns its autosave off. The same read handed a context by the read
# helper passes.
HANDMADE="$WORK/hand-made-context"
mkdir -p "$HANDMADE/Mail"
cat > "$HANDMADE/Mail/InvoiceSender.swift" <<'SWIFT'
import SwiftData
@ModelActor
actor InvoiceSender {
    func send(_ id: PersistentIdentifier) throws {
        let reading = ModelContext(modelContainer)
        guard let invoice = try reading.fetch(FetchDescriptor<Invoice>()).first else { return }
        guard invoice.sentStatus == .notSent else { return }
        try modelContainer.saveUndoingOnFailure { context in return {} }
    }
}
SWIFT
check "a read through a context made by hand is refused, naming the file, the line and the rule" \
    "$(run_on "$HANDMADE" | grep -c -F -x '  Mail/InvoiceSender.swift:5: ModelContext( (a context made by hand)')" "1"
FRESHREAD="$WORK/per-call-context"
mkdir -p "$FRESHREAD/Mail"
cat > "$FRESHREAD/Mail/InvoiceSender.swift" <<'SWIFT'
import SwiftData
@ModelActor
actor InvoiceSender {
    func send(_ id: PersistentIdentifier) throws {
        try modelContainer.reading { reading in
            guard let invoice = try reading.fetch(FetchDescriptor<Invoice>()).first else { return }
            guard invoice.sentStatus == .notSent else { return }
        }
        try modelContainer.saveUndoingOnFailure { context in return {} }
    }
}
SWIFT
check_exit "the same read through the read helper passes" 0 status_on "$FRESHREAD"

# ---------------------------------------------------------------------------
# A CHARGED AMOUNT ADDED UP ON ITS OWN (ovation#956).
#
# What an invoice charges is read from its pricing. A line's own amount can
# price it through a different shoot than the invoice does, so a total of the
# stored lines can differ from the total the invoice prints.
# ---------------------------------------------------------------------------
check "the charged sum rule names the plainest total of the stored lines" \
    "$(printf '%s\n' "$CHARGED" | grep -c -F -x 'Money.sum(of: invoice.lineItems.map(\.amount))')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    SUMMED="$WORK/charged-sum-$n"
    mkdir -p "$SUMMED"
    printf 'struct Writer {\n    func charges(of invoice: Invoice) -> Money {\n        let total = %s\n        return total\n    }\n}\n' \
        "$SHAPE" > "$SUMMED/Writer.swift"
    check_exit "$SHAPE is refused" 1 status_on "$SUMMED"
done <<< "$CHARGED"

PLANTED="$WORK/charged-sum-planted"
mkdir -p "$PLANTED/Invoices"
cat > "$PLANTED/Invoices/Menu.swift" <<'SWIFT'
struct Menu {
    let isChargingSomething: Bool
    init(_ invoice: Invoice) {
        isChargingSomething = Money.sum(of: invoice.lineItems.map(\.amount)) > .zero
    }
}
SWIFT
check "a planted copy is refused, naming the file and the line" \
    "$(run_on "$PLANTED" | grep -c 'Invoices/Menu.swift:4: lineItems')" "1"
check "and names the rule, which forbids something the others do not" \
    "$(run_on "$PLANTED" | grep -c '^a charged amount added up on its own: ')" "1"

READS="$WORK/charged-sum-reads"
mkdir -p "$READS"
cat > "$READS/Menu.swift" <<'SWIFT'
struct Menu {
    func charging(_ invoice: Invoice) -> Bool {
        invoice.pricing.charged > .zero
    }
}
SWIFT
check_exit "reading the charged amount from the pricing passes" 0 status_on "$READS"

ONELINE="$WORK/charged-sum-one-line"
mkdir -p "$ONELINE"
cat > "$ONELINE/Row.swift" <<'SWIFT'
struct Row {
    func first(_ invoice: Invoice) -> Money? {
        invoice.orderedLineItems.first?.amount
    }
}
SWIFT
check_exit "one line's own amount is not a total, so it passes" 0 status_on "$ONELINE"

SAID="$WORK/charged-sum-comment"
mkdir -p "$SAID"
cat > "$SAID/Writer.swift" <<'SWIFT'
struct Writer {
    // Never Money.sum(of: invoice.lineItems.map(\.amount)); read the pricing.
    func charges(of invoice: Invoice) -> Money { invoice.pricing.charged }
}
SWIFT
check_exit "a comment naming the shape is not a finding" 0 status_on "$SAID"

# ---------------------------------------------------------------------------
# THE AMOUNT STILL OWED READ RAW (ovation#959).
#
# `amountOutstanding` goes below nothing once more money is applied than the
# invoice comes to, so a surface reading it raw disagrees with one that floors it.
# What is shown reads `amountDue`, floored once on the invoice; the raw figure is
# read only in Domain and Export. Each shape is planted in the folders the rule
# refuses it in and the folders it allows it in.
# ---------------------------------------------------------------------------
check "the raw owed rule names the PDF head's own raw figure" \
    "$(printf '%s\n' "$RAWOWED" | grep -c -F -x 'PDFText.money(invoice.amountOutstanding)')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    for FOLDER in Document Invoices Clients; do
        SHOWN="$WORK/raw-owed-$n-$FOLDER"
        mkdir -p "$SHOWN/$FOLDER"
        printf 'struct Row {\n    func figure(_ invoice: Invoice) -> Any {\n        %s\n    }\n}\n' \
            "$SHAPE" > "$SHOWN/$FOLDER/Row.swift"
        check_exit "$SHAPE in $FOLDER is refused" 1 status_on "$SHOWN"
    done
    for FOLDER in Domain Export; do
        KEPT="$WORK/raw-owed-$n-$FOLDER"
        mkdir -p "$KEPT/$FOLDER"
        printf 'struct Row {\n    func figure(_ invoice: Invoice) -> Any {\n        %s\n    }\n}\n' \
            "$SHAPE" > "$KEPT/$FOLDER/Row.swift"
        check_exit "$SHAPE in $FOLDER passes, where the raw figure belongs" 0 status_on "$KEPT"
    done
done <<< "$RAWOWED"

PLANTED="$WORK/raw-owed-planted"
mkdir -p "$PLANTED/Document"
cat > "$PLANTED/Document/Page.swift" <<'SWIFT'
struct Page {
    let amountDue: String
    init(_ invoice: Invoice) {
        amountDue = PDFText.money(invoice.amountOutstanding)
    }
}
SWIFT
check "a planted copy is refused, naming the file and the line" \
    "$(run_on "$PLANTED" | grep -c 'Document/Page.swift:4: amountOutstanding')" "1"
check "and names the rule, which forbids something the others do not" \
    "$(run_on "$PLANTED" | grep -c '^the amount still owed read raw: ')" "1"

ELSEWHERE="$WORK/raw-owed-new-folder"
mkdir -p "$ELSEWHERE/Statements"
printf 'struct Line {\n    func owed(_ invoice: Invoice) -> Money { invoice.amountOutstanding }\n}\n' \
    > "$ELSEWHERE/Statements/Line.swift"
check_exit "a folder nobody has named yet is refused too, so a new screen is covered" \
    1 status_on "$ELSEWHERE"

FLOORED="$WORK/raw-owed-floored"
mkdir -p "$FLOORED/Invoices"
cat > "$FLOORED/Invoices/Row.swift" <<'SWIFT'
struct Row {
    // Never invoice.amountOutstanding here; it goes below nothing.
    func owed(_ invoice: Invoice) -> String { PDFText.amount(invoice.amountDue) }
    func carried(_ invoice: Invoice) -> Money { invoice.amountOutstandingBeforeTax }
}
SWIFT
check_exit "the floored figure, a comment naming the raw one, and a longer name all pass" \
    0 status_on "$FLOORED"

check "the raw owed rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'the amount still owed read raw')" "1"

# ---------------------------------------------------------------------------
# A PICK FROM A LIST WITH NO ORDER (ovation#954).
#
# A SwiftData to-many comes back in no fixed order, so its first or last member
# can be a different one on the next read. Each refused shape and each allowed
# read is planted in a plain type, and the multi line case is the Clients
# screen's old label, whose `.first` sits four lines below the list it picks from.
# ---------------------------------------------------------------------------
check "the unordered pick rule names the plainest pick" \
    "$(printf '%s\n' "$PICKS" | grep -c -F -x 'payment.allocations.first')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    PICKED="$WORK/unordered-pick-$n"
    mkdir -p "$PICKED"
    printf 'struct Reader {\n    func read(_ invoice: Invoice, _ client: Client, _ payment: Payment) {\n        let value = %s\n        use(value)\n    }\n}\n' \
        "$SHAPE" > "$PICKED/Reader.swift"
    check_exit "$SHAPE is refused" 1 status_on "$PICKED"
done <<< "$PICKS"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    KEPT="$WORK/unordered-pick-allowed-$n"
    mkdir -p "$KEPT"
    printf 'struct Reader {\n    func read(_ invoice: Invoice, _ client: Client, _ payment: Payment) {\n        let value = %s\n        use(value)\n    }\n}\n' \
        "$SHAPE" > "$KEPT/Reader.swift"
    check_exit "$SHAPE passes" 0 status_on "$KEPT"
done <<< "$ORDERED"

CHAINED="$WORK/unordered-pick-planted"
mkdir -p "$CHAINED/Clients"
cat > "$CHAINED/Clients/Presenter.swift" <<'SWIFT'
struct Presenter {
    func words(for payment: Payment) -> String? {
        let against = payment.allocations
            .filter { !$0.isHeldMoney }
            .compactMap { allocation -> Int64? in
                let invoice = allocation.invoice
                return invoice?.number
            }
            .first
        return against.map { "Overpaid on invoice \(String($0))" }
    }
}
SWIFT
check "a pick four lines below its list is refused, naming the file and the list's line" \
    "$(run_on "$CHAINED" | grep -c 'Clients/Presenter.swift:3: allocations.first')" "1"
check "and names the rule, which forbids something the others do not" \
    "$(run_on "$CHAINED" | grep -c '^a pick from a list with no order: ')" "1"

TALKED="$WORK/unordered-pick-comment"
mkdir -p "$TALKED"
cat > "$TALKED/Reader.swift" <<'SWIFT'
struct Reader {
    // Never payment.allocations.first; read payment.overpaidInvoice.
    func read(_ payment: Payment) -> Invoice? { payment.overpaidInvoice }
}
SWIFT
check_exit "a comment naming the pick is not a finding" 0 status_on "$TALKED"

QUOTED="$WORK/unordered-pick-string"
mkdir -p "$QUOTED"
cat > "$QUOTED/Reader.swift" <<'SWIFT'
struct Reader {
    let hint = "payment.allocations.first is a pick from a list with no order"
}
SWIFT
check_exit "a string naming the pick is not a finding" 0 status_on "$QUOTED"

# ---------------------------------------------------------------------------
# A SCRATCH STORE DELETED BY HAND (ovation#973).
#
# A released container's store closes late, so a test that removes its store's
# folder by hand can remove it while SQLite still has the store open. Every
# such case runs inside ScratchStore.with, which deletes the folder only once
# nothing holds a file in it. The rule reads the TEST sources, and refuses a
# hand deletion in any file there that also opens a store on disk.
# ---------------------------------------------------------------------------
STORE_APP="$WORK/store-app"
mkdir -p "$STORE_APP"
printf 'struct Clean {\n    let cents: Int64\n}\n' > "$STORE_APP/Clean.swift"
FIRST_OPEN="$(printf '%s\n' "$STOREOPENS" | head -1)"
FIRST_DELETE="$(printf '%s\n' "$STOREDELETES" | head -1)"

check "the scratch store rule names a container opened over a file" \
    "$(printf '%s\n' "$STOREOPENS" | grep -c -F 'OvationSchema.container(at: url)')" "1"
check "and the deletion a defer makes" \
    "$(printf '%s\n' "$STOREDELETES" | grep -c -F -x 'try? FileManager.default.removeItem(at: folder)')" "1"

n=0
while IFS= read -r OPEN; do
    [ -n "$OPEN" ] || continue
    n=$((n + 1))
    OPENED="$WORK/store-open-$n/OvationTests"
    mkdir -p "$OPENED"
    printf 'struct HeldTests {\n    func aCase() throws {\n        defer { %s }\n        _ = %s\n    }\n}\n' \
        "$FIRST_DELETE" "$OPEN" > "$OPENED/HeldTests.swift"
    check_exit "a hand deletion beside $OPEN is refused" 1 tests_status_on "$OPENED"
done <<< "$STOREOPENS"

n=0
while IFS= read -r DELETE; do
    [ -n "$DELETE" ] || continue
    n=$((n + 1))
    DELETED="$WORK/store-delete-$n/OvationTests"
    mkdir -p "$DELETED"
    printf 'struct HeldTests {\n    func aCase() throws {\n        _ = %s\n        %s\n    }\n}\n' \
        "$FIRST_OPEN" "$DELETE" > "$DELETED/HeldTests.swift"
    check_exit "$DELETE beside an opened store is refused" 1 tests_status_on "$DELETED"
done <<< "$STOREDELETES"

PLANTED="$WORK/store-planted/OvationTests"
mkdir -p "$PLANTED"
# A clean file beside it, so the folder holds one file the rule reads.
printf 'struct Quiet {\n    let cents: Int64\n}\n' > "$PLANTED/Quiet.swift"
cat > "$PLANTED/HeldNumberTests.swift" <<'SWIFT'
struct HeldNumberTests {
    func aQuitGivesItBack() throws {
        let url = try Self.scratchStore("before-send")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let relaunched = try OvationSchema.container(at: url)
        _ = relaunched
    }
}
SWIFT
check "a planted copy is refused, naming its target's folder, the file and the line" \
    "$(tests_run_on "$PLANTED" | grep -c 'OvationTests/HeldNumberTests.swift:4: removeItem')" "1"
check "and names the rule, which forbids something the others do not" \
    "$(tests_run_on "$PLANTED" | grep -c '^a scratch store deleted by hand: ')" "1"
check "and does not print the source line" \
    "$(tests_run_on "$PLANTED" | grep -c 'deletingLastPathComponent')" "0"

HOSTED="$WORK/store-hosted/OvationHostedTests"
BESIDE="$WORK/store-hosted/OvationTests"
mkdir -p "$HOSTED" "$BESIDE"
printf 'struct Quiet {\n    let cents: Int64\n}\n' > "$BESIDE/Quiet.swift"
cp "$PLANTED/HeldNumberTests.swift" "$HOSTED/HeldNumberTests.swift"
check "every folder of tests named is read, and the finding carries its own folder" \
    "$(tests_run_on "$BESIDE
$HOSTED" | grep -c 'OvationHostedTests/HeldNumberTests.swift:4: removeItem')" "1"

DOCUMENTS="$WORK/store-documents/OvationTests"
mkdir -p "$DOCUMENTS"
cat > "$DOCUMENTS/KeptPDFTests.swift" <<'SWIFT'
struct KeptPDFTests {
    func aCase() throws {
        let folder = URL.temporaryDirectory.appending(path: "kept")
        defer { try? FileManager.default.removeItem(at: folder) }
        let container = try OvationSchema.container(inMemory: true)
        _ = container
    }
}
SWIFT
check_exit "a hand deletion in a file that opens no store on disk passes" \
    0 tests_status_on "$DOCUMENTS"

HELPED="$WORK/store-helped/OvationTests"
mkdir -p "$HELPED"
cat > "$HELPED/HeldNumberTests.swift" <<'SWIFT'
struct HeldNumberTests {
    // Never try? FileManager.default.removeItem(at: folder) here; the helper deletes.
    func aQuitGivesItBack() throws {
        try ScratchStore.with("before-send") { url in
            let relaunched = try OvationSchema.container(at: url)
            _ = relaunched
        }
    }
}
SWIFT
check_exit "a store run inside the helper, with a comment naming the deletion, passes" \
    0 tests_status_on "$HELPED"

HELPER="$WORK/store-helper/OvationTests"
mkdir -p "$HELPER/Nested"
# A clean file beside it, so the folder holds one file the rule reads.
printf 'struct Quiet {\n    let cents: Int64\n}\n' > "$HELPER/Quiet.swift"
cat > "$HELPER/ScratchStore.swift" <<'SWIFT'
enum ScratchStore {
    static func probe(_ url: URL) throws {
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        _ = container
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
SWIFT
check_exit "the helper itself is where the deletion lives, so it passes" \
    0 tests_status_on "$HELPER"
cp "$HELPER/ScratchStore.swift" "$HELPER/Nested/ScratchStore.swift"
check "a file borrowing the helper's name in a folder below is still refused" \
    "$(tests_run_on "$HELPER" | grep -c 'OvationTests/Nested/ScratchStore.swift:5: removeItem')" "1"

check_exit "an exemption naming the file, the rule and a reason lifts it" 0 \
    tests_status_on "$PLANTED" \
    "OvationTests/HeldNumberTests.swift : a scratch store deleted by hand # deletes archive files only"
check_exit "an exemption for another file leaves this one refused" 3 \
    tests_status_on "$PLANTED" \
    "OvationTests/Missing.swift : a scratch store deleted by hand # a file that is not there"
# An entry pairing a file with a rule that never reads its folder exempts
# nothing while reading as an exemption, so it is refused as a rule that does
# not exist is, in both directions.
check_exit "a test file exempted from a rule that reads only the app is refused" 3 \
    tests_status_on "$PLANTED" \
    "OvationTests/HeldNumberTests.swift : floating point money # not the rule that fired"
check "and the refusal says that rule never reads the tests" \
    "$(tests_run_on "$PLANTED" \
        "OvationTests/HeldNumberTests.swift : floating point money # not the rule that fired" \
        | grep -c "^  the allowlist entry 'OvationTests/HeldNumberTests.swift' exempts a test file from 'floating point money', which never reads the tests")" "1"
check_exit "an app file exempted from the scratch store rule is refused" 3 \
    tests_status_on "$PLANTED" "Clean.swift : a scratch store deleted by hand # reads only the tests"
check "and the refusal says that rule reads only the tests" \
    "$(tests_run_on "$PLANTED" "Clean.swift : a scratch store deleted by hand # reads only the tests" \
        | grep -c "^  the allowlist entry 'Clean.swift' exempts an app file from 'a scratch store deleted by hand', which reads only the tests")" "1"

# A folder of tests whose every file is exempt has been read not at all, which
# reports exactly what a clean folder does (L98), so it is refused as the app
# side refuses an app whose every file is exempt.
EXEMPTED="$WORK/store-all-exempt/OvationTests"
mkdir -p "$EXEMPTED"
printf 'struct QuietTests {\n    func aCase() {}\n}\n' > "$EXEMPTED/QuietTests.swift"
EXEMPT_FROM_BOTH="OvationTests/QuietTests.swift : a scratch store deleted by hand # the only file
OvationTests/QuietTests.swift : a click whose failure is discarded # the only file"
check_exit "a folder of tests whose every file is exempt from every rule reading it is not a pass" 2 \
    tests_status_on "$EXEMPTED" "$EXEMPT_FROM_BOTH"
check "and it says nothing there was read" \
    "$(tests_run_on "$EXEMPTED" "$EXEMPT_FROM_BOTH" \
        | grep -c "^CANNOT SCAN: no Swift file under $EXEMPTED was read")" "1"

APPSIDE="$WORK/store-app-side"
mkdir -p "$APPSIDE"
cat > "$APPSIDE/Restore.swift" <<'SWIFT'
struct Restore {
    func replace(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
        let container = try OvationSchema.container(at: url)
        _ = container
    }
}
SWIFT
check_exit "the app's own sources are not under this rule, which is about tests" \
    0 status_on "$APPSIDE"

MONEYTEST="$WORK/store-other-rules/OvationTests"
mkdir -p "$MONEYTEST"
printf 'struct TimingTests {\n    let seconds: Double\n    let zone = TimeZone.current\n}\n' \
    > "$MONEYTEST/TimingTests.swift"
check_exit "the app's rules are not applied to the tests, which only the test rules read" \
    0 tests_status_on "$MONEYTEST"

check_exit "a folder of tests that is not there is not a pass" \
    2 tests_status_on "$WORK/store-no-such-folder/OvationTests"
EMPTYTESTS="$WORK/store-empty/OvationTests"
mkdir -p "$EMPTYTESTS"
check_exit "and neither is one holding no Swift" 2 tests_status_on "$EMPTYTESTS"
check "and it says which folder it could not read" \
    "$(tests_run_on "$EMPTYTESTS" | grep -c "CANNOT SCAN: no Swift files under $EMPTYTESTS")" "1"

check_exit "a throwaway app root with no tests named reads none of the real ones" \
    0 status_on "$STORE_APP"
check "and says so, so a scan of the app alone is not read as a scan of both" \
    "$(run_on "$STORE_APP" | grep -c 'No test sources were named')" "1"

check "the scratch store rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a scratch store deleted by hand')" "1"

# ---------------------------------------------------------------------------
# BLOCKING WORK ON THE SHARED DISPATCH POOL (ovation#972).
#
# Dispatch's global queues share one pool of threads that stops growing at a
# ceiling, and a thread made to wait holds its place there. Each refused shape
# and each allowed line is planted in a plain type. One planted file puts a
# global queue inside a continuation.
# ---------------------------------------------------------------------------
check "the shared pool rule names a global queue" \
    "$(printf '%s\n' "$POOLED" | grep -c -F 'DispatchQueue.global(')" "2"
check "and a wait on a semaphore" \
    "$(printf '%s\n' "$POOLED" | grep -c -F -x 'semaphore.wait()')" "1"
check "and a wait on a group" \
    "$(printf '%s\n' "$POOLED" | grep -c -F -x 'group.wait()')" "1"
check "and a sync onto a queue" \
    "$(printf '%s\n' "$POOLED" | grep -c -F -x 'queue.sync { total += 1 }')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    POOLBAD="$WORK/shared-pool-$n"
    mkdir -p "$POOLBAD"
    printf 'struct Worker {\n    func work() async {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$POOLBAD/Worker.swift"
    check_exit "$SHAPE is refused" 1 status_on "$POOLBAD"
    # By THIS rule: a shape some other rule refused would exit 1 just the same.
    check "and it is the shared pool rule that refuses it" \
        "$(run_on "$POOLBAD" | grep -c -F '(blocking work on the shared dispatch pool)')" "1"
done <<< "$POOLED"

# A GLOBAL QUEUE WRITTEN WITHOUT ITS TYPE. Where Swift can infer `DispatchQueue`
# the queue is written `.global(`, which is how a queue argument is usually
# passed, and the type's name may sit on the line above or nowhere at all.
check "the shared pool rule names a global queue passed as an argument, with no type written" \
    "$(printf '%s\n' "$POOLED" | grep -c -F -x 'group.notify(queue: .global()) { copy() }')" "1"
check "and one whose type is on the declaration" \
    "$(printf '%s\n' "$POOLED" | grep -c -F -x 'let pool: DispatchQueue = .global(qos: .userInitiated)')" "1"
check "and one whose type is on the line above" \
    "$(printf '%s\n' "$POOLED" | grep -c -F -x '.global(qos: .utility).async { copy() }')" "1"
check "and concurrentPerform, which runs on the same pool and blocks its caller" \
    "$(printf '%s\n' "$POOLED" | grep -c -F 'DispatchQueue.concurrentPerform(')" "1"
check "and it lets SwiftUI's global coordinate space through, which is no queue" \
    "$(printf '%s\n' "$UNPOOLED" | grep -c -F -x 'let frame = proxy.frame(in: .global)')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    POOLOK="$WORK/shared-pool-allowed-$n"
    mkdir -p "$POOLOK"
    printf 'struct Worker {\n    func work() async {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$POOLOK/Worker.swift"
    check_exit "$SHAPE passes" 0 status_on "$POOLOK"
done <<< "$UNPOOLED"

EXPORTED="$WORK/shared-pool-planted"
mkdir -p "$EXPORTED/Export"
cat > "$EXPORTED/Export/Command.swift" <<'SWIFT'
enum Command {
    static func offTheMainActor(directory: URL) async -> Outcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: perform(directory: directory))
            }
        }
    }
}
SWIFT
check "a global queue inside a continuation is refused, naming the file and the line" \
    "$(run_on "$EXPORTED" | grep -c -F -x '  Export/Command.swift:4: DispatchQueue.global (blocking work on the shared dispatch pool)')" "1"
check "and names the rule, with the helper that gives the work a thread of its own" \
    "$(run_on "$EXPORTED" | grep -c '^blocking work on the shared dispatch pool: .*BlockingWork')" "1"

# THE HELPER IS READ LIKE ANY OTHER FILE. It starts a thread of its own and so
# holds none of these, and an allowance for it would let the pool back in at the
# one place every blocking call goes through.
HELPER="$WORK/shared-pool-helper"
mkdir -p "$HELPER/App"
printf 'enum BlockingWork {\n    static func start(_ work: @escaping () -> Void) {\n        DispatchQueue.global().async { work() }\n    }\n}\n' \
    > "$HELPER/App/BlockingWork.swift"
check "a global queue in the helper itself is refused" \
    "$(run_on "$HELPER" | grep -c -F 'App/BlockingWork.swift:3: DispatchQueue.global')" "1"

POOLTALK="$WORK/shared-pool-comment"
mkdir -p "$POOLTALK"
cat > "$POOLTALK/Worker.swift" <<'SWIFT'
struct Worker {
    // Never DispatchQueue.global().async here, and never semaphore.wait().
    func work() async { await BlockingWork.untilItAnswers { copy() } }
}
SWIFT
check_exit "a comment naming a global queue and a wait is not a finding" 0 status_on "$POOLTALK"

POOLQUOTE="$WORK/shared-pool-string"
mkdir -p "$POOLQUOTE"
cat > "$POOLQUOTE/Worker.swift" <<'SWIFT'
struct Worker {
    let hint = "queue.sync { } and group.wait() hold a thread while they wait"
}
SWIFT
check_exit "a string naming a sync and a wait is not a finding" 0 status_on "$POOLQUOTE"

# One wait a line cannot show to be harmless still has the route every rule has:
# its own file, its own rule, its own reason.
WAITING="$WORK/shared-pool-wait"
mkdir -p "$WAITING"
printf 'struct Worker {\n    func work() {\n        semaphore.wait()\n    }\n}\n' > "$WAITING/Worker.swift"
check_exit "a file exempted from the rule by name, with a reason, is not refused" \
    0 status_on "$WAITING" \
    "Worker.swift : blocking work on the shared dispatch pool # waits inside work BlockingWork already gave a thread"
check_exit "and an exemption from another rule does not lift this one" \
    1 status_on "$WAITING" \
    "Worker.swift : blocking work on the cooperative pool # a reason for the other pool"
check "the shared pool rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'blocking work on the shared dispatch pool')" "1"

# THE COOPERATIVE POOL RULE NEVER SENDS PEOPLE TO THE POOL THE SHARED POOL RULE
# REFUSES. A sentence telling whoever wrote a detached task to use a global
# queue would have the two rules answer each other for ever.
check "the cooperative pool rule does not recommend a global queue" \
    "$(run_on "$WORK/bad-Task.detached" | grep -c 'global queue, which grows')" "0"
check "and names the helper in its place" \
    "$(run_on "$WORK/bad-Task.detached" | grep -c '^blocking work on the cooperative pool: .*BlockingWork')" "1"
check "the refusal for a wait names the wait, never the source line" \
    "$(run_on "$WAITING" | grep -c -F -x '  Worker.swift:3: .wait( (blocking work on the shared dispatch pool)')" "1"

# ---------------------------------------------------------------------------
# A CLICK WHOSE FAILURE IS DISCARDED (ovation#922).
#
# RealClick.click and RealClick.sweep throw NotDelivered when a click could not
# reach a key window, so a test that throws that away reads a click that never
# arrived as one that pressed nothing, and a case expecting no press passes.
# Each refused shape and each allowed line is planted in a hosted test.
# ---------------------------------------------------------------------------
check "the discarded click rule names a click under try?" \
    "$(printf '%s\n' "$DISCARDED" | grep -c -F -x 'try? RealClick.click(at: point, in: window)')" "1"
check "and lets the plain try through" \
    "$(printf '%s\n' "$CLICKS_KEPT" | grep -c -F -x 'try RealClick.click(at: point, in: window)')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    CLICKBAD="$WORK/click-discarded-$n/OvationHostedTests"
    mkdir -p "$CLICKBAD"
    printf 'struct ClickTests {\n    func aCase() async throws {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$CLICKBAD/ClickTests.swift"
    check_exit "$SHAPE is refused" 1 tests_status_on "$CLICKBAD"
    check "and it is the discarded click rule that refuses it" \
        "$(tests_run_on "$CLICKBAD" | grep -c -F '(a click whose failure is discarded)')" "1"
done <<< "$DISCARDED"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    CLICKOK="$WORK/click-kept-$n/OvationHostedTests"
    mkdir -p "$CLICKOK"
    printf 'struct ClickTests {\n    func aCase() async throws {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$CLICKOK/ClickTests.swift"
    check_exit "$SHAPE passes" 0 tests_status_on "$CLICKOK"
done <<< "$CLICKS_KEPT"

CLICKED="$WORK/click-planted/OvationHostedTests"
mkdir -p "$CLICKED"
cat > "$CLICKED/WholeRowTests.swift" <<'SWIFT'
struct WholeRowTests {
    func theClearEndDoesNothing() throws {
        let window = RealClick.host(button, size: CGSize(width: 240, height: 40))
        try? RealClick.click(at: Self.atTheClearEnd, in: window)
        #expect(pressed == 0)
    }
}
SWIFT
check "a planted copy is refused, naming its folder, the file, the line and the try" \
    "$(tests_run_on "$CLICKED" | grep -c -F -x '  OvationHostedTests/WholeRowTests.swift:4: try? (a click whose failure is discarded)')" "1"
check "and names the rule, with the reason a discarded click passes a case" \
    "$(tests_run_on "$CLICKED" | grep -c '^a click whose failure is discarded: .*NotDelivered')" "1"
check "and does not print the source line" \
    "$(tests_run_on "$CLICKED" | grep -c 'atTheClearEnd')" "0"

SPLIT="$WORK/click-split/OvationHostedTests"
mkdir -p "$SPLIT"
cat > "$SPLIT/ClickTests.swift" <<'SWIFT'
struct ClickTests {
    func aCase() async {
        _ = try?
            await RealClick.click(at: Self.onTheWords, in: window)
    }
}
SWIFT
check "a try? on the line above the click is refused, at the click's line" \
    "$(tests_run_on "$SPLIT" | grep -c -F -x '  OvationHostedTests/ClickTests.swift:4: try? (a click whose failure is discarded)')" "1"

CAUGHT="$WORK/click-caught/OvationHostedTests"
mkdir -p "$CAUGHT"
cat > "$CAUGHT/ClickTests.swift" <<'SWIFT'
struct ClickTests {
    func aCase() throws {
        do {
            try RealClick.click(at: Self.onTheWords, in: window)
        } catch {
        }
    }
}
SWIFT
check "a click inside a do block with a catch is refused, at the click's line" \
    "$(tests_run_on "$CAUGHT" | grep -c -F -x '  OvationHostedTests/ClickTests.swift:4: catch (a click whose failure is discarded)')" "1"

CLICKTALK="$WORK/click-comment/OvationHostedTests"
mkdir -p "$CLICKTALK"
cat > "$CLICKTALK/ClickTests.swift" <<'SWIFT'
struct ClickTests {
    // Never try? RealClick.click(at:in:) here: the click may not have arrived.
    func aCase() throws { try RealClick.click(at: Self.onTheWords, in: window) }
}
SWIFT
check_exit "a comment naming a discarded click is not a finding" 0 tests_status_on "$CLICKTALK"

CLICKQUOTE="$WORK/click-string/OvationHostedTests"
mkdir -p "$CLICKQUOTE"
cat > "$CLICKQUOTE/ClickTests.swift" <<'SWIFT'
struct ClickTests {
    let hint = "try? RealClick.click(at: point, in: window) hides a click that never arrived"
}
SWIFT
check_exit "a string naming a discarded click is not a finding" 0 tests_status_on "$CLICKQUOTE"

# THE HELPER IS READ LIKE ANY OTHER FILE, and inside it a click is written
# without its type's name.
CLICKHELPER="$WORK/click-helper/OvationHostedTests"
mkdir -p "$CLICKHELPER"
cat > "$CLICKHELPER/RealClick.swift" <<'SWIFT'
enum RealClick {
    static func sweep(x: CGFloat, in window: NSWindow) throws {
        for top in stride(from: 0, to: 100, by: 8) {
            _ = try? click(at: NSPoint(x: x, y: top), in: window)
        }
    }
}
SWIFT
check "a click the helper discards inside itself is refused" \
    "$(tests_run_on "$CLICKHELPER" | grep -c -F -x '  OvationHostedTests/RealClick.swift:4: try? (a click whose failure is discarded)')" "1"

CLICKHELPED="$WORK/click-helper-plain/OvationHostedTests"
mkdir -p "$CLICKHELPED"
cat > "$CLICKHELPED/RealClick.swift" <<'SWIFT'
enum RealClick {
    static func click(at point: NSPoint, in window: NSWindow) throws -> Bool { true }
    static func sweep(x: CGFloat, in window: NSWindow) throws {
        switch try click(at: NSPoint(x: x, y: 0), in: window) {
        default: break
        }
        _ = try? Data(contentsOf: url)
    }
}
SWIFT
check_exit "the helper declaring the click and calling it with a plain try passes" \
    0 tests_status_on "$CLICKHELPED"

BARE="$WORK/click-bare/OvationHostedTests"
mkdir -p "$BARE"
printf 'struct PanelTests {\n    func aCase() {\n        try? click(at: point)\n    }\n}\n' > "$BARE/PanelTests.swift"
check_exit "a click of a test's own, in a file that is not the helper, passes" \
    0 tests_status_on "$BARE"

check_exit "an exemption naming the file, the rule and a reason lifts it" 0 \
    tests_status_on "$CLICKED" \
    "OvationHostedTests/WholeRowTests.swift : a click whose failure is discarded # the case measures the window, not the click"
check_exit "and an exemption from the other test rule does not lift this one" 1 \
    tests_status_on "$CLICKED" \
    "OvationHostedTests/WholeRowTests.swift : a scratch store deleted by hand # a reason for the store rule"
check_exit "an app file exempted from the discarded click rule is refused" 3 \
    tests_status_on "$CLICKED" "Clean.swift : a click whose failure is discarded # reads only the tests"

# The scratch store helper is left out of the store rule only.
STOREHELPER="$WORK/click-store-helper/OvationTests"
mkdir -p "$STOREHELPER"
printf 'enum ScratchStore {\n    static func poke() {\n        try? RealClick.click(at: point, in: window)\n    }\n}\n' \
    > "$STOREHELPER/ScratchStore.swift"
check "the scratch store helper is still read by the discarded click rule" \
    "$(tests_run_on "$STOREHELPER" | grep -c -F -x '  OvationTests/ScratchStore.swift:3: try? (a click whose failure is discarded)')" "1"

CLICKAPP="$WORK/click-app-side"
mkdir -p "$CLICKAPP"
printf 'struct Poke {\n    func poke() {\n        try? RealClick.click(at: point, in: window)\n    }\n}\n' > "$CLICKAPP/Poke.swift"
check_exit "the app's own sources are not under the discarded click rule, which is about tests" \
    0 status_on "$CLICKAPP"

check "the discarded click rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a click whose failure is discarded')" "1"

# ---------------------------------------------------------------------------
# A BARE SAVE (ovation#962, ovation#1013).
#
# A save of a context its caller keeps leaves a failed save's change in that
# context for the caller's next save to store, a delete included. Every write
# goes through the undoing save instead. Each refused shape and each allowed
# line is planted in a plain type.
# ---------------------------------------------------------------------------
check "the bare save rule names a context's save" \
    "$(printf '%s\n' "$BARESAVES" | grep -c -F -x 'try context.save()')" "1"
check "and a save made through a closure's argument" \
    "$(printf '%s\n' "$BARESAVES" | grep -c -F -x 'static let savingRecord: RecordSave = { try $0.save() }')" "1"
check "and a save with no receiver written" \
    "$(printf '%s\n' "$BARESAVES" | grep -c -F -x 'try save()')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    SAVEBAD="$WORK/bare-save-$n"
    mkdir -p "$SAVEBAD"
    printf 'actor Writer {\n    func write() throws {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$SAVEBAD/Writer.swift"
    check_exit "$SHAPE is refused" 1 status_on "$SAVEBAD"
    # By THIS rule: a shape some other rule refused would exit 1 just the same.
    check "and it is the bare save rule that refuses it" \
        "$(run_on "$SAVEBAD" | grep -c -F '(a bare save)')" "1"
done <<< "$BARESAVES"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    SAVEOK="$WORK/bare-save-allowed-$n"
    mkdir -p "$SAVEOK"
    printf 'actor Writer {\n    func write() throws {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$SAVEOK/Writer.swift"
    check_exit "$SHAPE passes" 0 status_on "$SAVEOK"
done <<< "$UNDOINGSAVES"

SAVED="$WORK/bare-save-planted"
mkdir -p "$SAVED/Domain"
cat > "$SAVED/Domain/DueDateWriter.swift" <<'SWIFT'
actor DueDateWriter {
    func setDueDate(_ due: BusinessDate, on invoice: Invoice) throws {
        invoice.dueDate = due
        try modelContext.save()
    }
}
SWIFT
check "a writer's own save is refused, naming the file and the line" \
    "$(run_on "$SAVED" | grep -c -F -x '  Domain/DueDateWriter.swift:4: save() (a bare save)')" "1"
check "and names the rule, with the save to use in its place" \
    "$(run_on "$SAVED" | grep -c '^a bare save: .*saveUndoingOnFailure')" "1"

# THE HELPER IS EXEMPT BY NAME, and only by name: its one save is the rule.
UNDOING="$WORK/bare-save-helper"
mkdir -p "$UNDOING/Persistence"
printf 'extension ModelContainer {\n    func commit(_ context: ModelContext) throws {\n        try context.save()\n    }\n}\n' \
    > "$UNDOING/Persistence/UndoingSave.swift"
check_exit "the helper's save is refused when nothing exempts it" 1 status_on "$UNDOING"
check_exit "and passes when its file is exempted by name, with a reason" \
    0 status_on "$UNDOING" \
    "Persistence/UndoingSave.swift : a bare save # this IS the undoing save"
check_exit "and an exemption from another rule does not lift this one" \
    1 status_on "$UNDOING" \
    "Persistence/UndoingSave.swift : blocking work on the shared dispatch pool # a reason for the other rule"

SAVETALK="$WORK/bare-save-comment"
mkdir -p "$SAVETALK"
cat > "$SAVETALK/Writer.swift" <<'SWIFT'
actor Writer {
    // Never try modelContext.save() here: the undoing save drops a failed write.
    func write() throws { try modelContainer.saveUndoingOnFailure { _ in {} } }
}
SWIFT
check_exit "a comment naming a save is not a finding" 0 status_on "$SAVETALK"

SAVEQUOTE="$WORK/bare-save-string"
mkdir -p "$SAVEQUOTE"
cat > "$SAVEQUOTE/Writer.swift" <<'SWIFT'
struct Writer {
    let hint = "context.save() keeps a failed write for the next one"
}
SWIFT
check_exit "a string naming a save is not a finding" 0 status_on "$SAVEQUOTE"

check "the bare save rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a bare save')" "1"

# ---------------------------------------------------------------------------
# A HOSTED SUITE WITHOUT THE WINDOW GUARD (ovation#1050).
#
# A window a hosted case leaves open is handed key where the test app is active,
# so a later case's click is swallowed. `.leavesNoWindow` closes and catches
# those, but only in a suite carrying it. Each refused shape and each allowed
# file is planted in a folder of hosted tests.
# ---------------------------------------------------------------------------
check "the window guard rule names a suite with only a time limit" \
    "$(printf '%s\n' "$UNGUARDED" | grep -c -F -x '@Suite(.timeLimit(.minutes(1))) struct PaneTests { @Test func drawn() {} }')" "1"
check "and lets the suite carrying the guard through" \
    "$(printf '%s\n' "$GUARDED" | grep -c -F -x '@Suite(.timeLimit(.minutes(1)), .leavesNoWindow) struct PaneTests { @Test func drawn() {} }')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    SUITEBAD="$WORK/suite-unguarded-$n/OvationHostedTests"
    mkdir -p "$SUITEBAD"
    printf '%s\n' "$SHAPE" > "$SUITEBAD/PaneTests.swift"
    check_exit "$SHAPE is refused" 1 tests_status_on "$SUITEBAD"
    check "and it is the window guard rule that refuses it" \
        "$(tests_run_on "$SUITEBAD" | grep -c -F '(a hosted suite without the window guard)')" "1"
done <<< "$UNGUARDED"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    SUITEOK="$WORK/suite-guarded-$n/OvationHostedTests"
    mkdir -p "$SUITEOK"
    printf '%s\n' "$SHAPE" > "$SUITEOK/PaneTests.swift"
    check_exit "$SHAPE passes" 0 tests_status_on "$SUITEOK"
done <<< "$GUARDED"

UNGUARDEDSUITE="$WORK/suite-planted/OvationHostedTests"
mkdir -p "$UNGUARDEDSUITE"
cat > "$UNGUARDEDSUITE/WholeRowTests.swift" <<'SWIFT'
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WholeRowTests {
    @Test("a row answers a click at its clear end")
    func theClearEndAnswers() {}
}
SWIFT
check "a planted copy is refused, naming its folder, the file, the line and the @Suite" \
    "$(tests_run_on "$UNGUARDEDSUITE" | grep -c -F -x '  OvationHostedTests/WholeRowTests.swift:4: @Suite (a hosted suite without the window guard)')" "1"
check "and names the rule, with the reason a window left open fails a later case" \
    "$(tests_run_on "$UNGUARDEDSUITE" | grep -c '^a hosted suite without the window guard: .*leavesNoWindow')" "1"
check "and does not print the source line" \
    "$(tests_run_on "$UNGUARDEDSUITE" | grep -c 'clear end')" "0"

TRAITLINES="$WORK/suite-lines/OvationHostedTests"
mkdir -p "$TRAITLINES"
cat > "$TRAITLINES/PaneTests.swift" <<'SWIFT'
@Suite(
    .timeLimit(.minutes(1)),
    .leavesNoWindow
)
struct PaneTests {
    @Test func drawn() {}
}
SWIFT
check_exit "a suite whose traits run over several lines, the guard among them, passes" \
    0 tests_status_on "$TRAITLINES"

TRAITCOMMENT="$WORK/suite-comment/OvationHostedTests"
mkdir -p "$TRAITCOMMENT"
cat > "$TRAITCOMMENT/PaneTests.swift" <<'SWIFT'
// Carries .leavesNoWindow, says the comment, though the suite does not.
@Suite(.timeLimit(.minutes(1)))
struct PaneTests {
    @Test func drawn() {}
}
SWIFT
check "a comment naming the guard does not stand for it" \
    "$(tests_run_on "$TRAITCOMMENT" | grep -c -F -x '  OvationHostedTests/PaneTests.swift:2: @Suite (a hosted suite without the window guard)')" "1"

# Only the hosted tests put up windows, so the pure tests' folder is not read.
PURESUITE="$WORK/suite-pure/OvationTests"
mkdir -p "$PURESUITE"
cp "$UNGUARDEDSUITE/WholeRowTests.swift" "$PURESUITE/WholeRowTests.swift"
check_exit "the same suite in the pure tests' folder passes" 0 tests_status_on "$PURESUITE"

check_exit "an exemption naming the file, the rule and a reason lifts it" 0 \
    tests_status_on "$UNGUARDEDSUITE" \
    "OvationHostedTests/WholeRowTests.swift : a hosted suite without the window guard # a suite that puts up no window"
check_exit "and an exemption from another test rule does not lift this one" 1 \
    tests_status_on "$UNGUARDEDSUITE" \
    "OvationHostedTests/WholeRowTests.swift : a click whose failure is discarded # a reason for the click rule"
check_exit "an app file exempted from the window guard rule is refused" 3 \
    tests_status_on "$UNGUARDEDSUITE" "Clean.swift : a hosted suite without the window guard # reads only the tests"

check "the window guard rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a hosted suite without the window guard')" "1"

# ---------------------------------------------------------------------------
# A PANEL CLOSED AS IT ASKS FOR A CHANGE (ovation#1014).
#
# A panel that closes in the same breath it hands a change away has nowhere to
# say the refusal that comes back, and what was typed in it is gone. Each refused
# shape and each allowed one is a whole file on one line, planted as it is.
# ---------------------------------------------------------------------------
check "the closed panel rule names a panel's Save that closes it" \
    "$(printf '%s\n' "$CLOSEDASKED" | grep -c -F -x 'struct Panel { let save: (Int) -> Void; let close: () -> Void; func press() { save(1); close() } }')" "1"
check "and a panel whose open flag is cleared as it asks" \
    "$(printf '%s\n' "$CLOSEDASKED" | grep -c -F -x 'struct Screen { var create: ((String) -> Void)?; @State private var panelIsOpen = true; func commit() { create?("Travel"); panelIsOpen = false } }')" "1"
check "and lets a panel that closes on the answer through" \
    "$(printf '%s\n' "$WAITSASKED" | grep -c -F -x 'struct Shell { let write: (Int) async -> Void; @State var panelIsOpen = true; func saved() async { await write(1); panelIsOpen = false } }')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    CLOSEDBAD="$WORK/closed-as-asked-$n"
    mkdir -p "$CLOSEDBAD"
    printf '%s\n' "$SHAPE" > "$CLOSEDBAD/Panel.swift"
    check_exit "$SHAPE is refused" 1 status_on "$CLOSEDBAD"
    # By THIS rule: a shape some other rule refused would exit 1 just the same.
    check "and it is the closed panel rule that refuses it" \
        "$(run_on "$CLOSEDBAD" | grep -c -F '(a panel closed as it asks for a change)')" "1"
done <<< "$CLOSEDASKED"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    CLOSEDOK="$WORK/closed-as-asked-allowed-$n"
    mkdir -p "$CLOSEDOK"
    printf '%s\n' "$SHAPE" > "$CLOSEDOK/Panel.swift"
    check_exit "$SHAPE passes" 0 status_on "$CLOSEDOK"
done <<< "$WAITSASKED"

# The line panel as the invoice screen floated it before ovation#1014, written out.
CLOSEDLINE="$WORK/closed-as-asked-planted"
mkdir -p "$CLOSEDLINE/Invoices"
cat > "$CLOSEDLINE/Invoices/Screen.swift" <<'SWIFT'
struct Screen {
    static func lineSheet(change: @escaping (Int) -> Void,
                          close: @escaping () -> Void) -> some View {
        Panel(
            save: { amount in
                switch amount {
                case 0: change(0)
                default: change(amount)
                }
                close()
            },
            remove: {
                change(-1)
                close()
            },
            close: close)
    }
}
SWIFT
check "a panel's Save that closes it is refused, naming the file and the line" \
    "$(run_on "$CLOSEDLINE" | grep -c -F -x '  Invoices/Screen.swift:10: close() (a panel closed as it asks for a change)')" "1"
check "and its Remove beside it is refused on its own line" \
    "$(run_on "$CLOSEDLINE" | grep -c -F -x '  Invoices/Screen.swift:14: close() (a panel closed as it asks for a change)')" "1"
check "and names the rule, with the shared answer to wait on" \
    "$(run_on "$CLOSEDLINE" | grep -c '^a panel closed as it asks for a change: .*PanelAnswer')" "1"

# The same panel once it waits: the screen closes it when the answer is saved.
WAITINGLINE="$WORK/closed-as-asked-waits"
mkdir -p "$WAITINGLINE/Invoices"
cat > "$WAITINGLINE/Invoices/Screen.swift" <<'SWIFT'
struct Screen {
    static func lineSheet(change: @escaping (Int) -> Void,
                          close: @escaping () -> Void) -> some View {
        Panel(
            save: { amount in
                switch amount {
                case 0: change(0)
                default: change(amount)
                }
            },
            remove: { change(-1) },
            close: close)
    }

    private func closeTheLinePanel() {
        lineBeingChanged = nil
    }
}
SWIFT
check_exit "the same panel passes once it leaves closing to the answer" 0 status_on "$WAITINGLINE"

CLOSEDTALK="$WORK/closed-as-asked-comment"
mkdir -p "$CLOSEDTALK"
cat > "$CLOSEDTALK/Panel.swift" <<'SWIFT'
struct Panel {
    let save: (Int) -> Void
    // Never save(1); close() here: the answer is what closes the panel.
    func press() { save(1) }
}
SWIFT
check_exit "a comment naming the shape is not a finding" 0 status_on "$CLOSEDTALK"

CLOSEDQUOTE="$WORK/closed-as-asked-string"
mkdir -p "$CLOSEDQUOTE"
cat > "$CLOSEDQUOTE/Panel.swift" <<'SWIFT'
struct Panel {
    let save: (String) -> Void
    func press() { save("then close() it") }
}
SWIFT
check_exit "a string naming a close is not a finding" 0 status_on "$CLOSEDQUOTE"

check_exit "an exemption naming the file, the rule and a reason lifts it" 0 \
    status_on "$CLOSEDLINE" \
    "Invoices/Screen.swift : a panel closed as it asks for a change # a reason planted to measure the exemption"
check_exit "and an exemption from another rule does not lift this one" 1 \
    status_on "$CLOSEDLINE" \
    "Invoices/Screen.swift : a bare save # a reason for the other rule"

check "the closed panel rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a panel closed as it asks for a change')" "1"

# THE REAL SOURCES, WITH NOTHING EXEMPTED, so an exemption added to this rule
# later cannot hide a panel that closes as it asks: every panel waits on its answer.
check "the real sources hold no panel closed as it asks, with nothing exempted" \
    "$(OVATION_CONSTRUCT_SCAN_ROOT=Ovation OVATION_CONSTRUCT_ALLOWLIST="" "./$TARGET" 2>&1 \
        | grep -c -F '(a panel closed as it asks for a change)')" "0"

# ---------------------------------------------------------------------------
# A SENT MESSAGE READ AROUND ITS DOOR (ovation#1150).
#
# A reminder or copy writes its row before Gmail answers, marked unconfirmed, so
# a read of the relationship or a fetch of the model counts a message that may
# never have gone. Each shape is planted in an app file and refused, each allowed
# line passes, and the door and the frozen shapes are where it may be named.
# ---------------------------------------------------------------------------
check "the door rule names a read of the relationship" \
    "$(printf '%s\n' "$DOORREADS" | grep -c -F -x 'let all = invoice.sentMessages')" "1"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    AROUND="$WORK/door-around-$n/Invoices"
    mkdir -p "$AROUND"
    printf 'struct Reader {\n    func read(_ invoice: Invoice) throws {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$AROUND/Reader.swift"
    check_exit "$SHAPE is refused" 1 status_on "$(dirname "$AROUND")"
    check "and it is the door rule that refuses it" \
        "$(run_on "$(dirname "$AROUND")" | grep -c -F '(a sent message read around its door)')" "1"
done <<< "$DOORREADS"

n=0
while IFS= read -r SHAPE; do
    [ -n "$SHAPE" ] || continue
    n=$((n + 1))
    THROUGH="$WORK/door-through-$n/Invoices"
    mkdir -p "$THROUGH"
    printf 'struct Reader {\n    func read(_ invoice: Invoice) throws {\n        %s\n    }\n}\n' \
        "$SHAPE" > "$THROUGH/Reader.swift"
    check_exit "$SHAPE passes" 0 status_on "$(dirname "$THROUGH")"
done <<< "$DOORTHROUGH"

DOOR="$WORK/door-itself"
mkdir -p "$DOOR/Domain" "$DOOR/Persistence"
printf 'extension Invoice {\n    var all: [SentMessage] { sentMessages }\n}\n' > "$DOOR/Domain/SentMessage.swift"
printf 'final class Invoice {\n    var sentMessages: [SentMessage] = []\n    var count: Int { sentMessages.count }\n}\n' \
    > "$DOOR/Persistence/OvationSchemaV7Shape.swift"
check_exit "the door and a frozen shape may name the relationship" 0 status_on "$DOOR"

DECLARED="$WORK/door-declared/Domain"
mkdir -p "$DECLARED"
cat > "$DECLARED/Invoice.swift" <<'SWIFT'
final class Invoice {
    @Relationship(deleteRule: .cascade, inverse: \SentMessage.invoice)
    var sentMessages: [SentMessage] = []
    var sentMessagesCopy: [SentMessage] = []
    var count: Int { sentMessages.count }
}
SWIFT
check "the relationship's declaration passes, and a read beside it in the same file is refused" \
    "$(run_on "$(dirname "$DECLARED")" | grep -c -F 'Domain/Invoice.swift:5: sentMessages (a sent message read around its door)')" "1"
check "and the declaration itself is not a finding" \
    "$(run_on "$(dirname "$DECLARED")" | grep -c -F 'Domain/Invoice.swift:3:')" "0"

READINGDECLARATION="$WORK/door-declared-read/Clients"
mkdir -p "$READINGDECLARATION"
printf 'struct Row {\n    func read(_ invoice: Invoice) {\n        var sentMessages: [SentMessage] = invoice.sentMessages\n        _ = sentMessages\n    }\n}\n' \
    > "$READINGDECLARATION/Row.swift"
check "a declaration that reads the relationship is still refused" \
    "$(run_on "$(dirname "$READINGDECLARATION")" | grep -c -F 'Clients/Row.swift:3: sentMessages')" "1"

SAIDDOOR="$WORK/door-comment/Invoices"
mkdir -p "$SAIDDOOR"
printf 'struct Row {\n    // Never invoice.sentMessages; read invoice.orderedSentMessages.\n    let label = "sentMessages"\n}\n' \
    > "$SAIDDOOR/Row.swift"
check_exit "a comment or a string naming the relationship is not a finding" 0 status_on "$(dirname "$SAIDDOOR")"

check "the door rule can be named by an exemption" \
    "$([ -x "./$TARGET" ] && "./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a sent message read around its door')" "1"

PICKED="$WORK/platform-date-control/Invoices"
mkdir -p "$PICKED"
printf 'struct Row: View {\n    var body: some View {\n        DatePicker("Day", selection: $day)\n    }\n}\n' > "$PICKED/Row.swift"
check "a platform date picker planted in a screen is refused, naming the file and the line" \
    "$(run_on "$(dirname "$PICKED")" | grep -c -F -x '  Invoices/Row.swift:3: DatePicker (a platform date control)')" "1"
check "and names the fields to use in its place" \
    "$(run_on "$(dirname "$PICKED")" | grep -c '^a platform date control: .*DateDigitsField.*TimeDigitsField')" "1"
check "the real sources hold no platform date control, with nothing exempted" \
    "$(OVATION_CONSTRUCT_SCAN_ROOT=Ovation OVATION_CONSTRUCT_ALLOWLIST="" "./$TARGET" 2>&1 \
        | grep -F '(a platform date control)')" ""
check "and the scanner exempts no file from that rule" \
    "$(grep -c ' : a platform date control #' "$TARGET")" "0"

TIPPED="$WORK/tipped"
mkdir -p "$TIPPED/Invoices" "$TIPPED/Document"
printf 'struct Word: View {\n    var body: some View {\n        Text("Review")\n            .help("Waiting on the tax status.")\n    }\n}\n' \
    | tee "$TIPPED/Invoices/Word.swift" > "$TIPPED/Document/Word.swift"
printf 'final class Word: NSView {\n    func says(_ why: String) { toolTip = why }\n}\n' > "$TIPPED/Invoices/Drawn.swift"
printf 'final class Word: NSView {\n    func says(_ why: String) {\n        addToolTip(bounds, owner: why, userData: nil)\n        matrix.setToolTip(why, for: cell)\n    }\n}\n' > "$TIPPED/Invoices/Added.swift"
TIPPED_SAYS="$(run_on "$TIPPED")"
check "the platform's own tooltip planted on the invoice screen is refused, naming the file and the line" \
    "$(printf '%s\n' "$TIPPED_SAYS" | grep -c -F -x '  Invoices/Word.swift:4: .help( (a platform tooltip on the invoice screen)')" "1"
check "and so is one set on a view of its own" \
    "$(printf '%s\n' "$TIPPED_SAYS" | grep -c -F -x '  Invoices/Drawn.swift:2: toolTip (a platform tooltip on the invoice screen)')" "1"
check "and so is one added to a rectangle of a view" \
    "$(printf '%s\n' "$TIPPED_SAYS" | grep -c -F -x '  Invoices/Added.swift:3: addToolTip (a platform tooltip on the invoice screen)')" "1"
check "and so is one set on a cell" \
    "$(printf '%s\n' "$TIPPED_SAYS" | grep -c -F -x '  Invoices/Added.swift:4: setToolTip (a platform tooltip on the invoice screen)')" "1"
check "and names what to draw in its place" \
    "$(printf '%s\n' "$TIPPED_SAYS" | grep -c '^a platform tooltip on the invoice screen: .*FootWaitingWord')" "1"
check "a file outside the invoice screen's folder is not under that rule" \
    "$(printf '%s\n' "$TIPPED_SAYS" | grep -c -F 'Document/Word.swift')" "0"
check "the real sources hold no platform tooltip on the invoice screen, with nothing exempted" \
    "$(OVATION_CONSTRUCT_SCAN_ROOT=Ovation OVATION_CONSTRUCT_ALLOWLIST="" "./$TARGET" 2>&1 \
        | grep -F '(a platform tooltip on the invoice screen)')" ""
check "and that rule can be named by an exemption" \
    "$("./$TARGET" --list-rules 2>/dev/null | grep -c -x 'a platform tooltip on the invoice screen')" "1"

# ---------------------------------------------------------------------------
# The real roots, once, so the seam is not the only thing ever measured (L246).
# ---------------------------------------------------------------------------
check_exit "Ovation's own sources pass, scanned at the real default roots" \
    0 "./$TARGET"
check "and the real scan reads the tests as well as the app" \
    "$("./$TARGET" 2>&1 | grep -c -E 'and [0-9]+ test file\(s\)')" "1"


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
