// swift-tools-version: 6.0
import PackageDescription

// Probe 6, ovation#41: docs/SENT-MATCH-PROBE.md. Built and run by
// scripts/measure-sent-match.sh, never on its own.
//
// THE MATCH IS THE APP'S OWN FILE. Sources/MeasureSentMatch holds symlinks to
// the app's own files: the matches (Ovation/Mail/SentFolderMatch.swift, UnconfirmedResendMatch.swift), the setting the
// probe writes its passes into (Ovation/Mail/SentMatchProbePass.swift), and the files
// that say where the app keeps its Gmail sign in, so what this measures against Dan's
// mailbox, and the pass it records, is what the app runs, never a copy that could drift.
//
// BACKSTAGE AT THE APP'S REVISION. The version below is project.yml's, and the
// committed Package.resolved pins the revision the app's own resolution pins;
// test-measure-sent-match.sh refuses the two disagreeing, because the judgment
// (`GmailSentStatus.wasSentByUser`) lives in backstage.
let package = Package(
    name: "MeasureSentMatch",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/danwright32/backstage", exact: "0.7.0"),
    ],
    targets: [
        .executableTarget(
            name: "MeasureSentMatch",
            dependencies: [.product(name: "BackstageGoogle", package: "backstage")]
        ),
    ]
)
