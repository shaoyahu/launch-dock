// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LaunchDock",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LaunchDockCore", targets: ["LaunchDockCore"]),
        .executable(name: "LaunchDock", targets: ["LaunchDockApp"]),
        .executable(name: "LaunchDockTests", targets: ["LaunchDockTests"])
    ],
    targets: [
        .target(
            name: "LaunchDockCore",
            path: "Sources/LaunchDockCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ColorSync"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "LaunchDockApp",
            dependencies: ["LaunchDockCore"],
            path: "Sources/LaunchDockApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ColorSync"),
                .linkedFramework("CoreServices"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "LaunchDockTests",
            dependencies: ["LaunchDockCore"],
            path: "Sources/LaunchDockTests",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedLibrary("sqlite3")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
