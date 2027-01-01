#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "script test timing tests" 54

TARGET="scripts/check-script-test-timing.sh"
require_target "$TARGET"
harness_temp_dir WORK

NAP=sleep
LIMIT=timeout
STAMP='%s'
DEADLINE=OVATION_LOCK_TIMEOUT
RENDER_WAIT=OVATION_RENDER_WAIT
WAITING=--wait
SPENT=SECONDS
LOOKS=_HARNESS_WAIT
READ=read

TREE="$WORK/tree"
stage() {
    rm -rf "$TREE"; mkdir -p "$TREE/scripts"
    printf 'harness_wait_for "it" test -e "$X"\n' > "$TREE/scripts/test-clean.sh"
    printf '%s\n' "$2" > "$TREE/scripts/$1"
}
run_check() { OVATION_REPO_ROOT="$TREE" "./$TARGET" 2>&1; }
verdict_on() {
    local out status
    stage test-staged.sh "$1"
    out="$(run_check)"; status=$?
    case "$status:$(grep -c '^    scripts/test-staged.sh:[0-9]*: ' <<< "$out")" in
        1:1) echo refused ;;
        0:0) echo passed ;;
        *) echo "exit $status: $out" ;;
    esac
}

check "a sleep for a number of seconds is refused" "$(verdict_on "$NAP 0.5")" "refused"
check "and one inside a stand-in's own text" \
    "$(verdict_on "bash -c 'while [ -e \"\$1\" ]; do $NAP 0.02; done' _ x")" "refused"
check "and one that starts a line of a stand-in written with printf" \
    "$(verdict_on "printf '#!/bin/bash\\n$NAP 30\\n' > \"\$BIN\"")" "refused"
check "and one indented in it" "$(verdict_on "printf 'while :; do\\n\\t$NAP 1\\ndone\\n' > \"\$BIN\"")" "refused"
check "and a Python one's" "$(verdict_on "printf 'import time\\ntime.$NAP(5)\\n' > \"\$BIN\"")" "refused"
check "and a time limit's" "$(verdict_on "printf '#!/bin/bash\\n$LIMIT 30 ./tool\\n' > \"\$BIN\"")" "refused"
check "and one for a variable's worth" "$(verdict_on "    $NAP \"\$PAUSE\"")" "refused"
check "and one left running in the background" "$(verdict_on "$NAP 60 & PID=\$!")" "refused"
check "and one by its full path" "$(verdict_on "/bin/$NAP 5")" "refused"
check "and by the other one, quoted" "$(verdict_on "\"/usr/bin/$NAP\" 5")" "refused"
check "a Python stand-in's sleep is refused" "$(verdict_on "    time.$NAP(3600)")" "refused"
check "a perl one's too" "$(verdict_on "perl -e 'sel""ect(undef, undef, undef, 0.2)'")" "refused"
check "a read that gives up is refused" "$(verdict_on "$READ -r -t 2 LINE")" "refused"
check "a command run under a time limit is refused" "$(verdict_on "$LIMIT 30 ./tool")" "refused"
check "and one under a time limit by its full path" \
    "$(verdict_on "/opt/homebrew/bin/g$LIMIT 30 ./tool")" "refused"
check "a case that measures how long it took is refused" "$(verdict_on "START=\$$SPENT")" "refused"
check "in either spelling" "$(verdict_on "START=\${$SPENT}")" "refused"
check "a time read in seconds is refused" "$(verdict_on "NOW=\$(date +$STAMP)")" "refused"
check "a changed number of looks is refused" "$(verdict_on "${LOOKS}_LOOKS=20")" "refused"
check "a deadline with no clock beside it is refused" "$(verdict_on "$DEADLINE=2 ./tool")" "refused"
check "and one whose value is a variable" "$(verdict_on "$DEADLINE=\"\${T:-2}\" ./tool")" "refused"
check "and a fraction of a second" "$(verdict_on "$DEADLINE=0.5 ./tool")" "refused"
check "and one that names its unit" "$(verdict_on "${RENDER_WAIT}_MS=200 ./tool")" "refused"
check "in seconds too" "$(verdict_on "${DEADLINE}_SECONDS=2 ./tool")" "refused"
check "a wait asked for on the command line with no clock is refused" \
    "$(verdict_on "run_it $WAITING 5")" "refused"

check "a deadline with a clock beside it passes" \
    "$(verdict_on "OVATION_CLOCK=\"\$C\" $DEADLINE=2 ./tool")" "passed"
