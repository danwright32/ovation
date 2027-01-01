#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "asking GitHub tests" 35

require_target "scripts/lib/ask_github.py"
require_target "scripts/lib/ask-github.sh"
require_target "scripts/lib/bounded_run.py"
harness_temp_dir WORK
mkdir -p "$WORK/a folder" "$WORK/bin" "$WORK/pages"
harness_clock CLOCK

says() { if grep -qF -- "$2" <<< "$1"; then echo yes; else echo no; fi; }
through_shell() { bash -c '. scripts/lib/require.sh; . scripts/lib/ask-github.sh; '"$1" 2>&1; }
in_python() { PYTHONPATH=scripts/lib PYTHONDONTWRITEBYTECODE=1 python3 -c "$1" 2>&1; }

cat > "$WORK/a folder/gh" <<'SH'
#!/bin/bash
    echo "out: $*"
    echo "said on the error stream" >&2
    [ ! -p /dev/stdin ] && [ -z "$(cat)" ] && echo "nothing to read"
    exit "${GH_EXITS:-0}"
SH
chmod +x "$WORK/a folder/gh"
export OVATION_GH="$WORK/a folder/gh"

OUT="$(GH_EXITS=4 through_shell 'ask_github pr view 7; echo "status $?"')"
check "what gh prints comes through, with its arguments as given" "$(says "$OUT" "out: pr view 7")" "yes"
check "so does what it says on its error stream" "$(says "$OUT" "said on the error stream")" "yes"
check "and the code it exits with" "$(says "$OUT" "status 4")" "yes"
check "and it is given nothing to wait on" "$(says "$(printf 'typed\n' | through_shell 'ask_github x')" "nothing to read")" "yes"
check "a stand-in named with its own arguments is run with them" \
    "$(OVATION_GH="echo standing in" through_shell 'ask_github pr list')" "standing in pr list"
OUT="$(OVATION_GH="$WORK/not-there" through_shell 'ask_github pr list; echo "status $?"')"
check "a program that is not there is said so, in a code that is not GitHub's silence" \
    "$(says "$OUT" "could not be run"):$(says "$OUT" "status 127")" "yes:yes"

stalls() {
    cat > "$WORK/bin/$1" <<'SH'
#!/bin/bash
    echo "first words"
    bash "$STAND_IN_WAIT" until-exists "$NEVER" &
    echo $! > "$CHILD"
    read -r now rest < "$OVATION_CLOCK"
    echo "$((now + STALLS_FOR))" > "$OVATION_CLOCK.moved"; mv "$OVATION_CLOCK.moved" "$OVATION_CLOCK"
    wait
SH
    chmod +x "$WORK/bin/$1"
}
stalls gh; stalls git; stalls curl
export STAND_IN_WAIT="$PWD/scripts/lib/stand-in-wait.sh" NEVER="$WORK/never" CHILD="$WORK/child"
silent() {
    harness_clock_set "$CLOCK" 1000
    STALLS_FOR="${1}" OVATION_CLOCK="$CLOCK" OVATION_GH="$WORK/bin/gh" PATH="$WORK/bin:$PATH" through_shell "$2"
}
child_ended() { case "$(ps -o stat= -p "$(cat "$CHILD")" 2>/dev/null)" in ''|Z*) return 0 ;; *) return 1 ;; esac; }

OUT="$(silent 61 'ask_github api repos/x/y; echo "status $?"')"
check "a question GitHub never answers ends at its limit, in a code of its own" "$(says "$OUT" "status 124")" "yes"
check "and says it was not answered, naming what was asked and for how long" \
    "$(says "$OUT" "GITHUB DID NOT ANSWER: gh api was stopped after 60 seconds, so nothing is known from it.")" "yes"
harness_wait_for "what gh had started to end with it" child_ended
check "a git question is held to the same limit" \
    "$(silent 61 'ask_github_by git -c a=b ls-remote --tags x; echo "status $?"' | grep -c 'GITHUB DID NOT ANSWER: git ls-remote\|status 124')" "2"
check "and so is a curl one" \
    "$(silent 61 'ask_github_by curl -sS x; echo "status $?"' | grep -c 'GITHUB DID NOT ANSWER: curl was\|status 124')" "2"
check "no other program is run this way" "$(through_shell 'ask_github_by rm x; echo "status $?"' | tail -1)" "status 64"
OUT="$(silent 90 'ask_github_within 100; ask_github api one; ask_github api two; echo "status $?"; ask_github api three; echo "status $?"')"
check "a run that spends the time it has for all its questions asks no more" \
    "$(grep -c 'first words' <<< "$OUT"):$(says "$OUT" "gh api was not asked, because the time this run may spend asking GitHub is used up")" "2:yes"
check "in the code of an unanswered question" "$(grep -c 'status 124' <<< "$OUT")" "2"
check "the last question before that is cut to what is left" "$(says "$OUT" "was stopped after 10 seconds")" "yes"
harness_clock_set "$CLOCK" 1000
check "a script started by another keeps to the time the first one has" \
    "$(OVATION_CLOCK="$CLOCK" OVATION_GITHUB_UNTIL=1000 through_shell 'ask_github_within 500; ask_github api one' | grep -c 'was not asked')" "1"

check "a Python script asks the same way" \
    "$(in_python 'import ask_github; done = ask_github.ask(["pr", "view"]); print(done.returncode, done.stdout.split("\n")[0])' | tail -1)" \
    "0 out: pr view"
check "and may keep what gh said on its error stream" \
    "$(in_python 'import ask_github; print(ask_github.ask(["x"], keep_stderr=True).stderr.strip())')" "said on the error stream"
