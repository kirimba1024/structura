import AppKit
import Document
import Editing
import Formats
import Meshing
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EntityAttachmentWorkflowTests: XCTestCase {
    func testFrameUsesFacingAndItemRollThroughMoveApplyUndoAndANarrowPanel() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("frame.nbt")
        let node = NBT.compound([
            "id": .string("minecraft:item_frame"), "UUID": .ints([1, 2, 3, 4]), "Facing": .byte(5), "ItemRotation": .byte(2),
            "TileX": .int(2), "TileY": .int(3), "TileZ": .int(2), "leash": .ints([6, 0, 6]), "Foreign": .list(type: 4, []),
            "Rotation": .list(type: 5, [.float(42), .float(17)]), "Pos": .list(type: 6, [.double(2.03125), .double(3.5), .double(2.5)]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(8, 8, 8), palette: [.air], indices: Array(repeating: 0, count: 512), objects: [], entities: [node])
        try StructureFormat.write(value, to: file)
        let bytes = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", directory.appendingPathComponent("drafts").path]))
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        session.open(file, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let entity = try XCTUnwrap(column?.entities.first)
        editing.select(entity)
        editing.setApplyImmediately(false)
        session.entityTransform.activate(.rotate, in: session)
        session.entityTransform.turn(.x, quarters: 1, in: session)
        let turned = try XCTUnwrap(editing.preview?.displayedEntity)
        XCTAssertEqual(turned.data["Facing"], .byte(5))
        XCTAssertEqual(turned.data["ItemRotation"], .byte(4))
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position += SIMD3(0.75, 0.25, -0.6)
        session.entityTransform.update(pose, in: session)
        let moved = try XCTUnwrap(editing.preview?.displayedEntity)
        XCTAssertEqual(moved.data["ItemRotation"], turned.data["ItemRotation"])
        XCTAssertEqual(moved.data["leash"], node["leash"])
        XCTAssertEqual(moved.data["Foreign"], node["Foreign"])
        XCTAssertEqual(try ObjectAnchors.ownPosition(in: moved.data), .init(x: 3, y: 3, z: 1))
        let panel = NSHostingView(rootView: EntityTransformPanel(session: session).frame(width: 248))
        panel.frame = CGRect(origin: .zero, size: panel.fittingSize)
        XCTAssertLessThanOrEqual(panel.frame.width, 248)
        let bitmap = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
        panel.cacheDisplay(in: panel.bounds, to: bitmap)
        let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = "attached-frame-controls"
        attachment.lifetime = .keepAlways
        add(attachment)
        let beforeMesh = try SurfaceMesh.build(entity: moved, materials: materials)
        let changedRotation = EntityTransform.rotation(moved.data, yaw: 123, pitch: -37)
        let restored = try XCTUnwrap(WorldEntity.read(.list(type: 10, [changedRotation])).first)
        let afterMesh = try SurfaceMesh.build(entity: restored, materials: materials)
        XCTAssertEqual(beforeMesh.faces.flatMap { Array($0.points) }, afterMesh.faces.flatMap { Array($0.points) })
        editing.apply()
        await editing.waitForAction()
        let after = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(after?.entities.first?.data, moved.data)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(undone?.entities.first?.data, node)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await session.shutdown()
    }
}