check "and one whose clock is on the line before, in the same command" \
    "$(verdict_on "OVATION_CLOCK=\"\$C\" \\
    $DEADLINE=2 \\
    ./tool")" "passed"
check "but a clock in the command before is no clock for this one" \
    "$(verdict_on "OVATION_CLOCK=\"\$C\" ./tool
$DEADLINE=2 ./tool")" "refused"
check "and a clock handed to a helper counts" \
    "$(verdict_on "CLOCK_OVERRIDE=\"\$C\" run_it $WAITING 60")" "passed"
check "a deadline of nothing passes" "$(verdict_on "$DEADLINE=0 ./tool")" "passed"
check "and a wait of nothing" "$(verdict_on "run_it $WAITING 0")" "passed"
check "a deadline that is not a number passes, since that is the case" \
    "$(verdict_on "$DEADLINE=soon ./tool")" "passed"
check "a setting whose name only holds the word passes" \
    "$(verdict_on "OVATION_LOCK_WAIT_LOG=\"\$F\" ./tool")" "passed"
check "words looked for in what a script printed pass" \
    "$(verdict_on "grep -c 'tool.sh $WAITING 3600' out")" "passed"
check "a time counted in whole days passes" \
    "$(verdict_on "THEN=\$(( \$(date +$STAMP) - 8 * 86400 ))")" "passed"
check "a stand-in named for the command it replaces passes" \
    "$(verdict_on "printf 'x' > \"\$WORK/$NAP\"")" "passed"
check "and running it by its own path passes" "$(verdict_on "\"\$WORK/bin/$NAP\" 5")" "passed"
check "whichever way that path is quoted" "$(verdict_on "\"\$WORK\"/bin/$NAP 5; \"\${WORK}\"/bin/$NAP 5")" "passed"
check "or built" "$(verdict_on "\${WORK}/bin/$NAP 5; \$(pwd)/bin/$NAP 5")" "passed"
check "and so does a stand-in for the time limit" "$(verdict_on "\"\$WORK/bin/$LIMIT\" 30 x")" "passed"
check "a deadline that names its unit passes with a clock beside it" \
    "$(verdict_on "OVATION_CLOCK=\"\$C\" ${RENDER_WAIT}_MS=200 ./tool")" "passed"
check "a comment about any of them passes" "$(verdict_on "# it used to $NAP 5 here")" "passed"

stage test-staged.sh "echo one
echo two
$NAP 5"
OUT="$(run_check)"
check "it names the file and the line" "$(grep -c 'scripts/test-staged.sh:3: ' <<< "$OUT")" "1"
check "and what to use instead" "$(grep -c 'harness_wait_for' <<< "$OUT")" "1"
stage test-staged.sh "FOO=1 \\
    $DEADLINE=2 ./tool"
check "a command over several lines is named by its first" \
    "$(run_check | grep -c 'scripts/test-staged.sh:1: ')" "1"
stage test-staged.sh "echo fine"
check "a clean tree says how many suites it read" \
    "$(run_check | grep -c '^OK: 2 shell suites')" "1"

stage test-test-harness.sh "${LOOKS}_LOOKS=3"
check "the harness's own suite may shorten the harness's wait" "$(run_check | grep -c '^OK')" "1"
stage test-test-harness.sh "$NAP 5"
check "and is held to everything else" "$(run_check | grep -c '^    scripts/test-test-harness.sh:1: ')" "1"

stage test-git-hooks.sh "$DEADLINE=1 ./hook"
OUT="$(run_check)"; ST=$?
check "the suite left out does not refuse the run" "$ST" "0"
check "and is named, with the issue that will bring it in" \
    "$(grep -c 'Left out: test-git-hooks.sh, 1 command, until ovation#1202' <<< "$OUT")" "1"
check "and is not counted among the suites that are clean" "$(grep -c '^OK: 1 shell suites' <<< "$OUT")" "1"
stage test-git-hooks.sh "echo fixed"
OUT="$(run_check)"; ST=$?
check "once it races nothing, being left out is refused" \
    "$ST:$(grep -c 'test-git-hooks.sh is left out .* no longer races anything' <<< "$OUT")" "1:1"

rm -rf "$TREE"; mkdir -p "$TREE/scripts"
OUT="$(run_check)"; ST=$?
check "a tree with no suites is refused" "$ST:$(grep -c 'checking nothing' <<< "$OUT")" "1:1"
REAL="$("./$TARGET" 2>&1)"; ST=$?
[ "$ST" -eq 0 ] || printf '%s\n' "$REAL" >&2
check "no shell suite in this repository races real time" "$ST" "0"

harness_end
