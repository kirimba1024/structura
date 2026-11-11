import Analysis
import Assets
import DataUI
import Editing
import Formats
import ImageIO
import Meshing
import PixelUI
import Rendering
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WeekendReviewTests: XCTestCase {
    func testHeaderUsesTheSharedStaticHeadAndPortraitUsesFullResolution() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for kind in ["pig", "sheep", "cow", "skeleton", "zombie", "chicken", "horse", "rabbit"] {
            let data = try SNBT.decode("{id:'minecraft:\(kind)',Pos:[0.5d,0d,0.5d],Rotation:[90f,30f],Custom:42L}")
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
            let shared = try XCTUnwrap(EntityIcons.icon(entity, models: models), kind)
            let icon = CatalogPreview()
            await icon.load(entity.id, kind: "entity", materials: materials, motion: false, entity: entity, iconOnly: true)
            let image = try XCTUnwrap(icon.frames.first, kind)
            XCTAssertEqual(icon.frames.count, 1)
            XCTAssertEqual(image.width, shared.width)
            XCTAssertEqual(image.height, shared.height)
            XCTAssertEqual(image.dataProvider?.data as Data?, Data(shared.pixels))
            let portrait = CatalogPreview()
            await portrait.load(entity.id, kind: "entity", materials: materials, motion: false, entity: entity, side: 64)
            let compact = try XCTUnwrap(portrait.frames.first, kind)
            await portrait.load(entity.id, kind: "entity", materials: materials, motion: false, entity: entity, side: 192)
            let full = try XCTUnwrap(portrait.frames.first, kind)
            XCTAssertGreaterThan(full.width, compact.width * 2)
            XCTAssertGreaterThan(full.height, compact.height * 2)
            XCTAssertLessThanOrEqual(full.width, 192)
            XCTAssertLessThanOrEqual(full.height, 192)
            XCTAssertEqual(entity.data, data)
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let output = URL(fileURLWithPath: directory).appendingPathComponent("portrait-" + kind + ".png")
                let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(destination, full, nil)
                XCTAssertTrue(CGImageDestinationFinalize(destination))
            }
        }
    }

    func testStaleNBTPreviewCannotBeAppliedAndRejectRestoresAcceptedValues() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let baseline = editing.objectModel.objectNBT
        editing.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(baseline), with: .long(123)))
        editing.proposeNBT()
        await editing.waitForDataChange()
        XCTAssertTrue(editing.canApplyPreview)
        editing.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(baseline), with: .long(456)))
        XCTAssertFalse(editing.canApplyPreview)
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        session.escapeWorkspace()
        await session.waitForDataAcceptance()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.objectModel.objectNBT, baseline)
        XCTAssertFalse(editing.objectModel.drafts.isDirty)
        session.escapeWorkspace()
        XCTAssertNil(session.dataEditor)
        session.escapeWorkspace()
        XCTAssertFalse(session.hasSelection)
        await session.shutdown()
    }

    func testNewStructureCanReturnToWelcomeAndResumeTheSameBufferWithoutAWorld() async throws {
        let root = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Untitled.nbt")
        try await root.workshop.create(value, to: file)
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        XCTAssertNil(root.editing)
        child.showWorld()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.workshop.documents.contains { $0 === child })
        root.workshop.resume()
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertTrue(child.editing === editing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        await root.shutdown()
    }

    func testIsolateKeepsTheSourceAndHistoryOnReturn() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        source.select(.init(.zero, .init(x: 1, y: 0, z: 0)))
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertEqual(child.editorMode, .isolate)
        XCTAssertFalse(copy.document === source.document)
        XCTAssertTrue(copy.isNewStructure)
        child.frameSelection()
        await child.waitForFraming()
        XCTAssertTrue(child.showsScene)
        child.escapeWorkspace()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertTrue(source.statusModel.history.entries.isEmpty)
        await root.shutdown()
    }

    func testBlockMoveKeepsRotationControlsWhilePreviewSupportRefreshes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        let axes = editing.rotationAxes
        XCTAssertFalse(axes.isEmpty)
        editing.blockTransform.move(.init(x: 3, y: 0, z: 1), in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.rotationAxes, axes)
        editing.updatePreviewGeometry()
        XCTAssertEqual(editing.rotationAxes, axes, "The rotation panel must stay visible while the same object's preview is rebuilt")
        await editing.rotationWork.wait()
        editing.clear()
        XCTAssertTrue(editing.rotationAxes.isEmpty)
        await fixture.session.shutdown()
    }

    func testExpandedModelShowsYawAndHeadTiltWhileReferencePreviewRemainsCanonical() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let projections = editing.projections
        let data = try SNBT.decode("{id:'minecraft:skeleton',UUID:[I;1,2,3,4],Pos:[0.5d,0d,0.5d],Rotation:[0f,0f],Custom:42L}")
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let turnedData = EntityTransform.rotation(data, yaw: 60, pitch: -25)
        let turned = try XCTUnwrap(WorldEntity.read(.list(type: 10, [turnedData])).first)
        projections.shown = true
        projections.mode = .model
        projections.showEntity(entity)
        await projections.waitUntilIdle()
        let canonical = try XCTUnwrap(projections.model).opaque.map(\.position)
        projections.showEntity(turned)
        await projections.waitUntilIdle()
        XCTAssertEqual(try XCTUnwrap(projections.model).opaque.map(\.position), canonical)
        projections.preservesEntityPose = true
        await projections.waitUntilIdle()
        let tilted = try XCTUnwrap(projections.model).opaque.map(\.position)
        XCTAssertNotEqual(tilted, canonical)
        let straight = try XCTUnwrap(WorldEntity.read(.list(type: 10, [EntityTransform.rotation(data, yaw: 60, pitch: 0)])).first)
        projections.showEntity(straight)
        await projections.waitUntilIdle()
        XCTAssertNotEqual(try XCTUnwrap(projections.model).opaque.map(\.position), tilted)
        projections.preservesEntityPose = false
        await projections.waitUntilIdle()
        XCTAssertEqual(try XCTUnwrap(projections.model).opaque.map(\.position), canonical)
        XCTAssertEqual(entity.data, data)
        XCTAssertEqual(turned.data, turnedData)
        await fixture.session.shutdown()
    }

    func testAnimationPlaybackPausesScrubsAndReturnsToTheSavedPose() {
        let playback = ModelPlayback()
        playback.select(.hurt, at: 10)
        XCTAssertEqual(playback.hurtProgress(at: 10.25), 0.5)
        playback.toggle(at: 10.25)
        XCTAssertEqual(playback.hurtProgress(at: 20), 0.5)
        playback.seek(0.4, at: 20)
        XCTAssertEqual(playback.hurtProgress(at: 30), 0.8)
        playback.toggle(at: 30)
        XCTAssertEqual(playback.hurtProgress(at: 31), 1)
        playback.toggle(at: 31)
        XCTAssertEqual(playback.hurtProgress(at: 31.25), 0.5)
        playback.select(.still, at: 40)
        XCTAssertNil(playback.hurtProgress(at: 50))
        XCTAssertEqual(playback.time(at: 50), 0)
        XCTAssertEqual(ModelReaction(progress: nil), ModelReaction(progress: 1))
        XCTAssertEqual(ModelReaction(progress: 0), ModelReaction(progress: 0.8))
        XCTAssertGreaterThan(ModelReaction(progress: 0.4).flash, 0)
        XCTAssertEqual(ModelReaction(progress: .nan), ModelReaction(progress: nil))
    }
}
