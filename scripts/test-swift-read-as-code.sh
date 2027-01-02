#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "Swift read as code tests" 30

TARGET="scripts/check-swift-read-as-code.sh"
require_target "$TARGET"
harness_temp_dir WORK

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/scripts/lib" "$root/scripts/git-hooks"
    printf '#!/bin/bash\ncode="$(python3 scripts/lib/swift_code.py --code-only Ovation/App/OvationApp.swift)"\n' \
        > "$root/scripts/check-through.sh"
    printf '#!/bin/bash\n# a note about Ovation/App/OvationApp.swift\necho "no Swift is read here"\n' \
        > "$root/scripts/check-quiet.sh"
    printf '"""Read Swift as code."""\n' > "$root/scripts/lib/swift_code.py"
    : > "$root/scripts/raw-swift-readers.tsv"
    printf '%s' "$root"
}
run_check() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }
says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }
raw() { printf '#!/bin/bash\ngrep -rn "Date()" --include="*.swift" Ovation\n' > "$1"; }

ROOT="$(stage clean)"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a tree whose one script naming Swift reads it through the reader passes" "$STATUS" "0" "$OUT"
check "and it says how many scripts name Swift files, so a scan of nothing is visible" \
    "$(says "$OUT" "OK: 1 script(s) name Swift files. 1 read them through scripts/lib/swift_code.py, and 0 are listed")" "yes"

ROOT="$(stage raw)"
raw "$ROOT/scripts/check-raw.sh"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a script that reads Swift files with grep is refused" "$STATUS" "1" "$OUT"
check "naming the script and the line that names the Swift" \
    "$(says "$OUT" "scripts/check-raw.sh:2 names a Swift file and does not read it through scripts/lib/swift_code.py.")" "yes"
check "and saying how to read one, and where a script that reads none is listed" \
    "$(says "$OUT" "--mirror FROM TO") $(says "$OUT" "scripts/raw-swift-readers.tsv with its reason")" "yes yes"

ROOT="$(stage raw-python)"
printf 'import re\nSOURCE = "Ovation/App/OvationApp.swift"\n' > "$ROOT/scripts/lib/reads.py"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "so is a Python library under scripts/lib" "$STATUS $(says "$OUT" "scripts/lib/reads.py:2 names")" "1 yes" "$OUT"

ROOT="$(stage raw-hook)"
raw "$ROOT/scripts/git-hooks/pre-push"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "and a git hook, which has no ending to tell it by" "$STATUS $(says "$OUT" "scripts/git-hooks/pre-push:2 names")" "1 yes" "$OUT"

ROOT="$(stage spoken-of)"
printf '#!/bin/bash\n# swift_code.py would read Ovation/App/OvationApp.swift\ngrep -c "@main" Ovation/App/OvationApp.swift\n' \
    > "$ROOT/scripts/check-says-so.sh"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a script that names the reader only in a comment does not read through it" \
    "$STATUS $(says "$OUT" "scripts/check-says-so.sh:3 names")" "1 yes" "$OUT"

ROOT="$(stage spoken-of-in-words)"
printf '"""Read through scripts/lib/swift_code.py, it says."""\nSOURCE = "Ovation/App/OvationApp.swift"\n' > "$ROOT/scripts/lib/says.py"
printf '#!/bin/bash\ngrep -c "@main" Ovation/App/OvationApp.swift || echo "scripts/lib/swift_code.py said no"\n' > "$ROOT/scripts/check-prints-it.sh"
printf '#!/bin/bash\ngrep -c "@main" Ovation/App/OvationApp.swift || echo "run python3 scripts/lib/swift_code.py FILE"\n' > "$ROOT/scripts/check-prints-how.sh"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "nor does one that names it in its help or in what it prints, the command to run it included" \
    "$STATUS $(says "$OUT" "scripts/lib/says.py:2 names") $(says "$OUT" "scripts/check-prints-it.sh:2 names") $(says "$OUT" "scripts/check-prints-how.sh:2 names")" \
    "1 yes yes yes" "$OUT"

ROOT="$(stage by-name)"
printf '#!/bin/bash\nREADER="$(pwd)/lib/swift_code.py"\npython3 "$READER" Ovation/App/OvationApp.swift\n' > "$ROOT/scripts/check-by-name.sh"
printf 'import swift_code\nprint(swift_code.read("Ovation/App/OvationApp.swift"))\n' > "$ROOT/scripts/lib/loads.py"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "STILL POSSIBLE: one that runs it by a name it was given, or imports it, reads through it" \
    "$STATUS $(says "$OUT" "3 read them through")" "0 yes" "$OUT"
printf '#!/bin/bash\nREADER="$(pwd)/lib/swift_code.py"\ngrep -c "@main" Ovation/App/OvationApp.swift\n' > "$ROOT/scripts/check-by-name.sh"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "and one that gives it a name and never runs it does not" \
    "$STATUS $(says "$OUT" "scripts/check-by-name.sh:3 names")" "1 yes" "$OUT"

