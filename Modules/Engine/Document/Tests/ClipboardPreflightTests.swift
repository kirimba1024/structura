import Document
import Foundation
import Synchronization
import Voxel
import WorldModel
import XCTest

final class ClipboardPreflightTests: XCTestCase {
    private let origin = BlockPosition(x: 16, y: 0, z: 0)
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    func testRefinedClipboardDimensionsAreRejectedAtRefinementAndProposalBoundaries() throws {
        let clipboard = BlockClipboard(dataVersion: 3955, size: .init(2, 1, 1), palette: [stone], indices: [0, 0], objects: [])
        let valid = RegionEdit(selection: clipboard.selection(at: origin), pasting: clipboard)
        XCTAssertEqual(try EditProposal.edit(valid).validatedEdits().count, 1)
        XCTAssertThrowsError(try valid.selecting(BlockSelection(origin, origin), shape: valid.shape, cells: valid.cells, thickness: valid.thickness))
        XCTAssertEqual(valid.selection.dimensions, clipboard.size)
        let constructed = RegionEdit(selection: BlockSelection(origin, origin), pasting: clipboard)
        XCTAssertThrowsError(try EditProposal.edit(constructed).validatedEdits()) { error in
            XCTAssertTrue(error.localizedDescription.contains("Clipboard dimensions"))
        }
        XCTAssertThrowsError(try EditLimits.validate([constructed]))
    }

