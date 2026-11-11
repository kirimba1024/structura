import Assets
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ObjectTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private static let resources = Result { () throws -> MaterialLibrary in
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Minecraft 1.21.1 resources are not installed") }
        return try TestResources.java1211Materials()
    }

    private func entity(_ id: String = "pig", x: Double = 3, extra: [String: NBT] = [:]) -> NBT {
        .compound(
            [
                "id": .string("minecraft:" + id), "Pos": .list(type: 6, [.double(x), .double(17), .double(5)]),
                "Rotation": .list(type: 5, [.float(0), .float(0)]),
            ].merging(extra) { _, new in new })
    }

    func testEntityDataRetainsPassengersAndRejectsInvalidCoordinates() throws {
        let values = try WorldEntity.read(.list(type: 10, [entity("boat", extra: ["Passengers": .list(type: 10, [entity()]), "CustomName": .string("Kept")])]))
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values[0].data["CustomName"]?.text, "Kept")
        XCTAssertEqual(values[1].position, SIMD3(3, 17, 5))
        XCTAssertThrowsError(try WorldEntity.read(.list(type: 10, [entity(x: .nan)])))
        XCTAssertThrowsError(try WorldEntity.read(.list(type: 10, [entity(x: 30_000_001)])))
    }

    func testNegativeBlockEntityAddressAndUnknownFieldsArePreserved() throws {
        let data: NBT = .compound(["id": .string("minecraft:chest"), "x": .int(-1), "y": .int(-64), "z": .int(-17), "LootTable": .string("custom:loot")])
        let list = NBT.list(type: 10, [data])
        let result = try BlockEntity.read(list, address: ColumnAddress(x: -1, z: -2))
        XCTAssertEqual(result[0].position, BlockPosition(x: -1, y: -64, z: -17))
        XCTAssertEqual(result[0].data["LootTable"]?.text, "custom:loot")
        XCTAssertThrowsError(try BlockEntity.read(list, address: address))
    }

    func testEntityOnlyChangeInvalidatesPersistentTerrainEvenWithNoResidentStore() async throws {
        let world = try makeTestWorld()
        let cache = world.appendingPathComponent("cache")
        defer { try? FileManager.default.removeItem(at: world) }
        try writeEntities(entity(), world: world)
        let store = WorldStore(world: world, byteLimit: 0)
        let inputs = try await store.inputs(address)
        XCTAssertNotNil(inputs?.entities)
        let column = try await store.neighborhood(XCTUnwrap(inputs)).0
        XCTAssertEqual(column.entities.count, 1)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let cold = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: cache))
        _ = try await cold.prepare(address)
        await cold.finish()
        let warm = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: cache))
        let reused = try await warm.prepare(address)
        XCTAssertTrue(reused?.reused == true)
        let stats = await warm.statistics()
        XCTAssertEqual(stats.decodes, 0)
        try writeEntities(entity(x: 4), world: world)
        let changed = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: cache))
        let rebuilt = try await changed.prepare(address)
        XCTAssertFalse(rebuilt?.reused == true)
        await changed.finish()
    }

    func testSpecialBlocksAndCreaturesProduceCachedGeometryWithoutFallbackCubes() throws {
        let materials = try Self.resources.get()
        let library = try XCTUnwrap(materials.objects)
        let state = BlockState(name: "minecraft:chest", properties: ["facing": "east", "type": "single", "waterlogged": "false"])
        var indices = Array(repeating: UInt16(0), count: 4096)
        indices[1 + 4 * 16] = 1
        var column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [
                1: SectionPage(
                    y: 1,
                    palette: [BlockState(name: "minecraft:air", properties: [:]), state], indices: indices)
            ], sourceBytes: 0, fingerprint: 12)
        column.entities = try WorldEntity.read(.list(type: 10, [entity("pig")]))
        let terrain = TerrainMesher.build(column, neighbors: [:], materials: materials)
        XCTAssertTrue(terrain.opaque.isEmpty)
        XCTAssertTrue(terrain.approximateStates.isEmpty)
        let packet = try ObjectMesher(library: library).attach(to: terrain, column: column)
        XCTAssertGreaterThan(packet.objects.count, 18)
        XCTAssertTrue(packet.objects.allSatisfy(\.valid))
        let creatures = packet.objects.filter(\.isCreature)
        XCTAssertFalse(creatures.isEmpty)
        XCTAssertLessThan(creatures.count, packet.objects.count)
        XCTAssertTrue(packet.objects.prefix(packet.objects.count - creatures.count).allSatisfy { !$0.isCreature })
        XCTAssertTrue(packet.approximateStates.isEmpty)
        XCTAssertEqual(MemoryLayout<ObjectQuad>.stride, 112)
        let encoded = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        let decoded = try TerrainPacketCodec.decode(encoded, address: address, layerCount: materials.textures.count, modelCount: materials.models!.quads.count)
        XCTAssertEqual(packet.objects.withUnsafeBytes { Data($0) }, decoded.objects.withUnsafeBytes { Data($0) })
    }

    func testEntityGeometryBudgetKeepsHealthyTerrainAndEverySavedRecord() throws {
        let materials = try Self.resources.get()
        let library = try XCTUnwrap(materials.objects)
        var column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [
                1: SectionPage(
                    y: 1,
                    palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
            ], sourceBytes: 0, fingerprint: 1)
        column.entities = try WorldEntity.read(.list(type: 10, Array(repeating: entity("pig"), count: 20_000)))
        let terrain = TerrainMesher.build(column, neighbors: [:], materials: materials)
        XCTAssertFalse(terrain.opaque.isEmpty)
        let packet = try ObjectMesher(library: library).attach(to: terrain, column: column)
        XCTAssertEqual(column.entities.count, 20_000)
        XCTAssertEqual(packet.opaque.count, terrain.opaque.count)
        XCTAssertFalse(packet.entityRanges.isEmpty)
        XCTAssertLessThan(packet.entityRanges.count, column.entities.count)
        XCTAssertLessThanOrEqual(packet.objects.count * MemoryLayout<ObjectQuad>.stride, 16 << 20)
        XCTAssertTrue(packet.objects.allSatisfy(\.valid))
        XCTAssertTrue(packet.issues.contains { $0.hasPrefix("Entity geometry budget:") && $0.contains("20000") })
        XCTAssertEqual(packet.entityRanges.last?.quads.upperBound, packet.objects.count)
    }

    func testDistinctBedHalvesChestHalvesAndShulkerFacings() throws {
        let models = try XCTUnwrap(Self.resources.get().objects)
        func shape(_ name: String, _ properties: [String: String]) throws -> [ObjectQuad] {
            try XCTUnwrap(models.block(BlockState(name: "minecraft:" + name, properties: properties)))
        }
        func bytes(_ shapes: [ObjectQuad]) -> Data { shapes.withUnsafeBytes { Data($0) } }
        XCTAssertNotEqual(bytes(try shape("red_bed", ["part": "head"])), bytes(try shape("red_bed", ["part": "foot"])))
        XCTAssertNotEqual(bytes(try shape("chest", ["type": "left"])), bytes(try shape("chest", ["type": "right"])))
        XCTAssertNotEqual(bytes(try shape("shulker_box", ["facing": "up"])), bytes(try shape("shulker_box", ["facing": "east"])))
        XCTAssertGreaterThan(try shape("white_banner", [:]).count, 6)
        let north = try shape("chest", ["type": "single"])
        let east = north.map { $0.rotated(degrees: 90) }
        XCTAssertNotEqual(bytes(north), bytes(east))
        XCTAssertTrue(east.allSatisfy(\.valid))
    }

    func testPotDecorationAndSignTextUseSourceNBT() throws {
        let library = try XCTUnwrap(Self.resources.get().objects)
        let details = BlockObjectDetails(library: library)
        let state = BlockState(name: "minecraft:decorated_pot", properties: [:])
        let original = try XCTUnwrap(library.block(state))
        let data = NBT.compound([
            "sherds": .list(
                type: 8, [.string("minecraft:angler_pottery_sherd"), .string("minecraft:brick"), .string("minecraft:brick"), .string("minecraft:brick")])
        ])
        var approximate = Set<String>()
        let changed = details.apply(original, state: state, data: data, approximate: &approximate)
        XCTAssertEqual(changed.count, original.count)
        XCTAssertNotEqual(changed[0].geometry.uv0, original[0].geometry.uv0)
        XCTAssertEqual(changed[1].geometry.uv0, original[1].geometry.uv0)
        let sign = BlockState(name: "minecraft:oak_sign", properties: ["rotation": "0"])
        let lines = NBT.compound(["front_text": .compound(["messages": .list(type: 8, [.string("{\"text\":\"A\",\"extra\":[{\"text\":\"B\"}]}")])])])
        let board = try XCTUnwrap(library.block(sign))
        XCTAssertEqual(details.apply(board, state: sign, data: lines, approximate: &approximate).count, board.count + 2)
        XCTAssertTrue(approximate.isEmpty)
    }

    func testLooseItemsAndFallingBlocksUseTheirOwnGeometry() throws {
        let materials = try Self.resources.get()
        let library = try XCTUnwrap(materials.objects)
        let objects = EntityItems(library: library, materials: materials)
        let item = try XCTUnwrap(WorldEntity.read(.list(type: 10, [entity("item", extra: ["Item": .compound(["id": .string("minecraft:diamond")])])])).first)
        let itemQuads = try XCTUnwrap(objects.quads(item))
        XCTAssertGreaterThan(itemQuads.count, 2)
        XCTAssertTrue(itemQuads.allSatisfy(\.valid))
        XCTAssertTrue(itemQuads.flatMap(\.points).contains { abs($0.z) > 0.001 })
        let sand = try XCTUnwrap(
            WorldEntity.read(.list(type: 10, [entity("falling_block", extra: ["BlockState": .compound(["Name": .string("minecraft:sand")])])])).first)
        XCTAssertEqual(try objects.quads(sand)?.count, 6)
        XCTAssertTrue(try objects.quads(sand)!.allSatisfy(\.valid))
        let malformed = try XCTUnwrap(WorldEntity.read(.list(type: 10, [entity("cat", extra: ["CatType": .double(.nan)])])).first)
        XCTAssertNotNil(EntityAppearance(malformed, models: library))
    }

    func testAtlasKeepsOriginalTextureResolutionAndTransparentPixels() throws {
        let atlas = try XCTUnwrap(Self.resources.get().objects?.atlas)
        let tile = try XCTUnwrap(atlas.tiles["entity/player/wide/steve"])
        XCTAssertEqual(tile.size, SIMD2(64, 64))
        let edge = (Int(tile.origin.y) * atlas.width + Int(tile.origin.x)) * 4
        XCTAssertEqual(Array(atlas.pixels[edge..<(edge + 4)]), Array(atlas.pixels[(edge - 4)..<edge]))
        XCTAssertGreaterThan(atlas.tiles.count, 500)
        XCTAssertLessThanOrEqual(atlas.pixels.count, 64 << 20)
    }

    private func writeEntities(_ entity: NBT, world: URL) throws {
        func integer(_ value: UInt64, _ size: Int) -> Data {
            Data((0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
        }
        func string(_ text: String) -> Data { integer(UInt64(text.utf8.count), 2) + Data(text.utf8) }
        func kind(_ tag: NBT) -> UInt8 {
            switch tag {
            case .int: 3
            case .float: 5
            case .double: 6
            case .string: 8
            case .list: 9
            case .compound: 10
            case .ints: 11
            default: 0
            }
        }
        func payload(_ tag: NBT) -> Data {
            switch tag {
            case .int(let v): return integer(UInt64(UInt32(bitPattern: v)), 4)
            case .float(let v): return integer(UInt64(v.bitPattern), 4)
            case .double(let v): return integer(v.bitPattern, 8)
            case .string(let v): return string(v)
            case .ints(let v): return integer(UInt64(v.count), 4) + v.reduce(Data()) { $0 + integer(UInt64(UInt32(bitPattern: $1)), 4) }
            case .list(let type, let v): return Data([type]) + integer(UInt64(v.count), 4) + v.reduce(Data()) { $0 + payload($1) }
            case .compound(let fields):
                return fields.keys.sorted().reduce(Data()) { $0 + Data([kind(fields[$1]!)]) + string($1) + payload(fields[$1]!) } + Data([0])
            default: return Data()
            }
        }
        let root = NBT.compound(["Position": .ints([0, 0]), "DataVersion": .int(3955), "Entities": .list(type: 10, [entity])])
        let nbt = Data([10, 0, 0]) + payload(root)
        let record = integer(UInt64(nbt.count + 1), 4) + Data([3]) + nbt
        var region = Data(repeating: 0, count: 12288)
        region.replaceSubrange(0..<4, with: [0, 0, 2, 1])
        region.replaceSubrange(8192..<(8192 + record.count), with: record)
        let folder = world.appendingPathComponent("entities")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try region.write(to: folder.appendingPathComponent("r.0.0.mca"))
    }
}
