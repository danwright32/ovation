#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. scripts/lib/test-harness.sh
harness_begin "suite order tests" 59

SUITE_FLOCK=""
for candidate in /opt/homebrew/bin/flock /usr/local/bin/flock /usr/bin/flock; do
    [ -x "$candidate" ] && { SUITE_FLOCK="$candidate"; break; }
done
[ -n "$SUITE_FLOCK" ] || harness_cannot_measure \
    "flock is not installed, and the runner refuses to run without it" "install it with: brew install flock"

ORDER="scripts/lib/suite_order.py"
require_target "$ORDER"
harness_temp_dir WORK

TREE="$WORK/tree"
mkdir -p "$TREE/scripts/lib" "$TREE/scripts/git-hooks"
staged() { printf '#!/bin/bash\n%s\n' "$2" > "$TREE/scripts/$1"; }
staged lib/one.sh 'echo one'
staged tool.sh '. scripts/lib/one.sh'
staged far-tool.sh 'bash scripts/tool.sh'
staged check-every.sh 'from every_script import judge'
printf 'import glob\nglob.glob("scripts/test-*.sh")\n' > "$TREE/scripts/lib/every_script.py"
staged check-app.sh 'for d, _, names in os.walk("Ovation"): [n for n in names if n.endswith(".swift")]'
printf '#!/bin/bash\nfor c in scripts/check-*.sh; do "$c"; done\n' > "$TREE/scripts/git-hooks/pre-push"
staged test-a-rest.sh 'echo nothing to do with it'
staged test-app.sh 'bash scripts/check-app.sh'
staged test-b-own-rule.sh 'grep -n bad scripts/*.sh'
staged test-c-joined-rule.sh 'glob.glob(os.path.join(ROOT, "scripts", "test-*.sh"))'
staged test-commented.sh '# scripts/lib/one.sh is described here and read nowhere'
staged test-every.sh 'bash scripts/check-every.sh'
staged test-far.sh 'bash scripts/far-tool.sh'
staged test-gate.sh 'bash scripts/git-hooks/pre-push'
staged test-reads.sh '. scripts/lib/one.sh'
staged test-stages.sh 'rm -f "$SUITES"/test-*.sh'
staged test-through.sh 'bash scripts/tool.sh'
staged test-z-changed.sh 'echo changed'

ordered() { local tree="$1"; shift; printf '%s\n' "$@" | python3 "$ORDER" "$tree" "$tree/scripts" 2>&1; }
group() { ordered "${@:2}" | awk -F'\t' -v wanted="$1" '$1 == wanted { print $2 }' | tr '\n' ' ' | sed 's/ $//'; }
staged_suites() { ( cd "$1/scripts" && ls test-*.sh ); }

OUT="$(ordered "$TREE" scripts/test-z-changed.sh scripts/lib/one.sh)"; ST=$?
check "an order is worked out" "$ST" "0" "$OUT"
check "the suite that changed comes first" "$(head -n 1 <<< "$OUT")" "changed	test-z-changed.sh"
check "then the suite that reads a file that changed" "$(sed -n 2p <<< "$OUT")" "reads	test-reads.sh"
check "then every suite whose rule reads every script, its own or that of the check it runs" \
    "$(group rules "$TREE" scripts/test-z-changed.sh scripts/lib/one.sh)" \
    "test-b-own-rule.sh test-c-joined-rule.sh test-every.sh"
check "then those that reach the file through a script they run, however far" \
    "$(group through "$TREE" scripts/test-z-changed.sh scripts/lib/one.sh)" "test-far.sh test-through.sh"
check "then the rest, in the order of their names" \
    "$(group rest "$TREE" scripts/test-z-changed.sh scripts/lib/one.sh)" \
    "test-a-rest.sh test-app.sh test-commented.sh test-gate.sh test-stages.sh"
check "the groups come out in that order" \
    "$(cut -f1 <<< "$OUT" | uniq | tr '\n' ' ')" "changed reads rules through rest "

check "a suite that only describes a changed file in a comment does not read it" \
    "$(group reads "$TREE" scripts/lib/one.sh)" "test-reads.sh"
check "a suite that changed and reads another changed file is listed once, as changed" \
    "$(ordered "$TREE" scripts/test-reads.sh scripts/lib/one.sh | grep -c 'test-reads.sh')" "1"
