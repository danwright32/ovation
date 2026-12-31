// ovation#60. The one list of what the store holds, and the one way to open it.
//
// EVERY MODEL TYPE IS NAMED HERE. A type missing from this list is simply absent
// from the store: SwiftData does not complain, it just has no table for it, and
// the first symptom is a fetch that returns nothing (L96). `models` is therefore
// checked against the sources by a script rather than maintained by whoever
// remembers, the same way the isolation floor is.
//
// THE LIVE STORE IS NOT REACHED FROM HERE. `StoreLocation.liveStoreURL()` is on
// the isolation floor and already refuses under a disposable launch; this factory
// takes a URL or builds an in memory container, so a test can never open the real
// one by forgetting an argument (L196, L2).
//
// IT DOES NOT RUN THE LAUNCH SEQUENCE. Identify, checkpoint, back up, then open
// is ovation#88, and putting it here would make every test pay for it and would
// hide the ordering inside a factory. This opens a container and nothing else.
import Foundation
import SwiftData

enum OvationSchema {
    /// Everything the store holds.
    static let models: [any PersistentModel.Type] = [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
        UnsentAnswer.self,
        SendCharges.self,
        SendChargesShoot.self,
        SendChargesLine.self,
    ]

    static var schema: Schema { Schema(models, version: OvationSchemaV23.versionIdentifier) }

    /// Today's shape, with a NAME (ovation#105).
    ///
    /// WHY THIS EXISTS BEFORE THERE IS ANYTHING TO MIGRATE TO. A schema with no
    /// version is an unnamed baseline, and an unnamed baseline cannot be a
    /// migration SOURCE: the name has to be in the store file before that store
    /// holds anything, and it cannot be added to one already on disk. The window
    /// closes the first time Dan installs Ovation and puts a real invoice in it,
    /// because from then on the store is the only copy of records the backup
    /// exists to protect and PRD 5.30 says nothing is ever deleted automatically.
    ///
    /// It delegates to `models` rather than repeating the list, so the two
    /// cannot drift into disagreement about what the store holds (L41).
    static var versionedSchema: any VersionedSchema.Type { OvationSchemaV23.self }

    /// A container over a store file, or an in memory one for tests.
    ///
    /// The URL is REQUIRED for an on disk container rather than defaulted,
    /// because a default would be the platform's own path and a caller that
    /// forgot the argument would silently get a store somewhere nobody chose.
    static func container(at url: URL) throws -> ModelContainer {
        try ModelContainer(
            for: schema,
            migrationPlan: OvationMigrationPlan.self,
            configurations: ModelConfiguration(schema: schema, url: url)
        )
    }

    static func container(inMemory: Bool) throws -> ModelContainer {
        precondition(inMemory, "an on disk container is opened with container(at:)")
        return try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        )
    }
}

/// Version 1: the shape ovation#60 shipped, named on 2026-09-07 (ovation#105).
/// Superseded by version 2 on 2026-09-19 (ovation#382) and kept as history.
///
/// ITS CLASSES ARE IN `OvationSchemaV1Shape.swift`, frozen, and that file says why
/// all ten are copied rather than only the one that changed.
///
/// V1 WAS WRITTEN TO DISK, and the sentence here used to say it never had been.
/// That was verified on 2026-09-08 and stopped being true when Dan installed the
/// app: measured 2026-09-19, `Ovation.store` under Application Support held 31
/// clients. A file loaded and believed without re-checking is how a stale claim
/// governs a decision (L244), and this one governed whether a field could be
/// added or removed without a version at all. It could, once, which is how
/// ovation#38 added `ReferralLedgerEntry.spentOnInvoiceID` without bumping. It
/// cannot now, and ovation#382 is the first change made under the new rule.
enum OvationSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    /// What version 1 holds, said by version 1 (ovation#134).
    ///
    /// THIS LIST IS NOT `OvationSchema.models` AND MUST NEVER BECOME IT AGAIN.
    /// That list is what the app holds RIGHT NOW. At one version the two are the
    /// same sentence, which is why the delegation read as a saving rather than a
    /// defect; at two versions this one would silently describe the newer one's
    /// models, both versions would be the same shape, and any stage between them
    /// would have nothing to carry. `check-schema-registered.sh` refuses the
    /// delegation by name so it cannot come back as a tidy-up.
    ///
    /// THE TYPES THEMSELVES BELONG TO THIS VERSION, declared in an extension of it
    /// in `OvationSchemaV1Shape.swift`, with a `typealias` in each domain file
    /// pointing the bare name at the version in force.
    ///
    /// THIS USED TO SAY A VERSION 2 COULD DECLARE ITS OWN COPY OF WHATEVER CHANGED
    /// AND NAME THIS VERSION'S TYPES FOR EVERYTHING ELSE, "which is what keeps ten
    /// identical copies from appearing the first time one field moves". MEASURED
    /// FALSE, 2026-09-19, macOS 26.5.1 (ovation#382): reusing an older version's
    /// type for a RELATED entity dies with
    ///
    ///     Fatal error: Failed to cast model V2.Parent for PersistentIdentifier(...)
    ///                  to Parent
    ///
    /// because SwiftData keys an entity by its CLASS NAME, so the reused type's
    /// relationship resolves to the other version's class. Copying BOTH entities
    /// works: the rows carry, the removed column goes, the link survives. Every one
    /// of Ovation's ten models sits in one relationship graph, so a version costs a
    /// copy of all ten. The standing case is in `SchemaMigrationTests`.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
    ] }
}

