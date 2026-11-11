import Assets
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

@MainActor final class MaterialCachePerformanceTests: XCTestCase {
    func testNativeHotSetsAcrossBothCacheLimitsAndTheNextTerrainPacket() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let template = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(template.guide)
        var states: [BlockState] = []
        for entry in guide.entries.filter({ $0.kinds.contains("block") && $0.id.hasPrefix("minecraft:") }).sorted(by: { $0.id < $1.id }) {
            var variants: [[String: String]] = [[:]]
            for key in entry.properties.keys.sorted() {
                variants = variants.flatMap { properties in
                    entry.properties[key, default: []].sorted().map { value in
                        var next = properties
                        next[key] = value
                        return next
                    }
                }
            }
            states += variants.map { BlockState(name: entry.id, properties: $0) }.filter { !$0.isAir }
        }
        XCTAssertGreaterThan(states.count, 8192 + 256)
        XCTAssertEqual(Set(states).count, states.count)
        let stride = states.count / 256
        let hot = (0..<256).map { states[$0 * stride] }
        let hotSet = Set(hot)
        let others = states.filter { !hotSet.contains($0) }
        let fixture = template.fingerprint + Data(states.map(\.identifier).joined(separator: "\n").utf8)
        for render in [false, true] {
            let limit = render ? 4096 : 8192
            let seed = Array(others.prefix(limit - hot.count)) + hot
            let rare = Array(others.dropFirst(limit - hot.count).prefix(64))
            let reference = independent(template)
            let signatures = Dictionary(
                uniqueKeysWithValues: (seed + rare).map { state in
                    (state, render ? signature(RenderBlock(state: state, materials: reference)) : signature(reference.material(state)))
                })
            var materials = independent(template)
            var blocks = RenderBlockCache(materials: materials)
            var retainedMaterials = 0
            let queries: [(String, [BlockState])] = [
                ("cold-fill", seed + [rare[0]]),
                ("warm-hot", (0..<16).flatMap { _ in hot }),
                ("overflow-hot", [rare[0]] + hot),
                ("rare-hot", rare.flatMap { [$0] + hot }),
            ]
            for (name, values) in queries {
                let expected = values.reduce(UInt64(0)) { $0 &+ signatures[$1, default: 0] }
                try await benchmark.measure(
                    "\(render ? "render" : "material")-cache-\(name)", fixture: fixture,
                    units: values.count, cache: name, budget: 5000, viewport: "none-cpu-cache",
                    prepare: {
                        materials = self.independent(template)
                        blocks = RenderBlockCache(materials: materials)
                        if name != "cold-fill" {
                            for state in seed {
                                if render { _ = blocks.block(state) } else { _ = materials.material(state) }
                            }
                        }
                    },
                    operation: {
                        var checksum: UInt64 = 0
                        for state in values {
                            checksum &+= render ? self.signature(blocks.block(state)) : self.signature(materials.material(state))
                        }
                        return checksum
                    },
                    verify: { value in
                        XCTAssertEqual(value, expected)
                        retainedMaterials = materials.cachedMaterialCount
                        XCTAssertLessThanOrEqual(retainedMaterials, 8192)
                    },
                    counters: { ["limit": limit, "hot_states": hot.count, "rare_states": rare.count, "material_entries": retainedMaterials] })
            }
            if render {
                let column = ChunkColumn(
                    address: .init(x: 0, z: 0), dataVersion: 3955,
                    sections: [0: SectionPage(y: 0, palette: hot, indices: (0..<4096).map { UInt16($0 % hot.count) })], sourceBytes: 0, fingerprint: 0)
                let expected = TerrainMesher.build(column, neighbors: [:], materials: reference)
                try await benchmark.measure(
                    "render-cache-overflow-terrain", fixture: fixture + Data("16x16x16; hot palette repeated in section order".utf8),
                    units: 4096, cache: "overflow", budget: 5000, viewport: "none-cpu-terrain",
                    prepare: {
                        materials = self.independent(template)
                        blocks = RenderBlockCache(materials: materials)
                        for state in seed { _ = blocks.block(state) }
                    },
                    operation: {
                        _ = blocks.block(rare[0])
                        return TerrainMesher.build(column, neighbors: [:], materials: materials, blocks: blocks)
                    },
                    verify: { packet in
                        XCTAssertEqual(packet.address, expected.address)
                        XCTAssertEqual(packet.minimumY, expected.minimumY)
                        XCTAssertEqual(packet.maximumY, expected.maximumY)
                        XCTAssertEqual(packet.approximateStates, expected.approximateStates)
                        XCTAssertEqual(packet.issues, expected.issues)
                        for (actual, original) in [
                            (packet.opaque, expected.opaque), (packet.translucent, expected.translucent), (packet.overlays, expected.overlays),
                        ] {
                            XCTAssertEqual(actual.count, original.count)
                            for (a, b) in zip(actual, original) {
                                XCTAssertEqual(a.position, b.position)
                                XCTAssertEqual(a.surface, b.surface)
                                XCTAssertEqual(a.tint, b.tint)
                                XCTAssertEqual(a.shape, b.shape)
                                XCTAssertEqual(a.light, b.light)
                            }
                        }
                    })
            }
        }
    }

    private func signature(_ material: BlockMaterial) -> UInt64 {
        material.faces.reduce(UInt64(material.tint) &+ UInt64(material.kind.rawValue)) { $0 &* 31 &+ UInt64($1) }
    }

    private func signature(_ block: RenderBlock) -> UInt64 {
        block.occlusion.reduce(UInt64(block.tint) &+ UInt64(block.groups.count)) { $0 &+ $1.bits.x &+ $1.bits.y &+ $1.bits.z &+ $1.bits.w }
    }

    private func independent(_ source: MaterialLibrary) -> MaterialLibrary {
        MaterialLibrary(
            textures: source.textures, layers: source.layers, models: source.models, objects: source.objects,
            animations: source.animations, biomes: source.biomes, guide: source.guide, atmosphere: source.atmosphere,
            sourceArchives: source.sourceArchives, portals: source.portals, creativeCatalog: source.creativeCatalog, surfaceRules: source.surfaceRules)
    }
}
