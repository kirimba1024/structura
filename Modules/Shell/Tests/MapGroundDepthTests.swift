import Assets
import Foundation
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class MapGroundDepthTests: XCTestCase {
    func testForestFloorAndCaveDepthSurviveRasterHistoryEncodingAndCacheAssembly() throws {
        let materials = MaterialLibrary(textures: [],layers: [:])
        let names = ["air","grass_block","jungle_leaves","jungle_log","tall_grass","oak_planks","stone","water"]
        let palette = names.map { BlockState(name: "minecraft:"+$0,properties: [:]) }
        var indices = [UInt32](repeating: 0,count: 7*16)
        for x in 0..<7 { indices[x] = 1 }
        for (x,id) in [(0,2),(1,3),(3,5),(4,6),(5,2),(6,7)] { indices[x+14*7] = UInt32(id) }
        indices[2+7] = 4; indices[5+5*7] = BlockClipboard.omitted
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(7,16,1),palette: palette,indices: indices,objects: [])
        let columns = try ClipboardColumns.build(value)
        let geometry = MapGeometry(bounds: value.selection(at: .zero),projection: .top,mode: .surface,plane: 0)
        let raster = try MapSurfaceRaster.build(geometry,columns: columns,materials: materials,check: {})
        XCTAssertEqual(raster.depths,[1,1,14,1,1,1,1])
        XCTAssertEqual(raster.terrainHeights,[0,0,0,0,14,.min,0])
        var colors: [BlockState: UInt32] = [:]
        let tile = MapOverviewColumn.build(try XCTUnwrap(columns.values.first),materials: materials,colors: &colors,includeVolume: false)
        let restored = try PropertyListDecoder().decode(MapOverviewColumn.self,from: PropertyListEncoder().encode(tile))
        XCTAssertEqual(restored.terrainHeights,tile.terrainHeights)
        let history = try MapHistoryRaster.build([restored],geometry: geometry,materials: materials,check: {})
        let cache = MapHistoryCache(),tiles = MapTileCache()
        for revision in [UInt64(0),0,1] {
            let assembled = try cache.build([.init(tile: restored,revision: revision)],geometry: geometry,materials: materials,tiles: tiles,check: {})
            XCTAssertEqual(assembled.terrainHeights,history.terrainHeights)
            XCTAssertEqual(assembled.depths,raster.depths)
            let session = DocumentSession(options: try LaunchOptions([]))
            for x in [0,1,2,3,6] {
                let entity = WorldEntity(id: "minecraft:chicken",position: SIMD3(Double(x)+0.5,1,0.5),yaw: 0,data: .compound(["Health":.float(4)]))
                let marker = MapEntity(name: "Chicken",position: .init(x: x,y: 1,z: 0),entity: entity)
                XCTAssertEqual(MapMarkerLayout.heightBelowSurface(marker,frame: assembled),0)
                XCTAssertNil(session.preparedEntityStatus(entity,surface: assembled).belowSurface)
            }
            let underground = MapEntity(name: "Chicken",position: .init(x: 4,y: 1,z: 0))
            XCTAssertEqual(MapMarkerLayout.heightBelowSurface(underground,frame: assembled),14)
            XCTAssertNil(MapMarkerLayout.heightBelowSurface(.init(name: "Chicken",position: .init(x: 5,y: 1,z: 0)),frame: assembled))
        }
        XCTAssertEqual(cache.statistics.builds,2)
        XCTAssertEqual(cache.statistics.hits,1)
        XCTAssertLessThanOrEqual(cache.statistics.bytes,16 << 20)
    }

    func testMissingAndApproximateGroundCannotBorrowTheVisibleCanopyHeight() {
        let geometry = MapGeometry(bounds: .init(.zero,.init(x: 0,y: 15,z: 0)),projection: .top,mode: .surface,plane: 0)
        let marker = MapEntity(name: "Chicken",position: .init(x: 0,y: 1,z: 0))
        var frame = MapFrame(origin: .init(x: 0,z: 0),width: 1,pixels: Data([0,255,0,255]),loaded: 1,total: 1,geometry: geometry,depths: [1])
        XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker,frame: frame))
        frame.terrainHeights = [0]
        XCTAssertEqual(MapMarkerLayout.heightBelowSurface(marker,frame: frame),0)
        frame.known = Data([0]); XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker,frame: frame))
        frame.known = Data([128]); XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker,frame: frame))
        frame.known = Data([255]); frame.isApproximate = true
        XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker,frame: frame))
        frame.isApproximate = false; frame.terrainHeights = [.min]
        XCTAssertNil(MapMarkerLayout.heightBelowSurface(marker,frame: frame))
        frame.terrainHeights = [0]
        for feet in [0.125,0.875,0.9375,1] {
            let entity = WorldEntity(id: "minecraft:chicken",position: SIMD3(0.5,feet,0.5),yaw: 0,data: .compound([:]))
            XCTAssertEqual(MapMarkerLayout.heightBelowSurface(.init(name: "Chicken",position: .zero,entity: entity),frame: frame),0)
        }
    }

    func testUnclassifiedForeignCoverIsUnknownUntilItsOwnTagsIdentifyTerrainOrFoliage() throws {
        let ground = BlockState(name: "minecraft:grass_block",properties: [:]),cover = BlockState(name: "example:cover",properties: [:])
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(1,16,1),palette: [.air,ground,cover],
            indices: [1]+[UInt32](repeating: 0,count: 13)+[2,0],objects: [])
        let columns = try ClipboardColumns.build(value)
        let geometry = MapGeometry(bounds: value.selection(at: .zero),projection: .top,mode: .surface,plane: 0)
        for (tags,expected) in [([],Int32.min),(["minecraft:leaves"],0),(["minecraft:base_stone_overworld"],14)] {
            let guide = ResourceGuide(entries: [.init(id: cover.name,name: "Cover",kinds: ["block"],description: "",tags: tags,properties: [:])])
            let materials = MaterialLibrary(textures: [],layers: [:],guide: guide)
            let raster = try MapSurfaceRaster.build(geometry,columns: columns,materials: materials,check: {})
            XCTAssertEqual(raster.depths,[1]); XCTAssertEqual(raster.terrainHeights,[expected])
        }
    }
}
