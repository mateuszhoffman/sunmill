// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "SunmillKit",
  platforms: [.macOS(.v26)],
  products: [
    .library(name: "SunmillCore", targets: ["SunmillCore"]),
    .library(name: "SunmillDesk", targets: ["SunmillDesk"]),
    .library(name: "SunmillHardware", targets: ["SunmillHardware"]),
  ],
  targets: [
    // Pure logic: identity, desks, restore planning, trials, light and size. No system calls.
    .target(name: "SunmillCore"),
    // Declarations for the undocumented classes Sunmill looks up at runtime.
    .target(name: "CSunmill", linkerSettings: [.linkedFramework("CoreGraphics")]),
    // Every system call lives here. Private interfaces are only touched in PrivateAPI.swift and CSunmill.
    .target(name: "SunmillHardware", dependencies: ["SunmillCore", "CSunmill"]),
    // The desk engine: decides what to change and when. Talks to hardware through a protocol so it can be tested.
    .target(name: "SunmillDesk", dependencies: ["SunmillCore", "SunmillHardware"]),
    .testTarget(name: "SunmillDeskTests", dependencies: ["SunmillDesk", "SunmillHardware"]),
    .testTarget(name: "SunmillCoreTests", dependencies: ["SunmillCore"]),
  ]
)
