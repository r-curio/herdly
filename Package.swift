// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Herdly",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Herdly", targets: ["HerdlyApp"]),
               .executable(name: "HerdlyHook", targets: ["HerdlyHook"])],
    // Herdly's one third-party dependency, for the app target only (ADR 0029). Pinned exactly: it
    // installs code, so a new version is a reviewed change.
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [
        .target(name: "HerdlyCore"),
        .executableTarget(name: "HerdlyApp", dependencies: ["HerdlyCore", .product(name: "Sparkle", package: "Sparkle")], exclude: ["Resources/AppleEvents.js", "Resources/Ghostty.js", "Resources/ITerm2.js", "Resources/TerminalApp.js"],
                          resources: [.copy("Resources/Fonts")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "HerdlyHook", dependencies: ["HerdlyCore"]),
        .testTarget(name: "HerdlyCoreTests", dependencies: ["HerdlyCore", "HerdlyApp"])
    ]
)
