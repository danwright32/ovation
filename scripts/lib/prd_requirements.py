"""The PRD's numbered requirements: each labelled line under a numbered section, with what it says."""
import re

SECTION = re.compile(r'^##\s+(\d+)\.')
LABEL = re.compile(r'^(\d+[a-z]*\d*)\.\s')
TOKEN = r'(?:(\d+)\.)?(\d+[a-z]*\d*)'
BARE_SECTION = "5"


def declared(text):
    """(section, label, line number, the line after its label) for every requirement, in the PRD's order."""
    found = []
    section = None
    for number, line in enumerate(text.split("\n"), 1):
        heading = SECTION.match(line)
        if heading:
            section = heading.group(1)
            continue
        label = LABEL.match(line)
        if label and section is not None:
            found.append((section, label.group(1), number, line[label.end():].strip()))
    return found


def named(token):
    """The (section, label) a number written `5.14a` or `14a` names, or None where it is neither."""
    whole = re.fullmatch(TOKEN, token.strip())
    return (whole.group(1) or BARE_SECTION, whole.group(2)) if whole else None
