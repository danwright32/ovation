#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "GitHub asks tests" 90

TARGET="scripts/check-github-asks.sh"
require_target "$TARGET"
harness_temp_dir WORK

TREE="$WORK/tree"
stage() {
    rm -rf "$TREE"; mkdir -p "$TREE/scripts/lib" "$TREE/.github/workflows"
    printf '#!/bin/bash\nask_github api user\n' > "$TREE/scripts/clean.sh"
    printf '%s\n' "$2" > "$TREE/$1"
}
run_check() { OVATION_REPO_ROOT="$TREE" "./$TARGET" 2>&1; }
judge() {
    local out status
    stage "$1" "$2"
    out="$(run_check)"; status=$?
    case "$status:$(grep -cF "    $1:" <<< "$out")" in
        1:[1-9]*) echo refused ;;
        0:0) echo passed ;;
        *) echo "exit $status: $out" ;;
    esac
}
shell() { judge scripts/staged.sh "$1"; }
python() { judge scripts/staged.py "$1"; }
workflow() { judge .github/workflows/staged.yml "$1"; }

check "gh run straight from a shell script is refused" "$(shell 'gh api user')" "refused"
check "and inside a substitution inside quotes" "$(shell 'x="$(gh run view 1)"')" "refused"
check "and after an if, a not and a variable set for it" "$(shell 'if ! GH_TOKEN=x gh pr view 7; then :; fi')" "refused"
check "and by its full path" "$(shell '/opt/homebrew/bin/gh api user')" "refused"
check "and behind a wrapper that runs what it is given" "$(shell 'retry 3 gh api user')" "refused"
check "and in a string handed to another shell" "$(shell "bash -c 'gh api user'")" "refused"
check "and in a case branch" "$(shell $'case "$A" in\n  a) gh api user ;;\nesac')" "refused"
check "and in a function body" "$(shell 'ask() { gh api "$A"; }')" "refused"
check "and on the far side of a pipe" "$(shell 'echo 1 | xargs gh run view')" "refused"
check "and kept in a variable to be run later" "$(shell 'GH=gh')" "refused"
check "and as what a variable falls back to" "$(shell 'GH="${OTHER:-gh}"')" "refused"
check "a stand-in for gh read outside the shared part is refused" "$(shell '"${OVATION_GH}" api user')" "refused"
check "git asking origin for its branches is refused" "$(shell 'git -C "$R" -c a=b ls-remote origin')" "refused"
check "and git fetching, through the cleaned git as well" "$(shell 'clean_git -C "$R" fetch origin main')" "refused"
check "and git behind env, with a variable set for it" "$(shell 'env GIT_TERMINAL_PROMPT=0 git fetch origin')" "refused"
check "and behind env that takes one away" "$(shell 'env -u GIT_DIR git ls-remote origin')" "refused"
LIMIT=timeout
check "and behind a time limit of the script's own" "$(shell "$LIMIT 5 git clone origin")" "refused"
check "and behind xargs, with an option of git's before the word" "$(shell 'echo main | xargs git -C "$R" push origin')" "refused"
check "but git behind a wrapper that stays on this Mac passes" "$(shell 'env -u GIT_DIR git -C "$R" log origin/main')" "passed"
check "and so does a word that only names git in a message" "$(shell 'git commit -m "fetch the list"')" "passed"
check "curl is refused" "$(shell 'x="$(curl -sS https://example.com)"')" "refused"
check "and wget" "$(shell 'wget https://example.com')" "refused"
check "and curl behind env, with a variable set for it" "$(shell 'env A=1 curl -sS https://example.com')" "refused"
check "and wget behind a time limit of the script's own" "$(shell "$LIMIT 5 wget https://example.com")" "refused"
check "and curl as the last word of a command" "$(shell 'printf "%s" "$URL" | xargs curl')" "refused"
check "a list asked for page by page outside the shared part is refused" \
    "$(shell 'ask_github api "repos/o/r/pulls/7?page=2"')" "refused"
check "and one gh pages by itself" "$(shell 'ask_github api --paginate repos/o/r/pulls/7')" "refused"
check "a list asked for as if it were one thing is refused" \
    "$(shell 'ask_github api "repos/${R}/actions/runs/${ID}/jobs" --jq .jobs')" "refused"
check "and with a query on the end of it" "$(shell 'ask_github api "repos/o/r/actions/runs?created=x"')" "refused"
check "a gh list that names no limit is refused" "$(shell 'ask_github issue list --state open')" "refused"
check "gh run from Python inside a shell script is refused" \
    "$(shell $'python3 - <<\'PY\'\nimport subprocess\nsubprocess.run(["gh", "api", "user"])\nPY')" "refused"

check "the shared way passes" "$(shell 'ask_github api "repos/o/r/commits/main"')" "passed"
check "and git and curl through it" \
    "$(shell $'ask_github_by git ls-remote origin\nask_github_by curl -sS https://example.com')" "passed"
check "and a list read whole" "$(shell 'every_from_github "repos/o/r/actions/runs/1/jobs" name')" "passed"
check "and a gh list with a limit" "$(shell $'ask_github issue list --state open \\\n    --limit 5')" "passed"
check "advice that is printed passes" "$(shell 'echo "Re-enable it: gh workflow enable x"')" "passed"
check "and advice printed with its words apart" "$(shell 'echo gh api user')" "passed"
check "and a comment" "$(shell $'# gh api user\ntrue # gh api user')" "passed"
check "and text handed to something else to read" "$(shell $'cat <<EOF\ngh api user\nEOF')" "passed"
check "but a substitution in that text is refused" "$(shell $'cat <<EOF\n$(gh api user)\nEOF')" "refused"
check "git that stays on this Mac passes" "$(shell $'git -C "$R" log origin/main\ngit for-each-ref')" "passed"
check "asking whether gh is installed passes" "$(shell 'command -v gh')" "passed"
check "a word that only ends in gh passes" "$(shell $'high=1\nenough api\n')" "passed"
check "a case pattern named for it passes" "$(shell $'case "$A" in\n  gh) echo api ;;\nesac')" "passed"
check "an apostrophe inside a quoted expansion opens nothing" \
    "$(shell $'x="${1:-it\'s here}"\ngh api user')" "refused"
check "a case that ends in a pipe hides nothing after it" \
    "$(shell $'case "$A" in a) true ;; esac | cat\ngh api user | cat')" "refused"
check "and nor does one that ends inside a substitution" \
    "$(shell $'x="$(case "$A" in a) echo 1 ;; esac)"\ngh api user')" "refused"
