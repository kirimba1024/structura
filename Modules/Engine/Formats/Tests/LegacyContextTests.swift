import Formats
import Foundation
import WorldModel
import XCTest

final class LegacyContextTests: XCTestCase {
    func testForeignBlockEntitiesCannotMasqueradeAsVanillaNumericBlocks() throws {
        let object: NBT = .compound([
            "id": .string("cfmCouch"), "x": .int(0), "y": .int(0), "z": .int(0), "colour": .byte(7), "Exact": .long(9_007_199_254_740_993),
        ])
        let value = try LegacySchematic.read(root([209], data: [1], objects: [object]))
        let marker = try XCTUnwrap(value.palette.first)
        XCTAssertEqual(marker.name, LegacyBlockContext.unresolvedName)
        XCTAssertEqual(marker.properties["id"], "209")
        XCTAssertNotNil(marker.properties["block_entity"])
        XCTAssertNil(LegacyBlockContext.displayState(marker))
        XCTAssertEqual(value.objects.first?.data, object)
        XCTAssertThrowsError(try LegacyBlockContext.validateGameOutput(value))
        let encoded = try StructureFormat.encodedRoot(StructureFormat.root(value, spongeVersion: 3), extension: "schem")
        let loaded = try StructureFormat.load(encoded, text: false)
        XCTAssertEqual(try StructureFormat.read(loaded.root).objects, value.objects)
        let chest: NBT = .compound(["id": .string("Chest"), "x": .int(0), "y": .int(0), "z": .int(0)])
        let vanilla = try LegacySchematic.read(root([54], data: [2], objects: [chest]))
        XCTAssertEqual(vanilla.palette.first?.name, "minecraft:chest")
        XCTAssertEqual(vanilla.objects.first?.data["id"], .string("minecraft:chest"))
    }

    func testProducerSpecificExtendedIDOrderIncludesOddVolumesAndRegistryRemapping() throws {
        guard case .compound(var fields) = root([300, 1, 1, 511, 700], data: [0, 0, 0, 0, 0]) else { return XCTFail() }
        fields["SchematicaMapping"] = .compound([
            "minecraft:stone": .short(300), "minecraft:grass": .short(1), "minecraft:dirt": .short(511), "minecraft:glass": .short(700),
        ])
        fields["AddBlocks"] = .bytes(Data([0x10, 0x01, 0x20]))
        let schematic = try LegacySchematic.read(.compound(fields))
        XCTAssertEqual(
            schematic.indices.map { schematic.palette[Int($0)].name },
            ["minecraft:stone", "minecraft:grass_block", "minecraft:grass_block", "minecraft:dirt", "minecraft:glass"])
        fields["SchematicaMapping"] = nil
        fields["BlockIDs"] = .compound([
            "300": .string("minecraft:stone"), "1": .string("minecraft:grass"), "511": .string("minecraft:dirt"), "700": .string("minecraft:glass"),
        ])
        fields["AddBlocks"] = .bytes(Data([0x10, 0x01, 0x20]))
        XCTAssertTrue(try LegacySchematic.sameBlocks(schematic, LegacySchematic.read(.compound(fields))))
        fields["BlockIDs"] = nil
        fields["Biomes"] = .bytes(Data(repeating: 0, count: 5))
        let mcedit = try LegacySchematic.read(.compound(fields))
        XCTAssertEqual(mcedit.state(.zero)?.properties["id"], "300")
        fields["Biomes"] = nil
        fields["Icon"] = .compound(["id": .short(1), "Count": .byte(1)])
        XCTAssertTrue(try LegacySchematic.sameBlocks(mcedit, LegacySchematic.read(.compound(fields))))
        fields["Icon"] = nil
        fields["AddBlocks"] = .bytes(Data([0x01, 0x10, 0x02]))
        XCTAssertTrue(try LegacySchematic.sameBlocks(mcedit, LegacySchematic.read(.compound(fields))))
    }