harness_clock_set "$CLOCK" 1000
OUT="$(STALLS_FOR=61 OVATION_CLOCK="$CLOCK" OVATION_GH="$WORK/bin/gh" in_python 'import ask_github
done = ask_github.ask(["api", "x"])
print("code", done.returncode, repr(done.stdout))')"
check "one GitHub never answers comes back as unanswered, with no half answer" \
    "$(says "$OUT" "GITHUB DID NOT ANSWER: gh api"):$(says "$OUT" "code 124 ''")" "yes:yes"
harness_wait_for "what that had started to end too" child_ended

cat > "$WORK/pages/gh" <<'PY'
#!/usr/bin/env python3
import json, os, sys
folder = os.environ["PAGES"]
with open(os.path.join(folder, "asked"), "a") as log:
    log.write(" ".join(sys.argv[1:]) + "\n")
asked = len(open(os.path.join(folder, "asked")).read().splitlines())
plan = json.load(open(os.path.join(folder, "plan.json")))
answer = plan[min(asked, len(plan)) - 1]
if answer is None:
    sys.exit("gh: HTTP 502")
print(answer if isinstance(answer, str) else json.dumps(answer))
PY
chmod +x "$WORK/pages/gh"
every() {
    local pages="$1"
    rm -f "$WORK/pages/asked"
    in_python "import json
numbered = lambda *ids: [{'id': n} for n in ids]
counted = lambda total, *ids: {'total_count': total, 'things': numbered(*ids)}
many = list(range(1, 101))
open('$WORK/pages/plan.json', 'w').write(json.dumps([$pages]))"
    PAGES="$WORK/pages" OVATION_GH="$WORK/pages/gh" in_python "import ask_github
try:
    rows = ask_github.every('repos/x/things?state=all'${2:+, $2})
    print(len(rows), sum(row['id'] for row in rows))
except ask_github.NotWhole as why:
    print('NOT WHOLE:', why)"
}
asked() { grep -c . "$WORK/pages/asked"; }

check "a list of one page is asked for once, a hundred at a time" \
    "$(every 'counted(3, 1, 2, 3)'):$(cat "$WORK/pages/asked")" "3 6:api repos/x/things?state=all&per_page=100&page=1"
check "a list with no count is whole when its one page is not full" "$(every 'numbered(4, 5)'):$(asked)" "2 9:1"
check "every page is read" "$(every 'counted(101, *many), counted(101, 200)'):$(asked)" "101 5250:2"
check "a row that arrives between two pages starts the reading again, and is not missed" \
    "$(every 'counted(101, *many), counted(102, 100, 200), counted(102, 300, *many[:99]), counted(102, 100, 200)'):$(asked)" "102 5550:4"
check "so does one taken away, which would hide the row that moved into its place" \
    "$(every 'counted(102, *many), counted(101, 202), counted(101, *(many[1:] + [201])), counted(101, 202)'):$(asked)" "101 5452:4"
check "a list that never holds still is refused, never returned short" \
    "$(every '*[counted(101, *many), counted(102, 100, 200)] * 9' | sed 's/,.*//')" "NOT WHOLE: GitHub counted 102 row(s) and returned 101 different ones"
check "and so is one shorter than its count" \
    "$(every 'counted(4, 1, 2, 3)' | sed 's/,.*//')" "NOT WHOLE: GitHub counted 4 row(s) and returned 3 different ones"
check "a page GitHub did not give is refused, naming it" \
    "$(every 'counted(101, *many), None' | tail -1)" "NOT WHOLE: page 2 of repos/x/things?state=all could not be read"
check "a longer list with no count is read until two readings agree" \
    "$(every 'numbered(*many), numbered(200), numbered(300, *many[:99]), numbered(100, 200), numbered(300, *many[:99]), numbered(100, 200)'):$(asked)" "102 5550:6"
check "a list longer than GitHub gives out is refused at its first page" \
    "$(every 'counted(1001, *many)' 'most=1000'):$(asked)" \
    "NOT WHOLE: GitHub lists at most 1000 of repos/x/things?state=all and counted 1001:1"
check "an answer that is not a list is refused" \
    "$(every '"<html>"' | sed 's/ of .*//')/$(every '{"message": "nope"}' | sed 's/ of .*//')" \
    "NOT WHOLE: page 1/NOT WHOLE: page 1"
check "a row with nothing to tell it from the others by is refused" \
    "$(every '[{"name": "x"}]')" "NOT WHOLE: a row of repos/x/things?state=all has no id"
harness_clock_set "$CLOCK" 1000
check "the whole time a run has is kept to, page after page" \
    "$(OVATION_CLOCK="$CLOCK" OVATION_GITHUB_UNTIL=900 every 'counted(1, 1)' | grep -c 'was not asked')" "1"

python3 -c 'import json, sys
json.dump([{"total": 2, "others": [1], "things": [{"sha": "aa", "said": {"words": "one\ntwo"}}, {"sha": "bb", "said": {"words": ""}}]}], open(sys.argv[1], "w"))' "$WORK/pages/plan.json"
listed() { rm -f "$WORK/pages/asked"; PAGES="$WORK/pages" OVATION_GH="$WORK/pages/gh" through_shell "$1"; }
check "a shell script reads a list as one line a row, its words encoded where asked" \
    "$(listed 'every_from_github repos/x/things --in things --id sha --count total sha said.words:base64; echo "status $?"' | tr '\t\n' '=|')" \
    "aa=b25lCnR3bw==|bb=|status 0|"
echo '[{"total_count": 9, "things": [{"id": 1, "name": "x"}]}]' > "$WORK/pages/plan.json"
check "and is given nothing but a code of its own when the list is not whole" \
    "$(listed 'every_from_github repos/x/things name; echo "status $?"' | sed 's/ GitHub counted.*//' | tr '\n' '|')" \
    "NOT READ WHOLE:|status 65|"

harness_end
