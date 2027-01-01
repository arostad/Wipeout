// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Wipeout",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "WipeoutCore",
            path: "Sources/WipeoutCore",
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("IOKit"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("AppKit"),
            ]
        ),
        .testTarget(
            name: "WipeoutTests",
            dependencies: ["WipeoutCore"],
            path: "Tests",
            exclude: [
                "run-h3.sh",
                "HostileMediaNameCheck.swift",
            ],
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