    func testIncompleteVanillaPreviewMatchesNativeWithoutReplacingTheNumericData() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "NativeLegacyContext", withExtension: "json", subdirectory: "Fixtures"))
        let expected = try JSONDecoder().decode([String: NBTState].self, from: Data(contentsOf: file))
        for (key, native) in expected where key.hasPrefix("incomplete:") {
            let parts = key.split(separator: ":")
            let id = try XCTUnwrap(Int(parts[1]))
            let data = try XCTUnwrap(Int(parts[2]))
            let value = try LegacySchematic.read(root([id], data: [data]))
            let marker = try XCTUnwrap(value.palette.first)
            XCTAssertEqual(marker.name, LegacyBlockContext.unresolvedName, key)
            XCTAssertEqual(marker.properties["id"], String(id), key)
            XCTAssertEqual(marker.properties["data"], String(data), key)
            let display = try XCTUnwrap(LegacyBlockContext.displayState(marker), key)
            if native.name == "minecraft:air" {
                XCTAssertTrue(display.name.contains("skeleton"), key)
                XCTAssertFalse(display.isAir, key)
            } else {
                XCTAssertEqual(display, try BlockCatalog.resolve(BlockState(name: native.name, properties: native.properties ?? [:]).identifier), key)
            }
            XCTAssertThrowsError(try LegacyBlockContext.validateGameOutput(value), key)
        }
        let value = try LegacySchematic.read(root([64], data: [8]))
        let encoded = try StructureFormat.encodedRoot(StructureFormat.root(value, spongeVersion: 3), extension: "schem")
        let loaded = try StructureFormat.load(encoded, text: false)
        XCTAssertEqual(try StructureFormat.read(loaded.root).palette, value.palette)
        XCTAssertTrue(LegacyBlockContext.warnings(.compound([:]), value: value).contains { $0.contains("preview") })
    }

    func testIncompleteMappedVanillaCanBePreviewedWithoutBorrowingForeignIdentities() throws {
        guard case .compound(var fields) = root([300], data: [4]) else { return XCTFail() }
        fields["SchematicaMapping"] = .compound(["minecraft:wooden_door": .short(300)])
        fields["AddBlocks"] = .bytes(Data([0x10]))
        let value = try LegacySchematic.read(.compound(fields))
        let marker = try XCTUnwrap(value.palette.first)
        XCTAssertEqual(LegacyBlockContext.displayState(marker)?.name, "minecraft:oak_door")
        fields["SchematicaMapping"] = .compound(["example:door": .short(300)])
        let foreign = try LegacySchematic.read(.compound(fields))
        XCTAssertNil(LegacyBlockContext.displayState(try XCTUnwrap(foreign.palette.first)))
        XCTAssertNil(LegacyBlockContext.displayState(BlockState(name: LegacyBlockContext.unresolvedName, properties: ["id": "4095", "data": "15"])))
        guard case .compound(var old) = root([211], data: [3]) else { return XCTFail() }
        old["BlockIDs"] = .compound(["211": .string("minecraft:chained_command_block")])
        let misspelled = try LegacySchematic.read(.compound(old))
        XCTAssertEqual(LegacyBlockContext.displayState(try XCTUnwrap(misspelled.palette.first)), try LegacySchematic.state(211, data: 3))
        XCTAssertEqual(misspelled.palette.first?.name, LegacyBlockContext.unresolvedName)
        XCTAssertThrowsError(try LegacyBlockContext.validateGameOutput(misspelled))
    }

    func testAbsoluteEntityCoordinatesUseTheRecordedWorldEditOrigin() throws {
        guard case .compound(var fields) = root(Array(repeating: 0, count: 64), data: Array(repeating: 0, count: 64), size: SIMD3(4, 4, 4)) else {
            return XCTFail()
        }
        let entity: NBT = .compound(["id": .string("Pig"), "Pos": .list(type: 6, [.double(101.5), .double(50.5), .double(-18.5)]), "Foreign": .short(300)])
        fields["WEOriginX"] = .int(100)
        fields["WEOriginY"] = .int(50)
        fields["WEOriginZ"] = .int(-20)
        fields["Entities"] = .list(type: 10, [entity])
        let value = try LegacySchematic.read(.compound(fields))
        XCTAssertEqual(value.entities?.first?["Pos"], .list(type: 6, [.double(1.5), .double(0.5), .double(1.5)]))
        XCTAssertEqual(value.entities?.first?["Foreign"], .short(300))
        fields["Entities"] = .list(type: 10, [.compound(["id": .string("Pig"), "Pos": .list(type: 6, [.double(1.5), .double(0.5), .double(1.5)])])])
        XCTAssertEqual(try LegacySchematic.read(.compound(fields)).entities?.first?["Pos"], .list(type: 6, [.double(1.5), .double(0.5), .double(1.5)]))
    }
    func testLegacyLeafFlagsAndDerivedDistancesRoundTripWithTheirLogs() throws {
        let input = root([17] + Array(repeating: 18, count: 8), data: [0, 0, 4, 8, 12, 0, 4, 8, 12])
        let value = try LegacySchematic.read(input)
        XCTAssertTrue(try LegacySchematic.sameBlocks(value, LegacySchematic.read(LegacySchematic.root(value))))
        let leaf = try BlockCatalog.resolve("minecraft:oak_leaves[distance=3]")
        let unsupported = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [leaf], indices: [0], objects: [])
        XCTAssertThrowsError(try LegacySchematic.root(unsupported))
        let defaults = try BlockCatalog.resolve("minecraft:oak_leaves")
        let stale = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [try LegacySchematic.state(17, data: 0), defaults], indices: [0, 1], objects: [])
        XCTAssertThrowsError(try LegacySchematic.root(stale))
    }
    func testMalformedExtendedIDsAreNotSilentlyReadAsVanillaIDs() throws {
        guard case .compound(var fields) = root([300], data: [0]) else { return XCTFail() }
        fields["AddBlocks"] = .ints([1])
        XCTAssertThrowsError(try LegacySchematic.read(.compound(fields)))
    }
    func testLeavesAndEveryHeadContextMatchNativeChunkDataFixer() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "NativeLegacyContext", withExtension: "json", subdirectory: "Fixtures"))
        let expected = try JSONDecoder().decode([String: NBTState].self, from: Data(contentsOf: file))
        for (key, state) in expected where key.hasPrefix("leaf:") || key.hasPrefix("skull:") {
            let parts = key.split(separator: ":").map(String.init)
            let id = parts[0] == "leaf" ? Int(parts[1])! : 144
            let data = Int(parts[2])!
            let object: [NBT] =
                parts[0] == "leaf"
                ? []
                : [
                    .compound([
                        "id": .string("Skull"), "x": .int(0), "y": .int(0), "z": .int(0),
                        "SkullType": .byte(Int8(parts[1])!), "Rot": .byte(Int8(parts[3])!),
                    ])
                ]
            let value = try LegacySchematic.read(root([id], data: [data], objects: object))
            let native = try BlockCatalog.resolve(BlockState(name: state.name, properties: state.properties ?? [:]).identifier)
            XCTAssertEqual(value.state(.zero), native, key)
            XCTAssertFalse(value.palette.contains { $0.name == LegacyBlockContext.unresolvedName }, key)
        }
        let line = try LegacySchematic.read(root([17] + Array(repeating: 18, count: 8), data: Array(repeating: 0, count: 9)))
        for x in 0..<9 {
            let native = try XCTUnwrap(expected["distance:\(x)"])
            XCTAssertEqual(
                line.state(.init(x: x, y: 0, z: 0)), try BlockCatalog.resolve(BlockState(name: native.name, properties: native.properties ?? [:]).identifier))
        }
    }

    func testRegistryRemappingPrecedesVanillaNumericIDsAndKeepsUnknownData() throws {
        guard case .compound(var fields) = root([1, 256, 300], data: [0, 0, 7]) else { return XCTFail() }
        fields["BlockIDs"] = .compound(["1": .string("minecraft:planks"), "256": .string("minecraft:air"), "300": .string("example:machine")])
        fields["AddBlocks"] = .bytes(Data([0x01, 0x10]))
        let value = try LegacySchematic.read(.compound(fields))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:oak_planks")
        XCTAssertEqual(value.state(.init(x: 1, y: 0, z: 0)), .air)
        let unknown = try XCTUnwrap(value.state(.init(x: 2, y: 0, z: 0)))
        XCTAssertEqual(unknown.name, LegacyBlockContext.unresolvedName)
        XCTAssertEqual(unknown.properties["id"], "300")
        XCTAssertEqual(unknown.properties["data"], "7")
        XCTAssertEqual(try BlockState(identifier: unknown.identifier), unknown)
        XCTAssertThrowsError(try LegacyBlockContext.validateGameOutput(value))
        let saved = try StructureFormat.encodedRoot(StructureFormat.root(value, spongeVersion: 3), extension: "schem")
        let loaded = try StructureFormat.load(saved, text: false)
        XCTAssertEqual(try StructureFormat.read(loaded.root).state(.init(x: 2, y: 0, z: 0)), unknown)
        XCTAssertFalse(LegacyBlockContext.warnings(.compound(fields), value: value).isEmpty)
        fields["SchematicaMapping"] = .compound(["minecraft:dirt": .short(1)])
        XCTAssertThrowsError(try LegacySchematic.read(.compound(fields)))
    }

    func testMappedDoorsUseBothRemappedHalvesAndOrphansStayVisible() throws {
        guard case .compound(var fields) = root([300, 300], data: [4, 9], size: SIMD3(1, 2, 1)) else { return XCTFail() }
        fields["SchematicaMapping"] = .compound(["minecraft:wooden_door": .short(300)])
        let value = try LegacySchematic.read(.compound(fields))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:oak_door")
        XCTAssertEqual(value.state(.zero)?.properties["hinge"], "right")
        XCTAssertEqual(value.state(.init(x: 0, y: 1, z: 0))?.properties["open"], "true")
        let unknown = try LegacySchematic.read(root([4095], data: [15]))
        XCTAssertFalse(try XCTUnwrap(unknown.state(.zero)).isAir)
    }

    private struct NBTState: Decodable {
        let name: String
        let properties: [String: String]?
        private enum CodingKeys: String, CodingKey {
            case name = "Name"
            case properties = "Properties"
        }
    }

    private func root(_ ids: [Int], data: [Int], size: SIMD3<Int>? = nil, objects: [NBT] = []) -> NBT {
        let size = size ?? SIMD3(ids.count, 1, 1)
        var high = Data(repeating: 0, count: (ids.count + 1) / 2)
        for (i, id) in ids.enumerated() { high[i / 2] |= UInt8(id >> 8) << ((i % 2) * 4) }
        return .compound([
            "Materials": .string("Alpha"), "Width": .short(Int16(size.x)), "Height": .short(Int16(size.y)), "Length": .short(Int16(size.z)),
            "Blocks": .bytes(Data(ids.map { UInt8($0 & 255) })), "Data": .bytes(Data(data.map(UInt8.init))), "AddBlocks": .bytes(high),
            "TileEntities": .list(type: 10, objects), "Entities": .list(type: 10, []),
        ])
    }
}
