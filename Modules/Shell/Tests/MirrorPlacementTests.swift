import Assets
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document

@MainActor final class MirrorPlacementTests: XCTestCase {
    func testMirroredMinecartStampKeepsItsReadyModelAtTheSameSurfaceWithoutPointerInput() async throws {
        let recorder = MirrorPreviewRecorder()
        let editing = editor(recorder: recorder)
        editing.exportMaterials = try await Task.detached { try TestResources.java1211Materials() }.value
        let value = try entityClipboard()
        try editing.placeIndividual(value, stamping: true)
        let point = SIMD3<Double>(2.375, 1, 3.625)
        let ray = BlockRay(origin: SIMD3(point.x, 12, point.z), direction: SIMD3(0, -1, 0))
        editing.trackPlacement(ray)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.sceneEntity?.position, point)
        let initialClears = await recorder.clears
        for axis in BlockAxis.allCases {
            editing.mirrorAxis = axis
            for _ in 0..<2 {
                editing.transform(mirror: true)
                await editing.waitForAction()
                await editing.previewWork.wait()
                XCTAssertNotNil(editing.placement.hint)
                XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
                XCTAssertEqual(editing.sceneEntity?.position, point)
                XCTAssertEqual(editing.sceneEntity?.data["mod:value"], .long(42))
                XCTAssertNil(editing.previewFailure)
                XCTAssertNil(editing.statusModel.actionError)
                let vertices = await recorder.vertices
                let clears = await recorder.clears
                XCTAssertGreaterThan(vertices, 0)
                XCTAssertEqual(clears, initialClears)
            }
        }
        let restored = try XCTUnwrap(editing.placement.stamp?.clipboard.entities?.first)
        XCTAssertEqual(try EntityTree.position(restored), try EntityTree.position(try XCTUnwrap(value.entities?.first)))
        XCTAssertEqual(restored["UUID"], value.entities?.first?["UUID"])
        XCTAssertEqual(try XCTUnwrap(restored["Rotation"]?.items.first?.number), 0, accuracy: 0.001)
        let untouched = await editing.document.history()
        XCTAssertTrue(untouched.entries.isEmpty)
        editing.setApplyImmediately(true)
        editing.stamp(ray)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let placed = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(placed?.entities.count, 1)
        XCTAssertEqual(placed?.entities.first?.position, point)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertTrue(undone?.entities.isEmpty == true)
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(redone?.entities, placed?.entities)
        await editing.finish()
    }

    func testEntityPlacementMirrorsAndRotationsKeepItsFractionalPositionInsideTheSelection() async throws {
        let editing = editor()
        let value = try entityClipboard()
        let point = SIMD3<Double>(2, 1, 3.625)
        try editing.placeIndividual(value)
        XCTAssertTrue(editing.moveEntityPreview(to: point))
        for following in [false, true] {
            editing.placement.followsCursor = following
            for axis in BlockAxis.allCases {
                editing.mirrorAxis = axis
                for _ in 0..<2 {
                    editing.transform(mirror: true)
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                    let plan = try XCTUnwrap(editing.preview?.placement)
                    XCTAssertEqual(plan.position, point)
                    XCTAssertTrue(plan.selection.contains(try BlockPosition.containing(plan.position)))
                    XCTAssertEqual(editing.placement.followsCursor, following)
                    XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
                    XCTAssertNil(editing.previewFailure)
                    XCTAssertNil(editing.statusModel.actionError)
                }
            }
            editing.transformAxis = .y
            for _ in 0..<4 {
                editing.transform(mirror: false)
                await editing.waitForAction()
                await editing.previewWork.wait()
                XCTAssertEqual(editing.preview?.placement?.position, point)
                XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
                XCTAssertNil(editing.previewFailure)
            }
        }
        let untouched = await editing.document.history()
        XCTAssertTrue(untouched.entries.isEmpty)
        await editing.finish()
    }

    func testRejectedMirrorKeepsTheReadyStampAndNewClipboardRejectsALateTransform() async throws {
        let editing = editor()
        let sign = BlockState(name: "minecraft:oak_sign", properties: ["rotation": "0", "waterlogged": "false"])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [sign], indices: [0], objects: [])
        editing.retainClipboard(value)
        editing.paste(stamping: true)
        editing.trackPlacement(BlockRay(origin: SIMD3(2.5, 12, 3.5), direction: SIMD3(0, -1, 0)))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        let previous = try XCTUnwrap(editing.presentedPreview?.edit)
        editing.mirrorAxis = .y
        editing.transform(mirror: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.statusModel.actionError)
        XCTAssertNotNil(editing.placement.hint)
        XCTAssertEqual(editing.presentedPreview?.edit?.command.identifier, previous.command.identifier)
        XCTAssertEqual(editing.placement.stamp?.clipboard.palette, [sign])
        editing.mirrorAxis = .x
        editing.transform(mirror: true)
        let replacement = try entityClipboard()
        editing.retainClipboard(replacement)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.clipboard?.entities, replacement.entities)
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(editing.placement.stamp?.clipboard.palette, [sign])
        XCTAssertEqual(editing.presentedPreview?.edit?.command.identifier, previous.command.identifier)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    private func editor(recorder: MirrorPreviewRecorder = MirrorPreviewRecorder()) -> EditingSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/mirror-preview")) { address in
            guard address == ColumnAddress(x: 0, z: 0) else { return nil }
            var indices = [UInt16](repeating: 0, count: 4096)
            for index in 0..<256 { indices[index] = 1 }
            let column = ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0,
                fingerprint: 0)
            return DocumentSource(column: column, digest: Data([1]))
        }
        return EditingSession(
            document: document,
            showPreview: {
                await recorder.show($0)
                return nil
            }
        ) { _ in }
    }

    private func entityClipboard() throws -> BlockClipboard {
        let entity = try EntityCreation(identifier: "minecraft:minecart", nbt: "{\"mod:value\":42L,Rotation:[0.0f,0.0f]}").build(
            at: SIMD3(0.5, 0, 0.5), dataVersion: 3955)
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [entity],
            entityScope: .entity)
    }
}

private actor MirrorPreviewRecorder {
    private(set) var vertices = 0
    private(set) var clears = 0
    func show(_ geometry: PreviewGeometry?) {
        vertices = geometry?.vertices.count ?? 0
        if geometry == nil { clears += 1 }
    }
}
