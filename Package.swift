// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GrabPad",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "GrabPad", targets: ["GrabPad"])
    ],
    targets: [
        .target(name: "GrabPadCore", path: "Sources/GrabPadCore"),
        .executableTarget(
            name: "GrabPad",
            dependencies: ["GrabPadCore"],
            path: "Sources/GrabPad",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreServices"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "GrabPadTests",
            dependencies: ["GrabPadCore"],
            path: "Tests/GrabPadTests",
            swiftSettings: [
                // Command Line Tools keep TestingMacros in a subdirectory the
                // compiler does not search by default.
                .unsafeFlags([
                    "-plugin-path",
                    "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing",
                ]),
            ]
        ),
    ]
)
