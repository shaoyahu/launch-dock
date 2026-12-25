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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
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
            dependencies: [
                "LaunchDockCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/LaunchDockApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ColorSync"),
                .linkedFramework("CoreServices"),
                .linkedLibrary("sqlite3"),
                // scripts/build_app.sh copies Sparkle.framework into Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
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
