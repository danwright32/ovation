#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "script test words tests" 128

TARGET="scripts/check-script-test-words.sh"
require_target "$TARGET"
harness_temp_dir WORK
TREE="$WORK/tree"

stage() {
    rm -rf "$TREE"; mkdir -p "$TREE/scripts"
    printf 'check "one" "$(says "$OUT" "it")" "yes"\n' > "$TREE/scripts/test-clean.sh"
    cat > "$TREE/scripts/$1"
}
run_check() { OVATION_REPO_ROOT="$TREE" "./$TARGET" 2>&1; }
judged() {
    local out status found
    stage test-staged.sh
    out="$(run_check)"; status=$?
    found="$(grep -c "^    scripts/test-staged.sh:${3:-[0-9]*: }" <<< "$out")"
    check "$1" "$status:$found" "$([ "$2" = refused ] && echo 1:1 || echo 0:0)" "$out"
}

judged "a saved exit code compared on its own is refused" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool passes" "$STATUS" "0"
SUITE
judged "and one saved on the next line" refused <<'SUITE'
OUT="$(./tool 2>&1)"
STATUS=$?
check "the tool passes" "$STATUS" "0"
SUITE
judged "and one saved in quotes" refused <<'SUITE'
OUT="$(./tool 2>&1)"
STATUS="$?"
check "the tool passes" "$STATUS" "0"
SUITE
judged "and one written with braces" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool passes" "${STATUS}" "0"
SUITE
judged "and one beside another answer" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool refuses, naming the file" \
    "$STATUS:$(grep -c 'a.txt' <<< "$OUT")" "1:1"
SUITE
judged "and one turned into a word" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool refuses" "$([ "$STATUS" -ne 0 ] && echo nonzero || echo zero)" "nonzero"
SUITE
judged "and one turned into a word on a line before" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
WORD="$([ "$STATUS" -ne 0 ] && echo nonzero || echo zero)"
check "the tool refuses" "$WORD" "nonzero"
SUITE
judged "and one saved after an or" refused <<'SUITE'
STATUS=0
OUT="$(./tool 2>&1)" || STATUS=$?
check "the tool refuses" "$STATUS" "1"
SUITE
judged "and the code read straight into the check" refused <<'SUITE'
OUT="$(./tool 2>&1)"
check "the tool passes" "$?" "0"
SUITE
judged "and the code of a command that kept nothing" refused <<'SUITE'
./tool > "$WORK/said"
STATUS=$?
check "the tool passes" "$STATUS" "0"
SUITE
judged "and one inside a loop on one line" refused <<'SUITE'
for f in a b; do OUT="$(./tool "$f")"; ST=$?; check "$f passes" "$ST" "0"; done
SUITE
judged "and one in a helper" refused <<'SUITE'
passes() {
    local out status
    out="$(./tool "$1")"; status=$?
    check "$1 passes" "$status" "0"
}
SUITE

judged "a saved exit code beside what the script said passes" passed <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool passes" "$STATUS" "0" "$OUT"
SUITE
judged "and one saved in quotes beside them" passed <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS="$?"
check "the tool passes" "$STATUS" "0" "$OUT"
SUITE
judged "over two lines too" passed <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool refuses, naming the file" \
    "$STATUS:$(grep -c 'a.txt' <<< "$OUT")" "1:1" \
    "$OUT"
SUITE
judged "and the code read straight into the check, beside its words" passed <<'SUITE'
OUT="$(./tool 2>&1)"
check "the tool passes" "$?" "0" "$OUT"
SUITE
judged "and two codes beside both answers" passed <<'SUITE'
OUT1="$(./tool a)"; ST1=$?
OUT2="$(./tool b)"; ST2=$?
check "they differ" "$([ "$ST1" != "$ST2" ] && echo distinct || echo same)" "distinct" "$OUT1 $OUT2"
SUITE
judged "and the words kept in a file" passed <<'SUITE'
./tool > "$WORK/said" 2>&1
STATUS=$?
check "the tool passes" "$STATUS" "0" "$(cat "$WORK/said")"
SUITE
judged "a check handed the words of another run is refused" refused <<'SUITE'
OUT1="$(./tool a)"; ST1=$?
OUT2="$(./tool b)"; ST2=$?
check "b passes" "$ST2" "0" "$OUT1"
SUITE
judged "and one under a name the earlier run's code had too" refused <<'SUITE'
OUT="$(./tool a)"; ST=$?
check "a passes" "$ST" "0" "$OUT"
REAL="$(./tool b)"; ST=$?
check "b passes" "$ST" "0" "$OUT"
SUITE
judged "each run beside its own words passes under one name" passed <<'SUITE'
OUT="$(./tool a)"; ST=$?
check "a passes" "$ST" "0" "$OUT"
REAL="$(./tool b)"; ST=$?
check "b passes" "$ST" "0" "$REAL"
SUITE
judged "and so does one whose helper, written lower down, keeps both" passed <<'SUITE'
check_it() { run_it "$1"; check "$1 passes" "$ST" "0" "$OUT"; }
run_it() { OUT="$(./tool "$1")"; ST=$?; }
check_it a
SUITE
judged "a word made from an earlier code keeps that run's words" refused <<'SUITE'
OUT="$(./tool a)"; ST=$?
WORD="$([ "$ST" -ne 0 ] && echo nonzero || echo zero)"
REAL="$(./tool b)"; ST=$?
check "b passes" "$ST" "0" "$REAL"
check "a is refused" "$WORD" "nonzero" "$REAL"
SUITE
judged "and one handed only the second of two" refused <<'SUITE'
OUT1="$(./tool a)"; ST1=$?
OUT2="$(./tool b)"; ST2=$?
check "they differ" "$([ "$ST1" != "$ST2" ] && echo distinct || echo same)" "distinct" "$OUT2"
SUITE
judged "and one handed words that say nothing" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool passes" "$STATUS" "0" "it failed"
SUITE
judged "a count of what the script said is not what it said" refused <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool passes" "$STATUS" "0" "$(grep -c x <<< "$OUT")"
SUITE

