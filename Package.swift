// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OzOTVTestHarness",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OzOTVCoreTests", targets: ["OzOTVCoreTests"])
    ],
    targets: [
        .target(
            name: "OzOTVCore",
            path: "OzOTV",
            exclude: [
                "Assets.xcassets",
                "ContentView.swift",
                "ExtendedViews.swift",
                "Info.plist",
                "MovieDetailsView.swift",
                "OzOTV.entitlements",
                "OzOTVApp.swift",
                "OzOTV2Views.swift",
                "PrivacyInfo.xcprivacy",
                "SeriesDetailsView.swift",
                "SharedStores.swift",
                "UITestSupport.swift"
            ],
            sources: [
                "Library.swift",
                "ExtendedFeatures.swift",
                "OzOTV2Engine.swift",
                "Localization.swift"
            ],
            swiftSettings: [
                .unsafeFlags(["-enable-testing"])
            ]
        ),
        .executableTarget(
            name: "OzOTVCoreTests",
            dependencies: ["OzOTVCore"],
            path: "Tests",
            exclude: ["run.sh", "run_ui.sh"],
            sources: [
                "DiscoveryCoverageTests.swift",
                "LibrarySearchTests.swift",
                "PlaybackCoverageTests.swift"
            ],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        )
    ]
)
