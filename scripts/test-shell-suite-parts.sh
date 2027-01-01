#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "shell suite parts tests" 76

CHECK="scripts/check-shell-suite-parts.sh"
CLOSE="scripts/check-shell-suite-runs.sh"
DEAL="scripts/deal-shell-suites.sh"
require_target "$CHECK"
require_target "$CLOSE"
require_target "$DEAL"
harness_temp_dir WORK

TREE="$WORK/tree"
TAB="$(printf '\t')"
suite() { printf '#!/bin/bash\n%s\nexit 0\n' "${2:-}" > "$TREE/scripts/test-$1.sh"; chmod +x "$TREE/scripts/test-$1.sh"; }
deal_lines() { printf '%s\n' "$@" | tr ' ' '\t' > "$TREE/scripts/shell-suite-parts.tsv"; }
workflow() {
    cat > "$TREE/.github/workflows/ci.yml" <<'YML'
name: CI
jobs:
  the-parts:
    name: Shell suites part ${{ matrix.part }} of 2
    runs-on: ubuntu-24.04
    timeout-minutes: 10
    strategy:
      fail-fast: false
      matrix:
        part: [1, 2]
    steps:
      - run: bash scripts/run-tests.sh
  closing:
    name: Shell suites on Linux
    needs: the-parts
    if: ${{ always() }}
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    steps:
      - run: python3 scripts/check-shell-suite-runs.sh --records records --result "${{ needs.the-parts.result }}"
  another:
    name: Something else
    timeout-minutes: 60
YML
}
stage() {
    [ -n "$WORK" ] || exit 1
    rm -rf "$TREE"; mkdir -p "$TREE/scripts" "$TREE/.github/workflows"
    suite a; suite b; suite c; suite d
    suite mac '# ovation-runs-on: macos'
    deal_lines "setup 1 60" "setup 2 60" "test-a.sh 1 40" "test-b.sh 1 20" "test-c.sh 2 30" "test-d.sh 2 30" "test-mac.sh mac -"
    workflow
}
edit_workflow() {
    sed "$1" "$TREE/.github/workflows/ci.yml" > "$TREE/edited" && mv "$TREE/edited" "$TREE/.github/workflows/ci.yml"
}
run_check() { OVATION_REPO_ROOT="$TREE" "./$CHECK" 2>&1; }
run_deal() { OVATION_REPO_ROOT="$TREE" "./$DEAL" "$@" 2>&1; }
part_of() { awk -F'\t' -v s="test-$1.sh" '$1 == s { print $2 }' "$TREE/scripts/shell-suite-parts.tsv"; }
refused_for() {
    local reason="$1" out status
    shift
    out="$("$@")"; status=$?
    case "$status:$(grep -cF -- "$reason" <<< "$out")" in
        1:1) echo refused ;;
        0:*) echo passed ;;
        *) echo "exit $status: $out" ;;
    esac
}
lines_of() { awk -F'\t' -v s="test-$1.sh" '$1 == s { print $2, $3 }' "$TREE/scripts/shell-suite-parts.tsv"; }
unlist() { sed -i.bak "/^test-$1.sh/d" "$TREE/scripts/shell-suite-parts.tsv"; }
hands_the_deal() { grep -cE '^ +bash scripts/deal-shell-suites\.sh' <<< "$1"; }

stage
check "suites that each have one part pass, and the count is said" \
    "$(run_check)" "OK: 4 shell suites are shared out over 2 parts, and 1 are left to the Mac job."

suite new
OUT="$(run_check)"; ST=$?
check "a new suite with no part is refused by name" \
    "$ST:$(grep -c '^    test-new.sh is in no part' <<< "$OUT")" "1:1" "$OUT"
check "and the refusal is the command that gives it one" \
    "$(grep -cE '^ +bash scripts/deal-shell-suites.sh$' <<< "$OUT")" "1"
BEFORE="$(cat "$TREE/scripts/shell-suite-parts.tsv")"
OUT="$(run_deal)"; ST=$?
check "which gives it a part, in the lightest one" "$ST:$(part_of new)" "0:1" "$OUT"
check "and moves no other suite" \
    "$(grep -v '^test-new.sh' "$TREE/scripts/shell-suite-parts.tsv")" "$BEFORE"
check "and the check then passes" "$(run_check | grep -c '^OK: 5 shell suites')" "1"

