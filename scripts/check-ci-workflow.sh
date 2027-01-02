#!/bin/bash
# The CI workflow carries decisions, and a workflow file is the kind of thing
# nothing else in a repository ever reads.
#
# ovation#143. scripts/build-products.sh was written for CI, on Dan's decision of
# 2026-09-06 that CI BUILDS BOTH configurations, because skipping the build
# dependent suites there would leave the shipping build's bundle assertions
# running on exactly one machine, and those are the assertions that caught a real
# security defect in ovation#9. Then no CI existed: .github/workflows/ was
# absent, `gh run list` returned nothing, and no workflow had ever run.
#
# THESE RULES, EACH BECAUSE ITS FAILURE IS SILENT:
#
#   a timeout on every job   GitHub's default is six hours. A hung job is worse
#                            than a failed one because it cannot be told from a
#                            slow one, and it holds a runner slot for all of it
#                            (L110, L313).
#   every action pinned      `@v4` is a moving tag, which is somebody else's code
#                            running here tomorrow, chosen by them (L25).
#   the documented command   the decision above is a sentence in a header until
#                            something reads it (L407).
#   one run per commit       a workflow on pull requests AND on push to other
#                            branches runs every pull request commit twice, and
#                            nothing fails: it only queues and bills (ovation#304).
#   a named runner image     `ubuntu-latest` is GitHub's choice of image, moved
#                            under the jobs on a date they announce (ovation#663).
#   a pin says its release   a bare commit hash cannot be read, so nobody saw the
#                            checkout pin target a deprecated Node (ovation#663).
#   a verdict per merge      a pull request check that cancels or queues over its
#                            own runs on main loses the verdict on the merge whose
#                            run was dropped (ovation#662).
#   no blocked event         GitHub refuses pull_request_target on a public
#                            repository before any job starts (ovation#1037).
#   a version per package    a pip, npx or npm package with none is whatever came
#                            out last, so a release stops every branch (ovation#1337).
#
# It prints paths, job names and counts. There is nothing here to redact.
set -uo pipefail
# ovation#399: every library is checked by require_lib, which refuses by name,
# rather than carrying on without it. See scripts/lib/require.sh.
. "$(dirname "${BASH_SOURCE[0]}")/lib/require.sh" || exit 70

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="${OVATION_WORKFLOW_DIR:-$REPO_ROOT/.github/workflows}"
# The command Dan decided on, kept as one string so the message can quote the
# thing it is asking for rather than describing it (L399).
WANTED="bash scripts/build-products.sh && bash scripts/run-tests.sh"

if [ ! -d "$DIR" ]; then
  echo "REFUSED: there is no workflow directory at $DIR."
  echo "    This repository decided to have CI (ovation#143), so its absence is a"
  echo "    fault rather than a question nothing here can answer."
  exit 1
fi