/// Version 2: version 1 without the invoice's own `noteToClient` (ovation#382).
/// Superseded by version 3 on 2026-09-19 (ovation#43) and kept as history.
///
/// THE ONE DIFFERENCE FROM VERSION 1 IS A REMOVED OPTIONAL FIELD, which is why
/// its stage is lightweight. Dan's decision on 2026-09-19: there is no per invoice
/// note, only the standing one ovation#319 put in Settings, and the field was
/// stored and read by nothing while sharing a name with it (L46, L263).
///
/// ITS CLASSES ARE IN `OvationSchemaV2Shape.swift`, frozen, moved there the day
/// version 3 existed for the same reason version 1's were.
enum OvationSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    /// What version 2 holds, said by version 2.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records: a
    /// version that delegates describes whatever the app holds right now rather
    /// than what that version held, and `check-schema-registered.sh` refuses the
    /// delegation by name.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
    ] }
}

/// Version 3: version 2 plus the two clock times Dan types after a shoot
/// (ovation#43).
///
/// THE ONE DIFFERENCE IS TWO ADDED OPTIONAL FIELDS on `Shoot`, `shotFrom` and
/// `shotUntil`, which is why the stage below can be lightweight: `SchemaMigrationTests`
/// measures on this OS that an added optional field carries every existing row and
/// its values forward.
///
/// WHY THEY HAD TO BE STORED AT ALL is PRD 3a. Downbeat derives a booking's end
/// from its start and nothing ever goes back to correct it, so 16 of 19 committed
/// bookings say exactly one hour while only 16% of Dan's issued invoices over 2019
/// to 2024 were one hour. The real times are his input on the invoice, and an
/// input that is not stored is not an input.
///
/// `ClockTime` IS NEW IN THIS VERSION and appears on no class in
/// `OvationSchemaV2Shape.swift`, which is what makes the change purely additive.
/// The value types shared by every version are the stated limitation both frozen
/// shapes carry: a change to one of THEM changes what they describe.
///
/// ITS CLASSES ARE IN `OvationSchemaV3Shape.swift`, frozen, moved there the day
/// version 4 existed (ovation#510), for the reason versions 1 and 2 were: a
/// version cannot reuse another's types for anything it is related to. VERSION 3
/// WAS WRITTEN TO DISK by the installed app, so its frozen copy is held to the
/// fingerprint `SchemaFingerprintTests` pinned rather than to anybody's reading.
enum OvationSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    /// What version 3 holds, said by version 3.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
    ] }
}

/// Version 4: version 3 plus the day each invoice was created (ovation#510).
///
/// THE ONE DIFFERENCE IS ONE ADDED OPTIONAL FIELD, `Invoice.createdOn`, which is
/// why the stage below can be lightweight, measured for version 3's own additive
/// change in `SchemaMigrationTests`. An invoice written before it arrives with no
/// creation day, and that is the truth rather than a gap to fill: the day was
/// never recorded, and a date standing in for one nobody recorded is L192.
///
/// WHY IT HAD TO BE STORED is PRD 51d. The invoice's history opens with `Draft
/// created`, and Dan chose on 2026-09-25 to record the day rather than have the
/// history begin at `Sent`.
///
/// ITS CLASSES ARE IN `OvationSchemaV4Shape.swift`, frozen, moved there the day
/// version 5 existed (ovation#185), for the reason every older version's were.
/// VERSION 4 WAS WRITTEN TO DISK by the installed app, so its frozen copy is held
/// to the fingerprint `SchemaFingerprintTests` pinned rather than to anybody's
/// reading.
enum OvationSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    /// What version 4 holds, said by version 4.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
    ] }
}

/// Version 5: version 4 plus the two facts applying held money needs (ovation#185).
///
/// THE ONLY DIFFERENCES ARE TWO ADDED OPTIONAL FIELDS, which is why the stage
/// below can be lightweight, measured for version 3's and version 4's own
/// additive changes in `SchemaMigrationTests`:
///
///   - `PaymentAllocation.source`, where the money on an allocation came from.
///     PRD 14i puts `Remove` on the held money line and on nothing else, so the
///     invoice has to tell held money applied from a payment recorded against
///     it, and an allocation carries no other fact that could say so. A row from
///     before this version has none, and it reads as recorded with its payment,
///     which is measured rather than assumed: before version 5 nothing in the app
///     applied held money, and `PaymentAllocator.record` wrote every allocation.
///   - `Invoice.heldMoneyRemovedOn`, the day Dan pressed `Remove`. PRD 14h has
///     Ovation apply held money by itself, and without this the next pass would
///     put back what he had just taken off, so `Remove` would not be the way out
///     14i says it is.
///
/// ITS CLASSES ARE IN `OvationSchemaV5Shape.swift`, frozen, moved there the day
/// version 6 existed (ovation#482), for the reason every older version's were.
/// VERSION 5 WAS WRITTEN TO DISK by the installed app, so its frozen copy is held
/// to the fingerprint `SchemaFingerprintTests` pinned rather than to anybody's
/// reading.
enum OvationSchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    /// What version 5 holds, said by version 5.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
    ] }
}

