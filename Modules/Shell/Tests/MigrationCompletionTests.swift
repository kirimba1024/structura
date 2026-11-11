import Assets
import Document
import Formats
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MigrationCompletionTests: XCTestCase {
    let stone = BlockState(name: "minecraft:stone", properties: [:])
    let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    func testIndependentLegacyStatesRoundTripAndPairedStatesRequireContext() throws {
        var checked = Set<BlockState>()
        for id in 0...255 {
            for metadata in 0...15 {
                guard let state = try? LegacySchematic.state(id, data: metadata), checked.insert(state).inserted else { continue }
                let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
                if ["lower", "upper"].contains(state.properties["half"] ?? "") {
                    XCTAssertThrowsError(try LegacySchematic.root(value))
                    continue
                }
                let decoded = try LegacySchematic.read(LegacySchematic.root(value))
                XCTAssertEqual(decoded.state(BlockPosition.zero), state)
            }
        }
        XCTAssertGreaterThan(checked.count, 1200)
        XCTAssertEqual(try LegacySchematic.state(53, data: 5).properties["half"], "top")
    }
    func testSelectedPaletteEditDoesNotChangeOtherVariantsOrDuplicateSlots() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("output.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone, dirt], indices: [0, 1], objects: [])
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail() }
        root["palette"] = nil
        root["palettes"] = .list(type: 9, [.list(type: 10, [stone.nbt, dirt.nbt]), .list(type: 10, [dirt.nbt, stone.nbt])])
        try StructureFormat.writeRoot(.compound(root), to: input)
        let source = try StructureSource(file: input, paletteIndex: 1)
        let edited = BlockClipboard(dataVersion: 3955, size: value.size, palette: [dirt], indices: [0, 0], objects: [])
        try source.export(edited, to: output)
        let primary = try StructureSource(file: output)
        let secondary = try StructureSource(file: output, paletteIndex: 1)
        XCTAssertEqual(primary.clipboard.state(BlockPosition(x: 1, y: 0, z: 0)), dirt)
        XCTAssertEqual(secondary.clipboard.state(BlockPosition(x: 1, y: 0, z: 0)), dirt)
        XCTAssertNotEqual(primary.source(ColumnAddress(x: 0, z: 0))?.digest, secondary.source(ColumnAddress(x: 0, z: 0))?.digest)
    }
    func testLitematicSelectedRegionPreservesNeighborsAndGrowthReopens() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.litematic")
        let output = folder.appendingPathComponent("output.litematic")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        guard case .compound(var root) = try LitematicFormat.root(value), case .compound(var regions)? = root["Regions"],
            case .compound(var extra)? = regions["Selection"]
        else { return XCTFail() }
        extra["Position"] = .compound(["x": .int(10), "y": .int(0), "z": .int(0)])
        extra["Marker"] = .string("keep")
        regions["Other"] = .compound(extra)
        root["Regions"] = .compound(regions)
        try StructureFormat.writeRoot(.compound(root), to: input)
        let source = try StructureSource(file: input, region: "Selection")
        let grown = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [stone, dirt], indices: [1, 0, 1], objects: [])
        let extent = BlockSelection(BlockPosition(x: -1, y: 0, z: 0), BlockPosition(x: 1, y: 0, z: 0))
        try source.encoded(grown, to: output, extent: extent, output: .document).write(to: output)
        let saved = try StructureSource(file: output, region: "Selection")
        XCTAssertEqual(saved.bounds, extent)
        for x in 0..<3 { XCTAssertEqual(saved.clipboard.state(BlockPosition(x: x, y: 0, z: 0)), grown.state(BlockPosition(x: x, y: 0, z: 0))) }
        XCTAssertEqual(saved.root["Regions"]?["Other"], .compound(extra))
        XCTAssertEqual(saved.root["Metadata"]?["TotalBlocks"]?.integer, 4)
        XCTAssertEqual(saved.root["Metadata"]?["RegionCount"]?.integer, 2)
        XCTAssertEqual(saved.root["Metadata"]?["EnclosingSize"]?["x"]?.integer, 12)
    }
    func testLitematicEditsBetweenRegionsCreateAnExactNewRegion() throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        guard case .compound(var root) = try LitematicFormat.root(value), case .compound(var regions)? = root["Regions"],
            case .compound(var extra)? = regions["Selection"]
        else { return XCTFail() }
        extra["Position"] = .compound(["x": .int(4), "y": .int(0), "z": .int(0)])
        regions["Other"] = .compound(extra)
        root["Regions"] = .compound(regions)
        let edited = BlockClipboard(dataVersion: 3955, size: SIMD3(5, 1, 1), palette: [stone, dirt], indices: [0, .max, 1, .max, 0], objects: [])
        let saved = try LitematicFormat.updating(.compound(root), with: edited)
        let restored = try LitematicFormat.read(saved)
        for x in 0..<5 { XCTAssertEqual(restored.state(BlockPosition(x: x, y: 0, z: 0)), edited.state(BlockPosition(x: x, y: 0, z: 0))) }
        XCTAssertEqual(saved["Metadata"]?["TotalBlocks"]?.integer, 3)
    }
    func testArticulatedPoseRotatesAroundPartPivotAndHonorsVisibility() throws {
        let face: [[Float]] = [[1, 0, 0, 0, 0], [2, 0, 0, 1, 0], [2, 1, 0, 1, 1], [1, 1, 0, 0, 1]]
        let arm = ModelPart(transform: [10, 2, 0, 0, 0, 0, 1, 1, 1], cubes: [.init(quads: [face])], children: [:])
        let root = ModelPart(transform: [0, 0, 0, 0, 0, 0, 1, 1, 1], cubes: [], children: ["left_arm": arm])
        let pose: NBT = .compound([
            "id": .string("minecraft:armor_stand"), "ShowArms": .byte(1), "Pose": .compound(["LeftArm": .list(type: 5, [.float(0), .float(0), .float(90)])]),
        ])
        let points = try XCTUnwrap(ArticulatedModel.faces(root, data: pose).first)
        XCTAssertEqual(points[0][0], 10, accuracy: 0.0001)
        XCTAssertEqual(points[0][1], 3, accuracy: 0.0001)
        XCTAssertTrue(ArticulatedModel.faces(root, data: .compound(["id": .string("minecraft:armor_stand")])).isEmpty)
        XCTAssertTrue(ArticulatedModel.faces(root, data: pose, only: ["right_arm"]).isEmpty)
    }
    func testBedrockGrowthKeepsExtentAndNativeFields() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.mcstructure")
        let output = folder.appendingPathComponent("output.mcstructure")
        let value = BlockClipboard(dataVersion: 3953, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        guard case .compound(var root) = try BedrockDocument.root(value) else { return XCTFail() }
        root["Marker"] = .string("keep")
        try StructureFormat.writeRoot(.compound(root), to: input)
        let source = try StructureSource(file: input)
        let grown = BlockClipboard(dataVersion: 3953, size: SIMD3(2, 1, 1), palette: [stone, dirt], indices: [1, 0], objects: [])
        let extent = BlockSelection(BlockPosition(x: -1, y: 0, z: 0), BlockPosition.zero)
        try source.encoded(grown, to: output, extent: extent, output: .document).write(to: output)
        let saved = try StructureSource(file: output)
        XCTAssertEqual(saved.bounds, extent)
        XCTAssertEqual(saved.root["Marker"], .string("keep"))
        XCTAssertEqual(saved.clipboard.state(BlockPosition.zero), dirt)
    }
    func testPlacementCleanupRetainsRoomAndWindowButOmitsExteriorAir() throws {
        let size = SIMD3(9, 7, 9)
        var indices = [UInt32](repeating: 1, count: size.x * size.y * size.z)
        for y in 1...5 {
            for z in 1...7 {
                for x in 1...7 {
                    if x == 1 || x == 7 || z == 1 || z == 7 || y == 1 || y == 5 { indices[x + z * 9 + y * 81] = 0 }
                }
            }
        }
        indices[1 + 4 * 9 + 3 * 81] = 1
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: [stone, BlockState.air], indices: indices, objects: [])
        let cleaned = try PlacementCleanup.cleanup(value)
        XCTAssertEqual(cleaned.offset, BlockPosition(x: 1, y: 1, z: 1))
        XCTAssertTrue(cleaned.value.state(BlockPosition(x: 3, y: 2, z: 3))?.isAir == true)
        XCTAssertTrue(cleaned.value.state(BlockPosition(x: 0, y: 2, z: 3))?.isAir == true)
        let report = try AestheticAnalysis.report(value)
        XCTAssertEqual(report.roofLevels, 1)
        XCTAssertGreaterThan(report.flatWallShare, 0)
    }
    func testLegacySectionCorruptionFailsAndSparseAxisOrderIsXYZ() throws {
        var data = Data("SCS1".utf8)
        data.append(contentsOf: [2, 1, 0, 0x23, 1, 7, 0, 0, 0])
        let decoded = try LegacySection.decode(data)
        XCTAssertEqual(decoded[0x123], 7)
        XCTAssertEqual(try LegacySection.point(0x123, address: [-1, 2, 3]), [-15, 34, 51])
        data.append(0)
        XCTAssertThrowsError(try LegacySection.decode(data))
    }
}