FILES=""
for f in "$DIR"/*.yml "$DIR"/*.yaml; do
  [ -f "$f" ] || continue
  FILES="${FILES}${f}
"
done
FILE_COUNT="$(printf '%s' "$FILES" | grep -c . || true)"

if [ "$FILE_COUNT" -eq 0 ]; then
  echo "REFUSED: $DIR holds no workflow file."
  echo "    A directory that exists and is empty is not CI, and a check that"
  echo "    passed over zero files would be indistinguishable from one that"
  echo "    examined a healthy workflow."
  exit 1
fi

problems=0
job_count=0
saw_wanted_command=0

# ONE COMMIT, ONE RUN (ovation#304).
#
# ci.yml ran on a push to every branch AND on pull_request, with its concurrency
# group keyed on github.ref, which is the branch for one event and the pull
# request's merge ref for the other. Neither run cancelled the other, so every
# commit on a branch with an open pull request built both configurations twice,
# and on 2026-09-14 a pull request's jobs sat queued over 25 minutes behind the
# duplicates. After ovation#15 each duplicate bills macOS minutes.
#
# THE RULE IS WRITTEN AS THE REASON (L362): a workflow that runs on pull requests
# may also run on push only to main, the one branch no pull request is opened
# from. A push with no branch filter is every branch. It is asked of every
# workflow file rather than of ci.yml by name, because a workflow copied from
# this one doubles the same way (L30).
#
# LINE SHAPED, like everything above: the top level `on:` block, comment lines
# dropped, in the block form this repository writes and the one line list form.
# A spelling it does not recognise can only be refused too often, never waved
# through, except a push filter it cannot read at all, which is why an
# unfiltered push counts as every branch.
#
# READ ONCE, ASKED TWICE (ovation#662). The same reading answers whether a
# workflow runs twice per pull request commit and whether it runs again on main
# after a merge, so the two questions cannot come to read the trigger block
# differently (L370). It sets the TRIGGER_ globals below.
read_triggers() {
  local line rest item in_on=0 in_push=0 in_branches=0
  local has_pr=0 has_push=0 push_filtered=0 push_elsewhere=0 push_main=0
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [ -n "${line//[[:space:]]/}" ] || continue
    if [ "$in_on" -eq 0 ]; then
      case "$line" in
        "on:"*)
          in_on=1
          rest="${line#on:}"
          case "$rest" in *pull_request*) has_pr=1 ;; esac
          case "$rest" in *push*) has_push=1 ;; esac
          ;;
      esac
      continue
    fi
    # The next top level key ends the block.
    [[ "$line" =~ ^[^[:space:]] ]] && break
    # An event: a key at two spaces.
    if [[ "$line" =~ ^\ \ [a-z_]+: ]]; then
      in_push=0
      in_branches=0
      case "$line" in
        "  pull_request:"*|"  pull_request_target:"*) has_pr=1 ;;
        "  push:"*) has_push=1; in_push=1 ;;
      esac
      continue
    fi
    [ "$in_push" -eq 1 ] || continue
    if [[ "$line" =~ ^\ \ \ \ branches: ]]; then
      push_filtered=1
      rest="${line#*branches:}"
      if [[ "$rest" == *"["* ]]; then
        rest="${rest//[\[\]\'\"]/}"
        for item in ${rest//,/ }; do
          if [ "$item" = "main" ]; then push_main=1; else push_elsewhere=1; fi
        done
      else
        in_branches=1
      fi
    elif [[ "$line" =~ ^\ \ \ \ [a-z_-]+: ]]; then
      in_branches=0
    elif [ "$in_branches" -eq 1 ]; then
      item="${line#*- }"
      item="${item//[\'\"[:space:]]/}"
      if [ "$item" = "main" ]; then push_main=1; else push_elsewhere=1; fi
    fi
  done < "$1"
  TRIGGER_PR=$has_pr
  TRIGGER_PUSH=$has_push
  TRIGGER_PUSH_FILTERED=$push_filtered
  TRIGGER_PUSH_ELSEWHERE=$push_elsewhere
  TRIGGER_PUSH_MAIN=$push_main
}

runs_twice_per_pull_request_commit() {
  read_triggers "$1"
  [ "$TRIGGER_PR" -eq 1 ] && [ "$TRIGGER_PUSH" -eq 1 ] \
    && { [ "$TRIGGER_PUSH_FILTERED" -eq 0 ] || [ "$TRIGGER_PUSH_ELSEWHERE" -eq 1 ]; }
}

# A PULL REQUEST CHECK THAT RUNS AGAIN ON MAIN (ovation#662): its main run is the
# verdict on the merge, the one place two pull requests that were each green
# alone are seen together. A push with no branch filter reaches main too.
judges_each_merge_on_main() {
  read_triggers "$1"
  [ "$TRIGGER_PR" -eq 1 ] && [ "$TRIGGER_PUSH" -eq 1 ] \
    && { [ "$TRIGGER_PUSH_FILTERED" -eq 0 ] || [ "$TRIGGER_PUSH_MAIN" -eq 1 ]; }
}

# THE TWO WAYS A MAIN RUN IS DROPPED, and the one declared exception.
#
# cancel-in-progress cancels the running run when the next merge queues.
# And a concurrency group holds one running and ONE pending run: a newly queued
# run cancels the pending one whatever cancel-in-progress says, so with one
# group for all of main, three merges in quick succession still lose the middle
# verdict. GitHub's documentation says so: "any existing pending job or workflow
# in the same concurrency group will be canceled". So on main the group must be
# one per run, keyed on github.sha or github.run_id.
#
# LINE SHAPED, comment lines dropped, every `group:` and `cancel-in-progress:`
# in the file, which covers a job level block as well as the workflow's. A
# workflow with no concurrency block runs every push on its own and passes.
#
# THE EXCEPTION IS A REASON, NOT A NAME (L362, L675): a check whose main run a
# newer one makes redundant, because the newer one asks the same question of a
# newer main, says so on a line `# ovation-main-runs-superseded: <reason>`, and
# the reason must begin with a word.
MAIN_SUPERSEDED_MARKER='# ovation-main-runs-superseded:'
main_runs_dropped() {
  local file="$1" line value cancels=0 shared_group=0
  CANCEL_RULE=""
  grep -qE "^${MAIN_SUPERSEDED_MARKER}[[:space:]]+[A-Za-z]" "$file" && return 1
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    case "$line" in
      *cancel-in-progress:*)
        value="${line#*cancel-in-progress:}"
        value="${value%%#*}"
        value="$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<< "$value")"
        case "$value" in
          false|"\${{ github.ref != 'refs/heads/main' }}") ;;
          *) cancels=1; CANCEL_RULE="$value" ;;
        esac
        ;;
      *" group:"*)
        case "$line" in
          *github.sha*|*github.run_id*) ;;
          *) shared_group=1 ;;
        esac
        ;;
    esac
  done < "$file"
  DROPPED_BY_CANCEL=$cancels
  DROPPED_BY_SHARED_GROUP=$shared_group
  [ "$cancels" -eq 1 ] || [ "$shared_group" -eq 1 ]
}

while IFS= read -r file; do
  [ -n "$file" ] || continue

  # Jobs are the two space keys under `jobs:`. Nothing here parses YAML properly,
  # and it does not need to: the shapes it asks about are line shaped, and a
  # dependency on a YAML parser would be a tool this repository does not have on
  # every machine that has to run this.
  # WHAT A JOB MUST CARRY, judged in one place for the end of a job and the end of
  # the file alike, so the two exits cannot come to ask different things.
  #
  # A MAC JOB SELECTS THE PINNED XCODE (ovation#270). Both Mac jobs built with the
  # image's default Xcode and nothing named a version, so an image update could
  # move the compiler with no change here and the push gate on Dan's Mac would
  # stop predicting CI. A third Mac job added tomorrow would quietly do the same,
  # which is why this is a rule over every job rather than a line in two.
  finish_job() {
    [ -n "$current_job" ] || return 0
    if [ "$job_has_timeout" -eq 0 ]; then
      echo "NO TIMEOUT: $current_job in $(basename "$file")"
      problems=$((problems+1))
    fi
    if [ "$job_is_mac" -eq 1 ] && [ "$job_selects_xcode" -eq 0 ]; then
      echo "NO PINNED XCODE: $current_job in $(basename "$file")"
      echo "    runs on macOS without running scripts/select-xcode.sh, so it builds"
      echo "    with whatever Xcode the image ships as its default (ovation#270)."
      problems=$((problems+1))
    fi
  }

  in_jobs=0
  current_job=""
  job_has_timeout=0
  job_is_mac=0
  job_selects_xcode=0
  while IFS= read -r line; do
    case "$line" in
      "jobs:"*) in_jobs=1; continue ;;
    esac
    [ "$in_jobs" -eq 1 ] || continue
    # A COMMENT LINE SAYS NOTHING A JOB DOES. The same rule lib/workflow-text.sh
    # applies to the file as a whole (ovation#221): a step commented out is not a
    # step, and a sentence naming the selector is not a selection (L135).
    [[ "$line" =~ ^[[:space:]]*# ]] && continue

    # A two space indented key that is not deeper: a job name.
    if grep -qE '^  [A-Za-z0-9_-]+:[[:space:]]*$' <<< "$line"; then
      finish_job
      current_job="$(printf '%s' "$line" | tr -d ' :')"
      job_count=$((job_count+1))
      job_has_timeout=0
      job_is_mac=0
      job_selects_xcode=0
      continue
    fi
    case "$line" in
      *timeout-minutes:*) job_has_timeout=1 ;;
    esac
    case "$line" in
      *runs-on:*macos*) job_is_mac=1 ;;
    esac
    # A NAMED IMAGE (ovation#663). A `-latest` label is GitHub's choice of image
    # and moves on a date they announce, which turned ubuntu-latest into Ubuntu
    # 26 on 2026-10-19. The Linux job tests real shell behaviour, so a new bash,
    # coreutils, git or flock under it would read as a regression in Ovation. It
    # is the runner's version of a moving action tag (L25), refused the same way.
    case "$line" in
      *runs-on:*latest*)
        label="${line#*runs-on:}"
        label="${label%%#*}"
        label="${label//[[:space:]]/}"
        echo "MOVING RUNNER IMAGE: $current_job in $(basename "$file") runs on $label"
        echo "    a -latest label is GitHub's choice of image, moved under this job"
        echo "    on a date they choose. Name the version, and move to a new one"
        echo "    deliberately (ovation#663)."
        problems=$((problems+1))
        ;;
    esac
    case "$line" in
      *"bash scripts/select-xcode.sh"*) job_selects_xcode=1 ;;
    esac
  done < "$file"
  finish_job

  # Every `uses:` must name a 40 character commit, not a tag or a branch.
  while IFS= read -r used; do
    [ -n "$used" ] || continue
    case "$used" in
      *@*) ;;
      *) echo "UNPINNED: $used in $(basename "$file") names no version at all"
         problems=$((problems+1)); continue ;;
    esac
    ref="${used##*@}"
    if ! grep -qE '^[0-9a-f]{40}$' <<< "$ref"; then
      echo "UNPINNED: $used in $(basename "$file")"
      echo "    a tag or branch is somebody else's choice of what runs here"
      echo "    tomorrow. Pin the commit: gh api repos/<owner>/<repo>/git/ref/tags/<tag>"
      problems=$((problems+1))
    fi
  done < <(grep -oE 'uses:[[:space:]]*[^[:space:]]+' "$file" | sed 's/uses:[[:space:]]*//')

  # A PIN SAYS WHICH RELEASE IT IS (ovation#663). The checkout pin was a bare
  # hash for its whole life, so nothing on the line said it was v4.2.2, a release
  # that targets the Node 20 GitHub deprecated, and the first anyone knew was a
  # warning in a run log. A pin is reviewed by reading it, and a hash cannot be
  # read, so every commit pin carries `# v<release>` on its own line. The release
  # is a claim beside the hash rather than proof of it: resolve the tag to its
  # commit when bumping one (gh api repos/<owner>/<repo>/git/ref/tags/<tag>).
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if ! grep -qE '#[[:space:]]*v[0-9]' <<< "$line"; then
      used="$(grep -oE 'uses:[[:space:]]*[^[:space:]]+' <<< "$line" | sed 's/uses:[[:space:]]*//')"
      echo "PIN NAMES NO RELEASE: $used in $(basename "$file")"
      echo "    a commit hash says nothing a reader can check, such as which release"
      echo "    it is or which Node it targets. Add the release: \`  # vX.Y.Z\`."
      problems=$((problems+1))
    fi
  done < <(grep -E '^[^#]*uses:[[:space:]]*[^[:space:]]+@[0-9a-f]{40}' "$file")

  if [ "$(grep -cE '^[^#]*pull_request_target' "$file")" -gt 0 ]; then
    echo "EVENT GITHUB BLOCKS: $(basename "$file") runs on pull_request_target"
    echo "    GitHub refuses that event on a public repository by default, before any"
    echo "    job starts, and nothing on the pull request says so: 233 runs in a row"
    echo "    were refused here (ovation#1037). Run on push, which GitHub starts"
    echo "    whether or not the pull request conflicts."
    problems=$((problems+1))
  fi

  if runs_twice_per_pull_request_commit "$file"; then
    echo "RUNS TWICE PER PULL REQUEST COMMIT: $(basename "$file")"
    echo "    it runs on pull requests and on push to branches other than main, so"
    echo "    every commit on a branch with an open pull request runs it twice, and"
    echo "    neither run cancels the other (ovation#304). Run on push to main only."
    problems=$((problems+1))
  fi

  if judges_each_merge_on_main "$file" && main_runs_dropped "$file"; then
    if [ "$DROPPED_BY_CANCEL" -eq 1 ]; then
      echo "MAIN RUNS CAN BE CANCELLED: $(basename "$file")"
      echo "    it checks pull requests and runs again on main, and it has"
      echo "    cancel-in-progress: $CANCEL_RULE"
      echo "    which is true on main or cannot be shown to be false there, so the next"
      echo "    merge can cancel the run judging the one before and that merge gets no"
      echo "    verdict (ovation#662). Write false, or cancel only off main:"
      echo "    \${{ github.ref != 'refs/heads/main' }}"
      problems=$((problems+1))
    fi
    if [ "$DROPPED_BY_SHARED_GROUP" -eq 1 ]; then
      echo "ONE CONCURRENCY GROUP FOR ALL OF MAIN: $(basename "$file")"
      echo "    a group holds one running and one pending run, and a newly queued run"
      echo "    cancels the pending one whatever cancel-in-progress says, so three"
      echo "    quick merges lose the middle verdict (ovation#662). Key the group on"
      echo "    github.sha on main, or declare why a newer run supersedes with"
      echo "    $MAIN_SUPERSEDED_MARKER <reason>"
      problems=$((problems+1))
    fi
  fi

  if grep -qF "$WANTED" "$file"; then
    saw_wanted_command=1
  fi