/// Version 6: version 5 plus the tax status each invoice was SENT under
/// (ovation#482, PRD 51j1).
///
/// THE ONE DIFFERENCE IS ONE ADDED OPTIONAL FIELD, `Invoice.taxStatusWhenSent`.
/// PRD 5a1 has an invoice read its client's status when it is drawn, and PRD 51j1
/// lets Dan correct a status on the client's page, so without this a corrected
/// status would silently re-draw every invoice already sent under the old one.
/// What went out is what it says (Dan, 2026-09-23), so the send records the
/// status it went out under and a sent invoice reads that rather than the client.
///
/// ITS STAGE IS CUSTOM, NOT LIGHTWEIGHT, and that is the part that matters. The
/// column is additive, so a lightweight stage would carry every row, and every
/// invoice already sent would arrive with no status recorded and go on reading
/// the client's: exactly the re-draw this version exists to stop, for every
/// invoice sent before it. So the stage fills the field for each of them, from
/// the client's status at the moment of migration, which IS the status each was
/// sent under: before this version nothing could change a recorded status (the
/// only writer refuses the absence of an answer and the import fills only a
/// status never recorded), and the send gate refuses a client whose status was
/// never recorded, so no invoice went out before its client's answer existed.
///
/// ITS CLASSES ARE IN `OvationSchemaV6Shape.swift`, frozen, moved there the day
/// version 7 existed (ovation#596), for the reason every older version's were.
/// VERSION 6 WAS WRITTEN TO DISK by the installed app, so its frozen copy is held
/// to the fingerprint `SchemaFingerprintTests` pinned rather than to anybody's
/// reading.
enum OvationSchemaV6: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(6, 0, 0) }

    /// What version 6 holds, said by version 6.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
    ] }
}

/// Version 7: version 6 plus a record of every message Ovation sent about an
/// invoice (ovation#596, PRD 51d).
///
/// THE ONE DIFFERENCE IS AN ADDED ENTITY, `SentMessage` (its kind, who it went to,
/// when, the subject it went under, and the Gmail thread and Message-ID as Gmail
/// reported them), and the optional to-many
/// `Invoice.sentMessages` that points at it. Before this a reminder or a copy
/// wrote nothing, so the history could not list one and Dan could remind twice
/// without seeing it; a settled send kept neither who it went to nor the Gmail
/// thread it started, so a reminder could not reply onto it.
///
/// ITS STAGE IS LIGHTWEIGHT, and nothing is filled in for rows already there. An
/// invoice sent before this version arrives with no message recorded, and that is
/// the truth: who it went to and which thread it started were never kept, and a
/// row drawn from the client's addresses today would be a different fact that can
/// have changed since (L192, L443). `SchemaMigrationTests` carries a real version
/// 6 store across and reads every row back.
///
/// ITS CLASSES ARE IN `OvationSchemaV7Shape.swift`, frozen, moved there the day
/// version 8 existed (ovation#362), for the reason every older version's were.
/// VERSION 7 WAS WRITTEN TO DISK by the installed app, so its frozen copy is held
/// to the fingerprint `SchemaFingerprintTests` pinned rather than to anybody's
/// reading.
enum OvationSchemaV7: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }

    /// What version 7 holds, said by version 7.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
    ] }
}

/// Version 8: version 7 plus the record that a review holds an invoice's number
/// (ovation#362).
///
/// THE ONE DIFFERENCE IS ONE ADDED FIELD WITH A DEFAULT, `Invoice.numberHeldByAReview`,
/// which is why the stage below is lightweight, measured for the earlier additive
/// changes in `SchemaMigrationTests` and for this one there too.
///
/// WHY IT HAD TO BE STORED. A quit while the review sheet is open leaves nothing to
/// close it, so the number it took stays on an invoice that was never sent. At the
/// next launch that invoice looks the same whether the app quit mid review or a
/// moment after Gmail accepted the message, and in the second case giving the number
/// back puts one number on two invoices (PRD 6, L186, L33). Only a record written
/// with the number, and let go of before Gmail is called, can tell them apart.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and that is the safe reading rather
/// than a gap. Every invoice numbered before this version arrives not held, so no
/// launch gives its number back: nothing recorded whether a send was attempted with
/// it, and a kept number is a gap where a returned one could be a duplicate.
///
/// THE SHARED ADDRESS ACKNOWLEDGEMENT the issue's first comment also asked for
/// needs no field here: `Client.sharedAddressAcknowledgedFor` and
/// `sharedAddressAcknowledgedOn` have been stored since version 1, recorded against
/// the address, and every frozen copy carries them.
///
/// ITS CLASSES ARE IN `OvationSchemaV8Shape.swift`, frozen, moved there the day
/// version 9 existed (ovation#68), for the reason every older version's were.
/// VERSION 8 WAS WRITTEN TO DISK by the installed app, so its frozen copy is held
/// to the fingerprint `SchemaFingerprintTests` pinned rather than to anybody's
/// reading.
enum OvationSchemaV8: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }

    /// What version 8 holds, said by version 8.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
    ] }
}

