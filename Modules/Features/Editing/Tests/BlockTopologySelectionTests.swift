import Document
import Editing
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

@MainActor final class BlockTopologySelectionTests: XCTestCase {
    func testAboveSurfaceCopiesOnlyTheKnownAirDirectlyAboveStone() async throws {
        let first = BlockPosition(x: 4, y: 5, z: 4)
        let second = first + SIMD3(1, 0, 0)
        let y = SIMD3(0, 1, 0)
        let area = BlockSelection(first, second + SIMD3(0, 2, 0))
        let stone = try BlockCatalog.resolve("stone")
        let caveAir = try BlockCatalog.resolve("cave_air")
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[first.index] = 1
        indices[second.index] = 1
        indices[(first + y).index] = 2
        indices[(second + y).index] = 3
        let column = ChunkColumn(
            address: first.column, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, stone, .omitted, caveAir], indices: indices)],
            sourceBytes: 1, fingerprint: 1)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/above-surface")) {
            $0 == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.select(area)
        editing.selectionModel.surfaceAbove = true
        editing.selectSurface()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedCells, [second + y])
        editing.copy()
        await editing.waitForAction()
        let clipboard = try XCTUnwrap(editing.clipboard)
        XCTAssertEqual(clipboard.positions(at: first), [second + y])
        XCTAssertEqual(clipboard.state(.init(x: 1, y: 1, z: 0)), caveAir)
        await editing.finish()
    }

    func testConnectedPlaneReadsOnlyTheSliceThroughCornerA() async throws {
        let log = try BlockCatalog.resolve("oak_log[axis=x]")
        let otherLog = try BlockCatalog.resolve("oak_log[axis=y]")
        for axis in BlockAxis.allCases {
            let start = BlockPosition(x: axis == .x ? 15 : 4, y: 5, z: axis == .z ? 15 : 4)
            let end = start + SIMD3(repeating: 1)
            let neighbor = start + (axis == .y ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0))
            let different = end.replacing(axis, with: start[axis])
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[start.index] = 1
            indices[neighbor.index] = 1
            indices[different.index] = 2
            if axis == .y { indices[(start + SIMD3(0, 1, 0)).index] = 1 }
            let column = ChunkColumn(
                address: start.column, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, log, otherLog], indices: indices)],
                sourceBytes: 1, fingerprint: 1)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/connected-plane")) {
                $0 == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
            }
            let editing = EditingSession(document: document) { _ in }
            let selection = BlockSelection(start, end)
            editing.select(selection)
            editing.selectionModel.connectedPlanar = true
            editing.selectionModel.connectedPlaneAxis = axis
            editing.selectConnected()
            await editing.waitForAction()
            XCTAssertEqual(editing.selectedCells, [start, neighbor], "\(axis) · \(editing.statusModel.message)")
            XCTAssertEqual(editing.selection, selection)
            if axis != .y {
                editing.selectionModel.connectedPlanar = false
                editing.selectConnected()
                await editing.waitForAction()
                XCTAssertTrue(editing.statusModel.actionError?.contains("not fully available") == true)
                XCTAssertEqual(editing.selectedCells, [start, neighbor])
            }
            await editing.finish()
        }
    }

    func testExposedKeepsTheFacesInTheSelectedColumnsAtTheColumnLimit() async throws {
        let selection = BlockSelection(.init(x: 0, y: 15, z: 0), .init(x: 127, y: 15, z: 127))
        let stone = try BlockCatalog.resolve("stone")
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/exposed-at-column-limit")) { address in
            guard (0..<8).contains(address.x), (0..<8).contains(address.z) else { return nil }
            return DocumentSource(
                column: ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 1, fingerprint: 1), digest: Data([1]))
        }
        let editing = EditingSession(document: document) { _ in }
        editing.select(selection)
        editing.selectExposed()
        await editing.waitForAction()
        XCTAssertEqual(selection.columnCount, EditLimits.selectionColumns)
        XCTAssertEqual(editing.selectedCells?.count, 128 * 128)
        XCTAssertTrue(editing.selectedCells?.contains(.init(x: 64, y: 15, z: 64)) == true)
        XCTAssertTrue(editing.statusModel.message.contains("Some neighboring faces exceeded the selection budget"))
        await editing.finish()
    }

    func testConnectedSurfaceAndExposedUseBlockVersionsWhenEntityDataDiffers() async throws {
        let a = BlockPosition(x: 5, y: 6, z: 5)
        let connected: Set<BlockPosition> = [a, a + SIMD3(1, 0, 0)]
        let chest = BlockPosition(x: 7, y: 6, z: 7)
        let surface = connected.union([chest])
        let area = BlockSelection(a, chest + SIMD3(0, 1, 0))
        var indices = [UInt16](repeating: 0, count: 4096)
        for point in connected { indices[point.x + point.z * 16 + point.y * 256] = 1 }
        indices[chest.x + chest.z * 16 + chest.y * 256] = 2
        let object = BlockEntity(
            position: chest,
            data: .compound(["id": .string("minecraft:chest"), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
        ).moved(to: chest)
        let entity = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 41]),
            "Pos": .list(type: 6, [.double(5.25), .double(7.5), .double(5.75)]),
            "Foreign": .short(7), "Empty": .list(type: 3, []),
        ])
        let column = ChunkColumn(
            address: a.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, try BlockCatalog.resolve("stone"), try BlockCatalog.resolve("chest")], indices: indices)],
            sourceBytes: 1, fingerprint: 1, entities: try WorldEntity.read(.list(type: 10, [entity]), dataVersion: 3700, containerColumn: a.column),
            blockEntities: [object], entityVersion: .known(3700))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/block-topology")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        let priorCopy = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        editing.retainClipboard(priorCopy)
        let before = await document.snapshot()
        let commands: [(@MainActor () -> Void, Bool, Set<BlockPosition>)] = [
            (editing.selectConnected, false, connected),
            (editing.selectSurface, false, surface),
            (editing.selectSurface, true, Set(surface.map { $0 + SIMD3(0, 1, 0) })),
            (editing.selectExposed, false, surface),
        ]
        for (select, above, expected) in commands {
            editing.select(area)
            await editing.waitForSelection()
            editing.selectionModel.surfaceAbove = above
            select()
            await editing.waitForAction()
            XCTAssertEqual(editing.selectedCells, expected, editing.statusModel.message)
        }

        editing.select(area)
        await editing.waitForSelection()
        editing.copy()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.message.contains("Blocks and entities have different DataVersion"), editing.statusModel.message)
        XCTAssertEqual(editing.clipboard?.indices, priorCopy.indices)
        XCTAssertEqual(editing.clipboard?.palette, priorCopy.palette)
        let after = await document.snapshot()
        let history = await document.history()
        let retained = try await document.column(a.column)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(retained?.entityDataVersion, 3700)
        XCTAssertEqual(retained?.entities.first?.data, entity)
        XCTAssertEqual(retained?.blockEntities, [object])
        await editing.finish()
    }

    func testExposedReadsFaceColumnsAndRequiresKnownAir() async throws {
        let point = BlockPosition(x: 15, y: 6, z: 15)
        let above = point + SIMD3(0, 1, 0)
        let east = point + SIMD3(1, 0, 0)
        let south = point + SIMD3(0, 0, 1)
        let diagonal = point + SIMD3(-1, 0, -1)
        let stone = try BlockCatalog.resolve("stone")
        let quarantine = QuarantinedRecord(
            column: point.column, folder: "region", path: ["block_entities"], index: 0, payload: Data([2]),
            reason: "Invalid block entity", position: diagonal.vector)
        let cases: [(overhead: BlockState, east: BlockState?, problem: String?)] = [
            (.air, stone, nil),
            (stone, .air, nil),
            (stone, .omitted, "The selection has no blocks next to air"),
            (.air, nil, "The copied region is not fully available"),
        ]
        for scenario in cases {
            func column(_ address: ColumnAddress, replacing cell: (BlockPosition, BlockState)? = nil, quarantine: QuarantinedRecord? = nil) -> ChunkColumn {
                var indices = [UInt16](repeating: 0, count: 4096)
                var palette = [stone]
                if let (position, state) = cell {
                    indices[position.index] = 1
                    palette.append(state)
                }
                return ChunkColumn(
                    address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 1,
                    fingerprint: 1, quarantined: quarantine.map { [$0] })
            }
            var columns = [
                point.column: column(point.column, replacing: (above, scenario.overhead), quarantine: quarantine),
                south.column: column(south.column),
            ]
            if let material = scenario.east { columns[east.column] = column(east.column, replacing: (east, material)) }
            let reader = ExposedColumnReader(columns)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/exposed-face-columns")) { await reader.source($0) }
            let editing = EditingSession(document: document) { _ in }
            let selection = BlockSelection(point, point)
            editing.select(selection)
            await editing.waitForSelection()
            await editing.rotationWork.wait()
            await editing.projections.waitUntilIdle()
            await reader.reset()

            editing.selectExposed()
            await editing.waitForAction()
            let requested = await reader.requested
            XCTAssertEqual(requested, [point.column, east.column, south.column])
            if let problem = scenario.problem {
                XCTAssertNil(editing.selectedCells)
                XCTAssertTrue(editing.statusModel.message.contains(problem), editing.statusModel.message)
            } else {
                XCTAssertEqual(editing.selectedCells, [point], editing.statusModel.message)
            }
            XCTAssertEqual(editing.selection, selection)
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await editing.finish()
        }
    }

    func testClipboardExposureRequiresAirInsideItsCapture() throws {
        let point = BlockPosition(x: 15, y: 6, z: 15)
        let selection = BlockSelection(point, point)
        let stone = try BlockCatalog.resolve("stone")
        let single = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        XCTAssertTrue(try single.exposedCells(in: selection, margin: .zero).isEmpty)

        let adjacent = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone, .air], indices: [1, 0], objects: [])
        XCTAssertEqual(try adjacent.exposedCells(in: selection, margin: SIMD3(1, 0, 0)), [point])
    }
}

private actor ExposedColumnReader {
    let columns: [ColumnAddress: ChunkColumn]
    private(set) var requested: Set<ColumnAddress> = []

    init(_ columns: [ColumnAddress: ChunkColumn]) { self.columns = columns }

    func source(_ address: ColumnAddress) -> DocumentSource? {
        requested.insert(address)
        return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
    }

    func reset() { requested.removeAll() }
}
