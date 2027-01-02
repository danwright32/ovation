import json
import os
import re

import prd_requirements

SOURCE = re.compile(r'\s*\((?:[^()]|\([^()]*\))*\)')
NAMES_A_SOURCE = re.compile(r'ovation#\d+|Dan, \d{4}-\d{2}-\d{2}')
HEADING = re.compile(r'\*\*.+?\*\*')
LISTED = "scripts/settled-requirement-differences.tsv"


def said(text):
    kept = SOURCE.sub(lambda group: "" if NAMES_A_SOURCE.search(group.group(0)) else group.group(0), text)
    return " ".join(kept.replace("**", "").split())


def readings(requirement):
    whole = requirement.strip()
    heading = HEADING.match(whole)
    return {said(whole)} | ({said(whole[heading.end():]).lstrip(" .")} if heading else set())


def copies(page, find_blocks):
    with open(page, encoding="utf-8") as handle:
        blocks = find_blocks(handle.read(), ("decision-map",)).get("decision-map") or []
    found = []
    for block in blocks:
        try:
            listed = json.loads(block).get("requirements") or []
        except (ValueError, AttributeError):
            continue
        found.extend((str(each.get("number", "")).strip(), each.get("text"))
                     for each in listed if isinstance(each, dict) and isinstance(each.get("text"), str))
    return found


def known_differences(path):
    known = {}
    if not os.path.isfile(path):
        return known
    with open(path, encoding="utf-8") as handle:
        for number, line in enumerate(handle, 1):
            cells = line.rstrip("\n").split("\t")
            if line.startswith("#") or not line.strip() or len(cells) < 2:
                continue
            known[(cells[0].strip(), cells[1].strip())] = number
    return known


def judge(pages, prd_path, known_path, find_blocks):
    copied = {name: copies(path, find_blocks) for name, path in pages}
    held = {}
    if any(copied.values()):
        with open(prd_path, encoding="utf-8") as handle:
            for section, label, _, text in prd_requirements.declared(handle.read()):
                held.setdefault((section, label), text)
    known = known_differences(known_path)
    refused, printed, differing = [], [], set()
    for name, _ in pages:
        for number, text in copied[name]:
            key = prd_requirements.named(number)
            if key is None or key not in held:
                reason, detail = "the PRD holds no requirement %s, which its decision map copies" % number, []
            elif said(text) not in readings(held[key]):
                reason = "its copy of requirement %s differs from the PRD" % number
                detail = ["the design says: %s" % " ".join(text.split()),
                          "the PRD says:    %s" % " ".join(held[key].split())]
            else:
                continue
            differing.add((name, number))
            if (name, number) in known:
                printed.append("KNOWN DIFFERENCE: %s: %s" % (name, reason))
            else:
                refused.append((name, reason, detail))
    for (name, number), line in sorted(known.items(), key=lambda entry: entry[1]):
        if (name, number) in differing:
            continue
        if any(number == copy for copy, _ in copied.get(name, [])):
            refused.append((name, "its copy of requirement %s no longer differs from the PRD, so take its "
                                  "line out of %s (line %d)" % (number, LISTED, line), []))
        else:
            refused.append((name, "requirement %s is on the list of known differences and this design "
                                  "copies no such requirement, or is not here, so take its line out of "
                                  "%s (line %d)" % (number, LISTED, line), []))
    return refused, printed
