import XCTest
@testable import Structura

final class MapObjectDensityTests: XCTestCase {
    private func frame(_ direction: MapProjection = .top) throws -> MapFrame {
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: -8,y: 0,z: -8),.init(x: 23,y: 31,z: 23)),projection: direction,mode: .projection,plane: 0)
        let entity = try WorldEntity.read(.list(type: 10,[.compound(["id":.string("minecraft:item"),"Pos":.list(type: 6,[.double(-2),.double(2),.double(-3)]),"Item":.compound(["id":.string("minecraft:diamond"),"count":.int(64)])])]))[0]
        return MapFrame(origin: geometry.bounds.lower.column,width: 32,pixels: Data(count: 32*32*4),loaded: 4,total: 4,geometry: geometry,
            entities: [MapEntity(name: "Diamond",position: .init(x: -2,y: 2,z: -3),entity: entity),MapEntity(name: "Pig",position: .init(x: 3,y: 18,z: 4))],hasEntityMarkers: true,known: Data(repeating: 255,count: 32*32))
    }

    func testDensityUsesWorldAlignedProjectedCellsAndCountsStacksInsteadOfItems() throws {
        for direction in [MapProjection.top,.north,.west] {
            let frame = try frame(direction),geometry = try XCTUnwrap(frame.geometry)
            let pixels = try MapObjectDensity.pixels(frame,itemsOnly: true,check: {})
            let point = geometry.coordinate(.init(x: -2,y: 2,z: -3)),index = point.x+point.y*32
            let color = MapObjectDensity.color(1)
            XCTAssertEqual(Array(pixels[(index*4)..<(index*4+3)]),[color.x,color.y,color.z])
            XCTAssertEqual(pixels[index*4+3],255)
            let empty = geometry.coordinate(.init(x: 19,y: 19,z: 19)),offset = (empty.x+empty.y*32)*4
            XCTAssertEqual(pixels[offset],MapObjectDensity.color(0).x)
        }
    }

    func testUnknownCellsRemainTransparentAndUnpreparedMarkersAreNotReportedAsZero() throws {
        var frame = try frame(); frame.known?[0] = 0
        let pixels = try MapObjectDensity.pixels(frame,itemsOnly: false,check: {})
        XCTAssertEqual(pixels[3],0)
        frame.hasEntityMarkers = false
        XCTAssertEqual(try MapObjectDensity.pixels(frame,itemsOnly: false,check: {}),frame.pixels)
    }

    func testStableLegendAndCancellation() throws {
        XCTAssertEqual(MapObjectDensity.color(64),MapObjectDensity.color(4096))
        XCTAssertNotEqual(MapObjectDensity.color(0),MapObjectDensity.color(1))
        XCTAssertThrowsError(try MapObjectDensity.pixels(frame(),itemsOnly: true,check: { throw CancellationError() }))
    }
}
