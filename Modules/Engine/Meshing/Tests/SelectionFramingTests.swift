import Meshing
import WorldModel
import XCTest
import simd

final class SelectionFramingTests: XCTestCase {
    func testAsymmetricOverlaysCenterAndFitAllCornersWithoutChangingProjection() throws {
        let tangent = tan(35*Double.pi/180),rightPanel = 320.0
        let bounds = BlockSelection(.zero,.init(x: 63,y: 0,z: 0))
        let center = (bounds.lower.vector+bounds.upper.vector+1)/2
        for (width,height) in [(1040.0,480.0),(1040,650),(1040,900),(1440,900)] {
            let candidates = SelectionFraming.candidates(for: bounds,forward: .init(0,0,1),visibleAspect: (width-rightPanel)/height,tangent: tangent,
                viewportAspect: width/height,horizontalOffset: -rightPanel/width)
            for candidate in candidates {
                let side = simd_normalize(simd_cross(candidate.forward,SIMD3<Double>(0,1,0)))
                let up = simd_cross(side,candidate.forward)
                func project(_ point: SIMD3<Double>) -> SIMD2<Double> {
                    let delta = point-candidate.position,depth = simd_dot(delta,candidate.forward)
                    return .init((simd_dot(delta,side)/(depth*tangent*width/height)+1)*width/2,
                        (1-simd_dot(delta,up)/(depth*tangent))*height/2)
                }
                XCTAssertEqual(project(center).x,(width-rightPanel)/2,accuracy: 0.001)
                for mask in 0..<8 {
                    let p = bounds.lower.vector+SIMD3<Double>(mask & 1 == 0 ? 0 : 64,mask & 2 == 0 ? 0 : 1,mask & 4 == 0 ? 0 : 1)
                    let point = project(p)
                    XCTAssertGreaterThanOrEqual(point.x,0); XCTAssertLessThanOrEqual(point.x,width-rightPanel)
                    XCTAssertGreaterThanOrEqual(point.y,0); XCTAssertLessThanOrEqual(point.y,height)
                }
            }
        }
    }

    func testLargeSelectionsKeepUsefulCameraCandidatesWithinTheReadBudget() {
        let bounds = BlockSelection(.zero,.init(x: 511,y: 255,z: 511))
        let candidates = SelectionFraming.candidates(for: bounds,forward: SIMD3(0,0,1),visibleAspect: 0.4,tangent: 0.7)
        XCTAssertGreaterThan(SelectionFraming.columns(for: candidates,bounds: bounds).count,1024)
        let search = SelectionFraming.search(candidates,bounds: bounds)
        XCTAssertGreaterThan(search.candidates.count,1)
        XCTAssertLessThanOrEqual(search.columns.count,1024)
        XCTAssertEqual(search.candidates.first?.position,candidates.first?.position)
        XCTAssertTrue(SelectionFraming.columns(for: search.candidates,bounds: bounds).isSubset(of: search.columns))
    }

    func testProbesChooseAClearViewInsteadOfLookingThroughTheWall() throws {
        let point = BlockPosition(x: 8,y: 8,z: 8),bounds = BlockSelection(point,point)
        var indices = [UInt16](repeating: 0,count: 4096)
        for y in 0..<16 { for x in 0..<16 { indices[x+6*16+y*256] = 1 } }
        indices[point.index] = 1
        let address = ColumnAddress(x: 0,z: 0)
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0:SectionPage(y: 0,palette: [.air,BlockState(name: "minecraft:stone",properties: [:])],indices: indices)],sourceBytes: 0,fingerprint: 0)
        let candidates = SelectionFraming.candidates(for: bounds,forward: SIMD3(0,0,1),visibleAspect: 1,tangent: tan(35*Double.pi/180))
        let result = try XCTUnwrap(SelectionFraming.best(candidates,bounds: bounds,columns: [address:column]))
        XCTAssertTrue(result.cameraClear)
        XCTAssertEqual(result.visibleProbes,9)
        XCTAssertGreaterThan(result.camera.position.z,6.5)
        XCTAssertNotEqual(result.camera.position,candidates.first?.position)
    }

    func testCameraDistanceAccountsForTheUncoveredViewportAndCoordinatesStayFinite() {
        let bounds = BlockSelection(.zero,.init(x: 15,y: 7,z: 15)),center = (bounds.lower.vector+bounds.upper.vector+1)/2
        let wide = SelectionFraming.candidates(for: bounds,forward: simd_normalize(SIMD3(1.0,-1,1)),visibleAspect: 1.8,tangent: 0.7)
        let narrow = SelectionFraming.candidates(for: bounds,forward: simd_normalize(SIMD3(1.0,-1,1)),visibleAspect: 0.4,tangent: 0.7)
        XCTAssertEqual(wide.count,33); XCTAssertEqual(narrow.count,33)
        XCTAssertGreaterThan(simd_length(narrow[0].position-center),simd_length(wide[0].position-center))
        XCTAssertTrue(narrow.allSatisfy { CoordinateLimits.contains($0.position) })
        XCTAssertLessThanOrEqual(SelectionFraming.columns(for: narrow,bounds: bounds).count,1024)
    }
}
