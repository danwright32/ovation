#!/bin/bash
# Building both configurations must be ONE command, through the runner once, and
# it takes no sibling lock (ovation#302).
#
# ovation#28. scripts/test-built-bundle-identity.sh refuses when a configuration
# has no built product, which is right on Dan's Mac and wrong on a fresh runner
# where a missing build is normal. Dan's decision 2026-09-06: CI BUILDS BOTH
# rather than skipping the suite, because skipping leaves the shipping build's
# bundle assertions running only on one machine.
#
# So there has to be a command CI can call, and this is its suite. It is also
# the command a person needs: assembling it by hand was done repeatedly during
# Phase 0, each time re-deriving the same lock incantation (L41).
#
# THE RUNNER IS CALLED ONCE, NOT PER CONFIGURATION, so the project is ensured and
# the live data bracket taken once for both builds. That is asserted rather than
# assumed. Section 4 pins that no sibling lock is taken, which is the measured
# decision recorded in the script's header.
#
# NOTHING HERE RUNS xcodebuild. The runner and the build command are seams, so
# the suite measures the ORCHESTRATION rather than paying for two real builds
# (L2, L291).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "build products tests" 34

TARGET="scripts/build-products.sh"
require_target "$TARGET"
harness_temp_dir WORK

# A stand-in for scripts/run-tests.sh. It records that it was called, and runs
# whatever it was handed, so the locking contract is observable without locks.
cat > "$WORK/runner" <<'EOF'
#!/bin/bash
  echo "runner-invoked" >> "$RECORD"
  echo "skip-seam:${OVATION_SKIP_XCODE_PHASE:-unset}" >> "$RECORD"
  echo "hosted:${OVATION_HOSTED_TEST_COMMAND:-unset}" >> "$RECORD"
  printf '%s\n' "$OVATION_TEST_COMMAND" >> "$RECORD"
  bash -c "$OVATION_TEST_COMMAND"
EOF
chmod +x "$WORK/runner"

# A stand-in for xcodebuild. It records the configuration it was asked for, and
# fails for whichever configuration FAIL_ON names.
cat > "$WORK/builder" <<'EOF'
#!/bin/bash
  echo "built:$1" >> "$RECORD"
  if [ "$1" = "${FAIL_ON:-}" ]; then echo "the compiler said no"; exit 65; fi
  exit 0
EOF
chmod +x "$WORK/builder"

RECORD="$WORK/record"

# A stand-in for scripts/check-package-resolution.sh. It records that it was asked,
# and answers whatever RESOLUTION_STATUS says, so a refusal can be staged without
# a real repository behind it.
cat > "$WORK/resolution-check" <<'EOF'
#!/bin/bash
  echo "resolution-checked" >> "$RECORD"
  if [ "${RESOLUTION_STATUS:-0}" != "0" ]; then echo "viewinspector moved" >&2; fi
  exit "${RESOLUTION_STATUS:-0}"
EOF
chmod +x "$WORK/resolution-check"

run_build() {
    : > "$RECORD"
    RECORD="$RECORD" FAIL_ON="${FAIL_ON:-}" RESOLUTION_STATUS="${RESOLUTION_STATUS:-0}" \
    OVATION_RESOLUTION_CHECK="$WORK/resolution-check" \
    OVATION_BUILD_RUNNER="$WORK/runner" \
    OVATION_BUILD_COMMAND="$WORK/builder" \
        "./$TARGET" 2>&1
}
build_once() { BUILD_OUT="$(run_build)"; BUILD_ST=$?; }
says() { if grep -qF "$2" <<< "$1"; then echo yes; else echo no; fi; }

# ---------------------------------------------------------------------------
# 1. THE HAPPY PATH, and what it is allowed to rest on.
# ---------------------------------------------------------------------------
FAIL_ON="" build_once
check "building both configurations succeeds" "$BUILD_ST" "0" "$BUILD_OUT"
check "it asked for Debug" "$(grep -c '^built:Debug$' "$RECORD")" "1"
check "it asked for Release" "$(grep -c '^built:Release$' "$RECORD")" "1"

# THE RUNNER IS CALLED ONCE. Per configuration would ensure the project and
# bracket live data twice for one request.
check "both builds go through the runner once, not once per configuration" \
    "$(grep -c '^runner-invoked$' "$RECORD")" "1"
check "and the build goes THROUGH the runner, so it gets the project and the live data bracket" \
    "$(grep -c '^runner-invoked$' "$RECORD")" "1"
# Matched on the OUTCOME phrase, not on the configuration names. Written first
# as a search for "Debug and Release", which the opening announcement also
# contains, so it was satisfied by the line saying the build was STARTING and
# could not tell a finished run from a failed one (L178).
check "it says both configurations are ready" "$(says "$BUILD_OUT" "built and ready")" "yes"

