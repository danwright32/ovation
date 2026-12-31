// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeasureSentMatch",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/danwright32/backstage", exact: "0.10.0"),
    ],
    targets: [
        .executableTarget(
            name: "MeasureSentMatch",
            dependencies: [.product(name: "BackstageGoogle", package: "backstage")]
        ),
    ]
)
