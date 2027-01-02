#!/usr/bin/env bash
# Tests for check-launch-sequence-wired.sh (ovation#88).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="${REPO_ROOT}/scripts/check-launch-sequence-wired.sh"

PASSED=0
FAILED=0
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# WHAT THE GUARD SAID IS KEPT (ovation#540). run_on answers with the status and
# leaves the guard's own words in a file, because it runs inside `$(...)` and a
# variable set there never reaches this shell; a failing check prints them, so a
# red case carries the guard's reason rather than two numbers.
SAID="${WORK}/guard-said.txt"
check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "${expected}" == "${actual}" ]]; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    echo "  FAIL: ${name}: expected exit ${expected}, got ${actual}"
    [[ -s "${SAID}" ]] && sed 's/^/        /' "${SAID}" | head -n 40
  fi
  : > "${SAID}"
}

run_on() {
  OVATION_ENTRY_POINT="$1" python3 "${GUARD}" > "${SAID}" 2>&1
  echo $?
}

# 0: the real entry point, which is the positive control. Without it every case
# below could pass while the guard was broken in a way that refuses everything.
check "the real entry point passes" 0 "$(run_on "${REPO_ROOT}/Ovation/App/OvationApp.swift")"

# 1: an entry point that never builds the sequence. This is the state the app
# was actually in, so the fixture is the defect rather than an invention.
cat > "${WORK}/unwired.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        store.load()
    }
}
SWIFT
check "an entry point that never builds it is refused" 1 "$(run_on "${WORK}/unwired.swift")"

# 3: built and never run. The parts present and the protection absent, which is
# the shape that reads most like working code.
cat > "${WORK}/built-not-run.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let sequence = StoreLaunchSequence(storeURL: url, problems: store)
        _ = sequence
    }
}
SWIFT
check "built and never run is its own refusal" 3 "$(run_on "${WORK}/built-not-run.swift")"

# 4: no file at all. Nothing scanned is not a pass (L98).
check "a missing entry point is refused, not passed" 4 "$(run_on "${WORK}/absent.swift")"

# 4: a file that is no longer the entry point. The guard has lost its subject
# and says so rather than reporting the tree clean.
cat > "${WORK}/no-main.swift" <<'SWIFT'
// The @main type is in another file now.
struct SomeOtherType {
    func run() {}
}
SWIFT
check "a file with no @main is refused as the wrong subject" 4 "$(run_on "${WORK}/no-main.swift")"

# A MENTION IS NOT A CALL. A file that only talks about the sequence in a
# comment must not satisfy the guard, or the first person to remove the wiring
# and explain why in a comment passes it (L103).
cat > "${WORK}/comment-only.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        // We used to build a StoreLaunchSequence( here and call .run(now: Date())
        // but it was removed. See ovation#88.
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
    }
}
SWIFT
check "a sequence mentioned only in a comment does not satisfy it" 1 "$(run_on "${WORK}/comment-only.swift")"

cat > "${WORK}/block-comment-only.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        /* let sequence = StoreLaunchSequence(store: store)
           sequence.run(now: Date()) /* removed, see ovation#88 */
           sequence.report() */
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
    }
}
SWIFT
check "nor does one written only inside a block comment, with another nested in it" 1 "$(run_on "${WORK}/block-comment-only.swift")"

# 11: ovation#84. An entry point that runs the sequence perfectly and never asks
# whether another copy of Ovation is already running. Two copies over one store
# are two writers of the same invoices, and every serialized writer Ovation has
# serializes within ONE process, so nothing inside them can see the other.
cat > "${WORK}/no-second-copy-check.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        if let storeURL = StoreLocation.liveStoreURL() {
            StoreLaunchSequence(storeURL: storeURL, problems: store).run(now: Date())
        }
    }
}
SWIFT
check "an entry point that never asks about a second copy is refused" 11 \
    "$(run_on "${WORK}/no-second-copy-check.swift")"

# 11, the other half and the more likely one: it ASKS and runs anyway. Standing
# aside after checkpointing, backing up and opening is standing aside after doing
# the dangerous part.
cat > "${WORK}/asks-and-ignores.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict
        if let storeURL = StoreLocation.liveStoreURL() {
            StoreLaunchSequence(storeURL: storeURL, problems: store).run(now: Date())
        }
    }
}
SWIFT
check "an entry point that asks and never reads the answer is refused too" 11 \
    "$(run_on "${WORK}/asks-and-ignores.swift")"

