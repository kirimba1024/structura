import Voxel
import Meshing
import MapsCore
import WorldModel
@testable import WorldModel
import XCTest
@testable import Shell

final class PlacementPreparationTests: XCTestCase {
    func testFullBoxCopyAndMovePreparationAvoidPerCellMasksAtEveryScale() throws {
        for height in [16,64,256] {
            let size = SIMD3(32,height,32),origin = BlockPosition(x: -32,y: 0,z: -16)
            let value = BlockClipboard(dataVersion: 3955,size: size,palette: [.air],indices: Array(repeating: 0,count: size.x*size.y*size.z),objects: [])
            let bounds = value.selection(at: origin)
            let started = ProcessInfo.processInfo.systemUptime
            var previousCount = 0
            for _ in 0..<3 {
                var indices = value.indices
                for index in indices.indices {
                    let point = BlockPosition(x: origin.x+index%size.x,y: origin.y+index/(size.x*size.z),z: origin.z+index/size.x%size.z)
                    if !SelectionShape.box.contains(point,in: bounds,thickness: 1) { indices[index] = BlockClipboard.omitted }
                }
                let previous = BlockClipboard(dataVersion: value.dataVersion,size: size,palette: value.palette,indices: indices,objects: [])
                previousCount += previous.positions(at: origin).count
            }
            let previousMS = (ProcessInfo.processInfo.systemUptime-started)*1000/3
            let optimizedStart = ProcessInfo.processInfo.systemUptime
            var optimizedCount = 0
            for _ in 0..<3 {
                let copy = try value.filtered(in: bounds,shape: .box,cells: nil)
                optimizedCount += copy.sparsePositions(at: origin)?.count ?? copy.indices.count
                XCTAssertEqual(copy.indices,value.indices)
            }
            let optimizedMS = (ProcessInfo.processInfo.systemUptime-optimizedStart)*1000/3
            XCTAssertEqual(previousCount,optimizedCount)
            print("PLACEMENT_PREPARATION cells=\(value.indices.count) previous_ms=\(previousMS) current_ms=\(optimizedMS)")
        }
    }

    func testSparseCopyRetainsOmittedCellsAndNeverExpandsTheMovedSource() throws {
        let object = BlockEntity(position: .init(x: 1,y: 0,z: 0),data: .compound(["id":.string("minecraft:chest")]))
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,2),palette: [.air],indices: [0,BlockClipboard.omitted,0,0],objects: [object])
        let origin = BlockPosition(x: -2,y: 40,z: -2)
        let filtered = try value.filtered(in: value.selection(at: origin),shape: .box,cells: nil)
        XCTAssertEqual(filtered.indices,value.indices)
        XCTAssertTrue(filtered.objects.isEmpty)
        XCTAssertEqual(filtered.sparsePositions(at: origin),Set([origin,origin+SIMD3(0,0,1),origin+SIMD3(1,0,1)]))
    }
}
