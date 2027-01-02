# Sourced, never run. `require_lib` checks a library is there or REFUSES, by
# name. It never loads it: the caller does, with a dot command of the same path
# on the next line, because the Slack drafts gate cannot follow a function that
# sources its own argument and reads a dot command whose path is written out
# (claude-config#5056).
#
# ovation#399. Bash's `.` on a missing file writes to stderr, returns non zero,
# and CARRIES ON, and these scripts run without `-e`. Measured 2026-09-17 in a
# port of check-ci-workflow.sh with its two libraries absent: every line of its
# summary was true, "0 check script(s) named by a step", and it exited 0 with
# nothing checked, because the function that finds the steps did not exist. A
# guard that goes green because part of it could not run is indistinguishable
# from one that verified everything (L98, L530, L488).
#
# SO EVERY SCRIPT CHECKS ITS LIBRARIES THROUGH THIS, and loads THIS with the one
# line that refuses if it is missing itself:
#
#     . "<dir>/lib/require.sh" || exit 70
#
# It carries no message of its own, because bash already names the file it could
# not find and every script would copy the words. It is safe to write as a plain
# `||` only because this file ends in a
# function definition, whose status is 0: a library whose last command can fail
# would read as missing, which is why the other libraries go through the -f test
# below rather than through `||`. `scripts/test-require-lib.sh` scans every
# script that is not a test for a load not straight after its check.
#
# Exit 70, never 1 and never 2 (ovation#1317): a check that could not RUN has
# found nothing wrong, and 2 is what a machine without the siblings or a browser
# answers, which the push lets through for a check whose gate line lists it.
require_lib() {
    if [ ! -f "$1" ]; then
        echo "REFUSED: $1 is missing, so part of this script could not run." >&2
        echo "    Nothing was verified, which is not the same as nothing being wrong." >&2
        exit 70
    fi
}
