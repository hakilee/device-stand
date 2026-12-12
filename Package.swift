// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "DeviceStand",
  defaultLocalization: "en",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "DeviceStandApp", targets: ["DeviceStand"]),
    .executable(name: "devicestand", targets: ["DeviceStandCLI"]),
  ],
  targets: [
    .target(name: "DeviceStandCore", resources: [.process("Resources")]),
    .executableTarget(name: "DeviceStandCLI", dependencies: ["DeviceStandCore"]),
    .executableTarget(name: "DeviceStand", dependencies: ["DeviceStandCore"]),
    .testTarget(name: "DeviceStandCoreTests", dependencies: ["DeviceStandCore"]),
    .testTarget(name: "DeviceStandTests", dependencies: ["DeviceStand", "DeviceStandCore"]),
  ]
)
