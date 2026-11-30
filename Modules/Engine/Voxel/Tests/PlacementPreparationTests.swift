import MapsCore
import Meshing
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Voxel
@testable import WorldModel

final class PlacementPreparationTests: XCTestCase {

    func testCaptureKeepsPaletteOrderAtNegativeSectionBoundaries() throws {
        let origin = BlockPosition(x: -17, y: -17, z: -17)
        let region = BlockSelection(origin, .init(x: -15, y: -15, z: -15))
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let cave = BlockState(name: "minecraft:cave_air", properties: [:])
        let uniformDirt = SectionPage(y: -2, palette: [dirt], indices: [UInt16](repeating: 0, count: 4096))
        let uniformCave = SectionPage(y: -1, palette: [cave], indices: [UInt16](repeating: 0, count: 4096))
        var cells = [UInt16](repeating: 0, count: 4096)
        cells[BlockPosition(x: -16, y: -17, z: -17).index] = 1
        cells[BlockPosition(x: -15, y: -17, z: -17).index] = 2
        let mixed = SectionPage(y: -2, palette: [.air, .omitted, stone], indices: cells)
        let pages: [ColumnAddress: [Int: SectionPage]] = [
            .init(x: -2, z: -2): [-2: uniformDirt],
            .init(x: -1, z: -2): [-2: mixed],
            .init(x: -1, z: -1): [-1: uniformCave],
        ]
        let columns = Dictionary(
            uniqueKeysWithValues: region.columns.map { address in
                (address, ChunkColumn(address: address, dataVersion: 3955, sections: pages[address] ?? [:], sourceBytes: 0, fingerprint: 0))
            })
        let captured = try ClipboardCapture.read(region, columns: columns)
        XCTAssertEqual(captured.palette, [dirt, stone, .air, cave])
        XCTAssertEqual(captured.state(.zero), dirt)
        XCTAssertNil(captured.state(.init(x: 1, y: 0, z: 0)))
        XCTAssertEqual(captured.state(.init(x: 2, y: 0, z: 0)), stone)
        XCTAssertEqual(captured.state(.init(x: 0, y: 0, z: 1)), .air)
        XCTAssertEqual(captured.state(.init(x: 1, y: 1, z: 1)), cave)
    }

    func testTrimKeepsTheFrameWhenItsOnlyOccupantIsAnOutsideRoot() throws {
        let root = NBT.compound([
            "id": .string("minecraft:pig"),
            "Pos": .list(type: 6, [.double(-0.25), .double(0.5), .double(0.5)]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, BlockClipboard.omitted], objects: [], entities: [root])
        let copy = try PlacementCleanup.trim(value)
        XCTAssertEqual(copy.offset, .zero)
        XCTAssertEqual(copy.value.size, value.size)
        XCTAssertEqual(copy.value.indices, value.indices)
        XCTAssertEqual(copy.value.entities, [root])
    }

    func testAirPreparationPreservesMaterialsConnectionsAndTypedData() throws {
        let source = preparationSource()
        let changes = try PlacementAnalysis.airReplacements(source, grid: VoxelGrid(source))
        let result = try PlacementAnalysis.replacing(source, states: changes)
        verifyPreparation(
            result, source: source,
            changes: [
                .init(x: 1, y: 2, z: 1): .air,
                .init(x: 2, y: 0, z: 3): .air,
                .init(x: 2, y: 1, z: 3): .air,
            ])
    }

    func testStateOnlyReplacementKeepsUnknownBlockDataUntilTheBlockIsRemoved() throws {
        let original = BlockState(name: "mod:panel", properties: ["north": "true"])
        let changed = BlockState(name: "mod:panel", properties: ["north": "false"])
        let object = BlockEntity(
            position: .zero,
            data: .compound([
                "id": .string("mod:panel"),
                "mod:keep": .compound(["value": .long(9_007_199_254_740_993), "empty": .list(type: 8, [])]),
            ]))
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [original], indices: [0], objects: [object])
        let updated = try PlacementAnalysis.replacing(source, states: [changed])
        XCTAssertEqual(updated.state(.zero), changed)
        XCTAssertEqual(updated.objects, [object])
        let removed = try PlacementAnalysis.replacing(updated, states: [.air])
        XCTAssertEqual(removed.state(.zero), .air)
        XCTAssertTrue(removed.objects.isEmpty)
        XCTAssertEqual(source.objects, [object])
    }