/// Version 9: version 8 plus where an imported row came from and which import wrote
/// it (ovation#68, ovation#69).
///
/// THE ONLY DIFFERENCES ARE ADDED OPTIONAL FIELDS, which is why the stage below is
/// lightweight, measured for the earlier additive changes in `SchemaMigrationTests`
/// and for this one there too:
///
///   - `Invoice.importBatchID` and `Invoice.importedFingerprint`. The invoice
///     already carried `importKey` (since version 1, written by nothing until now).
///   - `Payment.importKey`, `Payment.importBatchID` and `Payment.importedFingerprint`,
///     because a QuickBooks invoice arrives with the payments QuickBooks recorded
///     against it, and those are imported rows too.
///   - `PaymentAllocation.importBatchID`, which is what tells a payment an import
///     brought from one recorded against an imported invoice since.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and nil is the truth: no import ever
/// wrote a row before this version, so a batch appearing on one would be invented
/// provenance, and a revert keyed on it would delete Dan's own work (L192).
///
/// ITS CLASSES ARE IN `OvationSchemaV9Shape.swift`, frozen, moved there the day
/// version 10 existed (ovation#47), for the reason every older version's were.
/// VERSION 9 WAS WRITTEN TO DISK by the installed app, so its frozen copy is held
/// to the fingerprint `SchemaFingerprintTests` pinned rather than to anybody's
/// reading.
enum OvationSchemaV9: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(9, 0, 0) }

    /// What version 9 holds, said by version 9.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
    ] }
}

/// Version 10: version 9 plus the link between a cancelled invoice and the draft
/// that replaced it (ovation#47).
///
/// THE ONLY DIFFERENCE IS ONE ADDED OPTIONAL RELATIONSHIP, `Invoice.replacedBy`
/// and its inverse `Invoice.replaces`, which is why the stage below is
/// lightweight, measured for the earlier additive changes in
/// `SchemaMigrationTests` and for this one there too.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and nil is the truth: no invoice was
/// cancelled and redrafted before this version, so a link appearing on one would
/// be a history nobody made.
///
/// ITS CLASSES ARE IN `OvationSchemaV10Shape.swift`, frozen, moved there the day
/// version 11 existed (ovation#949), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV10: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(10, 0, 0) }

    /// What version 10 holds, said by version 10.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
    ] }
}

/// Version 11: version 10 plus the PDF each message went out with and the figures
/// it said (ovation#949).
///
/// THE ONLY DIFFERENCES ARE ADDED OPTIONAL VALUES: `document` and `figures` on
/// `SentMessage`, and the kept PDF's path, hash and size inside a send attempt,
/// which is why the stage below is lightweight, measured for the
/// earlier additive changes in `SchemaMigrationTests` and for this one in
/// `SchemaMigrationV11Tests`.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and nil is the truth: no PDF was kept
/// before this version, so a reference appearing on an older message would point
/// at a file nobody stored, and figures on one would be a reconstruction from the
/// invoice as it stands now rather than what the client was told.
///
/// ITS CLASSES ARE IN `OvationSchemaV11Shape.swift`, frozen, moved there the day
/// version 12 existed (ovation#951), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV11: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(11, 0, 0) }

    /// What version 11 holds, said by version 11.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
    ] }
}

/// Version 12: version 11 plus the correction a sent invoice can carry while it
/// waits to be sent (ovation#951).
///
/// THE ONLY DIFFERENCES ARE THREE ADDED ENTITIES AND ONE OPTIONAL RELATIONSHIP TO
/// THEM: `InvoiceCorrection` with its `CorrectionShoot` and `CorrectionLine` rows,
/// and `Invoice.correction`. That is the shape version 7 added a message in, which
/// is why the stage below is lightweight, measured for that change in
/// `SchemaMigrationTests` and for this one in `SchemaMigrationV12Tests`.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and none is the truth: no correction
/// was opened before this version, so one appearing on an invoice would be an edit
/// nobody made.
///
/// ITS CLASSES ARE IN `OvationSchemaV12Shape.swift`, frozen for the reason every
/// older version's are, and held to the fingerprint `SchemaFingerprintTests` pins.
enum OvationSchemaV12: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(12, 0, 0) }

    /// What version 12 holds, said by version 12.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 13: version 12 plus what a sent correction records (ovation#952).