check "a library loaded by its module name is read by the script that loads it" \
    "$(group through "$TREE" scripts/lib/every_script.py)" "test-every.sh"
check "a Swift change brings forward the rule that reads every Swift file, and not the script rules" \
    "$(group rules "$TREE" Ovation/Money.swift)" "test-app.sh"
check "a change nothing reads leaves every suite in the rest" \
    "$(ordered "$TREE" docs/notes.md | cut -f1 | sort -u)" "rest"
check "a change of a deleted suite names no suite that is not there" \
    "$(ordered "$TREE" scripts/test-deleted.sh | grep -c 'test-deleted.sh')" "0"
check "no change at all is the order of the names" \
    "$(ordered "$TREE" '' | cut -f2)" "$(staged_suites "$TREE")"

every_suite_once() {
    [ "$(ordered "$1" "${@:2}" | cut -f2 | sort)" = "$(staged_suites "$1" | sort)" ] && echo once || echo differs
}
check "every suite is in the order once: a suite and a library changed" \
    "$(every_suite_once "$TREE" scripts/test-z-changed.sh scripts/lib/one.sh)" "once"
check "every suite is in the order once: everything changed" \
    "$(every_suite_once "$TREE" scripts/test-a-rest.sh scripts/tool.sh scripts/check-every.sh Ovation/A.swift)" "once"
check "every suite is in the order once: a path with a space in it" \
    "$(every_suite_once "$TREE" 'docs/a page.html')" "once"

mkdir -p "$WORK/bare/scripts"
printf '#!/bin/bash\n' > "$WORK/bare/scripts/test-only.sh"
printf '\377\376 not text\n' > "$WORK/bare/scripts/picture.py"
check "a file that is not text stops nothing" "$(ordered "$WORK/bare" scripts/x.sh)" "rest	test-only.sh"
mkdir -p "$WORK/quoted/scripts"
Q='"""'
printf '%s\n' "PROBE = r$Q" 'a page' "$Q" 'run("scripts/after.sh")' "def f():" "    ${Q}Like scripts/spoken.sh.$Q" > "$WORK/quoted/scripts/check-only.py"
printf '#!/bin/bash\npython3 scripts/check-only.py\n' > "$WORK/quoted/scripts/test-only.sh"
check "a name in code after a quoted block is read" \
    "$(ordered "$WORK/quoted" scripts/after.sh)" "through	test-only.sh"
check "and one only a description holds is not" \
    "$(ordered "$WORK/quoted" scripts/spoken.sh)" "rest	test-only.sh"
OUT="$(ordered "$WORK/no-such-tree" scripts/x.sh)"; ST=$?
check "a folder with no suites is refused rather than answered with an empty order" \
    "$([ "$ST" -ne 0 ] && echo refused || echo answered)" "refused" "$OUT"

PUSHED="$(ordered "$PWD" scripts/git-hooks/pre-push scripts/test-git-hooks.sh)"
check "in this repository, a push that changes the gate and its suite runs that suite first" \
    "$(head -n 1 <<< "$PUSHED")" "changed	test-git-hooks.sh" "$PUSHED"
check "and every suite there is in the order once" \
    "$(cut -f2 <<< "$PUSHED" | sort)" "$(staged_suites "$PWD" | sort)"
early() { awk -F'\t' -v suite="$1" '$2 == suite { print ($1 == "reads" || $1 == "rules") ? "early" : $1 }'; }
check "a changed script brings forward the three suites whose rules read every suite" \
    "$(for s in test-test-harness.sh test-script-test-words.sh test-script-test-timing.sh; do early "$s" <<< "$PUSHED"; done | tr '\n' ' ')" \
    "early early early "
check "and fewer than half of the suites come before the rest" \
    "$([ "$(grep -vc '^rest' <<< "$PUSHED")" -lt "$(grep -c '^rest' <<< "$PUSHED")" ] && echo fewer || echo "not fewer")" "fewer"

