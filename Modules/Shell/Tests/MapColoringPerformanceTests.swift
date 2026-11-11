import CryptoKit
import MapsCore
import Meshing
import WorldModel
import XCTest

@MainActor final class MapColoringPerformanceTests: XCTestCase {
    func testDenseMapColoringKeepsPixelsAndMeasuresEveryMode() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let width = 1024
        let count = width * width
        let geometry = MapGeometry(
            bounds: BlockSelection(.init(x: 0, y: -64, z: 0), .init(x: 1023, y: 319, z: 1023)),
            projection: .top, mode: .surface, plane: 0)
        let depths = (0..<count).map { Int32(80 + (($0 % width) / 16 + ($0 / width) / 8 * 3) % 128) }
        let known = Data((0..<count).map { UInt8($0 % 101 == 0 ? 0 : 255) })
        var pixels = Data(repeating: 128, count: count * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let bytes = bytes.bindMemory(to: UInt8.self)
            for index in 0..<count { bytes[index * 4 + 3] = index % 71 == 0 ? 0 : 255 }
        }
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: width, pixels: pixels, loaded: 4096, total: 4096,
            geometry: geometry, depths: depths, known: known)
        let fixture = pixels + depths.withUnsafeBytes { Data($0) } + known
        var hashes: [String: String] = [:]
        for style in [
            MapColorStyle(coloring: .height), MapColorStyle(coloring: .material, contours: true),
            MapColorStyle(coloring: .slope), MapColorStyle(coloring: .relief),
        ] {
            let name = style.coloring.rawValue.lowercased() + (style.contours ? "-contours" : "")
            var expected: Data?
            try await benchmark.measure(
                "dense-map-" + name, fixture: fixture, units: count, cache: "ready-depths-known-pixels", budget: 2000,
                viewport: "1024x1024 CPU colors; no GPU or window",
                operation: { try style.pixels(frame, height: .overworld) },
                verify: { result in
                    XCTAssertEqual(result.count, pixels.count)
                    if let expected { XCTAssertEqual(result, expected) } else { expected = result }
                    for index in stride(from: 0, to: count, by: 101) {
                        XCTAssertEqual(result[index * 4], pixels[index * 4])
                        XCTAssertEqual(result[index * 4 + 3], pixels[index * 4 + 3])
                    }
                    hashes[name] = SHA256.hash(data: result).map { String(format: "%02x", $0) }.joined()
                })
        }
        let data = try JSONSerialization.data(withJSONObject: hashes, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: benchmark.directory.appendingPathComponent("pixels.json"))
    }
}
