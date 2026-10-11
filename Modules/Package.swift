// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Structura",
    platforms: [.macOS(.v15)],
    products: [.library(name: "StructuraModules", targets: ["Shell"])],
    targets: [
        .target(name: "RenderStyle", path: "Engine/RenderStyle", publicHeadersPath: "include"),
        .target(name: "Minecraft", path: "Engine/Minecraft/Sources"),
        .testTarget(name: "MinecraftTests", dependencies: ["Minecraft"], path: "Engine/Minecraft/Tests"),
        .target(name: "WorldModel", dependencies: ["Minecraft"], path: "Engine/WorldModel/Sources"),
        .testTarget(name: "WorldModelTests", dependencies: ["WorldModel"], path: "Engine/WorldModel/Tests"),
        .target(name: "FileIO", dependencies: ["WorldModel"], path: "Engine/FileIO/Sources", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "FileIOTests", dependencies: ["FileIO", "WorldModel"], path: "Engine/FileIO/Tests"),
        .target(name: "Concurrency", path: "Engine/Concurrency/Sources"),
        .testTarget(name: "ConcurrencyTests", dependencies: ["Concurrency"], path: "Engine/Concurrency/Tests"),
        .target(name: "Diagnostics", dependencies: ["Minecraft", "WorldModel", "Concurrency"], path: "Engine/Diagnostics/Sources"),
        .target(name: "Formats", dependencies: ["FileIO", "Minecraft", "WorldModel"], path: "Engine/Formats/Sources",
            resources: [.process("BlockStates.json"), .process("LegacyStates.json"), .process("LegacyEntityNames.json"), .process("BedrockStates.json.gz"), .process("BedrockHistorical.json.gz"), .process("JavaHistorical.json.gz"), .copy("Licenses")], linkerSettings: [.linkedLibrary("z")]),
        .testTarget(name: "FormatsTests", dependencies: ["Formats", "WorldModel"], path: "Engine/Formats/Tests"),
        .target(name: "Assets", dependencies: ["Minecraft", "WorldModel", "Formats", "Concurrency", "RenderStyle"], path: "Engine/Assets/Sources",
            resources: [.process("ObjectModels.json"), .process("ResourceNotes.json")]),
        .target(name: "Voxel", dependencies: ["Minecraft", "WorldModel", "Formats", "Assets"], path: "Engine/Voxel/Sources"),
        .target(name: "Meshing", dependencies: ["Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "RenderStyle"], path: "Engine/Meshing/Sources"),
        .target(name: "MapsCore", dependencies: ["Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing"], path: "Engine/MapsCore/Sources"),
        .target(name: "Document", dependencies: ["Minecraft", "WorldModel", "Formats", "Voxel", "Meshing", "MapsCore", "Concurrency"], path: "Engine/Document/Sources"),
        .target(name: "WorldFiles", dependencies: ["FileIO", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "Concurrency"], path: "Engine/WorldFiles/Sources"),
        .target(name: "Streaming", dependencies: ["FileIO", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "WorldFiles", "Concurrency"], path: "Engine/Streaming/Sources", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "Rendering", dependencies: ["Minecraft", "WorldModel", "Assets", "Voxel", "Meshing", "MapsCore", "Diagnostics", "Concurrency", "RenderStyle"], path: "Engine/Rendering/Sources",
            resources: [.process("Terrain.metal")]),
        .target(name: "PixelUI", path: "UI/PixelUI/Sources", resources: [.process("Monocraft.ttf"), .process("OFL.txt")]),
        .target(name: "DataUI", dependencies: ["Analysis", "PixelUI", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "Concurrency"], path: "UI/DataUI/Sources"),
        .target(name: "Maps", dependencies: ["Diagnostics", "Rendering", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "WorldFiles", "Streaming", "Concurrency", "PixelUI"], path: "Features/Maps/Sources", resources: [.process("Map.metal")]),
        .target(name: "Inspection", dependencies: ["Diagnostics", "Rendering", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "Streaming", "Concurrency", "PixelUI"], path: "Features/Inspection/Sources"),
        .target(name: "Analysis", dependencies: ["Rendering", "FileIO", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "Concurrency"], path: "Features/Analysis/Sources"),
        .target(name: "Editing", dependencies: ["Inspection", "DataUI", "DataEditing", "Analysis", "Diagnostics", "WorldFiles", "Streaming", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "Concurrency", "Rendering", "PixelUI"], path: "Features/Editing/Sources"),
        .target(name: "DataEditing", dependencies: ["Diagnostics", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "WorldFiles", "Concurrency", "PixelUI", "DataUI"], path: "Features/DataEditing/Sources"),
        .target(name: "Batch", dependencies: ["FileIO", "Minecraft", "WorldModel", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "WorldFiles", "Streaming", "Concurrency", "Analysis"], path: "Features/Batch/Sources"),
        .target(name: "Shell", dependencies: ["Maps", "Inspection", "Analysis", "Editing", "DataEditing", "Batch", "PixelUI", "DataUI", "FileIO", "Minecraft", "RenderStyle", "WorldModel", "Concurrency", "Diagnostics", "Formats", "Assets", "Voxel", "Meshing", "MapsCore", "Document", "WorldFiles", "Streaming", "Rendering"], path: ".", exclude: ["Engine", "UI", "Shell/Tests", "Features/Batch", "Features/Maps/Sources", "Features/Inspection/Sources", "Features/Analysis/Sources", "Features/Editing/Sources", "Features/DataEditing/Sources"], sources: ["Shell/Sources", "Features/Maps/Composition", "Features/Inspection/Composition", "Features/Analysis/Composition", "Features/Editing/Composition", "Features/DataEditing/Composition", "Features/Workshop/Composition"])
    ]
)
