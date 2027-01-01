#!/bin/bash
# The suite for scripts/check-migration-stages.sh.
#
# ovation#119. Every case runs against a THROWAWAY schema file through the
# script's own seam, and the real one is checked once, deliberately, because a
# seam that hides the real path from every test leaves the real path untested
# (L246).
#
# THE CASE THE GUARD EXISTS FOR IS PLANTED HERE, more than once: a version added
# with no stage, and a stage naming a pair that is not a step. A source level
# scanner is easy to get subtly wrong in a way that matches nothing, so it is
# seen to fail before it is trusted (L1).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "migration stage tests" 22

TARGET="scripts/check-migration-stages.sh"
require_target "$TARGET"
harness_temp_dir WORK

run_on() { OVATION_SCHEMA_FILE="$1" "./$TARGET" 2>&1; }
status_on() {
    OVATION_SCHEMA_FILE="$1" "./$TARGET"
}

# ONE VERSION, NO STAGES: correct while it lasts, and it must not be reported as
# a chain that was verified. It stopped being today's shape on 2026-09-19, when
# ovation#382 added version 2, so it is held here as a FIXTURE rather than as a
# description of the real file, which is where it used to be asserted (L373).
ONE="$WORK/one.swift"
cat > "$ONE" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [OvationSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
SWIFT
check_exit "one version with no stages passes" 0 status_on "$ONE"
check "and it says there was no chain to check, rather than implying one was verified" \
    "$(run_on "$ONE" | grep -c 'no chain to check')" "1"

# Two versions, correctly carried.
TWO="$WORK/two.swift"
cat > "$TWO" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self]
    }
    static var stages: [MigrationStage] {
        [MigrationStage.lightweight(fromVersion: OvationSchemaV1.self,
                                    toVersion: OvationSchemaV2.self)]
    }
}
SWIFT
check_exit "two versions with the step between them covered passes" 0 status_on "$TWO"
check "and it says WHICH chain it verified" \
    "$(run_on "$TWO" | grep -c 'OvationSchemaV1 to OvationSchemaV2')" "1"

# THE CASE THE GUARD EXISTS FOR. A second version added, stages left empty.
UNCOVERED="$WORK/uncovered.swift"
cat > "$UNCOVERED" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self]
    }
    static var stages: [MigrationStage] { [] }
}
SWIFT
check_exit "a version added with no stage is refused" 1 status_on "$UNCOVERED"
COMMENTED="$WORK/commented.swift"
cat > "$COMMENTED" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self]
    }
    static var stages: [MigrationStage] {
        [/* MigrationStage.lightweight(fromVersion: OvationSchemaV1.self,
                                       toVersion: OvationSchemaV2.self) */]
    }
}
SWIFT
check_exit "and so is one whose only stage is written in a comment" 1 status_on "$COMMENTED"
check "and the refusal names the step nothing carries" \
    "$(run_on "$UNCOVERED" | grep -c 'OvationSchemaV1 to OvationSchemaV2')" "1"
check "and says what the symptom would be, which is not a crash" \
    "$(run_on "$UNCOVERED" | grep -c 'opens a store that looks fine')" "1"

# Three versions, two stages, both steps covered.
THREE="$WORK/three.swift"
cat > "$THREE" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self, OvationSchemaV3.self]
    }
    static var stages: [MigrationStage] {
        [
            MigrationStage.lightweight(fromVersion: OvationSchemaV1.self,
                                       toVersion: OvationSchemaV2.self),
            MigrationStage.custom(fromVersion: OvationSchemaV2.self,
                                  toVersion: OvationSchemaV3.self,
                                  willMigrate: nil, didMigrate: nil),
        ]
    }
}
SWIFT
check_exit "three versions with both steps covered passes" 0 status_on "$THREE"

