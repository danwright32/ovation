#!/bin/bash
# The installer must record what it installed, record it only after the bundle
# verifiably landed, and never let an absent fact read as a reassuring one.
#
# ovation#10. The record is the only thing that can tell Ovation it has fallen
# behind: the app cannot run git and cannot know which checkout produced the
# bundle in /Applications. Downbeat's copy of this exists because an install sat
# six hours behind main with nothing noticing.
#
# Every case here runs against stub builds and throwaway directories. Nothing
# touches /Applications and nothing runs a real xcodebuild (L2).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. scripts/build-install.sh --source-only
unset OVATION_GITHUB_UNTIL
. scripts/lib/test-harness.sh
harness_begin "build-install tests" 81

TARGET="scripts/build-install.sh"
require_target "$TARGET"
harness_temp_dir WORK

# A stub bundle standing in for a built Ovation.app.
make_built_app() {
    local d="$1/Ovation.app/Contents/MacOS"
    mkdir -p "$d"
    printf '#!/bin/bash\nexit 0\n' > "$d/Ovation"
    chmod +x "$d/Ovation"
    printf 'built\n' > "$1/Ovation.app/Contents/Info.plist"
}

# A throwaway git repo standing in for Ovation's checkout.
make_repo() {
    local r="$1"; mkdir -p "$r"
    ( cd "$r" && git init -q -b main && git config user.email t@t && git config user.name t \
      && echo one > f.txt && git add f.txt && git commit -qm one \
      && git clone -q . "$r.origin" && git remote add origin "$r.origin" \
      && git fetch -q origin ) >/dev/null 2>&1
}

BUILT="$WORK/built"; make_built_app "$BUILT"
REPO="$WORK/repo"; make_repo "$REPO"
DEST="$WORK/Applications/Ovation.app"
DATA="$WORK/data"
mkdir -p "$WORK/Applications" "$DATA"

# A STAND IN FOR lsregister, and EVERY install below goes through it (ovation#264).
#
# The real one edits the Launch Services database the whole Mac opens apps by, so
# a case that reached it would unregister Dan's own build copies (L2). This one
# answers `-dump` from a fixture, remembers every `-u` so a later dump no longer
# lists that bundle, and logs every call so a case can assert what was asked.
#
# STUB_KEEP_REGISTERED=1 makes it ignore `-u`, the shape of an unregister that
# did not take. STUB_DUMP_FAILS=1 makes `-dump` answer nothing and exit 1.
LSREGISTER="$WORK/lsregister"
LS_FIXTURE="$WORK/ls-dump.txt"
LS_CALLS="$WORK/ls-calls.log"
LS_GONE="$WORK/ls-unregistered.txt"
cat > "$LSREGISTER" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$LS_CALLS"
# Indented, because a suite level line reading the first argument is how the
# runner's scan recognises a suite that takes a parameter, and this is the stub's
# argument, not the suite's.
  case "$1" in
    -dump)
        [ -n "${STUB_DUMP_FAILS:-}" ] && { echo "the database is being rebuilt" >&2; exit 1; }
        python3 - "$LS_FIXTURE" "$LS_GONE" <<'PY'
import re, sys
gone = set()
try:
    gone = set(open(sys.argv[2], encoding="utf-8").read().splitlines())
except OSError:
    pass
for record in re.split(r"(?m)^-{10,}\n", open(sys.argv[1], encoding="utf-8").read()):
    path = re.search(r"(?m)^path: +(.*) \(0x[0-9a-f]+\)$", record)
    if path and path.group(1) in gone:
        continue
    print("-" * 80)
    print(record, end="")
PY
        ;;
    -u)
        [ -n "${STUB_KEEP_REGISTERED:-}" ] && { echo "the database refused the change" >&2; exit 1; }
        printf '%s\n' "$2" >> "$LS_GONE"
        ;;
esac
exit 0
STUB
chmod +x "$LSREGISTER"

