import Assets
import Foundation
import Meshing
import Minecraft
import WorldModel

package struct AtlasSurface: Sendable {
    package var colors = [SIMD4<Float>](repeating: .zero, count: 256)
    package var heights = [Int32](repeating: .min, count: 256)
    package var known = Data(repeating: 255, count: 256)
    package var nativePixels: Data?
    package init() {}
}

package final class AtlasSurfaceRaster {
    private struct AppearanceKey: Hashable {
        let state: BlockState
        let biome: String
        let suppressFluid: Bool
    }
    private struct AtlasBlockAppearance {
        let pixels: [SIMD4<Float>]
        let mean: SIMD4<Float>
        let opaque: Bool
        let binary: Bool
        let fluid: Bool
        let translucent: Bool
    }
    package let materials: MaterialLibrary
    private var ids: [AppearanceKey: Int] = [:]
    private var appearances: [AtlasBlockAppearance] = []
    private var rays: [[Int]: SIMD4<Float>] = [:]
    package private(set) var limitations = Set<String>()
    package private(set) var patternHits = 0
    package private(set) var patternsBuilt = 0
    package private(set) var appearancesBuilt = 0

    package init(materials: MaterialLibrary) { self.materials = materials }

    package func render(_ column: ChunkColumn, native: Bool = false, check: @Sendable () throws -> Void = {}) throws -> AtlasSurface {
        try render(sections: column.sections.keys.sorted(by: >), native: native, check: check) { y in
            column.sections[y].map { ($0, column.biomes?[y]) }
        }
    }

    package func render(_ source: AtlasTerrainSource, check: @Sendable () throws -> Void = {}) throws -> AtlasSurface {
        try render(sections: source.sections, native: false, check: check, load: source.section)
    }

    private func render(
        sections: [Int], native: Bool, check: @Sendable () throws -> Void,
        load: (Int) throws -> (SectionPage, BiomePage?)?
    ) throws -> AtlasSurface {
        if appearances.count > 3000 {
            ids.removeAll()
            appearances.removeAll()
            rays.removeAll()
        }
        var result = AtlasSurface()
        if native { result.nativePixels = Data(count: 256 * 256 * 4) }
        var stacks = [[Int]](repeating: [], count: 256)
        var previous = [Int?](repeating: nil, count: 256)
        var previousFluid = [Bool](repeating: false, count: 256)
        var done = [Bool](repeating: false, count: 256)
        var fast = [Bool](repeating: false, count: 256)
        var remaining = 256
        var lastSection: Int?
        for sy in sections {
            try check()
            if remaining == 0 { break }
            if let lastSection, sy != lastSection - 1 {
                previous = .init(repeating: nil, count: 256)
                previousFluid = .init(repeating: false, count: 256)
            }
            lastSection = sy
            guard let (page, biomes) = try load(sy) else { continue }
            if page.palette.allSatisfy(\.isAir) || page.indices.uniformValue.map({ page.palette[Int($0)].isAir }) == true {
                previous = .init(repeating: nil, count: 256)
                previousFluid = .init(repeating: false, count: 256)
                continue
            }
            for y in stride(from: 15, through: 0, by: -1) {
                if remaining == 0 { break }
                for z in 0..<16 {
                    for x in 0..<16 {
                        let cell = x + z * 16
                        if done[cell] { continue }
                        let state = page.palette[Int(page.indices[cell + y * 256])]
                        if state.isOmitted {
                            result.known[cell] = 0
                            done[cell] = true
                            remaining -= 1
                            continue
                        }
                        if state.isAir {
                            previous[cell] = nil
                            previousFluid[cell] = false
                            continue
                        }
                        let worldY = page.y * 16 + y
                        let fluid = FluidKind.of(state) == 1
                        let suppressFluid = fluid && previousFluid[cell]
                        previousFluid[cell] = fluid
                        if suppressFluid && (state.name == "minecraft:water" || state.name == "minecraft:bubble_column") { continue }
                        let biome = biomes?.name(x, worldY, z) ?? "minecraft:plains"
                        let id = try appearance(state, biome: biome, suppressFluid: suppressFluid, check: check)
                        let value = appearances[id]
                        if value.mean.w == 0 { continue }
                        if result.heights[cell] == .min { result.heights[cell] = Int32(worldY) }
                        if id == previous[cell] && (value.binary || value.fluid || value.translucent) { continue }
                        previous[cell] = id
                        if value.opaque && stacks[cell].isEmpty && !native {
                            result.colors[cell] = value.mean
                            fast[cell] = true
                        } else {
                            stacks[cell].append(id)
                        }
                        if value.opaque {
                            done[cell] = true
                            remaining -= 1
                        }
                    }
                }
            }
        }
        for z in 0..<16 {
            try check()
            for x in 0..<16 {
                let cell = x + z * 16
                let stack = stacks[cell]
                guard result.known[cell] != 0 else { continue }
                if !fast[cell] {
                    if !native, let color = rays[stack] {
                        result.colors[cell] = color
                        patternHits += 1
                    } else {
                        var pixels = [SIMD4<Float>](repeating: .zero, count: 256)
                        for id in stack {
                            let top = appearances[id].pixels
                            for i in pixels.indices { pixels[i] += top[i] * (1 - pixels[i].w) }
                        }
                        let mean = pixels.reduce(.zero, +) / 256
                        result.colors[cell] = mean
                        if rays.count < 8192 { rays[stack] = mean }
                        patternsBuilt += 1
                        if native {
                            for py in 0..<16 {
                                for px in 0..<16 {
                                    let rgba = AtlasColor.rgba(pixels[px + py * 16])
                                    let offset = ((x * 16 + px) + (z * 16 + py) * 256) * 4
                                    for c in 0..<4 { result.nativePixels![offset + c] = rgba[c] }
                                }
                            }
                        }
                    }
                }
            }
        }
        return result
    }

    private func appearance(_ state: BlockState, biome: String, suppressFluid: Bool, check: @Sendable () throws -> Void) throws -> Int {
        let key = AppearanceKey(
            state: state, biome: BiomeColors.kind(state) == nil && FluidKind.of(state) != 1 ? "minecraft:plains" : biome,
            suppressFluid: suppressFluid)
        if let id = ids[key] { return id }
        guard appearances.count < 4096 else { throw WorldError.invalid("Atlas appearance cache exceeded its per-column limit") }
        let value = BlockClipboard(dataVersion: MinecraftTarget.dataVersion, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: [])
        let original = try SurfaceMesh.build(value, materials: materials, biome: key.biome, check: check)
        let water = Set([materials.layers["water_still"], materials.layers["water_flow"]].compactMap { $0 }.map(Int.init))
        let mesh = suppressFluid ? SurfaceMesh(faces: original.faces.filter { !water.contains($0.texture) }, limitations: original.limitations) : original
        let image = try OrthographicRaster.tile(mesh, materials: materials, projection: .top, side: 16)
        if !mesh.limitations.isEmpty { limitations.insert(state.identifier) }
        if let bounds = mesh.bounds, bounds.lower.x < -0.0001 || bounds.lower.z < -0.0001 || bounds.upper.x > 1.0001 || bounds.upper.z > 1.0001 {
            limitations.insert("Model extends outside its cell: " + state.identifier)
        }
        let pixels = stride(from: 0, to: image.pixels.count, by: 4).map { i in
            AtlasColor.linear(SIMD4(image.pixels[i], image.pixels[i + 1], image.pixels[i + 2], image.pixels[i + 3]))
        }
        let material = materials.material(state)
        let id = appearances.count
        appearances.append(
            AtlasBlockAppearance(
                pixels: pixels, mean: pixels.reduce(.zero, +) / 256, opaque: pixels.allSatisfy { $0.w == 1 },
                binary: pixels.allSatisfy { $0.w == 0 || $0.w == 1 },
                fluid: state.name == "minecraft:water" || state.name == "minecraft:bubble_column", translucent: material.kind == .translucent))
        ids[key] = id
        appearancesBuilt += 1
        return id
    }
}

package enum AtlasColor {
    private static let decode: [Float] = (0..<256).map {
        let x = Float($0) / 255
        return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }

    package static func linear(_ rgba: SIMD4<UInt8>) -> SIMD4<Float> {
        let alpha = Float(rgba.w) / 255
        return SIMD4(decode[Int(rgba.x)] * alpha, decode[Int(rgba.y)] * alpha, decode[Int(rgba.z)] * alpha, alpha)
    }

    package static func rgba(_ value: SIMD4<Float>) -> SIMD4<UInt8> {
        guard value.w > 0 else { return .zero }
        var result = SIMD4<UInt8>(repeating: 0)
        for i in 0..<3 {
            let linear = max(0, min(1, value[i] / value.w))
            let srgb = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
            result[i] = UInt8(clamping: Int((srgb * 255).rounded()))
        }
        result.w = UInt8(clamping: Int((value.w * 255).rounded()))
        return result
    }
}
