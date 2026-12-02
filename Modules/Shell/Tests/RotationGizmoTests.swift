import AppKit
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class RotationGizmoTests: XCTestCase {
    func testCornerReadoutsFindSpaceBeyondBlockedAdjacentPositions() throws {
        let area = CGRect(x: 48, y: 8, width: 664, height: 464)
        let marker = CGRect(x: 180, y: 180, width: 40, height: 40)
        let obstacles = [
            CGRect(x: 120, y: 230, width: 180, height: 36), CGRect(x: 230, y: 180, width: 180, height: 36),
            CGRect(x: 8, y: 180, width: 160, height: 36), CGRect(x: 120, y: 138, width: 180, height: 32),
        ]
        let rect = try XCTUnwrap(SelectionCornerLabels.labelRect(marker: marker, width: 144, in: area, excluding: obstacles))
        XCTAssertTrue(area.insetBy(dx: 8, dy: 8).contains(rect))
        XCTAssertEqual(rect.size, CGSize(width: 144, height: 28))
        XCTAssertFalse(obstacles.contains { rect.intersects($0) })
        XCTAssertFalse(rect.intersects(marker.insetBy(dx: -4, dy: -4)))
        let large = try XCTUnwrap(SelectionCornerLabels.labelRect(marker: area, width: 144, in: area, excluding: obstacles))
        XCTAssertTrue(area.insetBy(dx: 8, dy: 8).contains(large))
        XCTAssertFalse(obstacles.contains { large.intersects($0) })
    }

    func testRotationRowsFitTheSceneEdgesWithoutCoveringMoveOrExpandHandles() throws {
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let view = PlacementGizmo(frame: CGRect(origin: .zero, size: size))
            let area = CGRect(x: 368, y: 80, width: size.width - 320 - 368, height: size.height - 88)
            let selection = BlockSelection(.zero, .init(x: 3, y: 3, z: 3))
            let camera = CameraSnapshot(
                position: .init(9, 8, -9), forward: simd_normalize(SIMD3<Float>(-7, -6, 11)), aspect: Float(size.width / size.height), inputAt: nil)
            view.update(camera: camera, selection: selection, controlBounds: area, canExpand: true)
            for axis in BlockAxis.allCases {
                view.selectAxis(axis)
                XCTAssertEqual(view.quarterTurns.count, 2)
                XCTAssertNotNil(view.mirrorRect)
                for rect in view.rotationControlRects {
                    XCTAssertTrue(area.insetBy(dx: GizmoMetrics.margin, dy: GizmoMetrics.margin).contains(rect))
                    for point in view.handles.map(\.end) + view.handles.compactMap(\.expansion) {
                        XCTAssertFalse(rect.intersects(CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)))
                    }
                }
            }
        }
    }

    func testCollapsedControlAreaCannotProduceNonfiniteHandlesOrHeadTilt() throws {
        let view = gizmo(try EntityPose(entity()))
        let camera = try XCTUnwrap(view.projection?.camera)
        for area in [CGRect.null, .infinite, .zero, view.bounds.insetBy(dx: view.bounds.width, dy: 8), CGRect(x: 8, y: 8, width: 24, height: 24)] {
            view.update(camera: camera, selection: nil, pose: try EntityPose(entity()), controlBounds: area)
            XCTAssertNil(view.projection)
            XCTAssertTrue(view.handles.isEmpty)
            XCTAssertTrue(view.quarterTurns.isEmpty)
        }
        view.update(camera: camera, selection: nil, pose: try EntityPose(entity()), controlBounds: view.bounds)
        XCTAssertNotNil(view.projection?.look)
    }

    func testSignedQuarterTurnsKeepTheirWorldAxisMeaningFromEveryCameraOctant() throws {
        let selection = BlockSelection(.zero, .init(x: 3, y: 3, z: 3))
        let center = SIMD3<Double>(repeating: 2)
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 where x != 0 || y != 0 || z != 0 {
                    let toward = simd_normalize(SIMD3<Double>(Double(x) + (x == 0 && z == 0 ? 0.001 : 0), Double(y), Double(z)))
                    for parallel in [false, true] {
                        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
                        let camera = CameraSnapshot(
                            position: center + toward * 30, forward: -SIMD3<Float>(toward), aspect: 4 / 3, inputAt: nil, orthographicSpan: parallel ? 30 : nil)
                        view.update(camera: camera, selection: selection)
                        XCTAssertNotNil(view.projection)
                        var turns: [(BlockAxis, Int)] = []
                        view.rotateBlocks = { turns.append(($0, $1)) }
                        for axis in BlockAxis.allCases {
                            view.selectAxis(axis)
                            let row = view.quarterTurns.filter { $0.axis == axis }
                            XCTAssertEqual(row.map(\.quarters), [1, -1])
                            for turn in row {
                                view.mouseDown(with: try event(.leftMouseDown, turn.point))
                                view.mouseUp(with: try event(.leftMouseUp, turn.point))
                                XCTAssertEqual(turns.last?.0, axis)
                                XCTAssertEqual(turns.last?.1, turn.quarters)
                            }
                        }
                    }
                }
            }
        }
    }

    func testHeadHandleTiltsWithoutTurningTheBodyAndCancellationRejectsLateRelease() throws {
        let view = gizmo(try EntityPose(entity()))
        let look = try XCTUnwrap(view.projection?.look)
        var values: [SIMD2<Double>] = []
        var finishes = 0
        view.rotate = { values.append($0) }
        view.finished = { finishes += 1 }
        view.mouseDown(with: try event(.leftMouseDown, look.point))
        XCTAssertNotNil(view.lookDrag)
        XCTAssertNil(view.ringDrag)
        let end = CGPoint(x: look.point.x + 26, y: look.point.y + 45)
        view.mouseUp(with: try event(.leftMouseUp, end))
        let angles = try XCTUnwrap(values.last)
        XCTAssertLessThan(angles.y, 0)
        XCTAssertEqual(angles.x, 37.125)
        XCTAssertEqual(finishes, 1)
        view.mouseDown(with: try event(.leftMouseDown, look.point))
        view.cancelGesture()
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(finishes, 1)
    }

    func testSnappedHeadDragKeepsTheExactBodyFacingInBothProjections() throws {
        let pose = EntityPose(try entity(yaw: 37.125))
        for parallel in [false, true] {
            for shift in [false, true] {
                let view = gizmo(pose, orthographic: parallel)
                let camera = try XCTUnwrap(view.projection?.camera)
                view.update(camera: camera, selection: nil, pose: pose, snap: true)
                let look = try XCTUnwrap(view.projection?.look)
                var result: SIMD2<Double>?
                view.rotate = { result = $0 }
                view.mouseDown(with: try event(.leftMouseDown, look.point))
                view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: look.point.x + 46, y: look.point.y + 70), modifiers: shift ? [.shift] : []))
                let angles = try XCTUnwrap(result)
                XCTAssertEqual(angles.x, pose.yaw)
                XCTAssertNotEqual(angles.y, pose.pitch)
                XCTAssertEqual(angles.y.truncatingRemainder(dividingBy: shift ? 5 : 15), 0, accuracy: 0.00001)
            }
        }
    }

    func testHeadDragUsesTheModelsNativePitchLimitsAfterSnapping() throws {
        let pose = try EntityPose(entity())
        for bounds: ClosedRange<Double> in [-25...45, -22.5...25] {
            for upward in [false, true] {
                let view = gizmo(pose)
                let camera = try XCTUnwrap(view.projection?.camera)
                view.update(camera: camera, selection: nil, pose: pose, pitchRange: bounds, snap: true)
                let point = try XCTUnwrap(view.projection?.look?.point)
                var result: SIMD2<Double>?
                view.rotate = { result = $0 }
                view.mouseDown(with: try event(.leftMouseDown, point))
                view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: point.x, y: point.y + (upward ? -10000 : 10000))))
                let angles = try XCTUnwrap(result)
                XCTAssertEqual(angles.x, pose.yaw)
                XCTAssertEqual(angles.y, upward ? bounds.upperBound : bounds.lowerBound)
            }
        }
    }

    func testHeadHandleRespondsToReversalImmediatelyAfterOvershootingEitherLimit() throws {
        for direction in [-1.0, 1.0] {
            let bounds = -25.0...45.0
            let limit = direction > 0 ? bounds.lowerBound : bounds.upperBound
            let pose = try EntityPose(entity(pitch: direction > 0 ? -70 : 70))
            let view = gizmo(pose)
            let camera = try XCTUnwrap(view.projection?.camera)
            view.update(camera: camera, selection: nil, pose: pose, pitchRange: bounds, snap: false)
            let look = try XCTUnwrap(view.projection?.look)
            let press = CGPoint(x: look.point.x + 10, y: look.point.y)
            XCTAssertTrue(view.hitTest(press) === view)
            var angles: [SIMD2<Double>] = []
            var finishes = 0
            view.rotate = { angles.append($0) }
            view.finished = { finishes += 1 }
            view.mouseDown(with: try event(.leftMouseDown, press))
            let beyond = CGPoint(x: press.x, y: press.y + 280 * direction)
            view.mouseDragged(with: try event(.leftMouseDragged, beyond))
            XCTAssertEqual(angles.last, SIMD2(pose.yaw, limit))
            let reverse = CGPoint(x: beyond.x + 24, y: beyond.y - 2 * direction)
            view.mouseDragged(with: try event(.leftMouseDragged, reverse))
            XCTAssertEqual(angles.last, SIMD2(pose.yaw, limit + direction))
            view.mouseUp(with: try event(.leftMouseUp, reverse))
            XCTAssertEqual(angles.count, 2)
            XCTAssertEqual(finishes, 1)
        }
    }

    func testOffsetHeadTiltsAroundItsOwnFixedPivot() throws {
        let pose = EntityPose(try entity(yaw: 37.125))
        let view = gizmo(pose)
        let camera = try XCTUnwrap(view.projection?.camera)
        let head = SIMD3<Double>(0.8, 1.2, 0.4)
        view.update(
            camera: camera, selection: nil, pose: pose, snap: false,
            head: .init(origin: head, forward: SIMD3(0, 0, -1), positivePitch: SIMD3(0, -1, 0)))
        let projection = try XCTUnwrap(view.projection)
        let look = try XCTUnwrap(projection.look)
        var result: SIMD2<Double>?
        view.rotate = { result = $0 }
        view.mouseDown(with: try event(.leftMouseDown, look.point))
        let cursor = CGPoint(x: look.point.x + 80, y: look.point.y + 45)
        let expected = pose.pitch - 22.5
        view.mouseUp(with: try event(.leftMouseUp, cursor))
        let actual = try XCTUnwrap(result)
        XCTAssertEqual(actual.x, pose.yaw)
        XCTAssertEqual(actual.y, expected, accuracy: 0.00001)
        XCTAssertEqual(look.anchor, projection.project(head))
    }

    func testHorseHeadLeverFollowsThePresentedTiltOnBothSidesOfTheCamera() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = try XCTUnwrap(value.entities).map { node in
            guard case .compound(var fields) = node else { return node }
            fields["Rotation"] = .list(type: 5, [.float(0), .float(25)])
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        let pose = EntityPose(source)
        let pivot = try XCTUnwrap(EntityHeadPose.read(source, models: models).origin)
        editing.setApplyImmediately(false)
        editing.select(source)
        await editing.waitForSelection()
        session.startSelecting()
        session.input.active = true
        session.entityTransform.snap = false
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        let view = viewport.gizmo

        @MainActor func modelHeadY(_ entity: WorldEntity, camera: CameraSnapshot) throws -> Float {
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            let root = try XCTUnwrap(models.parts[appearance.layer])
            let joint = try XCTUnwrap(
                ArticulatedModel.anchor(root, name: "head_parts", data: entity.data, riding: appearance.riding, headYaw: appearance.headYaw))
            let vertex = (appearance.modelTransform(entity) ?? matrix_identity_float4x4) * joint * SIMD4<Float>(0, 0, -8, 1)
            let placed = appearance.placement(yaw: appearance.bodyYaw).point(SIMD3(vertex.x, vertex.y, vertex.z))
            return try XCTUnwrap(camera.project(entity.position + SIMD3<Double>(placed))).y
        }

        let views: [(SIMD3<Double>, Double)] = [(SIMD3(0, 1, 9), -1), (SIMD3(0, 10, -2), -1), (SIMD3(0, 10, 2), 1)]
        for (offset, pitchSign) in views {
            let camera = CameraSnapshot(
                position: pivot + offset, forward: simd_normalize(SIMD3<Float>(-offset)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 14)
            viewport.updateGizmo(camera: camera)
            let before = try XCTUnwrap(view.projection?.look)
            view.mouseDown(with: try event(.leftMouseDown, before.point))
            XCTAssertNotNil(view.lookDrag)
            let lifted = CGPoint(x: before.point.x, y: before.point.y + 18)
            view.mouseDragged(with: try event(.leftMouseDragged, lifted))
            viewport.updateGizmo(camera: camera)
            XCTAssertEqual(view.projection?.look?.point, before.point)

            await editing.previewWork.wait()
            let shown = try XCTUnwrap(editing.presentedPreview?.proposal.displayedEntity)
            XCTAssertEqual(EntityPose(shown).yaw, pose.yaw)
            XCTAssertEqual(EntityPose(shown).pitch, pose.pitch + pitchSign * 9)
            XCTAssertGreaterThan(try modelHeadY(shown, camera: camera), try modelHeadY(source, camera: camera))
            viewport.updateGizmo(camera: camera)
            let after = try XCTUnwrap(view.projection?.look)
            XCTAssertEqual(after.anchor, before.anchor)
            XCTAssertGreaterThan(after.point.y, before.point.y)

            XCTAssertTrue(view.cancelGesture())
            await editing.previewWork.wait()
            XCTAssertNil(editing.preview)
            XCTAssertEqual(editing.sceneEntity, source)
        }
        await session.shutdown()
    }

    func testEndOnAxesAreHiddenAndExtremeMouseMovementCannotFlingTheObject() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(position: SIMD3(0, 0, -20), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: BlockSelection(.zero, .zero))
        XCTAssertFalse(view.handles.contains { $0.axis == 2 })
        XCTAssertNil(view.projection?.translation(axis: 2, origin: .zero, displacement: CGPoint(x: 1, y: 1)))
        let handle = try XCTUnwrap(view.handles.first)
        let point = handle.end
        var positions: [SIMD3<Double>] = []
        view.move = { _, position in positions.append(position) }
        view.mouseDown(with: try event(.leftMouseDown, point))
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: point.x + 1_000_000, y: point.y + 1_000_000)))
        let position = try XCTUnwrap(positions.last)
        XCTAssertEqual(abs(position[handle.axis]), 512)
        for axis in 0..<3 where axis != handle.axis { XCTAssertEqual(position[axis], 0) }
    }

    func testOneConstraintSolverKeepsTheGrabbedPointUnderTheCursorInPerspectiveAndOrthographicViews() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let anchor = SIMD3<Double>(120, -30, -80)
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 where x != 0 || y != 0 || z != 0 {
                    let toward = simd_normalize(SIMD3<Double>(Double(x) + (x == 0 && z == 0 ? 0.001 : 0), Double(y), Double(z)))
                    for parallel in [false, true] {
                        let camera = CameraSnapshot(
                            position: anchor + toward * 50, forward: -SIMD3<Float>(toward), aspect: 1.6, inputAt: nil, orthographicSpan: parallel ? 60 : nil)
                        let projection = try XCTUnwrap(GizmoProjection(camera: camera, bounds: bounds, center: anchor, extent: 1, pose: nil, pitch: false))
                        for axes in [[0], [1], [2], [0, 1], [0, 2], [1, 2]] {
                            let start = projection.ray(at: CGPoint(x: 813, y: 509))
                            guard
                                let constraint = ConstraintDrag(
                                    anchor: anchor, axes: axes, facing: toward, rayOrigin: start.origin, rayDirection: start.direction)
                            else { continue }
                            var desired = SIMD3<Double>.zero
                            for axis in axes { desired[axis] = 3.25 + Double(axis) }
                            let target = try XCTUnwrap(projection.project(constraint.grabbed + desired))
                            let ray = projection.ray(at: target)
                            let offset = try XCTUnwrap(constraint.offset(origin: ray.origin, direction: ray.direction))
                            let actual = try XCTUnwrap(projection.project(constraint.grabbed + offset))
                            XCTAssertLessThan(hypot(actual.x - target.x, actual.y - target.y), 0.5, "\(axes) · \(toward) · \(parallel)")
                        }
                    }
                }
            }
        }
    }

    func testLargeSelectionArrowsUseTheVisibleCenterEvenWhenItsLowerCornerIsBehindTheCamera() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let selection = BlockSelection(.zero, .init(x: 255, y: 255, z: 255))
        let center = SIMD3<Double>(repeating: 128)
        let camera = CameraSnapshot(position: center + SIMD3(8, 12, -10), forward: simd_normalize(SIMD3<Float>(-8, -12, 10)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: selection)
        XCTAssertEqual(view.handles.count, 3)
        for handle in view.handles {
            var moved: SIMD3<Double>?
            view.move = { _, position in moved = position }
            let d = CGPoint(x: handle.end.x - handle.start.x, y: handle.end.y - handle.start.y)
            view.mouseDown(with: try event(.leftMouseDown, handle.end))
            view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: handle.end.x + d.x, y: handle.end.y + d.y)))
            XCTAssertNotEqual(try XCTUnwrap(moved)[handle.axis], 0)
        }
    }

    func testAttachedEntitiesUseQuarterTurnsAndFixedKnotsStillHaveMoveArrows() throws {
        let pose = try EntityPose(entity())
        let view = gizmo(pose)
        let camera = try XCTUnwrap(view.projection?.camera)
        for axes: Set<BlockAxis> in [[.y], Set(BlockAxis.allCases), []] {
            view.update(camera: camera, selection: nil, pose: pose, pitch: false, rotationAxes: axes, discrete: true)
            XCTAssertEqual(view.quarterTurns.count, axes.count * 2)
            XCTAssertTrue(view.projection?.rings.allSatisfy { !$0.continuous } == true)
            XCTAssertEqual(view.handles.count, 3)
        }
    }
    func testClickingAnAxisTabWithoutDraggingDoesNotCreateAnEdit() throws {
        let view = gizmo(try EntityPose(entity()))
        let handles = view.handles
        var moves = 0
        var finishes = 0
        view.move = { _, _ in moves += 1 }
        view.finished = { finishes += 1 }
        for handle in handles {
            let point = CGPoint(x: (handle.start.x + handle.end.x) / 2, y: (handle.start.y + handle.end.y) / 2)
            view.mouseDown(with: try event(.leftMouseDown, point))
            view.mouseUp(with: try event(.leftMouseUp, point))
        }
        XCTAssertEqual(moves, 0)
        XCTAssertEqual(finishes, 0)
    }
    func testClassicMoveAxesShareTheModelCenterAndDraggingFollowsTheWorldAxis() throws {
        for orthographic in [false, true] {
            let view = gizmo(try EntityPose(entity()), orthographic: orthographic)
            let projection = try XCTUnwrap(view.projection)
            var positions: [SIMD3<Double>] = []
            view.move = { _, position in positions.append(position) }
            for handle in view.handles {
                let point = handle.end
                let d = SIMD2(Double(handle.end.x - handle.start.x), Double(handle.end.y - handle.start.y))
                let center = try XCTUnwrap(projection.project(projection.center))
                XCTAssertEqual(handle.start.x, center.x, accuracy: 0.0001)
                XCTAssertEqual(handle.start.y, center.y, accuracy: 0.0001)
                var step = SIMD3<Double>.zero
                step[handle.axis] = 1
                let positive = try XCTUnwrap(projection.project(projection.center + step))
                XCTAssertGreaterThan(simd_dot(simd_normalize(d), simd_normalize(SIMD2(positive.x - center.x, positive.y - center.y))), 0.999)
                view.mouseMoved(with: try event(.mouseMoved, point))
                XCTAssertTrue(view.hoveredHandle)
                view.mouseDown(with: try event(.leftMouseDown, point))
                XCTAssertNil(view.ringDrag)
                view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: point.x + d.x * 2, y: point.y + d.y * 2)))
                let position = try XCTUnwrap(positions.last)
                let start = try XCTUnwrap(projection.project(projection.center))
                let end = try XCTUnwrap(projection.project(projection.center + position))
                let actual = SIMD2(Double(end.x - start.x), Double(end.y - start.y))
                XCTAssertGreaterThan(simd_dot(simd_normalize(actual), simd_normalize(d)), 0.999)
                for axis in 0..<3 where axis != handle.axis { XCTAssertEqual(position[axis], 0) }
            }
            XCTAssertEqual(view.handles.count, 3)
        }
    }

    func testMoveAxesUseVisualBoundsForEntitiesBlocksAndAnOffsetRotationPivot() throws {
        let box = OutlineBox(lower: SIMD3<Double>(-1, 0, -2), upper: SIMD3<Double>(3, 4, 2))
        let center = SIMD3<Double>(1, 2, 0)
        let selection = BlockSelection(.init(x: -1, y: 0, z: -2), .init(x: 2, y: 3, z: 1))
        let camera = CameraSnapshot(position: center + SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 4 / 3, inputAt: nil)
        for entity in [false, true] {
            let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            view.update(
                camera: camera, selection: entity ? nil : selection, pose: entity ? EntityPose(try self.entity()) : nil,
                pivot: entity ? nil : SIMD3(-1, 0, -2), box: box)
            let projection = try XCTUnwrap(view.projection)
            let expected = try XCTUnwrap(projection.project(center))
            XCTAssertEqual(view.handles.count, 3)
            for handle in view.handles {
                XCTAssertEqual(handle.start.x, expected.x, accuracy: 0.0001)
                XCTAssertEqual(handle.start.y, expected.y, accuracy: 0.0001)
            }
        }
    }

    func testStationarySelectionDoesNotInvalidateTheGizmoOnEveryDisplayFrame() throws {
        let view = gizmo()
        let projection = try XCTUnwrap(view.projection)
        view.needsDisplay = false
        view.update(camera: projection.camera, selection: BlockSelection(.zero, .init(x: 2, y: 3, z: 1)))
        XCTAssertFalse(view.needsDisplay)
    }

    func testSingleBlockQuarterTurnsAndMovementArrowsRemainDistinct() throws {
        let selection = BlockSelection(.zero, .zero)
        let center = SIMD3<Double>(repeating: 0.5)
        for orthographic in [false, true] {
            let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            let camera = CameraSnapshot(
                position: center + SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)),
                aspect: 1.6, inputAt: nil, orthographicSpan: orthographic ? 12 : nil)
            view.update(camera: camera, selection: selection)
            XCTAssertTrue(view.quarterTurns.isEmpty)
            view.selectAxis(.y)
            XCTAssertEqual(view.quarterTurns.count, 2)
            for turn in view.quarterTurns {
                view.mouseMoved(with: try event(.mouseMoved, turn.point))
                XCTAssertEqual(view.hoveredTurn, turn)
                XCTAssertFalse(view.hoveredHandle)
                view.mouseDown(with: try event(.leftMouseDown, turn.point))
                XCTAssertTrue(view.isDragging)
                XCTAssertNil(view.ringDrag)
                view.cancelGesture()
            }
            for handle in view.handles {
                view.mouseMoved(with: try event(.mouseMoved, handle.end))
                XCTAssertEqual(view.hoveredAxis, handle.axis)
                XCTAssertTrue(view.hoveredHandle)
                view.mouseDown(with: try event(.leftMouseDown, handle.end))
                XCTAssertNil(view.ringDrag)
                XCTAssertTrue(view.isDragging)
                view.cancelGesture()
            }
        }
    }
    func testRotationGrabbersStayAccessibleWhenALargeSelectionIsBehindThem() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        parent.addSubview(view)
        let selection = BlockSelection(.zero, .init(x: 63, y: 63, z: 63))
        let center = SIMD3<Double>(repeating: 32)
        let camera = CameraSnapshot(position: center + SIMD3(30, 10, -100), forward: simd_normalize(SIMD3<Float>(-30, -10, 100)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: selection)
        let projection = try XCTUnwrap(view.projection)
        view.selectAxis(.y)
        let turn = try XCTUnwrap(view.quarterTurns.first)
        XCTAssertTrue(view.hitTest(turn.point) === view)
        view.mouseDown(with: try event(.leftMouseDown, turn.point))
        XCTAssertTrue(view.isDragging)
        view.cancelGesture()
        XCTAssertNil(view.hitTest(try XCTUnwrap(projection.project(center))))
    }

    private func entity(yaw: Double = 37.125, pitch: Double = 0) throws -> WorldEntity {
        try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, 4]),
                            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 6, [.double(yaw), .double(pitch)]),
                        ])
                    ])
            ).first)
    }
    private func event(_ type: NSEvent.EventType, _ point: CGPoint, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: modifiers, timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
    private func gizmo(_ pose: EntityPose? = nil, orthographic: Bool = false) -> PlacementGizmo {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(
            position: SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -6.4, 8)), aspect: 4 / 3, inputAt: nil,
            orthographicSpan: orthographic ? 14 : nil)
        view.update(camera: camera, selection: pose == nil ? BlockSelection(.zero, .init(x: 2, y: 3, z: 1)) : nil, pose: pose, snap: pose == nil)
        return view
    }

    func testFacingDiscIsAtTheFeetAndLookHandleReplacesThePitchRing() throws {
        let pose = EntityPose(try entity(yaw: 123.456789123, pitch: 17.25))
        XCTAssertEqual(pose.yaw, 123.456789123, accuracy: 1e-12)
        let view = gizmo(pose)
        let projection = try XCTUnwrap(view.projection)
        XCTAssertEqual(projection.rings.first?.plane.center, pose.position)
        XCTAssertEqual(try XCTUnwrap(projection.rings.first?.value), pose.yaw, accuracy: 1e-8)
        let look = try XCTUnwrap(projection.look)
        XCTAssertEqual(look.anchor, projection.project(pose.position + SIMD3(0, 0.6, 0)))
        XCTAssertEqual(look.rect.size, CGSize(width: 28, height: 28))
        XCTAssertEqual(projection.rings.map(\.axis), [1])
        XCTAssertTrue(projection.rings.allSatisfy(\.continuous))
        view.update(camera: projection.camera, selection: nil, pose: pose, pitch: false)
        XCTAssertEqual(view.projection?.rings.map(\.axis), [1])
        XCTAssertNil(view.projection?.look)
    }

    func testAttachedTabsKeepTheModelCenterGrabbableAndMoveOnlyTheirAxis() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let parent = NSView(frame: view.frame)
        parent.addSubview(view)
        let selection = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let center = SIMD3<Double>(repeating: 8)
        let camera = CameraSnapshot(position: center + SIMD3(25, 27, -28), forward: simd_normalize(SIMD3<Float>(-25, -27, 28)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: selection, rotationAxes: [])
        let projection = try XCTUnwrap(view.projection)
        XCTAssertTrue(projection.rings.isEmpty)
        var values: [SIMD3<Double>] = []
        var finishes = 0
        view.move = { _, position in values.append(position) }
        view.finished = { finishes += 1 }
        for handle in view.handles {
            let start = CGPoint(x: (handle.start.x + handle.end.x) / 2, y: (handle.start.y + handle.end.y) / 2)
            XCTAssertTrue(view.hitTest(start) === view)
            view.mouseDown(with: try event(.leftMouseDown, start))
            XCTAssertTrue(view.isDragging)
            XCTAssertNil(view.ringDrag)
            let end = CGPoint(x: start.x + (handle.end.x - handle.start.x) * 2 + 17, y: start.y + (handle.end.y - handle.start.y) * 2 - 13)
            view.mouseUp(with: try event(.leftMouseUp, end))
            let actual = try XCTUnwrap(values.last)
            XCTAssertNotEqual(actual[handle.axis], 0)
            for axis in 0..<3 where axis != handle.axis { XCTAssertEqual(actual[axis], 0) }
            XCTAssertFalse(view.isDragging)
        }
        XCTAssertEqual(finishes, 3)
        let projected = try XCTUnwrap(projection.project(center))
        XCTAssertNil(view.hitTest(projected), "Dragging the model must reach the viewport instead of an axis")
    }

    func testAnUnavailableRingCannotRemainHighlightedOrStartRotation() throws {
        let view = gizmo()
        let projection = try XCTUnwrap(view.projection)
        view.selectAxis(.x)
        let unavailable = try XCTUnwrap(view.quarterTurns.first { $0.axis == .x })
        view.mouseMoved(with: try event(.mouseMoved, unavailable.point))
        XCTAssertEqual(view.hoveredTurn, unavailable)
        view.update(camera: projection.camera, selection: BlockSelection(.zero, .init(x: 2, y: 3, z: 1)), rotationAxes: [.y])
        XCTAssertNil(view.hoveredAxis)
        XCTAssertNil(view.hoveredTurn)
        XCTAssertEqual(view.projection?.rings.map(\.axis), [1])
        view.mouseMoved(with: try event(.mouseMoved, unavailable.point))
        XCTAssertNotEqual(view.hoveredAxis, 0)
        view.mouseDown(with: try event(.leftMouseDown, unavailable.point))
        XCTAssertNil(view.ringDrag)
        XCTAssertFalse(view.isDragging)
    }

    func testFinalMouseUpRotatesOnceAndCancellationRejectsLateRotation() throws {
        let pose = EntityPose(try entity())
        let view = gizmo(pose)
        let projection = try XCTUnwrap(view.projection)
        let ring = try XCTUnwrap(projection.rings.first { $0.axis == 1 })
        var values: [SIMD2<Double>] = []
        var finishes = 0
        view.rotate = { values.append($0) }
        view.finished = { finishes += 1 }
        view.mouseDown(with: try event(.leftMouseDown, ring.grabber))
        XCTAssertEqual(view.ringDrag?.ring.axis, 1)
        let end = try XCTUnwrap(projection.project(ring.plane.point(at: ring.grabberAngle + 23.25 * Double.pi / 180, radius: 1.1)))
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(try XCTUnwrap(values.last).x, pose.yaw + 23.25, accuracy: 0.0001)
        XCTAssertEqual(finishes, 1)
        view.mouseDown(with: try event(.leftMouseDown, ring.grabber))
        view.cancelGesture()
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(finishes, 1)
    }

    func testShiftSnappingAndFrozenCameraDoNotChangeTheStartingRotation() throws {
        let pose = EntityPose(try entity())
        let view = gizmo(pose, orthographic: true)
        let projection = try XCTUnwrap(view.projection)
        let ring = try XCTUnwrap(projection.rings.first { $0.axis == 1 })
        var value = SIMD2<Double>.zero
        view.rotate = { value = $0 }
        view.mouseDown(with: try event(.leftMouseDown, ring.grabber))
        let moved = CameraSnapshot(position: SIMD3(50, 7, -8), forward: projection.camera.forward, aspect: 4 / 3, inputAt: nil)
        view.update(camera: moved, selection: nil, pose: pose)
        XCTAssertEqual(view.projection?.camera.position, projection.camera.position)
        let end = try XCTUnwrap(projection.project(ring.plane.point(at: ring.grabberAngle + 23.25 * Double.pi / 180, radius: 1.1)))
        view.mouseDragged(with: try event(.leftMouseDragged, end, modifiers: [.shift]))
        XCTAssertEqual(value.x, pose.yaw + 25, accuracy: 0.0001)
        view.cancelGesture()
    }

    func testAChangedSelectionRejectsTheOldRingReleaseEvenInTheSameDocument() throws {
        let pose = EntityPose(try entity())
        let view = gizmo(pose)
        let projection = try XCTUnwrap(view.projection)
        let document = NSObject()
        view.update(camera: projection.camera, selection: nil, pose: pose, target: .init(document: ObjectIdentifier(document), selection: 1, player: nil))
        let ring = try XCTUnwrap(view.projection?.rings.first { $0.axis == 1 })
        var changes = 0
        var finishes = 0
        view.rotate = { _ in changes += 1 }
        view.finished = { finishes += 1 }
        view.mouseDown(with: try event(.leftMouseDown, ring.grabber))
        view.update(camera: projection.camera, selection: nil, pose: pose, target: .init(document: ObjectIdentifier(document), selection: 2, player: nil))
        let end = try XCTUnwrap(projection.project(ring.plane.point(at: ring.grabberAngle + Double.pi / 3)))
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(finishes, 0)
        XCTAssertNil(view.ringDrag)
    }

    func testAChangedTargetRejectsMouseUpBeforeTheNextDisplayFrame() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entities = try WorldEntity.read(.list(type: 10, try XCTUnwrap(fixture.value.entities)))
        editing.select(entities[0])
        session.input.active = true
        session.input.prefersLook = false
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        let view = try XCTUnwrap(viewport.subviews.first { $0 is PlacementGizmo } as? PlacementGizmo)
        let pose = EntityPose(entities[0])
        let center = pose.position + SIMD3(0, 0.6, 0)
        let camera = CameraSnapshot(position: center + SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 4 / 3, inputAt: nil)
        view.update(
            camera: camera, selection: nil, pose: pose, snap: false,
            target: .init(document: ObjectIdentifier(editing), selection: editing.selectionModel.targetVersion, player: nil))
        let projection = try XCTUnwrap(view.projection)
        let ring = try XCTUnwrap(projection.rings.first { $0.axis == 1 })
        view.mouseDown(with: try event(.leftMouseDown, ring.grabber))
        editing.select(entities[1])
        let end = try XCTUnwrap(projection.project(ring.plane.point(at: ring.grabberAngle + Double.pi / 3, radius: 1.1)))
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertNil(editing.preview)
        XCTAssertNil(session.entityTransform.candidate)
        XCTAssertEqual(editing.selectedEntity, entities[1])
        XCTAssertNil(view.ringDrag)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testBlockWorldAxesComposeAroundOnePivotAndApplyAsOneUndo() async throws {
        let scenario = try RotationCompositionScenario()
        defer { scenario.fixture.remove() }
        try await scenario.prepare()
        await scenario.rotate(.x, quarters: 1)
        await scenario.rotate(.z, quarters: -1)
        try scenario.verifyPreview()
        await scenario.apply()
        try await scenario.undoAndVerify()
        await scenario.fixture.session.shutdown()
    }

    func testMixedSelectionTiltCanBeAppliedImmediatelyAndUndoRestoresItsOriginal() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let selection = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 4, y: 2, z: 4))
        editing.select(selection)
        editing.setApplyImmediately(false)
        let before = await editing.document.snapshot().stateDigest
        editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertNotNil(editing.preview)
        editing.blockTransform.rotate(around: .x, quarters: 1, from: editing.blockTransform.rotation, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let after = await editing.document.snapshot().stateDigest
        XCTAssertEqual(after, before)
        await fixture.session.shutdown()
    }

    func testGizmoRendersHoverScaleAndActiveAngleWithoutOpeningAWindow() throws {
        let view = gizmo(EntityPose(try entity()))
        let projection = try XCTUnwrap(view.projection)
        let ring = try XCTUnwrap(projection.rings.first { $0.axis == 1 })
        try snapshot(view, name: "rotation-idle")
        view.mouseMoved(with: try event(.mouseMoved, ring.grabber))
        XCTAssertEqual(view.hoveredAxis, 1)
        try snapshot(view, name: "rotation-hover")
        view.mouseDown(with: try event(.leftMouseDown, ring.grabber))
        let end = try XCTUnwrap(projection.project(ring.plane.point(at: ring.grabberAngle + Double.pi / 3, radius: 1.1)))
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        XCTAssertEqual(view.ringDrag?.amount ?? 0, 60, accuracy: 0.0001)
        try snapshot(view, name: "rotation-active")
        view.cancelGesture()
        let blockView = gizmo()
        XCTAssertEqual(blockView.projection?.rings.map(\.axis), [0, 1, 2])
        XCTAssertTrue(try XCTUnwrap(blockView.projection).rings.allSatisfy { !$0.continuous })
        try snapshot(blockView, name: "rotation-blocks")
    }

    func testOnlyTheChosenAxisExposesBackgroundFreeActionsInsideTheScene() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 1040, height: 600))
        let camera = CameraSnapshot(position: SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 1040 / 600, inputAt: nil)
        let area = CGRect(x: 320, y: 0, width: 400, height: 600)
        view.update(camera: camera, selection: BlockSelection(.zero, .zero), controlBounds: area)
        XCTAssertTrue(view.quarterTurns.isEmpty)
        XCTAssertNil(view.mirrorRect)
        for axis in BlockAxis.allCases {
            view.selectAxis(axis)
            XCTAssertEqual(view.quarterTurns.map(\.axis), [axis, axis])
            XCTAssertEqual(view.quarterTurns.map(\.quarters), [1, -1])
            XCTAssertNotNil(view.mirrorRect)
            XCTAssertNil(view.rotationTitleRect)
            for rect in view.rotationControlRects { XCTAssertTrue(area.insetBy(dx: 12, dy: 12).contains(rect)) }
        }
    }

    func testHeadTiltControlIsSeparateFromMoveArrowsAndHorizontalDragDoesNotEdit() throws {
        let view = gizmo(try EntityPose(entity(pitch: 35)))
        let look = try XCTUnwrap(view.projection?.look)
        for handle in view.handles {
            XCTAssertFalse(look.rect.insetBy(dx: -10, dy: -10).contains(handle.end))
        }
        var edits = 0
        view.rotate = { _ in edits += 1 }
        view.mouseDown(with: try event(.leftMouseDown, look.point))
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: look.point.x + 60, y: look.point.y)))
        XCTAssertEqual(edits, 0)
        for dark in [false, true] {
            let backdrop = GizmoTestBackdrop(frame: view.bounds, dark: dark)
            backdrop.addSubview(view)
            try snapshot(backdrop, name: dark ? "gizmo-head-dark" : "gizmo-head-light")
            view.removeFromSuperview()
        }
        let block = gizmo()
        for dark in [false, true] {
            let backdrop = GizmoTestBackdrop(frame: block.bounds, dark: dark)
            backdrop.addSubview(block)
            try snapshot(backdrop, name: dark ? "gizmo-matrix-dark" : "gizmo-matrix-light")
            block.removeFromSuperview()
        }
    }

    private func snapshot(_ view: NSView, name: String) throws {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        XCTAssertTrue((0..<bitmap.pixelsHigh * bitmap.bytesPerRow).contains { pixels[$0] != 0 })
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
    }
}