# One bundle record, in the shape `lsregister -dump` printed for the installed app
# on 2026-09-13, with the path and identifier replaced and nothing else (L48).
ls_record() {
    printf -- '--------------------------------------------------------------------------------\n'
    printf 'bundle id:                  Ovation (0x17b8)\n'
    printf 'container:                  / (0x4)\n'
    printf 'mount state:                mounted\n'
    printf 'path:                       %s (0x27b0)\n' "$1"
    printf 'directory:                  %s\n' "$(dirname "$1")"
    printf 'name:                       Ovation\n'
    printf 'identifier:                 %s\n' "$2"
    printf 'codeInfoID:                 %s\n' "$2"
    printf 'executable:                 Contents/MacOS/Ovation\n'
    printf '\n'
}

DERIVED="$WORK/Library/Developer/Xcode/DerivedData/Ovation-abc/Build/Products"
OLD_COPY="$WORK/Old Builds/Ovation.app"
write_ls_fixture() {
    {
        ls_record "$DEST" com.danwright.ovation
        ls_record "$DERIVED/Release/Ovation.app" com.danwright.ovation
        ls_record "$DERIVED/Debug/Ovation.app" com.danwright.ovation.debug
        # A path with a space in it, which a word split would cut in two.
        ls_record "$OLD_COPY" com.danwright.ovation
        # Not Ovation, whatever the path or the name say.
        ls_record "$WORK/Applications/Overture.app" com.danwright.overture
        ls_record "$WORK/Elsewhere/Ovation.app" com.example.ovation
        # An identifier that merely STARTS like Ovation's is somebody else's.
        ls_record "$WORK/Elsewhere/OvationHelper.app" com.danwright.ovationhelper
    } > "$LS_FIXTURE"
    : > "$LS_CALLS"
    rm -f "$LS_GONE"
}
write_ls_fixture

run_install() {
    local built="${1:-$BUILT/Ovation.app}"
    [ "$#" -gt 0 ] && shift
    OVATION_BUILT_APP="$built" \
    OVATION_INSTALL_DEST="$DEST" \
    OVATION_REPO_ROOT="$REPO" \
    OVATION_DATA_DIR="$DATA" \
    OVATION_SKIP_BUILD=1 \
    OVATION_CODESIGN=true \
    OVATION_XATTR="${OVATION_XATTR_FAILS:-true}" \
    OVATION_LSREGISTER="$LSREGISTER" \
    LS_FIXTURE="$LS_FIXTURE" LS_CALLS="$LS_CALLS" LS_GONE="$LS_GONE" \
        "./$TARGET" "$@" 2>&1
}
record() { cat "$DATA/installed-build.json" 2>/dev/null; }
field() { printf '%s' "$(record)" | sed -n "s/.*\"$1\":\"\\([^\"]*\\)\".*/\\1/p"; }
has_key() { printf '%s' "$(record)" | grep -c "\"$1\":" || true; }

# 1. A successful install lands the bundle AND writes the record.
OUT1="$(run_install)"; ST1=$?
check "a successful install exits 0" "$ST1" "0" "$OUT1"
check "and the bundle actually landed" "$([ -d "$DEST" ] && echo yes || echo no)" "yes"
check "and a record was written" "$([ -f "$DATA/installed-build.json" ] && echo yes || echo no)" "yes"

# 2. The record carries the UNION of what the two siblings write. Neither sibling
#    writes this set: Overture omits dirtyFiles, Downbeat omits provenance.
check "the record names the commit" "$(field commit)" "$(git -C "$REPO" rev-parse HEAD)"
check "and the commit date" "$([ -n "$(field commitDate)" ] && echo present || echo missing)" "present"
check "and the repo path, without which nothing can find the code" \
    "$(field repoPath)" "$REPO"
check "and the provenance, the line of work it came from" "$(field provenance)" "main"
check "and the dirty file count, as a number" "$(has_key dirtyFiles)" "1"
check "and a version, so a later shape change is readable" "$(has_key version)" "1"

# 3. A CLEAN tree records ZERO, and that zero is real, not a default.
check "a clean checkout records zero dirty files" \
    "$(printf '%s' "$(record)" | sed -n 's/.*"dirtyFiles":\([0-9]*\).*/\1/p')" "0"