///
/// THE ONLY DIFFERENCES ARE ADDED OPTIONAL VALUES: `appliedAt`, `establishedBy` and
/// `replacedFigures` on `SentMessage`, and `figuresSent` and `attemptBegun` on
/// `InvoiceCorrection`, which is why the stage below is lightweight, measured for the earlier additive
/// changes in `SchemaMigrationTests` and for this one in `SchemaMigrationV13Tests`.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and nil is the truth: no correction
/// was sent before this version, so none was applied, none rests on Dan's word and
/// none replaced a version.
///
/// ITS CLASSES ARE IN `OvationSchemaV13Shape.swift`, frozen, moved there the day
/// version 14 existed (ovation#1017), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV13: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(13, 0, 0) }

    /// What version 13 holds, said by version 13.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 14: version 13 plus the addresses a client used to be reached at
/// (ovation#1017).
///
/// THE ONLY DIFFERENCE IS ONE ADDED OPTIONAL VALUE, `pastAddresses` on `Client`,
/// which is why the stage below is lightweight, measured for the earlier additive
/// changes in `SchemaMigrationTests` and for this one in `SchemaMigrationV14Tests`.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, because nothing kept the addresses a
/// client had before this version. Nil says none are known, never that there were
/// none: a client whose address changed before version 14 is still compared with
/// only the addresses it has now.
///
/// ITS CLASSES ARE IN `OvationSchemaV14Shape.swift`, frozen, moved there the day
/// version 15 existed (ovation#1074), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV14: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(14, 0, 0) }

    /// What version 14 holds, said by version 14.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 15: version 14 plus the start and end a shoot drafted from a booking
/// was booked for (ovation#1074).
///
/// THE ONLY DIFFERENCES ARE TWO ADDED OPTIONAL VALUES, `bookedStartsAt` and
/// `bookedEndsAt` on `Shoot`, which is why the stage below is lightweight, measured
/// for the earlier additive changes in `SchemaMigrationTests` and for this one in
/// `SchemaMigrationV15Tests`.
///
/// NOTHING IS FILLED FOR ROWS ALREADY THERE, and nil is the truth: no booked times
/// were kept before this version, and Dan chose on 2026-12-18 that drafts made
/// before it keep showing the booking's name alone.
///
/// ITS CLASSES ARE IN `OvationSchemaV15Shape.swift`, frozen, moved there the day
/// version 16 existed (ovation#933), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV15: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(15, 0, 0) }

    /// What version 15 holds, said by version 15.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 16: version 15 plus whether an invoice's not sent is Dan's own answer
/// (ovation#933).
///
/// THE ONLY DIFFERENCE IS ONE ADDED FIELD WITH A DEFAULT, `Invoice.notSentIsDansAnswer`,
/// which is why the stage below is lightweight, as version 8's was for the same
/// kind of change, measured in `SchemaMigrationV16Tests`.
///
/// ITS CLASSES ARE IN `OvationSchemaV16Shape.swift`, frozen, moved there the day
/// version 17 existed (ovation#1054), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV16: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(16, 0, 0) }

    /// What version 16 holds, said by version 16.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 17: version 16 plus which of a client's past addresses Ovation found
/// from its sends, whether its sends are still to be read for them, and which past
/// addresses Dan removed while they were (ovation#1054).
///
/// THREE ADDED FIELDS ON A CLIENT, so the stage below is lightweight, measured in
/// `SchemaMigrationV17Tests`. `Client.pastAddressesFoundFromSends` and
/// `Client.pastAddressesRemovedWhileSendsUnread` are optional and arrive empty.
/// `Client.sendsStillToReadForPastAddresses` is declared true, so
/// EVERY CLIENT A VERSION 16 STORE HELD ARRIVES WITH IT TRUE, set by the migration
/// itself in the one write that moves the store to version 17: there is no moment
/// at which the store is version 17 and a client from before it is not marked. A
/// client made since sets it false in its initializer, so only the clients from
/// before are ever read, once, by `ClientStandingWriter.findPastAddressesFromSends`.
///
/// ITS CLASSES ARE IN `OvationSchemaV17Shape.swift`, frozen, moved there the day
/// version 18 existed (ovation#1150), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV17: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(17, 0, 0) }

    /// What version 17 holds, said by version 17.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 18: version 17 plus whether a sent message is still waiting on Gmail, and
/// the thread a reminder was sent into while it waits (ovation#1150).
///
/// TWO ADDED OPTIONAL FIELDS ON A SENT MESSAGE, so the stage below is lightweight,
/// measured in `SchemaMigrationV18Tests`. EVERY MESSAGE A VERSION 17 STORE HELD
/// ARRIVES WITH BOTH NIL, which reads as confirmed, and that is the truth: before
/// this version a message was written only once Gmail had accepted it or it was
/// found, so none was waiting.
///
/// ITS CLASSES ARE IN `OvationSchemaV18Shape.swift`, frozen, moved there the day
/// version 19 existed (ovation#955), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV18: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(18, 0, 0) }

    /// What version 18 holds, said by version 18.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
    ] }
}

