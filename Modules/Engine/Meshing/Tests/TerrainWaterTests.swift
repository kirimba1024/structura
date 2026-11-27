import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

final class TerrainWaterTests: XCTestCase {
    private let sand = BlockState(name: "minecraft:sand", properties: [:])
    private let water = BlockState(name: "minecraft:water", properties: ["level": "3"])
    private let seagrass = BlockState(name: "minecraft:seagrass", properties: [:])

    func testRayFindsTheSameFloorThroughWaterPlantsAndFromBelowTheSurface() async throws {
        for plants in [
            [], [seagrass],
            [
                BlockState(name: "minecraft:tall_seagrass", properties: ["half": "lower"]),
                BlockState(name: "minecraft:tall_seagrass", properties: ["half": "upper"]),
            ],
        ] {
            let source = source(plants: plants)
            let column = column(source)
            for y in [12.0, 7.5] {
                for includesFluids in [false, true] {
                    let ray = BlockRay(
                        origin: SIMD3(1.5, y, 1.5), direction: SIMD3(0, -1, 0), terrain: true, includesFluids: includesFluids)
                    let hit = try await ray.hit { $0 == column.address ? column : nil }
                    XCTAssertEqual(hit?.position, .init(x: 1, y: 4, z: 1))
                    XCTAssertEqual(hit?.normal, SIMD3(0, 1, 0))
                }
            }
        }
    }

    func testAllOperationsChangeBareSeabedWithEitherMovementPolicyAndKeepTheWaterLevel() throws {
        for moving in [false, true] {
            for operation in [TerrainOperation.raise, .lower, .level, .smooth] {
                let top = operation == .smooth ? 5 : 4
                let source = source(top: top, neighbors: operation == .smooth ? 3 : top)
                let result = try build(source, operation: operation, moving: moving, top: top)
                XCTAssertEqual(result.columns, 1, "\(operation) · moving \(moving)")
                XCTAssertEqual(result.skipped, 0)
                let target = operation == .raise ? top + 1 : operation == .level ? 6 : top - 1
                let changed = try applying(result, to: source)
                XCTAssertEqual(changed.state(.init(x: 1, y: target, z: 1)), sand)
                for y in (target + 1)...8 { XCTAssertEqual(changed.state(.init(x: 1, y: y, z: 1)), water) }
                XCTAssertEqual(changed.state(.init(x: 1, y: 9, z: 1)), BlockState.air)
                XCTAssertEqual(changed.state(.init(x: 0, y: 8, z: 1)), water)
            }
        }
    }