# 4. A DIRTY tree records the real count. The record naming a commit while saying
#    nothing about uncommitted work is how a build from work in progress looks
#    identical to one from that commit.
echo changed > "$REPO/f.txt"; echo untracked > "$REPO/g.txt"
run_install >/dev/null 2>&1
check "a dirty checkout records the real count, not zero" \
    "$(printf '%s' "$(record)" | sed -n 's/.*"dirtyFiles":\([0-9]*\).*/\1/p')" "2"
( cd "$REPO" && git checkout -q -- f.txt && rm -f g.txt )

# 5. THE ONE THAT MATTERS MOST. A repository that CANNOT BE ASKED must omit the
#    field entirely, never write 0 and never write "main". Absent means NOT
#    RECORDED. Writing the reassuring value would have an old record vouch for
#    something nothing checked (L11, L98).
NOTREPO="$WORK/notarepo"; mkdir -p "$NOTREPO"
OVATION_BUILT_APP="$BUILT/Ovation.app" OVATION_INSTALL_DEST="$DEST" \
OVATION_REPO_ROOT="$NOTREPO" OVATION_DATA_DIR="$DATA" OVATION_SKIP_BUILD=1 \
OVATION_CODESIGN=true OVATION_XATTR=true OVATION_LSREGISTER="$LSREGISTER" \
LS_FIXTURE="$LS_FIXTURE" LS_CALLS="$LS_CALLS" LS_GONE="$LS_GONE" \
"./$TARGET" --this-commit >/dev/null 2>&1
check "an unaskable repository OMITS dirtyFiles rather than recording zero" \
    "$(has_key dirtyFiles)" "0"
check "and OMITS provenance rather than recording main" "$(has_key provenance)" "0"
check "and still records what it could, so the record is not lost entirely" \
    "$(has_key repoPath)" "1"

# 6. THE ORDERING. The record must never describe an install that did not happen
#    (L12). A build that is not there must leave the previous record untouched.
printf '{"version":1,"commit":"SENTINEL","commitDate":"x","repoPath":"y"}\n' > "$DATA/installed-build.json"
OUT6="$(run_install "$WORK/no-such-build/Ovation.app")"; ST6=$?
check "a missing build refuses" "$([ "$ST6" -ne 0 ] && echo nonzero || echo zero)" "nonzero" "$OUT6"
check "and it does NOT overwrite the previous record" "$(field commit)" "SENTINEL"
check "and it says what was missing" \
    "$(printf '%s' "$OUT6" | grep -c "no-such-build")" "1"

# 7. Running copies are identified by EXACT EXECUTABLE PATH, never by name.
#    Two builds of this app run at once as a matter of course, and asking macOS
#    to quit "Ovation" is what killed a live Overture on 2026-08-04 while an
#    installer was aimed at a different bundle.
PIDS_OUT="$(printf '111 /other/Ovation.app/Contents/MacOS/Ovation\n222 %s/Contents/MacOS/Ovation\n333 %s/Contents/MacOS/OvationHelper\n' "$DEST" "$DEST" \
    | ovation_pids_from_table "$DEST/Contents/MacOS/Ovation")"
check "a different bundle with the same app name is NOT matched" \
    "$(printf '%s' "$PIDS_OUT" | grep -c '^111$')" "0"
check "the exact bundle IS matched" \
    "$(printf '%s' "$PIDS_OUT" | grep -c '^222$')" "1"
check "and a helper whose path merely starts the same is NOT matched" \
    "$(printf '%s' "$PIDS_OUT" | grep -c '^333$')" "0"

# 8. The record is JSON that a reader can actually decode.
run_install >/dev/null 2>&1
check "the record parses as JSON" \
    "$(python3 -c 'import json,sys;json.load(open(sys.argv[1]));print("ok")' "$DATA/installed-build.json" 2>/dev/null)" "ok"
check "and dirtyFiles is a NUMBER, not a string, so a reader cannot compare it to text" \
    "$(python3 -c 'import json,sys;print(type(json.load(open(sys.argv[1])).get("dirtyFiles")).__name__)' "$DATA/installed-build.json" 2>/dev/null)" "int"