stage
suite macnew '# ovation-runs-on: macos'
OUT="$(run_check)"; ST=$?
check "a new suite that needs a Mac is refused by name, with the same command" \
    "$ST:$(grep -c '^    test-macnew.sh needs a Mac and is not listed' <<< "$OUT"):$(hands_the_deal "$OUT")" "1:1:1" "$OUT"
OUT="$(run_deal)"; ST=$?
check "which lists it for the Mac and in no part" "$ST:$(lines_of macnew)" "0:mac -" "$OUT"
check "and the check then passes" "$(run_check | grep -c 'and 2 are left to the Mac job')" "1"

for GONE in d mac; do
    stage
    rm "$TREE/scripts/test-$GONE.sh"
    OUT="$(run_check)"; ST=$?
    check "a listed suite that is gone is refused by name (test-$GONE.sh)" \
        "$ST:$(grep -c "^    test-$GONE.sh is listed and is not in scripts" <<< "$OUT")" "1:1" "$OUT"
    check "and is handed no command, because dealing it away would silence this (test-$GONE.sh)" \
        "$(hands_the_deal "$OUT"):$(grep -c 'Put it back' <<< "$OUT")" "0:1" "$OUT"
    BEFORE="$(cat "$TREE/scripts/shell-suite-parts.tsv")"
    OUT="$(run_deal)"; ST=$?
    check "and dealing refuses, names it and changes nothing (test-$GONE.sh)" \
        "$ST:$(grep -c "test-$GONE.sh is listed and is not in scripts" <<< "$OUT"):$([ "$(cat "$TREE/scripts/shell-suite-parts.tsv")" = "$BEFORE" ] && echo same)" \
        "1:1:same" "$OUT"
    unlist "$GONE"
    check "and one removed on purpose passes once its line is taken out (test-$GONE.sh)" \
        "$(run_check | grep -c '^OK: ')" "1"
done

stage
mv "$TREE/scripts/test-d.sh" "$TREE/scripts/test-renamed.sh"
OUT="$(run_check)"; ST=$?
check "a renamed suite is refused by both its names, and handed no command" \
    "$ST:$(grep -cE '^    (test-d.sh is listed and is not in scripts|test-renamed.sh is in no part)' <<< "$OUT"):$(hands_the_deal "$OUT")" \
    "1:2:0" "$OUT"

stage
suite a '# ovation-runs-on: macos'
check "a suite that needs a Mac is refused a Linux part" "$(refused_for "test-a.sh needs a Mac" run_check)" "refused"
run_deal > /dev/null
check "and dealing lists it for the Mac instead" \
    "$(lines_of a):$(run_check | grep -c '2 are left to the Mac job')" "mac -:1"
suite a
run_deal > /dev/null
check "and gives it a part again once it no longer needs one" \
    "$(part_of a):$(run_check | grep -c '1 are left to the Mac job')" "1:1"

stage; suite Odd_name
run_deal > /dev/null
check "a suite with an underscore and a capital in its name can be dealt and read back" \
    "$(run_check | grep -c '^OK: 5 shell suites are shared out')" "1"

stage
printf 'test-a.sh\t2\t40\n' >> "$TREE/scripts/shell-suite-parts.tsv"
check "a suite written down twice is refused" \
    "$(refused_for "test-a.sh is written down more than once" run_check)" "refused"
stage
printf 'test-mac.sh\t2\t40\n' >> "$TREE/scripts/shell-suite-parts.tsv"
check "and so is one written down for the Mac and for a part" \
    "$(refused_for "test-mac.sh is written down more than once" run_check)" "refused"
stage
printf '<<<<<<< HEAD\n' >> "$TREE/scripts/shell-suite-parts.tsv"
check "a line that is no suite is refused" "$(refused_for "line 8 is not a suite" run_check)" "refused"
check "and dealing changes nothing over it" \
    "$(run_deal | grep -c 'line 8 is not a suite.*nothing was changed'):$(grep -c HEAD "$TREE/scripts/shell-suite-parts.tsv")" "1:1"