/// Version 19: version 18 plus `UnsentAnswer`, each send Dan said did not go, on an
/// invoice he marked unsent or a correction he said did not go out, with the PDF it
/// kept (ovation#955).
///
/// ONE ADDED MODEL AND THE INVOICE'S RELATIONSHIP TO IT, so the stage below is
/// lightweight, measured in `SchemaMigrationV19Tests`. EVERY INVOICE A VERSION 18
/// STORE HELD ARRIVES WITH NO ANSWER: the send an earlier answer cleared was not
/// kept, so there is nothing to fill.
///
/// ITS CLASSES ARE IN `OvationSchemaV19Shape.swift`, frozen, moved there the day
/// version 20 existed (ovation#1165), for the reason every older version's were,
/// and held to the fingerprint `SchemaFingerprintTests` pinned.
enum OvationSchemaV19: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(19, 0, 0) }

    /// What version 19 holds, said by version 19.
    ///
    /// NOT `OvationSchema.models`, for the reason version 1's list records.
    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
        UnsentAnswer.self,
    ] }
}

enum OvationSchemaV20: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(20, 0, 0) }

    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
        UnsentAnswer.self,
    ] }
}

enum OvationSchemaV21: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(21, 0, 0) }

    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
        UnsentAnswer.self,
        SendCharges.self,
        SendChargesShoot.self,
        SendChargesLine.self,
    ] }
}

enum OvationSchemaV22: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(22, 0, 0) }

    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
        UnsentAnswer.self,
        SendCharges.self,
        SendChargesShoot.self,
        SendChargesLine.self,
    ] }
}

enum OvationSchemaV23: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(23, 0, 0) }

    static var models: [any PersistentModel.Type] { [
        Client.self,
        Invoice.self,
        Shoot.self,
        LineItem.self,
        ServiceType.self,
        Payment.self,
        PaymentAllocation.self,
        Refund.self,
        Expense.self,
        ReferralLedgerEntry.self,
        SentMessage.self,
        InvoiceCorrection.self,
        CorrectionShoot.self,
        CorrectionLine.self,
        UnsentAnswer.self,
        SendCharges.self,
        SendChargesShoot.self,
        SendChargesLine.self,
    ] }
}

