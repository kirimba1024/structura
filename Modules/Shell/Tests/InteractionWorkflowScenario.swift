import Concurrency
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class InteractionWorkflowScenario {
    struct Pick {
        let selection: BlockSelection?
        let entity: WorldEntity?
    }
    struct Drag {
        let candidate: WorldEntity?
        let preview: EditProposal?
        let before: DocumentStatus
        let after: DocumentStatus
    }
    enum DragAction: String, CaseIterable {
        case cancel, apply, immediate
    }

    let fixture: EditorFeedbackFixture
    let editing: EditingSession
    let data: Data
    private let original: [WorldEntity]

    init(mode: DiagnosticMode = .normal) async throws {
        fixture = try EditorFeedbackFixture(mode: mode)
        await fixture.open()
        editing = try XCTUnwrap(fixture.session.editing, fixture.session.details)
        original = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        data =
            try NBTWriter.encode(StructureFormat.root(fixture.value, spongeVersion: nil))
            + (try XCTUnwrap(editing.exportMaterials).fingerprint)
        await editing.projections.waitUntilIdle()
    }

    func pick(count: Int) async -> [Pick] {
        var result: [Pick] = []
        for index in 0..<count {
            editing.pick(ray(index % 2 == 0 ? 2.1 : 10.5), extending: false)
            await editing.waitForSelection()
            result.append(Pick(selection: editing.selection, entity: editing.selectedEntity))
        }
        return result
    }

    func verifyPicks(_ picks: [Pick], count: Int) async throws {
        XCTAssertEqual(picks.count, count)
        for (index, pick) in picks.enumerated() {
            let point = BlockPosition(x: index % 2 == 0 ? 2 : 10, y: index % 2 == 0 ? 1 : 0, z: 2)
            XCTAssertEqual(pick.selection, BlockSelection(point, point))
            XCTAssertEqual(pick.entity, index % 2 == 0 ? original[0] : nil)
        }
        let status = await editing.document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.canUndo)
        try await verifyOriginal()
    }

    func drag(_ action: DragAction) async throws -> Drag {
        editing.brushModel.applyImmediately = action == .immediate
        let before = await editing.document.status()
        let session = fixture.session
        session.entityDrag.begin(ray(2.1), editing: editing, session: session)
        for index in 0..<64 { session.entityDrag.move(ray(4 + Double(index) / 4)) }
        session.entityDrag.move(ray(20.375))
        session.entityDrag.release()
        session.entityDrag.move(ray(25.5))
        await session.entityDrag.waitUntilIdle()
        await editing.waitForAction()
        let candidate = session.entityTransform.candidate
        let preview = editing.preview
        if action == .cancel {
            guard session.cancelGhost() else { throw WorldError.invalid("The entity drag has no preview to cancel") }
        } else if action == .apply {
            editing.apply()
            await editing.waitForAction()
        }
        return Drag(candidate: candidate, preview: preview, before: before, after: await editing.document.status())
    }

    func verifyDrag(_ result: Drag, action: DragAction) async throws {
        let movedEntities = try await editing.document.column(.init(x: 1, z: 0))?.entities ?? []
        XCTAssertEqual(result.before.canUndo, false)
        if action == .immediate {
            XCTAssertNil(result.preview)
        } else {
            XCTAssertNotNil(result.preview)
            XCTAssertEqual(result.candidate?.position, SIMD3(20.375, 1, 2.5))
        }
        XCTAssertNil(editing.preview)
        if action == .cancel {
            XCTAssertEqual(result.after.revision, result.before.revision)
            XCTAssertFalse(result.after.canUndo)
            XCTAssertTrue(movedEntities.isEmpty)
            XCTAssertNil(fixture.session.entityTransform.candidate)
            try await verifyOriginal()
        } else {
            XCTAssertEqual(result.after.revision, result.before.revision + 1)
            XCTAssertTrue(result.after.canUndo)
            XCTAssertEqual(movedEntities.count, 1)
            let moved = try XCTUnwrap(movedEntities.first)
            guard case .compound(var fields) = original[0].data else { return XCTFail("Expected entity compound") }
            fields["Pos"] = .list(type: 6, [.double(20.375), .double(1), .double(2.5)])
            fields["Rotation"] = .list(type: 5, [.float(0), .float(0)])
            XCTAssertEqual(moved.data, .compound(fields))
            let source = try await editing.document.column(.init(x: 0, z: 0))
            XCTAssertEqual(source?.entities, [original[1]])
        }
    }

    func resetDrag(_ action: DragAction) async throws {
        if action != .cancel {
            editing.undo()
            await editing.waitForAction()
            let status = await editing.document.status()
            XCTAssertFalse(status.canUndo)
            XCTAssertTrue(status.canRedo)
            try await verifyOriginal()
        }
        fixture.session.entityTransform.reset()
        await settle()
    }

    private func verifyOriginal() async throws {
        let source = try await editing.document.column(.init(x: 0, z: 0))
        let destination = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertEqual(source?.entities, original)
        XCTAssertTrue(destination?.entities.isEmpty == true)
        let value = try await editing.document.readSelection(fixture.value.selection(at: .zero))
        for y in 0..<8 {
            for z in 0..<8 {
                for x in 0..<32 {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(value.state(point), fixture.value.state(point))
                }
            }
        }
        XCTAssertEqual(value.objects, fixture.value.objects)
    }

    private func ray(_ x: Double) -> BlockRay {
        var ray = fixture.ray(x)
        ray.visible = fixture.session.sceneFilter
        if let shapes = fixture.session.entityShapes { ray.entityShape = { try await shapes.shape($0) } }
        return ray
    }

    func settle() async {
        await editing.projections.waitUntilIdle()
        await editing.selectionModel.information.wait()
        await editing.previewWork.wait()
    }

    func finish() async {
        await fixture.session.shutdown()
        fixture.remove()
    }
}
