// swift-tools-version:5.9
//
// TeleprompterCore contains the platform-independent logic of the app:
// script tokenisation and statistics, the voice-follow alignment engine,
// scroll physics, the pausable recording timeline, persisted settings models
// and the premium entitlement abstraction.
//
// It depends on Foundation only, so it builds and its tests run on any
// platform Swift supports (including Linux CI), independent of UIKit,
// AVFoundation or Speech.

import PackageDescription

let package = Package(
    name: "TeleprompterCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "TeleprompterCore", targets: ["TeleprompterCore"]),
    ],
    targets: [
        .target(name: "TeleprompterCore"),
        .testTarget(name: "TeleprompterCoreTests", dependencies: ["TeleprompterCore"]),
    ]
)
