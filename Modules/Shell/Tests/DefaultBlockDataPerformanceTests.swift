import Document
import Foundation
import Voxel
import WorldModel
import XCTest

@MainActor final class DefaultBlockDataPerformanceTests: XCTestCase {
    func testWholeFillEraseAndDefaultDataCreation() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let chest = BlockState(name: "minecraft:chest", properties: [:])
        let large = BlockSelection(.init(x: -64, y: -64, z: -64), .init(x: 63, y: 63, z: 63))
        let small = BlockSelection(.init(x: -16, y: -16, z: -16), .init(x: -1, y: -1, z: -1))
        let expectedData = Int(ProcessInfo.processInfo.environment["STRUCTURA_DEFAULT_DATA_CONTROL_OBJECTS"] ?? "4096") ?? 4096
        let cases: [(String, BlockSelection, BlockState, BlockState, Int)] = [
            ("default-fill-2097152", large, .air, stone, 0),
            ("default-erase-2097152", large, stone, .air, 0),
            ("default-chest-4096", small, .air, chest, expectedData),
        ]
        for (name, bounds, sourceState, target, objectCount) in cases {
            let sources = sources(in: bounds, state: sourceState)
            var document: WorldDocument?
            let fixture = Data(
                "default-data-fill-v1: \(bounds.lower) to \(bounds.upper); 3955; \(sourceState.name) -> \(target.name); objects=\(objectCount); no source I/O"
                    .utf8)
            try await benchmark.measure(
                name, fixture: fixture, units: bounds.volume, budget: 3000, viewport: "none-in-memory-edit-publication",
                prepare: {
                    document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/default-data-performance")) { sources[$0] }
                },
                operation: {
                    let current = try XCTUnwrap(document)
                    _ = try await current.fill(bounds, with: target, id: UUID())
                    return await current.status()
                },
                verify: { status in
                    let current = try XCTUnwrap(document)
                    XCTAssertEqual(status.revision, 1)
                    XCTAssertTrue(status.isDirty)
                    XCTAssertTrue(status.canUndo)
                    XCTAssertFalse(status.canRedo)
                    XCTAssertEqual(status.editedPages, sources.count * (bounds.upper.section - bounds.lower.section + 1))
                    let history = await current.history()
                    let view = await current.snapshot()
                    XCTAssertEqual(history.entries.count, 1)
                    XCTAssertEqual(history.cursor, 1)
                    var cells = 0
                    var objects = 0
                    for sections in view.pages.values {
                        for patch in sections.values {
                            XCTAssertEqual(patch.page.palette, [target])
                            XCTAssertTrue(patch.page.indices.allSatisfy { $0 == 0 })
                            cells += patch.changedCells?.reduce(0) { $0 + $1.nonzeroBitCount } ?? 0
                            objects += patch.addedObjects?.count ?? 0
                        }
                    }
                    XCTAssertEqual(cells, bounds.volume)
                    XCTAssertEqual(objects, objectCount)
                    for point in [bounds.lower, bounds.upper] {
                        let column = try await current.column(point.column)
                        XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), target)
                    }
                    _ = try await current.undo(id: UUID())
                    let undone = await current.status()
                    XCTAssertFalse(undone.isDirty)
                    _ = try await current.redo(id: UUID())
                    let redone = await current.status()
                    XCTAssertTrue(redone.isDirty)
                    XCTAssertEqual(redone.editedPages, status.editedPages)
                }, cleanup: { document = nil },
                counters: {
                    ["changed_cells": bounds.volume, "columns": sources.count, "block_entities": objectCount]
                })
        }
    }

    private func sources(in bounds: BlockSelection, state: BlockState) -> [ColumnAddress: DocumentSource] {
        let indices = [UInt16](repeating: 0, count: 4096)
        let sections = Dictionary(
            uniqueKeysWithValues: (bounds.lower.section...bounds.upper.section).map {
                ($0, SectionPage(y: $0, palette: [state], indices: indices))
            })
        return Dictionary(
            uniqueKeysWithValues: bounds.columns.map { address in
                let column = ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
                return (address, DocumentSource(column: column, digest: Data([1])))
            })
    }
}
