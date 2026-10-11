import TestSupport
import Maps
import Voxel
import Meshing
import MapsCore
import Minecraft
import WorldModel
import Assets
import Document
import Streaming
@testable import WorldModel
import XCTest
@testable import Shell

final class MapFilterTests: XCTestCase {
    func testContainerFilterUsesBlockSchemasAndKeepsNamespacesDistinct() throws {
        let filter = BlockFilter(family: .containers)
        for id in ["minecraft:crafter","minecraft:hopper","minecraft:trapped_chest","minecraft:red_shulker_box"] {
            XCTAssertTrue(filter.matches(BlockState(name: id,properties: [:]),guide: nil),id)
        }
        for id in ["minecraft:stone","minecraft:chest_minecart","mod:chest","mod:red_shulker_box"] {
            XCTAssertFalse(filter.matches(BlockState(name: id,properties: [:]),guide: nil),id)
        }
    }

    func testBuriedOreIsVisibleAndPickableInAllSixProjectionsAndSlices() throws {
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let ore = BlockState(name: "minecraft:deepslate_diamond_ore",properties: [:])
        let point = BlockPosition(x: 8,y: 5,z: 9)
        var indices = [UInt16](repeating: 0,count: 4096)
        indices[point.index] = 1
        let column = ChunkColumn(address: point.column,dataVersion: 3955,
            sections: [0: SectionPage(y: 0,palette: [stone,ore],indices: indices)],sourceBytes: 0,fingerprint: 0)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let bounds = BlockSelection(.init(x: 0,y: 0,z: 0),.init(x: 15,y: 15,z: 15))
        for direction in MapProjection.allCases { for mode in [MapMode.projection,.slice] {
            let geometry = MapGeometry(bounds: bounds,projection: direction,mode: mode,
                plane: Int(point.vector[direction.depthAxis]),filter: .init(family: .ores))
            let map = try MapProjectionRaster.build(geometry,columns: [column.address: column],materials: materials)
            let coordinate = geometry.coordinate(point),pixel = coordinate.x+coordinate.y*geometry.width
            XCTAssertEqual(map.depths[pixel],Int32(coordinate.z),direction.rawValue)
            XCTAssertEqual(map.depths.filter { $0 >= 0 }.count,1)
            let frame = MapFrame(origin: column.address,width: geometry.width,pixels: map.pixels,loaded: 1,total: 1,
                geometry: geometry,depths: map.depths,known: map.known)
            XCTAssertEqual(frame.exactPosition(x: (Double(coordinate.x)+0.5)/Double(geometry.width),
                z: (Double(coordinate.y)+0.5)/Double(geometry.height)),point)
        } }
    }

    func testFamiliesUseTagsAndExactIDsWithoutMatchingGroundAsFoliage() throws {
        let guide = ResourceGuide(entries: [.init(id: "mod:cluster",name: "Cluster",kinds: ["block"],description: "",
            tags: ["c:ores/custom","minecraft:logs"],properties: [:])])
        let cluster = BlockState(name: "mod:cluster",properties: [:])
        XCTAssertTrue(BlockFilter(family: .ores).matches(cluster,guide: guide))
        XCTAssertTrue(BlockFilter(family: .tag,value: "#minecraft:logs").matches(cluster,guide: guide))
        XCTAssertFalse(BlockFilter(family: .foliage).matches(.init(name: "minecraft:grass_block",properties: [:]),guide: guide))
        XCTAssertTrue(BlockFilter(family: .foliage).matches(.init(name: "minecraft:oak_leaves",properties: [:]),guide: guide))
        let axis = BlockState(name: "mod:cluster",properties: ["axis":"x"])
        XCTAssertTrue(BlockFilter(family: .specific,value: "mod:cluster[axis=x]").matches(axis,guide: guide))
        XCTAssertFalse(BlockFilter(family: .specific,value: "mod:cluster[axis=y]").matches(axis,guide: guide))
    }

    @MainActor func testFilteringReusesLoadedDataAndKeepsMiniMapIndependent() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        _ = try await store.read(.init(x: 0,z: 0))
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let point = BlockPosition(x: 8,y: 5,z: 8)
        _ = try await document.fill(BlockSelection(point,point),with: .init(name: "minecraft:diamond_ore",properties: [:]),id: UUID())
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document,bounds: nil)
        maps.update(position: SIMD3(8,90,8),sideVisible: true)
        await maps.waitUntilIdle()
        maps.colorStyle = MapColorStyle(coloring: .height,contours: true)
        await maps.waitUntilIdle()
        let mini = try XCTUnwrap(maps.frame),reads = await store.statistics().reads
        maps.shown = true
        maps.setBlockFilter(.init(family: .ores))
        await maps.waitUntilIdle()
        let filtered = try XCTUnwrap(maps.frame)
        XCTAssertEqual(maps.mode,.projection); XCTAssertEqual(maps.projection,.top)
        XCTAssertEqual(filtered.depths?.filter { $0 >= 0 }.count,1)
        maps.selectProjection(.east)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.depths?.filter { $0 >= 0 }.count,1)
        maps.selectProjection(.top)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.renderID,filtered.renderID)
        maps.creatureFamily = .hostile
        let revision = maps.frame?.renderID
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.renderID,revision)
        let finalReads = await store.statistics().reads
        XCTAssertEqual(finalReads,reads)
        maps.shown = false; maps.returnToScene()
        XCTAssertEqual(maps.frame?.renderID,mini.renderID)
        await maps.retire().value
    }

    func testCreatureFiltersDoNotGuessModdedHostilityAndKeepExactIdentity() throws {
        func marker(_ id: String) throws -> MapEntity {
            let data: NBT = .compound(["id":.string(id),"Pos":.list(type: 6,[.double(1),.double(2),.double(3)])])
            return MapEntity(name: id,position: .init(x: 1,y: 2,z: 3),entity: try XCTUnwrap(WorldEntity.read(.list(type: 10,[data])).first))
        }
        let zombie = try marker("minecraft:zombie"),bee = try marker("minecraft:bee"),mod = try marker("mod:zombie")
        XCTAssertTrue(CreatureFamily.hostile.matches(zombie.entity?.id,value: ""))
        XCTAssertFalse(CreatureFamily.hostile.matches(bee.entity?.id,value: ""))
        XCTAssertTrue(CreatureFamily.neutral.matches(bee.entity?.id,value: ""))
        XCTAssertFalse(CreatureFamily.hostile.matches(mod.entity?.id,value: ""))
        XCTAssertTrue(CreatureFamily.specific.matches(mod.entity?.id,value: "mod:zombie"))
    }
}
