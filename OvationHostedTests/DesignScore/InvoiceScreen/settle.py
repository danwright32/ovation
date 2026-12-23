#!/usr/bin/env python3
"""Write a settled design that shows the invoice screen, from its settled.json.

    python3 OvationHostedTests/DesignScore/InvoiceScreen/settle.py <settled.json> <out.html>

The design rounds skill's make-settled.py takes one builder and one stylesheet. This hands it
the design's spec with docs/design/rules/hours-figure.js, drawing.js and drawing.css ahead of
the design's own builder and styles, in a copy of the spec's folder, so every such design is
drawn by the one drawing and its own files hold only what is its own (ovation#1178). The
result is copied into docs/design/settled/ with a cp alone, as any settled design is.
scripts/check-settled-designs.sh refuses a settled design made any other way.

Exit: make-settled.py's own, or 1 with nothing written where the spec cannot be read or its
builder does not draw with InvoiceDrawing.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
DRAWING = os.environ.get("OVATION_INVOICE_DRAWING") or os.path.join(HERE, "drawing.js")
STYLES = os.environ.get("OVATION_INVOICE_DRAWING_STYLES") or os.path.join(HERE, "drawing.css")
RULES = (os.environ.get("OVATION_INVOICE_DRAWING_RULES")
         or os.path.join(REPO, "docs", "design", "rules", "hours-figure.js")).split(os.pathsep)
SKILL = os.environ.get("OVATION_DESIGN_ROUNDS") or os.path.join(
    os.path.expanduser("~"), ".claude", "skills", "design-rounds")
DRAWING_NAME = "InvoiceDrawing"


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def refuse(why):
    print("settle.py: %s. Nothing was written." % why)
    return 1


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip())
        return 1
    spec_path, out = os.path.abspath(argv[1]), os.path.abspath(argv[2])
    try:
        spec = json.loads(read(spec_path))
        builder_name, styles_name = spec["builder"], spec.get("styles")
        builder = read(os.path.join(os.path.dirname(spec_path), builder_name))
        shared = [read(path) for path in RULES + [DRAWING]]
        shared_styles = read(STYLES)
    except (OSError, ValueError, KeyError, TypeError) as error:
        return refuse("could not read the spec, its builder, the drawing or a rule it reads (%s)" % error)
    if DRAWING_NAME not in builder:
        return refuse("%s does not draw with %s, so it is not a design of the invoice screen; "
                      "write it with make-settled.py itself" % (builder_name, DRAWING_NAME))
    try:
        own_styles = read(os.path.join(os.path.dirname(spec_path), styles_name)) if styles_name else ""
    except OSError as error:
        return refuse("could not read the design's own styles (%s)" % error)

    work = tempfile.mkdtemp(prefix="ovation-settle-")
    try:
        folder = os.path.join(work, os.path.basename(os.path.dirname(spec_path)))
        shutil.copytree(os.path.dirname(spec_path), folder)
        with open(os.path.join(folder, builder_name), "w", encoding="utf-8") as handle:
            handle.write("".join(shared) + builder)
        spec["styles"] = styles_name or "invoice-drawing.css"
        with open(os.path.join(folder, spec["styles"]), "w", encoding="utf-8") as handle:
            handle.write(shared_styles + own_styles)
        with open(os.path.join(folder, os.path.basename(spec_path)), "w", encoding="utf-8") as handle:
            json.dump(spec, handle)
        return subprocess.run([sys.executable, os.path.join(SKILL, "make-settled.py"),
                               os.path.join(folder, os.path.basename(spec_path)), out]).returncode
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
