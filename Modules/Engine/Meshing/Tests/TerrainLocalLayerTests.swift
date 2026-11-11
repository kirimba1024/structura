import Meshing
import Synchronization
import Voxel
import WorldModel
import XCTest

final class TerrainLocalLayerTests: XCTestCase {
    private let rock = BlockState(name: "minecraft:netherrack", properties: [:])

    func testLocalProfileScanCanBeCancelledAfterEnteringTheCalculation() throws {
        let source = cave()
        let calls = Mutex(0)
        XCTAssertThrowsError(
            try TerrainBrush.build(
                source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(.raise), guide: nil,
                anchor: .init(x: 1, y: 4, z: 1),
                check: {
                    let count = calls.withLock { value in
                        value += 1
                        return value
                    }
                    if count == 5 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls.withLock { $0 }, 5)
        XCTAssertEqual(source.state(.init(x: 1, y: 5, z: 1)), BlockState.air)
        XCTAssertEqual(source.state(.init(x: 1, y: 12, z: 1)), rock)
    }

    func testRaiseLowerAndLevelFollowTheFloorAndKeepTheRoofAtNegativeWorldCoordinates() throws {
        for operation in [BrushOperation.raise, .lower, .level] {
            let source = cave()
            let origin = BlockPosition(x: -17, y: -32, z: 15)
            let anchor = BlockPosition(x: -16, y: -28, z: 16)
            let result = try TerrainBrush.build(
                source, region: source.selection(at: origin), footprint: [SIMD2(anchor.x, anchor.z)],
                settings: settings(operation, target: -26), guide: nil, anchor: anchor)
            XCTAssertEqual(result.columns, 1)
            let changes = try changes(result, relativeTo: origin)
            XCTAssertFalse(changes.isEmpty)
            XCTAssertTrue(changes.keys.allSatisfy { $0.y < 10 })
            let top = operation == .raise ? 5 : operation == .lower ? 3 : 6
            let surface = BlockPosition(x: 1, y: top, z: 1)
            XCTAssertEqual(changes[surface] ?? source.state(surface), rock)
            for y in 10...12 { XCTAssertNil(changes[BlockPosition(x: 1, y: y, z: 1)]) }
        }
    }

    func testSmoothUsesNeighboringSurfacesOfTheSelectedRoom() throws {
        let source = cave(centerHeight: 5, otherHeight: 3)
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(.smooth), guide: nil,
            anchor: .init(x: 1, y: 5, z: 1))
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(result.minimumDelta, -1)
        let changes = try changes(result)
        XCTAssertEqual(changes[.init(x: 1, y: 5, z: 1)], BlockState.air)
        XCTAssertTrue(changes.keys.allSatisfy { $0.y < 10 })
    }

    func testAnExplicitUpperLayerDoesNotChangeTheFloorBelowIt() throws {
        let source = cave()
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(.lower), guide: nil,
            anchor: .init(x: 1, y: 12, z: 1))
        XCTAssertEqual(result.columns, 1)
        let changes = try changes(result)
        XCTAssertTrue(changes.keys.allSatisfy { $0.y >= 10 })
        XCTAssertEqual(changes[.init(x: 1, y: 12, z: 1)], BlockState.air)
        for y in 0...4 { XCTAssertNil(changes[.init(x: 1, y: y, z: 1)]) }
    }