# 5, ovation#162. THE EXPORT CONTROL IS WIRED, or it is a dead menu item. The
# command runs an export over the store this sequence opened, and the only way it
# can have that store is `onOpened`: opening a second container would be a second
# writer over one file, which is what case 11 above exists to prevent. Nothing
# else can assert this, for the same reason nothing else can assert the sequence
# is run at all, because @main is the one file no test in the suite compiles.
cat > "${WORK}/never-takes-the-store.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        if verdict.mayRun, let storeURL = StoreLocation.liveStoreURL() {
            StoreLaunchSequence(storeURL: storeURL, problems: store).run(now: Date())
        }
    }
}
SWIFT
check "an entry point that never takes the opened store is refused" 5 \
    "$(run_on "${WORK}/never-takes-the-store.swift")"

# And one that does, so the rule above is not bought by refusing everything (L1).
#
# RETARGETED IN ovation#246, NOT WEAKENED. This fixture ran the sequence inside
# init, which the guard now refuses: the launch runs from a task once the window
# exists. The claim it makes, that taking the opened store passes, is unchanged,
# so the fixture moves to the shape the entry point actually has (L430).
cat > "${WORK}/takes-the-store.swift" <<'SWIFT'
@main
struct OvationApp: App {
    @State private var hasLaunched = false
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict.mayRun
    }
    var body: some Scene {
        Settings { SettingsView(backups: BackupSettingsPresenter()) }
        Window("x", id: "x") {
            RootView(signIn: sentFolderCheck?.signIn,
                     loadSignature: { _ in await sentFolderCheck?.lookIfSignedInSince() })
                .task {
                    guard !hasLaunched else { return }
                    hasLaunched = true
                    if let storeURL = StoreLocation.liveStoreURL() {
                        var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
                        sequence.onOpened = { opened.container = $0 }
                        sequence.takeBackup = { now, demand in
                            _ = await BlockingWork.run { true }
                            return .taken(storeURL)
                        }
                        sequence.reverifyAnArchive = { now in
                            _ = await BlockingWork.run { true }
                            return .nothingToCheck
                        }
                        await sequence.run(now: Date())
                        let check = SentFolderCheck(over: container, problems: store, now: Date.init)
                        sentFolderCheck = check
                        check.start()
                    }
                }
        }
    }
}
SWIFT
check "and one that takes it passes" 0 \
    "$(run_on "${WORK}/takes-the-store.swift")"

# ---------------------------------------------------------------------------
# IT RUNS FROM A TASK, AND ONCE (ovation#246). The sequence used to run inside
# init, before any window existed, so a slow backup and an app that would not
# start looked identical and there was nowhere to say which. Both halves live in
# the one file no test can compile, which is why they are checked here.
# ---------------------------------------------------------------------------
cat > "${WORK}/runs-in-init.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        if verdict.mayRun, let storeURL = StoreLocation.liveStoreURL() {
            var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
            sequence.onOpened = { opened.container = $0 }
            sequence.run(now: Date())
        }
    }
}
SWIFT
check "an entry point that runs the launch in init, with no window, is refused" 6 \
    "$(run_on "${WORK}/runs-in-init.swift")"

cat > "${WORK}/task-with-no-guard.swift" <<'SWIFT'
@main
struct OvationApp: App {
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict.mayRun
    }
    var body: some Scene {
        Settings { SettingsView(backups: BackupSettingsPresenter()) }
        Window("x", id: "x") {
            RootView(signIn: sentFolderCheck?.signIn,
                     loadSignature: { _ in await sentFolderCheck?.lookIfSignedInSince() })
                .task {
                    if let storeURL = StoreLocation.liveStoreURL() {
                        var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
                        sequence.onOpened = { opened.container = $0 }
                        await sequence.run(now: Date())
                    }
                }
        }
    }
}
SWIFT
check "a launch that can run twice is refused, because that is two writers" 6 \
    "$(run_on "${WORK}/task-with-no-guard.swift")"

