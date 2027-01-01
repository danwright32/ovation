# Scoring a screen against its settled design

A screen settled with the design rounds skill is done when the build matches its settled
design at 100% on both halves (ovation#760; the skill's "Scoring the build against the settled
design" is the full reference). One command draws both sides and scores them:

    bash scripts/design-score.sh <screen> [--design <settled file>] [--pr <number>]

It exits with the score's own code: 0 matched, 1 not matched yet, 2 no score. With `--pr` it
posts the score on that pull request, which every pull request in a design milestone does. Its
header says what it runs in what order and why each stop is a 2.

- Settled designs live in `docs/design/settled/`, each committed exactly as make-settled.py
  wrote it. The checks for hand-drawn design pages do not read that folder;
  `scripts/check-settled-designs.sh`, in the push gate, refuses a broken seal, a failing decision
  map, a design that leaves its score nothing to check or holds a decision or exception the score
  cannot read (ovation#1195), a file that is not a settled design (ovation#928), or invoice PDF positions
  older than the page they were read from (ovation#1246), naming the command that reads them again. It reads the designs with the skill's tools
  copied verbatim into `vendor/design-rounds/`, so CI measures them too, and refuses while a copy
  differs from the skill's file, naming the `cp` that refreshes it. To change a settled design,
  run make-settled.py again and copy the result in; for a design that shows the invoice screen,
  run `InvoiceScreen/settle.py` in its place (next bullet).
- **The invoice screen has one drawing** (ovation#1178, ovation#1175):
  `OvationHostedTests/DesignScore/InvoiceScreen/drawing.js`, with `drawing.css`. A settled design
  that shows the invoice builds a model, calls `InvoiceDrawing.screen`, and draws only its own
  panel. Settle it with `python3 OvationHostedTests/DesignScore/InvoiceScreen/settle.py
  <its settled.json> <out.html>`, never make-settled.py directly, then copy it in with `cp`.
  The settled designs check refuses a design that draws any part of the invoice itself, and one
  not made from `drawing.js`, `drawing.css` and the hours rule exactly as they are now: settle.py
  seals the SHA-256 of each into the page, and a page whose record differs, or that has none, is
  refused until it is remade. Dan's decisions for the screen are cases in
  `InvoiceScreen/drawing.cases.js`, so change the drawing and its cases together, then remake
  every design the check names.
- Each screen needs its settled file (`docs/design/settled/<screen>.html` by default), its round's
  materials in `OvationHostedTests/DesignScore/<Screen>/` (the spec, builder, fixture and chrome
  picture, kept out of the test bundle by `project.yml`), and a hosted suite named
  `<Screen>DesignScoreTests` that draws each frame through `DesignScoreSpec`. The proof screen,
  `ProofDesignScoreTests`, is the worked example.
- A picture script (`chrome-picture.mjs`) hands the text the page gives for the window's corner to
  `ChromePicture/window-corner.mjs`, which returns whole pixels or throws, and never parses or
  defaults a figure itself: `scripts/check-picture-reads.sh`, in the push gate, refuses one that
  does (ovation#1192).
- `vendor/design-score/DesignScoreCapture.swift` is claude-config's file verbatim,
  and the runner refuses while it differs, naming the `cp` that refreshes it.
- The design side needs the shared Playwright, once per Mac:
  `bash ~/.claude/skills/design-rounds/score/install-playwright.sh`.
- Text does not match across engines: one line drawn by Chrome and by SwiftUI matched 96.9%
  (measured 2026-10-20), so the first real screen scored will meet that.
- A Match issue filed by hand carries the design score issue mark naming the design file; its
  form is at the top of `~/.claude/skills/design-rounds/score/score_github.py`.
