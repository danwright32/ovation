#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "rendering suites judge the committed design record" 9
. "$(dirname "$0")/lib/judge-committed.sh"

require_target "docs/design"
harness_require_browser \
    "no headless browser, so the rendering suites cannot judge anything and neither can this" \
    "npx playwright install chromium, or set OVATION_HEADLESS_BROWSER" \
    env -u OVATION_DESIGN_ROOT python3 scripts/check-design-window-top.sh docs/design/invoice-pdf.html
harness_temp_dir WORK

T="$WORK/draws"; copy_tree "$T"
check "the draws suite's damage is in its copy" \
    "$(damage "$T" invoice-pdf.html 's|<body>|<body><script>console.error("damaged in a copy");</script>|' 'damaged in a copy')" "1"
check "the draws suite goes red on the committed record when a committed file logs an error" \
    "$(judged "$T" test-design-draws.sh)" "1:yes"

T="$WORK/invoice"; copy_tree "$T"
check "the invoice suite's damage is in its copy" \
    "$(damage "$T" invoice.html 's|\.invsum\.hasout \.sline\.totline|.invsum.neverset .sline.totline|g' 'invsum.neverset')" "2"
check "the invoice suite goes red on the committed file when its totals draw at one weight" \
    "$(judged "$T" test-invoice-screen-draws.sh)" "1:yes"

T="$WORK/clients"; copy_tree "$T"
check "the clients suite's damage is in its copy" \
    "$(damage "$T" clients.html 's/      fillRow(n, byName\[n.dataset.client\]);//' 'fillRow(n, byName')" "0"
check "the clients suite goes red on the committed file when its repaint stops redrawing rows" \
    "$(judged "$T" test-clients-screen-draws.sh)" "1:yes"

T="$WORK/undamaged"; copy_tree "$T"
check "an undamaged copy passes the token suite, so a red above is the damage" \
    "$(judged "$T" test-design-tokens-resolve.sh)" "0:no"
check "and it passes the window ceiling suite" \
    "$(judged "$T" test-design-window-top.sh)" "0:no"

cat > "$T/scripts/test-planted-fixtures-only.sh" <<'SUITE'
#!/bin/bash
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "a suite narrowed to planted fixtures" 1
check "a planted fixture passes" "0" "0"
harness_end
SUITE
damage "$T" invoice-pdf.html 's|<body>|<body><script>console.error("damaged in a copy");</script>|' 'damaged' > /dev/null
check "a suite narrowed to planted fixtures stays green over a damaged record, and is not counted as judging it" \
    "$(judged "$T" test-planted-fixtures-only.sh)" "0:no"

harness_end
