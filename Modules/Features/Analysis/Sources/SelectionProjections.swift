import Voxel
import Meshing
import Assets
import WorldModel
import Foundation

package struct ProjectionLayers: OptionSet, Hashable, Codable, Sendable {
    package let rawValue: Int
    package static let envelope = ProjectionLayers(rawValue: 1)
    package static let aura = ProjectionLayers(rawValue: 2)
    package static let cavern = ProjectionLayers(rawValue: 4)
    package static let ground = ProjectionLayers(rawValue: 8)
    package static let volumes: ProjectionLayers = [.envelope,.aura,.cavern]
    package init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

package enum ProjectionColoring: String, CaseIterable, Codable, Sendable {
    case blocks = "Blocks",families = "Families"
    package var title: String {
        switch self {
        case .blocks: "Blocks"
        case .families: "Families"
        }
    }
}

package struct ProjectionView: Sendable {
    package let geometry: MapGeometry
    package let pixels: [UInt8]
    package let depths: [Int32]
    package var pixelsPerBlock = 1
    package var pixelWidth: Int { geometry.width*pixelsPerBlock }
    package var pixelHeight: Int { geometry.height*pixelsPerBlock }

    package func block(x: Int,y: Int) -> BlockPosition? {
        guard (0..<geometry.width).contains(x),(0..<geometry.height).contains(y) else { return nil }
        let depth = depths[x+y*geometry.width]
        return depth < 0 ? nil : geometry.position(x: x,y: y,depth: Int(depth))
    }
    package init(geometry: MapGeometry, pixels: [UInt8], depths: [Int32], pixelsPerBlock: Int = 1) {
        self.geometry = geometry
        self.pixels = pixels
        self.depths = depths
        self.pixelsPerBlock = pixelsPerBlock
    }
}

package struct ProjectionSheet: Sendable {
    package let views: [ProjectionView]
    package let groundY: Int?
    package let cavernRadius: Double?
    package init(views: [ProjectionView], groundY: Int?, cavernRadius: Double?) {
        self.views = views
        self.groundY = groundY
        self.cavernRadius = cavernRadius
    }
}

package enum SelectionProjections {
    package static let cellLimit = 1 << 24
    package static let order: [MapProjection] = [.top,.north,.east,.bottom,.south,.west]
    package static let background = SIMD3<Double>(236,234,222)
    package static let styles: [(layer: ProjectionLayers,color: SIMD3<Double>,opacity: Double)] = [
        (.cavern,SIMD3(88,132,235),0.14),(.aura,SIMD3(56,192,224),0.22),(.envelope,SIMD3(190,76,226),0.26)
    ]
    package static let familyColors: [String: SIMD3<Double>] = [
        "grass": SIMD3(92,151,72),"plant": SIMD3(81,132,71),"dirt": SIMD3(133,91,57),"sand": SIMD3(210,190,133),"log": SIMD3(91,62,39),
        "wood": SIMD3(151,105,61),"stone": SIMD3(143,149,157),"brick": SIMD3(119,123,132),"glass": SIMD3(104,188,205),
        "terracotta": SIMD3(174,112,86),"metal": SIMD3(104,112,125),"light": SIMD3(244,187,68)
    ]

    package static func render(_ value: BlockClipboard,origin: BlockPosition,materials: MaterialLibrary?,coloring: ProjectionColoring,layers: ProjectionLayers,check: @Sendable () throws -> Void = {}) throws -> ProjectionSheet {
        try check()
        try value.validate()
        if value.size == SIMD3(repeating: 1),let materials {
            return try blockTextures(value,origin: origin,materials: materials,check: check)
        }
        guard value.indices.count <= cellLimit else { throw WorldError.invalid("Projections cover up to \(cellLimit.formatted()) blocks; select a smaller area") }
        let padded = layers.isDisjoint(with: .volumes) ? nil : try StructureEnvelope.compute(value,check: check)
        try check()
        let offset = padded?.offset ?? .zero,size = padded?.size ?? value.size
        let low = BlockPosition(x: origin.x-offset.x,y: origin.y-offset.y,z: origin.z-offset.z)
        let bounds = BlockSelection(low,BlockPosition(x: low.x+size.x-1,y: low.y+size.y-1,z: low.z+size.z-1))
        let planes = padded.map { envelope in
            styles.filter { layers.contains($0.layer) }.map { style -> (style: (layer: ProjectionLayers,color: SIMD3<Double>,opacity: Double),planes: [[Bool]]) in
                let mask = style.layer == .cavern ? envelope.cavern : style.layer == .aura ? envelope.aura : envelope.envelope
                return (style,flattened(mask,size: size))
            }
        } ?? []
        let groundLevel = layers.contains(.ground) ? try padded?.groundY ?? StructureEnvelope.groundLevel(value,check: check) : nil
        let ground = groundLevel.map { origin.y+$0 }
        let views = try order.map { projection in
            let geometry = MapGeometry(bounds: bounds,projection: projection,mode: .surface,plane: 0)
            var canvas = [SIMD3<Double>](repeating: background,count: geometry.width*geometry.height)
            var depths = [Int32](repeating: -1,count: canvas.count),colors: [UInt32: SIMD3<Double>] = [:]
            for y in 0..<geometry.height {
                try check()
                for x in 0..<geometry.width {
                for depth in 0..<geometry.depth {
                    let p = geometry.position(x: x,y: y,depth: depth)
                    let v = SIMD3(p.x-origin.x,p.y-origin.y,p.z-origin.z)
                    guard v.x >= 0,v.y >= 0,v.z >= 0,v.x < value.size.x,v.y < value.size.y,v.z < value.size.z else { continue }
                    let index = value.indices[v.x+v.z*value.size.x+v.y*value.size.x*value.size.z]
                    guard index != BlockClipboard.omitted,!value.palette[Int(index)].isAir else { continue }
                    if colors[index] == nil { colors[index] = color(value.palette[Int(index)],materials: materials,coloring: coloring,face: projection.face) }
                    canvas[x+y*geometry.width] = colors[index]!
                    depths[x+y*geometry.width] = Int32(depth)
                    break
                }
            } }
            for (style,flat) in planes {
                let plane = projected(flat,geometry: geometry,low: low,size: size)
                for i in canvas.indices where plane[i] { canvas[i] = canvas[i]*(1-style.opacity)+style.color*style.opacity }
                if style.layer == .envelope {
                    let width = geometry.width,height = geometry.height
                    for y in 0..<height { for x in 0..<width where plane[x+y*width] {
                        let inside = x > 0 && y > 0 && x < width-1 && y < height-1 && plane[x-1+y*width] && plane[x+1+y*width] && plane[x+(y-1)*width] && plane[x+(y+1)*width]
                        if !inside { canvas[x+y*width] = style.color*0.8 }
                    } }
                }
            }
            var pixels = [UInt8](repeating: 255,count: canvas.count*4)
            for (i,color) in canvas.enumerated() {
                for channel in 0..<3 { pixels[i*4+channel] = UInt8(min(255,max(0,color[channel])).rounded(.towardZero)) }
            }
            return ProjectionView(geometry: geometry,pixels: pixels,depths: depths)
        }
        return ProjectionSheet(views: views,groundY: ground,cavernRadius: padded?.cavernRadius)
    }

    private static func blockTextures(_ value: BlockClipboard,origin: BlockPosition,materials: MaterialLibrary,
                                      check: @Sendable () throws -> Void) throws -> ProjectionSheet {
        let mesh = try SurfaceMesh.build(value.withoutEntities,materials: materials,check: check)
        let views = try order.map { projection in
            try check()
            let geometry = MapGeometry(bounds: BlockSelection(origin,origin),projection: projection,mode: .surface,plane: 0)
            let raster = try OrthographicRaster.tile(mesh,materials: materials,projection: projection,side: 16)
            return ProjectionView(geometry: geometry,pixels: raster.pixels,depths: [value.state(BlockPosition.zero).map { !$0.isAir } == true ? 0 : -1],pixelsPerBlock: 16)
        }
        return ProjectionSheet(views: views,groundY: nil,cavernRadius: nil)
    }

    package static func family(_ name: String,guide: ResourceGuide? = nil) -> String? {
        let traits = BlockTraits(BlockState(name: name,properties: [:]),guide: guide)
        func has(_ parts: [String]) -> Bool { parts.contains { name.contains($0) } }
        if traits.foliage || name == "minecraft:grass_block" { return name.contains("grass_block") ? "grass" : "plant" }
        if has(["dirt","mud","podzol","mycelium"]) { return "dirt" }
        if has(["sand","gravel"]) { return "sand" }
        if traits.log { return "log" }
        if traits.wood { return "wood" }
        if name.contains("glass") { return "glass" }
        if name.contains("terracotta") { return "terracotta" }
        if has(["brick","cobble","deepslate"]) { return "brick" }
        if has(["stone","andesite","diorite","granite","slate"]) { return "stone" }
        if has(["iron","copper","gold","chain","bars"]) { return "metal" }
        if traits.light { return "light" }
        return nil
    }

    private static func color(_ state: BlockState,materials: MaterialLibrary?,coloring: ProjectionColoring,face: Int) -> SIMD3<Double> {
        if coloring == .blocks,let materials {
            let rgba = materials.averageColor(for: state,face: face)
            return SIMD3(Double(rgba.x),Double(rgba.y),Double(rgba.z))
        }
        if let family = family(state.name,guide: materials?.guide),let color = familyColors[family] { return color }
        let hash = state.name.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1))&*16777619 }
        let hue = Double(hash & 0xffff)/65535*6,sector = Int(hue)%6,f = hue-Double(Int(hue))
        let v = 0.78*255,p = v*(1-0.48),q = v*(1-0.48*f),t = v*(1-0.48*(1-f))
        return [SIMD3(v,t,p),SIMD3(q,v,p),SIMD3(p,v,t),SIMD3(p,q,v),SIMD3(t,p,v),SIMD3(v,p,q)][sector].rounded(.toNearestOrEven)
    }

    private static func flattened(_ mask: [Bool],size: SIMD3<Int>) -> [[Bool]] {
        var alongX = [Bool](repeating: false,count: size.z*size.y),alongY = [Bool](repeating: false,count: size.x*size.z),alongZ = [Bool](repeating: false,count: size.x*size.y)
        for i in mask.indices where mask[i] {
            let x = i%size.x,z = i/size.x%size.z,y = i/(size.x*size.z)
            alongX[z+y*size.z] = true; alongY[x+z*size.x] = true; alongZ[x+y*size.x] = true
        }
        return [alongX,alongY,alongZ]
    }

    private static func projected(_ flat: [[Bool]],geometry: MapGeometry,low: BlockPosition,size: SIMD3<Int>) -> [Bool] {
        var plane = [Bool](repeating: false,count: geometry.width*geometry.height)
        for y in 0..<geometry.height { for x in 0..<geometry.width {
            let p = geometry.position(x: x,y: y,depth: 0),b = SIMD3(p.x-low.x,p.y-low.y,p.z-low.z)
            plane[x+y*geometry.width] = switch geometry.projection.depthAxis {
            case 0: flat[0][b.z+b.y*size.z]
            case 1: flat[1][b.x+b.z*size.x]
            default: flat[2][b.x+b.y*size.x]
            }
        } }
        return plane
    }
}