stage
deal_lines "test-a.sh 1 1" "test-b.sh 1 1" "test-c.sh 2 1" "test-d.sh 3 1"
check "a part ci.yml does not run is refused" "$(refused_for "test-d.sh is in part 3" run_check)" "refused"
deal_lines "test-a.sh 1 1" "test-b.sh 1 1" "test-c.sh 1 1" "test-d.sh 1 1"
check "a part with no suite is refused" "$(refused_for "part 2 has no suite" run_check)" "refused"
check "and is told to share every suite out again, since dealing only the new ones would leave it empty" \
    "$(refused_for "bash scripts/deal-shell-suites.sh --run <a CI run's number>" run_check)" "refused"
stage
rm "$TREE/scripts/shell-suite-parts.tsv"
check "no list of parts is refused" \
    "$(refused_for "scripts/shell-suite-parts.tsv could not be read" run_check)" "refused"

stage; edit_workflow 's/name: Shell suites on Linux/name: Shell suites/'
check "the required check renamed is refused" \
    "$(refused_for "0 jobs named 'Shell suites on Linux'" run_check)" "refused"
stage; edit_workflow '/if: .*always/d'
check "a closing job GitHub would skip is refused" \
    "$(refused_for "has no if: always()" run_check)" "refused"
stage; edit_workflow 's/if: .*always()/if: ${{ success()/'
check "and one that runs only on a success" "$(refused_for "has no if: always()" run_check)" "refused"
stage; edit_workflow '/needs: the-parts/d'
check "a closing job that does not wait for the parts is refused" \
    "$(refused_for "does not wait for the parts" run_check)" "refused"
stage; edit_workflow 's/needs.the-parts.result/needs.other.result/'
check "and one that does not read how they ended" \
    "$(refused_for "does not hand the parts' result" run_check)" "refused"
stage; edit_workflow '/the-parts:/,/steps:/s/^    timeout-minutes: 10/&\
    continue-on-error: true/'
check "parts whose failure would read as a pass are refused" \
    "$(refused_for "carries continue-on-error" run_check)" "refused"

RECORDS="$WORK/records"
record() {
    local folder="$RECORDS/shell-suite-part-$1"
    mkdir -p "$folder"
    echo 1000 > "$folder/began"; echo $((1000 + $2)) > "$folder/ended"
    shift 2
    printf '%s\n' "$@" | tr ' ' '\t' > "$folder/suites.tsv"
}
full_run() {
    stage
    [ -n "$WORK" ] || exit 1
    rm -rf "$RECORDS"
    record 1 120 "test-a.sh 0 40" "test-b.sh 0 20"
    record 2 300 "test-c.sh 0 200" "test-d.sh 0 40"
}
close_run() {
    OVATION_REPO_ROOT="$TREE" GITHUB_RUN_ID=4242 "./$CLOSE" --records "$RECORDS" --result "${1-success}" 2>&1
}

full_run
OUT="$(close_run)"; ST=$?
check "parts that ran every suite once between them pass" \
    "$ST:$(grep -c '^OK: 4 shell suites ran once each, over 2 parts.$' <<< "$OUT")" "0:1" "$OUT"
check "and each part's time is said, against its limit" \
    "$(grep -c '^part 2: 2 suites, 300 s of 600 s allowed$' <<< "$OUT")" "1"
full_run; suite Odd_name
deal_lines "setup 1 60" "setup 2 60" "test-a.sh 1 40" "test-b.sh 1 20" "test-c.sh 2 30" "test-d.sh 2 30" "test-Odd_name.sh 1 1" "test-mac.sh mac -"
record 1 120 "test-a.sh 0 40" "test-b.sh 0 20" "test-Odd_name.sh 0 1"
OUT="$(close_run)"; ST=$?
check "a record naming a suite with an underscore and a capital is read, as the list that dealt it is" \
    "$ST:$(grep -c '^OK: 5 shell suites ran once each, over 2 parts.$' <<< "$OUT")" "0:1" "$OUT"
full_run
for ENDED in failure cancelled skipped ""; do
    check "parts that ended as '$ENDED' are refused" \
        "$(refused_for "the parts ended as '${ENDED:-nothing at all}'" close_run "$ENDED")" "refused"
done
full_run; rm -rf "$RECORDS"
check "records that are not there are refused, whatever GitHub says" \
    "$(refused_for "part 1 left no record" close_run)" "refused"
