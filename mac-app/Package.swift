// swift-tools-version: 6.0
// AgentFlow menu-bar app (ADR 0017). Built into AgentFlow.app by scripts/build-mac-app.sh.
import PackageDescription

let package = Package(
    name: "AgentFlow",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AgentFlow", path: "Sources/AgentFlow")
    ],
    swiftLanguageModes: [.v5]
)
