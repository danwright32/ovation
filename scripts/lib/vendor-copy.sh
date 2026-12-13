#!/bin/bash
# Whether a file vendored from claude-config is still the shared file, verbatim.
#
#     vendor_copy_current <shared file> <vendored copy>
#
# Returns 0 when the two are byte for byte the same. Otherwise returns 1 and
# prints the one command that refreshes the copy, for the caller to put under
# its own refusal. A copy that has fallen behind runs code the shared tools were
# not written against, and the cp is the whole remedy, so it is printed rather
# than described (ovation#760, ovation#928).
#
# Sourced by scripts/design-score.sh for its SwiftUI adapter, and run by
# scripts/check-settled-designs.sh for the design rounds tools, so both copies
# are held by one rule.
vendor_copy_current() {
    cmp -s "$1" "$2" && return 0
    printf 'cp "%s" "%s"\n' "$1" "$2"
    return 1
}