cat > "${WORK}/task-guarded.swift" <<'SWIFT'
@main
struct OvationApp: App {
    @State private var hasLaunched = false
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict.mayRun
    }
    var body: some Scene {
        Settings { SettingsView(backups: BackupSettingsPresenter()) }
        Window("x", id: "x") {
            RootView(signIn: sentFolderCheck?.signIn,
                     loadSignature: { _ in await sentFolderCheck?.lookIfSignedInSince() })
                .task {
                    guard !hasLaunched else { return }
                    hasLaunched = true
                    if let storeURL = StoreLocation.liveStoreURL() {
                        var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
                        sequence.onOpened = { opened.container = $0 }
                        sequence.takeBackup = { now, demand in
                            _ = await BlockingWork.run { true }
                            return .taken(storeURL)
                        }
                        sequence.reverifyAnArchive = { now in
                            _ = await BlockingWork.run { true }
                            return .nothingToCheck
                        }
                        await sequence.run(now: Date())
                        let check = SentFolderCheck(over: container, problems: store, now: Date.init)
                        sentFolderCheck = check
                        check.start()
                    }
                }
        }
    }
}
SWIFT
# And the control, so the two refusals above are not bought by refusing
# everything (L159).
cat > "${WORK}/heavy-on-the-main-actor.swift" <<'SWIFT'
@main
struct OvationApp: App {
    @State private var hasLaunched = false
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict.mayRun
    }
    var body: some Scene {
        Settings { SettingsView(backups: BackupSettingsPresenter()) }
        Window("x", id: "x") {
            RootView(signIn: sentFolderCheck?.signIn,
                     loadSignature: { _ in await sentFolderCheck?.lookIfSignedInSince() })
                .task {
                    guard !hasLaunched else { return }
                    hasLaunched = true
                    if let storeURL = StoreLocation.liveStoreURL() {
                        var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
                        sequence.onOpened = { opened.container = $0 }
                        await sequence.run(now: Date())
                    }
                }
        }
    }
}
SWIFT
check "a launch whose heavy work stays on the main actor is refused" 6 \
    "$(run_on "${WORK}/heavy-on-the-main-actor.swift")"

check "a guarded launch that sends the heavy work away passes" 0 \
    "$(run_on "${WORK}/task-guarded.swift")"

# ovation#507. THE BACKUP'S OWN HELPERS SEND IT AWAY TOO. The launch reaches
# BlockingWork through LaunchBackupOutcome, which sizes the wait for what is
# copied, so a launch written that way sends the heavy work away as surely as
# one calling BlockingWork itself, and refusing it would be the guard firing on
# the correct wiring.
sed '/takeBackup = /,/}/ s/_ = await BlockingWork.run { true }/_ = try await LaunchBackupOutcome.run(measuring: { .init(files: 0, bytes: 0) }) { .taken(storeURL) }/' \
    "${WORK}/task-guarded.swift" > "${WORK}/through-the-backup-helper.swift"
check "a launch whose backup goes through LaunchBackupOutcome passes" 0 \
    "$(run_on "${WORK}/through-the-backup-helper.swift")"
sed '/reverifyAnArchive = /,/}/ s/_ = await BlockingWork.run { true }/_ = await LaunchBackupOutcome.reverify(measuring: { .init(files: 0, bytes: 0) }) { .nothingToCheck }/' \
    "${WORK}/task-guarded.swift" > "${WORK}/through-the-recheck-helper.swift"
check "a launch whose re-check goes through LaunchBackupOutcome passes" 0 \
    "$(run_on "${WORK}/through-the-recheck-helper.swift")"

# EACH HEAVY STEP IS JUDGED IN ITS OWN CLOSURE (ovation#559). The rule was one
# match anywhere in the file, so from ovation#505 until ovation#507 the backup
# passed on the re-check's BlockingWork line rather than its own (L135). Each
# closure the sequence is given must now reach BlockingWork or a
# LaunchBackupOutcome helper inside its own body, and the refusal names which.
said_on() {
  OVATION_ENTRY_POINT="$1" python3 "${GUARD}" 2>&1 >/dev/null
}
mentions() {
  if grep -q -- "$2" <<< "$1"; then echo yes; else echo no; fi
}
sed '/takeBackup = /,/}/ s/_ = await BlockingWork.run { true }/let attempt = try service().attemptBackup(demand, now: now)/' \
    "${WORK}/task-guarded.swift" > "${WORK}/backup-on-the-main-actor.swift"
check "a backup kept on the main actor is refused though the re-check leaves it" 6 \
    "$(run_on "${WORK}/backup-on-the-main-actor.swift")"
check "and the refusal names the backup (1 = yes)" 1 \
    "$(mentions "$(said_on "${WORK}/backup-on-the-main-actor.swift")" "takeBackup" | grep -c yes)"
sed '/reverifyAnArchive = /,/}/ s/_ = await BlockingWork.run { true }/let result = service.reverifyOneArchive(now: now)/' \
    "${WORK}/task-guarded.swift" > "${WORK}/recheck-on-the-main-actor.swift"
check "a re-check kept on the main actor is refused though the backup leaves it" 6 \
    "$(run_on "${WORK}/recheck-on-the-main-actor.swift")"
check "and the refusal names the re-check (1 = yes)" 1 \
    "$(mentions "$(said_on "${WORK}/recheck-on-the-main-actor.swift")" "reverifyAnArchive" | grep -c yes)"