done <<< "$FILES"

if [ "$saw_wanted_command" -eq 0 ]; then
  echo "MISSING THE DOCUMENTED COMMAND: no workflow runs"
  echo "    $WANTED"
  echo "    Dan decided on 2026-09-06 that CI builds BOTH configurations, because"
  echo "    the alternative leaves the shipping build's bundle assertions running"
  echo "    on one machine. A workflow that only runs the suite has quietly taken"
  echo "    the option that decision rejected, and it goes green while doing it."
  problems=$((problems+1))
fi

# ---------------------------------------------------------------------------
# EVERY CHECK A WORKFLOW RUNS IS DECLARED AS ONE SOMETHING RUNS (ovation#214).
#
# scripts/lib/script-roles.tsv says, for every script here, what watches it, and
# scripts/test-preconditions.sh already held ONE direction of that: every script
# declared `workflow` is named by a workflow file. Nothing held the reverse, so
# six scripts run by .github/workflows/ci.yml were declared `tool`, which that
# file defines as "Run by a person on demand". Each carried a reason that was
# true when it was written and had since been answered by gate_check's three
# outcomes (ovation#135), so every entry read as a considered decision while
# describing a state that had changed (L346).
#
# A COMPARISON IN ONE DIRECTION FINDS ONLY WHAT SOMEBODY REMEMBERED TO DECLARE,
# which was never the half that went wrong. Both sides are enumerated from their
# own source and held against each other (L582, L41).
#
# THE ROLES IT ACCEPTS ARE WRITTEN AS THE REASON FOR ACCEPTING THEM (L362): the
# role must name something AUTOMATIC as what runs the check. `workflow` says a
# workflow does and `gated` says the push gate or the preconditions entry point
# does, and the partition test holds a `gated` entry to actually being named by
# one of them, so neither can be claimed to dodge this. Every other role,
# including one nobody has invented yet, refuses: an allow list fails closed and
# a refuse list is silent about whatever it does not mention (L96).
require_lib "$REPO_ROOT/scripts/lib/script-roles.sh"
. "$REPO_ROOT/scripts/lib/script-roles.sh"

