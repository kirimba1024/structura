import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class PairedPlacementDocumentTests: XCTestCase {
    private let point = BlockPosition(x: 15, y: 15, z: 1)
    private let other = BlockPosition(x: 16, y: 15, z: 1)

    private func column(_ address: ColumnAddress, version: Int = 3955, occupied: BlockPosition? = nil) throws -> ChunkColumn {
        var sections: [Int: SectionPage] = [:]
        if let occupied {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[occupied.index] = 1
            sections[occupied.section] = SectionPage(y: occupied.section, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices)
        }
        return ChunkColumn(address: address, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0)
    }

    private func document(_ columns: [ColumnAddress: ChunkColumn]) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([UInt8(truncatingIfNeeded: address.x)])) }
        }
    }

    private func edit(_ identifier: String = "red_bed[facing=east]", at point: BlockPosition? = nil) throws -> RegionEdit {
        let point = point ?? self.point
        return try SurfacePlacement.addingPairs(
            to: RegionEdit(
                selection: BlockSelection(point, point),
                state: try BlockCatalog.resolve(identifier), cells: [point]))
    }

    func testBothColumnsAndBedObjectsUseTheExactPreparedCommandAndOneUndo() async throws {
        let columns = try Dictionary(uniqueKeysWithValues: [point.column, other.column].map { ($0, try column($0)) })
        let document = document(columns)
        let edit = try edit()
        let prepared = try await document.prepareEdit([edit], label: "Paint bed", context: Set(columns.keys))
        let untouched = await document.status()
        XCTAssertFalse(untouched.isDirty)
        XCTAssertFalse(untouched.canUndo)
        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        for (position, part) in [(point, "foot"), (other, "head")] {
            XCTAssertEqual(
                prepared.after[position.column]?.sections[0]?.state(position.x & 15, 15, 1),
                try BlockCatalog.resolve("red_bed[facing=east,part=" + part + "]"))
            XCTAssertEqual(prepared.after[position.column]?.blockEntities.first?.data["id"], .string("minecraft:bed"))
        }
        let applied = try await document.apply(prepared.edit, id: UUID())
        XCTAssertEqual(applied?.changedBlocks, 2)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, prepared.edit.command.identifier)
        _ = try await document.undo(id: UUID())
        for address in columns.keys {
            let restored = try await document.column(address)
            XCTAssertEqual(restored?.sections, [:])
            XCTAssertEqual(restored?.blockEntities, [])
        }
        _ = try await document.redo(id: UUID())
        for address in columns.keys {
            let redone = try await document.column(address)
            XCTAssertEqual(redone, prepared.after[address])
        }
    }

    func testUnavailableOccupiedUnknownVersionAndIncompletePartnerCannotApplyTheFirstHalf() async throws {
        let first = try column(point.column)
        var incomplete = try column(other.column)
        incomplete.generationStatus = "noise"
        let variants: [ChunkColumn?] = [nil, try column(other.column, occupied: other), try column(other.column, version: 3465), incomplete]
        for partner in variants {
            var columns = [point.column: first]
            columns[other.column] = partner
            let document = document(columns)
            let edit = try edit()
            for prepareOnly in [true, false] {
                do {
                    if prepareOnly {
                        _ = try await document.prepareEdit([edit], label: "Paint bed", context: [])
                    } else {
                        _ = try await document.edit([edit], label: "Paint bed", id: UUID())
                    }
                    XCTFail("Accepted only part of a bed")
                } catch {}
                let status = await document.status()
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                let unchanged = try await document.column(point.column)
                XCTAssertEqual(unchanged, first)
            }
        }
    }

    func testFilteredUpperHalfAndChangedPartnerInvalidateTheWholePair() async throws {
        let first = try column(point.column)
        for identifier in ["oak_door", "sunflower", "pitcher_plant"] {
            let document = document([point.column: first])
            var filtered = try edit(identifier)
            filtered = try filtered.filtered(predicate: .height(15...15))
            do {
                _ = try await document.edit([filtered], label: "Paint pair", id: UUID())
                XCTFail("Applied a pair whose upper half was excluded")
            } catch { XCTAssertTrue(error.localizedDescription.contains("both halves")) }
            let before = await document.status()
            XCTAssertFalse(before.canUndo)
            let full = try edit(identifier)
            let prepared = try await document.prepareEdit([full], label: "Paint pair")
            let upper = BlockPosition(x: 15, y: 16, z: 1)
            _ = try await document.fill(BlockSelection(upper, upper), with: try BlockCatalog.resolve("stone"), id: UUID())
            let stale = try await document.apply(prepared.edit, id: UUID())
            XCTAssertNil(stale)
            do {
                _ = try await document.edit([full], label: "Paint pair", id: UUID())
                XCTFail("Overwrote the occupied upper half")
            } catch {}
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            let untouched = try await document.column(point.column)
            XCTAssertNil(untouched?.sections[0])
            XCTAssertEqual(untouched?.sections[1]?.state(15, 0, 1).name, "minecraft:stone")
        }
    }
}