# ---------------------------------------------------------------------------
# 9. THE RECORD MUST DESCRIBE THE REPOSITORY IT WAS HANDED, and `git -C <repo>`
# is not enough to guarantee that: an inherited GIT_DIR BEATS the -C, so every
# question is answered by whatever GIT_DIR names instead.
#
# This is the record that says which code an installed app came from, so getting
# it from the wrong repository is not a cosmetic fault: the app reports a branch
# it was not built from and a dirty count belonging to somewhere else, and both
# look entirely plausible.
#
# Git EXPORTS GIT_DIR to its hooks, and this suite runs inside the pre-push hook.
# Found on 2026-09-08: this suite passed run by hand and failed five assertions
# inside the gate, reporting the pushing worktree's own branch and its 188 dirty
# files against a throwaway fixture repo that had one file and was on main.
#
# The fixture points GIT_DIR at a DIFFERENT real repository, this one, so a
# regression cannot pass by the two happening to agree.
GITDIR_OUT="$(GIT_DIR="$PWD/.git" GIT_WORK_TREE="$PWD" run_install)"
check "an inherited GIT_DIR does not change which repository is recorded" \
    "$(field repoPath)" "$REPO"
check "and the provenance is still the fixture's line of work" \
    "$(field provenance)" "main"
check "and the dirty count is still the fixture's own" \
    "$(printf '%s' "$(record)" | sed -n 's/.*"dirtyFiles":\([0-9]*\).*/\1/p')" "0"

# ---------------------------------------------------------------------------
# 10. OPENING OVATION BY NAME MUST OPEN THE INSTALLED COPY (ovation#264).
#
# On 2026-09-13, straight after an install, Launch Services still held two build
# copies from Xcode's DerivedData, and opening Ovation by name started the DEBUG
# one, which keeps its own data folder and preferences. A backup folder chosen in
# it was invisible to the installed app, and once invoices exist, work entered in
# a build copy lands in a database the installed app never reads (L55, L83).
#
# So after installing, every Ovation bundle Launch Services knows about anywhere
# but the destination is unregistered, Release and Debug identities alike, and
# the database is READ BACK to prove it took rather than trusting the calls'
# exit codes (L184).
# ---------------------------------------------------------------------------
write_ls_fixture
OUT10="$(run_install)"; ST10=$?
unregistered() { grep -c "^-u $1\$" "$LS_CALLS" || true; }
check "an install whose other copies all unregister exits 0" "$ST10" "0" "$OUT10"
check "the Release build copy in DerivedData is unregistered" \
    "$(unregistered "$DERIVED/Release/Ovation.app")" "1"
check "the Debug build copy is unregistered too, it is the one that opened" \
    "$(unregistered "$DERIVED/Debug/Ovation.app")" "1"
check "a copy whose path holds a space is unregistered whole" \
    "$(unregistered "$OLD_COPY")" "1"
check "the installed copy itself is NOT unregistered" "$(unregistered "$DEST")" "0"
check "and it is registered, so Launch Services has it to open" \
    "$(grep -c "^-f $DEST\$" "$LS_CALLS" || true)" "1"
check "an app that is not Ovation is left alone" \
    "$(grep -c "Overture.app\|com.example\|OvationHelper" "$LS_CALLS" || true)" "0"
check "and the install says how many other copies it removed" \
    "$(printf '%s' "$OUT10" | grep -c '3 other cop')" "1"

# 11. AN UNREGISTER THAT DID NOT TAKE is said, by path, and is not a clean exit.
#     The bundle is installed and recorded, so the words must not say otherwise
#     (L11), but opening by name can still start the wrong copy.
write_ls_fixture
OUT11="$(STUB_KEEP_REGISTERED=1 run_install)"; ST11=$?
check "a copy still registered after the install exits 3" "$ST11" "3" "$OUT11"
check "and names the copy that is still registered" \
    "$(printf '%s' "$OUT11" | grep -c "$DERIVED/Debug/Ovation.app")" "1"
check "and prints what Launch Services said about it" \
    "$(printf '%s' "$OUT11" | grep -c 'the database refused the change')" "3" "$OUT11"
