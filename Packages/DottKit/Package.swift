// swift-tools-version: 6.2
import PackageDescription

// DottKit holds everything that isn't a screen:
//   DottModel   SwiftData models (notes, todos, lists) and the EventKit calendar service
//   DottDesign  colour tokens, glass chrome and the hand-made details (washi, ink, stickers)
//   DottMCP     names shared by the app and the `dott` CLI: socket path, MCP versions, server info
//   DottAgent   (macOS) the MCP server agents connect to, over a private Unix socket
//   DottBridge  the `dott mcp` stdio <-> socket relay and the CLI's one-shot client
//   dott        the CLI executable, bundled into Dott.app/Contents/Helpers
let package = Package(
    name: "DottKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "DottModel", targets: ["DottModel"]),
        .library(name: "DottDesign", targets: ["DottDesign"]),
        .library(name: "DottMCP", targets: ["DottMCP"]),
        .library(name: "DottAgent", targets: ["DottAgent"]),
        .library(name: "DottBridge", targets: ["DottBridge"]),
        .executable(name: "dott", targets: ["dott"]),
    ],
    targets: [
        .target(name: "DottMCP"),
        .target(name: "DottModel"),
        .target(name: "DottDesign", resources: [.process("Resources")]),
        .target(
            name: "DottAgent",
            dependencies: ["DottMCP", "DottModel"],
            resources: [.copy("Resources/tools.json")]
        ),
        .target(name: "DottBridge", dependencies: ["DottMCP"]),
        .executableTarget(name: "dott", dependencies: ["DottBridge", "DottMCP"]),
        .testTarget(name: "DottModelTests", dependencies: ["DottModel"]),
        .testTarget(name: "DottAgentTests", dependencies: ["DottAgent", "DottMCP", "DottModel"]),
        .testTarget(name: "DottBridgeTests", dependencies: ["DottBridge", "DottMCP"]),
    ],
    swiftLanguageModes: [.v6]
)
