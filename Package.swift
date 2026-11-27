// swift-tools-version: 5.9
import PackageDescription
import Foundation

let vendor = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Vendor").path
let package = Package(
    name: "SpaceWall",
    platforms: [.macOS("15.0")],
    products: [.executable(name: "SpaceWall", targets: ["SpaceWall"])],
    targets: [
        .executableTarget(
            name: "SpaceWall",
            swiftSettings: [.unsafeFlags(["-F", vendor])],
            linkerSettings: [.unsafeFlags(["-F", vendor, "-framework", "VLCKit", "-Xlinker", "-rpath", "-Xlinker", vendor, "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "SpaceWallTests", dependencies: ["SpaceWall"],
                    swiftSettings: [.unsafeFlags(["-F", vendor])],
                    linkerSettings: [.unsafeFlags(["-F", vendor, "-Xlinker", "-rpath", "-Xlinker", vendor])])
    ],
    swiftLanguageVersions: [.v5]
)
