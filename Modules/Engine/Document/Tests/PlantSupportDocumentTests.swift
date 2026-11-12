import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class PlantSupportDocumentTests: XCTestCase {
    private let point = BlockPosition(x: 15, y: 16, z: 1)

    func testRemovingKnownSoilIncludesThePlantInPreviewAndOneUndo() async throws {
        for (plant, soil) in [
            ("wheat", "farmland"), ("carrots", "farmland"), ("potatoes", "farmland"), ("beetroots", "farmland"),
            ("pumpkin_stem[age=7]", "farmland"), ("melon_stem[age=7]", "farmland"), ("torchflower_crop[age=1]", "farmland"),
            ("sweet_berry_bush[age=3]", "dirt"), ("oak_sapling[stage=1]", "dirt"), ("dandelion", "dirt"),
            ("dead_bush", "sand"), ("wither_rose", "soul_soil"),
        ] {
            for target in ["air", "stone"] {
                let source = try column(point, soil: soil, plant: plant)
                let document = document([point.column: source])
                var request = try edit([point + SIMD3(0, -1, 0)], target: target)
                request = try request.filtered(matching: try BlockCatalog.resolve(soil), predicate: request.predicate)
                let prepared = try await document.prepareEdit([request], label: "Change soil", context: [point.column])
                XCTAssertEqual(prepared.edit.command.changedBlocks, 2, "\(plant), \(target)")
                XCTAssertEqual(prepared.after[point.column]?.sections[point.section]?.state(15, 0, 1), .air, plant)
                let clean = await document.status()
                XCTAssertFalse(clean.isDirty)
                _ = try await document.apply(prepared.edit, id: UUID())
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                _ = try await document.undo(id: UUID())
                let restored = try await document.column(point.column)
                XCTAssertEqual(restored, source)
                _ = try await document.redo(id: UUID())
                let redone = try await document.column(point.column)
                XCTAssertEqual(redone, prepared.after[point.column])
            }
        }
    }

    func testACompatibleSoilNoOpAndExactFillKeepThePlant() async throws {
        for (plant, soil, target) in [
            ("wheat", "farmland[moisture=7]", "farmland[moisture=1]"), ("dandelion", "dirt", "mud"),
            ("dead_bush", "sand", "white_terracotta"), ("wither_rose", "soul_soil", "netherrack"),
        ] {
            let source = try column(point, soil: soil, plant: plant)
            let document = document([point.column: source])
            _ = try await document.edit([try edit([point + SIMD3(0, -1, 0)], target: target)], label: "Change soil", id: UUID())
            let changed = try await document.column(point.column)
            XCTAssertEqual(changed?.sections[point.section]?.state(15, 0, 1), try BlockCatalog.resolve(plant))
        }
        let source = try column(point, soil: "stone", plant: "wheat")
        for (target, automatic) in [("stone", true), ("air", false)] {
            let document = document([point.column: source])
            var request = try edit([point + SIMD3(0, -1, 0)], target: target)
            request = try request.updatingConnections(automatic)
            _ = try await document.edit([request], label: "Exact or no-op", id: UUID())
            let unchangedPlant = try await document.column(point.column)
            XCTAssertEqual(unchangedPlant?.sections[point.section]?.state(15, 0, 1), try BlockCatalog.resolve("wheat"))
        }
    }

    func testOneProtectedPlantRejectsBothColumnsBeforeHistory() async throws {
        let other = point + SIMD3(1, 0, 0)
        var protected = try column(other, soil: "farmland", plant: "wheat")
        protected.quarantined = [
            QuarantinedRecord(
                column: other.column, folder: "region", path: ["block_entities"], index: 0, payload: Data([1]), reason: "Unknown", position: other.vector)
        ]
        let sources = try [point.column: column(point, soil: "farmland", plant: "wheat"), other.column: protected]
        let request = try edit([point + SIMD3(0, -1, 0), other + SIMD3(0, -1, 0)], target: "air")
        for prepareOnly in [true, false] {
            let document = document(sources)
            do {
                if prepareOnly {
                    _ = try await document.prepareEdit([request], label: "Erase soil")
                } else {
                    _ = try await document.edit([request], label: "Erase soil", id: UUID())
                }
                XCTFail("Accepted an automatic removal of a protected plant")
            } catch {}
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            for (address, source) in sources {
                let actual = try await document.column(address)
                XCTAssertEqual(actual, source)
            }
        }
    }

    func testAStackOfUnsupportedSingleCellPlantsFallsWithinTheSameCommand() async throws {
        let wheat = try BlockCatalog.resolve("wheat")
        let source = try column(point, soil: "farmland", plant: "wheat", extra: [point + SIMD3(0, 1, 0): wheat])
        let document = document([point.column: source])
        let prepared = try await document.prepareEdit([try edit([point + SIMD3(0, -1, 0)], target: "air")], label: "Erase soil", context: [point.column])
        XCTAssertEqual(prepared.edit.command.changedBlocks, 3)
        XCTAssertEqual(prepared.after[point.column]?.sections[1]?.state(15, 0, 1), .air)
        XCTAssertEqual(prepared.after[point.column]?.sections[1]?.state(15, 1, 1), .air)
    }

    private func edit(_ points: Set<BlockPosition>, target: String) throws -> RegionEdit {
        let first = try XCTUnwrap(points.first)
        let selection = points.reduce(BlockSelection(first, first)) { $0.union(BlockSelection($1, $1)) }
        var result = RegionEdit(selection: selection, state: try BlockCatalog.resolve(target), cells: points)
        result = try result.updatingConnections(true)
        return result
    }

    private func column(_ point: BlockPosition, soil: String, plant: String, extra: [BlockPosition: BlockState] = [:]) throws -> ChunkColumn {
        var values = extra
        values[point] = try BlockCatalog.resolve(plant)
        values[point + SIMD3(0, -1, 0)] = try BlockCatalog.resolve(soil)
        var sections: [Int: SectionPage] = [:]
        for (y, points) in Dictionary(grouping: values.keys, by: \.section) {
            var palette = [BlockState.air]
            var indices = [UInt16](repeating: 0, count: 4096)
            for point in points {
                palette.append(try XCTUnwrap(values[point]))
                indices[point.index] = UInt16(palette.count - 1)
            }
            sections[y] = SectionPage(y: y, palette: palette, indices: indices)
        }
        return ChunkColumn(address: point.column, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
    }

    private func document(_ columns: [ColumnAddress: ChunkColumn]) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory-plant-support/" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([UInt8(truncatingIfNeeded: address.x)])) }
        }
    }
}