# READ FROM STEPS, NOT FROM THE WHOLE FILE. Both workflow files here explain
# themselves at length and name scripts while doing it, and a rule reading every
# line would refuse on a sentence ABOUT a check rather than on a step that runs
# one (L135). What counts as a step's text is decided once, in
# lib/workflow-text.sh, because scripts/test-preconditions.sh asks the reverse
# question of the same files and two readers drift (ovation#221, L370).
require_lib "$REPO_ROOT/scripts/lib/workflow-text.sh"
. "$REPO_ROOT/scripts/lib/workflow-text.sh"
NAMED_CHECKS="$(workflow_step_text "$DIR" | grep -oE 'check-[a-z0-9-]+\.(sh|py)' | sort -u)"
NAMED_COUNT="$(printf '%s' "$NAMED_CHECKS" | grep -c . || true)"

if [ "$NAMED_COUNT" -gt 0 ] && [ ! -f "$SCRIPT_ROLES_TSV" ]; then
  # ONE SIDE OF A COMPARISON MISSING IS NOT AGREEMENT (L345, L98).
  echo "NO INVENTORY TO COMPARE AGAINST: $SCRIPT_ROLES_TSV is not there."
  echo "    $NAMED_COUNT check script(s) are run by a workflow and nothing here can"
  echo "    say whether the inventory agrees about what runs them. A comparison"
  echo "    that could not read one of its two sides is not a pass."
  problems=$((problems+1))
