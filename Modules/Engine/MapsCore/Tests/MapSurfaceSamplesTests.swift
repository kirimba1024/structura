import Foundation
import MapsCore
import Meshing
import WorldModel
import XCTest

final class MapSurfaceSamplesTests: XCTestCase {
    func testCachedMemorySizePreservesThePaletteAndEncodedSchema() throws {
        let state = BlockState(name: "minecraft:oak_log", properties: ["axis": "y", "custom": "preserved"])
        let values = [MapSurfaceSample(states: [state], biome: "minecraft:forest"), MapSurfaceSample(states: [], biome: "minecraft:plains")]
        let samples = MapSurfaceSamples(Array(repeating: values, count: 128).flatMap { $0 })
        let expected = 512 + values.reduce(0) { $0 + 64 + $1.biome.utf8.count + $1.states.reduce(0) { $0 + 64 + $1.identifier.utf8.count } }
        XCTAssertEqual(samples.byteCount, expected)
        let data = try JSONEncoder().encode(samples)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["palette", "cells"])
        let decoded = try JSONDecoder().decode(MapSurfaceSamples.self, from: data)
        XCTAssertEqual(decoded, samples)
        XCTAssertEqual(decoded.byteCount, expected)
        let legacy = try JSONEncoder().encode(Array(samples))
        XCTAssertEqual(try JSONDecoder().decode(MapSurfaceSamples.self, from: legacy), samples)
    }
}
