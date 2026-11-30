import AppKit
import Assets
import Document
import Formats
import Maps
import MapsCore
import Meshing
import PixelUI
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapSessionTests: XCTestCase {
    func testMiniSurfacePicksItsReadyFrameAndKeepsItAfterClosingTheExpandedMap() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: SIMD3(8, 60, 8), sideVisible: false)
        await maps.waitUntilIdle()
        let mini = try XCTUnwrap(maps.frame)
        let point = BlockPosition(x: 1, y: 15, z: 1)
        let unit = mini.coordinates(point)
        XCTAssertGreaterThan(mini.revision, 0)
        XCTAssertEqual(maps.exactPosition(in: mini, x: unit.x, z: unit.y), point)

        maps.shown = true
        for _ in 0..<4 { maps.focus(.top) }
        maps.shown = false
        maps.returnToScene()
        await maps.waitUntilIdle()
        let diagnostics = try JSONDecoder().decode(MapDiagnostics.self, from: await maps.diagnostics())
        XCTAssertEqual(diagnostics.expanded?.published, 1)
        XCTAssertEqual(maps.frame?.documentRevision, mini.documentRevision)
        XCTAssertEqual(maps.frame?.renderID, mini.renderID)
        XCTAssertEqual(maps.exactPosition(in: mini, x: unit.x, z: unit.y), point)
        await maps.retire().value
    }

    func testPlaneInputAndItsLimitsFollowTheProjectionAxis() {
        let maps = MapSession()
        maps.chooseMode(.slice)
        for direction in OrthographicProjection.allCases {
            maps.selectProjection(direction)
            let expected = direction.depthAxis == 1 ? -2048...2047 : -30_000_000...30_000_000
            XCTAssertEqual(maps.planeRange, expected)
            maps.setPlane(Int.max)
            XCTAssertEqual(maps.effectivePlane, expected.upperBound)
            maps.setPlane(Int.min)
            XCTAssertEqual(maps.effectivePlane, expected.lowerBound)
            maps.setPlane(12)
            XCTAssertEqual(maps.effectivePlane, 12)
            maps.setPlane(nil)
            XCTAssertNil(maps.slice)
        }
    }

    func testQueuedRequestKeepsItsProjectionAndPlaneUntilAnotherRequestStarts() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        maps.update(position: SIMD3(8, 90, 8), sideVisible: false)
        maps.shown = true
        maps.chooseMode(.slice)
        maps.setPlane(1)
        maps.projection = .east
        maps.slice = 9
        await maps.waitUntilIdle()
        let original = try XCTUnwrap(maps.contents[.north]?.frame.geometry)
        XCTAssertEqual(original.projection, .north)
        XCTAssertEqual(original.plane, 1)
        XCTAssertNil(maps.contents[.east])
        maps.setPlane(2)
        await maps.waitUntilIdle()
        let updated = try XCTUnwrap(maps.contents[.east]?.frame.geometry)
        XCTAssertEqual(updated.projection, .east)
        XCTAssertEqual(updated.plane, 2)
        await maps.stop()
        await maps.finish()
    }

    func testSliceStartsWithTheSidePlaneAndChangingDirectionPreservesItsModeAndZoom() {
        let maps = MapSession()
        let camera = SIMD3<Double>(66.3, 175.4, 94.1)
        maps.update(position: camera, sideVisible: false)
        maps.shown = true
        maps.chooseMode(.slice)
        XCTAssertEqual(maps.projection, .north)
        XCTAssertEqual(maps.effectivePlane, 94)
        XCTAssertEqual(maps.region(.north).span, maps.miniSpan(.north))
        maps.setPlane(90)
        let span = maps.region(.north).span
        for direction in [OrthographicProjection.south, .west, .east, .top, .bottom, .north] {
            maps.selectProjection(direction)
            XCTAssertEqual(maps.mode, .slice)
            XCTAssertEqual(maps.projection, direction)
            XCTAssertEqual(maps.region(direction).span, span)
        }
        XCTAssertNil(maps.slice)
        XCTAssertEqual(maps.effectivePlane, 94)
    }

    func testSliceAndProjectionCoverTheWorldHeightWhenCameraIsAboveTerrain() {
        for mode in [MapMode.slice, .projection] {
            let geometry = MapGeometry.viewport(
                center: SIMD3(66, 175, 94), radius: 5.5, projection: .north,
                mode: mode, plane: 94, worldHeight: .overworld, documentBounds: nil)
            XCTAssertEqual(geometry.bounds.lower.y, -64)
            XCTAssertEqual(geometry.bounds.upper.y, 319)
        }
        let region = MapPlaneSession.region(
            at: SIMD3(66, 175, 94), height: .overworld, projection: .north,
            occupiedHeight: WorldHeight(minimum: -64, height: 145), span: 192, aspect: 0.625)
        let ground = region.coordinates(SIMD3(66, 64, 94))
        XCTAssertTrue((0...1).contains(ground.y))
        XCTAssertLessThan(region.center.y, 175)
        XCTAssertLessThanOrEqual(region.position(.zero).y, 81)
        XCTAssertGreaterThanOrEqual(region.position(SIMD2(repeating: 1)).y, -64)
    }

    func testCrossSectionKeepsGroundVisibleAboveTheWorldAndTracksLatestFlightPosition() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        for index in 0..<100 {
            maps.update(position: SIMD3(Double(index), 366, Double(index)), sideVisible: true)
            await Task.yield()
        }
        maps.update(position: SIMD3(8, 366, 8), sideVisible: true)
        await maps.waitUntilIdle()
        let frame = try XCTUnwrap(maps.crossSections[0].frame)
        let geometry = try XCTUnwrap(frame.geometry)
        XCTAssertEqual(geometry.plane, 8)
        XCTAssertEqual(geometry.bounds.lower.y, -64)
        XCTAssertEqual(geometry.bounds.upper.y, 319)
        let viewport = maps.miniRegion(at: SIMD3(8, 366, 8), projection: .north, size: CGSize(width: 1, height: 1), frame: frame)
        XCTAssertGreaterThanOrEqual(frame.region.height, viewport.height)
        XCTAssertLessThanOrEqual(viewport.position(.zero).y, Double(geometry.bounds.upper.y + 1))
        XCTAssertTrue(frame.pixels.contains { $0 != 0 })
        await maps.retire().value
    }

    func testApproximatePointPickingReadsTheExactSurface() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(
            store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: WorldHeight(minimum: 0, height: 16), document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        let resolved = expectation(description: "Exact surface point")
        XCTAssertTrue(
            maps.resolvePoint(BlockPosition(x: 1, y: 3, z: 1), projection: .top) { result in
                switch result {
                case .success(let point): XCTAssertEqual(point, BlockPosition(x: 1, y: 15, z: 1))
                case .failure(let error): XCTFail(error.localizedDescription)
                }
                resolved.fulfill()
            })
        await fulfillment(of: [resolved], timeout: 3)
        await maps.retire().value
    }

    func testPointResolutionDistinguishesEmptyDataFailureCancellationAndNotGenerated() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        for kind in 0..<4 {
            let document = WorldDocument(world: world) { _ in
                switch kind {
                case 0: return nil
                case 1: throw WorldError.invalid("Unreadable map point source")
                case 2: throw CancellationError()
                default: throw WorldError.notGenerated
                }
            }
            let maps = MapSession()
            await maps.connect(
                store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
            var received: Result<BlockPosition?, Error>?
            XCTAssertTrue(maps.resolvePoint(.init(x: 1, y: 3, z: 1), projection: .top) { received = $0 })
            await maps.waitForPicking()
            if kind == 0 {
                XCTAssertNil(try XCTUnwrap(received).get())
                XCTAssertNil(maps.pointFailure)
            } else if kind == 2 {
                XCTAssertNil(received)
                XCTAssertNil(maps.pointFailure)
            } else {
                if case .failure(let error)? = received {
                    XCTAssertNotNil(maps.pointFailure)
                    if kind == 3 { XCTAssertNil(MapIssue(error)) } else { XCTAssertTrue(error.localizedDescription.contains("Unreadable map point source")) }
                } else {
                    XCTFail("A read refusal was treated as an empty point")
                }
            }
            await maps.retire().value
        }
    }

    func testCancelledPointPickingCannotPublishItsLateRead() async throws {
        for fails in [false, true] { try await closePicking(retiring: false, fails: fails) }
    }

    func testRetiredPointPickingCannotPublishIntoTheNextDocument() async throws {
        for fails in [false, true] { try await closePicking(retiring: true, fails: fails) }
    }

    func testMapEntitySelectionSupersedesAPendingBlockPick() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let data = try XCTUnwrap(fixture.value.entities?.last)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let marker = MapEntity(name: "Cow", position: try EntityTree.block(entity.data), entity: entity)
        let began = expectation(description: "Map block read began")
        let source = DelayedMapPointSource(began: began)
        let document = WorldDocument(world: fixture.root) { try await source.read($0) }
        await session.maps.connect(
            store: WorldStore(world: fixture.root), materials: MaterialLibrary(textures: [], layers: [:]),
            height: WorldHeight(minimum: 0, height: 16), document: document, bounds: nil)
        session.openMap(.top)
        await session.maps.waitUntilIdle()
        XCTAssertTrue(session.maps.shown)
        let navigation = session.workspaceRevision
        let accepted = BlockPosition(x: 1, y: 0, z: 1)
        session.mapClick(accepted, teleport: false, exact: true, projection: .top)
        let block = BlockPosition(x: 6, y: 0, z: 6)
        session.mapClick(block, teleport: false, exact: false, projection: .top)
        await fulfillment(of: [began], timeout: 3)
        XCTAssertEqual(session.maps.marker, accepted)
        let waiting = expectation(description: "Waiting for the first map pick")
        let pointRead = Task {
            waiting.fulfill()
            await session.maps.waitForPicking()
        }
        await fulfillment(of: [waiting], timeout: 3)
        session.selectMapEntity(marker)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity?.data, data)
        XCTAssertEqual(session.workspaceRevision, navigation)
        await source.release()
        await pointRead.value
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity?.data, data)
        XCTAssertNil(session.maps.marker)
        await session.shutdown()
    }

    func testACoarseSliceClickKeepsItsAcceptedMarkerOnAMissAndMovesItOnAHit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openMap(.top)
        session.maps.mode = .slice
        session.maps.creatures = .off
        let previous = BlockPosition(x: 2, y: 0, z: 2)
        session.mapClick(previous, teleport: false, exact: true, projection: .top)
        let geometry = MapGeometry(
            bounds: .init(.init(x: 4, y: 1, z: 4), .init(x: 7, y: 1, z: 7)), projection: .top, mode: .slice, plane: 1, step: 2)
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 2, pixels: Data(repeating: 255, count: 16), loaded: 1, total: 1,
            geometry: geometry, depths: [0, -1, -1, -1], isApproximate: true, documentRevision: await editing.document.revision)
        let size = CGSize(width: 160, height: 160)
        let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
        canvas.click(CGPoint(x: 20, y: 20), size: size, region: frame.region, teleport: false)
        XCTAssertEqual(session.maps.marker, previous)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.maps.marker, previous)
        XCTAssertEqual(editing.cornerA, previous)
        XCTAssertTrue(session.details.contains("no exact blocks"))
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        canvas.click(CGPoint(x: 60, y: 60), size: size, region: frame.region, teleport: false)
        await session.maps.waitForPicking()
        XCTAssertEqual(editing.cornerA, chest)
        XCTAssertEqual(session.maps.marker, chest)
        await session.shutdown()
    }

    func testShiftClickKeepsItsModifierUntilMapPointResolves() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let anchor = BlockPosition(x: 2, y: 1, z: 5)
        editing.choose(anchor, extending: false)
        let began = expectation(description: "Shift-click begins the exact map point read")
        let source = DelayedMapPointSource(began: began)
        let document = WorldDocument(world: fixture.root) { try await source.read($0) }
        await session.maps.connect(
            store: WorldStore(world: fixture.root), materials: MaterialLibrary(textures: [], layers: [:]),
            height: WorldHeight(minimum: 0, height: 16), document: document, bounds: nil)
        session.openMap(.top)
        await session.maps.waitUntilIdle()
        session.mapClick(anchor, teleport: false, exact: true, projection: .top)

        let block = BlockPosition(x: 6, y: 0, z: 6)
        let exact = block.replacing(.y, with: 15)
        session.maps.pinnedCenter = block.vector + SIMD3(0.5, 0, 0.5)
        let geometry = MapGeometry(bounds: .init(block, exact), projection: .top, mode: .surface, plane: 0)
        let frame = MapFrame(
            origin: block.column, width: 1, pixels: Data([160, 150, 140, 255]), loaded: 1, total: 1, geometry: geometry,
            depths: [0], isApproximate: true, known: Data([255]), documentRevision: await document.revision)
        let image = try XCTUnwrap(PixelImage.rgba(frame.pixels, width: frame.width, height: frame.height))
        let host = NSHostingView(rootView: MapCanvas(session: session, frame: frame, image: image, projection: .top, usesMetal: false))
        host.frame = CGRect(x: 0, y: 0, width: 128, height: 128)
        func input(_ view: NSView) -> MapScrollInput.Control? {
            view as? MapScrollInput.Control ?? view.subviews.compactMap(input).first
        }
        await waitForLayout(host, when: { input(host)?.click != nil })
        let control = try XCTUnwrap(input(host))
        let point = CGPoint(x: control.bounds.width / 2, y: control.bounds.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: .zero, modifierFlags: [.shift], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 0))
            control.mouseEvent(event, at: point)
        }

        await fulfillment(of: [began], timeout: 3)
        XCTAssertEqual(session.maps.marker, anchor)
        XCTAssertEqual(editing.cornerA, anchor)
        XCTAssertEqual(editing.cornerB, anchor)
        await source.release()
        await session.maps.waitForPicking()
        XCTAssertEqual(editing.cornerA, anchor)
        XCTAssertEqual(editing.cornerB, exact)
        XCTAssertEqual(session.maps.marker, exact)
        await session.shutdown()
    }

    func testChangingMapModeRejectsThePendingPointRead() async throws {
        for fails in [false, true] {
            let world = try makeTestWorld()
            defer { try? FileManager.default.removeItem(at: world) }
            let began = expectation(description: "Point read began")
            let source = DelayedMapPointSource(began: began, fails: fails)
            let document = WorldDocument(world: world) { try await source.read($0) }
            let maps = MapSession()
            await maps.connect(
                store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:]), height: WorldHeight(minimum: 0, height: 16),
                document: document, bounds: nil)
            maps.shown = true
            var published = false
            XCTAssertTrue(maps.resolvePoint(.init(x: 1, y: 3, z: 1), projection: .top) { _ in published = true })
            await fulfillment(of: [began], timeout: 3)
            maps.chooseMode(.slice)
            maps.chooseMode(.surface)
            await source.release()
            await maps.waitForPicking()
            await Task.yield()
            XCTAssertFalse(published)
            XCTAssertEqual(maps.mode, .surface)
            XCTAssertNil(maps.pointFailure)
            await maps.retire().value
        }
    }

    private func closePicking(retiring: Bool, fails: Bool) async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let began = expectation(description: "Point read began")
        let source = DelayedMapPointSource(began: began, fails: fails)
        let document = WorldDocument(world: world) { try await source.read($0) }
        let maps = MapSession()
        await maps.connect(
            store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:]), height: WorldHeight(minimum: 0, height: 16),
            document: document, bounds: nil)
        let published = expectation(description: "Closed picking must not publish")
        published.isInverted = true
        XCTAssertTrue(maps.resolvePoint(BlockPosition(x: 1, y: 3, z: 1), projection: .top) { _ in published.fulfill() })
        await fulfillment(of: [began], timeout: 3)
        if retiring { await maps.retire().value } else { maps.cancelPicking() }
        await source.release()
        await fulfillment(of: [published], timeout: 0.2)
        XCTAssertNil(maps.pointFailure)
        await maps.retire().value
    }

    func testStructureSurfaceHeightFollowsGrowthAndUndoEvenWithoutChangedColumns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("structure.nbt")
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        try StructureFormat.write(
            BlockClipboard(dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [stone], indices: Array(repeating: 0, count: 8), objects: []), to: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) {
            try await store.documentSource($0)
        }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: source.bounds)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: .zero, sideVisible: false, force: true)
        await maps.waitUntilIdle()
        let initial = try XCTUnwrap(maps.contents[.top]?.frame)
        XCTAssertEqual(initial.geometry?.bounds.upper.y, 1)
        let extent = BlockSelection(BlockPosition(x: 0, y: -3, z: 0), BlockPosition(x: 1, y: 33, z: 1))
        let growth = try await document.growStructure(to: extent, id: UUID())
        XCTAssertTrue(growth.affected.isEmpty)
        await maps.documentChanged(growth)
        maps.update(position: .zero, sideVisible: false, force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.bounds.lower.y, -3)
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.bounds.upper.y, 33)
        await maps.documentChanged(try await document.undo(id: UUID()))
        maps.update(position: .zero, sideVisible: false, force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.bounds.upper.y, 1)
        XCTAssertEqual(maps.contents[.top]?.frame.pixels, initial.pixels)
        await maps.retire().value
    }

    func testAnOldDocumentChangeCannotLowerTheSurfaceRevision() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        let position = SIMD3<Double>(1, 2, 1)
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        let original = await document.snapshot()
        maps.update(position: position, sideVisible: false, force: true)
        await maps.waitUntilIdle()
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let change = try await document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        await maps.documentChanged(change)
        maps.update(position: position, sideVisible: false, force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.documentRevision, 1)
        await maps.documentChanged(DocumentChange(view: original, affected: [], changedBlocks: 0, label: "Old result"))
        maps.update(position: position, sideVisible: false, force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.documentRevision, 1)
        await maps.retire().value
    }

    func testReturningFromCavesRestoresTheSurfaceMinimap() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: SIMD3(8, 8, 8), sideVisible: false)
        await maps.waitUntilIdle()
        let mini = try XCTUnwrap(maps.frame)
        maps.shown = true
        maps.chooseMode(.cave)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.mode, .cave)
        maps.shown = false
        maps.returnToScene()
        XCTAssertEqual(maps.frame?.geometry?.mode, .surface)
        XCTAssertEqual(maps.frame?.pixels, mini.pixels)
        await maps.retire().value
    }

    func testCavesAndSlicesKeepTheChosenZoomIndependentOfLoadedCoverage() {
        let maps = MapSession()
        let camera = SIMD3<Double>(-100, 70, 200)
        maps.update(position: camera, sideVisible: false)
        maps.shown = true
        for mode in [MapMode.cave, .slice, .cutaway] {
            maps.radius = 100_000
            maps.chooseMode(mode)
            XCTAssertEqual(maps.region(.top).center, camera)
            XCTAssertGreaterThanOrEqual(maps.region(.top).span, 16)
            maps.zoom(0.00001)
            XCTAssertEqual(maps.region(.top).span, LocalMapGeometry.span)
            let zoomed = maps.region(.top)
            maps.update(position: camera, sideVisible: false, force: true)
            XCTAssertEqual(maps.region(.top), zoomed)
            let region = maps.region(.top)
            maps.fitWorld()
            XCTAssertEqual(maps.region(.top).span, region.span)
            XCTAssertEqual(maps.region(.top).center, region.center)
        }
    }

    func testNavigationKeepsWorldAnchorAndCanBeUsedWithoutDocumentSession() async {
        let maps = MapSession()
        maps.update(position: SIMD3(-320, 70, 546), sideVisible: false)
        maps.shown = true
        let anchor = SIMD2(0.2, 0.8)
        let before = maps.region(.top).position(anchor)
        let span = maps.region(.top).span
        maps.zoom(0.5, anchor: anchor)
        XCTAssertEqual(maps.region(.top).span, span * 2, accuracy: 1e-9)
        for axis in 0..<3 { XCTAssertEqual(maps.region(.top).position(anchor)[axis], before[axis], accuracy: 0.00001) }
        maps.centerOnCamera()
        XCTAssertEqual(maps.region(.top).center, SIMD3(-320, 70, 546))
        maps.focus(.north)
        maps.chooseMode(.cave)
        XCTAssertEqual(maps.projection, .top)
        maps.marker = BlockPosition(x: 1, y: 2, z: 3)
        await maps.retire().value
        XCTAssertNil(maps.marker)
        XCTAssertNil(maps.pinnedCenter)
    }

    func testRetiredDocumentCannotRestoreItsMapAfterBackgroundWorkFinishes() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let maps = MapSession()
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: SIMD3(1, 2, 1), sideVisible: true, force: true)
        maps.update(position: SIMD3(1, 2, 1), sideVisible: false, force: true)
        await maps.retire().value
        await maps.waitUntilIdle()
        XCTAssertNil(maps.frame)
        XCTAssertNil(maps.crossSections[0].frame)
        XCTAssertTrue(maps.contents.isEmpty)
    }

    func testSameCameraPositionRefreshesTheCrossSectionAfterAnEdit() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let maps = MapSession()
        let position = SIMD3<Double>(1, 2, 1)
        for plane in maps.crossSections { plane.projects = false }
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: position, sideVisible: true, force: true)
        await maps.waitUntilIdle()
        let before = try XCTUnwrap(maps.crossSections[0].frame)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        maps.update(position: position, sideVisible: true, force: true)
        maps.update(position: position, sideVisible: true, force: true)
        await maps.waitUntilIdle()
        let after = try XCTUnwrap(maps.crossSections[0].frame)
        XCTAssertGreaterThan(after.revision, before.revision)
        XCTAssertNotEqual(after.pixels, before.pixels)
        await maps.retire().value
    }
}

private actor DelayedMapPointSource {
    let began: XCTestExpectation
    let fails: Bool
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var started = false
    private var released = false

    init(began: XCTestExpectation, fails: Bool = false) {
        self.began = began
        self.fails = fails
    }

    func read(_ address: ColumnAddress) async throws -> DocumentSource {
        if !started {
            started = true
            began.fulfill()
        }
        if !released { await withCheckedContinuation { waiters.append($0) } }
        if fails { throw WorldError.invalid("Retired map point read") }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))
        return DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 1), digest: Data([1]))
    }

    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