# Three versions, only the first step carried. The count alone catches this, and
# it is a different fixture from the two version one so the count and the pairing
# are not proved by one case.
GAP="$WORK/gap.swift"
cat > "$GAP" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self, OvationSchemaV3.self]
    }
    static var stages: [MigrationStage] {
        [MigrationStage.lightweight(fromVersion: OvationSchemaV1.self,
                                    toVersion: OvationSchemaV2.self)]
    }
}
SWIFT
check_exit "a chain missing its last step is refused" 1 status_on "$GAP"
check "and it names the step that is missing, not the one that is there" \
    "$(run_on "$GAP" | grep -c 'OvationSchemaV2 to OvationSchemaV3')" "1"

# A stage that is present but does not name a step in the chain. Same count, so
# counting alone would pass it: this is what makes the pairing check load bearing.
SKIPPING="$WORK/skipping.swift"
cat > "$SKIPPING" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self, OvationSchemaV3.self]
    }
    static var stages: [MigrationStage] {
        [
            MigrationStage.lightweight(fromVersion: OvationSchemaV1.self,
                                       toVersion: OvationSchemaV3.self),
            MigrationStage.lightweight(fromVersion: OvationSchemaV2.self,
                                       toVersion: OvationSchemaV3.self),
        ]
    }
}
SWIFT
check_exit "a stage that jumps a version is its own outcome" 3 status_on "$SKIPPING"
check "and it is NOT reported as a missing stage" \
    "$(run_on "$SKIPPING" | grep -c 'UNCOVERED')" "0"

# A stage written backwards. The right number of stages naming the right two
# versions, and it carries nothing.
BACKWARDS="$WORK/backwards.swift"
cat > "$BACKWARDS" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self]
    }
    static var stages: [MigrationStage] {
        [MigrationStage.lightweight(fromVersion: OvationSchemaV2.self,
                                    toVersion: OvationSchemaV1.self)]
    }
}
SWIFT
check_exit "a stage written in the wrong direction is refused" 3 status_on "$BACKWARDS"

# Nothing to scan is not a pass.
check_exit "a missing schema file cannot measure" 2 status_on "$WORK/nowhere.swift"

NOPLAN="$WORK/noplan.swift"
cat > "$NOPLAN" <<'SWIFT'
enum OvationSchema {
    static let models: [any PersistentModel.Type] = [Invoice.self]
}
SWIFT
check_exit "a file with no migration plan in it cannot measure" 2 status_on "$NOPLAN"

EMPTY="$WORK/empty.swift"
cat > "$EMPTY" <<'SWIFT'
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [] }
    static var stages: [MigrationStage] { [] }
}
SWIFT
check_exit "a plan naming no versions at all cannot measure" 2 status_on "$EMPTY"

# The real file, so the seam is not the only thing ever exercised.
check_exit "the real schema file passes" 0 env OVATION_SCHEMA_FILE= "./$TARGET"
# DERIVED FROM THE FILE, never a number written here. This used to assert the
# literal "1 schema version" against the real schema, so the day a second version
# arrived the case failed while nothing was wrong: its premise was that the change
# had not been made yet, and shipping the change consumed it (L373, L63). Counted
# from the versions the file declares, it goes on measuring at any number.
REAL_SCHEMA="Ovation/Persistence/OvationSchema.swift"
REAL_VERSIONS="$(grep -c '^enum OvationSchemaV[0-9]*: VersionedSchema' "$REAL_SCHEMA")"
check "the real schema declares at least one version, so this case measures something" \
    "$([ "$REAL_VERSIONS" -ge 1 ] && echo yes || echo no)" "yes"
check "and the guard reports every version the real schema file declares" \
    "$(./$TARGET | grep -cE "^OK: $REAL_VERSIONS schema versions?,")" "1"


# A CHECK THAT STOPPED HAS NOT MADE ITS FINDING (ovation#1294). An error it did
# not expect answers 4 with the kind of error, never python's own 1.
check_unexpected_error main "./$TARGET"

harness_end
