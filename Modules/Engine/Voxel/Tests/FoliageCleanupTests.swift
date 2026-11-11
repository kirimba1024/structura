import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class FoliageCleanupTests: XCTestCase {
    func testAquaticFoliageLeavesWaterWhileDryPlantsAndProtectedCellsKeepTheirRules() throws {
        let names = [
            "seagrass", "tall_seagrass[half=lower]", "tall_seagrass[half=upper]", "kelp[age=7]", "kelp_plant", "mangrove_leaves[waterlogged=true]", "fern",
            "oak_leaves", "water[level=7]", "lava", "wheat",
        ]
        let palette = try names.map(BlockCatalog.resolve)
        for version in [3700, 3837, 3955] {
            let source = BlockClipboard(
                dataVersion: version, size: SIMD3(palette.count + 2, 1, 1), palette: palette,
                indices: (0..<palette.count).map(UInt32.init) + [5, BlockClipboard.omitted],
                objects: [.init(position: .init(x: palette.count, y: 0, z: 0), data: .compound(["id": .string("test:plant"), "Foreign": .long(99)]))])
            let result = try FoliageCleanup.build(source, guide: nil)
            XCTAssertEqual(result.removed, 8)
            XCTAssertEqual(result.protected, 2)
            for x in 0..<6 { XCTAssertEqual(result.value.state(.init(x: x, y: 0, z: 0)), try BlockCatalog.resolve("water")) }
            for x in 6..<8 { XCTAssertEqual(result.value.state(.init(x: x, y: 0, z: 0)), .air) }
            for x in 8..<palette.count { XCTAssertEqual(result.value.state(.init(x: x, y: 0, z: 0)), palette[x]) }
            XCTAssertEqual(result.value.state(.init(x: palette.count, y: 0, z: 0)), palette[5])
            XCTAssertNil(result.value.state(.init(x: palette.count + 1, y: 0, z: 0)))
            XCTAssertEqual(result.value.objects, source.objects)
            XCTAssertEqual(source.indices, (0..<palette.count).map(UInt32.init) + [5, BlockClipboard.omitted])
        }
    }

    func testUnverifiedWetFoliageIsRejectedUnlessItIsProtected() throws {
        let wet = try BlockCatalog.resolve("kelp")
        let source = BlockClipboard(dataVersion: 99999, size: SIMD3(repeating: 1), palette: [wet], indices: [0], objects: [])
        XCTAssertThrowsError(try FoliageCleanup.build(source, guide: nil))
        let protected = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: source.palette, indices: source.indices,
            objects: [.init(position: .zero, data: .compound(["id": .string("test:plant"), "Foreign": .long(99)]))])
        let result = try FoliageCleanup.build(protected, guide: nil)
        XCTAssertEqual(result.removed, 0)
        XCTAssertEqual(result.protected, 1)
        XCTAssertEqual(result.value.state(.zero), wet)
    }

    func testFoliageMaskKeepsCropsLogsNBTAndUnknownCells() throws {
        let names = ["oak_leaves", "vine", "wheat", "oak_log", "grass_block", "fern", "stone"]
        let palette = names.map { BlockState(name: "minecraft:" + $0, properties: [:]) }
        let data = NBT.compound(["id": .string("mod:plant"), "Unknown": .long(99)])
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(8, 1, 1), palette: palette,
            indices: [0, 1, 2, 3, 4, 5, 6, BlockClipboard.omitted], objects: [.init(position: .init(x: 5, y: 0, z: 0), data: data)],
            entities: [.compound(["id": .string("minecraft:item"), "Pos": .list(type: 6, [.double(1), .double(0), .double(0)])])])
        let result = try FoliageCleanup.build(source, guide: nil)
        XCTAssertEqual(result.removed, 2)
        XCTAssertEqual(result.protected, 2)
        XCTAssertEqual(result.value.state(.init(x: 0, y: 0, z: 0)), BlockState.air)
        XCTAssertEqual(result.value.state(.init(x: 2, y: 0, z: 0)), palette[2])
        XCTAssertEqual(result.value.state(.init(x: 3, y: 0, z: 0)), palette[3])
        XCTAssertEqual(result.value.objects, source.objects)
        XCTAssertEqual(result.value.entities, source.entities)
        XCTAssertNil(result.value.state(.init(x: 7, y: 0, z: 0)))
        let crops = try FoliageCleanup.build(source, guide: nil, keepCrops: false)
        XCTAssertEqual(crops.removed, 3)
        XCTAssertEqual(crops.protected, 1)
    }
}