/// The plan that carries a store from one version to the next.
///
/// IT HAS ONE VERSION AND NO STAGES TODAY, AND THAT IS THE POINT. A plan naming
/// only version 1 is what makes version 2 a migration rather than a fresh start,
/// and it is here before there is a version 2 for the same reason the version
/// identifier is: afterwards is too late for every store already written.
///
/// WHAT HOLDS THE TWO LISTS IN STEP is `scripts/check-migration-stages.sh`
/// (ovation#119), run by the push gate. Both lists are correct today and exactly
/// one of them is silently wrong the moment a second version is added, and
/// nothing in the sources can tell, because an empty `stages` is the right value
/// right up until it is not (L65). The check refuses a version with no stage
/// carrying a store into it, and separately refuses a stage naming a pair that
/// is not a step, because those need opposite remedies.
///
/// WHAT A LATER STAGE MUST NOT DO. A stage added for an additive change can be
/// `.lightweight`, and one for anything else (a renamed property, a changed
/// type, a new required relationship) needs a custom stage that MOVES the data,
/// because SwiftData's lightweight migration does not cover those and does not
/// say so: it opens a store that looks fine and is empty. Measured in
/// `SchemaMigrationTests`, which is the standing re-read of that behaviour on
/// whatever OS is current (L82).
enum OvationMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [OvationSchemaV1.self, OvationSchemaV2.self, OvationSchemaV3.self, OvationSchemaV4.self,
         OvationSchemaV5.self, OvationSchemaV6.self, OvationSchemaV7.self, OvationSchemaV8.self,
         OvationSchemaV9.self, OvationSchemaV10.self, OvationSchemaV11.self,
         OvationSchemaV12.self, OvationSchemaV13.self, OvationSchemaV14.self,
         OvationSchemaV15.self, OvationSchemaV16.self, OvationSchemaV17.self,
         OvationSchemaV18.self, OvationSchemaV19.self, OvationSchemaV20.self,
         OvationSchemaV21.self, OvationSchemaV22.self,
         OvationSchemaV23.self]
    }

    /// THE FIRST FOUR ARE LIGHTWEIGHT, AND THAT IS A MEASUREMENT RATHER THAN A HOPE.
    /// Each carries a removed or an added optional field, and `SchemaMigrationTests`
    /// measures on this OS that both keep every row. THE FIFTH IS CUSTOM (ovation#482)
    /// because its new field has to be FILLED for rows already there, which a
    /// lightweight stage cannot do and would not say it had not done. A renamed
    /// property, a changed type or a new required relationship would need a custom
    /// stage that MOVES the data too, because SwiftData does not refuse those: it
    /// opens a store that looks fine and is empty.
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: OvationSchemaV1.self, toVersion: OvationSchemaV2.self),
            .lightweight(fromVersion: OvationSchemaV2.self, toVersion: OvationSchemaV3.self),
            .lightweight(fromVersion: OvationSchemaV3.self, toVersion: OvationSchemaV4.self),
            .lightweight(fromVersion: OvationSchemaV4.self, toVersion: OvationSchemaV5.self),
            // CUSTOM, because a sent invoice must arrive knowing the status it went
            // out under; see `OvationSchemaV6` for why the client's status at the
            // moment of migration is that status. `SchemaMigrationTests` carries a
            // real version 5 store across and reads the field back.
            .custom(fromVersion: OvationSchemaV5.self, toVersion: OvationSchemaV6.self,
                    willMigrate: nil,
                    didMigrate: { context in
                        try SentTaxStatusBackfill.run(in: context, as: OvationSchemaV6.Invoice.self)
                    }),
            // AN ADDED ENTITY AND AN OPTIONAL RELATIONSHIP TO IT (ovation#596), so
            // lightweight, and nothing is filled: see `OvationSchemaV7`.
            // `SchemaMigrationTests` carries a real version 6 store across.
            .lightweight(fromVersion: OvationSchemaV6.self, toVersion: OvationSchemaV7.self),
            // ONE ADDED FIELD WITH A DEFAULT (ovation#362), so lightweight, and every
            // existing invoice arrives not held, which keeps its number: see
            // `OvationSchemaV8`. `SchemaMigrationTests` carries a real version 7 store
            // across.
            .lightweight(fromVersion: OvationSchemaV7.self, toVersion: OvationSchemaV8.self),
            // ADDED OPTIONAL FIELDS ONLY (ovation#68, ovation#69), so lightweight, and
            // nothing is filled: no row was imported before version 9. See
            // `OvationSchemaV9`. `SchemaMigrationTests` carries a real version 8 store
            // across.
            .lightweight(fromVersion: OvationSchemaV8.self, toVersion: OvationSchemaV9.self),
            // ONE ADDED OPTIONAL RELATIONSHIP (ovation#47), so lightweight, and
            // nothing is filled: no invoice was redrafted before version 10. See
            // `OvationSchemaV10`. `SchemaMigrationTests` carries a real version 9
            // store across.
            .lightweight(fromVersion: OvationSchemaV9.self, toVersion: OvationSchemaV10.self),
            // ADDED OPTIONAL VALUES ONLY (ovation#949), so lightweight, and nothing is
            // filled: no PDF was kept before version 11. See `OvationSchemaV11`.
            // `SchemaMigrationV11Tests` carries a real version 10 store across.
            .lightweight(fromVersion: OvationSchemaV10.self, toVersion: OvationSchemaV11.self),
            // THREE ADDED ENTITIES AND AN OPTIONAL RELATIONSHIP TO THEM (ovation#951),
            // so lightweight, and nothing is filled: no correction was opened before
            // version 12. See `OvationSchemaV12`. `SchemaMigrationV12Tests` carries a
            // real version 11 store across.
            .lightweight(fromVersion: OvationSchemaV11.self, toVersion: OvationSchemaV12.self),
            // ADDED OPTIONAL VALUES ONLY (ovation#952), so lightweight, and nothing is
            // filled: no correction was sent before version 13. See
            // `OvationSchemaV13`. `SchemaMigrationV13Tests` carries a real version 12
            // store across.
            .lightweight(fromVersion: OvationSchemaV12.self, toVersion: OvationSchemaV13.self),
            // ONE ADDED OPTIONAL VALUE (ovation#1017), so lightweight, and nothing is
            // filled: nothing kept the addresses a client had before version 14. See
            // `OvationSchemaV14`. `SchemaMigrationV14Tests` carries a real version 13
            // store across.
            .lightweight(fromVersion: OvationSchemaV13.self, toVersion: OvationSchemaV14.self),
            // TWO ADDED OPTIONAL VALUES ON A SHOOT (ovation#1074), so lightweight, and
            // nothing is filled: no booked times were kept before version 15. See
            // `OvationSchemaV15`. `SchemaMigrationV15Tests` carries a real version 14
            // store across.
            .lightweight(fromVersion: OvationSchemaV14.self, toVersion: OvationSchemaV15.self),
            // ONE ADDED FIELD WITH A DEFAULT (ovation#933), so lightweight, and every
            // existing invoice arrives with its not sent read as nobody's answer: see
            // `OvationSchemaV16`. `SchemaMigrationV16Tests` carries a real version 15
            // store across.
            .lightweight(fromVersion: OvationSchemaV15.self, toVersion: OvationSchemaV16.self),
            // THREE ADDED FIELDS ON A CLIENT (ovation#1054), so lightweight, and every
            // existing client arrives with its sends still to be read for past
            // addresses: see `OvationSchemaV17`. `SchemaMigrationV17Tests` carries a
            // real version 16 store across.
            .lightweight(fromVersion: OvationSchemaV16.self, toVersion: OvationSchemaV17.self),
            // TWO ADDED OPTIONAL FIELDS ON A SENT MESSAGE (ovation#1150), so
            // lightweight, and every existing message arrives confirmed: see
            // `OvationSchemaV18`. `SchemaMigrationV18Tests` carries a real version 17
            // store across.
            .lightweight(fromVersion: OvationSchemaV17.self, toVersion: OvationSchemaV18.self),
            // ONE ADDED MODEL AND AN INVOICE'S RELATIONSHIP TO IT (ovation#955), so
            // lightweight, and every existing invoice arrives with no answer: see
            // `OvationSchemaV19`. `SchemaMigrationV19Tests` carries a real version 18
            // store across.
            .lightweight(fromVersion: OvationSchemaV18.self, toVersion: OvationSchemaV19.self),
            // ONE ADDED OPTIONAL FIELD ON A SENT MESSAGE (ovation#1165), so
            // lightweight, and nothing is filled: see `OvationSchemaV20`.
            // `SchemaMigrationV20Tests` carries real version 18 and 19 stores across.
            .lightweight(fromVersion: OvationSchemaV19.self, toVersion: OvationSchemaV20.self),
            .lightweight(fromVersion: OvationSchemaV20.self, toVersion: OvationSchemaV21.self),
            .lightweight(fromVersion: OvationSchemaV21.self, toVersion: OvationSchemaV22.self),
            .lightweight(fromVersion: OvationSchemaV22.self, toVersion: OvationSchemaV23.self),
        ]
    }
}

