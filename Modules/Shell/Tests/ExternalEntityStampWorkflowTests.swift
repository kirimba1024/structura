import Editing
import Formats
import Foundation
import Rendering
import Synchronization
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class ExternalEntityStampWorkflowTests: XCTestCase {
    func testPasteFilePlacesAnOutsideRootAcrossTheSeamInPreviewAndImmediateModes() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
            defer { fixture.remove() }
            let input = fixture.root.appendingPathComponent("outside.nbt")
            try StructureFormat.write(clipboard(), to: input)
            let inputBytes = try Data(contentsOf: input)
            await fixture.open()
            let session = fixture.session
            session.setApplyImmediately(immediate)
            let editing = try XCTUnwrap(session.editing)
            session.pasteStructure(from: input)
            await editing.settleCurrentAction()
            XCTAssertTrue(editing.canPaintStructure, editing.statusModel.fileMessage)
            try editing.stamp(at: .init(x: 16, y: 1, z: 1))
            await editing.waitForAction()
            await editing.previewWork.wait()
            if !immediate {
                let ready = try XCTUnwrap(editing.presentedPreview?.render, editing.previewDetail)
                let render = try XCTUnwrap(session.renderer?.resolvePreview(ready))
                XCTAssertFalse(render.entities.isEmpty)
                XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
                editing.apply()
                await editing.waitForAction()
            }
            let column = try await editing.document.column(.init(x: 0, z: 0))
            let pig = try XCTUnwrap(column?.entities.first { $0.data["id"]?.text == "minecraft:pig" })
            XCTAssertEqual(pig.position, SIMD3(15.75, 1.5, 1.5))
            XCTAssertEqual(pig.data["Foreign"], .long(42))
            XCTAssertNotEqual(EntityIdentity(pig.data), EntityIdentity(try XCTUnwrap(clipboard().entities?.first)))
            editing.save()
            await editing.settleCurrentAction()
            let saved = try StructureSource(file: fixture.file)
            let root = try XCTUnwrap(saved.clipboard.entities?.first { $0["id"]?.text == "minecraft:pig" })
            XCTAssertEqual(try EntityTree.position(root) + saved.bounds.lower.vector, pig.position)
            XCTAssertEqual(EntityIdentity(root), EntityIdentity(pig.data))
            XCTAssertEqual(try Data(contentsOf: input), inputBytes)
            await session.shutdown()
        }
    }

    func testStampIncludesAnOutsideEntityAndGrowsOnlyAtApplyThroughSaveUndoRedo() async throws {
        for format in ["nbt", "schem", "litematic"] {
            let (directory, source, document) = try fixture(format: format)
            defer { try? FileManager.default.removeItem(at: directory) }
            let value = clipboard()
            let stamp = StampPlacement(clipboard: value, anchor: .zero, predicate: .any, includeAir: true)
            let edit = try stamp.edit(at: BlockPosition.zero, blocks: true, creatures: true)
            let prepared = try await document.prepareEdit([edit], label: "Paste", context: [.init(x: -1, z: 0), .init(x: 0, z: 0)])
            XCTAssertEqual(prepared.edit.command.selection, source.bounds)
            let beforeApply = await document.bounds
            XCTAssertEqual(beforeApply, source.bounds)
            XCTAssertEqual(prepared.after[.init(x: -1, z: 0)]?.entities.count, 1)
            _ = try await document.apply(prepared.edit, id: UUID())
            let grown = source.bounds.union(BlockSelection(.init(x: -1, y: 0, z: 0), .init(x: -1, y: 0, z: 0)))
            let afterApply = await document.bounds
            XCTAssertEqual(afterApply, grown)
            for step in ["save", "undo", "redo"] {
                if step == "undo" { _ = try await document.undo(id: UUID()) }
                if step == "redo" { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let reopened = try StructureSource(file: source.file)
                XCTAssertEqual(reopened.bounds, step == "undo" ? source.bounds : grown)
                XCTAssertEqual(reopened.clipboard.entities?.count ?? 0, step == "undo" ? 0 : 1)
                if step != "undo" {
                    let root = try XCTUnwrap(reopened.clipboard.entities?.first)
                    XCTAssertEqual(try EntityTree.position(root) + reopened.bounds.lower.vector, SIMD3(-0.25, 0.5, 0.5))
                    XCTAssertEqual(root["Foreign"], .long(42))
                }
                let roots = reopened.clipboard.entities ?? []
                XCTAssertEqual(roots.count, step == "undo" ? 0 : 1)
                if let root = roots.first {
                    XCTAssertEqual(try EntityTree.position(root) + reopened.bounds.lower.vector, SIMD3(-0.25, 0.5, 0.5))
                    XCTAssertNotEqual(EntityIdentity(root), EntityIdentity(value.entities![0]))
                }
                XCTAssertEqual(reopened.clipboard.state(.zero - reopened.bounds.lower)?.name, step == "undo" ? "minecraft:air" : "minecraft:stone")
            }
        }
    }

    func testBlocksOnlyStampDoesNotReadAnOutsideEntityColumn() async throws {
        let reads = Mutex(Set<ColumnAddress>())
        let (directory, source, document) = try fixture(format: "nbt", didRead: { address in reads.withLock { _ = $0.insert(address) } })
        defer { try? FileManager.default.removeItem(at: directory) }
        let stamp = StampPlacement(clipboard: clipboard(), anchor: .zero, predicate: .any, includeAir: true)
        let edit = try stamp.edit(at: BlockPosition.zero, blocks: true, creatures: false)
        _ = try await document.edit([edit], label: "Paste blocks", id: UUID())
        _ = try await document.save()
        XCTAssertFalse(reads.withLock { $0.contains(.init(x: -1, z: 0)) })
        let reopened = try StructureSource(file: source.file)
        XCTAssertEqual(reopened.bounds, source.bounds)
        XCTAssertTrue(reopened.clipboard.entities?.isEmpty != false)
        XCTAssertEqual(reopened.clipboard.state(.zero)?.name, "minecraft:stone")
    }

    private func clipboard() -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [],
            entities: [
                .compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 7]),
                    "Pos": .list(type: 6, [.double(-0.25), .double(0.5), .double(0.5)]), "Foreign": .long(42),
                ])
            ])
    }

    private func fixture(format: String, didRead: @escaping @Sendable (ColumnAddress) -> Void = { _ in }) throws -> (URL, StructureSource, WorldDocument) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("structure." + format)
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { address in
            didRead(address)
            return try backing.source(address)
        }
        return (directory, source, document)
    }
}
