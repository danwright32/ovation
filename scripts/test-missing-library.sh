#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. scripts/lib/test-harness.sh
harness_begin "missing library tests" 13

HOOK="scripts/git-hooks/pre-push"
require_target "$HOOK"
harness_temp_dir WORK

cat > "$WORK/without.py" <<'PY'
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.join(os.getcwd(), "scripts", "lib"))
from suite_order import scripts_of

TREES = 3
READS_EVERY_WORD = "check-identity-leaks.sh"
CALL = re.compile(r"^gate_check +([a-z0-9-]+\.(?:sh|py)) .*$", re.M)
JUDGE = re.compile(r"^gate_check\(\) \{\n.*?^\}\n", re.M | re.S)


def copied(source, to, kept=("",)):
    listing = subprocess.run(["git", "-C", source, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                             capture_output=True, text=True, check=True).stdout
    for name in filter(None, listing.split("\0")):
        if os.path.isfile(os.path.join(source, name)) and name.startswith(tuple(kept)):
            os.makedirs(os.path.dirname(os.path.join(to, name)), exist_ok=True)
            shutil.copy2(os.path.join(source, name), os.path.join(to, name))
    who = ["-c", "user.name=suite", "-c", "user.email=suite@example.invalid", "-c", "commit.gpgsign=false"]
    for words in (["init", "-q", "-b", "main"], ["add", "-A"], [*who, "commit", "-q", "-m", "staged"],
                  ["clone", "-q", "--bare", to, to + "-remote.git"], ["remote", "add", "origin", to + "-remote.git"],
                  ["fetch", "-q", "origin"],
                  [*who, "commit", "-q", "--allow-empty", "-m", "pushed"]):
        subprocess.run(["git", "-C", to, *words], check=True, capture_output=True)


def loads(check, scripts):
    found, fresh = set(), {"scripts/" + check}
    while fresh:
        fresh = {library for library in scripts if library.startswith("scripts/lib/") and library not in found
                 and any(scripts[one].names(library) for one in fresh)}
        found |= fresh
    return sorted(found)


def pushed(tree, judge, line, gone=None):
    tree += "-small" if READS_EVERY_WORD in line else ""
    kept = {name: value for name, value in os.environ.items() if not name.startswith(("GIT_", "OVATION_"))}
    kept.update(PATH=os.path.join(os.path.dirname(tree), "bin") + os.pathsep + kept["PATH"],
                PYTHONDONTWRITEBYTECODE="1", REPO_ROOT=tree,
                HOME=os.path.join(os.path.dirname(tree), "home"))
    ends = subprocess.run(["git", "-C", tree, "rev-parse", "HEAD", "HEAD~1"], env=kept, capture_output=True, text=True,
                          check=True).stdout.split()
    kept.update(OVATION_PUSH_REMOTE="origin", OVATION_PUSH_LINES="refs/heads/main %s refs/heads/main %s" % tuple(ends))
    away = gone and os.path.join(tree, gone)
    if away:
        os.rename(away, away + ".gone")
    try:
        done = subprocess.run(["bash", "-c", 'UNMEASURED=""\n%s%s\nexit 0' % (judge, line)], cwd=tree, env=kept,
                              stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace")
    finally:
        if away:
            os.rename(away + ".gone", away)
    said = re.sub(r"[0-9]+", "", (done.stdout + done.stderr).replace(tree, ""))
    return done.returncode, said


def main():
    source, work = sys.argv[1:]
    with open(os.path.join(source, "scripts/git-hooks/pre-push"), encoding="utf-8") as handle:
        hook = handle.read()
    judge, lines = JUDGE.search(hook)[0], {m[1]: m[0] for m in CALL.finditer(hook)}
    scripts = scripts_of(source)
    pairs = [(check, library) for check in sorted(lines) for library in loads(check, scripts)]
    trees = [os.path.join(work, "tree-%d" % number) for number in range(TREES)]
    for tree in trees:
        os.makedirs(tree)
        copied(source, tree)
        os.makedirs(tree + "-small")
        copied(source, tree + "-small", ("scripts/lib/", "scripts/" + READS_EVERY_WORD, "docs/privacy-fingerprints.txt"))
    with ThreadPoolExecutor(TREES) as pool:
        def dealt(items, ask):
            shares = [items[number::TREES] for number in range(TREES)]
            answers = pool.map(lambda share: [ask(share[0], item) for item in share[1]], zip(trees, shares))
            return dict(pair for share in answers for pair in share)
        without = dealt(pairs, lambda tree, pair: (pair, pushed(tree, judge, lines[pair[0]], pair[1])))
        whole = dealt(sorted({check for check, _ in pairs}),
                      lambda tree, check: (check, pushed(tree, judge, lines[check])))
    for (check, library), (status, said) in sorted(without.items()):
        if whole[check][0]:
            verdict = "REFUSED WHOLE"
        elif status:
            verdict = "named" if "could not load" in said else "refused"
        else:
            verdict = "unused" if (status, said) == whole[check] else "LET THROUGH"
        print("%s\t%s\t%s" % (verdict, check, os.path.basename(library)))


main()
PY

mkdir -p "$WORK/bin" "$WORK/real" "$WORK/staged"
printf '#!/bin/bash\necho "gh answers nothing here" >&2\nexit 1\n' > "$WORK/bin/gh"
chmod +x "$WORK/bin/gh"
mkdir -p "$WORK/real/bin" "$WORK/staged/bin" "$WORK/real/home" "$WORK/staged/home"
cp "$WORK/bin/gh" "$WORK/real/bin/gh"
cp "$WORK/bin/gh" "$WORK/staged/bin/gh"

OUT="$(python3 "$WORK/without.py" "$PWD" "$WORK/real" 2>&1)"; ST=$?
rows() { printf '%s\n' "$OUT" | awk -F'\t' -v verdict="$1" '$1 == verdict'; }
check "every check the push runs is run without each shared file it may load" "$ST" "0" "$OUT"
check "a check that could not load a shared file never lets a push through" "$(rows 'LET THROUGH')" "" "$OUT"
check "and no fewer than twenty five such losses were refused, so the files were really taken away" \
    "$([ "$( { rows named; rows refused; } | grep -c .)" -ge 25 ] && echo enough || echo "too few")" "enough" "$OUT"
check "each check that loads through the shared loader is refused by what happened, without the loader too" \
    "$(rows named | awk -F'\t' '$3 == "require.sh" { print $2 }' | tr '\n' ' ')" \
    "check-ci-workflow.sh check-merged-with-main.sh check-ported-artifacts.sh check-push-closing-keywords.sh check-review-samples-absent.sh " \
    "$OUT"
check "with nothing taken away the same checks let the push through, so each refusal is the loss" "$(rows 'REFUSED WHOLE')" "" "$OUT"

mkdir -p "$WORK/alone/scripts" "$WORK/only-dirname"
ln -s "$(command -v dirname)" "$WORK/only-dirname/dirname"
ENDED=""
for script in $(grep -lE '^\. .*lib/require\.sh"' scripts/*.sh | grep -v '^scripts/test-'); do
    cp "$script" "$WORK/alone/scripts/"
    env -i PATH="$WORK/only-dirname" HOME="$WORK/real/home" /bin/bash "$WORK/alone/$script" > /dev/null 2>&1 < /dev/null
    ENDED="$ENDED$? ${script#scripts/}"$'\n'
done
check "every script that loads the shared loader ends with 70 when it is missing" \
    "$(printf '%s' "$ENDED" | grep -v '^70 ')" "" "$ENDED"
check "and the test runner, the Xcode picker and the launch check are among them" \
    "$(printf '%s' "$ENDED" | grep -cE '^70 (run-tests|select-xcode|smoke-launch)\.sh$')" "3" "$ENDED"

STAGED="$WORK/staged/source"
mkdir -p "$STAGED/scripts/git-hooks" "$STAGED/scripts/lib"
printf 'echo loaded\n' > "$STAGED/scripts/lib/one.sh"
printf '#!/bin/bash\n. scripts/lib/one.sh || exit 2\nexit 0\n' > "$STAGED/scripts/check-loose.sh"
printf '#!/bin/bash\nfalse && . scripts/lib/one.sh\necho fine\nexit 0\n' > "$STAGED/scripts/check-unused.sh"
printf '#!/bin/bash\n. scripts/lib/one.sh || exit 1\n[ -d "$HOME" ] && [ -z "$(ls -A "$HOME")" ]\n' > "$STAGED/scripts/check-at-home.sh"
chmod +x "$STAGED"/scripts/check-*.sh
{ sed -n '/^gate_check() {$/,/^}$/p' "$HOOK"
  printf 'gate_check check-loose.sh "loose." 2\ngate_check check-unused.sh "unused."\ngate_check check-at-home.sh "at home."\n'; } > "$STAGED/$HOOK"
git -C "$STAGED" init -q -b main
OUT="$(python3 "$WORK/without.py" "$STAGED" "$WORK/staged" 2>&1)"
check "a check that answers a missing file with could not be measured is caught" \
    "$(rows 'LET THROUGH')" "$(printf 'LET THROUGH\tcheck-loose.sh\tone.sh')" "$OUT"
check "and one that never needed the file is not accused" \
    "$(rows unused)" "$(printf 'unused\tcheck-unused.sh\tone.sh')" "$OUT"
check "and every check runs with an empty home folder, so none of them reads what the apps hold on this Mac" \
    "$(rows 'REFUSED WHOLE')" "" "$OUT"

GATE="$WORK/gate"
mkdir -p "$GATE/scripts/git-hooks"
git -C "$GATE" init -q -b main
runner_answers() { printf '#!/bin/bash\nexit %s\n' "$1" > "$GATE/scripts/run-tests.sh"; chmod +x "$GATE/scripts/run-tests.sh"; }
{ printf 'REPO_ROOT="%s"; SKIP_XCODE=1; UNMEASURED=""; TEST_COMMAND=""\n' "$GATE"
  sed -n '/^if \[ -n "${TEST_COMMAND}" \]; then$/,$p' "$HOOK"; } > "$GATE/judged.sh"
judged() { runner_answers "$1"; bash "$GATE/judged.sh" 2>&1; }
OUT="$(judged 70)"; ST=$?
check "a test runner that could not load a shared file refuses the push" "$ST" "1" "$OUT"
check "and the push says so rather than calling the tests red" \
    "$(grep -c 'could not load' <<< "$OUT"):$(grep -c 'RED' <<< "$OUT")" "1:0" "$OUT"
OUT="$(judged 1)"
check "a test that failed is still called red" "$(grep -c 'RED' <<< "$OUT")" "1" "$OUT"

harness_end
