import Jigsaw
import JigsawCore
import WorldModel
import XCTest

@MainActor final class JigsawGraphWorkspaceTests: XCTestCase {
    func testGraphRefreshRejectsThePreviousProjectAndRetainsOnlyCurrentNodePositions() async throws {
        let workspace = JigsawWorkspace()
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        workspace.refreshGraph()
        workspace.createExample(id: "next:main")
        await workspace.waitUntilIdle()
        workspace.refreshGraph()
        await workspace.waitForGraph()
        let graph = try XCTUnwrap(workspace.graph)
        XCTAssertTrue(graph.nodes.allSatisfy { !$0.resource.hasPrefix("demo:") })
        XCTAssertEqual(workspace.graphRevision, workspace.revision)
        workspace.graphOffsets["part:next:start"] = SIMD3(20, 3, -4)
        workspace.graphOffsets["part:missing:old"] = SIMD3(1, 2, 3)
        var project = try XCTUnwrap(workspace.project)
        project.generation.depth = 3
        workspace.update(project, label: "Depth")
        workspace.refreshGraph()
        await workspace.waitForGraph()
        XCTAssertEqual(workspace.graphOffsets.count, 1)
        XCTAssertEqual(workspace.graphOffsets["part:next:start"], SIMD3(20, 3, -4))
        workspace.fitGraph()
        XCTAssertNotNil(workspace.graphCamera.center)
        XCTAssertEqual(workspace.graphOffsets.count, 1)
    }

    func testCameraOrbitZoomAndNodeDisplacementPreserveProjectAndHistory() async throws {
        let workspace = JigsawWorkspace()
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        let snapshot = workspace.project
        let revision = workspace.revision
        workspace.graphCamera.orbit(SIMD2(50, 2000))
        workspace.graphCamera.magnify(1000)
        XCTAssertEqual(workspace.graphCamera.zoom, 8)
        XCTAssertEqual(workspace.graphCamera.pitch, 1.35)
        let delta = SIMD2<Double>(30, -20)
        let shift = workspace.graphCamera.displacement(delta, scale: 2)
        let projected = workspace.graphCamera.project(shift)
        XCTAssertEqual(projected.x * 2, delta.x, accuracy: 0.000001)
        XCTAssertEqual(-projected.y * 2, delta.y, accuracy: 0.000001)
        XCTAssertEqual(workspace.project, snapshot)
        XCTAssertEqual(workspace.revision, revision)
        XCTAssertFalse(workspace.canUndo)
    }
}
