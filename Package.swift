// swift-tools-version:6.3
import PackageDescription

let swiftSettings: [SwiftSetting] = [
  .swiftLanguageMode(.v6),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
  name: "scap",
  platforms: [
    .macOS("15.4")
  ],
  targets: [
    .executableTarget(
      name: "scap",
      path: "Sources/scap",
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "scapTests",
      dependencies: ["scap"],
      path: "Tests/scapTests",
      swiftSettings: swiftSettings
    ),
  ]
)
