import re

SECTION = re.compile(r'^##\s+(\d+)\.')
LABEL = re.compile(r'^(\d+[a-z]*\d*)\.\s')
TOKEN = r'(?:(\d+)\.)?(\d+[a-z]*\d*)'
BARE_SECTION = "5"


def declared(text):
    found = []
    section = None
    wraps = False
    for number, line in enumerate(text.split("\n"), 1):
        heading = SECTION.match(line)
        if heading:
            section = heading.group(1)
            wraps = False
            continue
        label = LABEL.match(line)
        if label and section is not None:
            found.append((section, label.group(1), number, line[label.end():].strip()))
            wraps = True
        elif wraps and line.strip() and not line.startswith("#"):
            section_of, number_of, first, said = found[-1]
            found[-1] = (section_of, number_of, first, said + " " + line.strip())
        else:
            wraps = False
    return found


def named(token):
    whole = re.fullmatch(TOKEN, token.strip())
    return (whole.group(1) or BARE_SECTION, whole.group(2)) if whole else None
