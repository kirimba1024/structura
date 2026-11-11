import Assets
import DataUI
import Foundation
import TestSupport
import XCTest

@MainActor final class CatalogPreviewPerformanceTests: XCTestCase {
    func testPreparedImageLatencyAndStorageForTheCatalogAndReferenceCard() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let materials = try TestResources.java1211Materials()
        for (id, kind, side) in [("minecraft:oak_stairs", "block", 128), ("minecraft:pig", "entity", 128), ("minecraft:pig", "entity", 64)] {
            let fixture = materials.fingerprint + Data("catalog-raster-v1:\(id):\(kind):\(side):72-turn-frames:120ms-hover-delay".utf8)
            var preview = CatalogPreview()
            var frameCount = 0
            var pixelBytes = 0
            for phase in ["motion-cold", "motion-reuse", "reduce-motion"] {
                let motion = phase != "reduce-motion"
                try await benchmark.measure(
                    "catalog-\(id.split(separator: ":").last!)-\(side)-\(phase)", fixture: fixture,
                    units: motion ? 72 : 1, cache: phase, budget: 5000, viewport: "none-cpu-\(side)x\(side)",
                    prepare: {
                        preview = CatalogPreview()
                        if phase == "motion-reuse" { await preview.load(id, kind: kind, materials: materials, side: side) }
                    },
                    operation: { await preview.load(id, kind: kind, materials: materials, motion: motion, side: side) },
                    verify: { _ in
                        XCTAssertEqual(preview.identifier, id)
                        XCTAssertFalse(preview.running)
                        XCTAssertNil(preview.problem)
                        XCTAssertTrue(preview.isModel)
                        XCTAssertEqual(preview.frames.count, motion ? 72 : 1)
                        XCTAssertTrue(preview.frames.allSatisfy { $0.width > 0 && $0.height > 0 && $0.width <= side && $0.height <= side })
                        frameCount = preview.frames.count
                        pixelBytes = preview.frames.reduce(0) { $0 + $1.bytesPerRow * $1.height }
                    },
                    counters: { ["frames": frameCount, "image_storage_bytes": pixelBytes, "side": side, "hover_debounce_ms": 120] })
            }
        }
    }
}