    func testMovingTheUpperLayerDoesNotSnapToGrassBelowACave() throws {
        let base = cave()
        var indices = base.indices
        for z in 0..<3 { for x in 0..<3 { indices[x + z * 3 + 4 * 9] = 3 } }
        let source = BlockClipboard(
            dataVersion: base.dataVersion, size: base.size,
            palette: base.palette + [BlockState(name: "minecraft:grass_block", properties: [:])], indices: indices, objects: [])
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(.lower, moving: true), guide: nil,
            anchor: .init(x: 1, y: 12, z: 1))
        XCTAssertEqual(result.columns, 1)
        let changes = try changes(result)
        XCTAssertTrue(changes.keys.allSatisfy { $0.y >= 10 })
        XCTAssertEqual(changes[.init(x: 1, y: 12, z: 1)], BlockState.air)
    }

    func testTheClosedStructureBoundaryCanBeLoweredWithoutInventingUnknownCells() throws {
        let base = cave()
        var indices = base.indices
        for z in 0..<3 { for x in 0..<3 { for y in 13...15 { indices[x + z * 3 + y * 9] = 1 } } }
        let source = BlockClipboard(dataVersion: base.dataVersion, size: base.size, palette: base.palette, indices: indices, objects: [])
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(.lower), guide: nil,
            anchor: .init(x: 1, y: 15, z: 1))
        XCTAssertEqual(result.columns, 1)
        let changes = try changes(result)
        XCTAssertEqual(changes[.init(x: 1, y: 15, z: 1)], BlockState.air)
        XCTAssertTrue(changes.keys.allSatisfy { $0.y >= 10 && $0.y < 16 })
    }

    func testASolidPillarCannotPullTheBrushOntoTheRoof() throws {
        let source = cave(pillar: true)
        for moving in [false, true] {
            let result = try TerrainBrush.build(
                source, region: source.selection(at: .zero), footprint: [SIMD2(0, 1), SIMD2(1, 1)], settings: settings(.raise, moving: moving), guide: nil,
                anchor: .init(x: 0, y: 4, z: 1))
            XCTAssertEqual(result.columns, 1)
            let changes = try changes(result)
            XCTAssertTrue(changes.keys.allSatisfy { $0.x == 0 && $0.y < 10 })
        }
    }

    func testUnknownAndFluidBarriersDoNotBecomeTerrainOrAir() throws {
        for obstacle in [BlockClipboard.omitted, UInt32(2)] {
            let source = cave(obstacle: obstacle)
            let result = try TerrainBrush.build(
                source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings(.raise), guide: nil,
                anchor: .init(x: 1, y: 4, z: 1))
            XCTAssertNil(result.value)
            XCTAssertEqual(result.skipped, 1)
            XCTAssertEqual(source.indices[1 + 3 + 5 * 9], obstacle)
        }
    }

    private func changes(_ result: TerrainBrushResult, relativeTo origin: BlockPosition = .zero) throws -> [BlockPosition: BlockState] {
        let value = try XCTUnwrap(result.value)
        let at = try XCTUnwrap(result.origin)
        var changes: [BlockPosition: BlockState] = [:]
        for y in 0..<value.size.y {
            for z in 0..<value.size.z {
                for x in 0..<value.size.x {
                    guard let state = value.state(.init(x: x, y: y, z: z)) else { continue }
                    changes[BlockPosition(x: at.x + x - origin.x, y: at.y + y - origin.y, z: at.z + z - origin.z)] = state
                }
            }
        }
        return changes
    }

    private func settings(_ operation: BrushOperation, target: Int = 6, moving: Bool = false) -> TerrainBrushSettings {
        TerrainBrushSettings(operation: operation, amount: 1, targetY: target, levelMode: .both, fill: nil, moveWithTerrain: moving)
    }

    private func cave(centerHeight: Int = 4, otherHeight: Int = 4, pillar: Bool = false, obstacle: UInt32? = nil) -> BlockClipboard {
        let size = SIMD3(3, 16, 3)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<3 {
            for x in 0..<3 {
                let top = x == 1 && z == 1 ? centerHeight : otherHeight
                for y in 0...top { indices[x + z * 3 + y * 9] = 1 }
                for y in 10...12 { indices[x + z * 3 + y * 9] = 1 }
            }
        }
        if pillar { for y in 5...9 { indices[1 + 3 + y * 9] = 1 } }
        if let obstacle { indices[1 + 3 + 5 * 9] = obstacle }
        return BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, rock, BlockState(name: "minecraft:water", properties: [:])], indices: indices, objects: [])
    }
}