# AND ON THE REAL ENTRY POINT, which is the state ovation#505 left: its backup
# no longer reaching the helper while the re-check still does. The whole file
# rule passed exactly this.
sed 's/return try await LaunchBackupOutcome\.run(/return try await backupOnTheMainActor(/' \
    "${REPO_ROOT}/Ovation/App/OvationApp.swift" > "${WORK}/real-backup-on-the-main-actor.swift"
check "the real entry point with its backup moved onto the main actor is refused" 6 \
    "$(run_on "${WORK}/real-backup-on-the-main-actor.swift")"
# A HEAVY CALL AFTER THE CLOSURE DOES NOT COUNT FOR IT. The closure ends at its
# own closing brace, so BlockingWork written just below it is a neighbour.
sed '/takeBackup = /,/}/ s/_ = await BlockingWork.run { true }/let attempt = try service().attemptBackup(demand, now: now)/' \
    "${WORK}/task-guarded.swift" \
  | sed 's/^                        await sequence.run(now: Date())$/                        _ = await BlockingWork.run { true }\
                        await sequence.run(now: Date())/' > "${WORK}/heavy-call-beside-the-closure.swift"
check "a BlockingWork call beside the backup closure does not stand in for it" 6 \
    "$(run_on "${WORK}/heavy-call-beside-the-closure.swift")"
# A CLOSURE THAT CANNOT BE FOUND IS NOT JUDGED CLEAN. Both are required by the
# sequence's initializer, so an entry point that gives neither where this can
# see it has moved them somewhere this guard does not read (L98).
sed '/reverifyAnArchive = /,/^                        }$/d' "${WORK}/task-guarded.swift" \
    > "${WORK}/no-recheck-given.swift"
check "an entry point whose re-check closure cannot be found is refused" 6 \
    "$(run_on "${WORK}/no-recheck-given.swift")"
check "and the refusal says it was not found (1 = yes)" 1 \
    "$(mentions "$(said_on "${WORK}/no-recheck-given.swift")" "reverifyAnArchive" | grep -c yes)"

# ---------------------------------------------------------------------------
# THE SETTINGS PANE IS REACHABLE (ovation#231, ovation#247). Both presenters
# shipped with passing tests and nothing presented either, so a folder could not
# be chosen and no backup was ever taken. A surface nothing presents is invisible
# to every test that is not about presenting it (L3, L546).
# ---------------------------------------------------------------------------
cat > "${WORK}/no-settings.swift" <<'SWIFT'
@main
struct OvationApp: App {
    @State private var hasLaunched = false
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict.mayRun
    }
    var body: some Scene {
        Window("x", id: "x") {
            RootView(signIn: sentFolderCheck?.signIn,
                     loadSignature: { _ in await sentFolderCheck?.lookIfSignedInSince() })
                .task {
                    guard !hasLaunched else { return }
                    hasLaunched = true
                    if let storeURL = StoreLocation.liveStoreURL() {
                        var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
                        sequence.onOpened = { opened.container = $0 }
                        sequence.takeBackup = { now, demand in
                            _ = await BlockingWork.run { true }
                            return .taken(storeURL)
                        }
                        sequence.reverifyAnArchive = { now in
                            _ = await BlockingWork.run { true }
                            return .nothingToCheck
                        }
                        await sequence.run(now: Date())
                    }
                }
        }
    }
}
SWIFT
check "an entry point with no Settings scene is refused" 7 \
    "$(run_on "${WORK}/no-settings.swift")"

cat > "${WORK}/settings-without-the-pane.swift" <<'SWIFT'
@main
struct OvationApp: App {
    @State private var hasLaunched = false
    init() {
        let store = ProblemsStore(journal: InMemoryProblemsJournal())
        let verdict = SecondInstance.check(executablePath: "x", runningPIDs: { _ in [] })
        _ = verdict.mayRun
    }
    var body: some Scene {
        Settings { Text("nothing here") }
        Window("x", id: "x") {
            RootView(signIn: sentFolderCheck?.signIn,
                     loadSignature: { _ in await sentFolderCheck?.lookIfSignedInSince() })
                .task {
                    guard !hasLaunched else { return }
                    hasLaunched = true
                    if let storeURL = StoreLocation.liveStoreURL() {
                        var sequence = StoreLaunchSequence(storeURL: storeURL, problems: store)
                        sequence.onOpened = { opened.container = $0 }
                        sequence.takeBackup = { now, demand in
                            _ = await BlockingWork.run { true }
                            return .taken(storeURL)
                        }
                        sequence.reverifyAnArchive = { now in
                            _ = await BlockingWork.run { true }
                            return .nothingToCheck
                        }
                        await sequence.run(now: Date())
                    }
                }
        }
    }
}
SWIFT
check "a Settings scene that never builds the backups pane is refused too" 7 \
    "$(run_on "${WORK}/settings-without-the-pane.swift")"

