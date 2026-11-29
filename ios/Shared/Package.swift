// swift-tools-version: 5.9
//
// ScrollVowCore is the deterministic heart of the protection engine: schedule
// maths, strict-mode rules, the conservative clock, PIN handling and policy
// persistence. It has no dependency on Flutter, FamilyControls, ManagedSettings
// or DeviceActivity, which is what lets it be unit tested with `swift test` on
// any Mac (including CI) without a simulator, a signing identity or the Family
// Controls entitlement.
//
// The same source files are also compiled directly into the Runner app and its
// extensions (see tool/xcodeproj/generate.py), so there is exactly one
// implementation of every rule.
import PackageDescription

let package = Package(
    name: "ScrollVowCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "ScrollVowCore", targets: ["ScrollVowCore"]),
    ],
    targets: [
        .target(
            name: "ScrollVowCore",
            path: "Sources/ScrollVowCore"
        ),
        .testTarget(
            name: "ScrollVowCoreTests",
            dependencies: ["ScrollVowCore"],
            path: "Tests/ScrollVowCoreTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