@MainActor private final class RotationCompositionScenario {
    let fixture: EditorFeedbackFixture
    private let selection = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 6, y: 3, z: 5))
    private var editing: EditingSession!
    private var source: CapturedSelection?
    private var pivot: SIMD3<Double> { selection.lower.vector + GridOrientation.identity.pivot(size: selection.dimensions) }

    init() throws { fixture = try EditorFeedbackFixture() }

    func prepare() async throws {
        await fixture.open()
        editing = try XCTUnwrap(fixture.session.editing)
        editing.select(selection)
        source = try await editing.document.readSelection(try XCTUnwrap(editing.selectionRequest))
    }

    func rotate(_ axis: BlockAxis, quarters: Int) async {
        editing.blockTransform.rotate(around: axis, quarters: quarters, from: editing.blockTransform.rotation, in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertEqual(editing.blockTransform.pivot, pivot)
    }

    func verifyPreview() throws {
        let shown = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(shown.clipboard.objects[0].data["CustomChest"], source?.value.objects[0].data["CustomChest"])
        XCTAssertEqual(shown.clipboard.objects[0].data["Items"], .list(type: 10, []))
    }

    func apply() async {
        editing.brushModel.applyImmediately = true
        editing.blockTransform.finish(in: editing)
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
    }

    func undoAndVerify() async throws {
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(SelectionRequest(selection: selection))
        let source = try XCTUnwrap(source)
        XCTAssertEqual(restored.value.size, source.value.size)
        XCTAssertEqual(restored.value.indices, source.value.indices)
        XCTAssertEqual(restored.value.objects, source.value.objects)
        XCTAssertEqual(restored.value.entities, source.value.entities)
    }
}

@MainActor private final class GizmoTestBackdrop: NSView {
    let dark: Bool
    init(frame: CGRect, dark: Bool) {
        self.dark = dark
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        (dark ? NSColor(calibratedWhite: 0.14, alpha: 1) : NSColor(calibratedWhite: 0.95, alpha: 1)).setFill()
        bounds.fill()
    }
}