sed '/SentFolderCheck(/,/check.start()/d' "${WORK}/task-guarded.swift" > "${WORK}/no-sent-folder-check.swift"
check "an entry point that never builds the sent folder check is refused" 8 \
    "$(run_on "${WORK}/no-sent-folder-check.swift")"
sed '/^ *check.start()$/d' "${WORK}/task-guarded.swift" > "${WORK}/sent-folder-check-never-started.swift"
check "one that builds it and never starts it is refused" 8 \
    "$(run_on "${WORK}/sent-folder-check-never-started.swift")"
sed 's/^\( *\)check.start()$/\1other.start()/' "${WORK}/task-guarded.swift" > "${WORK}/another-object-started.swift"
check "another object's start does not answer for it" 8 \
    "$(run_on "${WORK}/another-object-started.swift")"
sed 's/^\( *\)check.start()$/\1\/\/ check.start() runs from somewhere else/' "${WORK}/task-guarded.swift" \
    > "${WORK}/started-in-a-comment.swift"
check "a start written only in a comment does not count" 8 \
    "$(run_on "${WORK}/started-in-a-comment.swift")"
sed 's/RootView(signIn: sentFolderCheck?.signIn/RootView(signIn: nil/' "${WORK}/task-guarded.swift" \
    > "${WORK}/window-given-no-sign-in.swift"
check "an entry point that hands the window no sign in is refused" 9 \
    "$(run_on "${WORK}/window-given-no-sign-in.swift")"
sed 's/RootView(signIn: sentFolderCheck?.signIn/RootView(signIn: other?.signIn/' "${WORK}/task-guarded.swift" \
    > "${WORK}/window-given-another-sign-in.swift"
check "another object's sign in does not answer for it" 9 \
    "$(run_on "${WORK}/window-given-another-sign-in.swift")"
sed '/^ *sentFolderCheck = check$/d' "${WORK}/task-guarded.swift" > "${WORK}/sent-folder-check-not-kept.swift"
check "a sign in read from where the built check was never kept is refused" 9 \
    "$(run_on "${WORK}/sent-folder-check-not-kept.swift")"
sed -e 's/let check = SentFolderCheck(/sentFolderCheck = SentFolderCheck(/' -e '/^ *sentFolderCheck = check$/d' \
    -e 's/^\( *\)check.start()$/\1sentFolderCheck?.start()/' "${WORK}/task-guarded.swift" > "${WORK}/kept-as-it-is-built.swift"
check "a check kept under its own name as it is built hands on its sign in" 0 \
    "$(run_on "${WORK}/kept-as-it-is-built.swift")"
sed 's/RootView(signIn: sentFolderCheck?.signIn/Footer(signIn: sentFolderCheck?.signIn); RootView(signIn: nil/' \
    "${WORK}/task-guarded.swift" > "${WORK}/another-view-given-the-sign-in.swift"
check "the sign in handed to another view does not answer for the window" 9 \
    "$(run_on "${WORK}/another-view-given-the-sign-in.swift")"
sed 's/await sentFolderCheck?.lookIfSignedInSince()/nil/' "${WORK}/task-guarded.swift" > "${WORK}/review-sign-in-starts-no-look.swift"
check "a sign in from the review sheet that starts no look is refused" 10 \
    "$(run_on "${WORK}/review-sign-in-starts-no-look.swift")"
sed 's/await sentFolderCheck?.lookIfSignedInSince()/await other?.lookIfSignedInSince()/' "${WORK}/task-guarded.swift" \
    > "${WORK}/review-sign-in-asks-another.swift"
check "another object's look does not answer for it" 10 \
    "$(run_on "${WORK}/review-sign-in-asks-another.swift")"
sed -e 's/await sentFolderCheck?.lookIfSignedInSince()/nil/' \
    -e 's/^\( *\)check.start()$/\1check.start(); await sentFolderCheck?.lookIfSignedInSince()/' \
    "${WORK}/task-guarded.swift" > "${WORK}/look-asked-somewhere-else.swift"
check "the kept check's look asked for outside the review's sign in does not answer for it" 10 \
    "$(run_on "${WORK}/look-asked-somewhere-else.swift")"

echo "launch sequence wiring tests: ${PASSED} passed, ${FAILED} failed"
[[ "${FAILED}" -eq 0 ]]
