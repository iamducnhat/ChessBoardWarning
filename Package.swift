// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChessBoardMenu",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ChessBoardMenu", targets: ["ChessBoardMenu"])],
    targets: [
        .target(name: "BoardVision", resources: [.process("Resources")]),
        .target(name: "FocusCore"),
        .executableTarget(name: "ChessBoardMenu", dependencies: ["BoardVision", "FocusCore"]),
        .testTarget(name: "BoardVisionTests", dependencies: ["BoardVision"]),
        .testTarget(name: "FocusCoreTests", dependencies: ["FocusCore"]),
        .testTarget(name: "ChessBoardMenuTests", dependencies: ["ChessBoardMenu"])
    ]
)
