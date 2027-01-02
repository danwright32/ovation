#!/usr/bin/env python3
''''exec python3 "$0" "$@" #'''
__doc__ = """Refuse a change that puts back what every session here loads and never uses (ovation#739)."""

import glob
import json
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from repo_root import ROOT  # noqa: E402

LIMIT = 2000
CHARACTERS_IN_100_TOKENS = 278
PLUGIN = "cloudflare@cloudflare"
IMPORT = re.compile(r"(?:^|(?<=\s))@(?:~/|\.{0,2}/)?[\w.-]+(?:/[\w.-]+)*")
FENCED = re.compile(r"^(```|~~~).*?^\1", re.MULTILINE | re.DOTALL)
SPAN = re.compile(r"`[^`\n]*`")


def tokens_in(characters):
    return -(-characters * 100 // CHARACTERS_IN_100_TOKENS)


def blanked(found):
    return "\n" * found.group().count("\n")


def switched(holder, key):
    if not isinstance(holder, dict) or key not in holder:
        return f"{key} is missing"
    return None if holder[key] is False else f"{key} is not false"


def settings_faults():
    try:
        with open(os.path.join(ROOT, ".claude", "settings.json"), encoding="utf-8") as file:
            settings = json.load(file)
    except (OSError, ValueError) as error:
        return [f".claude/settings.json could not be read: {error}"]
    plugins = settings.get("enabledPlugins") if isinstance(settings, dict) else None
    said = (switched(settings, "enableArtifact"), switched(plugins, PLUGIN))
    return [f".claude/settings.json: {fault}, so every session here loads it" for fault in said if fault]


def rules_faults():
    if not os.path.isfile(os.path.join(ROOT, "CLAUDE.md")):
        return ["CLAUDE.md is not here, so its size was not measured"], 0
    rules = glob.glob(os.path.join(ROOT, ".claude", "rules", "**", "*.md"), recursive=True)
    always = [os.path.join(ROOT, name) for name in ("CLAUDE.md", ".claude/CLAUDE.md")]
    faults, sizes = [], []
    for path in [p for p in always if os.path.isfile(p)] + sorted(rules):
        with open(path, encoding="utf-8") as file:
            text = file.read()
        name = os.path.relpath(path, ROOT)
        sizes.append((name, len(text)))
        read = SPAN.sub("", FENCED.sub(blanked, text))
        for found in IMPORT.finditer(read):
            line = read.count("\n", 0, found.start()) + 1
            faults.append(f"{name}:{line} imports a file, which every session then loads whole: name it in backticks")
    tokens = tokens_in(sum(size for _, size in sizes))
    if tokens > LIMIT:
        each = ", ".join(f"{name}: {tokens_in(size)}" for name, size in sizes)
        faults.append(
            f"the rules every session loads are {tokens} tokens, over the {LIMIT} allowed ({each}). "
            "Move steps and history to docs/ and leave the rule with the file's name")
    return faults, tokens


def main():
    faults, tokens = rules_faults()
    faults = settings_faults() + faults
    for fault in faults:
        print(f"REFUSED: {fault}.")
    if faults:
        return 1
    print(f"OK: the unused tools are off, and the rules take {tokens} of {LIMIT} tokens.")
    return 0


# An error nobody named is not this check's finding: it answers 4, which the
# push gate reads as could not measure, never python's own 1 (ovation#1294).
if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        at = error.__traceback__
        while at.tb_next is not None:
            at = at.tb_next
        print("CHECK FAULT: this check stopped on an error it did not expect: %s, at line %d of %s."
              % (type(error).__name__, at.tb_lineno,
                 os.path.basename(at.tb_frame.f_code.co_filename)))
        print("    Nothing was decided, and a check that stopped is not a pass. Only the kind of")
        print("    error is said: its own words can quote what was being read.")
        sys.exit(4)
