import Assets
import Document
import Maps
import MapsCore
import Meshing
import Minecraft
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapFilterTests: XCTestCase {
    @MainActor func testDisplayedPlayerUsesTheSameFilterAndHitTestingAsFrameEntitiesInEveryFlatMode() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let root = fixture.root
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(4.5), .double(3), .double(4.5)])])
        let player = PlayerData(
            id: "profile", name: "ExampleUser", file: root.appendingPathComponent("player.dat"), world: root, nested: false, root: data, player: data,
            digest: Data(), dataVersion: 3955)
        let entity = try XCTUnwrap(ScenePlayerSession.makeEntity(player))
        session.scenePlayer.show(player, entity: entity)
        session.scenePlayer.selectDisplayed(editing: editing)
        let pig = try XCTUnwrap(
            WorldEntity.read(.list(type: 10, [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(12), .double(3), .double(12)])])]))
                .first)
        session.maps.shown = true
        for (mode, projection) in [(MapMode.surface, OrthographicProjection.top), (.slice, .north), (.projection, .east)] {
            session.maps.mode = mode
            session.maps.projection = projection
            let geometry = MapGeometry(bounds: .init(.zero, .init(x: 15, y: 15, z: 15)), projection: projection, mode: mode, plane: 4)
            let frame = MapFrame(
                origin: .init(x: 0, z: 0), width: geometry.width, pixels: Data(count: geometry.width * geometry.height * 4), loaded: 1, total: 1,
                geometry: geometry,
                entities: [MapEntity(name: "Pig", position: .init(x: 12, y: 3, z: 12), entity: pig)])
            let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: projection, usesMetal: false)
            session.maps.entityFilter = MapEntityFilter(identifiers: ["minecraft:pig"])
            XCTAssertEqual(canvas.markerEntities(frame).map(\.entity), [pig])
            let region = MapViewRegion(center: SIMD3(8, 8, 8), span: 16, projection: projection)
            let point = region.coordinates(entity.position)
            let size = CGSize(width: 320, height: 320)
            XCTAssertNil(
                MapMarkerLayout.hit(
                    CGPoint(x: point.x * size.width, y: point.y * size.height), entities: canvas.markerEntities(frame), region: region, size: size, icons: true)
            )
            session.maps.entityFilter = MapEntityFilter(identifiers: ["minecraft:pig"])
            XCTAssertEqual(canvas.markerEntities(frame).map(\.entity), [pig])
            session.maps.entityFilter.add("minecraft:player")
            XCTAssertEqual(canvas.markerEntities(frame).map(\.name), [player.name, "Pig"])
            XCTAssertEqual(session.scenePlayer.selected?.id, player.id)
        }
        session.maps.shown = false
        session.maps.entityFilter = MapEntityFilter(identifiers: ["minecraft:pig"])
        let frame = MapFrame(origin: .init(x: 0, z: 0), width: 16, pixels: Data(count: 1024), loaded: 1, total: 1)
        XCTAssertEqual(MapCanvas(session: session, frame: frame, image: nil, projection: .top).markerEntities(frame).first?.name, player.name)
        await session.shutdown()
    }

    @MainActor func testPlayerOnlyInterceptsTerrainClicksInThePresentedPlane() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(16, 16, 16), floorHeight: 4)
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openMap(.top)
        session.maps.creatures = .icons
        session.maps.entityFilter = MapEntityFilter()
        let root = fixture.root
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(4.5), .double(3), .double(12.5)])])
        let player = PlayerData(
            id: "profile", name: "Alex", file: root.appendingPathComponent("player.dat"), world: root, nested: false, root: data, player: data,
            digest: Data(), dataVersion: 3955)
        let entity = try XCTUnwrap(ScenePlayerSession.makeEntity(player))
        session.scenePlayer.show(player, entity: entity)
        let pigData: NBT = .compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(11.5), .double(3), .double(12.5)])])
        let pig = try XCTUnwrap(WorldEntity.read(.list(type: 10, [pigData])).first)
        let delivery = WorldMap(store: WorldStore(world: root), materials: MaterialLibrary(textures: [], layers: [:])) { _ in }
        let revision = await editing.document.revision
        let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let size = CGSize(width: 192, height: 192)
        let scenarios: [(MapMode, OrthographicProjection, Int, Bool)] = [
            (.slice, .north, 11, false), (.slice, .north, 12, true), (.slice, .south, 13, false), (.slice, .south, 12, true),
            (.slice, .top, 2, false), (.slice, .top, 3, true), (.slice, .bottom, 4, false), (.slice, .bottom, 3, true),
            (.projection, .north, 13, false), (.projection, .north, 4, true),
            (.surface, .top, 0, true),
        ]
        for (mode, projection, plane, showsMarkers) in scenarios {
            session.maps.mode = mode
            session.maps.projection = projection
            let geometry = MapGeometry(bounds: bounds, projection: projection, mode: mode, plane: plane, startsAtPlane: mode == .projection)
            let (markers, _) = await delivery.markers([pig], geometry: geometry)
            var cell = SIMD3(4, 3, 12)
            cell[projection.depthAxis] = plane
            let terrain = BlockPosition(x: cell.x, y: cell.y, z: cell.z)
            let area = geometry.width * geometry.height
            let coordinate = geometry.coordinate(terrain)
            var depths = [Int32](repeating: -1, count: area)
            depths[coordinate.x + coordinate.y * geometry.width] = Int32(coordinate.z)
            let frame = MapFrame(
                origin: terrain.column, width: geometry.width, pixels: Data(repeating: 255, count: area * 4), loaded: 1, total: 1,
                geometry: geometry, depths: depths, entities: markers, known: Data(repeating: 255, count: area), documentRevision: revision)
            let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: projection, usesMetal: false)
            XCTAssertEqual(canvas.markerEntities(frame).map(\.entity), showsMarkers ? [entity, pig] : [], "\(mode) \(plane)")

            if mode == .slice {
                session.scenePlayer.clear()
                let unit = frame.region.coordinates(showsMarkers ? BlockPosition(x: 4, y: 3, z: 12).vector : terrain.vector + 0.5)
                let click = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
                XCTAssertTrue(session.maps.acceptsPicking(in: frame))
                canvas.click(click, size: size, region: frame.region, teleport: false)
                await editing.waitForSelection()
                if showsMarkers {
                    XCTAssertEqual(session.scenePlayer.selected?.id, player.id)
                } else {
                    XCTAssertEqual(editing.cornerA, terrain)
                    XCTAssertNil(session.scenePlayer.selected)
                    canvas.click(click, size: size, region: frame.region, teleport: true)
                    var expected = terrain.vector + SIMD3(0.5, 0, 0.5)
                    expected[projection.depthAxis] += projection.reverseDepth ? 2 : -2
                    XCTAssertEqual(session.camera.position, expected)
                }
            }
            if mode == .surface {
                let unit = frame.region.coordinates(entity.position)
                let click = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
                canvas.click(click, size: size, region: frame.region, teleport: false)
                XCTAssertEqual(session.scenePlayer.selected?.id, player.id)
            }
        }
        await session.shutdown()
    }

    func testProjectionKeepsOccludingTerrainAndSlicePicksBuriedBlock() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let ore = BlockState(name: "minecraft:deepslate_diamond_ore", properties: [:])
        let point = BlockPosition(x: 8, y: 5, z: 9)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let column = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [stone, ore], indices: indices)], sourceBytes: 0, fingerprint: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let bounds = BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 15, y: 15, z: 15))
        for direction in OrthographicProjection.allCases {
            for mode in [MapMode.projection, .slice] {
                let geometry = MapGeometry(
                    bounds: bounds, projection: direction, mode: mode,
                    plane: Int(point.vector[direction.depthAxis]))
                let map = try MapProjectionRaster.build(geometry, columns: [column.address: column], materials: materials)
                let coordinate = geometry.coordinate(point)
                let pixel = coordinate.x + coordinate.y * geometry.width
                XCTAssertEqual(map.depths[pixel], mode == .slice ? Int32(coordinate.z) : 0, direction.rawValue)
                XCTAssertEqual(map.depths.filter { $0 >= 0 }.count, 256)
                let frame = MapFrame(
                    origin: column.address, width: geometry.width, pixels: map.pixels, loaded: 1, total: 1,
                    geometry: geometry, depths: map.depths, known: map.known)
                XCTAssertEqual(
                    frame.exactPosition(
                        x: (Double(coordinate.x) + 0.5) / Double(geometry.width),
                        z: (Double(coordinate.y) + 0.5) / Double(geometry.height)),
                    mode == .slice ? point : geometry.position(x: coordinate.x, y: coordinate.y, depth: 0))
            }
        }
    }

    @MainActor func testEntityFilteringReusesTerrainAndKeepsMiniMapIndependent() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        _ = try await store.read(.init(x: 0, z: 0))
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let point = BlockPosition(x: 8, y: 5, z: 8)
        _ = try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:diamond_ore", properties: [:]), id: UUID())
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        maps.update(position: SIMD3(8, 90, 8), sideVisible: true)
        await maps.waitUntilIdle()
        maps.colorStyle = MapColorStyle(coloring: .height, contours: true)
        await maps.waitUntilIdle()
        let mini = try XCTUnwrap(maps.frame)
        let reads = await store.statistics().reads
        maps.shown = true
        maps.entityFilter = MapEntityFilter(identifiers: ["minecraft:zombie"])
        let revision = maps.frame?.renderID
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.renderID, revision)
        let finalReads = await store.statistics().reads
        XCTAssertEqual(finalReads, reads)
        maps.shown = false
        maps.returnToScene()
        XCTAssertEqual(maps.frame?.renderID, mini.renderID)
        await maps.retire().value
    }

    func testListedTypesCombineWithOrAndRemovingTheLastTypeShowsEverything() {
        var filter = MapEntityFilter()
        XCTAssertTrue(filter.isAll)
        XCTAssertTrue(filter.matches("mod:zombie"))
        XCTAssertTrue(filter.matches(nil))
        filter.add("pig")
        filter.add("minecraft:pig")
        filter.add("  ")
        XCTAssertEqual(filter.identifiers, ["minecraft:pig"])
        XCTAssertTrue(filter.matches("minecraft:pig"))
        XCTAssertFalse(filter.matches("minecraft:zombie"))
        filter.add("mod:zombie")
        filter.add("minecraft:player")
        XCTAssertEqual(filter.identifiers, ["minecraft:pig", "mod:zombie", "minecraft:player"])
        XCTAssertTrue(filter.matches("mod:zombie"))
        XCTAssertTrue(filter.matches("minecraft:player"))
        XCTAssertFalse(filter.matches("minecraft:zombie"))
        XCTAssertFalse(filter.matches(nil))
        filter.remove("minecraft:pig")
        XCTAssertFalse(filter.matches("minecraft:pig"))
        XCTAssertTrue(filter.matches("mod:zombie"))
        filter.remove("mod:zombie")
        filter.remove("minecraft:player")
        XCTAssertTrue(filter.isAll)
        XCTAssertTrue(filter.matches("minecraft:pig"))
        XCTAssertTrue(filter.matches(nil))
    }

    func testCreatureFiltersDoNotGuessModdedHostilityAndKeepExactIdentity() throws {
        func marker(_ id: String) throws -> MapEntity {
            let data: NBT = .compound(["id": .string(id), "Pos": .list(type: 6, [.double(1), .double(2), .double(3)])])
            return MapEntity(name: id, position: .init(x: 1, y: 2, z: 3), entity: try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first))
        }
        let zombie = try marker("minecraft:zombie")
        let bee = try marker("minecraft:bee")
        let mod = try marker("mod:zombie")
        XCTAssertTrue(CreatureFamily.hostile.matches(zombie.entity?.id, value: ""))
        XCTAssertFalse(CreatureFamily.hostile.matches(bee.entity?.id, value: ""))
        XCTAssertTrue(CreatureFamily.neutral.matches(bee.entity?.id, value: ""))
        XCTAssertFalse(CreatureFamily.hostile.matches(mod.entity?.id, value: ""))
        XCTAssertTrue(CreatureFamily.specific.matches(mod.entity?.id, value: "mod:zombie"))
    }
}
