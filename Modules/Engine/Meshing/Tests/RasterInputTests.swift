import Assets
import Meshing
import XCTest

final class RasterInputTests: XCTestCase {
    func testRasterRejectsOverflowAndOutOfBudgetImagesBeforeAllocation() throws {
        let mesh = SurfaceMesh(faces: [], limitations: [])
        let materials = MaterialLibrary(textures: [], layers: [:])
        for size in [SIMD2(Int.max, 1), SIMD2(1, Int.max), SIMD2(4097, 1), SIMD2(1, 4097), SIMD2(0, 1), SIMD2(1, -1)] {
            XCTAssertThrowsError(try OrthographicRaster.raster(mesh, materials: materials, width: size.x, height: size.y, project: { $0 }))
        }
        let image = try OrthographicRaster.raster(mesh, materials: materials, width: 1, height: 1, project: { $0 })
        XCTAssertEqual(image.pixels, [0, 0, 0, 0])
    }
}