judged "check_exit and status_or_words pass" passed <<'SUITE'
check_exit "the tool passes" 0 ./tool
check "and names the file" "$(says "$OUT" a.txt):$(status_or_words 0 ./tool)" "yes:0"
SUITE
judged "a check of what a script printed passes" passed <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "it names the file" "$(says "$OUT" a.txt)" "yes"
SUITE
judged "a code named only in the description passes" passed <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "with exit $STATUS it names the file" "$(says "$OUT" a.txt)" "yes"
SUITE
judged "a code printed after the command's own words passes" passed <<'SUITE'
check "it says so and refuses" "$(./tool; echo "status $?")" "no such file
status 1"
SUITE
judged "a comment passes" passed <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
# check "the tool passes" "$STATUS" "0"
SUITE
judged "and so does a suite written into another suite" passed <<'SUITE'
cat > "$WORK/inner.sh" <<'INNER'
OUT="$(./tool)"; ST=$?
check "it passes" "$ST" "0"
INNER
SUITE

judged "a helper that answers in a word of its own and keeps the script's is refused" refused <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ] && grep -q "$2" <<< "$out"; then echo refused; else echo "passed ($status)"; fi
}
SUITE
judged "and one that prints only the code" refused <<'SUITE'
code_of() {
    local out
    out="$(./tool "$1")"
    printf '%s' "$?"
}
SUITE
judged "and passes once it hands them on" passed <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ] && grep -q "$2" <<< "$out"; then echo refused; else echo "exit $status: $out"; fi
}
SUITE
judged "and passes once it says them on the error stream" passed <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ]; then echo refused; else printf '%s\n' "$out" >&2; echo "passed ($status)"; fi
}
SUITE
judged "and once it pipes them there" passed <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ]; then echo refused; else printf '%s\n' "$out" | sed 's/^/  /' >&2; echo "passed ($status)"; fi
}
SUITE
judged "but not once it pipes them into a count" refused <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    printf '%s\n' "$out" | grep -c a.txt
    if [ "$status" -eq 1 ]; then echo refused; else echo "passed ($status)"; fi
}
SUITE
judged "but not once it writes them to a file" refused <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    printf '%s\n' "$out" > "$WORK/said"
    if [ "$status" -eq 1 ]; then echo refused; else echo "passed ($status)"; fi
}
SUITE
judged "a group earlier in the helper does not end it" refused <<'SUITE'
refused_for() {
    local out status
    [ -n "$1" ] || { echo "no name"; return; }
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ]; then echo refused; else echo "passed ($status)"; fi
}
SUITE
judged "nor do the braces find is given" refused <<'SUITE'
refused_for() {
    local out status
    find "$1" -name x -exec rm {} +
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ]; then echo refused; else echo "passed ($status)"; fi
}
SUITE
judged "and words handed on after a group are seen" passed <<'SUITE'
refused_for() {
    local out status
    out="$(./tool "$1")"; status=$?
    [ "$status" -ne 1 ] || { echo refused; return; }
    echo "exit $status: $out"
}
SUITE
judged "a brace alone in what a variable falls back to opens nothing" refused <<'SUITE'
refused_for() {
    local out status
    printf '%s' "${1:-{}" > "$WORK/a"
    out="$(./tool "$1")"; status=$?
    if [ "$status" -eq 1 ]; then echo refused; else echo "passed ($status)"; fi
}
SUITE
judged "a helper that writes a file for the script to read passes" passed <<'SUITE'
refuses() {
    local out status
    printf '%s\n' "$2" > "$WORK/a.txt"
    out="$(./tool "$1")"; status=$?
    check "$1 is refused" "$status" "1" "$out"
    check "$1 is named" "$(printf '%s' "$out" | grep -c a.txt)" "1"
}
SUITE
judged "a helper that only keeps both for its caller passes" passed <<'SUITE'
run_it() { OUT="$(./tool "$1")"; ST=$?; }
run_it a
check "a passes" "$ST" "0" "$OUT"
SUITE

