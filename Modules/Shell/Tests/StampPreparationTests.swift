import Assets
import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Document

@MainActor final class StampPreparationTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private var ray: BlockRay { BlockRay(origin: SIMD3(0.5, 48, 0.5), direction: SIMD3(0, -1, 0)) }
    private var materials: MaterialLibrary {
        MaterialLibrary(
            textures: ["stone", "dirt", "glass"].map { TexturePixels(name: $0, rgba: Array(repeating: 255, count: 1024)) },
            layers: ["stone": 0, "dirt": 1, "glass": 2])
    }
    private func document() -> WorldDocument {
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        let source = DocumentSource(column: column, digest: Data([1]))
        let address = address
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/stamp-preparation")) { $0 == address ? source : nil }
    }
    private func editing(size: Int = 1, entities: [NBT]? = nil, using document: WorldDocument? = nil) -> EditingSession {
        let editing = EditingSession(document: document ?? self.document()) { _ in }
        editing.exportMaterials = materials
        editing.choosePointerTool(.paint)
        editing.setApplyImmediately(true)
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: size), palette: [dirt],
            indices: Array(repeating: 0, count: size * size * size), objects: [], entities: entities)
        editing.placement.beginStamping(StampPlacement(clipboard: clipboard, anchor: .zero, predicate: .any, includeAir: true))
        return editing
    }
    private func prepare(_ editing: EditingSession) async throws -> PreparedDocumentEdit {
        editing.trackPlacement(ray)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        return try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
    }
    func testReadyStampAcceptsExactlyThePreparedCommand() async throws {
        for size in [1, 16] {
            let editing = editing(size: size)
            let prepared = try await prepare(editing)
            editing.stamp(ray)
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1, editing.statusModel.message)
            XCTAssertEqual(history.entries.first?.commandID, prepared.command.identifier)
            let selection = BlockSelection(.init(x: 0, y: 16, z: 0), .init(x: size - 1, y: 16 + size - 1, z: size - 1))
            let value = try await editing.document.readSelection(selection)
            XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)] == dirt })
            XCTAssertNil(editing.preview)
            await editing.finish()
        }
    }
    func testAnotherTargetAndStaleDocumentCannotReuseTheReadyHint() async throws {
        for stale in [false, true] {
            let editing = editing()
            let prepared = try await prepare(editing)
            if stale {
                _ = try await editing.document.fill(BlockSelection(.init(x: 8, y: 0, z: 8), .init(x: 8, y: 0, z: 8)), with: glass, id: UUID())
            }
            let target = BlockPosition(x: stale ? 0 : 2, y: 16, z: 0)
            try editing.stamp(at: target)
            await editing.waitForAction()
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, stale ? 2 : 1)
            XCTAssertNotEqual(history.entries.last?.commandID, prepared.command.identifier)
            let column = try await editing.document.column(address)
            XCTAssertEqual(column?.sections[1]?.state(target.x, 0, 0), dirt)
            if !stale { XCTAssertTrue(column?.sections[1]?.state(0, 0, 0).isAir == true) } else { XCTAssertEqual(column?.sections[0]?.state(8, 0, 8), glass) }
            await editing.finish()
        }
    }
    func testChangingStampContentsOrClipboardInvalidatesTheSameTargetHint() async throws {
        for clipboardChanged in [false, true] {
            let entity = try EntityCreation(identifier: "minecraft:pig").build(at: SIMD3(0.5, 0, 0.5), dataVersion: 3955)
            let editing = editing(entities: [entity])
            let old = try await prepare(editing)
            if clipboardChanged {
                var stamp = try XCTUnwrap(editing.placement.stamp)
                stamp.clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: [])
                editing.placement.stamp = stamp
            } else {
                XCTAssertTrue(editing.placement.setContents(creatures: false))
            }
            XCTAssertNil(editing.placement.hint)
            let next = try await prepare(editing)
            XCTAssertNotEqual(next.command.identifier, old.command.identifier)
            editing.stamp(ray)
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            let current = try await editing.document.column(address)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.first?.commandID, next.command.identifier)
            XCTAssertEqual(current?.sections[1]?.state(0, 0, 0), clipboardChanged ? glass : dirt)
            XCTAssertTrue(current?.entities.isEmpty == true)
            await editing.finish()
        }
    }
    func testChangedSourceRejectsThePreparedStampWithoutMutatingTheDocument() async throws {
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        let epoch = StampSourceEpoch()
        let address = address
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/changed-stamp-source")) {
            $0 == address ? DocumentSource(column: column, digest: await epoch.digest) : nil
        }
        let editing = editing(using: document)
        _ = try await prepare(editing)
        await epoch.change()
        editing.stamp(ray)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let history = await document.history()
        let value = try await document.readSelection(BlockSelection(.init(x: 0, y: 16, z: 0), .init(x: 0, y: 16, z: 0)))
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertTrue(value.palette[Int(value.indices[0])].isAir)
        XCTAssertTrue(editing.statusModel.message.contains("source world changed"), editing.statusModel.message)
        await editing.finish()
    }
    func testRepeatedReadyEntityStampsKeepFreshIdentitiesAndUndoRedo() async throws {
        let entity = try EntityCreation(identifier: "minecraft:pig", nbt: #"{"mod:value":7L}"#).build(at: SIMD3(0.5, 0, 0.5), dataVersion: 3955)
        let editing = editing(entities: [entity])
        var stamp = try XCTUnwrap(editing.placement.stamp)
        stamp.clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [entity])
        editing.placement.stamp = stamp
        var commands: [UUID] = []
        for _ in 0..<2 {
            let prepared = try await prepare(editing)
            commands.append(try XCTUnwrap(prepared.command.identifier))
            editing.stamp(ray)
            await editing.placement.waitForStamping()
            await editing.waitForAction()
        }
        let column = try await editing.document.column(address)
        let entities = try XCTUnwrap(column).entities
        XCTAssertEqual(entities.count, 2)
        XCTAssertEqual(Set(entities.map(\.position)).count, 1)
        XCTAssertEqual(Set(entities.compactMap { EntityIdentity($0.data) }).count, 2)
        XCTAssertTrue(entities.allSatisfy { $0.data["mod:value"] == .long(7) })
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.compactMap(\.commandID), commands)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(address)
        XCTAssertEqual(undone?.entities.count, 1)
        editing.redo()
        await editing.waitForAction()
        let restored = try await editing.document.column(address)
        XCTAssertEqual(restored?.entities, entities)
        await editing.finish()
    }
}

private actor StampSourceEpoch {
    private(set) var digest = Data([1])
    func change() { digest = Data([2]) }
}