    func testCleanupProfileKeepsItsMaterialPaneAndAirRules() throws {
        let source = preparationSource()
        let result = try PlacementCleanup.prepare(source)
        verifyPreparation(
            result, source: source,
            changes: [
                .init(x: 1, y: 0, z: 0): .init(name: "minecraft:cobblestone", properties: [:]),
                .init(x: 3, y: 2, z: 2): .init(
                    name: "minecraft:glass_pane",
                    properties: [
                        "north": "false", "south": "true", "east": "true", "west": "true",
                    ]),
                .init(x: 1, y: 2, z: 1): .air,
                .init(x: 2, y: 0, z: 3): .air,
                .init(x: 2, y: 1, z: 3): .air,
            ])
    }

    private func preparationSource() -> BlockClipboard {
        let palette: [BlockState] = [
            .init(name: "minecraft:stone", properties: [:]),
            .init(name: "minecraft:bedrock", properties: [:]),
            .init(
                name: "minecraft:glass_pane",
                properties: [
                    "north": "false", "south": "false", "east": "false", "west": "false",
                ]),
            .init(name: "minecraft:oak_sign", properties: [:]),
            .init(name: "minecraft:oak_door", properties: ["half": "lower", "facing": "north"]),
            .init(name: "minecraft:oak_door", properties: ["half": "upper", "facing": "north"]),
            .init(name: "minecraft:chest", properties: [:]),
        ]
        var indices = [UInt32](repeating: 0, count: 125)
        let cells: [BlockPosition: UInt32] = [
            .init(x: 0, y: 0, z: 0): 6, .init(x: 1, y: 0, z: 0): 1,
            .init(x: 3, y: 2, z: 2): 2, .init(x: 3, y: 2, z: 1): 3,
            .init(x: 2, y: 0, z: 2): 4, .init(x: 2, y: 1, z: 2): 5,
            .init(x: 1, y: 2, z: 1): .max, .init(x: 2, y: 0, z: 3): .max,
            .init(x: 2, y: 1, z: 3): .max, .init(x: 4, y: 4, z: 4): .max,
        ]
        for (point, state) in cells { indices[point.x + point.z * 5 + point.y * 25] = state }
        let object = BlockEntity(
            position: .zero,
            data: .compound([
                "id": .string("minecraft:chest"),
                "mod:data": .compound([
                    "number": .long(37), "values": .list(type: 2, [.short(4), .short(-7)]),
                ]),
            ]))
        let entity = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]), "mod:keep": .short(9),
        ])
        return BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 5), palette: palette, indices: indices, objects: [object], entities: [entity])
    }

    private func verifyPreparation(_ result: BlockClipboard, source: BlockClipboard, changes: [BlockPosition: BlockState]) {
        XCTAssertEqual(result.size, source.size)
        XCTAssertEqual(result.dataVersion, source.dataVersion)
        XCTAssertEqual(result.objects, source.objects)
        XCTAssertEqual(result.entities, source.entities)
        for y in 0..<5 {
            for z in 0..<5 {
                for x in 0..<5 {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(result.state(point), changes[point] ?? source.state(point), "\(point)")
                }
            }
        }
    }
    func testPaletteRemappingKeepsFirstSeenOrderOmittedCellsAndNegativeCoordinates() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let size = SIMD3(17, 17, 17)
        let sequence: [UInt32] = [.max, 3, 0, 3, 1]
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [dirt, .air, .init(name: "minecraft:glass", properties: [:]), stone],
            indices: (0..<(size.x * size.y * size.z)).map { sequence[$0 % sequence.count] }, objects: [])
        let origin = BlockPosition(x: -17, y: -17, z: -1)
        let columns = try ClipboardColumns.build(value, at: origin)
        let captured = try ClipboardCapture.read(value.selection(at: origin), columns: columns)
        XCTAssertEqual(captured.palette, [stone, dirt, .air])
        XCTAssertEqual(captured.dataVersion, value.dataVersion)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(captured.state(point), value.state(point))
                }
            }
        }
    }

    func testFullBoxCopyAndMovePreparationAvoidPerCellMasksAtEveryScale() throws {
        for height in [16, 64, 256] {
            let size = SIMD3(32, height, 32)
            let origin = BlockPosition(x: -32, y: 0, z: -16)
            let value = BlockClipboard(
                dataVersion: 3955, size: size, palette: [.air], indices: Array(repeating: 0, count: size.x * size.y * size.z), objects: [])
            let bounds = value.selection(at: origin)
            let started = ProcessInfo.processInfo.systemUptime
            var previousCount = 0
            for _ in 0..<3 {
                var indices = value.indices
                for index in indices.indices {
                    let point = BlockPosition(x: origin.x + index % size.x, y: origin.y + index / (size.x * size.z), z: origin.z + index / size.x % size.z)
                    if !SelectionShape.box.contains(point, in: bounds, thickness: 1) { indices[index] = BlockClipboard.omitted }
                }
                let previous = BlockClipboard(dataVersion: value.dataVersion, size: size, palette: value.palette, indices: indices, objects: [])
                previousCount += previous.positions(at: origin).count
            }
            let previousMS = (ProcessInfo.processInfo.systemUptime - started) * 1000 / 3
            let optimizedStart = ProcessInfo.processInfo.systemUptime
            var optimizedCount = 0
            for _ in 0..<3 {
                let copy = try value.filtered(in: bounds, shape: .box, cells: nil)
                optimizedCount += copy.sparsePositions(at: origin)?.count ?? copy.indices.count
                XCTAssertEqual(copy.indices, value.indices)
            }
            let optimizedMS = (ProcessInfo.processInfo.systemUptime - optimizedStart) * 1000 / 3
            XCTAssertEqual(previousCount, optimizedCount)
            print("PLACEMENT_PREPARATION cells=\(value.indices.count) previous_ms=\(previousMS) current_ms=\(optimizedMS)")
        }
    }

    func testSparseSourceMaskChecksCancellationInsideTheCellLoop() throws {
        let origin = BlockPosition(x: -16, y: -16, z: -16)
        var indices = [UInt32](repeating: 0, count: 8192)
        indices[0] = BlockClipboard.omitted
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(16, 32, 16), palette: [.air], indices: indices, objects: [])
        let calls = Mutex(0)
        XCTAssertThrowsError(
            try source.sparsePositions(at: origin) {
                let count = calls.withLock { count in
                    count += 1
                    return count
                }
                if count == 3 { throw CancellationError() }
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls.withLock { $0 }, 3)
        let positions = try XCTUnwrap(source.sparsePositions(at: origin))
        XCTAssertEqual(positions.count, 8191)
        XCTAssertFalse(positions.contains(origin))
        XCTAssertTrue(positions.contains(origin + SIMD3(15, 31, 15)))
    }

    func testSparseCopyRetainsOmittedCellsAndNeverExpandsTheMovedSource() throws {
        let object = BlockEntity(position: .init(x: 1, y: 0, z: 0), data: .compound(["id": .string("minecraft:chest")]))
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 2), palette: [.air], indices: [0, BlockClipboard.omitted, 0, 0], objects: [object])
        let origin = BlockPosition(x: -2, y: 40, z: -2)
        let filtered = try value.filtered(in: value.selection(at: origin), shape: .box, cells: nil)
        XCTAssertEqual(filtered.indices, value.indices)
        XCTAssertTrue(filtered.objects.isEmpty)
        XCTAssertEqual(filtered.sparsePositions(at: origin), Set([origin, origin + SIMD3(0, 0, 1), origin + SIMD3(1, 0, 1)]))
    }
}
