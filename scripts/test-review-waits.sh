#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "review waits tests" 23

TARGET="scripts/check-review-waits.sh"
LISTING="scripts/outside-the-review-wait.tsv"
require_target "$TARGET"
require_target "$LISTING"
harness_temp_dir WORK

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/Ovation/Roster" "$root/Ovation/Invoices" "$root/scripts"
    cat > "$root/Ovation/Roster/ShellView.swift" <<'SWIFT'
struct ShellView: View {
    // Task { await writeDiscount(invoice) } is what this file must never hold
    let said = "Task { await writeDiscount(invoice) }"
    func setDiscount() {
        changesBeingSaved.save(on: invoice) { await writeDiscount?(invoice, discount) }
    }
    func markCleared() { Task { await cleared(check) } }
}
SWIFT
    printf 'Ovation/Roster/ShellView.swift\tcleared\tChanges nothing that is billed.\n' > "$root/$LISTING"
    printf '%s' "$root"
}
scan() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }

CLEAN="$(stage clean)"
OUT="$(scan "$CLEAN")"; ST=$?
check "a write that goes through the wait passes, and so does listed work, its comment and its string unread" "$ST" "0" \
    "$OUT"
check "and it says how many of each it read" \
    "$(grep -c '^OK: 1 write(s) go through the wait Review keeps, and 1 listed kind(s)' <<< "$OUT")" "1"
[ "$ST" -eq 0 ] || sed 's/^/      /' <<< "$OUT"

planted() {
    local tree said status
    tree="$(stage planted)"
    printf '%b' "$3" > "$tree/$2"
    said="$(scan "$tree")"; status=$?
    check "$1 is refused, naming the file, its line and what it starts" \
        "$status $(grep '^        ' <<< "$said" | sed 's/^ *//; s/, which.*//')" "1 $2:$4" "$said"
}
planted "a bare write in the shell's other file" Ovation/Roster/ShellView+Planted.swift \
    'extension ShellView {\n    func pay() { Task { await writePayment?(invoice, entry) } }\n}\n' \
    "2 starts writePayment"
planted "one on the invoice screen" Ovation/Invoices/Planted.swift \
    'struct Planted {\n    func pay() {\n        Task {\n            await pay(invoice)\n        }\n    }\n}\n' "3 starts pay"
planted "one that names its actor" Ovation/Invoices/Planted.swift \
    'let made = Task { @MainActor in await pay(invoice) }\n' "1 starts pay"
planted "one that is detached" Ovation/Invoices/Planted.swift \
    'let made = Task.detached { await writer.pay(invoice) }\n' "1 starts writer.pay"
planted "one that names its priority" Ovation/Invoices/Planted.swift \
    'let made = Task(priority: .high) { await pay(invoice) }\n' "1 starts pay"
planted "one a view starts for itself" Ovation/Invoices/Planted.swift \
    'let made = view.task { await pay(invoice) }\n' "1 starts pay"
planted "one that awaits through a function handed over" Ovation/Invoices/Planted.swift \
    'let made = Task { return try await self.pay?(invoice) }\n' "1 starts self.pay"
planted "one whose write follows the wait it asked for" Ovation/Invoices/Planted.swift \
    'let made = Task { _ = held; await pay(invoice) }\n' "1 starts pay"

SILENT="$(stage silent)"
printf 'let made = Task { finish(invoice) }\n' > "$SILENT/Ovation/Invoices/Planted.swift"
OUT="$(scan "$SILENT")"; ST=$?
check "work that awaits nothing the check can name is refused rather than passed" \
    "$ST $(grep -c '^        Ovation/Invoices/Planted.swift:1 starts work that awaits nothing' <<< "$OUT")" "1 1" \
    "$OUT"

ELSEWHERE="$(stage elsewhere)"
printf 'struct Backups { func run() { Task { await store(copy) } } }\n' > "$ELSEWHERE/Ovation/Roster/Backups.swift"
OUT="$(scan "$ELSEWHERE")"; ST=$?
check "work that is not the invoice screen's is not asked about" "$ST" "0" "$OUT"

STALE="$(stage stale)"
printf 'Ovation/Roster/ShellView.swift\tdeleted\tIs gone.\n' >> "$STALE/$LISTING"
OUT="$(scan "$STALE")"; ST=$?
check "a row naming work nothing starts any more is refused" \
    "$ST $(grep -c "^        $LISTING:2 names deleted in Ovation/Roster/ShellView.swift" <<< "$OUT")" "1 1" "$OUT"

faulted() {
    OUT="$(scan "$2")"; ST=$?
    check "$1 is a fault, never a pass" "$ST $(grep -c '^CHECK FAULT: ' <<< "$OUT")" "4 1" "$OUT"
}
UNREASONED="$(stage unreasoned)"
printf 'Ovation/Roster/ShellView.swift\tcleared\n' > "$UNREASONED/$LISTING"
faulted "a row with no reason" "$UNREASONED"
UNLISTED="$(stage unlisted)"
rm "$UNLISTED/$LISTING"
faulted "a tree with no list" "$UNLISTED"
RENAMED="$(stage renamed)"
sed 's/changesBeingSaved/timesBeingSaved/' "$RENAMED/Ovation/Roster/ShellView.swift" > "$WORK/renamed.swift"
cp "$WORK/renamed.swift" "$RENAMED/Ovation/Roster/ShellView.swift"
faulted "a wait nothing goes through under the name the check knows" "$RENAMED"
SHELLLESS="$(stage shellless)"
rm "$SHELLLESS/Ovation/Roster/ShellView.swift"
faulted "a tree with no shell in it" "$SHELLLESS"
APPLESS="$(stage appless)"
rm -r "$APPLESS/Ovation"
OUT="$(scan "$APPLESS")"; ST=$?
check "a tree with no app in it is a fault that says so, never a pass" \
    "$ST $(grep -c '^CHECK FAULT: there is no folder Ovation to read' <<< "$OUT")" "4 1" "$OUT"

BARE="$(stage bare)"
sed 's/changesBeingSaved.save(on: invoice) {/Task {/' "$BARE/Ovation/Roster/ShellView.swift" > "$WORK/bare.swift"
printf 'extension ShellView { func other() { changesBeingSaved.save(on: invoice) { nil } } }\n' >> "$WORK/bare.swift"
cp "$WORK/bare.swift" "$BARE/Ovation/Roster/ShellView.swift"
OUT="$(scan "$BARE")"; ST=$?
check "the discount's own write taken back out of the wait is refused" \
    "$ST $(grep -c '^        Ovation/Roster/ShellView.swift:5 starts writeDiscount,' <<< "$OUT")" "1 1" "$OUT"

OUT="$("./$TARGET" 2>&1)"; ST=$?
check "this tree passes" "$ST" "0" "$OUT"
[ "$ST" -eq 0 ] || sed 's/^/      /' <<< "$OUT"
check "and every row of its list is one of this tree's" \
    "$(grep -c "and $(grep -cv '^#' "$LISTING") listed kind(s) of work go around it" <<< "$OUT")" "1"


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
