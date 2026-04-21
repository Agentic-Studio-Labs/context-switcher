// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "context-switcher",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "context-switcher", targets: ["ContextSwitcher"])
    ],
    targets: [
        .executableTarget(
            name: "ContextSwitcher",
            path: "Sources/ContextSwitcher"
        )
    ]
)