extension MigrationCompletionTests {
    func testBedrockTableAndWaterloggedStairsRoundTrip() throws {
        let table = try BedrockTranslation.shared.get()
        XCTAssertEqual(table.states.count, 14215)
        let stairs = try BlockCatalog.resolve("oak_stairs[facing=east,waterlogged=true]")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stairs], indices: [0], objects: [])
        let root = try BedrockDocument.root(value)
        let document = try BedrockDocument(root)
        XCTAssertFalse(document.hasUnsupportedSecondary)
        XCTAssertEqual(try StructureFormat.read(root).state(BlockPosition.zero), stairs)
        let upperDoor: NBT = .compound([
            "name": .string("minecraft:wooden_door"), "version": .int(18_153_475),
            "states": .compound(["direction": .int(0), "door_hinge_bit": .byte(0), "open_bit": .byte(0), "upper_block_bit": .byte(1)]),
        ])
        XCTAssertThrowsError(try BedrockStates.java(upperDoor))
        XCTAssertEqual(try BedrockStates.java(upperDoor, allowLoss: true).name, "minecraft:oak_door")
    }
    func testEveryReversibleBedrockStateRoundTripsInOneStructure() throws {
        let reverse = try BedrockTranslation.reverse.get()
        let states = reverse.keys.sorted { $0.identifier < $1.identifier }
        XCTAssertEqual(states.count, 8303)
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: 32 * 9 * 32)
        for i in states.indices { indices[i] = UInt32(i) }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(32, 9, 32), palette: states, indices: indices, objects: [])
        let restored = try StructureFormat.read(BedrockDocument.root(value))
        for i in states.indices {
            XCTAssertEqual(restored.state(BlockPosition(x: i % 32, y: i / 1024, z: i / 32 % 32)), states[i], states[i].identifier)
        }
    }
    func testSQLiteFixtureRestoresCurrentOverlayAndTypedInventory() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/LegacyProject.sqlite")
        let original = try Data(contentsOf: fixture)
        let output = folder.appendingPathComponent("Recovered.nbt")
        try LegacyProjectImport.recover(fixture, to: output)
        let value = try StructureFormat.read(output)
        XCTAssertEqual(value.size, SIMD3(20, 2, 3))
        XCTAssertEqual(value.state(BlockPosition.zero)?.name, "minecraft:gold_block")
        XCTAssertEqual(value.state(BlockPosition(x: 19, y: 1, z: 2))?.name, "minecraft:glass")
        XCTAssertEqual(value.objects.first?.data["Items"]?.items.first?["Slot"], .byte(0))
        XCTAssertEqual(value.objects.first?.data["Items"]?.items.first?["count"], .int(3))
        XCTAssertEqual(try Data(contentsOf: fixture), original)
        let previous = folder.appendingPathComponent("Previous.nbt")
        try LegacyProjectImport.recover(fixture, to: previous, revision: 1)
        XCTAssertEqual(try StructureFormat.read(previous).state(BlockPosition.zero), stone)
    }
    func testCreationUndoAfterSaveRemovesColumnAndRedoRecreatesIt() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: root.appendingPathComponent("level.dat"))
        let store = WorldStore(world: root)
        let document = WorldDocument(world: root, persistence: DocumentPersistence.world(root), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        let p = BlockPosition(x: 0, y: 64, z: 0)
        _ = try await document.createColumns(BlockSelection(p, p), id: UUID())
        _ = try await document.save()
        XCTAssertNotNil(try AnvilReader(world: root).read(p.column))
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertNil(try AnvilReader(world: root).read(p.column))
        let reopened = WorldDocument(world: root, persistence: DocumentPersistence.world(root), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        let fresh = await reopened.status()
        XCTAssertFalse(fresh.canUndo)
        XCTAssertFalse(fresh.canRedo)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertNotNil(try AnvilReader(world: root).read(p.column))
    }
    func testCustomDimensionHeightCreatesAllSections() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let dimension = root.appendingPathComponent("dimensions/test/tall")
        try FileManager.default.createDirectory(at: dimension.appendingPathComponent("region"), withIntermediateDirectories: true)
        let metadata: NBT = .compound([
            "Data": .compound([
                "DataVersion": .int(3955),
                "WorldGenSettings": .compound([
                    "dimensions": .compound([
                        "test:tall": .compound([
                            "type": .compound(["min_y": .int(-128), "height": .int(768)]),
                            "generator": .compound(["type": .string("minecraft:flat"), "settings": .compound(["biome": .string("minecraft:plains")])]),
                        ])
                    ])
                ]),
            ])
        ])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: root.appendingPathComponent("level.dat"))
        let info = try AnvilReader(world: dimension).growthVersion()
        XCTAssertEqual(info.height, WorldHeight(minimum: -128, height: 768))
        let store = WorldStore(world: dimension)
        let document = WorldDocument(
            world: dimension, persistence: DocumentPersistence.world(dimension), sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        let p = BlockPosition(x: 1, y: 500, z: 1)
        let selection = BlockSelection(p, p)
        _ = try await document.createColumns(selection, id: UUID())
        _ = try await document.fill(selection, with: stone, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: dimension).read(p.column)?.sections[p.section]?.state(1, 4, 1), stone)
        let saved = try XCTUnwrap(AnvilReader(world: dimension).read(p.column))
        XCTAssertEqual(saved.sections.count, 48)
        XCTAssertEqual(Set(saved.biomes?.values.flatMap(\.palette) ?? []), ["minecraft:plains"])
    }
}