check "and says the install itself still happened" \
    "$(printf '%s' "$OUT11" | grep -c 'Installed and recorded')" "1"
check "and the bundle and record really are in place" \
    "$([ -d "$DEST" ] && [ -f "$DATA/installed-build.json" ] && echo yes || echo no)" "yes"

# 12. A DATABASE THAT CANNOT BE READ IS NOT ONE WITH NOTHING IN IT (L98, L215).
write_ls_fixture
OUT12="$(STUB_DUMP_FAILS=1 run_install)"; ST12=$?
check "an unreadable Launch Services database exits 3, not 0" "$ST12" "3" "$OUT12"
check "and says it could not check, rather than that no copies were found" \
    "$(printf '%s' "$OUT12" | grep -c 'could not read Launch Services')" "1"
check "and prints what Launch Services said" \
    "$(printf '%s' "$OUT12" | grep -c 'the database is being rebuilt')" "1" "$OUT12"
check "and unregisters nothing it could not see" \
    "$(grep -c '^-u ' "$LS_CALLS" || true)" "0"

# ---------------------------------------------------------------------------
# ovation#390. A STALE PROJECT IS REGENERATED BEFORE THE BUILD, rather than built
# into "cannot find type ... in scope" across four files, which is what an install
# straight after a merge produced: the code was fine, and the generated project
# predated the file the merge added. The two scripts are seams, so no case here
# runs xcodegen or xcodebuild (L2).
# ---------------------------------------------------------------------------
PROJ_LOG="$WORK/project-calls"
project_step() {  # $1 the check's exit status before, $2 after, $3 regenerate's status
    : > "$PROJ_LOG"
    printf '#!/bin/bash\necho check >> "%s"\necho "three files are not in the project"\nif [ -f "%s.regenerated" ]; then exit %s; fi\nexit %s\n' \
        "$PROJ_LOG" "$PROJ_LOG" "$2" "$1" > "$WORK/check-project"
    printf '#!/bin/bash\necho "regenerate wait=${OVATION_REGENERATE_WAIT:-none}" >> "%s"\n: > "%s.regenerated"\nexit %s\n' \
        "$PROJ_LOG" "$PROJ_LOG" "$3" > "$WORK/regenerate"
    rm -f "$PROJ_LOG.regenerated"
    ( OVATION_PROJECT_CHECK="$WORK/check-project" OVATION_REGENERATE="$WORK/regenerate" \
        ovation_ensure_current_project ) 2>&1
}

OUT="$(project_step 0 0 0)"; ST=$?
check "a current project is built from as it is" "$ST:$(grep -c regenerate "$PROJ_LOG")" "0:0" "$OUT"

OUT="$(project_step 1 0 0)"; ST=$?
check "a stale project is regenerated before the build" "$ST:$(grep -c regenerate "$PROJ_LOG")" "0:1" "$OUT"
check "and it says why it regenerated" "$(printf '%s' "$OUT" | grep -c 'out of date')" "1"
# HOLDING ITS PLACE IN THE BUILD QUEUE (ovation#542): a regeneration that refuses
# at once whenever a sibling is queued fails every install on a busy Mac.
check "and the regeneration waits for its turn rather than refusing at once" \
    "$(grep -c '^regenerate wait=3600$' "$PROJ_LOG")" "1"

OUT="$(project_step 1 0 1)"; ST=$?
check "a regeneration that fails refuses, so nothing is built from the stale project" "$ST" "2" "$OUT"
check "and names the command to run" "$(printf '%s' "$OUT" | grep -c 'regenerate-xcode-project.sh')" "1"
check "and the command it names waits its turn too" \
    "$(printf '%s' "$OUT" | grep -c 'regenerate-xcode-project.sh --wait 3600')" "1"

OUT="$(project_step 1 1 0)"; ST=$?
check "a project still stale after regenerating refuses rather than building it" "$ST" "2" "$OUT"
check "and it prints what the check said" \
    "$(printf '%s' "$OUT" | grep -c 'three files are not in the project')" "1" "$OUT"

