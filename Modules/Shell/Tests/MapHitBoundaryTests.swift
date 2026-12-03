import AppKit
import Assets
import Document
import Editing
import Formats
import Maps
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapHitBoundaryTests: XCTestCase {
    func testOnlyVisibleKnownTerrainAcceptsCoordinatesAtEveryPixelScale() {
        for scale in [1, 4] {
            var frame = self.frame(scale: scale)
            XCTAssertTrue(frame.containsTerrain(x: 0.125, z: 0.125))
            for unit in [SIMD2<Double>(-0.01, 0.5), SIMD2(1, 0.5), SIMD2(0.5, -0.01), SIMD2(0.5, 1), SIMD2(.nan, 0.5)] {
                XCTAssertFalse(frame.containsTerrain(x: unit.x, z: unit.y))
            }
            frame.known?[0] = 0
            XCTAssertFalse(frame.containsTerrain(x: 0.125, z: 0.125))
            frame.known?[0] = 255
            frame.depths?[0] = -1
            XCTAssertFalse(frame.containsTerrain(x: 0.125, z: 0.125))
            frame.depths?[0] = 0
            for y in 0..<scale { for x in 0..<scale { frame.pixels[(x + y * frame.imageWidth) * 4 + 3] = 0 } }
            XCTAssertFalse(frame.containsTerrain(x: 0.125, z: 0.125))
        }
    }

    func testSliceCursorAndClickSampleTheSamePointWithinAFallbackRasterCell() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openMap(.top)
        session.maps.mode = .slice
        session.maps.creatures = .off
        let revision = await editing.document.revision
        let size = CGSize(width: 160, height: 120)
        let previous = BlockPosition(x: 0, y: 0, z: 0)
        for projection in [OrthographicProjection.bottom, .west] {
            session.maps.projection = projection
            let geometry = MapGeometry(bounds: .init(.zero, .init(x: 3, y: 3, z: 3)), projection: projection, mode: .slice, plane: 2)
            let target = geometry.position(x: 1, y: 2, depth: geometry.planeDepth)
            var depths = [Int32](repeating: -1, count: 16)
            depths[1 + 2 * 4] = Int32(geometry.planeDepth)
            var pixels = Data(count: 16 * 16 * 4)
            for y in 8..<12 {
                for x in 4..<6 { pixels[(x + y * 16) * 4 + 3] = 255 }
            }
            let frame = MapFrame(
                origin: .init(x: 0, z: 0), width: 4, pixels: pixels, loaded: 1, total: 1,
                geometry: geometry, depths: depths, pixelScale: 4, documentRevision: revision)
            let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: projection, usesMetal: false)
            let region = frame.region.zoomed(by: 0.5, at: SIMD2(0.25, 0.75))
            let left = frame.region.position(SIMD2(1.25 / 4, 2.5 / 4))
            let right = frame.region.position(SIMD2(1.75 / 4, 2.5 / 4))
            let visible = region.coordinates(left)
            let gap = region.coordinates(right)
            let filledPoint = CGPoint(x: visible.x * size.width, y: visible.y * size.height)
            let transparentPoint = CGPoint(x: gap.x * size.width, y: gap.y * size.height)
            session.mapClick(previous, teleport: false, exact: true, projection: projection)
            XCTAssertNil(canvas.cursorCoordinates(at: transparentPoint, size: size, region: region))
            canvas.click(transparentPoint, size: size, region: region, teleport: false)
            XCTAssertEqual(editing.cornerA, previous)
            XCTAssertEqual(session.maps.marker, previous)
            XCTAssertEqual(canvas.cursorCoordinates(at: filledPoint, size: size, region: region), target)
            canvas.click(filledPoint, size: size, region: region, teleport: false)
            XCTAssertEqual(editing.cornerA, target)
            XCTAssertEqual(session.maps.marker, target)
        }
        await session.shutdown()
    }

    func testEntityClicksUseTheCurrentDocumentRevisionAfterMoveAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let document = editing.document
        session.maps.creatures = .dots
        let column = try await document.column(.init(x: 0, z: 0))
        let original = try XCTUnwrap(column?.entities.first)
        let version = try XCTUnwrap(original.dataVersion)
        let translated = try EntityTree.translated([original.data], by: SIMD3(8, 0, 0), dataVersion: version, scope: .entity)
        let moved = try XCTUnwrap(WorldEntity.read(.list(type: 10, translated), dataVersion: version).first)
        let edits = try EntityTransformPlan(before: original, after: moved, label: "Move cow").edits()
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 15, y: 7, z: 15)), projection: .top, mode: .surface, plane: 0)
        let size = CGSize(width: 160, height: 160)
        var revision = await document.revision
        for undo in [false, true] {
            session.openMap(.top)
            let before = undo ? moved : original
            let after = undo ? original : moved
            let change: DocumentChange
            if undo {
                change = try await document.undo(id: UUID())
            } else {
                change = try await document.edit(edits, label: "Move cow", id: UUID())
            }
            await session.maps.documentChanged(change)
            let previousCamera = session.camera.position
            let previousSelection = editing.selectionModel.snapshot
            for (entity, frameRevision, fresh) in [(before, revision, false), (after, change.revision, true)] {
                let cell = try EntityTree.block(entity.data)
                let marker = MapEntity(name: "Cow", position: cell, entity: entity)
                let frame = MapFrame(
                    origin: cell.column, width: geometry.width, pixels: Data(count: geometry.width * geometry.height * 4),
                    loaded: 1, total: 1, geometry: geometry, entities: [marker], documentRevision: frameRevision)
                let unit = frame.region.coordinates(cell.vector)
                let point = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
                let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
                canvas.click(point, size: size, region: frame.region, teleport: false)
                await editing.waitForSelection()
                if fresh {
                    XCTAssertEqual(editing.selectedEntity?.position, entity.position)
                } else {
                    XCTAssertEqual(editing.selectionModel.snapshot, previousSelection)
                }
                let expected = entity.position + SIMD3(0, 0.8, 0) - SIMD3<Double>(session.camera.forward) * 3
                canvas.click(point, size: size, region: frame.region, teleport: true)
                XCTAssertEqual(session.camera.position, fresh ? expected : previousCamera)
                XCTAssertEqual(session.maps.shown, !fresh)
            }
            revision = change.revision
        }
        await session.shutdown()
    }

    func testCanvasIgnoresUnknownEmptyOutsideAndOverlayPointsWithoutMovingCameraOrSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 1, y: 1, z: 1), extending: false)
        await editing.waitForSelection()
        session.openMap(.top)
        session.maps.creatures = .off
        let camera = AsyncTestCheckpoint(session.camera.position)
        let selection = AsyncTestCheckpoint(editing.selectionModel.snapshot)
        let marker = session.maps.marker
        let frame = AsyncTestCheckpoint(self.frame(documentRevision: await editing.document.revision))
        let size = CGSize(width: 160, height: 160)
        let point = CGPoint(x: 20, y: 20)
        for mode in 0..<4 {
            for teleport in [false, true] {
                clickCanvas(mode: mode, teleport: teleport, point: point, size: size, frame: frame.value, session: session)
                await session.maps.waitForPicking()
                XCTAssertEqual(session.camera.position, camera.value)
                XCTAssertEqual(editing.selectionModel.snapshot, selection.value)
                XCTAssertEqual(session.maps.marker, marker)
                XCTAssertTrue(session.maps.shown)
            }
        }
        for unit in [CGPoint(x: 1, y: 1), CGPoint(x: 159, y: 159)] {
            clickUnknown(unit, size: size, frame: frame.value, session: session)
        }
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, camera.value)
        XCTAssertTrue(session.maps.shown)
        session.mapClick(point, size: size, teleport: true, frame: frame.value)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, SIMD3(0.5, 17, 0.5))
        XCTAssertTrue(session.showsScene)
        XCTAssertEqual(editing.selectionModel.snapshot, selection.value)
        await session.shutdown()
    }

    func testEmptyDoubleClickSupersedesAnEarlierPendingTerrainRead() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let document = editing.document
        let began = expectation(description: "Surface column read began")
        let gate = BrushPathReadGate(began)
        let delayed = WorldDocument(world: fixture.root) { address in
            await gate.wait()
            return try await document.source(address)
        }
        await session.maps.connect(
            store: WorldStore(world: fixture.root), materials: MaterialLibrary(textures: [], layers: [:]),
            height: WorldHeight(minimum: 0, height: 8), document: delayed, bounds: nil)
        session.openMap(.top)
        await session.maps.waitUntilIdle()
        session.maps.creatures = .off
        let camera = session.camera.position
        let selection = editing.selectionModel.snapshot
        let size = CGSize(width: 160, height: 160)
        let point = CGPoint(x: 20, y: 20)
        var frame = self.frame(documentRevision: await delayed.revision)
        frame.isApproximate = true
        let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
        canvas.click(point, size: size, region: frame.region, teleport: true)
        await fulfillment(of: [began], timeout: 3)
        let waiting = expectation(description: "Waiting for the first Surface point")
        let pending = Task {
            waiting.fulfill()
            await session.maps.waitForPicking()
        }
        await fulfillment(of: [waiting], timeout: 3)
        clickCanvas(mode: 1, teleport: true, point: point, size: size, frame: frame, session: session)
        await gate.release()
        await pending.value
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertEqual(editing.selectionModel.snapshot, selection)
        XCTAssertTrue(session.maps.shown)

        canvas.click(point, size: size, region: frame.region, teleport: true)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, SIMD3(0.5, 2, 0.5))
        await session.shutdown()
    }

    func testCoarseProjectionPicksTheWallFromThePresentedPlane() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 24, 80))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let document = editing.document
        let camera = SIMD3<Double>(2.5, 8.5, 0)
        let near = BlockPosition(x: 2, y: 8, z: 8)
        let visible = BlockPosition(x: 2, y: 8, z: 52)
        let next = BlockPosition(x: 2, y: 8, z: 68)
        let state = BlockState(name: "minecraft:glass", properties: [:])
        for wall in [near, visible, next] {
            _ = try await document.fill(BlockSelection(wall, wall), with: state, id: UUID())
        }
        await editing.refreshStatus()
        let height = WorldHeight(minimum: 0, height: 512)
        let materials = MaterialLibrary(textures: [], layers: [:])
        await session.maps.connect(store: WorldStore(world: fixture.root), materials: materials, height: height, document: document, bounds: nil)
        session.camera.position = camera
        session.maps.update(position: camera, sideVisible: false)
        session.openMap(.north)
        session.maps.chooseMode(.projection)
        session.maps.setPlane(48)
        session.maps.creatures = .off

        let coarse = LocalMapGeometry.plane(at: camera, height: height, projection: .north, projects: true, plane: 48)
        XCTAssertEqual(coarse.step, 2)
        let geometry = MapGeometry(
            bounds: BlockSelection(.zero, .init(x: 7, y: 511, z: 79)),
            projection: .north, mode: .projection, plane: 48, step: coarse.step, startsAtPlane: true)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in geometry.columns { columns[address] = try await document.column(address) }
        let raster = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: geometry.width, pixels: raster.pixels, loaded: columns.count, total: geometry.columns.count,
            geometry: geometry, depths: raster.depths, known: raster.known, documentRevision: await document.revision)
        let size = CGSize(width: 160, height: 512)
        let center = frame.region.center
        let region = MapViewRegion(center: SIMD3(center.x, center.y, 0), span: frame.region.span, projection: .north, verticalSpan: frame.region.height)
        let unit = region.coordinates(visible.vector + SIMD3(repeating: 0.5))
        let point = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
        let sample = frame.coordinates(visible)
        XCTAssertTrue(frame.containsTerrain(x: sample.x, z: sample.y))
        XCTAssertEqual(frame.position(x: sample.x, z: sample.y), visible)
        XCTAssertNil(frame.exactPosition(x: sample.x, z: sample.y))

        let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .north, usesMetal: false)
        canvas.click(point, size: size, region: region, teleport: false)
        await session.maps.waitForPicking()
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, BlockSelection(visible, visible))
        XCTAssertEqual(session.camera.position, camera)

        session.maps.setPlane(64)
        XCTAssertTrue(session.maps.acceptsPicking(in: frame))
        canvas.click(point, size: size, region: region, teleport: true)
        await session.maps.waitForPicking()
        XCTAssertNotEqual(session.camera.position, near.vector + SIMD3(0.5, 0, -1.5))
        XCTAssertNotEqual(session.camera.position, next.vector + SIMD3(0.5, 0, -1.5))
        XCTAssertEqual(session.camera.position, visible.vector + SIMD3(0.5, 0, -1.5))
        XCTAssertTrue(session.showsScene)
        await session.shutdown()
    }

    func testStaleSideFrameDoesNotDispatchTerrainClick() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let camera = SIMD3(1.5, 2.5, 1.5)
        session.camera.position = camera
        session.maps.update(position: camera, sideVisible: false)
        session.maps.creatures = .off
        let geometry = MapGeometry(
            bounds: .init(.init(x: 0, y: 0, z: 4), .init(x: 3, y: 0, z: 7)),
            projection: .north, mode: .projection, plane: 4, startsAtPlane: true)
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: geometry.width, pixels: Data(repeating: 255, count: 16), loaded: 1, total: 1,
            geometry: geometry, depths: [0, 0, 0, 0], known: Data(repeating: 255, count: 4), documentRevision: await editing.document.revision)
        let size = CGSize(width: 160, height: 40)
        let unit = frame.coordinates(.init(x: 1, y: 0, z: 4))
        let point = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
        XCTAssertTrue(frame.containsTerrain(x: unit.x, z: unit.y))
        XCTAssertFalse(session.maps.acceptsPicking(in: frame))
        let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .north, usesMetal: false)
        for teleport in [false, true] {
            canvas.click(point, size: size, region: frame.region, teleport: teleport)
            await session.maps.waitForPicking()
            XCTAssertNil(session.maps.marker)
            XCTAssertEqual(session.camera.position, camera)
        }
        await session.shutdown()
    }

    func testMapInputDoesNotDispatchClicksOverOverlayControlsOrBeyondItsVisibleBounds() throws {
        let input = MapScrollInput.Control(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        input.exclusions = [CGRect(x: 160, y: 0, width: 40, height: 40)]
        var clicks = 0
        input.click = { _, _, _, _ in clicks += 1 }
        func click(_ point: CGPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 0)
                )
                input.mouseEvent(event, at: point)
            }
        }
        try click(CGPoint(x: 180, y: 20))
        try click(CGPoint(x: -1, y: 20))
        try click(CGPoint(x: 200, y: 20))
        try click(CGPoint(x: 20, y: 100))
        XCTAssertEqual(clicks, 0)
        try click(CGPoint(x: 20, y: 20))
        XCTAssertEqual(clicks, 1)
    }

    func testNativeMapClickSelectsAfterTheIntervalAndDoubleClickKeepsTheSceneTool() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openMap(.top)
        session.maps.creatures = .off
        var frame = self.frame(documentRevision: await editing.document.revision)
        frame.known?[1] = 0
        let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
        let input = MapScrollInput.Control(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
        func configure() {
            let context = MapPointerContext(session)
            input.isCurrent = { context == MapPointerContext(session) }
            input.selection = { point, size, modifiers in
                canvas.prepareClick(point, size: size, region: frame.region, teleport: false, extending: modifiers.contains(.shift))
            }
            input.click = { point, size, count, modifiers in
                canvas.click(point, size: size, region: frame.region, teleport: count > 1, extending: modifiers.contains(.shift))
            }
        }
        let hit = CGPoint(x: 20, y: 20)
        func click(_ count: Int, at point: CGPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: count, clickCount: count,
                        pressure: 0))
                input.mouseEvent(event, at: point)
            }
        }
        configure()
        let original = editing.selectionModel.snapshot
        try click(1, at: hit)
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        await input.waitForSelection()
        await editing.waitForSelection()
        XCTAssertEqual(editing.cornerA, .init(x: 0, y: 15, z: 0))

        session.choosePointerTool(.paint)
        session.openMap(.top)
        configure()
        let before = editing.selectionModel.snapshot
        let camera = session.camera.position
        try click(1, at: hit)
        try click(2, at: CGPoint(x: 60, y: 20))
        await input.waitForSelection()
        XCTAssertTrue(session.maps.shown)
        XCTAssertEqual(editing.selectionModel.snapshot, before)
        XCTAssertEqual(session.camera.position, camera)

        try click(1, at: hit)
        try click(2, at: hit)
        await input.waitForSelection()
        XCTAssertEqual(editing.selectionModel.snapshot, before)
        XCTAssertEqual(session.camera.position, SIMD3(0.5, 17, 0.5))
        XCTAssertTrue(session.showsScene)
        XCTAssertEqual(session.selectedPointerTool, .paint)
        await session.shutdown()
    }

    func testMapClickAndPanShareOwnershipAndPanCommitsTheReleasePoint() throws {
        let input = MapScrollInput.Control(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        input.exclusions = [CGRect(x: 160, y: 0, width: 40, height: 40)]
        var clicks = 0
        var updates: [CGSize] = []
        var commits: [CGSize] = []
        input.click = { _, _, _, _ in clicks += 1 }
        input.pan = { drag in
            switch drag {
            case .changed(let offset): updates.append(offset)
            case .ended(let offset): commits.append(offset)
            case .cancelled: XCTFail("The captured map drag should finish")
            }
        }
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            input.mouseEvent(event, at: CGPoint(x: x, y: 20))
        }
        try send(.leftMouseDown, 180)
        try send(.leftMouseDragged, 140)
        try send(.leftMouseUp, 139)
        XCTAssertTrue(updates.isEmpty)
        XCTAssertTrue(commits.isEmpty)
        XCTAssertEqual(clicks, 0)
        try send(.leftMouseDown, 150)
        try send(.leftMouseDragged, 152)
        try send(.leftMouseDragged, 168)
        try send(.leftMouseUp, 173)
        XCTAssertEqual(updates, [CGSize(width: 18, height: 0)])
        XCTAssertEqual(commits, [CGSize(width: 23, height: 0)])
        XCTAssertEqual(clicks, 0)
    }

    func testMapPressEndsWithItsWindowOrItsMapView() throws {
        let input = MapScrollInput.Control(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(contentRect: input.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = input
        defer { window.contentView = nil }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]))
        var cancelled = 0
        var commits: [CGSize] = []
        var clicks = 0
        input.click = { _, _, _, _ in clicks += 1 }
        input.pan = { drag in
            if case .cancelled = drag { cancelled += 1 }
            if case .ended(let offset) = drag { commits.append(offset) }
        }
        func configure() {
            let context = MapPointerContext(session)
            input.isCurrent = { context == MapPointerContext(session) }
        }
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 0))
            input.mouseEvent(event, at: CGPoint(x: x, y: 20))
        }

        configure()
        try send(.leftMouseDown, 20)
        try send(.leftMouseDragged, 40)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertEqual(cancelled, 1)
        try send(.leftMouseDragged, 50)
        try send(.leftMouseUp, 60)
        XCTAssertTrue(commits.isEmpty)

        try send(.leftMouseDown, 20)
        session.maps.mode = .slice
        configure()
        try send(.leftMouseUp, 20)
        XCTAssertEqual(clicks, 0)
        try send(.leftMouseDown, 20)
        try send(.leftMouseDragged, 40)
        session.maps.projection = .east
        configure()
        try send(.leftMouseUp, 60)
        XCTAssertEqual(cancelled, 2)
        XCTAssertTrue(commits.isEmpty)

        try send(.leftMouseDown, 20)
        try send(.leftMouseDragged, 40)
        try send(.leftMouseUp, 60)
        XCTAssertEqual(commits, [CGSize(width: 40, height: 0)])
    }

    private func clickCanvas(mode: Int, teleport: Bool, point: CGPoint, size: CGSize, frame: MapFrame, session: DocumentSession) {
        var sample = frame
        if mode == 0 { sample.known?[0] = 0 }
        if mode == 1 {
            sample.depths?[0] = -1
            sample.pixels[3] = 0
        }
        let region = mode == 2 ? MapViewRegion(center: SIMD3(80, 0, 80), span: 4, projection: .top) : frame.region
        let canvas = MapCanvas(session: session, frame: sample, image: nil, projection: .top, usesMetal: false)
        canvas.click(point, size: size, region: region, teleport: teleport, excluding: mode == 3 ? [CGRect(x: 0, y: 0, width: 40, height: 40)] : [])
    }

    private func clickUnknown(_ point: CGPoint, size: CGSize, frame: MapFrame, session: DocumentSession) {
        var empty = frame
        empty.known = Data(repeating: 0, count: 16)
        session.mapClick(point, size: size, teleport: true, frame: empty)
    }

    private func frame(scale: Int = 1, documentRevision: UInt64? = nil) -> MapFrame {
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 3, y: 15, z: 3)), projection: .top, mode: .surface, plane: 0)
        return MapFrame(
            origin: .init(x: 0, z: 0), width: 4, pixels: Data(Array(repeating: [UInt8(80), 120, 90, 255], count: 16 * scale * scale).flatMap { $0 }),
            loaded: 1, total: 1, geometry: geometry, depths: [Int32](repeating: 0, count: 16), pixelScale: scale, known: Data(repeating: 255, count: 16),
            documentRevision: documentRevision)
    }
}
