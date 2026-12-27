import Assets
import Document
import Formats
import Foundation
import MapsCore
import Meshing
import RenderStyle
import Voxel
import WorldModel
import simd

package struct ProjectionLayers: OptionSet, Hashable, Codable, Sendable {
    package let rawValue: Int
    package static let envelope = ProjectionLayers(rawValue: Int(RenderVolumeEnvelope))
    package static let aura = ProjectionLayers(rawValue: Int(RenderVolumeAura))
    package static let cavern = ProjectionLayers(rawValue: Int(RenderVolumeCavern))
    package static let ground = ProjectionLayers(rawValue: Int(RenderVolumeGround))
    package static let volumes: ProjectionLayers = [.envelope, .aura, .cavern]
    package init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

package enum ProjectionColoring: String, CaseIterable, Codable, Sendable {
    case blocks = "Blocks"
    case families = "Families"
    package var title: String {
        switch self {
        case .blocks: "Blocks"
        case .families: "Families"
        }
    }
}

package struct ProjectionView: Sendable {
    package let geometry: MapGeometry
    package let contentGeometry: MapGeometry
    package let contentPixelsPerBlock: Int
    package let pixels: [UInt8]
    package let depths: [Int32]
    package var pixelsPerBlock = 1
    package var pixelWidth: Int { geometry.width * pixelsPerBlock }
    package var pixelHeight: Int { geometry.height * pixelsPerBlock }

    package func block(x: Int, y: Int) -> BlockPosition? {
        guard (0..<geometry.width).contains(x), (0..<geometry.height).contains(y) else { return nil }
        let depth = depths[x + y * geometry.width]
        return depth < 0 ? nil : geometry.position(x: x, y: y, depth: Int(depth))
    }
    package init(
        geometry: MapGeometry, pixels: [UInt8], depths: [Int32], pixelsPerBlock: Int = 1, contentGeometry: MapGeometry? = nil,
        contentPixelsPerBlock: Int? = nil
    ) {
        self.geometry = geometry
        self.contentGeometry = contentGeometry ?? geometry
        self.contentPixelsPerBlock = contentPixelsPerBlock ?? pixelsPerBlock
        self.pixels = pixels
        self.depths = depths
        self.pixelsPerBlock = pixelsPerBlock
    }
}

package struct ProjectionSheet: Sendable {
    package let id = UUID()
    package let views: [ProjectionView]
    package let groundY: Int?
    package let cavernRadius: Double?
    package let limitations: [String]
    package let volumeOverlay: VolumeOverlay?
    package let volumeData: ProjectionVolumeData?
    package init(
        views: [ProjectionView], groundY: Int?, cavernRadius: Double?, limitations: [String] = [], volumeOverlay: VolumeOverlay? = nil,
        volumeData: ProjectionVolumeData? = nil
    ) {
        self.views = views
        self.groundY = groundY
        self.cavernRadius = cavernRadius
        self.limitations = limitations
        self.volumeOverlay = volumeOverlay
        self.volumeData = volumeData
    }
}

package enum SelectionProjections {
    package static let cellLimit = 1 << 24
    package static let roomPixelLimit = 2_097_152
    package static let order: [OrthographicProjection] = [.top, .north, .east, .bottom, .south, .west]
    package static let background = SIMD3<Double>(236, 234, 222)
    package static let styles: [(layer: ProjectionLayers, color: SIMD3<Double>, opacity: Double)] = [
        (.cavern, SIMD3(88, 132, 235), 0.14), (.aura, SIMD3(56, 192, 224), 0.22), (.envelope, SIMD3(224, 84, 196), 0.32),
    ]
    package static let familyColors: [String: SIMD3<Double>] = [
        "grass": SIMD3(92, 151, 72), "plant": SIMD3(81, 132, 71), "dirt": SIMD3(133, 91, 57), "sand": SIMD3(210, 190, 133), "log": SIMD3(91, 62, 39),
        "wood": SIMD3(151, 105, 61), "stone": SIMD3(143, 149, 157), "brick": SIMD3(119, 123, 132), "glass": SIMD3(104, 188, 205),
        "terracotta": SIMD3(174, 112, 86), "metal": SIMD3(104, 112, 125), "light": SIMD3(244, 187, 68),
    ]

    static func modelBounds(_ extent: (lower: SIMD3<Float>, upper: SIMD3<Float>), origin: BlockPosition) -> BlockSelection? {
        guard
            (0..<3).allSatisfy({
                extent.lower[$0].isFinite && extent.upper[$0].isFinite
                    && abs(extent.lower[$0]) <= Float(CoordinateLimits.horizontal.upperBound)
                    && abs(extent.upper[$0]) <= Float(CoordinateLimits.horizontal.upperBound)
            })
        else { return nil }
        let lower = SIMD3(Int(floor(extent.lower.x)), Int(floor(extent.lower.y)), Int(floor(extent.lower.z)))
        let upper = SIMD3(Int(ceil(extent.upper.x)), Int(ceil(extent.upper.y)), Int(ceil(extent.upper.z)))
        return BlockSelection(
            BlockPosition(x: origin.x + lower.x, y: origin.y + lower.y, z: origin.z + lower.z),
            BlockPosition(x: origin.x + max(lower.x, upper.x - 1), y: origin.y + max(lower.y, upper.y - 1), z: origin.z + max(lower.z, upper.z - 1)))
    }

    package static func render(
        _ value: BlockClipboard, origin: BlockPosition, materials: MaterialLibrary?, coloring: ProjectionColoring, layers: ProjectionLayers,
        scope: ProjectionScope = .selection, volumes: ProjectionVolumes? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> ProjectionSheet {
        try check()
        try value.validate()
        let includesEntities = scope == .structure && value.entities?.isEmpty == false
        if scope == .selection, value.size == SIMD3(repeating: 1), let materials, !includesEntities {
            return try blockTextures(value, origin: origin, materials: materials, check: check)
        }
        guard value.indices.count <= cellLimit else {
            throw WorldError.invalid("Projections cover up to \(cellLimit.formatted()) blocks; select a smaller area")
        }
        let mesh: SurfaceMesh?
        if includesEntities {
            guard let materials else { throw WorldError.invalid("Entity textures are still loading") }
            guard value.indices.count <= SelectionModel.cellLimit else {
                throw WorldError.invalid("Detailed room projections cover up to \(SelectionModel.cellLimit.formatted()) cells when entities are present.")
            }
            let built = try SurfaceMesh.build(value, materials: materials, check: check)
            guard built.faces.count <= SelectionModel.faceLimit else {
                throw WorldError.invalid("Detailed room projections exceed the geometry budget of \(SelectionModel.faceLimit.formatted()) faces.")
            }
            mesh = built
        } else {
            mesh = nil
        }
        let volumes = try volumes ?? prepareVolumes(value, origin: origin, layers: layers, scope: scope, check: check)
        let volumeData = volumes?.data
        let padded = layers.isDisjoint(with: .volumes) ? nil : volumeData?.envelope
        try check()
        let offset = padded?.offset ?? .zero
        let size = padded?.size ?? value.size
        let low = BlockPosition(x: origin.x - offset.x, y: origin.y - offset.y, z: origin.z - offset.z)
        var contentBounds = value.selection(at: origin)
        if let extent = mesh?.bounds {
            guard let model = modelBounds(extent, origin: origin) else { throw WorldError.invalid("The room contains invalid model bounds") }
            contentBounds = contentBounds.union(model)
        }
        let layerBounds = BlockSelection(low, BlockPosition(x: low.x + size.x - 1, y: low.y + size.y - 1, z: low.z + size.z - 1))
        let bounds = contentBounds.union(layerBounds)
        let dimensions = bounds.dimensions
        func samplingDensity(_ size: SIMD3<Int>) -> Int { mesh == nil ? 1 : max(1, min(16, 256 / max(size.x, size.y, size.z))) }
        let density = samplingDensity(dimensions)
        let contentDensity = samplingDensity(contentBounds.dimensions)
        if scope == .structure {
            guard (0..<3).allSatisfy({ dimensions[$0] <= roomPixelLimit }) else {
                throw WorldError.invalid("Six sides exceed the room image dimensions budget")
            }
            let samples = 2 * (dimensions.x * dimensions.y + dimensions.x * dimensions.z + dimensions.y * dimensions.z) * density * density
            guard samples <= roomPixelLimit else {
                throw WorldError.invalid(
                    "Six sides exceed the \(roomPixelLimit.formatted()) pixel budget. Reduce the structure dimensions or turn off volume layers.")
            }
        }
        let planes =
            padded.map { envelope in
                styles.filter { layers.contains($0.layer) }.map {
                    style -> (style: (layer: ProjectionLayers, color: SIMD3<Double>, opacity: Double), planes: [[Bool]]) in
                    let mask = style.layer == .cavern ? envelope.cavern : style.layer == .aura ? envelope.aura : envelope.envelope
                    return (style, flattened(mask, size: size))
                }
            } ?? []
        let ground = layers.contains(.ground) ? volumeData?.ground : nil
        let views = try order.map { projection in
            let geometry = MapGeometry(bounds: bounds, projection: projection, mode: .surface, plane: 0)
            let contentGeometry = MapGeometry(bounds: contentBounds, projection: projection, mode: .surface, plane: 0)
            let pixelWidth = geometry.width * density
            let pixelHeight = geometry.height * density
            var canvas = [SIMD3<Double>](repeating: background, count: pixelWidth * pixelHeight)
            var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
            var colors: [UInt32: SIMD3<Double>] = [:]
            if let mesh, let materials {
                let image = try MapProjectionRaster.selection(mesh, materials: materials, geometry: geometry, origin: origin, pixelsPerBlock: density)
                for index in canvas.indices {
                    let alpha = Double(image.pixels[index * 4 + 3]) / 255
                    canvas[index] =
                        SIMD3(Double(image.pixels[index * 4]), Double(image.pixels[index * 4 + 1]), Double(image.pixels[index * 4 + 2])) * alpha + background
                        * (1 - alpha)
                }
            } else {
                for y in 0..<geometry.height {
                    try check()
                    for x in 0..<geometry.width {
                        for depth in 0..<geometry.depth {
                            let p = geometry.position(x: x, y: y, depth: depth)
                            let v = SIMD3(p.x - origin.x, p.y - origin.y, p.z - origin.z)
                            guard v.x >= 0, v.y >= 0, v.z >= 0, v.x < value.size.x, v.y < value.size.y, v.z < value.size.z else { continue }
                            let index = value.indices[v.x + v.z * value.size.x + v.y * value.size.x * value.size.z]
                            guard index != BlockClipboard.omitted, !value.palette[Int(index)].isAir else { continue }
                            if colors[index] == nil {
                                colors[index] = color(value.palette[Int(index)], materials: materials, coloring: coloring, face: projection.face)
                            }
                            canvas[x + y * geometry.width] = colors[index]!
                            depths[x + y * geometry.width] = Int32(depth)
                            break
                        }
                    }
                }
            }
            for (style, flat) in planes {
                let plane = projected(flat, geometry: geometry, low: low, size: size)
                for y in 0..<pixelHeight {
                    for x in 0..<pixelWidth where plane[x / density + (y / density) * geometry.width] {
                        let index = x + y * pixelWidth
                        canvas[index] = canvas[index] * (1 - style.opacity) + style.color * style.opacity
                    }
                }
                if style.layer == .envelope {
                    let width = geometry.width
                    let height = geometry.height
                    for y in 0..<height {
                        for x in 0..<width where plane[x + y * width] {
                            let inside =
                                x > 0 && y > 0 && x < width - 1 && y < height - 1 && plane[x - 1 + y * width] && plane[x + 1 + y * width]
                                && plane[x + (y - 1) * width] && plane[x + (y + 1) * width]
                            if !inside {
                                for dy in 0..<density {
                                    for dx in 0..<density {
                                        canvas[x * density + dx + (y * density + dy) * pixelWidth] = style.color * 0.8
                                    }
                                }
                            }
                        }
                    }
                }
            }
            var pixels = [UInt8](repeating: 255, count: canvas.count * 4)
            for (i, color) in canvas.enumerated() {
                for channel in 0..<3 { pixels[i * 4 + channel] = UInt8(min(255, max(0, color[channel])).rounded(.towardZero)) }
            }
            return ProjectionView(
                geometry: geometry, pixels: pixels, depths: depths, pixelsPerBlock: density,
                contentGeometry: contentGeometry, contentPixelsPerBlock: contentDensity)
        }
        return ProjectionSheet(
            views: views, groundY: ground, cavernRadius: padded?.cavernRadius, limitations: mesh?.limitations ?? [],
            volumeOverlay: volumes?.overlay, volumeData: volumeData)
    }

    private static func blockTextures(
        _ value: BlockClipboard, origin: BlockPosition, materials: MaterialLibrary,
        check: @Sendable () throws -> Void
    ) throws -> ProjectionSheet {
        let mesh = try SurfaceMesh.build(value.withoutEntities, materials: materials, check: check)
        let views = try order.map { projection in
            try check()
            let geometry = MapGeometry(bounds: BlockSelection(origin, origin), projection: projection, mode: .surface, plane: 0)
            let raster = try OrthographicRaster.tile(mesh, materials: materials, projection: projection, side: 16)
            return ProjectionView(
                geometry: geometry, pixels: raster.pixels, depths: [value.state(BlockPosition.zero).map { !$0.isAir } == true ? 0 : -1], pixelsPerBlock: 16)
        }
        return ProjectionSheet(views: views, groundY: nil, cavernRadius: nil)
    }

    package static func family(_ name: String, guide: ResourceGuide? = nil) -> String? {
        let traits = BlockTraits(BlockState(name: name, properties: [:]), guide: guide)
        func has(_ parts: [String]) -> Bool { parts.contains { name.contains($0) } }
        if traits.foliage || name == "minecraft:grass_block" { return name.contains("grass_block") ? "grass" : "plant" }
        if has(["dirt", "mud", "podzol", "mycelium"]) { return "dirt" }
        if has(["sand", "gravel"]) { return "sand" }
        if traits.log { return "log" }
        if traits.wood { return "wood" }
        if name.contains("glass") { return "glass" }
        if name.contains("terracotta") { return "terracotta" }
        if has(["brick", "cobble", "deepslate"]) { return "brick" }
        if has(["stone", "andesite", "diorite", "granite", "slate"]) { return "stone" }
        if has(["iron", "copper", "gold", "chain", "bars"]) { return "metal" }
        if traits.light { return "light" }
        return nil
    }

    private static func color(_ state: BlockState, materials: MaterialLibrary?, coloring: ProjectionColoring, face: Int) -> SIMD3<Double> {
        if coloring == .blocks, let materials {
            let rgba = materials.averageColor(for: state, face: face)
            return SIMD3(Double(rgba.x), Double(rgba.y), Double(rgba.z))
        }
        if let family = family(state.name, guide: materials?.guide), let color = familyColors[family] { return color }
        let hash = state.name.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let hue = Double(hash & 0xffff) / 65535 * 6
        let sector = Int(hue) % 6
        let f = hue - Double(Int(hue))
        let v = 0.78 * 255
        let p = v * (1 - 0.48)
        let q = v * (1 - 0.48 * f)
        let t = v * (1 - 0.48 * (1 - f))
        return [SIMD3(v, t, p), SIMD3(q, v, p), SIMD3(p, v, t), SIMD3(p, q, v), SIMD3(t, p, v), SIMD3(v, p, q)][sector].rounded(.toNearestOrEven)
    }

    private static func flattened(_ mask: [Bool], size: SIMD3<Int>) -> [[Bool]] {
        var alongX = [Bool](repeating: false, count: size.z * size.y)
        var alongY = [Bool](repeating: false, count: size.x * size.z)
        var alongZ = [Bool](repeating: false, count: size.x * size.y)
        for i in mask.indices where mask[i] {
            let x = i % size.x
            let z = i / size.x % size.z
            let y = i / (size.x * size.z)
            alongX[z + y * size.z] = true
            alongY[x + z * size.x] = true
            alongZ[x + y * size.x] = true
        }
        return [alongX, alongY, alongZ]
    }

    private static func projected(_ flat: [[Bool]], geometry: MapGeometry, low: BlockPosition, size: SIMD3<Int>) -> [Bool] {
        var plane = [Bool](repeating: false, count: geometry.width * geometry.height)
        for y in 0..<geometry.height {
            for x in 0..<geometry.width {
                let p = geometry.position(x: x, y: y, depth: 0)
                let b = SIMD3(p.x - low.x, p.y - low.y, p.z - low.z)
                guard (0..<size[geometry.projection.horizontalAxis]).contains(b[geometry.projection.horizontalAxis]),
                    (0..<size[geometry.projection.verticalAxis]).contains(b[geometry.projection.verticalAxis])
                else { continue }
                plane[x + y * geometry.width] =
                    switch geometry.projection.depthAxis {
                    case 0: flat[0][b.z + b.y * size.z]
                    case 1: flat[1][b.x + b.z * size.x]
                    default: flat[2][b.x + b.y * size.x]
                    }
            }
        }
        return plane
    }
}
