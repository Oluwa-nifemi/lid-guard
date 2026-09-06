// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LidGuard",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "LidGuardCore", targets: ["LidGuardCore"]),
        .library(name: "LidGuardMenuModel", targets: ["LidGuardMenuModel"]),
        .library(name: "LidGuardHelperCore", targets: ["LidGuardHelperCore"])
    ],
    targets: [
        .target(name: "LidGuardCore", path: "Domain"),
        .target(name: "LidGuardMenuModel", dependencies: ["LidGuardCore"], path: "App", sources: ["LidGuardMenuModel.swift", "BatteryStatusSource.swift", "SessionEndNotifier.swift", "LaunchAtLoginController.swift"]),
        .target(name: "LidGuardHelperCore", path: "Helper", exclude: ["HelperMain.swift", "HelperXPCService.swift", "Info.plist"]),
        .testTarget(name: "LidGuardCoreTests", dependencies: ["LidGuardCore"], path: "Tests/LidGuardCoreTests"),
        .testTarget(name: "LidGuardMenuModelTests", dependencies: ["LidGuardMenuModel"], path: "Tests/LidGuardMenuModelTests"),
        .testTarget(name: "LidGuardHelperTests", dependencies: ["LidGuardHelperCore"], path: "Tests/LidGuardHelperTests")
    ]
)