    func testRefusalPreservesRedoAndValidGrowingClipboardKeepsTypedDataThroughUndo() async throws {
        let context = ClipboardContext(isWorld: false)
        let reads = Mutex(0)
        let bounds = BlockSelection(.zero, .zero)
        let source = DocumentSource(
            column: ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0),
            digest: Data([1]))
        let document = WorldDocument(world: context.url, bounds: bounds, context: context) { address in
            reads.withLock { $0 += 1 }
            return address == source.column.address ? source : nil
        }
        _ = try await document.fill(bounds, with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
        _ = try await document.undo(id: UUID())
        let before = await document.snapshot()
        let history = await document.history()
        let status = await document.status()
        XCTAssertTrue(status.canRedo)
        reads.withLock { $0 = 0 }
        let invalid = RegionEdit(
            selection: BlockSelection(origin, origin),
            pasting: BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [stone], indices: [], objects: []), expandsStructure: true)
        do {
            _ = try await document.edit([invalid], label: "Invalid growing clipboard", id: UUID())
            XCTFail("Accepted invalid growing clipboard")
        } catch { XCTAssertTrue(error.localizedDescription.contains("clipboard")) }
        let afterRefusal = await document.snapshot()
        let refusedHistory = await document.history()
        let refusedStatus = await document.status()
        XCTAssertEqual(reads.withLock { $0 }, 0)
        XCTAssertEqual(afterRefusal.stateDigest, before.stateDigest)
        XCTAssertEqual(refusedHistory, history)
        XCTAssertEqual(refusedStatus.revision, status.revision)
        XCTAssertTrue(refusedStatus.canRedo)
        XCTAssertFalse(refusedStatus.isDirty)
        XCTAssertFalse(refusedStatus.busy)
        let foreign = NBT.long(9_007_199_254_740_993)
        let object = BlockEntity(
            position: .zero,
            data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, []), "Foreign": foreign, "Empty": .list(type: 8, [])]))
        let entity: NBT = .compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Foreign": foreign, "Empty": .list(type: 8, []),
        ])
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: .init(repeating: 1), palette: [.init(name: "minecraft:chest", properties: [:])], indices: [0], objects: [object],
            entities: [entity])
        let edit = RegionEdit(selection: BlockSelection(origin, origin), pasting: clipboard, expandsStructure: true)
        let prepared = try await document.prepareEdit([edit], label: "Typed growing clipboard")
        let preparedHistory = await document.history()
        let preparedBounds = await document.bounds
        XCTAssertEqual(preparedHistory, history)
        XCTAssertEqual(preparedBounds, bounds)
        XCTAssertGreaterThan(reads.withLock { $0 }, 0)
        let applied = try await document.apply(prepared.edit, id: UUID())
        XCTAssertNotNil(applied)
        let grown = await document.bounds
        let placed = try await document.buildingColumn(origin.column)
        XCTAssertEqual(grown, bounds.union(BlockSelection(origin, origin)))
        XCTAssertEqual(placed?.sections[0]?.state(0, 0, 0).name, "minecraft:chest")
        XCTAssertEqual(placed?.blockEntities.first?.data["Foreign"], foreign)
        XCTAssertEqual(placed?.blockEntities.first?.data["Empty"], .list(type: 8, []))
        XCTAssertEqual(placed?.entities.first?.data["Foreign"], foreign)
        XCTAssertEqual(placed?.entities.first?.data["Empty"], .list(type: 8, []))
        _ = try await document.undo(id: UUID())
        let restored = await document.snapshot()
        let restoredBounds = await document.bounds
        XCTAssertEqual(restored.stateDigest, before.stateDigest)
        XCTAssertEqual(restoredBounds, bounds)
        _ = try await document.redo(id: UUID())
        let redone = try await document.buildingColumn(origin.column)
        XCTAssertEqual(redone?.blockEntities.first?.data["Foreign"], foreign)
        XCTAssertEqual(redone?.entities.first?.data["Empty"], .list(type: 8, []))
        XCTAssertEqual(clipboard.objects, [object])
        XCTAssertEqual(clipboard.entities, [entity])
    }

    func testInvalidInputsStopBeforeStructureGrowthReadsOrWorldHeight() async throws {
        let selection = BlockSelection(origin, origin)
        let object = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest")]))
        let invalid = [
            BlockClipboard(dataVersion: 3955, size: .init(2, 1, 1), palette: [stone], indices: [0, 0], objects: []),
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [stone], indices: [], objects: []),
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [], indices: [0], objects: []),
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [stone, stone], indices: [0], objects: []),
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [stone], indices: [99], objects: []),
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [stone], indices: [0], objects: [object, object]),
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [stone], indices: [0], objects: [], entities: [.string("Invalid entity")]),
            BlockClipboard(dataVersion: 0, size: .init(repeating: 1), palette: [stone], indices: [0], objects: []),
            BlockClipboard(
                dataVersion: 3955, size: .init(repeating: 1), palette: [stone], indices: [0], objects: [],
                entities: [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(2.5), .double(0), .double(0.5)])])]),
        ]
        var edits = invalid.map { RegionEdit(selection: selection, pasting: $0, expandsStructure: true) }
        let replacement = try RegionEdit(
            selection: selection, replacingEntities: RegionEntityReplacement(dataVersion: 3955, roots: [.string("Invalid entity replacement")])
        )
        .expandingStructure()
        edits.append(replacement)
        for (index, edit) in edits.enumerated() {
            for isWorld in [false, true] {
                for prepareOnly in [true, false] {
                    let reads = Mutex(0)
                    let context = ClipboardContext(isWorld: isWorld)
                    let bounds = isWorld ? nil : BlockSelection(.zero, .zero)
                    let document = WorldDocument(world: context.url, bounds: bounds, context: context) { _ in
                        reads.withLock { $0 += 1 }
                        return nil
                    }
                    do {
                        if prepareOnly {
                            _ = try await document.prepareEdit([edit], label: "Invalid clipboard")
                        } else {
                            _ = try await document.edit([edit], label: "Invalid clipboard", id: UUID())
                        }
                        XCTFail("Accepted invalid edit \(index)")
                    } catch { XCTAssertTrue(error is WorldError, error.localizedDescription) }
                    XCTAssertEqual(reads.withLock { $0 }, 0, "Clipboard \(index), world \(isWorld), prepare \(prepareOnly)")
                    XCTAssertEqual(context.heightRequests, 0, "Clipboard \(index), world \(isWorld), prepare \(prepareOnly)")
                    let status = await document.status()
                    let history = await document.history()
                    let afterBounds = await document.bounds
                    XCTAssertEqual(afterBounds, bounds)
                    XCTAssertEqual(status.revision, 0)
                    XCTAssertFalse(status.isDirty)
                    XCTAssertFalse(status.busy)
                    XCTAssertFalse(status.canUndo)
                    XCTAssertTrue(history.entries.isEmpty)
                }
            }
        }
    }
}

private final class ClipboardContext: DocumentContext {
    let isWorld: Bool
    let url = URL(fileURLWithPath: "/in-memory/clipboard-preflight/" + UUID().uuidString)
    private let heights = Mutex(0)
    var structureVersion: Int? { isWorld ? nil : 3955 }
    var heightRequests: Int { heights.withLock { $0 } }
    init(isWorld: Bool) { self.isWorld = isWorld }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? {
        heights.withLock { $0 += 1 }
        return isWorld ? .overworld : nil
    }
}
