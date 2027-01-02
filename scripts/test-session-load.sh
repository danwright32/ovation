#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "session load tests" 26

TARGET="scripts/check-session-load.sh"
require_target "$TARGET"
harness_temp_dir WORK

GOOD='{"enableArtifact": false, "enabledPlugins": {"cloudflare@cloudflare": false}}'

stage() {
    local root="$WORK/$1"
    rm -rf "$root"
    mkdir -p "$root/.claude"
    printf '%s\n' "${2-$GOOD}" > "$root/.claude/settings.json"
    printf '# Rules\n\nWrite to someone@example.com. See `@docs/only-named.md`.\n' > "$root/CLAUDE.md"
    printf '%s' "$root"
}
scan() { OVATION_REPO_ROOT="$1" "./$TARGET" 2>&1; }
refuses() {
    local out st
    out="$(scan "$2")"; st=$?
    check "$1" "$st:$(grep -c -F -- "$3" <<< "$out")" "1:1" "$out"
}
letters() { python3 -c "print('x' * $1)"; }

ROOT="$(stage clean)"
OUT="$(scan "$ROOT")"; ST=$?
check "both settings off and short rules pass" "$ST" "0" "$OUT"
check "and it says how much of the limit the rules take" "$(grep -c '^OK: .* of 2000 tokens' <<< "$OUT")" "1" "$OUT"

OUT="$(OVATION_REPO_ROOT="$PWD" "./$TARGET" 2>&1)"; ST=$?
check "this repository passes" "$ST" "0" "$OUT"

refuses "the page tool switched on is refused" \
    "$(stage page '{"enableArtifact": true, "enabledPlugins": {"cloudflare@cloudflare": false}}')" "enableArtifact is not false"
refuses "the page tool left out is refused" \
    "$(stage nopage '{"enabledPlugins": {"cloudflare@cloudflare": false}}')" "enableArtifact is missing"
refuses "a zero is not a false" \
    "$(stage zero '{"enableArtifact": 0, "enabledPlugins": {"cloudflare@cloudflare": false}}')" "enableArtifact is not false"
refuses "the plugin switched on is refused" \
    "$(stage plugin '{"enableArtifact": false, "enabledPlugins": {"cloudflare@cloudflare": true}}')" "cloudflare@cloudflare is not false"
refuses "the plugin under another spelling is refused" \
    "$(stage spelled '{"enableArtifact": false, "enabledPlugins": {"cloudflare": false}}')" "cloudflare@cloudflare is missing"
refuses "a plugin list of the wrong shape is refused" \
    "$(stage shape '{"enableArtifact": false, "enabledPlugins": []}')" "cloudflare@cloudflare is missing"

ROOT="$(stage broken '{"enableArtifact": false,')"
OUT="$(scan "$ROOT")"; ST=$?
check "settings nobody can read are refused, since Claude Code then uses none of them" \
    "$ST:$(grep -c 'settings.json could not be read' <<< "$OUT")" "1:1" "$OUT"
ROOT="$(stage gone)"; rm "$ROOT/.claude/settings.json"
refuses "no settings file is refused" "$ROOT" "settings.json could not be read"

ROOT="$(stage edge)"; printf '%s' "$(letters 5560)" > "$ROOT/CLAUDE.md"
OUT="$(scan "$ROOT")"; ST=$?
check "rules of exactly the limit pass" "$ST" "0" "$OUT"
printf '%s' "$(letters 5561)" > "$ROOT/CLAUDE.md"
refuses "one character over the limit is refused" "$ROOT" "2001 tokens, over the 2000"
refuses "and each file is named with its size" "$ROOT" "CLAUDE.md: 2001"

ROOT="$(stage beside)"; mkdir -p "$ROOT/.claude/rules/deep"
letters 3000 > "$ROOT/.claude/rules/deep/more.md"; letters 3000 > "$ROOT/.claude/CLAUDE.md"
refuses "text moved to a file Claude Code loads by itself still counts" "$ROOT" "over the 2000"
refuses "and that file is named" "$ROOT" ".claude/rules/deep/more.md"
refuses "and so is the other" "$ROOT" ".claude/CLAUDE.md"

ROOT="$(stage import)"; printf '# Rules\n\n```\n@docs/quoted.md\n```\n\n@docs/more.md\n' > "$ROOT/CLAUDE.md"
refuses "a file pulled in by an import is refused by its line" "$ROOT" "CLAUDE.md:7 imports a file"
ROOT="$(stage inline)"; printf '# Rules\n\nThe rest is in @docs/more.md too.\n' > "$ROOT/CLAUDE.md"
refuses "an import inside a sentence is refused" "$ROOT" "CLAUDE.md:3 imports a file"
ROOT="$(stage fenced)"; printf '# Rules\n\n```\n@docs/more.md\n```\n' > "$ROOT/CLAUDE.md"
OUT="$(scan "$ROOT")"; ST=$?
check "one inside a code block is not an import" "$ST" "0" "$OUT"

ROOT="$(stage norules)"; rm "$ROOT/CLAUDE.md"
OUT="$(scan "$ROOT")"; ST=$?
check "no rules file is a fault and not a small one" "$ST:$(grep -c 'CLAUDE.md is not here' <<< "$OUT")" "1:1" "$OUT"

check "the rules name the design score document they no longer hold" \
    "$(grep -c 'docs/design-score.md' CLAUDE.md):$([ -s docs/design-score.md ] && echo here || echo gone)" "1:here"

gate_lines() { grep -cE '^gate_check check-session-load\.sh "' "$1"; }
check "the push gate runs the check, once" "$(gate_lines scripts/git-hooks/pre-push)" "1"
grep -v '^gate_check check-session-load' scripts/git-hooks/pre-push > "$WORK/gate-without-it"
check "and a gate without it is seen to be without it" "$(gate_lines "$WORK/gate-without-it")" "0"

# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