check "and nor does one whose output goes to a file" \
    "$(shell $'case "$A" in a) true ;; esac > "$F" | gh api user')" "refused"
check "and one that throws its errors away inside a substitution can still be read" \
    "$(shell $'x="$(case "$A" in a) echo 1 ;; esac 2>/dev/null)"')" "passed"
check "and a case like that which asks nothing passes" \
    "$(shell $'case "$A" in a) true ;; esac | cat\nx="$(case "$A" in a) echo 1 ;; esac)"')" "passed"
check "a question inside a sum is refused" "$(shell 'n=$(( $(gh api user) + 1 ))')" "refused"
check "and inside a sum that is a command" "$(shell '(( n = $(gh api user) ))')" "refused"
check "and what follows a sum with brackets of its own is still read" \
    "$(shell $'n=$(( (a + (b)) * 2 ))\ngh api user')" "refused"
check "what follows a sum and a length is still read" \
    "$(shell $'n=$((1 + ${#a[@]}))\nm="${b//$\'\\n\'/ }"\ngh api user')" "refused"

check "gh in a Python command is refused" "$(python 'subprocess.run(["gh", "api", "user"])')" "refused"
check "and written as one line" "$(python 'subprocess.run("gh api user", shell=True)')" "refused"
check "and kept as a default" "$(python 'COMMAND = os.environ.get("X") or "gh issue list --limit 5"')" "refused"
check "and a stand-in for it read outside the shared part" "$(python 'GH = os.environ.get("OVATION_GH")')" "refused"
check "git asking origin is refused" "$(python 'subprocess.run(["git", "-C", root, "fetch", "origin"])')" "refused"
check "and through a helper named for git" "$(python 'git("ls-remote", "origin")')" "refused"
check "curl is refused in Python" "$(python 'subprocess.run(["curl", url])')" "refused"
check "opening a GitHub address is refused" \
    "$(python 'urllib.request.urlopen("https://api.github.com/user")')" "refused"
check "a list read as if it were one thing is refused in Python" \
    "$(python 'ask_github.answer(["api", "repos/%s/actions/runs/%d/jobs" % (R, n)])')" "refused"
check "and one read a page at a time" "$(python 'gh("repos/%s/pulls/7?page=%d" % (R, n))')" "refused"
check "and a gh list with no limit" "$(python 'ask_github.answer(["pr", "list", "--json", "number"])')" "refused"
check "the shared way passes in Python" \
    "$(python $'ask_github.every("repos/%s/actions/runs/%d/jobs" % (R, n))\nask_github.ask(["ls-remote", "origin"], program="git")\nask_github.answer(["pr", "list"] + more + ["--limit", "5"])')" "passed"
check "and a docstring and advice" "$(python $'"""gh api user"""\nprint("gh api user")')" "passed"
check "and a page that is not GitHub's" "$(python 'urllib.request.urlopen("https://example.com")')" "passed"
check "a Python script under a shell name is read as Python" \
    "$(shell $'#!/usr/bin/env python3\nsubprocess.run(["gh", "api", "user"])')" "refused"

check "and one that starts itself under Python with no first line naming it" \
    "$(shell $'\'\'\'\'exec python3 "$0" "$@" #\'\'\'\nsubprocess.run(["gh", "api", "user"])')" "refused"

check "gh in a workflow step is refused" "$(workflow $'jobs:\n  a:\n    steps:\n      - run: gh api user')" "refused"
check "and in a longer one" \
    "$(workflow $'jobs:\n  a:\n    steps:\n      - name: gh api user\n        run: |\n          set -e\n          gh api user')" "refused"
check "a step that runs a script passes" \
    "$(workflow $'jobs:\n  a:\n    steps:\n      - name: gh api user\n        run: bash scripts/clean.sh\n        env:\n          GH_TOKEN: x')" "passed"
check "a step that is GitHub's own script runner is refused" \
    "$(workflow $'jobs:\n  a:\n    steps:\n      - uses: actions/github-script@v7')" "refused"

stage scripts/staged.sh $'true\n\ngh api user'
check "the refusal names the line and the shared way" \
    "$(run_check | grep -cE '^    scripts/staged.sh:3: .*ask_github')" "1"
stage scripts/test-staged.sh 'gh api user'
check_exit "a suite's stand-ins are left out" 0 run_check
stage scripts/.DS_Store x
printf '\000\000\377\376Bud1' > "$TREE/scripts/.DS_Store"
cp "$TREE/scripts/.DS_Store" "$TREE/.github/.DS_Store"
check_exit "the file Finder leaves in a folder is no script, and refuses no push" 0 run_check
check "a program with no ending on its name is still read" "$(judge scripts/hook $'#!/bin/bash\ngh api user')" "refused"
stage scripts/hook x
printf '#!/bin/bash\n\377\376\ngh api user\n' > "$TREE/scripts/hook"
check_exit "and one of those that cannot be read is not a pass" 4 run_check
stage scripts/staged.py 'def ('
check "a script that cannot be parsed is not a pass" \
    "$(OUT="$(run_check)"; echo "$?:$(grep -c '^CANNOT MEASURE: scripts/staged.py' <<< "$OUT")")" "4:1"
stage scripts/staged.sh $'say $\'never closed\ngh api user'
check_exit "nor is a shell script with a quote that never closes, which would hide what follows it" 4 run_check
stage scripts/staged.sh $'say ${A\ngh api user'
check_exit "nor one with a variable's brace that never closes" 4 run_check
stage scripts/staged.py 'def ('
printf 'gh api user\n' > "$TREE/scripts/straight.sh"
OUT="$(run_check)"; ST=$?
check "and one that cannot be parsed does not hide another that asks GitHub straight" \
    "$ST:$(grep -c '^    scripts/straight.sh:1:' <<< "$OUT"):$(grep -c '^CANNOT MEASURE: scripts/staged.py' <<< "$OUT")" "1:1:1" "$OUT"
rm -rf "$TREE"; mkdir -p "$TREE"
check_exit "a tree with nothing to read is not a pass" 4 run_check

OUT="$("./$TARGET" 2>&1)"; ST=$?
check "every script and workflow here asks GitHub the shared way" "$ST" "0" "$OUT"

rm -rf "$TREE"; mkdir -p "$TREE"; cp -R scripts "$TREE/"
PLANTED="$(python3 - "$TREE/scripts" <<'PY'
import os, sys
count = 0
for where, _, names in os.walk(sys.argv[1]):
    for name in names:
        path = os.path.join(where, name)
        if name.startswith("test-") or name in ("ask-github.sh", "check-github-asks.sh") or not name.endswith(".sh"):
            continue
        with open(path, "r+", encoding="utf-8") as handle:
            if "python" in handle.readline():
                continue
            handle.seek(0, os.SEEK_END)
            handle.write("\ngh api user\n")
        count += 1
print(count)
PY
)"
check "a straight question at the end of any shell script here is seen" \
    "$(run_check | grep -c ': gh is asked straight')" "$PLANTED"

gate_lines() { grep -cE '^gate_check check-github-asks\.sh "' "$1"; }
check "the push gate runs the check, once" "$(gate_lines scripts/git-hooks/pre-push)" "1"
grep -v '^gate_check check-github-asks' scripts/git-hooks/pre-push > "$WORK/gate-without-it"
check "and a gate without it is seen to be without it" "$(gate_lines "$WORK/gate-without-it")" "0"


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
