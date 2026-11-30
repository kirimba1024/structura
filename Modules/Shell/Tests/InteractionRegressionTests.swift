import Analysis
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class InteractionRegressionTests: XCTestCase {
    func testUnavailableMoveRaysReportTheFailedGestureWithoutChangingTheWorld() async throws {
        for starting in [true, false] {
            let fixture = try EntityMoveWorldFixture()
            defer { fixture.remove() }
            let session = fixture.session
            let editing = try await fixture.open()
            let source = try Data(contentsOf: fixture.entityFile)
            let revision = await editing.document.revision
            session.startSelecting()
            let issues = IssueLog(directory: nil, mode: .off)
            editing.issues = issues
            let unavailable = fixture.ray(1024.5)
            if starting {
                session.entityDrag.begin(unavailable, editing: editing, session: session)
                await session.entityDrag.waitUntilIdle()
                XCTAssertTrue(issues.issues.isEmpty)
                session.entityDrag.move(unavailable)
            } else {
                let column = try await editing.document.column(.init(x: 0, z: 0))
                let entity = try XCTUnwrap(column?.entities.first)
                session.entityDrag.begin(fixture.ray(entity.position.x), editing: editing, session: session)
                session.entityDrag.move(unavailable)
            }
            await session.entityDrag.waitUntilIdle()
            if starting {
                session.entityDrag.move(unavailable)
                await session.entityDrag.waitUntilIdle()
            }
            let error = try XCTUnwrap(editing.statusModel.actionError)
            XCTAssertTrue(error.hasPrefix(starting ? "Unable to start moving selection:" : "Unable to move selection:"), error)
            XCTAssertTrue(error.contains("unavailable column"), error)
            XCTAssertEqual(issues.issues.map(\.text), [error])
            XCTAssertNil(editing.preview)
            let finalRevision = await editing.document.revision
            XCTAssertEqual(finalRevision, revision)
            XCTAssertEqual(try Data(contentsOf: fixture.entityFile), source)
            session.entityDrag.cancel()
            await session.shutdown()
        }
    }

    func testLookReadFailureBelongsToTheSelectionThatStartedIt() async throws {
        for changed in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            session.startSelecting()
            let source = try Data(contentsOf: fixture.file)
            let issues = IssueLog(directory: nil, mode: .off)
            editing.issues = issues
            session.entityTransform.pickingLookTarget = true
            XCTAssertTrue(session.entityTransform.pickLookTarget(fixture.ray(1024.5), in: session))
            let version = editing.selectionModel.targetVersion
            if changed {
                editing.select(BlockSelection(.zero, .zero))
                XCTAssertNotEqual(editing.selectionModel.targetVersion, version)
            }
            await session.entityTransform.waitUntilIdle()
            if changed {
                XCTAssertNil(editing.statusModel.actionError)
                XCTAssertTrue(issues.issues.isEmpty)
                XCTAssertEqual(editing.selection, BlockSelection(.zero, .zero))
            } else {
                let error = try XCTUnwrap(editing.statusModel.actionError)
                XCTAssertTrue(error.hasPrefix("Unable to inspect look target:"), error)
                XCTAssertTrue(error.contains("unavailable column"), error)
                XCTAssertEqual(issues.issues.map(\.text), [error])
            }
            XCTAssertEqual(try Data(contentsOf: fixture.file), source)
            await session.shutdown()
        }
    }

    func testRepeatedPigPressAndSelectionDoesNotStartAMoveOrChangeTheSavedPose() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:pig")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let pigs = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        session.startSelecting()
        for pig in [pigs[0], pigs[0], pigs[1], pigs[0], pigs[1]] {
            try await verifyPigPress(pig, in: fixture)
        }
        try await verifyUnchangedEntities(in: fixture, bytes: bytes)
        await session.shutdown()
    }

    private func verifyPigPress(_ pig: WorldEntity, in fixture: EditorFeedbackFixture) async throws {
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = editing.selectionModel.selected
        let ray = fixture.ray(pig.position.x)
        session.entityDrag.begin(ray, editing: editing, session: session)
        await session.entityDrag.waitUntilIdle()
        XCTAssertEqual(editing.selectionModel.selected, selected)
        XCTAssertFalse(session.entityTransform.enabled)
        XCTAssertNil(editing.preview)
        session.pickTarget(ray, extending: false)
        session.entityDrag.release(ray)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, pig)
        XCTAssertEqual(editing.sceneEntity?.position, pig.position)
        XCTAssertNil(editing.preview)
    }

    private func verifyUnchangedEntities(in fixture: EditorFeedbackFixture, bytes: Data) async throws {
        let editing = try XCTUnwrap(fixture.session.editing)
        let contents = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        let history = await editing.document.history()
        XCTAssertEqual(contents.entities, fixture.value.entities)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
    }

    func testDraggingAnotherEntityStartsItsOwnTransformAfterTheDragThreshold() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let entities = try XCTUnwrap(column?.entities)
        editing.setApplyImmediately(false)
        session.entityTransform.activate(in: session, entity: entities[0])
        session.entityDrag.begin(fixture.ray(entities[1].position.x), editing: editing, session: session)
        await session.entityDrag.waitUntilIdle()
        XCTAssertEqual(editing.selectedEntity, entities[0])
        session.entityDrag.move(fixture.ray(12.375))
        session.entityDrag.release()
        await session.entityDrag.waitUntilIdle()
        XCTAssertEqual(session.entityTransform.original, entities[1])
        XCTAssertEqual(session.entityTransform.candidate?.position.x ?? 0, 12.375, accuracy: 0.000001)
        XCTAssertEqual(session.entityTransform.candidate?.data["UUID"], entities[1].data["UUID"])
        XCTAssertNotNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(editing.statusModel.isDirty)
        session.cancelGhost()
        await session.shutdown()
    }

    func testReadOnlyPlayerRestrictsItsOwnDragAndLetsTheCowMoveInBothModes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let cow = try XCTUnwrap(column?.entities.first)
        let file = fixture.root.appendingPathComponent("player.dat")
        let data: NBT = .compound([
            "DataVersion": .int(0), "Pos": .list(type: 6, [.double(6.5), .double(1), .double(2.5)]), "CustomPlayer": .long(9),
        ])
        let bytes = try Deflater.encode(NBTWriter.encode(data), gzip: true)
        try bytes.write(to: file)
        let profile = PlayerData(
            id: "reader", name: "Reader", file: file, world: fixture.root, nested: false, root: data, player: data, digest: Data(),
            dataVersion: 0)
        let player = try XCTUnwrap(ScenePlayerSession.makeEntity(profile))
        session.scenePlayer.show(profile, entity: player)
        XCTAssertFalse(profile.canSave)
        var playerRay = fixture.ray(player.position.x)
        playerRay.additionalEntities = [player]
        var cowRay = fixture.ray(cow.position.x)
        cowRay.additionalEntities = [player]
        let target = fixture.ray(8.375)

        for immediate in [false, true] {
            editing.setApplyImmediately(immediate)
            session.scenePlayer.selectDisplayed(editing: editing)
            session.entityDrag.begin(playerRay, editing: editing, session: session)
            session.entityDrag.move(target)
            session.entityDrag.release(target)
            await session.entityDrag.waitUntilIdle()
            await editing.waitForAction()
            XCTAssertTrue(editing.statusModel.actionError?.contains("read-only") == true)
            XCTAssertEqual(session.scenePlayer.selected?.id, profile.id)
            XCTAssertNil(editing.preview)
            XCTAssertFalse(editing.playerPreview)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)

            session.entityDrag.begin(cowRay, editing: editing, session: session)
            session.entityDrag.move(target)
            session.entityDrag.release(target)
            await session.entityDrag.waitUntilIdle()
            await editing.waitForAction()
            let moved = immediate ? editing.selectedEntity : editing.preview?.displayedEntity
            XCTAssertEqual(moved?.data["UUID"], cow.data["UUID"])
            XCTAssertEqual(moved?.position.x, 8.375)
            XCTAssertNil(session.scenePlayer.selected)
            XCTAssertEqual(session.scenePlayer.displayed?.player, data)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(editing.statusModel.history.entries.count, immediate ? 1 : 0)
            if !immediate { XCTAssertTrue(session.cancelGhost()) }
        }
        await session.shutdown()
    }

    private static let resources = Result { try TestResources.materials() }

    func testContinuousEntityAndItemTransformPreservesTypesAndUndoAcrossColumns() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let transform = session.entityTransform
        let original = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(original?.entities.first)
        transform.activate(in: session, entity: source)
        var pose = try XCTUnwrap(transform.pose(in: session))
        pose.position = SIMD3(20.375, 2.125, 2.625)
        pose.yaw = 450
        pose.pitch = 110
        transform.update(pose, in: session)
        XCTAssertNotNil(editing.preview)
        let expected = try EntityTransform.applying(pose, to: source)
        XCTAssertEqual(expected.yaw, 90)
        XCTAssertEqual(expected.data["Rotation"]?.items[1], .float(90))
        XCTAssertEqual(expected.data["CustomCow"], source.data["CustomCow"])
        XCTAssertEqual(expected.data["UUID"], source.data["UUID"])
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertEqual(column?.entities.first?.data, expected.data)
        XCTAssertEqual(editing.selectedEntity?.data, expected.data)
        XCTAssertEqual(editing.selection?.lower, .init(x: 20, y: 2, z: 2))
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity?.data, source.data)
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.entities.count, 2)
        let item = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:item"), "UUID": .ints([5, 6, 7, 8]), "Pos": .list(type: 6, [.double(1.25), .double(1), .double(2.5)]),
                            "Item": .compound(["id": .string("minecraft:diamond"), "count": .int(7)]), "Rotation": .list(type: 6, [.double(0), .double(0)]),
                        ])
                    ])
            ).first)
        var itemPose = EntityPose(item)
        itemPose.position.x += 0.125
        itemPose.yaw = 37.125
        let moved = try EntityTransform.applying(itemPose, to: item)
        XCTAssertEqual(moved.position.x, 1.375)
        XCTAssertEqual(moved.data["Rotation"]?.items[0], .double(37.125))
        XCTAssertEqual(moved.data["Item"], item.data["Item"])
        XCTAssertThrowsError(
            try EntityTransform.applying(
                {
                    var invalid = itemPose
                    invalid.position.y = 2048
                    return invalid
                }(), to: item))
        await session.shutdown()
    }

    func testViewportDragUsesFractionalSurfacePointAndKeepsPreviewUntilApply() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        session.entityDrag.begin(fixture.ray(2.1), editing: editing, session: session)
        session.entityDrag.move(fixture.ray(8.5))
        await session.entityDrag.waitUntilIdle()
        let first = try XCTUnwrap(editing.presentedPreview?.render)
        let generation = editing.presentedPreview?.generation
        for x in [12.125, 20.375] {
            session.entityDrag.move(fixture.ray(x))
            await session.entityDrag.waitUntilIdle()
            XCTAssertEqual(editing.presentedPreview?.render?.identity, first.identity)
            XCTAssertEqual(editing.presentedPreview?.generation, generation)
            XCTAssertEqual(editing.entityMotionOffset.x, x - 8.5, accuracy: 0.000001)
            XCTAssertFalse(editing.replacingPresentedPreview)
        }
        session.entityDrag.release()
        await session.entityDrag.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertNotEqual(editing.presentedPreview?.generation, generation)
        XCTAssertEqual(editing.entityMotionOffset, .zero)
        let candidate = try XCTUnwrap(session.entityTransform.candidate)
        XCTAssertEqual(candidate.position.x, 20.375, accuracy: 0.000001)
        XCTAssertEqual(candidate.position.y, 1, accuracy: 0.000001)
        XCTAssertEqual(candidate.position.z, 2.5, accuracy: 0.000001)
        XCTAssertNotNil(editing.preview)
        let before = await editing.document.status().revision
        XCTAssertEqual(before, 0)
        XCTAssertTrue(session.cancelGhost())
        XCTAssertNil(editing.preview)
        XCTAssertNil(session.entityTransform.candidate)
        await session.shutdown()
    }

    func testRotationRingInterpolatesBetweenVertices() throws {
        let points = (0...96).map { i in CGPoint(x: cos(Double(i) * 2 * .pi / 96) * 64, y: sin(Double(i) * 2 * .pi / 96) * 64) }
        let halfway = CGPoint(x: (points[10].x + points[11].x) / 2, y: (points[10].y + points[11].y) / 2)
        let hit = try XCTUnwrap(PlacementGizmo.ringPosition(halfway, points: points))
        XCTAssertEqual(hit.angle, 10.5 * 2 * .pi / 96, accuracy: 0.0000001)
        XCTAssertEqual(hit.distance, 0, accuracy: 0.0000001)
    }

    func testCameraHeightLabelStaysWithItsArrowAtTheMapEdges() {
        for point in [CGPoint(x: 310, y: 18), CGPoint(x: 10, y: 18), CGPoint(x: 310, y: 300), CGPoint(x: 10, y: 300)] {
            let below = point.y < 30
            let rect = MapMarkerLayout.labelRect(at: point, textSize: CGSize(width: 180, height: 14), below: below)
            XCTAssertEqual(rect.midX, point.x)
            XCTAssertEqual(below ? rect.minY - point.y : point.y - rect.maxY, 16)
        }
    }

    func testMapMarkerDepthIsAvailableOnlyForKnownSurfaceFrames() {
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 15, y: 95, z: 15)), projection: .top, mode: .surface, plane: 0)
        let depths = [Int32](repeating: 31, count: 256)
        var frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 16, pixels: Data(count: 1024), loaded: 1, total: 1, geometry: geometry, depths: depths,
            terrainHeights: [Int32](repeating: 64, count: 256))
        for y in [8, 45, 65] {
            let marker = MapEntity(name: "Creeper", position: .init(x: 3, y: y, z: 3))
            XCTAssertEqual(MapMarkerLayout.heightBelowSurface(marker, frame: frame), 65 - y)
        }
        let marker = MapEntity(name: "Creeper", position: .init(x: 3, y: 8, z: 3))
        frame.known = Data(count: 256)
        XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker, frame: frame))
        frame.known = nil
        frame.isApproximate = true
        XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker, frame: frame))
        for mode in [MapMode.slice, .projection] {
            frame.geometry = MapGeometry(bounds: geometry.bounds, projection: .top, mode: mode, plane: 45)
            XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker, frame: frame))
        }
    }

    func testDroppedStackDragCommitsFractionalPositionAndPreservesContents() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.createEntity(EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 7), at: SIMD3(12.125, 1, 2.5))
        await editing.waitForAction()
        editing.apply()
        await editing.waitForAction()
        let originalColumn = try await editing.document.column(.init(x: 0, z: 0))
        let original = try XCTUnwrap(originalColumn?.entities.first { $0.id == "minecraft:item" })
        session.entityDrag.begin(fixture.ray(12.125), editing: editing, session: session)
        session.entityDrag.move(fixture.ray(20.375))
        session.entityDrag.release()
        await session.entityDrag.waitUntilIdle()
        editing.apply()
        await editing.waitForAction()
        let movedColumn = try await editing.document.column(.init(x: 1, z: 0))
        let moved = try XCTUnwrap(movedColumn?.entities.first { $0.id == "minecraft:item" })
        XCTAssertEqual(moved.position, SIMD3(20.375, 1, 2.5))
        XCTAssertEqual(moved.data["UUID"], original.data["UUID"])
        XCTAssertEqual(moved.data["Item"], original.data["Item"])
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.entities.first { $0.id == "minecraft:item" }?.data, original.data)
        await session.shutdown()
    }

    func testSelectedMarkerWinsDensityCellAndKeepsItsIdentity() throws {
        let values = (0..<2).map { i in
            NBT.compound([
                "id": .string("minecraft:donkey"), "UUID": .ints([0, 0, 0, Int32(i + 1)]),
                "Pos": .list(type: 6, [.double(4 + Double(i) * 0.01), .double(2), .double(4)]),
            ])
        }
        let entities = try WorldEntity.read(.list(type: 10, values))
        let markers = entities.map { MapEntity(name: "Donkey", position: .init(x: 4, y: 2, z: 4), entity: $0) }
        let region = MapViewRegion(center: SIMD3(8, 0, 8), span: 16, projection: .top)
        let size = CGSize(width: 320, height: 320)
        let visible = MapMarkerLayout.visible(markers, region: region, size: size, icons: true, selected: entities[1])
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first?.entity.entity, entities[1])
        XCTAssertEqual(
            MapMarkerLayout.hit(try XCTUnwrap(visible.first?.point), entities: markers, region: region, size: size, icons: true, selected: entities[1])?.entity,
            entities[1])
    }

    func testPlayerPreviewSidesPauseAndChangedSelectionNeverShowThePreviousWall() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let projections = ProjectionSession(document: document)
        projections.materials = try Self.resources.get()
        let entity = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:player"),
                            "Pos": .list(type: 6, [.double(4.125), .double(16), .double(4.375)]), "Rotation": .list(type: 5, [.float(37), .float(21)]),
                        ])
                    ])
            ).first)
        projections.mode = .model
        projections.showEntity(entity)
        await projections.waitUntilIdle()
        XCTAssertGreaterThan(try XCTUnwrap(projections.model).opaque.count, 0)
        projections.rotationPaused = true
        projections.mode = .sides
        await projections.waitUntilIdle()
        let rotated = try XCTUnwrap(projections.sheet)
        let aligned = EntityTransform.aligned(entity)
        let mesh = try SurfaceMesh.build(entity: aligned, materials: Self.resources.get())
        let expected = try EntityProjections.render(mesh, origin: .init(x: 4, y: 16, z: 4), materials: Self.resources.get())
        XCTAssertEqual(rotated.views.map(\.pixels), expected.views.map(\.pixels))
        XCTAssertEqual(rotated.views.count, 6)
        XCTAssertTrue(rotated.views.allSatisfy { $0.pixels.contains(where: { $0 != 0 }) })
        projections.mode = .model
        await projections.waitUntilIdle()
        XCTAssertNotNil(projections.model)
        XCTAssertTrue(projections.rotationPaused)
        let changed = BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 3, y: 3, z: 3))
        projections.update(.init(selection: changed))
        XCTAssertNil(projections.model)
        XCTAssertNil(projections.sheet)
        await projections.waitUntilIdle()
        XCTAssertNotNil(projections.model)
        projections.cancel()
    }

    func testFieldRulesRejectInvalidSlotsModesPitchAndNonFiniteValuesWithoutChangingTypes() throws {
        for (path, good, bad) in [
            ([NBTPath.Component.key("SelectedItemSlot")], NBT.int(8), NBT.int(9)),
            ([.key("playerGameType")], .int(3), .int(4)),
            ([.key("Invulnerable")], .byte(1), .byte(2)),
            ([.key("Pos"), .index(1)], .double(2047.99), .double(2048)),
            ([.key("Rotation"), .index(1)], .float(-90), .float(-91)),
            ([.key("Health")], .float(40), .float(-1)),
        ] {
            let rule = try XCTUnwrap(NBTFieldRule.player(path))
            XCTAssertNoThrow(try rule.validate(good))
            XCTAssertThrowsError(try rule.validate(bad))
        }
        let rule = try XCTUnwrap(NBTFieldRule.player([.key("Health")]))
        XCTAssertThrowsError(try rule.validate(.double(.nan)))
        XCTAssertThrowsError(try rule.validate(.double(.infinity)))
        XCTAssertNil(NBTFieldRule.player([.key("CustomModValue")]))
    }

    func testHorseModelsDrawOnlyOneSetOfLegsAndNBTControlledEquipment() throws {
        let materials = try Self.resources.get()
        let models = try XCTUnwrap(materials.objects)
        for kind in ["donkey", "mule", "horse", "skeleton_horse", "zombie_horse"] {
            let root = try XCTUnwrap(models.parts[models.creatures[kind]!.layer])
            let base: NBT = .compound(["id": .string("minecraft:" + kind), "Age": .int(0)])
            let legs = ArticulatedModel.faces(root, data: base, only: ["left_front_leg", "right_front_leg", "left_hind_leg", "right_hind_leg"])
            let hidden = ArticulatedModel.faces(
                root, data: base,
                only: [
                    "left_front_baby_leg", "right_front_baby_leg", "left_hind_baby_leg", "right_hind_baby_leg", "left_chest", "right_chest", "saddle",
                    "head_saddle",
                ])
            XCTAssertEqual(legs.count, 24, kind)
            XCTAssertTrue(hidden.isEmpty, kind)
            guard case .compound(var fields) = base else { return XCTFail("Expected compound") }
            fields["Age"] = .int(-24000)
            XCTAssertTrue(
                ArticulatedModel.faces(root, data: .compound(fields), only: ["left_front_leg", "right_front_leg", "left_hind_leg", "right_hind_leg"]).isEmpty)
            XCTAssertEqual(
                ArticulatedModel.faces(
                    root, data: .compound(fields), only: ["left_front_baby_leg", "right_front_baby_leg", "left_hind_baby_leg", "right_hind_baby_leg"]
                ).count, 24)
            fields["Age"] = .int(0)
            fields["ChestedHorse"] = .byte(1)
            fields["SaddleItem"] = .compound(["id": .string("minecraft:saddle")])
            XCTAssertFalse(ArticulatedModel.faces(root, data: .compound(fields), only: ["saddle"]).isEmpty)
            if kind == "donkey" || kind == "mule" {
                XCTAssertEqual(ArticulatedModel.faces(root, data: .compound(fields), only: ["left_chest", "right_chest"]).count, 12)
            }
        }
    }

    func testPlayerMoveCancelApplyAndSavePreserveInventoryAndUnknownNBT() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let inventory: NBT = .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(7)])])
        let player: NBT = .compound([
            "Name": .string("Kiri"), "UUID": .ints([1, 2, 3, 4]), "Dimension": .string("minecraft:overworld"),
            "Pos": .list(type: 6, [.double(4.5), .double(16), .double(4.5)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
            "Inventory": inventory, "EnderItems": inventory, "CustomPlayer": .long(42), "Health": .float(20),
        ])
        let root: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Player regression"), "Player": player])])
        let file = world.appendingPathComponent("level.dat")
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: file)
        let originalBytes = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("drafts").path]))
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        let saved = try XCTUnwrap(session.players.selected)
        await session.goToPlayer(saved)?.value
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        let transform = session.entityTransform
        let displayed = try XCTUnwrap(session.scenePlayer.entity)
        var dragRay = BlockRay(origin: SIMD3(4.5, 21, 4.5), direction: SIMD3(0, -1, 0))
        dragRay.additionalEntities = [displayed]
        session.entityDrag.begin(dragRay, editing: editing, session: session)
        session.entityDrag.move(BlockRay(origin: SIMD3(7.375, 21, 4.625), direction: SIMD3(0, -1, 0)))
        session.entityDrag.release()
        await session.entityDrag.waitUntilIdle()
        XCTAssertEqual(session.scenePlayer.entity?.position, SIMD3(7.375, 16, 4.625))
        XCTAssertTrue(session.cancelGhost())
        await session.waitForPlayerGeometry()
        transform.activate(in: session)
        var pose = try XCTUnwrap(transform.pose(in: session))
        pose.position = SIMD3(17.375, 16.125, 4.625)
        pose.yaw = 37
        pose.pitch = 21
        transform.update(pose, in: session)
        await transform.waitUntilIdle()
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.entity?.position, pose.position)
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        XCTAssertTrue(session.cancelGhost())
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.entity?.position, saved.position)
        transform.activate(in: session)
        editing.brushModel.applyImmediately = true
        for i in 0..<50 {
            var sample = pose
            sample.position.x += Double(i) / 100
            transform.update(sample, in: session)
        }
        transform.update(pose, in: session)
        let beforeGesture = await editing.document.history()
        XCTAssertTrue(beforeGesture.entries.isEmpty)
        transform.finishGesture(in: session)
        transform.finishGesture(in: session)
        await transform.waitUntilIdle()
        XCTAssertFalse(transform.hasPlayerPreview)
        XCTAssertEqual(
            try SNBT.decode(session.players.text)["Pos"], .list(type: 6, [.double(17.375), .double(16.125), .double(4.625)]), editing.statusModel.message)
        XCTAssertEqual(try SNBT.decode(session.players.text)["Inventory"], inventory)
        XCTAssertEqual(try SNBT.decode(session.players.text)["EnderItems"], inventory)
        XCTAssertEqual(try SNBT.decode(session.players.text)["CustomPlayer"], .long(42))
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        await transform.savePlayer(in: session)
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.players.status, "Player saved")
        let reopened = try XCTUnwrap(PlayerStorage.list(world).first)
        XCTAssertEqual(reopened.position, pose.position)
        XCTAssertEqual(reopened.player["UUID"], player["UUID"])
        XCTAssertEqual(reopened.player["Inventory"], inventory)
        XCTAssertEqual(reopened.player["EnderItems"], inventory)
        XCTAssertEqual(reopened.player["CustomPlayer"], .long(42))
        let status = await editing.document.status()
        XCTAssertEqual(status.revision, 0)
        await session.shutdown()
    }
}