elif [ "$NAMED_COUNT" -gt 0 ]; then
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    role="$(role_of "$name")"
    case "$role" in
      workflow|gated) ;;
      "")
        echo "NO INVENTORY ENTRY: $name is run by a workflow and scripts/lib/script-roles.tsv"
        echo "    declares nothing about it, so nothing can say what watches it."
        echo "    Declare it there, with the reason, beside every other script."
        problems=$((problems+1))
        ;;
      *)
        echo "RUN BY A WORKFLOW, DECLARED AS SOMETHING ELSE: $name is declared '$role'"
        echo "    A workflow file runs it. Only 'workflow' and 'gated' say something"
        echo "    automatic does; 'tool' says a person does, on demand, which is a"
        echo "    different fact and leaves the check looking unwatched."
        problems=$((problems+1))
        ;;
    esac
  done <<< "$NAMED_CHECKS"
fi

if ! UNHEARD="$(python3 - "$DIR" <<'PY'
import os
import re
import sys

OUTPUT = r"steps\.[\w-]+\.outputs\.[\w-]+"
ASKED = re.compile(r"(" + OUTPUT + r")\s*==\s*'(\d+)'")
LEFT_OUT = re.compile(r"(" + OUTPUT + r")\s*!=\s*'(\d+)'")
for name in sorted(os.listdir(sys.argv[1])):
    if not name.endswith((".yml", ".yaml")):
        continue
    with open(os.path.join(sys.argv[1], name), encoding="utf-8") as handle:
        lines = [line.strip() for line in handle if not line.lstrip().startswith("#")]
    asked = {found for line in lines for found in ASKED.findall(line)}
    heard = set()
    for line in lines:
        condition = re.fullmatch(r"(?:- )?if:\s*(.+)", line)
        parts = [LEFT_OUT.fullmatch(part.strip()) for part in condition.group(1).split("&&")] if condition else []
        if (parts and all(parts) and len({part.group(1) for part in parts}) == 1
                and all(part.groups() in asked for part in parts)):
            heard.add(parts[0].group(1))
    for output in sorted({output for output, _ in asked} - heard):
        print(name, output)