    func testGlobalProfileAlsoFindsSubmergedTerrainWithoutAnAnchor() throws {
        for moving in [false, true] {
            let source = source()
            let result = try TerrainBrush.build(
                source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)],
                settings: settings(.raise, moving: moving), guide: nil)
            XCTAssertEqual(result.columns, 1)
            XCTAssertEqual(try applying(result, to: source).state(.init(x: 1, y: 5, z: 1)), sand)
        }
    }

    func testImmersedPlantGroupsMoveWholeAndLeaveWaterInsteadOfAir() throws {
        let families: [[BlockState]] = [
            [seagrass],
            [.init(name: "minecraft:tall_seagrass", properties: ["half": "lower"]), .init(name: "minecraft:tall_seagrass", properties: ["half": "upper"])],
            [.init(name: "minecraft:kelp_plant", properties: [:]), .init(name: "minecraft:kelp", properties: ["age": "21"])],
        ]
        for plants in families {
            for operation in [TerrainOperation.raise, .lower] {
                let source = source(plants: plants)
                let result = try build(source, operation: operation, moving: true)
                XCTAssertEqual(result.columns, 1, plants[0].name)
                XCTAssertEqual(result.skipped, 0)
                let changed = try applying(result, to: source)
                let delta = operation == .raise ? 1 : -1
                for (index, plant) in plants.enumerated() {
                    XCTAssertEqual(changed.state(.init(x: 1, y: 5 + index + delta, z: 1)), plant)
                }
                if delta < 0 {
                    XCTAssertEqual(changed.state(.init(x: 1, y: 4 + plants.count, z: 1)), .init(name: "minecraft:water", properties: ["level": "0"]))
                }
                XCTAssertEqual(changed.state(.init(x: 1, y: 8, z: 1)), water)
            }
        }
    }

    func testPlantsStayProtectedWithMovementOffAndAtAnIncompatibleDestination() throws {
        let covered = source(plants: [seagrass])
        let fixed = try build(covered, operation: .raise, moving: false)
        XCTAssertNil(fixed.value)
        XCTAssertEqual(fixed.skipped, 1)
        for plant in [seagrass, BlockState(name: "minecraft:dandelion", properties: [:])] {
            let top = plant == seagrass ? 7 : 4
            let source = source(top: top, neighbors: top, plants: [plant])
            let result = try build(source, operation: .raise, moving: true, top: top)
            XCTAssertNil(result.value)
            XCTAssertEqual(result.skipped, 1)
            XCTAssertEqual(source.state(.init(x: 1, y: top + 1, z: 1)), plant)
        }
    }

    func testLavaAndBubbleColumnsRemainFluidsWhenTheFloorIsLowered() async throws {
        for fluid in [
            BlockState(name: "minecraft:lava", properties: ["level": "2"]), BlockState(name: "minecraft:bubble_column", properties: ["drag": "true"]),
        ] {
            let source = source(fluid: fluid)
            let column = column(source)
            let ray = BlockRay(origin: SIMD3(1.5, 12, 1.5), direction: SIMD3(0, -1, 0), terrain: true)
            let hit = try await ray.pick { $0 == column.address ? column : nil }
            XCTAssertEqual(hit, .init(x: 1, y: 4, z: 1))
            let result = try build(source, operation: .lower, moving: true)
            XCTAssertEqual(result.columns, 1)
            let changed = try applying(result, to: source)
            let expected = fluid.name == "minecraft:lava" ? fluid : .init(name: "minecraft:water", properties: ["level": "0"])
            XCTAssertEqual(changed.state(.init(x: 1, y: 4, z: 1)), expected)
            XCTAssertEqual(changed.state(.init(x: 1, y: 8, z: 1)), fluid)
        }
    }

    private func settings(_ operation: TerrainOperation, moving: Bool) -> TerrainBrushSettings {
        .init(operation: operation, amount: 1, targetY: 6, levelMode: .both, fill: nil, moveWithTerrain: moving)
    }

    private func build(_ source: BlockClipboard, operation: TerrainOperation, moving: Bool, top: Int = 4) throws -> TerrainBrushResult {
        try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(operation, moving: moving),
            guide: nil, anchor: .init(x: 1, y: top, z: 1))
    }

    private func applying(_ result: TerrainBrushResult, to source: BlockClipboard) throws -> BlockClipboard {
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        var states = source.indices.map { source.palette[Int($0)] }
        for y in 0..<value.size.y {
            for z in 0..<value.size.z {
                for x in 0..<value.size.x {
                    let local = BlockPosition(x: x, y: y, z: z)
                    guard let state = value.state(local) else { continue }
                    let p = origin + SIMD3(x, y, z)
                    states[p.x + p.z * source.size.x + p.y * source.size.x * source.size.z] = state
                }
            }
        }
        let palette = Array(Set(states)).sorted { $0.identifier < $1.identifier }
        let lookup = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($0.element, UInt32($0.offset)) })
        return BlockClipboard(dataVersion: source.dataVersion, size: source.size, palette: palette, indices: states.map { lookup[$0]! }, objects: [])
    }

    private func source(top: Int = 4, neighbors: Int = 4, plants: [BlockState] = [], fluid: BlockState? = nil) -> BlockClipboard {
        let palette: [BlockState] = [.air, sand, fluid ?? water] + plants
        var indices = [UInt32](repeating: 0, count: 3 * 16 * 3)
        for z in 0..<3 {
            for x in 0..<3 {
                let height = x == 1 && z == 1 ? top : neighbors
                for y in 0...height { indices[x + z * 3 + y * 9] = 1 }
                for y in (height + 1)...8 { indices[x + z * 3 + y * 9] = 2 }
            }
        }
        for index in plants.indices { indices[1 + 3 + (top + 1 + index) * 9] = UInt32(index + 3) }
        return BlockClipboard(dataVersion: 3955, size: SIMD3(3, 16, 3), palette: palette, indices: indices, objects: [])
    }

    private func column(_ source: BlockClipboard) -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in 0..<16 {
            for z in 0..<3 {
                for x in 0..<3 { indices[x + z * 16 + y * 256] = UInt16(source.indices[x + z * 3 + y * 9]) }
            }
        }
        return ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: source.dataVersion,
            sections: [0: SectionPage(y: 0, palette: source.palette, indices: indices)], sourceBytes: 0, fingerprint: 0)
    }
}
