// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Wipeout",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "WipeoutCore",
            path: ".",
            exclude: [
                "UI.swift",
                "UpdateChecker.swift",
                "Version.swift",
                "build.sh",
                "README.md",
                "LICENSE",
                "icon",
                "resources",
                "Tests",
                "build",
            ],
            sources: [
                "Disk.swift",
                "FormatRunner.swift",
            ],
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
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
