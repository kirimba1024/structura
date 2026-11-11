import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Document

final class DocumentContextTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    private func source(version: Int = 3955) -> DocumentSource {
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: version,
            sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
        return DocumentSource(column: column, digest: Data([1]))
    }

    func testWorldRulesApplyWithoutGrantingSaveAccess() async throws {
        let source = source()
        let context = MemoryDocumentContext(isWorld: true, height: WorldHeight(minimum: 0, height: 16))
        let document = WorldDocument(world: context.url, context: context) { _ in source }
        let outside = BlockPosition(x: 0, y: 16, z: 0)
        do {
            _ = try await document.fill(BlockSelection(outside, outside), with: stone, id: UUID())
            XCTFail("A document without a writer bypassed the dimension height")
        } catch { XCTAssertTrue(error.localizedDescription.contains("height range")) }
        _ = try await document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
        let current = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(current?.sections[0]?.state(0, 0, 0), .air)
        do {
            _ = try await document.save()
            XCTFail("A read context granted Save access")
        } catch {}
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.sections[0]?.state(0, 0, 0), stone)
    }

    func testUnsupportedWorldVersionCannotBypassValidationWithoutAWriter() async throws {
        let source = source(version: 3956)
        let context = MemoryDocumentContext(isWorld: true, height: .overworld)
        let document = WorldDocument(world: context.url, context: context) { _ in source }
        do {
            _ = try await document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
            XCTFail("Edited an unsupported world version")
        } catch { XCTAssertTrue(error.localizedDescription.contains("read-only")) }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
    }

    func testAnUnsavedStructureCanGrowUsingItsContext() async throws {
        let source = source()
        let context = MemoryDocumentContext(isWorld: false, structureVersion: 3955)
        let document = WorldDocument(world: context.url, bounds: BlockSelection(.zero, .zero), context: context) { address in
            address == source.column.address ? source : nil
        }
        let point = BlockPosition(x: 16, y: 0, z: 0)
        let extent = BlockSelection(.zero, point)
        _ = try await document.growStructure(to: extent, id: UUID())
        _ = try await document.fill(BlockSelection(point, point), with: stone, id: UUID())
        let column = try await document.buildingColumn(point.column)
        let bounds = await document.bounds
        XCTAssertEqual(bounds, extent)
        XCTAssertEqual(column?.sections[0]?.state(0, 0, 0), stone)
        let writer = await document.persistence
        XCTAssertNil(writer)
    }

    func testUnverifiedStandaloneStructuresPrepareApplyUndoAndRedoCellAndPaletteFills() async throws {
        for version in [3465, 3839, 3953] {
            for (identifier, whole) in [("chest", false), ("oak_sign", false), ("barrel", true), ("player_head", true)] {
                let source = source(version: version)
                let context = MemoryDocumentContext(isWorld: false, structureVersion: version)
                let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
                let document = WorldDocument(world: context.url, bounds: bounds, context: context) { address in
                    address == source.column.address ? source : nil
                }
                let state = try BlockCatalog.resolve(identifier)
                let selection = whole ? bounds : BlockSelection(.zero, .zero)
                let edit = RegionEdit(selection: selection, state: state, cells: whole ? nil : [.zero])
                let edits = try EditProposal.edit(edit, brush: !whole).validatedEdits()
                let prepared = try await document.prepareEdit(edits, label: whole ? "Fill" : "Paint", context: [source.column.address])
                let preview = try XCTUnwrap(prepared.after[source.column.address])
                XCTAssertEqual(preview.sections[0]?.state(0, 0, 0), state)
                XCTAssertEqual(preview.dataVersion, version)
                XCTAssertTrue(preview.blockEntities.isEmpty)
                XCTAssertEqual(prepared.edit.command.changedBlocks, whole ? 4096 : 1)
                let before = await document.status()
                XCTAssertFalse(before.isDirty)
                XCTAssertFalse(before.canUndo)
                _ = try await document.apply(prepared.edit, id: UUID())
                let applied = try await document.column(source.column.address)
                let history = await document.history()
                XCTAssertEqual(applied?.sections, preview.sections)
                XCTAssertEqual(applied?.blockEntities, [])
                XCTAssertEqual(history.entries.count, 1)
                _ = try await document.undo(id: UUID())
                let restored = try await document.column(source.column.address)
                XCTAssertEqual(restored?.sections, source.column.sections)
                _ = try await document.redo(id: UUID())
                let redone = try await document.column(source.column.address)
                XCTAssertEqual(redone?.sections, preview.sections)
                XCTAssertTrue(source.column.blockEntities.isEmpty)
                XCTAssertEqual(source.column.sections[0]?.state(0, 0, 0), stone)
            }
        }
    }

    func testUnverifiedWorldAndUnknownContextsStillRefuseBlockDataWithoutAWriter() async throws {
        for version in [3465, 3839, 3953] {
            for hasWorldContext in [true, false] {
                let source = source(version: version)
                let context = MemoryDocumentContext(isWorld: true, height: WorldHeight(minimum: 0, height: 16))
                let document = WorldDocument(world: context.url, context: hasWorldContext ? context : nil) { _ in source }
                let second = BlockPosition(x: 1, y: 0, z: 0)
                let edits = [
                    RegionEdit(selection: BlockSelection(.zero, .zero), state: .air),
                    RegionEdit(selection: BlockSelection(second, second), state: try BlockCatalog.resolve("chest")),
                ]
                do {
                    _ = try await document.prepareEdit(edits, label: "Refused block data")
                    XCTFail("Unverified world or unknown context bypassed block data validation")
                } catch { XCTAssertTrue(error.localizedDescription.contains("not verified"), error.localizedDescription) }
                let status = await document.status()
                let current = try await document.column(source.column.address)
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                XCTAssertEqual(current?.sections, source.column.sections)
                XCTAssertTrue(current?.blockEntities.isEmpty == true)
                let writer = await document.persistence
                XCTAssertNil(writer)
            }
        }
    }
}

private struct MemoryDocumentContext: DocumentContext {
    let isWorld: Bool
    var structureVersion: Int? = nil
    var height: WorldHeight? = nil
    var url: URL { URL(fileURLWithPath: "/in-memory/context") }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: height ?? .overworld) }
    func editingHeight() throws -> WorldHeight? { height }
}