TARGET="scripts/run-tests.sh"
require_target "$TARGET"
fixture_git() {
    local folder="$1"; shift
    git -C "$folder" -c user.name=suite -c user.email=suite@example.invalid -c commit.gpgsign=false "$@"
}
DIR_LOCK="$WORK/dir.lock"
STANDIN_PROJECT="$WORK/present.xcodeproj"
mkdir -p "$STANDIN_PROJECT" "$WORK/live-data"
printf 'com.apple.finder\n' > "$WORK/domains"
printf '#!/bin/bash\necho "OK: stand-in, nothing to repair"\n' > "$WORK/hooks-path-quiet"
printf '#!/bin/bash\nexit 0\n' > "$WORK/says-nothing"
chmod +x "$WORK/hooks-path-quiet" "$WORK/says-nothing"
harness_clock CLOCK 1
HOSTED_PASSES='echo "Test run with 5 tests in 1 suite passed"'

ORDERED="$WORK/ordered"
ordered_suite() {
    printf '#!/bin/bash\n%s\necho "RAN-%s"\nexit %s\n' "${3:-:}" "$1" "${2:-0}" > "$ORDERED/scripts/test-$1.sh"
    chmod +x "$ORDERED/scripts/test-$1.sh"
}
stage_ordered() {
    rm -rf "${ORDERED:?}"; mkdir -p "$ORDERED/scripts" "$ORDERED/Ovation"
    echo 'echo a tool' > "$ORDERED/scripts/tool.sh"
    echo 'struct Money {}' > "$ORDERED/Ovation/Money.swift"
    ordered_suite a-rest
    ordered_suite b-reads 0 'true scripts/tool.sh'
    ordered_suite c-rule 0 'true scripts/test-*.sh'
    ordered_suite z-changed
    fixture_git "$ORDERED" init -q
    fixture_git "$ORDERED" add -A
    fixture_git "$ORDERED" commit -qm base
    fixture_git "$ORDERED" update-ref refs/remotes/origin/main HEAD
}
changed() { echo "${2:-# edited}" >> "$ORDERED/$1"; fixture_git "$ORDERED" add -A; fixture_git "$ORDERED" commit -qm changed; }
order_run() {
    env -i HOME="$WORK" PATH="${ORDER_PATH:-$PATH}" TMPDIR="${TMPDIR:-/tmp}" \
        GITHUB_ACTIONS="${ON_GITHUB:-}" \
        OVATION_TEST_RUN_RECORD_STAGED="${ORDER_RECORD:+1}" OVATION_TEST_RUN_RECORD_DIR="${ORDER_RECORD:-}" \
        OVATION_APP_CHANGES_ROOT="$ORDERED" OVATION_APP_CHANGES_BASE="${ORDER_BASE:-}" \
        OVATION_SHELL_SUITE_DIR="$ORDERED/scripts" \
        OVATION_SHELL_SUITES="${ORDER_PART:+must-measure}" OVATION_SHELL_SUITE_PART="${ORDER_PART:-}" \
        OVATION_SHELL_SUITE_PARTS="${ORDER_LIST:-$WORK/order-parts.tsv}" \
        OVATION_SKIP_XCODE_PHASE="${ORDER_SKIP:-}" \
        OVATION_TEST_COMMAND="${ORDER_PURE:-echo RAN-pure}" \
        OVATION_HOSTED_TEST_COMMAND="${ORDER_HOSTED:-echo RAN-hosted; $HOSTED_PASSES}" \
        OVATION_XCODE_PROJECT="$STANDIN_PROJECT" OVATION_XCODEBUILD_LISTER=true \
        OVATION_XCODEBUILD="$WORK/no-xcodebuild" OVATION_XCODE_VERSION_FILE="$WORK/no-pin" \
        OVATION_DEFAULTS_DOMAINS_COMMAND="cat '$WORK/domains'" \
        OVATION_DIR_LOCK="$DIR_LOCK" OVATION_FILE_LOCK="$WORK/file.lock" OVATION_FLOCK_BIN="$SUITE_FLOCK" \
        OVATION_CLOCK="$CLOCK" OVATION_LOCK_TIMEOUT=5 \
        OVATION_LIVE_DATA_ROOT="$WORK/live-data" OVATION_LIVE_DATA_PROCESS_LIST="$WORK/says-nothing" \
        OVATION_LIVE_DATA_LAST_USED="$WORK/says-nothing" \
        OVATION_HOOKS_PATH_CHECK="$WORK/hooks-path-quiet" \
        bash "$TARGET" ${ORDER_ONLY:+--only "$ORDER_ONLY"} 2>&1
}
printf 'setup\t2\t9\ntest-a-rest.sh\t2\t1\ntest-b-reads.sh\t1\t1\ntest-c-rule.sh\t1\t1\ntest-z-changed.sh\t2\t1\n' > "$WORK/order-parts.tsv"
ran_in_order() { grep -oE '^RAN-[a-z-]+' <<< "$1" | sed 's/^RAN-//' | tr '\n' ' ' | sed 's/ $//'; }

