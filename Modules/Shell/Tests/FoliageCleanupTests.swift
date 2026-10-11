import Voxel
import Meshing
import MapsCore
import WorldModel
@testable import WorldModel
import XCTest
@testable import Shell

final class FoliageCleanupTests: XCTestCase {
    func testFoliageMaskKeepsCropsLogsNBTAndUnknownCells() throws {
        let names = ["oak_leaves","vine","wheat","oak_log","grass_block","fern","stone"]
        let palette = names.map { BlockState(name: "minecraft:"+$0,properties: [:]) }
        let data = NBT.compound(["id":.string("mod:plant"),"Unknown":.long(99)])
        let source = BlockClipboard(dataVersion: 3955,size: SIMD3(8,1,1),palette: palette,
            indices: [0,1,2,3,4,5,6,BlockClipboard.omitted],objects: [.init(position: .init(x: 5,y: 0,z: 0),data: data)],
            entities: [.compound(["id":.string("minecraft:item"),"Pos":.list(type: 6,[.double(1),.double(0),.double(0)])])])
        let result = try FoliageCleanup.build(source,guide: nil)
        XCTAssertEqual(result.removed,2); XCTAssertEqual(result.protected,2)
        XCTAssertEqual(result.value.state(.init(x: 0,y: 0,z: 0)),BlockState.air)
        XCTAssertEqual(result.value.state(.init(x: 2,y: 0,z: 0)),palette[2])
        XCTAssertEqual(result.value.state(.init(x: 3,y: 0,z: 0)),palette[3])
        XCTAssertEqual(result.value.objects,source.objects)
        XCTAssertEqual(result.value.entities,source.entities)
        XCTAssertNil(result.value.state(.init(x: 7,y: 0,z: 0)))
        let crops = try FoliageCleanup.build(source,guide: nil,keepCrops: false)
        XCTAssertEqual(crops.removed,3); XCTAssertEqual(crops.protected,1)
    }
}
