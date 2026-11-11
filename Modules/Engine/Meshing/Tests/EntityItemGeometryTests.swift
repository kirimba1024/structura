import Assets
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

final class EntityItemGeometryTests: XCTestCase {
    func testEveryVanillaCatalogItemHasGeometryWithoutAnUnknownEntityFallback() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let items = EntityItems(library: library, materials: materials)
        let entries = try XCTUnwrap(materials.guide).entries.filter { $0.kinds.contains("item") && $0.id != "minecraft:air" }
        var missing: [String] = []
        var invalid: [String] = []
        for entry in entries {
            guard let quads = items.stack(.compound(["id": .string(entry.id)])), !quads.isEmpty else {
                missing.append(entry.id)
                continue
            }
            if !quads.allSatisfy(\.valid) { invalid.append(entry.id) }
        }
        XCTAssertGreaterThan(entries.count, 1000)
        XCTAssertTrue(missing.isEmpty, "Missing item geometry: " + missing.joined(separator: ", "))
        XCTAssertTrue(invalid.isEmpty, "Invalid item geometry: " + invalid.joined(separator: ", "))
        print("Item geometry audit: \(entries.count) catalog items, \(missing.count) unavailable, \(invalid.count) invalid")
    }

    func testDroppedBlockItemsHaveTheSameExtentAsPlacedBlocks() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let items = EntityItems(library: library, materials: materials)
        for name in ["acacia_stairs", "bamboo_pressure_plate", "oak_fence", "piston", "chest", "ender_chest"] {
            let state = try BlockCatalog.resolve("minecraft:" + name)
            let block = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
            let expected = try XCTUnwrap(SurfaceMesh.build(block, materials: materials).bounds, name)
            let stack: NBT = .compound(["id": .string(state.name), "count": .int(7), "Foreign": .long(9_007_199_254_740_993)])
            let actual = try XCTUnwrap(items.stack(stack), name)
            let mesh = SurfaceMesh(faces: actual.map { SurfaceMesh.unpack($0, offset: .zero) }, limitations: [])
            let bounds = try XCTUnwrap(mesh.bounds, name)
            for axis in 0..<3 {
                XCTAssertEqual(bounds.upper[axis] - bounds.lower[axis], expected.upper[axis] - expected.lower[axis], accuracy: 0.0001, name)
            }
            XCTAssertEqual(stack["count"], .int(7))
            XCTAssertEqual(stack["Foreign"], .long(9_007_199_254_740_993))
        }
    }

    func testBedItemsContainBothPartsForEveryColorWithoutChangingTheStack() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let items = EntityItems(library: library, materials: materials)
        let beds = try BlockCatalog.shared.get().blocks.filter { $0.value.type == "minecraft:bed" }.keys
        XCTAssertEqual(beds.count, 16)
        for id in beds {
            let stack: NBT = .compound(["id": .string(id), "count": .int(1), "Foreign": .long(7)])
            let quads = try XCTUnwrap(items.stack(stack), id)
            let points = quads.flatMap { $0.points }
            XCTAssertEqual(points.map(\.x).max()! - points.map(\.x).min()!, 1, accuracy: 0.0001, id)
            XCTAssertEqual(points.map(\.z).max()! - points.map(\.z).min()!, 2, accuracy: 0.0001, id)
            XCTAssertTrue(points.contains { $0.z < -0.5 }, id)
            XCTAssertTrue(points.contains { $0.z > 0.5 }, id)
            XCTAssertTrue(quads.allSatisfy(\.valid), id)
            XCTAssertEqual(stack["Foreign"], .long(7))
        }
    }

    func testBlockDisplaysAndFallingBlocksResolveDefaultsAndSpecialBlockModels() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let items = EntityItems(library: library, materials: materials)
        for (kind, key, name) in [
            ("block_display", "block_state", "acacia_stairs"), ("falling_block", "BlockState", "acacia_stairs"), ("tnt", "BlockState", "tnt"),
        ] {
            let data: NBT = .compound([
                "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0.5), .double(4), .double(0.5)]),
                key: .compound(["Name": .string("minecraft:" + name)]), "Foreign": .long(123_456_789),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
            let quads = try XCTUnwrap(items.quads(entity), kind)
            XCTAssertFalse(quads.isEmpty, kind)
            XCTAssertTrue(quads.allSatisfy(\.valid), kind)
            XCTAssertEqual(entity.data, data)
        }
    }

    func testItemBlockStateComponentsAndLegacyTagsChangeOnlyTheShownState() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let items = EntityItems(library: library, materials: materials)
        let state: NBT = .compound(["powered": .string("true")])
        let variants: [NBT] = [.compound(["components": .compound(["minecraft:block_state": state])]), .compound(["tag": .compound(["BlockStateTag": state])])]
        let ordinary = try XCTUnwrap(items.stack(.compound(["id": .string("minecraft:bamboo_pressure_plate")])))
        let ordinaryHeight = ordinary.flatMap { $0.points }.map(\.y).max()!
        for variant in variants {
            guard case .compound(var fields) = variant else { return XCTFail() }
            fields["id"] = .string("minecraft:bamboo_pressure_plate")
            let stack = NBT.compound(fields)
            let quads = try XCTUnwrap(items.stack(stack))
            XCTAssertLessThan(quads.flatMap { $0.points }.map(\.y).max()!, ordinaryHeight)
            XCTAssertEqual(stack["components"] ?? stack["tag"], variant["components"] ?? variant["tag"])
        }
    }
}
