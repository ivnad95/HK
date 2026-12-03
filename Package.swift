// swift-tools-version: 6.0
import Foundation
import PackageDescription

/// The helper's Info.plist is linked into its binary, so its code-signing identifier is always app.housekeeping.helper.
let helperInfoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Sources/HousekeepingHelper/Info.plist").path

// The product is called Housekeeper; the package, targets and modules keep the internal name "Housekeeping".
// scripts/bundle.sh ships the `Housekeeping` executable as Housekeeper.app/Contents/MacOS/Housekeeper.
/// Development builds (debug, and scripts/bundle-dev.sh's `-Xswiftc -DHOUSEKEEPER_DEV`) compile the screenshot autopilot,
/// fixture roots (HK_ROOT), simulated commands and other development aids. Release builds leave all of it out, and
/// scripts/check-release.sh proves it on the bundled binaries.
let development: [SwiftSetting] = [.define("HOUSEKEEPER_DEV", .when(configuration: .debug))]

let package = Package(
    name: "Housekeeping",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HousekeepingCore", targets: ["HousekeepingCore"]),
        .executable(name: "Housekeeping", targets: ["Housekeeping"]),
        .executable(name: "HousekeepingHelper", targets: ["HousekeepingHelper"]),
],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6")],
    targets: [
        .target(name: "HousekeepingCore", swiftSettings: development),
        .executableTarget(
            name: "Housekeeping",
            dependencies: ["HousekeepingCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: development
        ),
        // M8: the privileged helper (launchd daemon via SMAppService, installed only from Settings).
        .executableTarget(
            name: "HousekeepingHelper", dependencies: ["HousekeepingCore"], exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", helperInfoPlist])]),
        .testTarget(name: "HousekeepingCoreTests", dependencies: ["HousekeepingCore"], swiftSettings: development),
    ]
)
