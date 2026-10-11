// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Structura",
    platforms: [.macOS(.v15)],
    products: [.library(name: "StructuraModules", targets: ["Shell"])],
    targets: [
        .target(name: "RenderStyle", path: "Engine/RenderStyle", publicHeadersPath: "include"),
        .target(name: "WorldModel", path: "Engine/WorldModel/Sources"),
        .testTarget(name: "WorldModelTests", dependencies: ["WorldModel"], path: "Engine/WorldModel/Tests"),
        .target(name: "Concurrency", path: "Engine/Concurrency/Sources"),
        .testTarget(name: "ConcurrencyTests", dependencies: ["Concurrency"], path: "Engine/Concurrency/Tests"),
        .target(name: "Shell", dependencies: ["RenderStyle", "WorldModel", "Concurrency"], path: "Shell/Sources",
            resources: [
                .process("Resources/BedrockHistorical.json.gz"),
                .process("Resources/BedrockStates.json.gz"),
                .process("Resources/BlockStates.json"),
                .process("Resources/JavaHistorical.json.gz"),
                .process("Resources/LegacyEntityNames.json"),
                .process("Resources/LegacyStates.json"),
                .copy("Resources/Licenses"),
                .process("Resources/Monocraft.ttf"),
                .process("Resources/OFL.txt"),
                .process("Resources/ObjectModels.json"),
                .process("Resources/ResourceNotes.json"),
                .process("Rendering/Terrain.metal"),
                .process("Rendering/Map.metal")
            ],
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("sqlite3")])
    ]
)
