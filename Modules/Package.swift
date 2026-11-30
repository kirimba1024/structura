// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Structura",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "StructuraModules", targets: ["Shell"]), .library(name: "StructuraTestSupport", targets: ["TestSupport"]),
        .executable(name: "structura-world-oracle", targets: ["WorldOracle"]),
        .executable(name: "structura-atlas-prototype", targets: ["AtlasPrototype"]),
    ],
    targets: [
        .target(
            name: "Workshop", dependencies: ["Assets", "Concurrency", "FileIO", "Formats", "Meshing", "WorldFiles", "WorldModel"],
            path: "Features/Workshop/Sources"),
        .testTarget(
            name: "WorkshopTests", dependencies: ["Workshop", "Assets", "Concurrency", "Formats", "Meshing", "TestSupport", "WorldFiles", "WorldModel"],
            path: "Features/Workshop/Tests"),
        .target(name: "JigsawCore", dependencies: ["FileIO", "Formats", "Minecraft", "WorldModel"], path: "Engine/JigsawCore/Sources"),
        .testTarget(
            name: "JigsawCoreTests", dependencies: ["JigsawCore", "Diagnostics", "FileIO", "Formats", "WorldModel", "TestSupport"],
            path: "Engine/JigsawCore/Tests",
            resources: [.copy("Fixtures")]),
        .target(
            name: "Jigsaw", dependencies: ["JigsawCore", "Concurrency", "FileIO", "Formats", "Voxel", "WorldFiles", "WorldModel"],
            path: "Features/Jigsaw/Sources"),
        .testTarget(name: "JigsawTests", dependencies: ["Jigsaw", "JigsawCore", "Formats", "WorldModel", "TestSupport"], path: "Features/Jigsaw/Tests"),
        .target(name: "AtlasCore", dependencies: ["Assets", "Formats", "Minecraft", "Meshing", "WorldFiles", "WorldModel"], path: "Engine/AtlasCore/Sources"),
        .testTarget(
            name: "AtlasCoreTests", dependencies: ["AtlasCore", "Assets", "Formats", "Minecraft", "Meshing", "TestSupport", "WorldFiles", "WorldModel"],
            path: "Engine/AtlasCore/Tests"),
        .target(name: "Atlas", dependencies: ["AtlasCore", "Assets", "Concurrency", "FileIO", "Minecraft", "WorldModel"], path: "Features/Atlas/Sources"),
        .testTarget(name: "AtlasTests", dependencies: ["Atlas", "AtlasCore", "Assets", "TestSupport", "WorldModel"], path: "Features/Atlas/Tests"),
        .executableTarget(
            name: "AtlasPrototype", dependencies: ["AtlasCore", "Assets", "Diagnostics", "Meshing", "WorldFiles", "WorldModel", "MapsCore"],
            path: "Tools/AtlasPrototype/Sources"),
        .executableTarget(
            name: "WorldOracle", dependencies: ["Concurrency", "Document", "Formats", "Minecraft", "Voxel", "WorldFiles", "WorldModel"],
            path: "Tools/WorldOracle/Sources"),
        .testTarget(
            name: "WorldOracleTests", dependencies: ["WorldOracle", "TestSupport", "Formats", "WorldFiles", "WorldModel"], path: "Tools/WorldOracle/Tests"),
        .testTarget(
            name: "MapsCoreTests", dependencies: ["Assets", "Formats", "MapsCore", "Meshing", "TestSupport", "Voxel", "WorldModel"],
            path: "Engine/MapsCore/Tests"),
        .testTarget(
            name: "WorldFilesTests",
            dependencies: [
                "Concurrency", "Diagnostics", "Document", "FileIO", "Formats", "MapsCore", "Meshing", "TestSupport", "Voxel", "WorldFiles", "WorldModel",
            ],
            path: "Engine/WorldFiles/Tests"),
        .testTarget(
            name: "DocumentTests", dependencies: ["Document", "Formats", "MapsCore", "Meshing", "TestSupport", "Voxel", "WorldModel"],
            path: "Engine/Document/Tests"),
        .testTarget(
            name: "DiagnosticsTests", dependencies: ["Diagnostics", "MapsCore", "Meshing", "TestSupport", "Voxel", "WorldModel"],
            path: "Engine/Diagnostics/Tests", resources: [.copy("Fixtures")]),
        .testTarget(name: "AssetsTests", dependencies: ["Assets", "Meshing", "TestSupport", "Voxel", "WorldModel"], path: "Engine/Assets/Tests"),
        .testTarget(
            name: "MeshingTests", dependencies: ["Assets", "MapsCore", "Meshing", "TestSupport", "Voxel", "WorldModel"], path: "Engine/Meshing/Tests",
            resources: [.copy("Fixtures")]),
        .testTarget(name: "VoxelTests", dependencies: ["Formats", "MapsCore", "Meshing", "TestSupport", "Voxel", "WorldModel"], path: "Engine/Voxel/Tests"),
        .testTarget(
            name: "StreamingTests",
            dependencies: ["Streaming", "Concurrency", "WorldModel", "Formats", "Assets", "Meshing", "MapsCore", "Document", "WorldFiles", "TestSupport"],
            path: "Engine/Streaming/Tests"),
        .target(
            name: "TestSupport", dependencies: ["Concurrency", "FileIO", "WorldModel", "Formats", "Assets", "Voxel", "WorldFiles", "Document"],
            path: "TestSupport", exclude: ["AGENTS.md"]),
        .target(name: "RenderStyle", path: "Engine/RenderStyle", publicHeadersPath: "include"),
        .target(name: "Minecraft", path: "Engine/Minecraft/Sources"),
        .testTarget(name: "MinecraftTests", dependencies: ["Minecraft"], path: "Engine/Minecraft/Tests"),
        .target(name: "WorldModel", dependencies: ["Minecraft"], path: "Engine/WorldModel/Sources"),
        .testTarget(name: "WorldModelTests", dependencies: ["WorldModel"], path: "Engine/WorldModel/Tests"),
        .target(name: "FileIO", dependencies: ["WorldModel"], path: "Engine/FileIO/Sources", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "FileIOTests", dependencies: ["FileIO", "WorldModel"], path: "Engine/FileIO/Tests"),
        .target(name: "Concurrency", path: "Engine/Concurrency/Sources"),
        .testTarget(name: "ConcurrencyTests", dependencies: ["Concurrency"], path: "Engine/Concurrency/Tests"),
        .testTarget(
            name: "DataEditingTests",
            dependencies: ["DataEditing", "Concurrency", "Diagnostics", "Document", "FileIO", "Formats", "TestSupport", "WorldFiles", "WorldModel"],
            path: "Features/DataEditing/Tests"),
        .testTarget(
            name: "EditingTests",
            dependencies: ["Editing", "Concurrency", "DataEditing", "Document", "Formats", "Meshing", "Streaming", "TestSupport", "Voxel", "WorldModel"],
            path: "Features/Editing/Tests"),
        .testTarget(
            name: "AnalysisTests",
            dependencies: ["Analysis", "Assets", "Document", "FileIO", "Formats", "MapsCore", "Meshing", "Streaming", "TestSupport", "Voxel", "WorldModel"],
            path: "Features/Analysis/Tests"),
        .target(name: "Diagnostics", dependencies: ["Minecraft", "WorldModel", "Concurrency"], path: "Engine/Diagnostics/Sources"),
        .target(
            name: "Formats", dependencies: ["FileIO", "Minecraft", "WorldModel"], path: "Engine/Formats/Sources",
            resources: [
                .process("BlockStates.json"), .process("JavaBlockEntityDefaults.nbt.gz"), .process("JavaHorizontalConnections.json.gz"),
                .process("JavaCircuitConnections.json.gz"), .process("JavaBlockSupport.json.gz"), .process("JavaBlockLight.json.gz"),
                .process("JavaBlockSchemas.json.gz"), .process("JavaBlockCollision.json.gz"),
                .process("JavaItemRegistries.json.gz"),
                .process("LegacyStates.json"),
                .process("LegacyEntityNames.json"), .process("LegacyContext.json"), .process("BedrockStates.json.gz"), .process("BedrockHistorical.json.gz"),
                .process("JavaHistorical.json.gz"), .copy("Licenses"),
            ], linkerSettings: [.linkedLibrary("z")]),
        .testTarget(
            name: "FormatsTests", dependencies: ["Formats", "Meshing", "TestSupport", "Voxel", "WorldModel"], path: "Engine/Formats/Tests",
            resources: [.copy("Fixtures")]),
        .target(
            name: "Assets", dependencies: ["Minecraft", "WorldModel", "Formats", "Concurrency", "RenderStyle"], path: "Engine/Assets/Sources",
            resources: [
                .process("ObjectModels.json"), .process("EntityPoseTraits.json"), .process("NativePot.json"),
                .process("ResourceNotes.json"),
                .process("ResourceArticles.json"), .process("CreativeCatalogs.json"), .process("BlockRenderRules.json"), .copy("Wiki"),
            ]),
        .target(name: "Voxel", dependencies: ["Minecraft", "WorldModel", "Formats", "Assets"], path: "Engine/Voxel/Sources"),
        .target(name: "Meshing", dependencies: ["Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "RenderStyle"], path: "Engine/Meshing/Sources"),
        .target(
            name: "MapsCore", dependencies: ["Minecraft", "WorldModel", "Formats", "Assets", "Meshing", "Voxel", "RenderStyle"], path: "Engine/MapsCore/Sources"
        ),
        .target(name: "Document", dependencies: ["Minecraft", "WorldModel", "Formats", "Voxel", "Concurrency"], path: "Engine/Document/Sources"),
        .target(
            name: "WorldFiles", dependencies: ["FileIO", "Minecraft", "WorldModel", "Formats", "Voxel", "Document", "Concurrency"],
            path: "Engine/WorldFiles/Sources"),
        .target(
            name: "Streaming",
            dependencies: ["RenderStyle", "FileIO", "Minecraft", "WorldModel", "Assets", "Meshing", "MapsCore", "Document", "WorldFiles", "Concurrency"],
            path: "Engine/Streaming/Sources", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(
            name: "Rendering", dependencies: ["WorldModel", "Assets", "Voxel", "Meshing", "Diagnostics", "Concurrency", "RenderStyle"],
            path: "Engine/Rendering/Sources",
            resources: [.process("Terrain.metal")]),
        .target(name: "PixelUI", path: "UI/PixelUI/Sources", resources: [.copy("CommandArt")]),
        .target(
            name: "DataUI",
            dependencies: [
                "DataEditing", "Analysis", "PixelUI", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "Document", "Concurrency",
            ], path: "UI/DataUI/Sources"),
        .target(
            name: "Maps",
            dependencies: ["RenderStyle", "Minecraft", "WorldModel", "Assets", "Meshing", "MapsCore", "Document", "Streaming", "Concurrency", "PixelUI"],
            path: "Features/Maps/Sources", resources: [.process("Map.metal")]),
        .target(
            name: "Inspection",
            dependencies: ["Diagnostics", "WorldFiles", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "Document", "Concurrency"],
            path: "Features/Inspection/Sources"),
        .target(
            name: "Analysis",
            dependencies: ["Minecraft", "FileIO", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "Document", "Concurrency", "MapsCore", "RenderStyle"],
            path: "Features/Analysis/Sources"),
        .target(
            name: "Editing",
            dependencies: [
                "Inspection", "DataEditing", "Analysis", "Diagnostics", "WorldFiles", "Streaming", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel",
                "Meshing", "Document", "Concurrency",
            ], path: "Features/Editing/Sources"),
        .target(
            name: "DataEditing", dependencies: ["Diagnostics", "Minecraft", "WorldModel", "Formats", "Document", "WorldFiles", "Concurrency", "Voxel"],
            path: "Features/DataEditing/Sources"),
        .target(
            name: "Batch",
            dependencies: [
                "FileIO", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "Document", "WorldFiles", "Streaming", "Concurrency", "Analysis",
            ], path: "Features/Batch/Sources"),
        .testTarget(
            name: "BatchTests", dependencies: ["Batch", "Concurrency", "Document", "Formats", "Streaming", "TestSupport", "Voxel", "WorldFiles", "WorldModel"],
            path: "Features/Batch/Tests"),
        .target(
            name: "Shell",
            dependencies: [
                "Atlas", "AtlasCore", "Workshop", "Jigsaw", "JigsawCore", "Maps", "Inspection", "Analysis", "Editing", "DataEditing", "Batch", "PixelUI",
                "DataUI", "FileIO", "Minecraft", "WorldModel", "Concurrency", "Diagnostics", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document",
                "WorldFiles", "Streaming", "Rendering", "RenderStyle",
            ], path: ".",
            exclude: [
                "Features/Atlas", "Features/Workshop/AGENTS.md", "Features/Workshop/Sources", "Features/Workshop/Tests", "Features/Jigsaw/AGENTS.md",
                "Features/Jigsaw/Sources", "Features/Jigsaw/Tests", "Features/Maps/AGENTS.md", "Features/Inspection/AGENTS.md", "Features/Analysis/AGENTS.md",
                "Features/Editing/AGENTS.md", "Features/DataEditing/AGENTS.md", "Features/Batch/AGENTS.md", "Shell/AGENTS.md", "TestSupport", "Tools", "Engine",
                "UI", "Shell/Tests", "Features/Analysis/Tests", "Features/DataEditing/Tests", "Features/Editing/Tests", "Features/Batch",
                "Features/Maps/Sources",
                "Features/Inspection/Sources", "Features/Analysis/Sources", "Features/Editing/Sources", "Features/DataEditing/Sources",
            ],
            sources: [
                "Shell/Sources", "Features/Jigsaw/Composition", "Features/Maps/Composition", "Features/Inspection/Composition", "Features/Analysis/Composition",
                "Features/Editing/Composition", "Features/DataEditing/Composition", "Features/Workshop/Composition",
            ]),
    ]
)

for target in package.targets {
    if target.name == "RenderStyle" {
        target.cSettings = (target.cSettings ?? []) + [.treatAllWarnings(as: .error)]
    } else {
        target.swiftSettings = (target.swiftSettings ?? []) + [.treatAllWarnings(as: .error), .treatWarning("StrictMemorySafety", as: .warning)]
    }
}