ROOT="$(stage suite)"
raw "$ROOT/scripts/test-raw.sh"
printf 'Ovation/App/OvationApp.swift\tthe app root\n' > "$ROOT/scripts/owners.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a suite, which writes Swift to test a check, and a list that is no script are not judged" "$STATUS" "0" "$OUT"

ROOT="$(stage listed)"
raw "$ROOT/scripts/check-raw.sh"
printf '# why each reads none of it for code\n\ncheck-raw.sh\tcounts files by name and opens none\n' > "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a script listed with its reason passes" "$STATUS" "0" "$OUT"
check "and the list is printed on every run, each script with its reason" \
    "$(says "$OUT" "1 are listed") $(says "$OUT" "scripts/check-raw.sh  counts files by name and opens none")" "yes yes"

printf 'check-raw.sh\t\n' > "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a listed script with no reason is refused, and the script with it" \
    "$STATUS $(says "$OUT" "scripts/raw-swift-readers.tsv line 1 is not a script, a tab and its reason.") $(says "$OUT" "scripts/check-raw.sh:2 names")" "1 yes yes" "$OUT"
printf 'check-raw.sh\tone reason\ncheck-raw.sh\tanother\n' > "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a script listed twice is refused" "$STATUS $(says "$OUT" "lists check-raw.sh twice (line 2)")" "1 yes" "$OUT"

ROOT="$(stage stale-gone)"
printf 'check-gone.sh\tcounts files by name\n' > "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a listed script that is not there is refused, saying to take its line out" \
    "$STATUS $(says "$OUT" "scripts/check-gone.sh is listed in scripts/raw-swift-readers.tsv and is not a script here, so take its line out.")" "1 yes" "$OUT"

ROOT="$(stage stale-quiet)"
printf 'check-quiet.sh\tcounts files by name\n' > "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a listed script that names no Swift file now is refused" \
    "$STATUS $(says "$OUT" "scripts/check-quiet.sh names no Swift file now, so take its line out of scripts/raw-swift-readers.tsv.")" "1 yes" "$OUT"

ROOT="$(stage stale-converted)"
printf 'check-through.sh\tcounts files by name\n' > "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a listed script that reads through the reader now is refused" \
    "$STATUS $(says "$OUT" "scripts/check-through.sh reads Swift through scripts/lib/swift_code.py now, so take its line out")" "1 yes" "$OUT"

ROOT="$(stage no-list)"
rm "$ROOT/scripts/raw-swift-readers.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "with no list at all, a clean tree still passes" "$STATUS" "0" "$OUT"
raw "$ROOT/scripts/check-raw.sh"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "and a raw reader is still refused" "$STATUS" "1" "$OUT"

ROOT="$(stage empty)"
rm -rf "$ROOT/scripts"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "a tree with no scripts folder cannot be measured, which is not a pass" \
    "$STATUS $(says "$OUT" "CANNOT MEASURE")" "2 yes" "$OUT"
mkdir -p "$ROOT/scripts"
printf 'a list\n' > "$ROOT/scripts/owners.tsv"
OUT="$(run_check "$ROOT")"; STATUS=$?
check "nor can one whose scripts folder holds no script" "$STATUS $(says "$OUT" "no script was found")" "2 yes" "$OUT"

OUT="$("./$TARGET" 2>&1)"; STATUS=$?
check "this repository's scripts pass" "$STATUS" "0" "$OUT"
[ "$STATUS" -eq 0 ] || printf '%s\n' "$OUT" | cut -c1-200 | sed 's/^/      /'
LISTED="$(grep -c -v -E '^(#|$)' scripts/raw-swift-readers.tsv)"
check "and every listed script is printed with its reason" \
    "$(grep -c -E '^        scripts/' <<< "$OUT")" "$LISTED"
CONVERTED="$(sed -n 's/.* \([0-9][0-9]*\) read them through .*/\1/p' <<< "$OUT")"
check "and more than fifteen of them read Swift through the reader, so the count is not of nothing" \
    "$([ "${CONVERTED:-0}" -gt 15 ] && echo yes || echo "$CONVERTED")" "yes"
gate_lines() { grep -cE '^gate_check check-swift-read-as-code\.sh "' "$1"; }
check "the push gate runs the check, once" "$(gate_lines scripts/git-hooks/pre-push)" "1"
sed 's/^gate_check check-swift-read-as-code/# &/' scripts/git-hooks/pre-push > "$WORK/gate-with-it-commented-out"
check "and a gate with that line commented out is seen not to run it" \
    "$(gate_lines "$WORK/gate-with-it-commented-out")" "0"


check_unexpected_error main "./$TARGET"

harness_end