stage_ordered
OUT1277="$(order_run)"; ST1277=$?
check "a push that changes nothing runs the suites in the order of their names, then the app's tests" \
    "$ST1277:$(ran_in_order "$OUT1277")" "0:a-rest b-reads c-rule z-changed pure hosted" "$OUT1277"
changed scripts/tool.sh; changed scripts/test-z-changed.sh
OUT1277="$(order_run)"; ST1277=$?
check "a push runs the suites it changes, then those that read a file it changes, then the rules over every script, then the rest" \
    "$ST1277:$(ran_in_order "$OUT1277")" "0:z-changed b-reads c-rule a-rest pure hosted" "$OUT1277"
check "and says how many of each there are before the first runs" \
    "$(grep -m1 -E '^    (1 changed here|RAN)' <<< "$OUT1277")" \
    "    1 changed here, 1 reading a file changed here, 1 with a rule over every file like one changed here, 0 reaching one through a script, then the other 1."
{ cat "$WORK/order-parts.tsv"; printf 'test-gone.sh\t1\t1\n'; } > "$WORK/longer-list.tsv"
OUT1277="$(ORDER_LIST="$WORK/longer-list.tsv" order_run)"; ST1277=$?
check "and a listed suite that is not there is refused by name before any of them runs" \
    "$ST1277:$(grep -c '^ *test-gone.sh is listed and is not in ' <<< "$OUT1277"):$(ran_in_order "$OUT1277")" "7:1:" "$OUT1277"
ordered_suite z-changed 3
OUT1277="$(order_run)"; ST1277=$?
check "a changed suite that fails ends the run before any other suite, with its own code" \
    "$ST1277:$(ran_in_order "$OUT1277")" "3:z-changed" "$OUT1277"

stage_ordered
echo '# edited' >> "$ORDERED/scripts/test-z-changed.sh"
OUT1277="$(order_run)"
check "a change not committed yet counts as well" \
    "$(ran_in_order "$OUT1277")" "z-changed c-rule a-rest b-reads pure hosted" "$OUT1277"

stage_ordered
fixture_git "$ORDERED" checkout -q -b pushed
fixture_git "$ORDERED" checkout -q -b main-moved-on
changed scripts/test-a-rest.sh '# edited on main'
fixture_git "$ORDERED" update-ref refs/remotes/origin/main HEAD
fixture_git "$ORDERED" checkout -q pushed
changed scripts/test-z-changed.sh
OUT1277="$(order_run)"
check "what main changed since is not the push's own change" \
    "$(ran_in_order "$OUT1277")" "z-changed c-rule a-rest b-reads pure hosted" "$OUT1277"
fixture_git "$ORDERED" merge -q -m 'main merged in' main-moved-on >/dev/null 2>&1
OUT1277="$(order_run)"
check "nor once main is merged in, when what the push changes is read against main" \
    "$(ran_in_order "$OUT1277")" "z-changed c-rule a-rest b-reads pure hosted" "$OUT1277"

changed Ovation/Money.swift '// edited'
OUT1277="$(ORDER_BASE=origin/nowhere order_run)"; ST1277=$?
check "when what changed cannot be worked out every suite still runs, in the order of their names, and the run says so" \
    "$ST1277:$(ran_in_order "$OUT1277"):$(grep -c 'could not be worked out' <<< "$OUT1277")" \
    "0:a-rest b-reads c-rule z-changed pure hosted:1" "$OUT1277"

stage_ordered
changed scripts/test-z-changed.sh
mkdir -p "$WORK/short-order"
cat > "$WORK/short-order/python3" <<STUB
#!/bin/bash
case "\$*" in
    *suite_order.py*) printf 'changed\ttest-z-changed.sh\n' ;;
    *) exec "$(command -v python3)" "\$@" ;;
esac
STUB
chmod +x "$WORK/short-order/python3"
OUT1277="$(ORDER_PATH="$WORK/short-order:$PATH" order_run)"; ST1277=$?
check "an order that left suites out is not used, so none of them goes unrun" \
    "$ST1277:$(ran_in_order "$OUT1277"):$(grep -c 'could not be worked out' <<< "$OUT1277")" \
    "0:a-rest b-reads c-rule z-changed pure hosted:1" "$OUT1277"

