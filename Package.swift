// swift-tools-version: 6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "KeyboardFingerprint",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KFCore", swiftSettings: v5),
        .target(name: "KFCapture", dependencies: ["KFCore"], swiftSettings: v5),
        .target(name: "KFFeatures", dependencies: ["KFCore"], swiftSettings: v5),
        // The maths runs unoptimised far too slowly to test, so it is always built with -O.
        .target(name: "KFBrain", dependencies: ["KFCore", "KFFeatures"], swiftSettings: v5 + [.unsafeFlags(["-O"])]),
        .target(name: "KFSecurity", dependencies: ["KFCore"], swiftSettings: v5),
        .executableTarget(name: "KFGuard", dependencies: ["KFCore", "KFSecurity"], swiftSettings: v5),
        .executableTarget(name: "KeyboardFingerprint",
                          dependencies: ["KFCore", "KFCapture", "KFFeatures", "KFBrain", "KFSecurity"], swiftSettings: v5),
        .testTarget(name: "KFFeaturesTests", dependencies: ["KFFeatures"], swiftSettings: v5),
        .testTarget(name: "KFCaptureTests", dependencies: ["KFCapture"], swiftSettings: v5),
        .testTarget(name: "KFBrainTests", dependencies: ["KFBrain"], swiftSettings: v5),
        .testTarget(name: "AppTests", dependencies: ["KeyboardFingerprint", "KFBrain", "KFCore", "KFSecurity"], swiftSettings: v5),
        .testTarget(name: "KFSecurityTests", dependencies: ["KFSecurity"], swiftSettings: v5),
    ]
)