while IFS= read -r before; do
    judged "a check is found after: $before" refused <<< "OUT=\"\$(./tool)\"; ST=\$?
$before check \"passes\" \"\$ST\" \"0\""
done <<'STARTS'
if
if !
elif
while
until
then
else
do
!
time
command
{
(
*)
true &&
true ||
true &
true;
STARTS

while IFS= read -r saving; do
    judged "a code is read when saved as: $saving" refused <<< "OUT=\"\$(./tool)\"$saving
check \"passes\" \"\$ST\" \"0\" \"another thing, \$WORK\""
done <<'SAVINGS'
; ST=$?
; ST="$?"
; ST=${?}
; local ST=$?
; local -i ST=$?
; declare ST=$?
; readonly ST=$?
 || ST=$?
 && ST=0 || ST=$?
SAVINGS

while IFS='|' read -r opens closes; do
    judged "a helper is found when written: $opens" refused <<< "$(printf '%b' "$opens")
    local out status
    out=\"\$(./tool)\"; status=\$?
    case \"\$status\" in 1) echo refused ;; *) echo \"passed (\$status)\" ;; esac
$closes"
done <<'FORMS'
answer() {|}
answer () {|}
answer-for() {|}
answer()\n{|}
function answer {|}
function answer() {|}
other() { true; }; answer() {|}
FORMS

while IFS='|' read -r verdict says; do
    judged "what a helper does with the words decides it: $says" "$verdict" <<< "answer() {
    local out status
    out=\"\$(./tool)\"; status=\$?
    $says
    echo \"passed (\$status)\"
}"
done <<'SAYING'
passed|printf '%s\n' "$out"
passed|printf '%s\n' "$out" >&2
passed|echo >&2 "$out"
passed|echo "$out" 1>&2
passed|{ echo no; echo "$out"; } >&2
passed|printf '%s\n' "$out" 2>/dev/null
refused|echo "$out" > "$WORK/said"
refused|echo "$out" >> "$WORK/said"
refused|echo "$out" 1> "$WORK/said"
refused|echo "$out" &> "$WORK/said"
refused|> "$WORK/said" echo "$out"
SAYING

while IFS= read -r thrown; do
    judged "a code read after its words are thrown away is refused: $thrown" refused <<< "$thrown"
done <<'THROWN'
./tool > /dev/null 2>&1; echo "exit $?"
./tool &> /dev/null; printf 'exit %s' "${?}"
./tool >/dev/null 2>&1; declare ST="$?"
THROWN

judged "a code printed with the script's words thrown away is refused" refused <<'SUITE'
status_of() { run_check "$1" >/dev/null 2>&1; printf '%s' "$?"; }
SUITE
judged "on the next line too" refused <<'SUITE'
status_on() {
    run_on "$1" >/dev/null 2>&1
    echo $?
}
SUITE
judged "and one saved" refused <<'SUITE'
bash "$RULE" maybe X "" >/dev/null 2>&1; ST=$?
SUITE
judged "and one saved on the next line" refused <<'SUITE'
python3 "$TARGET" >/dev/null 2>&1
REAL=$?
SUITE
judged "and one saved after an or, its words thrown away" refused <<'SUITE'
./tool >/dev/null 2>&1 || ST=$?
SUITE
judged "and one saved in a helper's own name" refused <<'SUITE'
status_of() { run "$1" >/dev/null 2>&1; local rc=$?; echo "$rc"; }
SUITE
judged "and a subshell's" refused <<'SUITE'
( cd "$COPY" && bash scripts/check.sh ) >/dev/null 2>&1; ST=$?
SUITE
judged "and one printed in a check with only its output thrown away" refused <<'SUITE'
check "passes" "$(run_check >/dev/null; echo $?)" "0"
SUITE
judged "and one read into a check" refused <<'SUITE'
run_on "$D" >/dev/null; check "resolves" "$?" "0" "$D"
SUITE
judged "and one read into a check on the next line" refused <<'SUITE'
run_check "$ONE" >/dev/null
check "may read it" "$?" "0" "$ONE"
SUITE
judged "and one whose two streams are thrown away at once" refused <<'SUITE'
./tool &>/dev/null; ST=$?
SUITE
judged "and one whose output is named by its number" refused <<'SUITE'
./tool 1>/dev/null; echo $?
SUITE
judged "and one that throws each stream away by itself" refused <<'SUITE'
./tool >/dev/null 2>/dev/null; echo $?
SUITE
judged "a yes or no made from a script whose words are thrown away is refused" refused <<'SUITE'
check "they agree" "$(diff a b >/dev/null 2>&1 && echo agree || echo differ)" "agree"
SUITE
judged "and one made with an if" refused <<'SUITE'
if ./tool >/dev/null 2>&1; then echo yes; else echo no; fi
SUITE
judged "asking whether a command exists passes" passed <<'SUITE'
check "node is here" "$(command -v node >/dev/null 2>&1 && echo yes || echo no)" "yes"
SUITE
judged "a comment, an error stream alone and a kept answer after a thrown one pass" passed <<'SUITE'
# a helper once did >/dev/null 2>&1; echo $?
wait "$pid" 2>/dev/null
STOPPED=$?
git commit -qm x >/dev/null 2>&1
OUT="$(run_check)"; ST=$?
SUITE

