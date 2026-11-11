import Analysis
import Assets
import MapsCore
import Meshing
import WorldFiles
import XCTest

@testable import Shell

final class AnimationTests: XCTestCase {
    func testFrameDurationsLoopAndInterpolation() {
        let animation = TextureAnimation(base: 2, frames: [2, 4], durations: [2, 3], interpolate: true)
        XCTAssertEqual(animation.sample(at: 0), SIMD4(2, 4, 0, 0))
        let halfway = animation.sample(at: 0.05)
        XCTAssertEqual(Float(bitPattern: halfway.z), 0.5)
        XCTAssertEqual(animation.sample(at: 0.1).x, 4)
        XCTAssertEqual(animation.sample(at: 0.25).x, 2)
        XCTAssertEqual(TextureAnimation(base: 0, frames: [0, 1], durations: [1, 1], interpolate: false).sample(at: 0.025).z, 0)
    }
    func testTextureSequenceUsesDeclaredFramesAndBounds() throws {
        let red: [UInt8] = [255, 0, 0, 255]
        let blue: [UInt8] = [0, 0, 255, 255]
        let pixels = Array(repeating: red, count: 256).flatMap { $0 } + Array(repeating: blue, count: 256).flatMap { $0 }
        let png = try ExportImages.png(pixels, width: 16, height: 32)
        let metadata = Data(#"{"animation":{"frametime":2,"interpolate":true,"frames":[1,{"index":0,"time":4},1]}}"#.utf8)
        let result = try BlockTextureLoader.load(png, metadata: metadata, name: "test", base: 7)
        XCTAssertEqual(result.textures.count, 2)
        XCTAssertEqual(result.animation?.frames, [7, 8, 7])
        XCTAssertEqual(result.animation?.durations, [2, 4, 2])
        XCTAssertNotEqual(result.textures[0].rgba, result.textures[1].rgba)
        XCTAssertThrowsError(try BlockTextureLoader.load(png, metadata: Data(#"{"animation":{"frames":[2]}}"#.utf8), name: "bad", base: 0))
    }
}