/// ovation#482. Records, on every invoice already sent when version 6 arrives, the
/// tax status it was sent under.
///
/// A NAMED STEP RATHER THAN A CLOSURE BODY, so a test can run it over a store it
/// built and so the rule it applies lives beside the one the send applies:
/// `Invoice.recordSendState(_:)` stamps a send as it happens, and this stamps the
/// sends that happened before anything could.
///
/// IT FILLS ONLY WHAT IS EMPTY AND ONLY WHAT WENT OUT, so running it twice changes
/// nothing the first run did (a migration that crashed part way can be re-run),
/// and a draft is left reading its client, which is what a draft is for.
///
/// IT NAMES THE INVOICE TYPE IT RUNS OVER (ovation#596). The stage runs inside a
/// version 6 store, whose invoice is `OvationSchemaV6.Invoice` once version 7 is in
/// force, and a fetch of the app's own `Invoice` there dies casting the model (the
/// measurement on `OvationSchemaV1.models`). So the stage names version 6's type
/// and both types answer one rule, `SentTaxStamping.stampSentTaxStatusIfMissing`,
/// rather than two copies of it (L370).
enum SentTaxStatusBackfill {
    /// Returns how many invoices it stamped, so a caller can say so.
    @discardableResult
    static func run<Row: SentTaxStamping>(in context: ModelContext, as row: Row.Type) throws -> Int {
        var stamped = 0
        for invoice in try context.fetch(FetchDescriptor<Row>()) {
            if invoice.stampSentTaxStatusIfMissing() { stamped += 1 }
        }
        if stamped > 0 { try context.save() }
        return stamped
    }
}

/// The one rule for which invoices are stamped with the status they went out
/// under, asked of any version's invoice that carries the field (ovation#482).
protocol SentTaxStamping: PersistentModel {
    /// Generic over the send state's shape, because version 6 holds the frozen one
    /// and the app the live one, and both answer the same rule below.
    associatedtype SendState: HasNotSent
    var sentStatus: SendState { get }
    var taxStatusWhenSent: TaxStatus? { get set }
    /// The client's recorded status, or nil where there is no client.
    var clientTaxStatus: TaxStatus? { get }
}

extension SentTaxStamping {
    /// Records the client's status as the one this invoice went out under, where
    /// it has gone out and nothing is recorded yet. Returns whether it recorded
    /// anything.
    ///
    /// SHARED BY THE SEND AND BY THE STAGE THAT CARRIED EVERY EARLIER SENT
    /// INVOICE INTO VERSION 6 (`SentTaxStatusBackfill`), so the two cannot come
    /// to disagree about which invoices count as gone out (L370). It never
    /// overwrites, so running it again changes nothing it already did.
    func stampSentTaxStatusIfMissing() -> Bool {
        guard sentStatus != .notSent, taxStatusWhenSent == nil else { return false }
        // NEVER THE ABSENCE OF AN ANSWER (review of ovation#600): a stamp of it
        // would stick, while the invoice screen hides the tax row for it. The
        // send gate refuses such a client, so only a route around the gate could
        // reach here, and it records nothing and goes on reading the client.
        guard let status = clientTaxStatus, status != .neverRecorded else { return false }
        taxStatusWhenSent = status
        return true
    }
}

/// A send state with a case for nothing observed, which is all the stamping rule
/// asks of either version's shape.
protocol HasNotSent: Equatable {
    static var notSent: Self { get }
}

extension SentStatus: HasNotSent {}
extension SentStatusBeforeKeptPDF: HasNotSent {}

extension OvationSchemaV6.Invoice: SentTaxStamping {
    var clientTaxStatus: TaxStatus? {
        let client = self.client
        return client?.taxStatus
    }
}
