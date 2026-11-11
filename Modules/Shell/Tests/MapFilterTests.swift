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