OUT1277="$(ORDER_PART=2 ORDER_SKIP=1 order_run)"; ST1277=$?
check "one part of the Linux check runs its own suites in that order" \
    "$ST1277:$(ran_in_order "$OUT1277")" "0:z-changed a-rest" "$OUT1277"

SEEN_IN_SUITE="$WORK/seen-in-suite"
stage_ordered
ordered_suite a-rest 0 "ls -d '$DIR_LOCK' > '$SEEN_IN_SUITE' 2>/dev/null"
fixture_git "$ORDERED" add -A; fixture_git "$ORDERED" commit -qm look
fixture_git "$ORDERED" update-ref refs/remotes/origin/main HEAD
changed Ovation/Money.swift '// edited'
OUT1277="$(order_run)"; ST1277=$?
check "a push that changes Swift runs the app's fast tests before every script test, and the window tests last" \
    "$ST1277:$(ran_in_order "$OUT1277")" "0:pure a-rest b-reads c-rule z-changed hosted" "$OUT1277"
check "and the script tests run with no lock held" \
    "$([ -e "$SEEN_IN_SUITE" ] && cat "$SEEN_IN_SUITE" || echo "the suite never looked")" ""
OUT1277="$(ORDER_LIST="$WORK/longer-list.tsv" order_run)"; ST1277=$?
check "a listed suite that is not there is refused before those fast tests too" \
    "$ST1277:$(ran_in_order "$OUT1277")" "7:" "$OUT1277"
OUT1277="$(ON_GITHUB=true ORDER_LIST="$WORK/longer-list.tsv" order_run)"; ST1277=$?
check "where GitHub runs all that is there and still fails" \
    "$ST1277:$(ran_in_order "$OUT1277"):$(grep -c '^==> FAILED: the list of shell suites (exit 7)' <<< "$OUT1277")" \
    "7:pure a-rest b-reads c-rule z-changed hosted:1" "$OUT1277"
OUT1277="$(ORDER_PURE='echo RAN-pure; exit 65' order_run)"; ST1277=$?
check "when those fast tests fail the run stops with their code, before the script tests" \
    "$ST1277:$(ran_in_order "$OUT1277")" "65:pure" "$OUT1277"
check "and says the script tests did not run" \
    "$(grep -c '^==> Shell suites NOT RUN: the pure suite failed first' <<< "$OUT1277")" "1"
OUT1277="$(ORDER_SKIP=1 order_run)"; ST1277=$?
check "a run told to leave the app's tests out leaves them out when Swift changed too" \
    "$ST1277:$(ran_in_order "$OUT1277")" "0:a-rest b-reads c-rule z-changed" "$OUT1277"
ordered_suite b-reads 4
OUT1277="$(order_run)"; ST1277=$?
check "a script test that fails after the fast tests ends the run with its code and no window test" \
    "$ST1277:$(ran_in_order "$OUT1277")" "4:pure b-reads" "$OUT1277"
check "and the check for a preference domain left behind still closes" \
    "$(grep -c 'preference domain was left behind' <<< "$OUT1277")" "1"
ordered_suite b-reads 2
OUT1277="$(order_run)"; ST1277=$?
check "a script test that could not measure after the fast tests stops nothing and is carried to the end" \
    "$ST1277:$(ran_in_order "$OUT1277")" "2:pure b-reads c-rule a-rest z-changed hosted" "$OUT1277"

stage_ordered
PURE_FAILS='echo RAN-pure; exit 65'
OUT1230="$(ON_GITHUB=true ORDER_PURE="$PURE_FAILS" order_run)"; ST1230=$?
check "on GitHub the window tests run although the fast tests failed, and the run keeps that failure's code" \
    "$ST1230:$(ran_in_order "$OUT1230")" "65:a-rest b-reads c-rule z-changed pure hosted" "$OUT1230"
check "and it ends by saying what failed" \
    "$(grep -c '^==> FAILED: the pure suite (exit 65)\. ' <<< "$OUT1230")" "1" "$OUT1230"