PY
)"; then
  echo "CANNOT MEASURE: which outcomes each workflow hears could not be read."
  [ "$problems" -eq 0 ] || exit 1
  exit 4
fi
while read -r name output; do
  [ -n "$name" ] || continue
  echo "AN OUTCOME NOTHING HEARS: $name reads $output and lists the values it acts on,"
  echo "    with no step for the rest. A check that could not start, a missing file"
  echo "    among them, then passes green having compared nothing. Give the last step"
  echo "    a condition that leaves out only the values other steps take, each written"
  echo "    as $output != '<value>' and joined by &&."
  problems=$((problems+1))
done <<< "$UNHEARD"

if ! LOOSE="$(python3 - "$DIR" <<'PY'
import os
import re
import sys

FETCHES = (
    (re.compile(r"\bpip3?\s+install\b([^;&|]*)"), re.compile(r".==\d"), "==", None),
    (re.compile(r"\bnpx\s([^;&|]*)"), re.compile(r".@\d"), "@", 1),
    (re.compile(r"\bnpm\s+(?:install|i)\b([^;&|]*)"), re.compile(r".@\d"), "@", None),
)
LISTED_IN_A_FILE = {"-r", "--requirement", "-c", "--constraint"}


def packages(words):
    named, skip = [], False
    for word in words:
        if skip or word.startswith(("-", ".", "/")):
            skip = word in LISTED_IN_A_FILE
            continue
        named.append(word.strip("'\""))
    return named


