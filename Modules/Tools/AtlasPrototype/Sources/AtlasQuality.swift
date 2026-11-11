import Assets
import AtlasCore
import Foundation
import MapsCore
import Meshing
import WorldFiles
import WorldModel

struct AtlasQualitySample: Codable, Sendable {
    let x: Int
    let z: Int
    let meanAbsoluteRGBError: Double
    let p95RGBError: Int
    let maximumRGBError: Int
    let alphaMeanAbsoluteError: Double
    let overviewMeanAbsoluteRGBError: Double
    let overviewP95RGBError: Int
    let knownCells: Int
    let prototype: String
    let reference: String
    let limitations: [String]
}

struct AtlasQualityResult: Codable, Sendable {
    let samples: [AtlasQualitySample]
    let candidates: Int
    let candidateBounds: [Int]
    let selection: String
}

enum AtlasQuality {
    static func run(world: URL, catalog: AtlasCatalog, materials: MaterialLibrary, store: AtlasTileStore, output: URL, count: Int) throws -> AtlasQualityResult
    {
        var all: [ColumnAddress] = []
        for job in catalog.jobs {
            guard let tile = try store.read(job.key) else { throw WorldError.invalid("Quality sampling requires the completed full-build cache") }
            for address in job.columns {
                let x = (address.x * 16 + 8 - job.key.x * job.key.span) / job.key.step
                let z = (address.z * 16 + 8 - job.key.z * job.key.span) / job.key.step
                if tile.known[x + z * job.key.side] > 0 { all.append(address) }
            }
        }
        guard !all.isEmpty else { throw WorldError.invalid("No decoded terrain columns are available for quality sampling") }
        all.sort()
        let dimension = max(1, Int(ceil(sqrt(Double(count)))))
        let low = ColumnAddress(x: all.map(\.x).min()!, z: all.map(\.z).min()!)
        let high = ColumnAddress(x: all.map(\.x).max()!, z: all.map(\.z).max()!)
        var chosen = Set<ColumnAddress>()
        var result: [AtlasQualitySample] = []
        let raster = AtlasSurfaceRaster(materials: materials)
        let reader = AnvilReader(world: world)
        for z in 0..<dimension {
            for x in 0..<dimension where chosen.count < count {
                let tx = Double(low.x) + (Double(x) + 0.5) / Double(dimension) * Double(high.x - low.x)
                let tz = Double(low.z) + (Double(z) + 0.5) / Double(dimension) * Double(high.z - low.z)
                guard
                    let address = all.filter({ !chosen.contains($0) }).min(by: { a, b in
                        pow(Double(a.x) - tx, 2) + pow(Double(a.z) - tz, 2) < pow(Double(b.x) - tx, 2) + pow(Double(b.z) - tz, 2)
                    }), chosen.insert(address).inserted
                else { continue }
                guard let column = try reader.read(address) else { throw WorldError.invalid("Quality chunk disappeared") }
                let surface = try raster.render(column, native: true, check: { try Task.checkCancellation() })
                let reference = try reference(column, materials: materials)
                let prototype = surface.nativePixels!
                let name = "\(address.x)-\(address.z)"
                let prototypeURL = output.appendingPathComponent(name + "-prototype.png")
                let referenceURL = output.appendingPathComponent(name + "-reference.png")
                try AtlasImages.write(prototype, width: 256, height: 256, to: prototypeURL)
                try AtlasImages.write(reference, width: 256, height: 256, to: referenceURL)
                var errors: [Int] = []
                var alpha = 0.0
                for i in stride(from: 0, to: reference.count, by: 4) {
                    let a = AtlasColor.linear(SIMD4(prototype[i], prototype[i + 1], prototype[i + 2], prototype[i + 3]))
                    let b = AtlasColor.linear(SIMD4(reference[i], reference[i + 1], reference[i + 2], reference[i + 3]))
                    for c in 0..<3 { errors.append(Int((abs(a[c] - b[c]) * 255).rounded())) }
                    alpha += Double(abs(Int(prototype[i + 3]) - Int(reference[i + 3])))
                }
                errors.sort()
                var overviewErrors: [Int] = []
                for oz in 0..<4 {
                    for ox in 0..<4 {
                        var referenceMean = SIMD4<Float>.zero
                        var prototypeMean = SIMD4<Float>.zero
                        for bz in 0..<4 { for bx in 0..<4 { prototypeMean += surface.colors[ox * 4 + bx + (oz * 4 + bz) * 16] } }
                        prototypeMean /= 16
                        for py in 0..<64 {
                            for px in 0..<64 {
                                let i = (ox * 64 + px + (oz * 64 + py) * 256) * 4
                                referenceMean += AtlasColor.linear(SIMD4(reference[i], reference[i + 1], reference[i + 2], reference[i + 3]))
                            }
                        }
                        referenceMean /= 4096
                        for c in 0..<3 { overviewErrors.append(Int((abs(referenceMean[c] - prototypeMean[c]) * 255).rounded())) }
                    }
                }
                overviewErrors.sort()
                result.append(
                    AtlasQualitySample(
                        x: address.x, z: address.z,
                        meanAbsoluteRGBError: Double(errors.reduce(0, +)) / Double(errors.count), p95RGBError: errors[errors.count * 95 / 100],
                        maximumRGBError: errors.last ?? 0, alphaMeanAbsoluteError: alpha / 65536,
                        overviewMeanAbsoluteRGBError: Double(overviewErrors.reduce(0, +)) / Double(overviewErrors.count),
                        overviewP95RGBError: overviewErrors[overviewErrors.count * 95 / 100],
                        knownCells: surface.known.filter { $0 != 0 }.count, prototype: prototypeURL.path, reference: referenceURL.path,
                        limitations: raster.limitations.sorted()))
            }
        }
        return AtlasQualityResult(
            samples: result, candidates: all.count, candidateBounds: [low.x, low.z, high.x, high.z],
            selection:
                "Nearest distinct decoded column to each cell of a fixed spatial grid over decoded terrain bounds; candidates come from verified tile coverage."
        )
    }

    static func reference(_ column: ChunkColumn, materials: MaterialLibrary) throws -> Data {
        let packet = try TerrainMesher.build(column, neighbors: [:], materials: materials, merge: true, check: { try Task.checkCancellation() })
        let faces = try (packet.opaque + packet.translucent + packet.overlays).map {
            try SurfaceMesh.unpack($0, offset: .zero, models: materials.models?.quads ?? [])
        }
        let mesh = SurfaceMesh(faces: faces, limitations: packet.approximateStates.sorted())
        let lower = (column.sections.keys.min() ?? 0) * 16
        let upper = (column.sections.keys.max() ?? 0) * 16 + 15
        let geometry = MapGeometry(
            bounds: BlockSelection(.init(x: 0, y: lower, z: 0), .init(x: 15, y: upper, z: 15)),
            projection: .top, mode: .surface, plane: 0)
        return Data(try MapProjectionRaster.selection(mesh, materials: materials, geometry: geometry, origin: .zero, pixelsPerBlock: 16).pixels)
    }
}