mkdir -p "$RECORDS"
check "and so is an empty folder of them" "$(refused_for "part 2 left no record" close_run)" "refused"
full_run; rm -rf "$RECORDS/shell-suite-part-2"
check "one part's record missing is refused" "$(refused_for "part 2 left no record" close_run)" "refused"
full_run; record 2 300 "test-c.sh 0 200"
check "a suite that ran nowhere is refused" "$(refused_for "test-d.sh ran in no part" close_run)" "refused"
full_run; record 2 300 "test-c.sh 0 200" "test-d.sh 0 40" "test-a.sh 0 40"
check "a suite that ran in two parts is refused" \
    "$(refused_for "test-a.sh ran 2 times, in parts 1, 2" close_run)" "refused"
full_run; record 2 300 "test-c.sh 0 200" "test-d.sh 0 40" "test-mac.sh 0 1"
check "a suite that needs a Mac and ran on Linux is refused" \
    "$(refused_for "test-mac.sh ran, and it is not a suite" close_run)" "refused"
full_run; record 2 300 "test-c.sh 0 200" "test-d.sh 2 40"
check "a suite that did not pass is refused even where the part said success" \
    "$(refused_for "test-d.sh ended with 2 in part 2" close_run)" "refused"
full_run; rm "$TREE/scripts/test-mac.sh"
OUT="$(close_run)"; ST=$?
check "a listed suite that is gone is refused by name, where no part would have run it, and handed no command" \
    "$ST:$(grep -c '^    test-mac.sh is listed and is not in scripts' <<< "$OUT"):$(hands_the_deal "$OUT")" "1:1:0" "$OUT"
full_run; suite macnew '# ovation-runs-on: macos'
OUT="$(close_run)"; ST=$?
check "and so is a suite nobody listed, with the command that lists it" \
    "$ST:$(grep -c '^    test-macnew.sh needs a Mac and is not listed' <<< "$OUT"):$(hands_the_deal "$OUT")" "1:1:1" "$OUT"
full_run; printf '<<<<<<< HEAD\n' >> "$TREE/scripts/shell-suite-parts.tsv"
check "and a list that does not read as one is refused" \
    "$(refused_for "line 8 is not a suite" close_run)" "refused"
full_run; record 2 301 "test-c.sh 0 200" "test-d.sh 0 40"
OUT="$(close_run)"; ST=$?
check "a part past half its time limit is refused" \
    "$ST:$(grep -c 'part 2 took 301 s, more than half of the 600 s' <<< "$OUT")" "1:1" "$OUT"
check "with the command that shares the suites out again, naming this run" \
    "$(grep -cE '^ +bash scripts/deal-shell-suites.sh --run 4242$' <<< "$OUT")" "1"
full_run; rm "$RECORDS/shell-suite-part-1/ended"
check "a part that did not say how long it took is refused" \
    "$(refused_for "part 1 did not record when" close_run)" "refused"

full_run
OUT="$(run_deal --measured "$RECORDS")"; ST=$?
check "dealing by what was measured puts the longest suite alone against the rest" \
    "$ST:$(part_of a)$(part_of b)$(part_of c)$(part_of d)" "0:2212" "$OUT"
check "and keeps the suites that need a Mac listed" "$(lines_of mac)" "mac -"
check "and keeps what each suite took" \
    "$(grep -c "^test-c.sh${TAB}1${TAB}200$" "$TREE/scripts/shell-suite-parts.tsv")" "1"
check "and what each part spends before its suites" \
    "$(grep -c "^setup${TAB}[12]${TAB}60$" "$TREE/scripts/shell-suite-parts.tsv")" "2"
full_run; deal_lines "setup 1 60" "setup 2 60" "test-a.sh 1 40" "test-b.sh 1 20" "test-c.sh 2 30" "test-d.sh 2 30"
sed -i.bak '/^test-b.sh/d' "$RECORDS/shell-suite-part-1/suites.tsv"; expr "$(cat "$RECORDS/shell-suite-part-1/began")" + 1200 > "$RECORDS/shell-suite-part-1/ended"
OUT="$(run_deal --measured "$RECORDS")"; ST=$?
check "a part cut off before a suite finished does not count that time as its setup" \
    "$ST:$(grep "^setup${TAB}1${TAB}" "$TREE/scripts/shell-suite-parts.tsv" | tr '\t' ' ')" "0:setup 1 60" "$OUT"
check "and the suites it has no reading of are named" \
    "$(grep -c '^part 1 has no time for test-b.sh, so it keeps the figure it had$' <<< "$OUT")" "1" "$OUT"