OUT="$(project_step 3 3 0)"; ST=$?
check "a project that could not be compared at all refuses rather than guessing" "$ST" "2" "$OUT"
check "and it prints why the check could not compare it" \
    "$(printf '%s' "$OUT" | grep -c 'three files are not in the project')" "1" "$OUT"


printf '#!/bin/bash\necho "xattr said the volume is read only" >&2\nexit 1\n' > "$WORK/xattr-fails"
chmod +x "$WORK/xattr-fails"
write_ls_fixture
OUT="$(OVATION_XATTR_FAILS="$WORK/xattr-fails" run_install)"; ST=$?
check "attributes that could not be cleared do not stop the install" "$ST" "0" "$OUT"
check "and what the tool said is printed" \
    "$(printf '%s' "$OUT" | grep -c 'the volume is read only')" "1" "$OUT"

OUT="$(OVATION_BUILT_APP="$BUILT/Ovation.app" OVATION_INSTALL_DEST="$DEST" \
    OVATION_REPO_ROOT="$NOTREPO" OVATION_DATA_DIR="$DATA" OVATION_SKIP_BUILD=1 \
    OVATION_CODESIGN=true OVATION_XATTR=true OVATION_LSREGISTER="$LSREGISTER" \
    LS_FIXTURE="$LS_FIXTURE" LS_CALLS="$LS_CALLS" LS_GONE="$LS_GONE" \
    "./$TARGET" --this-commit 2>&1)"
check "a commit that could not be read for the record is said in git's words" \
    "$(grep -q 'not a git repository' <<< "$OUT" && echo said || echo silent)" "said" "$OUT"

commit_on_origin() {
    ( cd "$REPO.origin" && git config user.email t@t && git config user.name t \
      && for n in "$@"; do echo "$n" > "$n.txt" && git add "$n.txt" && git commit -qm "$n" || exit 1; done ) >/dev/null 2>&1
}
plant_installed() {
    rm -rf "$DEST"; mkdir -p "$DEST"; echo "the copy that was there" > "$DEST/marker.txt"
    printf '{"version":1,"commit":"SENTINEL","commitDate":"x","repoPath":"y"}\n' > "$DATA/installed-build.json"
    write_ls_fixture
}
untouched() {
    [ "$(cat "$DEST/marker.txt" 2>/dev/null)" = "the copy that was there" ] \
        && [ "$(field commit)" = "SENTINEL" ] && [ ! -s "$LS_CALLS" ] && echo untouched || echo changed
}
count_of() { printf '%s' "$1" | grep -c -- "$2"; }

commit_on_origin second
plant_installed
OUT="$(run_install)"; ST=$?
check "a checkout behind main is refused" "$ST" "2" "$OUT"
check "and one commit behind is said as one" "$(count_of "$OUT" "1 commit behind main")" "1" "$OUT"
check "and nothing was replaced, recorded or unregistered" "$(untouched)" "untouched"

commit_on_origin third fourth
plant_installed
OUT="$(run_install)"; ST=$?
check "a checkout further behind is refused too" "$ST" "2" "$OUT"
check "and the count is of every commit it is missing" "$(count_of "$OUT" "3 commits behind main")" "1" "$OUT"
check "and the one command that brings it up to date is given" \
    "$(count_of "$OUT" "^ *git -C '$REPO' pull --ff-only origin main\$")" "1" "$OUT"
check "and so is the way to install this commit on purpose" \
    "$(count_of "$OUT" "build-install.sh' --this-commit")" "1" "$OUT"

plant_installed
STEP_LOG="$WORK/build-steps"; : > "$STEP_LOG"
mkdir -p "$WORK/stub-bin"
printf '#!/bin/bash\necho "xcodebuild $*" >> "%s"\ncase "$*" in *showBuildSettings*) echo "xcodebuild: error: the package list could not be read" >&2; exit 74 ;; esac\nexit 0\n' \
    "$STEP_LOG" > "$WORK/stub-bin/xcodebuild"
