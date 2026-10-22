import TestSupport
import Voxel
import Meshing
import MapsCore
import WorldModel
@testable import WorldModel
import XCTest

final class PlacementPreparationTests: XCTestCase {
    func testPaletteRemappingKeepsFirstSeenOrderOmittedCellsAndNegativeCoordinates() throws {
        let stone = BlockState(name: "minecraft:stone",properties: [:]),dirt = BlockState(name: "minecraft:dirt",properties: [:])
        let size = SIMD3(17,17,17),sequence: [UInt32] = [.max,3,0,3,1]
        let value = BlockClipboard(dataVersion: 3955,size: size,palette: [dirt,.air,.init(name: "minecraft:glass",properties: [:]),stone],
            indices: (0..<(size.x*size.y*size.z)).map { sequence[$0%sequence.count] },objects: [])
        let origin = BlockPosition(x: -17,y: -17,z: -1)
        let columns = try ClipboardColumns.build(value,at: origin)
        let captured = try ClipboardCapture.read(value.selection(at: origin),columns: columns)
        XCTAssertEqual(captured.palette,[stone,dirt,.air])
        XCTAssertEqual(captured.dataVersion,value.dataVersion)
        for y in 0..<size.y { for z in 0..<size.z { for x in 0..<size.x {
            let point = BlockPosition(x: x,y: y,z: z)
            XCTAssertEqual(captured.state(point),value.state(point))
        } } }
    }

    func testLabelBasedComponentFilterMatchesThePreviousCellListResult() throws {
        let stone = BlockState(name: "minecraft:stone",properties: [:]),size = SIMD3(8,3,8)
        let value = BlockClipboard(dataVersion: 3955,size: size,palette: [stone,.air],
            indices: (0..<192).map { $0%11 == 0 ? .max : $0%4 == 0 ? 0 : 1 },objects: [])
        for connectivity in [6,26] { for minimum in [1,2,4] { for maximum in [1,2,Int.max] {
            let groups = try ComponentFilter.components(value,connectivity: connectivity)
            let keep = Set(groups.filter { $0.count >= minimum }.prefix(maximum).flatMap { $0 })
            let expected = try PlacementAnalysis.replacing(value,states: value.indices.indices.map { i in
                let state = value.indices[i] == .max ? nil : value.palette[Int(value.indices[i])]
                return state?.isAir == false && !keep.contains(i) ? .air : nil
            })
            let result = try ComponentFilter.keeping(value,minimum: minimum,maximumParts: maximum,connectivity: connectivity)
            XCTAssertEqual(result.palette,expected.palette); XCTAssertEqual(result.indices,expected.indices)
            XCTAssertEqual(result.objects,expected.objects); XCTAssertEqual(result.entities,expected.entities)
        } } }
    }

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
