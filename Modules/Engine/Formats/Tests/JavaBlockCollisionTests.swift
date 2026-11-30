import Formats
import Meshing
import WorldModel
import XCTest

final class JavaBlockCollisionTests: XCTestCase {
    func testThreeInstalledProfilesGiveExactSupportAndKeepVisualPickingSeparate() async throws {
        for version in [3700, 3837, 3955] {
            for (lower, upper, height) in [
                ("short_grass", nil, 1.0), ("tall_grass[half=lower]", "tall_grass[half=upper]", 1.0), ("dandelion", nil, 1.0),
                ("glass", nil, 2.0), ("stone_slab[type=bottom]", nil, 1.5), ("stone_slab[type=top]", nil, 2.0),
                ("stone_slab[type=double]", nil, 2.0), ("white_carpet", nil, 1.0625), ("oak_fence", nil, 2.5),
            ] {
                var states = [BlockState.air, try BlockCatalog.resolve("dirt"), try BlockCatalog.resolve(lower)]
                var cells: [Int: UInt16] = [cell(2, 0): 1, cell(2, 1): 2]
                if let upper {
                    cells[cell(2, 2)] = 3
                    states.append(try BlockCatalog.resolve(upper))
                }
                let column = column(x: 0, version: version, palette: states, cells: cells)
                let ray = BlockRay(origin: SIMD3(2.5, 5, 2.5), direction: SIMD3(0, -1, 0))
                let contact = try await ray.collisionContact { $0 == column.address ? column : nil }
                XCTAssertEqual(contact?.point, SIMD3(2.5, height, 2.5), "\(version) \(lower)")
                XCTAssertEqual(contact?.normal, SIMD3(0, 1, 0))
                let picked = try await ray.pick { $0 == column.address ? column : nil }
                XCTAssertEqual(picked, BlockPosition(x: 2, y: upper == nil ? 1 : 2, z: 2))
            }
        }
    }

    func testASeamUsesTheWorldVersionAndAnOverhangCanBeHitFromOutsideItsCell() async throws {
        let states = try [BlockState.air, BlockCatalog.resolve("dirt"), BlockCatalog.resolve("white_carpet"), BlockCatalog.resolve("oak_fence")]
        let west = column(x: 0, version: 3700, palette: states, cells: [cell(2, 0): 3])
        let east = column(x: 1, version: 3700, palette: states, cells: [cell(0, 0): 1, cell(0, 1): 2])
        let input = [west.address: west, east.address: east]
        let across = BlockRay(origin: SIMD3(15.5, 4, 2.5), direction: SIMD3(0.25, -1, 0))
        let contact = try await across.collisionContact(dataVersion: 3955) { input[$0] }
        XCTAssertEqual(try XCTUnwrap(contact?.point.x), 16.234375, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(contact?.point.y), 1.0625, accuracy: 1e-9)
        let grazing = BlockRay(origin: SIMD3(1.5, 1.25, 2.5), direction: SIMD3(1, 0, 0))
        let fence = try await grazing.collisionContact { input[$0] }
        XCTAssertEqual(fence?.point, SIMD3(2.375, 1.25, 2.5))
        XCTAssertEqual(fence?.normal, SIMD3(-1, 0, 0))

        let modern = try BlockCatalog.resolve("heavy_core")
        let mixed = column(x: 0, version: 3700, palette: [.air, modern], cells: [cell(2, 0): 1])
        let down = BlockRay(origin: SIMD3(2.5, 4, 2.5), direction: SIMD3(0, -1, 0))
        let known = try await down.collisionContact(dataVersion: 3955) { _ in mixed }
        XCTAssertNotNil(known)
        do {
            _ = try await down.collisionContact(dataVersion: 3700) { _ in mixed }
            XCTFail("Accepted a state absent from the world's profile")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("DataVersion 3700"), error.localizedDescription)
        }
    }

    func testUnknownStatesContextAndMissingColumnsFailInsteadOfUsingTheGroundBeyond() async throws {
        let ray = BlockRay(origin: SIMD3(2.5, 5, 2.5), direction: SIMD3(0, -1, 0))
        for state in [
            BlockState(name: "test:unknown", properties: [:]), BlockState(name: "minecraft:stone_slab", properties: ["type": "unknown"]),
            try BlockCatalog.resolve("powder_snow"), try BlockCatalog.resolve("scaffolding"),
        ] {
            let column = column(x: 0, version: 3955, palette: [.air, try BlockCatalog.resolve("stone"), state], cells: [cell(2, 0): 1, cell(2, 1): 2])
            do {
                _ = try await ray.collisionContact { $0 == column.address ? column : nil }
                XCTFail("Used the ground beyond \(state.name)")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(state.name), error.localizedDescription)
            }
        }
        do {
            _ = try await ray.collisionContact { _ in nil }
            XCTFail("An unavailable column became empty space")
        } catch let failure as BlockRay.UnavailableColumn {
            XCTAssertEqual(failure.column, ColumnAddress(x: 0, z: 0))
        }
    }

    private func cell(_ x: Int, _ y: Int) -> Int { BlockPosition(x: x, y: y, z: 2).index }

    private func column(x: Int, version: Int, palette: [BlockState], cells: [Int: UInt16]) -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        for (index, value) in cells { indices[index] = value }
        let page = SectionPage(y: 0, palette: palette, indices: indices)
        return ChunkColumn(address: ColumnAddress(x: x, z: 0), dataVersion: version, sections: [0: page], sourceBytes: 0, fingerprint: 0)
    }
}