full_run; BEFORE="$(cat "$TREE/scripts/shell-suite-parts.tsv")"; rm -rf "$RECORDS"
OUT="$(run_deal --measured "$RECORDS")"; ST=$?
check "dealing by records that are not there is refused and changes nothing" \
    "$ST:$([ "$(cat "$TREE/scripts/shell-suite-parts.tsv")" = "$BEFORE" ] && echo same)" "1:same" "$OUT"
full_run
cat > "$WORK/gh" <<'STUB'
#!/bin/bash
    printf '%s\n' "$*" > "$GH_SAID"
    while [ "$#" -gt 0 ]; do [ "$1" = "--dir" ] && cp -R "$GH_RECORDS/." "$2/"; shift; done
    exit "${GH_ENDS:-0}"
STUB
chmod +x "$WORK/gh"
OUT="$(GH_SAID="$WORK/said" GH_RECORDS="$RECORDS" OVATION_GH="$WORK/gh" run_deal --run 4242)"; ST=$?
check "dealing by a CI run reads that run's records" \
    "$ST:$(part_of c):$(grep -c '^run download 4242 .*--pattern shell-suite-part-\*' "$WORK/said")" "0:1:1" "$OUT"
OUT="$(GH_ENDS=1 GH_SAID="$WORK/said" GH_RECORDS="$RECORDS" OVATION_GH="$WORK/gh" run_deal --run 4242)"; ST=$?
check "and refuses when they could not be downloaded" \
    "$ST:$(grep -c 'run 4242 could not be downloaded' <<< "$OUT")" "1:1" "$OUT"

fixture_git() {
    git -C "$TREE" -c user.name=suite -c user.email=suite@example.invalid -c commit.gpgsign=false "$@" 2>&1
}
commit_tree() { fixture_git add scripts .github; fixture_git commit -qm "$1"; }
branch_adding() {
    fixture_git checkout -q -b "adds-$1" base
    suite "$1"; run_deal > /dev/null
    commit_tree "add $1"
}
stage
fixture_git init -q; fixture_git checkout -q -b base; commit_tree base
branch_adding aa; branch_adding cc
OUT="$(fixture_git merge -q --no-edit adds-aa)"; ST=$?
check "two branches that each add a suite merge cleanly (ovation#891)" "$ST" "0" "$OUT"
check "and the merge lists both of them, so the check passes" \
    "$(run_check)" "OK: 6 shell suites are shared out over 2 parts, and 1 are left to the Mac job."
rm "$TREE/scripts/test-aa.sh"
check "and would name either of them that was lost" \
    "$(refused_for "test-aa.sh is listed and is not in scripts" run_check)" "refused"

check_exit "every suite in this repository is listed once, in one part or for the Mac" 0 "./$CHECK"

gate_lines() { grep -cE '^gate_check check-shell-suite-parts\.sh "' "$1"; }
check "the push gate runs the check, once" "$(gate_lines scripts/git-hooks/pre-push)" "1"
grep -v '^gate_check check-shell-suite-parts' scripts/git-hooks/pre-push > "$WORK/gate-without-it"
check "and a gate without it is seen to be without it" "$(gate_lines "$WORK/gate-without-it")" "0"

uploads_of_a_part() {
    awk -v wanted="$2" '
        /^ *- / { if (ours && (wanted == "all" || !replaces)) print name; ours = replaces = 0 }
        /uses: actions\/upload-artifact/ { uploading = 1 }
        uploading && /name: .*matrix\.part/ { name = $0; ours = 1; uploading = 0 }
        /overwrite: true/ { replaces = 1 }
        END { if (ours && (wanted == "all" || !replaces)) print name }' "$1" | grep -c .
}
check "each part keeps two records on GitHub" "$(uploads_of_a_part .github/workflows/ci.yml all)" "2"
check "and a part run again replaces both, where GitHub would refuse a second of the same name" \
    "$(uploads_of_a_part .github/workflows/ci.yml kept)" "0"
grep -v 'overwrite: true' .github/workflows/ci.yml > "$WORK/ci-that-keeps.yml"
check "and a workflow that would not replace them is seen" "$(uploads_of_a_part "$WORK/ci-that-keeps.yml" kept)" "2"


check_unexpected_error main "./$CHECK"

harness_end