# ---------------------------------------------------------------------------
# 2. A FAILING BUILD. The exit code is the verdict, never a line of output
#    (L184), and the configuration that failed is named, because "the build
#    failed" sends somebody to look at both.
# ---------------------------------------------------------------------------
FAIL_ON=Debug build_once
check "a failing Debug build fails the command" \
    "$([ "$BUILD_ST" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$BUILD_OUT"
check "and it names the configuration that failed" "$(says "$BUILD_OUT" "Debug")" "yes"
check "and it does not claim both are ready" "$(says "$BUILD_OUT" "built and ready")" "no"

FAIL_ON=Release build_once
check "a failing Release build fails the command too" \
    "$([ "$BUILD_ST" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$BUILD_OUT"
check "and Debug having succeeded first does not rescue it" \
    "$(says "$BUILD_OUT" "built and ready")" "no"

# ---------------------------------------------------------------------------
# 3. THE RUNNER'S OWN FAILURE. If the locks cannot be taken at all, that is not
#    a build failure and must not read as one: a runner that could not acquire
#    them has built nothing (L11, L98).
# ---------------------------------------------------------------------------
cat > "$WORK/refusing-runner" <<'EOF'
#!/bin/bash
  echo "could not take the test locks" >&2
  exit 3
EOF
chmod +x "$WORK/refusing-runner"
: > "$RECORD"
OUT_LOCK="$(RECORD="$RECORD" OVATION_BUILD_RUNNER="$WORK/refusing-runner" \
    OVATION_BUILD_COMMAND="$WORK/builder" "./$TARGET" 2>&1)"; ST_LOCK=$?
check "a runner that cannot take the locks is not reported as a build failure" \
    "$([ "$ST_LOCK" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT_LOCK"

# THE SKIP SEAM MUST NOT REACH THE BUILDER (ovation#22, ovation#143).
#
# OVATION_SKIP_XCODE_PHASE tells the runner not to do the xcodebuild work, which
# is exactly the work THIS script exists to do, and it is an environment variable
# so it is inherited by every process started under one that has it set. A hook
# that set it for a documentation push, and then anything that called this, would
# get a script that reports both configurations built and builds neither (L169,
# L439). Twice today a seam was inherited this way, which is why this is a case
# rather than a comment.
FAIL_ON="" OVATION_SKIP_XCODE_PHASE=1 run_build >/dev/null 2>&1
check "the skip seam does not reach the runner this script drives" \
    "$(grep -c 'skip-seam:unset' "$RECORD")" "1"
check "and both configurations were still built" \
    "$(grep -c '^built:' "$RECORD")" "2"

# ---------------------------------------------------------------------------
# 4. THE BUILDS TAKE NO SIBLING LOCK, AND THAT IS A DECISION (ovation#302).
#
# The builds travel as the runner's pure command, which since ovation#271 runs
# outside both sibling locks, and with no hosted command the runner takes no lock
# at all. ovation#271 measured that only the hosted suite's TESTING, which orders
# windows front, collided with a sibling; its unlocked Debug app builds beside
# Overture's tests saw none of the 21 failures. So this pins what the header now
# says, rather than a lock the header used to claim.
#
# AND AN INHERITED HOSTED COMMAND DOES NOT REACH THE RUNNER. It is an environment
# variable, so a shell that had one set would have this script run somebody's
# hosted command under the sibling locks after building, which is not what it was
# asked to do (L169, L439).
# ---------------------------------------------------------------------------
FAIL_ON="" build_once
check "the runner is handed no hosted command, so it takes no sibling lock for the builds" \
    "$(grep -c '^hosted:unset$' "$RECORD")" "1"
FAIL_ON="" OVATION_HOSTED_TEST_COMMAND="echo inherited" run_build >/dev/null 2>&1
check "and a hosted command inherited from the shell does not reach the runner" \
    "$(grep -c '^hosted:unset$' "$RECORD")" "1"

# ---------------------------------------------------------------------------
# 5. THE BUILDS USE THE COMMITTED PACKAGE RESOLUTION, AND IT IS ASKED (ovation#421).
#
# The resolution is a tracked file inside the project, and a build that resolves
# differently rewrites it and goes on building. This is the command CI runs, so
# the question is asked here, after both builds have resolved, and a refusal is a
# failed command: products built against packages the repository does not commit
# are not ready to be judged, and must not say they are (L422).
# ---------------------------------------------------------------------------
FAIL_ON="" RESOLUTION_STATUS=0 build_once
check "the committed resolution is asked about once, after both builds" \
    "$(grep -e '^built:' -e '^resolution-checked$' "$RECORD" | tr '\n' ' ')" \
    "built:Debug built:Release resolution-checked "