judged "a line of a quoted text that starts with a hash is still text" refused "4: judges an exit code" <<'SUITE'
printf '#!/bin/bash
# one thing' > "$WORK/tool"
OUT="$("$WORK/tool")"; ST=$?
check "the tool passes" "$ST" "0"
SUITE
judged "and the words that open a heredoc, in quotes, open none" refused "3: judges an exit code" <<'SUITE'
printf 'cat <<INNER' > "$WORK/tool"
OUT="$("$WORK/tool")"; ST=$?
check "the tool passes" "$ST" "0"
SUITE
judged "a quote escaped inside a quoted word does not end it" refused "3: judges an exit code" <<'SUITE'
WORD=$'it\'s'
OUT="$(./tool)"; ST=$?
check "the tool passes" "$ST" "0"
SUITE
judged "a backslash alone in a quoted word ends with it" refused "3: judges an exit code" <<'SUITE'
SLASH=$'\\'
OUT="$(./tool)"; ST=$?
check "the tool passes" "$ST" "0"
WORD='x'
SUITE
judged "an apostrophe after an escaped quote opens nothing" passed <<'SUITE'
OUT="$(./tool)"; ST=$?
check "the tool passes" "$ST" "0" "said \"don't: $OUT"
SUITE
judged "nor does one after two" passed <<'SUITE'
OUT="$(./tool)"; ST=$?
check "the tool passes" "$ST" "0" "\"said\" don't: $OUT"
SUITE
judged "a helper whose body is in round brackets is refused, with what to write" \
    refused "1: could not be read.*line 2 opens a helper with a round bracket; write its body in braces" <<'SUITE'
set -u
answer() ( echo yes )
SUITE
judged "the output of a command read as a file is no redirect of the words" passed <<'SUITE'
answer() {
    local out status
    out="$(./tool)"; status=$?
    diff <(echo a) <(echo b)
    echo "passed ($status): $out"
}
SUITE
judged "a suite that cannot be read is refused, never passed for having nothing in it" refused <<'SUITE'
echo "one
SUITE

stage test-staged.sh <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?

check "the tool passes" "$STATUS" "0"
SUITE
OUT="$(run_check)"
check "it names the file and the line" "$(grep -c '^    scripts/test-staged.sh:3: ' <<< "$OUT")" "1" "$OUT"
check "and what to write instead" "$(grep -c 'check_exit' <<< "$OUT")" "1" "$OUT"

stage test-git-hooks.sh <<'SUITE'
OUT="$(./tool 2>&1)"; STATUS=$?
check "the tool passes" "$STATUS" "0"
SUITE
OUT="$(run_check)"; ST=$?
check "the push hook's own suite, which used to be left out, is held to it too" \
    "$ST:$(grep -c '^    scripts/test-git-hooks.sh:2: ' <<< "$OUT")" "1:1" "$OUT"

rm -rf "$TREE"; mkdir -p "$TREE/scripts"
OUT="$(run_check)"; ST=$?
check "a tree with no suites is refused" "$ST:$(grep -c 'checking nothing' <<< "$OUT")" "1:1" "$OUT"
check_exit "no shell suite in this repository hides what a script said" 0 "./$TARGET"

gate_lines() { grep -cE '^gate_check check-script-test-words\.sh "' "$1"; }
check "the push gate runs the check, once" "$(gate_lines scripts/git-hooks/pre-push)" "1"
grep -v '^gate_check check-script-test-words' scripts/git-hooks/pre-push > "$WORK/gate-without-it"
check "and a gate without it is seen to be without it" "$(gate_lines "$WORK/gate-without-it")" "0"


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error judge "./$TARGET"

harness_end
