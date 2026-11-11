import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class CropPlacementDocumentTests: XCTestCase {
    private let point = BlockPosition(x: 15, y: 16, z: 1)

    func testOneInvalidColumnRejectsTheWholeCropStrokeBeforePrepareOrApply() async throws {
        let other = point + SIMD3(1, 0, 0)
        let columns = try [point.column: column(point, soil: "farmland"), other.column: column(other, soil: "stone")]
        let edit = try crop([point, other])
        for prepareOnly in [true, false] {
            let document = document(columns)
            do {
                if prepareOnly {
                    _ = try await document.prepareEdit([edit], label: "Paint crops")
                } else {
                    _ = try await document.edit([edit], label: "Paint crops", id: UUID())
                }
                XCTFail("Accepted the valid half of an invalid stroke")
            } catch { XCTAssertTrue(error.localizedDescription.contains("farmland")) }
            let status = await document.status()
            XCTAssertEqual(status.revision, 0)
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            for (address, original) in columns {
                let actual = try await document.column(address)
                XCTAssertEqual(actual, original)
            }
        }
    }

    func testPreparedCropUsesOneUndoAndSoilChangesRejectTheOldPreparation() async throws {
        let source = try column(point, soil: "farmland[moisture=7]")
        let edit = try crop([point])
        let document = document([point.column: source])
        let prepared = try await document.prepareEdit([edit], label: "Paint wheat")
        let before = await document.status()
        XCTAssertFalse(before.isDirty)
        XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        _ = try await document.apply(prepared.edit, id: UUID())
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(point.column)
        XCTAssertEqual(restored, source)
        _ = try await document.redo(id: UUID())
        let stale = try await document.prepareEdit([try crop([point + SIMD3(-1, 0, 0)])], label: "Paint another crop")
        let below = point + SIMD3(-1, -1, 0)
        _ = try await document.fill(BlockSelection(below, below), with: BlockCatalog.resolve("stone"), id: UUID())
        let rejected = try await document.apply(stale.edit, id: UUID())
        XCTAssertNil(rejected)
        let after = try await document.column(point.column)
        XCTAssertEqual(after?.sections[1]?.state(14, 0, 1), .air)
    }

    func testGroundPlantPaintRejectsMixedColumnsAndUsesOneUndoOnKnownSoil() async throws {
        for (identifier, soil, soilName) in [
            ("sweet_berry_bush[age=3]", "grass_block", "dirt or farmland"), ("oak_sapling[stage=1]", "grass_block", "dirt or farmland"),
            ("dandelion", "grass_block", "dirt or farmland"), ("sunflower", "grass_block", "dirt or farmland"),
            ("pumpkin_stem[age=7]", "farmland", "farmland"), ("dead_bush", "red_sand", "terracotta"), ("wither_rose", "soul_soil", "Nether soil"),
        ] {
            let other = point + SIMD3(1, 0, 0)
            let columns = try [point.column: column(point, soil: soil), other.column: column(other, soil: "stone")]
            let edit = try crop([point, other], identifier: identifier)
            for prepareOnly in [true, false] {
                let document = document(columns)
                do {
                    if prepareOnly {
                        _ = try await document.prepareEdit([edit], label: "Paint plants")
                    } else {
                        _ = try await document.edit([edit], label: "Paint plants", id: UUID())
                    }
                    XCTFail("Accepted the valid half of a plant stroke")
                } catch { XCTAssertTrue(error.localizedDescription.contains(soilName)) }
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                for (address, original) in columns {
                    let actual = try await document.column(address)
                    XCTAssertEqual(actual, original)
                }
            }
            let source = try column(point, soil: soil)
            let document = document([point.column: source])
            let prepared = try await document.prepareEdit([try crop([point], identifier: identifier)], label: "Paint plants")
            XCTAssertEqual(prepared.edit.command.changedBlocks, identifier == "sunflower" ? 2 : 1)
            _ = try await document.apply(prepared.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            _ = try await document.undo(id: UUID())
            let restored = try await document.column(point.column)
            XCTAssertEqual(restored, source)
            _ = try await document.redo(id: UUID())
            let result = try await document.column(point.column)
            XCTAssertEqual(result?.sections[1]?.state(15, 0, 1), try BlockCatalog.resolve(identifier))
            if identifier == "sunflower" {
                XCTAssertEqual(result?.sections[1]?.state(15, 1, 1), try BlockCatalog.resolve("sunflower[half=upper]"))
            }
        }
    }

    private func crop(_ points: Set<BlockPosition>, identifier: String = "wheat") throws -> RegionEdit {
        let first = try XCTUnwrap(points.first)
        let selection = points.reduce(BlockSelection(first, first)) { $0.union(BlockSelection($1, $1)) }
        let input = try SurfacePlacement.addingPairs(
            to: RegionEdit(selection: selection, state: BlockCatalog.resolve(identifier), cells: points))
        return try XCTUnwrap(EditProposal.edit(input, label: "Paint crops", brush: true).validatedEdits().first)
    }

    private func column(_ point: BlockPosition, soil: String) throws -> ChunkColumn {
        let state = try BlockCatalog.resolve(soil)
        let page = SectionPage(y: 0, palette: [state], indices: Array(repeating: 0, count: 4096))
        return ChunkColumn(address: point.column, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
    }

    private func document(_ columns: [ColumnAddress: ChunkColumn]) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory-crops/" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([UInt8(truncatingIfNeeded: address.x)])) }
        }
    }
}
