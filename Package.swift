// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NotepadPlus",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "NotepadPlus", targets: ["NotepadPlus"]),
    ],
    targets: [
        .target(name: "EditorCore"),
        .executableTarget(name: "NotepadPlus", dependencies: ["EditorCore"]),
        .testTarget(name: "EditorCoreTests", dependencies: ["EditorCore"]),
    ]
)
