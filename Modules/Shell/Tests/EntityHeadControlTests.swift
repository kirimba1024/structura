import AppKit
import Document
import Editing
import Formats
import Meshing
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class EntityHeadControlTests: XCTestCase {
    func testPiglinAdmiringItemDisablesHeadCommandsAndZeroCountKeepsThemAvailable() async throws {
        for count: Int32 in [1, 0] {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:piglin")
            defer { fixture.remove() }
            var value = fixture.value
            value.entities = value.entities?.map { node in
                guard case .compound(var fields) = node else { return node }
                fields["HandItems"] = .list(type: 10, [.compound([:]), .compound(["id": .string("minecraft:gold_ingot"), "count": .int(count)])])
                fields["Rotation"] = .list(type: 6, [.double(0), .double(12.5)])
                return .compound(fields)
            }
            try StructureFormat.write(value, to: fixture.file)
            let bytes = try Data(contentsOf: fixture.file)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            editing.setApplyImmediately(false)
            let column = try await editing.document.column(.init(x: 0, z: 0))
            let source = try XCTUnwrap(column?.entities.first)
            editing.select(source)
            await editing.waitForSelection()
            session.startSelecting()
            XCTAssertEqual(session.entityTransform.supportsPitch(in: session), count == 0)
            XCTAssertEqual(session.entityTransform.lookOrigin(in: session) != nil, count == 0)
            let hints = try await compactHints(session)
            XCTAssertEqual(hints.contains { $0.hasPrefix("Head tilt") }, count == 0)
            if count > 0 {
                XCTAssertTrue(session.entityTransform.headTiltUnavailableReason(in: session).contains("native"))
                var pose = EntityPose(source)
                pose.pitch = 30
                session.entityTransform.update(pose, in: session)
                XCTAssertNil(editing.preview)
                XCTAssertNotNil(editing.statusModel.actionError)
            }
            XCTAssertEqual(editing.selectedEntity?.data, source.data)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertFalse(editing.hasUnsavedChanges)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
        }
    }

    func testCeilingShulkerLookUsesItsMountingBasisAndOneUndo() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:shulker")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = value.entities?.map { node in
            guard case .compound(var fields) = node else { return node }
            fields["AttachFace"] = .byte(1)
            fields["Peek"] = .byte(65)
            fields["Rotation"] = .list(type: 6, [.double(0), .double(0)])
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        editing.select(source)
        await editing.waitForSelection()
        let origin = try XCTUnwrap(session.entityTransform.lookOrigin(in: session))
        session.entityTransform.look(at: origin + SIMD3(0, 1, 3), in: session)
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.preview?.displayedEntity)
        let pose = EntityPose(preview)
        XCTAssertEqual(abs(pose.yaw), 180, accuracy: 0.0001)
        XCTAssertEqual(pose.pitch, atan2(1.0, 3) * 180 / Double.pi, accuracy: 0.0001)
        XCTAssertEqual(preview.data["AttachFace"], source.data["AttachFace"])
        XCTAssertEqual(preview.data["CustomCow"], source.data["CustomCow"])
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, source)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testPassengerShulkerLookKeepsVehicleAndOneUndoWithoutWritingTheSource() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:shulker")
        defer { fixture.remove() }
        var value = fixture.value
        guard case .compound(var child) = try XCTUnwrap(value.entities?.first) else { return XCTFail("Expected a saved Shulker") }
        child["AttachFace"] = .byte(1)
        child["Peek"] = .byte(65)
        child["CustomName"] = .string("Dinnerbone")
        child["Rotation"] = .list(type: 6, [.double(-61), .double(12)])
        value.entities = [
            .compound([
                "id": .string("minecraft:horse"), "Pos": try XCTUnwrap(child["Pos"]),
                "Rotation": .list(type: 6, [.double(25), .double(0)]), "Passengers": .list(type: 10, [.compound(child)]),
            ])
        ]
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:shulker" })
        XCTAssertEqual(source.vehicle, WorldEntity.Vehicle(id: "minecraft:horse", yaw: 25))
        editing.select(source)
        await editing.waitForSelection()
        let origin = try XCTUnwrap(session.entityTransform.lookOrigin(in: session))
        session.entityTransform.look(at: origin + SIMD3(1, 1, 3), in: session)
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.preview?.displayedEntity)
        XCTAssertEqual(preview.vehicle, source.vehicle)
        XCTAssertEqual(preview.data["CustomCow"], source.data["CustomCow"])
        XCTAssertEqual(preview.data["AttachFace"], source.data["AttachFace"])
        XCTAssertNotEqual(preview.data["Rotation"], source.data["Rotation"])
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, source)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testSavedDeathLookUsesTheFallenPivotAndOneUndoWithoutWritingTheSource() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:cow")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = value.entities?.map { node in
            guard case .compound(var fields) = node else { return node }
            fields["DeathTime"] = .short(4)
            fields["CustomName"] = .string("Dinnerbone")
            fields["Rotation"] = .list(type: 6, [.double(-61), .double(12)])
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        editing.select(source)
        await editing.waitForSelection()
        let origin = try XCTUnwrap(session.entityTransform.lookOrigin(in: session))
        XCTAssertLessThan(origin.y, source.position.y + 1.2)
        session.entityTransform.look(at: origin + SIMD3(1, 0, 4), in: session)
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.preview?.displayedEntity)
        XCTAssertEqual(preview.data["DeathTime"], .short(4))
        XCTAssertEqual(preview.data["CustomCow"], source.data["CustomCow"])
        XCTAssertNotEqual(preview.data["Rotation"], source.data["Rotation"])
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, source)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testDragonCannotExposeOrAcceptAHeadGestureButBodyFacingKeepsOneUndo() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:ender_dragon")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        editing.select(source)
        await editing.waitForSelection()
        session.startSelecting()
        XCTAssertFalse(session.entityTransform.supportsPitch(in: session))
        XCTAssertNil(session.entityTransform.lookOrigin(in: session))
        XCTAssertTrue(session.entityTransform.headTiltUnavailableReason(in: session).contains("flight history"))
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        viewport.layoutSubtreeIfNeeded()
        let camera = CameraSnapshot(
            position: source.position + SIMD3(20, 20, -30), forward: simd_normalize(SIMD3<Float>(-20, -20, 30)), aspect: 10 / 7, inputAt: nil,
            orthographicSpan: 40)
        viewport.updateGizmo(camera: camera)
        XCTAssertNotNil(viewport.gizmo.projection)
        XCTAssertNil(viewport.gizmo.projection?.look)
        let hints = try await compactHints(session)
        XCTAssertFalse(hints.contains { $0.hasPrefix("Head tilt") || $0.hasPrefix("Look at camera") })
        var pose = EntityPose(source)
        pose.pitch = 30
        session.entityTransform.update(pose, in: session)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.actionError?.contains("flight history") == true)
        let untouched = await editing.document.history()
        XCTAssertTrue(untouched.entries.isEmpty)
        pose.pitch = EntityPose(source).pitch
        pose.yaw = 45
        session.entityTransform.update(pose, in: session)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.data["CustomCow"], .long(42))
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity?.yaw, 45)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, source)
        await session.shutdown()
    }

    func testNativeLimitsCancelAndApplyKeepDoubleAnglesForeignFieldsAndTheSourceFile() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:camel")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = value.entities?.map { node in
            guard case .compound(var fields) = node else { return node }
            fields["Rotation"] = .list(type: 6, [.double(17.25), .double(0)])
            fields["ForeignEmpty"] = .list(type: 4, [])
            fields["LastPoseTick"] = .long(-10)
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        editing.select(source)
        await editing.waitForSelection()
        let originalOrigin = try XCTUnwrap(session.entityTransform.lookOrigin(in: session))
        for cancel in [true, false] {
            var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
            pose.position.x += 0.25
            pose.pitch = 90
            session.entityTransform.update(pose, in: session)
            await editing.previewWork.wait()
            let preview = try XCTUnwrap(editing.preview?.displayedEntity)
            XCTAssertEqual(preview.data["Rotation"]?.items.map(\.tag), [6, 6])
            XCTAssertEqual(preview.data["Rotation"]?.items.last?.number, 45)
            XCTAssertEqual(preview.data["ForeignEmpty"], .list(type: 4, []))
            XCTAssertEqual(preview.data["CustomCow"], .long(42))
            if cancel {
                editing.cancel()
                await editing.previewWork.wait()
                XCTAssertEqual(session.entityTransform.pose(in: session), EntityPose(source))
                XCTAssertEqual(session.entityTransform.lookOrigin(in: session), originalOrigin)
                let history = await editing.document.history()
                XCTAssertTrue(history.entries.isEmpty)
            } else {
                editing.apply()
                await editing.waitForAction()
                XCTAssertEqual(editing.selectedEntity?.data["Rotation"]?.items.last?.number, 45)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                editing.undo()
                await editing.waitForAction()
                XCTAssertEqual(editing.selectedEntity, source)
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testANewCreatureHasTheSameHeadCapabilityAfterPlacementAndCancel() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        editing.setApplyImmediately(true)
        editing.createEntity(EntityCreation(identifier: "minecraft:cow", nbt: "{Rotation:[0.0d,0.0d],Foreign:73L}"), at: SIMD3(9.25, 1, 3.625))
        await editing.waitForAction()
        await editing.previewWork.wait()
        let created = try XCTUnwrap(editing.selectedEntity)
        XCTAssertEqual(created.data["Foreign"], .long(73))
        XCTAssertTrue(session.entityTransform.supportsPitch(in: session))
        let hints = try await compactHints(session)
        XCTAssertTrue(hints.contains { $0.hasPrefix("Head tilt") })
        editing.setApplyImmediately(false)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.pitch = 17.5
        session.entityTransform.update(pose, in: session)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.data["Rotation"]?.items.last?.number, 17.5)
        XCTAssertEqual(editing.preview?.displayedEntity?.data["Foreign"], .long(73))
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertEqual(session.entityTransform.pose(in: session), EntityPose(created))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await session.shutdown()
    }

    private func compactHints(_ session: DocumentSession) async throws -> [String] {
        let host = NSHostingView(rootView: EntityTransformPanel(session: session, compact: true).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 304, height: 180)
        await waitForLayout(host)
        func collect(_ view: NSView) -> [String] {
            if let target = view as? HoverHintTarget { return target.accessibilityHelp().map { [$0] } ?? [] }
            return view.subviews.flatMap(collect)
        }
        return collect(host)
    }
}
