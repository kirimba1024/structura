import Analysis
import Document
import Editing
import Formats
import Jigsaw
import JigsawCore
import Meshing
import Rendering
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class JigsawAssemblyWorkflowTests: XCTestCase {
    func testOneFileOpensTheWholeAssemblyInMetalAndKeepsTheSourceWorldUnchanged() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try Data(contentsOf: fixture.file)
        let file = fixture.root.appendingPathComponent("Village.structurajigsaw")
        var prepared = try JigsawExample.preparedProject(id: "demo:main")
        prepared.assembly?.customized = true
        prepared.assembly?.seed = 42
        prepared.assembly?.instances.append(.init(id: "repeat", part: "demo:hall", position: BlockPosition(x: -7, y: 0, z: 7), turns: 1))
        _ = try JigsawProjectFiles.save(prepared, to: file, expected: nil)
        let packBytes = try Data(contentsOf: file)
        try await root.openJigsawFileNow(file)
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertTrue(scene.isJigsawAssembly, root.application.jigsaw.error)
        let context = try XCTUnwrap(scene.jigsawScene)
        XCTAssertNil(context.seed)
        XCTAssertTrue(context.details.contains("Original generation seed: 42"))
        XCTAssertNil(scene.editing)
        XCTAssertNil(scene.historyContext)
        XCTAssertNotNil(scene.sceneMaterials)
        XCTAssertEqual(scene.sceneBounds?.dimensions, SIMD3(27, 5, 28))
        root.workshop.returnToDocument()
        root.workshop.resume(scene)
        XCTAssertTrue(root.workshop.isJigsawRoom)
        XCTAssertTrue(root.workshop.activeEditor === scene)
        _ = try await waitForTerrain(XCTUnwrap(scene.coordinator))
        let texture = try SceneCapture.texture(in: scene)
        scene.sceneViewportSize = CGSize(width: 1040, height: 650)
        for view in JigsawView.allCases {
            scene.chooseJigsawView(view)
            let camera = CameraSnapshot(position: scene.camera.position, forward: scene.camera.forward, aspect: 1.6, inputAt: nil)
            var frame = try XCTUnwrap(MetalViewport(session: scene).presentationFrame(texture: texture, camera: camera))
            frame.time = 0
            frame.view.animatedTextures = false
            frame.view.savedLighting = false
            frame.selection = nil
            let pixels = try await SceneCapture.pixels(frame, in: scene)
            let colors = Set(stride(from: 0, to: pixels.count, by: 4).map { UInt32(pixels[$0]) | UInt32(pixels[$0 + 1]) << 8 | UInt32(pixels[$0 + 2]) << 16 })
            XCTAssertGreaterThan(colors.count, 16, view.rawValue)
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                var rgba = pixels
                for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                let directory = URL(fileURLWithPath: output)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try ExportImages.png(rgba, width: texture.width, height: texture.height).write(
                    to: directory.appendingPathComponent("jigsaw-metal-" + view.rawValue + ".png"))
            }
        }
        scene.pickJigsawAssembly(BlockRay(origin: SIMD3(16, 20, 10), direction: SIMD3(0, -1, 0)))
        XCTAssertEqual(root.application.jigsaw.selectedInstance, "hall")
        scene.pickJigsawAssembly(BlockRay(origin: SIMD3(3, 20, 10), direction: SIMD3(0, -1, 0)))
        XCTAssertEqual(root.application.jigsaw.selectedInstance, "repeat")
        XCTAssertEqual(root.application.jigsaw.project, prepared)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try Data(contentsOf: file), packBytes)
        await root.shutdown()
    }

    func testViewPresetsFocusAndConnectionsShareTheSameImmutableAssembly() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        let original = root.application.jigsaw.project
        root.application.jigsaw.selectedInstance = "hall"
        scene.sceneViewportSize = CGSize(width: 1040, height: 650)
        scene.chooseJigsawView(.top)
        XCTAssertEqual(scene.camera.pitch, 90)
        XCTAssertLessThan(scene.camera.forward.y, -0.99)
        let top = scene.cameraPresentation
        scene.chooseJigsawView(.isometric)
        XCTAssertEqual(scene.camera.pitch, 35.26438968, accuracy: 0.0001)
        XCTAssertNotEqual(scene.cameraPresentation, top)
        let whole = scene.cameraPresentation
        scene.fitJigsawAssembly(part: "hall")
        XCTAssertNotEqual(scene.cameraPresentation, whole)
        XCTAssertTrue(scene.canOrbitScene)
        let focused = scene.cameraPresentation
        scene.orbitStructure(dx: 45, dy: 10, time: 1)
        XCTAssertNotEqual(scene.cameraPresentation, focused)
        let orbitPosition = scene.camera.position
        scene.zoomStructure(factor: 0.5, time: 2)
        XCTAssertNotEqual(scene.camera.position, orbitPosition)
        scene.chooseFly()
        XCTAssertTrue(scene.isFlying)
        scene.startSelecting()
        XCTAssertFalse(scene.isFlying)
        XCTAssertNil(scene.editing)
        root.application.jigsaw.connectionsShown = false
        XCTAssertEqual(root.application.jigsaw.selectedInstance, "hall")
        XCTAssertEqual(root.application.jigsaw.project, original)
        XCTAssertTrue(root.application.pendingChanges.isEmpty)
        await root.shutdown()
    }

    func testLongAssemblyFitsBetweenTheHeaderAndSeedAtBothWindowSizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.sceneViewportSize = CGSize(width: 1040, height: 480)
        var project = try JigsawExample.preparedProject(id: "wide:main")
        project.assembly?.instances.append(.init(id: "far", part: "wide:hall", position: .init(x: 294, y: 0, z: 0)))
        let file = fixture.root.appendingPathComponent("Wide.structurajigsaw")
        _ = try JigsawProjectFiles.save(project, to: file, expected: nil)
        let bytes = try Data(contentsOf: file)
        try await root.openJigsawFileNow(file)
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertEqual(scene.sceneViewportSize, root.sceneViewportSize)
        let bounds = try XCTUnwrap(scene.sceneBounds)
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            scene.sceneViewportSize = size
            for view in JigsawView.allCases {
                scene.chooseJigsawView(view)
                let camera = CameraSnapshot(
                    position: scene.camera.position, forward: scene.camera.forward, aspect: Float(size.width / size.height), inputAt: nil)
                var points: [SIMD2<Float>] = []
                for mask in 0..<8 {
                    let point = try XCTUnwrap(
                        camera.project(
                            SIMD3(
                                mask & 1 == 0 ? Double(bounds.lower.x) : Double(bounds.upper.x + 1),
                                mask & 2 == 0 ? Double(bounds.lower.y) : Double(bounds.upper.y + 1),
                                mask & 4 == 0 ? Double(bounds.lower.z) : Double(bounds.upper.z + 1))))
                    points.append(point)
                    XCTAssertGreaterThanOrEqual(point.x, -0.92001)
                    XCTAssertLessThanOrEqual(point.x, 0.92001)
                    XCTAssertGreaterThanOrEqual(Double(point.y), -1 + 96 / Double(size.height) - 0.00001)
                    XCTAssertLessThanOrEqual(Double(point.y), 1 - 160 / Double(size.height) + 0.00001)
                }
                if view == .top {
                    let width = try XCTUnwrap(points.map(\.x).max()) - XCTUnwrap(points.map(\.x).min())
                    XCTAssertGreaterThan(width, 1.75)
                }
            }
        }
        XCTAssertEqual(root.application.jigsaw.project, project)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        root.workshop.returnToDocument()
        root.sceneViewportSize = CGSize(width: 1040, height: 480)
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let reopened = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertFalse(reopened === scene)
        XCTAssertEqual(reopened.sceneViewportSize, root.sceneViewportSize, "The hidden viewer's previous size must not replace the visible document's size")
        await root.shutdown()
    }
}
