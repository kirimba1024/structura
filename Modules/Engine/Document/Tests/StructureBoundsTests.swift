import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Document

final class StructureBoundsTests: XCTestCase {
    private let bounds = BlockSelection(.zero, .init(x: 7, y: 7, z: 7))

    private func fixture() throws -> WorldDocument {
        let point = BlockPosition(x: 5, y: 2, z: 2)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[BlockPosition(x: 2, y: 2, z: 2).index] = 1
        indices[point.index] = 1
        let objects = try BlockEntity.read(
            .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:chest"), "x": .int(5), "y": .int(2), "z": .int(2), "Foreign": .long(9_007_199_254_740_993),
                        "Empty": .list(type: 4, []),
                    ])
                ]), address: .init(x: 0, z: 0))
        func entity(_ x: Double, _ uuid: Int32) -> NBT {
            .compound([
                "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, uuid]),
                "Pos": .list(type: 6, [.double(x), .double(2.25), .double(2.5)]),
                "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            ])
        }
        let entities = try WorldEntity.read(.list(type: 10, [entity(2.5, 1), entity(6.5, 2)]))
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)],
            sourceBytes: 0, fingerprint: 0, entities: entities, blockEntities: objects)
        let source = DocumentSource(column: column, digest: Data([1]))
        let context = StructureBoundsContext()
        return WorldDocument(world: context.url, bounds: bounds, context: context) { address in address == column.address ? source : nil }
    }

    func testResizeStopsAtContentsAndUndoRestoresBothFacesWithoutMovingData() async throws {
        let document = try fixture()
        let snapshot = try await document.structureBoundsSnapshot()
        XCTAssertEqual(snapshot.occupied, BlockSelection(.init(x: 2, y: 2, z: 2), .init(x: 6, y: 2, z: 2)))
        let proposed = BlockSelection(.init(x: 3, y: 0, z: 0), .init(x: 3, y: 7, z: 7))
        let kept = snapshot.keepingContents(proposed)
        XCTAssertEqual(kept.lower.x, 2)
        XCTAssertEqual(kept.upper.x, 6)
        let initial = try await document.column(.init(x: 0, z: 0))
        do {
            _ = try await document.resizeStructure(to: proposed, revision: snapshot.revision, trimming: false, id: UUID())
            XCTFail("A safe resize removed contents")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Trim contents")) }
        _ = try await document.resizeStructure(to: kept, revision: snapshot.revision, trimming: false, id: UUID())
        let changed = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(initial, changed)
        let history = await document.history()
        XCTAssertEqual(history.entries.map(\.label), ["Resize structure"])
        _ = try await document.undo(id: UUID())
        let restored = await document.bounds
        XCTAssertEqual(restored, bounds)
        _ = try await document.redo(id: UUID())
        let redone = await document.bounds
        XCTAssertEqual(redone, kept)
    }

    func testTrimRemovesBlocksBlockDataAndEntitiesAndDoesNotResurrectThemOnGrowth() async throws {
        let document = try fixture()
        let before = try await document.column(.init(x: 0, z: 0))
        let kept = BlockSelection(.zero, .init(x: 3, y: 7, z: 7))
        _ = try await document.resizeStructure(to: kept, revision: 0, trimming: true, id: UUID())
        let loaded = try await document.column(.init(x: 0, z: 0))
        let trimmed = try XCTUnwrap(loaded)
        XCTAssertEqual(trimmed.sections[0]?.state(5, 2, 2), .air)
        XCTAssertTrue(trimmed.blockEntities.isEmpty)
        XCTAssertEqual(trimmed.entities.count, 1)
        XCTAssertEqual(trimmed.entities.first?.data["Foreign"], .long(9_007_199_254_740_993))
        XCTAssertEqual(trimmed.entities.first?.data["Empty"], .list(type: 4, []))
        let history = await document.history()
        XCTAssertEqual(history.entries.map(\.label), ["Trim structure"])
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored, before)
        _ = try await document.redo(id: UUID())
        let revision = await document.revision
        _ = try await document.resizeStructure(to: bounds, revision: revision, trimming: false, id: UUID())
        let grown = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(grown?.entities, trimmed.entities)
        XCTAssertEqual(grown?.blockEntities, [])
        XCTAssertEqual(grown?.sections[0]?.state(5, 2, 2), .air)
    }

    func testStaleResizeCannotApplyAfterAnEditAndEmptyGrowthCanCrossZeroAndChunkEdges() async throws {
        let document = try fixture()
        let snapshot = try await document.structureBoundsSnapshot()
        _ = try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: UUID())
        do {
            _ = try await document.resizeStructure(to: bounds, revision: snapshot.revision, trimming: false, id: UUID())
            XCTFail("A stale boundary was accepted")
        } catch { XCTAssertTrue(error is CancellationError) }
        let grown = BlockSelection(.init(x: -17, y: -2, z: -1), .init(x: 17, y: 8, z: 8))
        let revision = await document.revision
        _ = try await document.resizeStructure(to: grown, revision: revision, trimming: false, id: UUID())
        let current = await document.bounds
        XCTAssertEqual(current, grown)
        let added = try await document.buildingColumn(grown.lower.column)
        XCTAssertNotNil(added)
        let changed = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(changed?.sections[0]?.state(0, 0, 0).name, "minecraft:gold_block")
    }

    func testOutsidePreviewIsExactlyTheDiscardedVolumeWithoutOverlaps() {
        let snapshot = StructureBoundsSnapshot(revision: 0, bounds: bounds, occupied: nil)
        for kept in [BlockSelection(.init(x: 1, y: 2, z: 3), .init(x: 5, y: 5, z: 5)), .init(.init(x: 12, y: 0, z: 0), .init(x: 15, y: 7, z: 7))] {
            let outside = snapshot.outside(kept)
            XCTAssertLessThanOrEqual(outside.count, 6)
            for x in 0...7 {
                for y in 0...7 {
                    for z in 0...7 {
                        let point = BlockPosition(x: x, y: y, z: z)
                        XCTAssertEqual(outside.filter { $0.contains(point) }.count, kept.contains(point) ? 0 : 1)
                    }
                }
            }
        }
    }

    func testOneBlockTrimTouchesOnlyTheBoundarySections() {
        let full = BlockSelection(.zero, .init(x: 255, y: 63, z: 255))
        let kept = BlockSelection(.init(x: 1, y: 0, z: 0), full.upper)
        let sections = full.columns.reduce(into: 0) { count, column in
            for y in 0...3 where WorldDocument.sectionNeedsTrim(column, y: y, from: full, to: kept) { count += 1 }
        }
        XCTAssertEqual(full.columns.count * 4, 1024)
        XCTAssertEqual(sections, 64)
        let negative = BlockSelection(.init(x: -7, y: -6, z: -5), .init(x: 8, y: 5, z: 6))
        let remaining = BlockSelection(negative.lower.replacing(.x, with: -6), negative.upper)
        XCTAssertTrue(WorldDocument.sectionNeedsTrim(negative.lower.column, y: -1, from: negative, to: remaining))
        XCTAssertFalse(WorldDocument.sectionNeedsTrim(negative.upper.column, y: 0, from: negative, to: remaining))
        XCTAssertFalse(WorldDocument.sectionNeedsTrim(negative.lower.column, y: -2, from: negative, to: remaining))
    }

    func testTrimmingEveryFacePreservesExactlyTheInsideAndUndoRestoresAllRecords() async throws {
        for axis in BlockAxis.allCases {
            for lower in [false, true] {
                let document = try fixture()
                let original = try await document.column(.init(x: 0, z: 0))
                let extent = BlockSelection(
                    lower ? bounds.lower.replacing(axis, with: 3) : bounds.lower, lower ? bounds.upper : bounds.upper.replacing(axis, with: 1))
                _ = try await document.resizeStructure(to: extent, revision: 0, trimming: true, id: UUID())
                let clipped = try await document.column(.init(x: 0, z: 0))
                for x in 0...7 {
                    for y in 0...7 {
                        for z in 0...7 {
                            let point = BlockPosition(x: x, y: y, z: z)
                            XCTAssertEqual(clipped?.sections[0]?.state(x, y, z), extent.contains(point) ? original?.sections[0]?.state(x, y, z) : .air)
                        }
                    }
                }
                XCTAssertTrue(clipped?.blockEntities.allSatisfy { extent.contains($0.position) } == true)
                XCTAssertTrue(try clipped?.entities.allSatisfy { extent.contains(try EntityTree.block($0.data)) } == true)
                _ = try await document.undo(id: UUID())
                let restored = try await document.column(.init(x: 0, z: 0))
                XCTAssertEqual(restored, original)
            }
        }
    }
}

private struct StructureBoundsContext: DocumentContext {
    let url = URL(fileURLWithPath: "/in-memory/structure-bounds")
    let isWorld = false
    let structureVersion: Int? = 3955
    func growthInfo() throws -> DocumentGrowthInfo { .init(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { nil }
}