for name in sorted(os.listdir(sys.argv[1])):
    if not name.endswith((".yml", ".yaml")):
        continue
    with open(os.path.join(sys.argv[1], name), encoding="utf-8") as handle:
        lines = [line.split(" #")[0] for line in handle if not line.lstrip().startswith("#")]
    for line in lines:
        for fetch, versioned, joint, how_many in FETCHES:
            for found in fetch.findall(line):
                for package in packages(found.split())[:how_many]:
                    if not versioned.search(package):
                        print(name, package, joint)
PY
)"; then
  echo "CANNOT MEASURE: which packages the workflows fetch could not be read."
  [ "$problems" -eq 0 ] || exit 1
  exit 4
fi
while read -r name package joint; do
  [ -n "$name" ] || continue
  echo "NO VERSION: $name fetches $package and names no version, so each run takes"
  echo "    whatever was released last, and a release can stop every branch overnight."
  echo "    Name the version it works with: $package$joint<version>"
  problems=$((problems+1))
done <<< "$LOOSE"

# DOES IT PARSE AT ALL (ovation#155). Everything above reads lines, which is the
# right shape for the questions it asks and is blind to the one failure that
# costs the most: a workflow file GitHub cannot parse runs no jobs, reports a
# failure with no log, and looks from `gh run list` exactly like a job that ran
# and failed. That is how the liveness workflow shipped broken: an unindented
# line inside a `run: |` block ended the block scalar.
#
# THE PARSER IS WHATEVER THIS MACHINE HAS. Ruby ships with macOS and with every
# ubuntu runner; python's yaml module is not in the standard library and is only
# used if it is there. A machine with NEITHER answers CANNOT MEASURE rather than
# passing, because a check that examined nothing must never read as one that
# found nothing wrong (L98).
parse_with_ruby() { ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$1" 2>&1; }
parse_with_python() { python3 -c 'import sys,yaml; yaml.safe_load(open(sys.argv[1]))' "$1" 2>&1; }

PARSER=""
if command -v ruby >/dev/null 2>&1 && ruby -ryaml -e 'exit 0' >/dev/null 2>&1; then
  PARSER="ruby"
elif python3 -c 'import yaml' >/dev/null 2>&1; then
  PARSER="python"
fi

if [ -z "$PARSER" ]; then
  echo "CANNOT MEASURE: no YAML parser on this machine, so whether the workflow"
  echo "    files PARSE was not checked. Everything else above was."
  echo "    A workflow GitHub cannot parse runs no jobs and reports a failure with"
  echo "    no log, which is the one failure the line checks above cannot see."
  [ "$problems" -eq 0 ] || exit 1
  exit 2
fi

while IFS= read -r file; do
  [ -n "$file" ] || continue
  case "$PARSER" in
    ruby) error="$(parse_with_ruby "$file")" ;;
    python) error="$(parse_with_python "$file")" ;;
  esac
  if [ -n "$error" ]; then
    echo "DOES NOT PARSE: $(basename "$file")"
    printf '%s\n' "$error" | sed 's/^/    /' | head -5
    echo "    A workflow file GitHub cannot parse runs NO jobs at all, and reports"
    echo "    a failure with no log to read."
    problems=$((problems+1))
  fi
done <<< "$FILES"

echo "examined $FILE_COUNT workflow file(s) and $job_count job(s) under $DIR"
echo "    $NAMED_COUNT check script(s) named by a step, held against the inventory"
echo "    parsed with: $PARSER"
[ "$problems" -eq 0 ] || exit 1
exit 0
