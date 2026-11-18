import AppKit
import Document
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditingToolStateTests: XCTestCase {
    func testEraseIgnoresPaintMaterialAndFilterAndPlaceModeAndOpensTheNeighborFace() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let grass = BlockPosition(x: 9, y: 1, z: 2)
        _ = try await editing.document.fill(BlockSelection(grass, grass), with: try BlockCatalog.resolve("short_grass"), id: UUID())
        await editing.refreshStatus()
        editing.chooseMaterial("minecraft:short_grass")
        editing.materialModel.filterExpression = "minecraft:diamond_block"
        editing.materialModel.blockIdentifier = "invalid["
        editing.choosePointerTool(.erase)
        editing.setApplyImmediately(true)
        let region = BlockSelection(.init(x: 8, y: 0, z: 2), .init(x: 10, y: 1, z: 2))
        let materials = try XCTUnwrap(editing.exportMaterials)
        let before = try await editing.document.readSelection(region)
        let originalMesh = try SurfaceMesh.build(before, materials: materials)
        for (index, place) in [true, false].enumerated() {
            editing.brushModel.placeBlocks = place
            let point = grass + SIMD3(0, -index, 0)
            let ray = fixture.ray(9.5)
            editing.hoverBrush(at: point, surface: .init(normal: .up))
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint?.validatedEdits().first, editing.previewDetail)
            XCTAssertTrue(hint.state.isAir)
            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.waitForAction()
            let column = try await editing.document.column(point.column)
            XCTAssertEqual(column?.sections[0]?.state(point.x, point.y, point.z), .air, editing.statusModel.message)
        }
        let after = try await editing.document.readSelection(region)
        let mesh = try SurfaceMesh.build(after, materials: materials)
        func hasCutFace(_ mesh: SurfaceMesh) -> Bool {
            mesh.faces.contains { $0.points.allSatisfy { abs($0.x - 1) < 0.0001 } }
        }
        XCTAssertFalse(hasCutFace(originalMesh))
        XCTAssertTrue(hasCutFace(mesh))
        editing.undo()
        await editing.waitForAction()
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(region)
        XCTAssertEqual(restored.indices.map { restored.palette[Int($0)] }, before.indices.map { before.palette[Int($0)] })
        await fixture.session.shutdown()
    }

    func testHeadTiltDoesNotSnapOrTurnTheBodyAndMovingSnapsToTheBlockCenter() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(original)
        await editing.waitForSelection()
        let transform = session.entityTransform
        transform.snap = true
        transform.activate(.move, in: session)
        let host = NSHostingView(
            rootView: EntityTransformPanel(session: session).font(Appearance.body)
                .buttonStyle(PixelButtonStyle()).foregroundStyle(Appearance.ink)
                .frame(width: 320, height: 440, alignment: .topLeading).background(Appearance.paper))
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 440)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["TEST_RUNNER_STRUCTURA_TOOL_SNAPSHOTS"]
            ?? ProcessInfo.processInfo.environment["STRUCTURA_TOOL_SNAPSHOTS"]
        {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url.appendingPathComponent("entity-body-and-head.png"))
        }
        var pose = try XCTUnwrap(transform.pose(in: session))
        let yaw = pose.yaw
        pose.pitch = 17
        transform.update(pose, in: session)
        XCTAssertEqual(transform.candidate?.position, original.position)
        XCTAssertEqual(transform.candidate?.data["Rotation"]?.items.first?.number, yaw)
        pose.position = SIMD3(3.2, 1.25, 3.9)
        transform.update(pose, in: session)
        XCTAssertEqual(transform.candidate?.position, SIMD3(3.5, 1.25, 3.5))
        XCTAssertEqual(transform.candidate?.data["Rotation"]?.items.last?.number, 17)
        await fixture.session.shutdown()
    }
}