FAIL_ON="" RESOLUTION_STATUS=1 build_once
check "a build that resolved packages differently from the commit fails the command" "$BUILD_ST" "1" "$BUILD_OUT"
check "and it does not claim the products are ready" "$(says "$BUILD_OUT" "built and ready")" "no"
check "and it says the resolution is why, with the check's own words" \
    "$(says "$BUILD_OUT" "package resolution"):$(says "$BUILD_OUT" "viewinspector moved")" "yes:yes"
FAIL_ON=Debug RESOLUTION_STATUS=0 build_once
check "a build that failed is not also asked about its resolution" \
    "$(grep -c '^resolution-checked$' "$RECORD")" "0"


. scripts/lib/built-product.sh

mkdir -p "$WORK/bin" "$WORK/tmp" "$WORK/asked/Ovation.xcodeproj"
printf 'x\n' > "$WORK/asked/Ovation.xcodeproj/project.pbxproj"
stub_xcodebuild() {
    printf '#!/bin/bash\n%s\n' "$1" > "$WORK/bin/xcodebuild"
    chmod +x "$WORK/bin/xcodebuild"
}
ask_where() {
    ( cd "$WORK/asked" && TMPDIR="$WORK/tmp" PATH="$WORK/bin:$PATH" built_product_path Debug ) \
        > "$WORK/where.out" 2> "$WORK/where.err"
}
PACKAGE_ERROR="xcodebuild: error: Could not resolve package dependencies: backstage is not there"

stub_xcodebuild "echo 'Details:  No locator class, error: Error Domain=DVTPlugInErrorDomain Code=2' >&2
echo '$PACKAGE_ERROR' >&2; printf '\tReason: the host did not answer\n\n' >&2; exit 74"
ask_where
WHERE_SAID="$(cat "$WORK/where.err")"
check "a project Xcode cannot read names no place" "$(cat "$WORK/where.out")" ""
check "and Xcode's own error line is printed" "$(says "$WHERE_SAID" "$PACKAGE_ERROR")" "yes" "$WHERE_SAID"
check "and it says which product was asked about" "$(says "$WHERE_SAID" "the Debug product")" "yes" "$WHERE_SAID"
check "and the reason Xcode gives on the next line" "$(says "$WHERE_SAID" "the host did not answer")" "yes" "$WHERE_SAID"
check "and the warnings Xcode prints on every run are left out" "$(says "$WHERE_SAID" "DVTPlugInErrorDomain")" "no" "$WHERE_SAID"

stub_xcodebuild "echo 'xcode-select: no developer tools were found' >&2; exit 1"
ask_where
WHERE_SAID="$(cat "$WORK/where.err")"
check "a failure Xcode does not call an error is printed too" \
    "$(says "$WHERE_SAID" "no developer tools were found")" "yes" "$WHERE_SAID"

stub_xcodebuild "exit 1"
ask_where
check "a failure Xcode says nothing about adds no words of its own" "$(cat "$WORK/where.err")" ""

stub_xcodebuild "printf '    BUILT_PRODUCTS'; echo 'note: a warning nobody needs' >&2; echo '_DIR = /built/Debug'"
ask_where
check "a place Xcode names is the answer, though a warning lands in the middle of it" "$(cat "$WORK/where.out")" "/built/Debug"
check "and nothing else is printed when it answers" "$(cat "$WORK/where.err")" ""

refuse_from() {
    ( cd "$WORK/asked" && PATH="$WORK/bin:$PATH" \
        && built_product_require Debug "$(built_product_path Debug)/Ovation.app" ) 2>&1
}
stub_xcodebuild "echo '$PACKAGE_ERROR' >&2; exit 74"
REFUSED_SAID="$(refuse_from)"; REFUSED_ST=$?
check "a refusal for a place Xcode could not name is still cannot measure" "$REFUSED_ST" "2" "$REFUSED_SAID"
check "and it carries Xcode's reason beside its own words" \
    "$(says "$REFUSED_SAID" "$PACKAGE_ERROR"):$(says "$REFUSED_SAID" "did not say where the Debug product is")" \
    "yes:yes" "$REFUSED_SAID"
stub_xcodebuild "exit 1"
REFUSED_SAID="$(refuse_from)"
check "and where Xcode gave none it keeps the words it had" \
    "$(says "$REFUSED_SAID" "did not say where the Debug product is"):$(says "$REFUSED_SAID" "Xcode could not")" \
    "yes:no" "$REFUSED_SAID"

ask_where
check "nothing of the lookup is left behind in the temp folder" "$(ls "$WORK/tmp" | wc -l | tr -d ' ')" "0"

harness_end