printf '#!/bin/bash\nexit 0\n' > "$WORK/stub-bin/xcodegen"
printf '#!/bin/bash\nexit 0\n' > "$WORK/project-is-current"
chmod +x "$WORK/stub-bin/xcodebuild" "$WORK/stub-bin/xcodegen" "$WORK/project-is-current"
mkdir -p "$WORK/made/Ovation.xcodeproj"
printf 'x\n' > "$WORK/made/Ovation.xcodeproj/project.pbxproj"
building_install() {
    PATH="$WORK/stub-bin:$PATH" OVATION_XCODEGEN="$WORK/stub-bin/xcodegen" \
    OVATION_XCODE_PROJECT="$WORK/made/Ovation.xcodeproj" OVATION_PROJECT_CHECK="$WORK/project-is-current" \
    OVATION_INSTALL_DEST="$DEST" OVATION_REPO_ROOT="$REPO" OVATION_DATA_DIR="$DATA" \
    OVATION_CODESIGN=true OVATION_XATTR=true OVATION_LSREGISTER="$LSREGISTER" \
    LS_FIXTURE="$LS_FIXTURE" LS_CALLS="$LS_CALLS" LS_GONE="$LS_GONE" \
        "./$TARGET" "$@" 2>&1
}
OUT="$(building_install)"; ST=$?
check "a checkout behind main is refused before anything is built" "$ST:$(grep -c . "$STEP_LOG")" "2:0" "$OUT"

OUT="$(building_install --this-commit)"; ST=$?
check "a build whose place Xcode cannot name is refused with Xcode's own error" \
    "$ST:$(count_of "$OUT" "the package list could not be read")" "1:1" "$OUT"
check "and no path is made up for it" "$(count_of "$OUT" "bundle at /Ovation.app")" "0" "$OUT"
check "and nothing was replaced, recorded or unregistered by it" "$(untouched)" "untouched"

OUT="$(run_install "" --this-commit)"; ST=$?
check "the same commit installs when it is asked for" "$ST" "0" "$OUT"
check "and the record names the older commit" \
    "$(field commit)" "$(git -C "$REPO" rev-parse HEAD)"
check "and it says it was not compared with main" "$(count_of "$OUT" "without comparing it with main")" "1" "$OUT"

( cd "$REPO" && echo mine > mine.txt && git add mine.txt && git commit -qm mine ) >/dev/null 2>&1
plant_installed
OUT="$(run_install)"; ST=$?
check "a checkout with its own commits that is behind is refused" "$ST" "2" "$OUT"
check "and its command merges, since a fast forward would be refused" \
    "$(count_of "$OUT" "^ *git -C '$REPO' pull --no-rebase origin main\$")" "1" "$OUT"
( cd "$REPO" && git pull -q --no-rebase --no-edit origin main ) >/dev/null 2>&1
OUT="$(run_install)"; ST=$?
check "and that command leaves a checkout that installs, its own commits and all" "$ST" "0" "$OUT"

mv "$REPO.origin" "$REPO.origin-away"
plant_installed
OUT="$(run_install)"; ST=$?
check "main that could not be fetched is refused, never read as up to date" "$ST" "2" "$OUT"
check "and git's own reason is printed" \
    "$(count_of "$OUT" "does not appear to be a git repository")" "1" "$OUT"
check "and it claims nothing about being behind" "$(count_of "$OUT" "commits* behind main")" "0" "$OUT"
check "and nothing was replaced, recorded or unregistered without an answer" "$(untouched)" "untouched"
mv "$REPO.origin-away" "$REPO.origin"

plant_installed
OUT="$(OVATION_GITHUB_UNTIL=1 run_install)"; ST=$?
check "the question to GitHub has a time limit, and one it does not answer in time is refused" \
    "$ST:$(count_of "$OUT" "GITHUB DID NOT ANSWER: git fetch")" "2:1" "$OUT"
check "and nothing was replaced, recorded or unregistered when it did not answer" "$(untouched)" "untouched"

plant_installed
OUT="$(run_install "" --older)"; ST=$?
check "an argument it does not know is refused by name" "$ST:$(count_of "$OUT" "'--older'")" "2:1" "$OUT"
check "and nothing was replaced, recorded or unregistered for it" "$(untouched)" "untouched"

harness_end