OUT1230="$(ON_GITHUB=true ORDER_PURE="$PURE_FAILS" ORDER_HOSTED='echo "Test run with 5 tests in 1 suite failed"; exit 66' order_run)"; ST1230=$?
check "when both fail the run ends with the first code and names both" \
    "$ST1230:$(grep -c '^==> FAILED: the pure suite (exit 65), then the hosted suite (exit 66)\. ' <<< "$OUT1230")" "65:1" "$OUT1230"
OUT1230="$(ON_GITHUB=true ORDER_PURE="$PURE_FAILS" ORDER_HOSTED='echo "** TEST BUILD FAILED **"; exit 65' order_run)"; ST1230=$?
check "an app that does not build for them is said to have reported no window test run" \
    "$ST1230:$(grep -c '^==> FAILED: the pure suite (exit 65), then the hosted suite, which reported no test run (exit 65)\. ' <<< "$OUT1230")" "65:1" "$OUT1230"
OUT1230="$(ON_GITHUB=true ORDER_HOSTED='echo "Test run with 5 tests in 1 suite failed"; exit 66' order_run)"; ST1230=$?
check "window tests that fail alone keep their own code there" "$ST1230" "66" "$OUT1230"
OUT1230="$(ORDER_PURE="$PURE_FAILS" order_run)"; ST1230=$?
check "on this Mac the window tests still do not run after a failure" \
    "$ST1230:$(ran_in_order "$OUT1230")" "65:a-rest b-reads c-rule z-changed pure" "$OUT1230"
changed Ovation/Money.swift '// edited'
OUT1230="$(ON_GITHUB=true ORDER_PURE="$PURE_FAILS" order_run)"; ST1230=$?
check "on GitHub, fast tests that ran first and failed leave no later test unrun" \
    "$ST1230:$(ran_in_order "$OUT1230")" "65:pure a-rest b-reads c-rule z-changed hosted" "$OUT1230"
ordered_suite b-reads 4
OUT1230="$(ON_GITHUB=true ORDER_PURE="$PURE_FAILS" order_run)"; ST1230=$?
check "and a script test that then fails is named second and stops the run as it always did" \
    "$ST1230:$(ran_in_order "$OUT1230"):$(grep -c '^==> FAILED: the pure suite (exit 65), then the shell suites (exit 4)\. ' <<< "$OUT1230")" \
    "65:pure b-reads:1" "$OUT1230"

stage_ordered
ordered_suite a-rest 0 'echo "INHERITED ${OVATION_APP_CHANGES_ROOT:-no root}, ${OVATION_APP_CHANGES_BASE:-no base}"'
OUT1277="$(ORDER_BASE=HEAD order_run)"
check "a suite the run starts is not told where this run looked for changes" \
    "$(grep -m1 '^INHERITED' <<< "$OUT1277")" "INHERITED no root, no base" "$OUT1277"
stage_ordered
OUT1277="$(SUITE_FLOCK="$WORK/no-flock" order_run)"; ST1277=$?
check "a full run that could not take the shared lock is refused before any test, not after them all" \
    "$ST1277:$(ran_in_order "$OUT1277"):$(grep -c 'flock was not found' <<< "$OUT1277")" "2::1" "$OUT1277"

recorded() {
    ORDER_RECORD="$WORK/kept-$1" order_run > "$WORK/kept-$1.out"
    cat "$WORK/kept-$1"/* 2>/dev/null | tr '\t' '\n' | grep -E '^(exit|unit tests) ' | tr '\n' ';'
}
stage_ordered
check "a run whose unit tests failed records how many of them ran" \
    "$(ORDER_PURE='echo "Test run with 7 tests in 1 suite failed"; exit 65' recorded failed)" \
    "exit 65, not a pass;unit tests 7;" "$(tail -n 20 "$WORK/kept-failed.out")"
check "and so does a run narrowed to one of them" \
    "$(ORDER_ONLY=OvationTests/MoneyTests ORDER_PURE='echo "Test run with 7 tests in 1 suite passed"' recorded narrowed)" \
    "exit 0, passed;unit tests 7;" "$(tail -n 20 "$WORK/kept-narrowed.out")"
check "but one whose unit tests never started says they were not run" \
    "$(ORDER_PURE='echo "** TEST BUILD FAILED **"; exit 65' recorded unstarted)" \
    "exit 65, not a pass;unit tests not run;" "$(tail -n 20 "$WORK/kept-unstarted.out")"

harness_end
