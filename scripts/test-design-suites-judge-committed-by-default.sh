#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "rendering suites judge the committed design record by default" 12
. "$(dirname "$0")/lib/judge-committed.sh"

require_target "docs/design"
harness_require_browser \
    "no headless browser, so the rendering suites cannot judge anything and neither can this" \
    "npx playwright install chromium, or set OVATION_HEADLESS_BROWSER" \
    env -u OVATION_DESIGN_ROOT python3 scripts/check-design-window-top.sh docs/design/invoice-pdf.html
harness_temp_dir WORK

T="$WORK/tokens"; copy_tree "$T"
check "the token suite's damage is in its copy" \
    "$(damage "$T" invoice-list.html 's|</style>|body { outline-color: var(--defined-nowhere-in-a-copy); }\n</style>|' 'defined-nowhere-in-a-copy')" "1"
check "the token suite goes red on the committed record when a committed rule names a missing token" \
    "$(judged "$T" test-design-tokens-resolve.sh)" "1:yes"

T="$WORK/sidebar"; copy_tree "$T"
check "the sidebar card suite's damage is in its copy" \
    "$(damage "$T" invoice-list.html 's|To chase|To follow up|' 'To follow up')" "1"
check "the sidebar card suite goes red on the committed record when one file's card drifts" \
    "$(judged "$T" test-design-sidebar-card.sh)" "1:yes"

T="$WORK/window-top"; copy_tree "$T"
check "the window ceiling suite's damage is in its copy" \
    "$(damage "$T" invoice-list.html 's|</style>|body { padding-top: 900px; }\n</style>|' 'padding-top: 900px')" "1"
check "the window ceiling suite goes red on the committed record when a window slides down" \
    "$(judged "$T" test-design-window-top.sh)" "1:yes"

T="$WORK/inset"; copy_tree "$T"
check "the control inset suite's damage is in its copy" \
    "$(damage "$T" review-send.html 's|padding: 12px 24px 12px 20px;|padding: 12px 0px;|' 'padding: 12px 0px;')" "1"
check "the control inset suite goes red on the committed record when a control meets its edge" \
    "$(judged "$T" test-design-control-inset.sh)" "1:yes"

T="$WORK/decisions"; copy_tree "$T"
check "the decisions suite's damage is in its copy" \
    "$(damage "$T" invoice-list.html 's|"Waiting on you to place money"|"Waiting on you"|' '"Waiting on you"')" "1"
check "the decisions suite goes red on the committed record when a decision stops drawing" \
    "$(judged "$T" test-design-decisions-drawn.sh)" "1:yes"

T="$WORK/theme"; copy_tree "$T"
check "the window theme suite's damage is in its copy" \
    "$(damage "$T" invoice-list.html 's|</style>|.win, .win * { color: var(--page-ink) !important; }\n</style>|' 'color: var(--page-ink) !important')" "1"
check "the window theme suite goes red on the committed record when the page's ink reaches the window" \
    "$(judged "$T" test-design-window-theme.sh)" "1:yes"

harness_end
