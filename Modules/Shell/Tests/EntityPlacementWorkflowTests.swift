import Analysis
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class EntityPlacementWorkflowTests: XCTestCase {
    func testAdditionPreviewCancelApplyAndHistoryKeepOneTarget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(false)
        let source = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(source)
        let original = editing.selectionModel.snapshot
        editing.projections.shown = true
        editing.projections.mode = .sides
        await editing.projections.waitUntilIdle()
        let before = try XCTUnwrap(editing.projections.sheet)
        let position = SIMD3<Double>(20.375, 1.25, 3.625)
        let creation = EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 7, nbt: "{CustomItem:42L}")
        editing.createEntity(creation, at: position)
        await settle(editing)
        let candidate = try XCTUnwrap(editing.sceneEntity)
        XCTAssertEqual(candidate.id, "minecraft:item")
        XCTAssertEqual(candidate.position, position)
        XCTAssertEqual(editing.selectedEntity, source)
        XCTAssertTrue(editing.projections.isEntity)
        let preview = try XCTUnwrap(editing.projections.sheet)
        XCTAssertNotEqual(preview.views.map(\.pixels), before.views.map(\.pixels))
        let unchanged = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertTrue(unchanged?.entities.isEmpty == true)
        editing.cancel()
        await settle(editing)
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        XCTAssertEqual(editing.sceneEntity, source)
        XCTAssertEqual(editing.projections.sheet?.views.map(\.pixels), before.views.map(\.pixels))
        editing.createEntity(creation, at: position)
        await settle(editing)
        let accepted = try XCTUnwrap(editing.sceneEntity)
        let sides = try XCTUnwrap(editing.projections.sheet)
        editing.apply()
        await settle(editing)
        let column = try await editing.document.column(.init(x: 1, z: 0))
        let added = try XCTUnwrap(column?.entities.first)
        XCTAssertEqual(added, accepted)
        XCTAssertEqual(editing.selectedEntity, added)
        XCTAssertEqual(editing.sceneEntity, added)
        XCTAssertEqual(added.data["CustomItem"], .long(42))
        XCTAssertEqual(added.data["Item"]?["count"], .int(7))
        XCTAssertEqual(editing.projections.sheet?.views.map(\.pixels), sides.views.map(\.pixels))
        editing.undo()
        await settle(editing)
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        let undone = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertTrue(undone?.entities.isEmpty == true)
        editing.redo()
        await settle(editing)
        XCTAssertEqual(editing.selectedEntity, added)
        let redone = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertEqual(redone?.entities.first, added)
        for _ in 0..<3 {
            editing.projections.mode = .model
            await editing.projections.waitUntilIdle()
            XCTAssertNotNil(editing.projections.model)
            editing.projections.mode = .sides
            await editing.projections.waitUntilIdle()
            XCTAssertEqual(editing.projections.sheet?.views.map(\.pixels), sides.views.map(\.pixels))
            XCTAssertEqual(editing.projections.sheet?.views.map(\.depths), sides.views.map(\.depths))
        }
        await fixture.session.shutdown()
    }

    func testImmediateAdditionAndRepeatedPasteSelectTheCommittedIdentity() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.clear()
        editing.brushModel.applyImmediately = true
        editing.createEntity(EntityCreation(identifier: "minecraft:cow", nbt: "{CustomCow:7L}"), at: SIMD3(10.25, 1, 2.5))
        await settle(editing)
        let added = try XCTUnwrap(editing.selectedEntity)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(added.position, SIMD3(10.25, 1, 2.5))
        editing.copy()
        await editing.waitForAction()
        for _ in 0..<2 {
            editing.paste(followCursor: false)
            editing.movePreview(to: .init(x: 20, y: 1, z: 2))
            await settle(editing)
            editing.apply()
            await settle(editing)
            let selected = try XCTUnwrap(editing.selectedEntity)
            XCTAssertNotEqual(EntityIdentity(selected.data), EntityIdentity(added.data))
            let column = try await editing.document.column(.init(x: 1, z: 0))
            XCTAssertTrue(column?.entities.contains(selected) == true)
            await editing.refreshStatus()
            XCTAssertEqual(editing.selectedEntity, selected)
            editing.undo()
            await settle(editing)
            XCTAssertEqual(editing.selectedEntity, added)
            editing.redo()
            await settle(editing)
            XCTAssertEqual(editing.selectedEntity, selected)
            editing.select(added)
        }
        let column = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertEqual(column?.entities.count, 2)
        XCTAssertEqual(Set(column?.entities.compactMap { EntityIdentity($0.data) } ?? []).count, 2)
        await fixture.session.shutdown()
    }

    func testGroupedEntityNBTPreviewKeepsTheRegionProjection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(fixture.value.selection(at: .zero))
        let original = editing.selectionModel.snapshot
        editing.projections.shown = true
        editing.projections.mode = .sides
        await settle(editing)
        let before = try XCTUnwrap(editing.projections.sheet)
        let request = try XCTUnwrap(editing.selectionRequest)
        let content = try await editing.document.readSelection(request)
        var entities = content.value.entities ?? []
        guard case .compound(var entity)? = entities.first else { return XCTFail("Missing grouped entity") }
        entity["ProjectionProbe"] = .long(42)
        entities[0] = .compound(entity)
        let text = try SNBT.encode(.compound(["Entities": .list(type: 10, entities)]))
        let prepared = try EntityNBTEdit(original: content.value, request: request, text: text, baseline: nil, remove: false)
        XCTAssertTrue(editing.submit(prepared.proposal, immediately: false))
        await settle(editing)
        XCTAssertNotNil(editing.preview)
        XCTAssertNil(editing.sceneEntity)
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        XCTAssertFalse(editing.projections.isEntity)
        XCTAssertNil(editing.previewFailure)
        XCTAssertTrue(editing.presentedPreview?.edit?.hasChanges == true)
        XCTAssertEqual(editing.projections.sheet?.views.map(\.pixels), before.views.map(\.pixels))
        editing.cancel()
        await settle(editing)
        await fixture.session.shutdown()
    }

    func testIsometricNavigationOmitsEditorOverlaysAndPreservesTheAdditionPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(false)
        let source = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(source)
        await settle(editing)
        let view = IsometricMetalView()
        view.region = IsometricMapRegion(center: SIMD3(2.5, 1.5, 2.5), span: 5, aspect: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let device = try XCTUnwrap(fixture.session.device)
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let frame = try XCTUnwrap(view.sceneFrame(texture: texture))
        XCTAssertTrue(frame.auras.isEmpty)
        XCTAssertNil(frame.selection)
        XCTAssertNil(frame.preview)
        XCTAssertNil(frame.hover)
        XCTAssertEqual(editing.selectedEntity, source)
        editing.createEntity(EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 7), at: SIMD3(3.25, 1.25, 2.5))
        await settle(editing)
        let pending = try XCTUnwrap(editing.presentedPreview)
        let preview = try XCTUnwrap(view.sceneFrame(texture: texture))
        XCTAssertNil(preview.preview)
        XCTAssertNil(preview.selection)
        XCTAssertTrue(preview.auras.isEmpty)
        XCTAssertEqual(editing.presentedPreview?.generation, pending.generation)
        XCTAssertNotNil(editing.preview)
        await fixture.session.shutdown()
    }

    private func settle(_ editing: EditingSession) async {
        await editing.waitForAction()
        await editing.previewWork.wait()
        await editing.selectionModel.information.wait()
        await editing.projections.waitUntilIdle()
    }

    private func pixels(_ frame: DrawableFrame, renderer: MetalRenderer) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
        frame.texture.getBytes(&pixels, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
        return pixels
    }
}
