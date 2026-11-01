import Voxel
import Assets
import WorldModel
import Foundation

package enum MapProjection: String, CaseIterable, Codable, Sendable {
    case top = "Top"
    case bottom = "Bottom"
    case north = "North"
    case south = "South"
    case east = "East"
    case west = "West"
    package var title: String {
        switch self {
        case .top: "Top"
        case .bottom: "Bottom"
        case .north: "North"
        case .south: "South"
        case .east: "East"
        case .west: "West"
        }
    }
    package var depthAxis: Int { self == .top || self == .bottom ? 1 : self == .north || self == .south ? 2 : 0 }
    package var horizontalAxis: Int { depthAxis == 0 ? 2 : 0 }
    package var verticalAxis: Int { depthAxis == 1 ? 2 : 1 }
    package var reverseDepth: Bool { self == .top || self == .south || self == .east }
    package var reverseHorizontal: Bool { self == .south || self == .west }
    package var reverseVertical: Bool { depthAxis != 1 }
    package var viewLabel: String { title+" "+["X","Y","Z"][depthAxis]+(reverseDepth ? "-" : "+") }
    package var face: Int {
        switch self {
        case .top: 3
        case .bottom: 2
        case .north: 4
        case .south: 5
        case .east: 1
        case .west: 0
        }
    }
}

package enum MapMode: String, CaseIterable, Codable, Sendable {
    case surface = "Surface"
    case projection = "Projection"
    case slice = "Slice"
    case cutaway = "Cutaway"
    case cave = "Cave"
    case auto = "Auto"
    case isometric = "Isometric"
    package var title: String {
        switch self {
        case .surface: "Surface"
        case .projection: "Projection"
        case .slice: "Slice"
        case .cutaway: "Cutaway"
        case .cave: "Cave"
        case .auto: "Auto"
        case .isometric: "Isometric"
        }
    }
}

package struct ProjectedMap: Sendable {
    package let pixels: Data
    package let depths: [Int32]
    package var terrainHeights: [Int32]? = nil
    package var known: Data? = nil
    package var unknownDepths: [SIMD2<Int32>]? = nil

    package func resolvedSurface() -> Self {
        guard let known,let first = known.firstIndex(of: 0) else { return self }
        var pixels = pixels,depths = depths
        pixels.withUnsafeMutableBytes { bytes in
            let colors = bytes.bindMemory(to: UInt32.self)
            for index in first..<known.count where known[index] == 0 {
                colors[index] = 0
                depths[index] = -1
            }
        }
        return Self(pixels: pixels,depths: depths,known: known,unknownDepths: unknownDepths,terrainHeights: terrainHeights)
    }

    package func occupiedHeight(in geometry: MapGeometry) -> WorldHeight? {
        guard geometry.projection.verticalAxis == 1,
              let first = depths.firstIndex(where: { $0 >= 0 }),
              let last = depths.lastIndex(where: { $0 >= 0 }) else { return nil }
        let a = geometry.position(x: 0,y: first/geometry.width,depth: 0).y
        let b = geometry.position(x: 0,y: last/geometry.width,depth: 0).y
        return WorldHeight(minimum: min(a,b),height: abs(a-b)+1)
    }
    package init(pixels: Data, depths: [Int32], known: Data? = nil, unknownDepths: [SIMD2<Int32>]? = nil,terrainHeights: [Int32]? = nil) {
        self.pixels = pixels
        self.depths = depths
        self.terrainHeights = terrainHeights
        self.known = known
        self.unknownDepths = unknownDepths
    }
}

package enum MapProjectionRaster {
    package static func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        check: @Sendable () throws -> Void = {}
    ) throws -> ProjectedMap {
        if geometry.projection.depthAxis == 1 {
            return try MapSurfaceRaster.build(geometry, columns: columns, materials: materials, check: check)
        }
        if geometry.mode == .slice {
            return try MapSliceRaster.build(geometry,columns: columns,materials: materials,check: check)
        }
        if geometry.mode == .projection {
            return try MapSideProjectionRaster.build(geometry,columns: columns,materials: materials,check: check)
        }
        var pixels = [UInt8](repeating: 0, count: geometry.width * geometry.height * 4)
        var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
        var known = Data(repeating: 255, count: geometry.width * geometry.height)
        var colors: [BlockState: SIMD4<UInt8>] = [:]
        let planeDepth = geometry.planeDepth
        func sample(_ p: BlockPosition) -> (state: BlockState?, span: Int) {
            let local = [p.x,p.y,p.z][geometry.projection.depthAxis] & 15
            let span = geometry.projection.reverseDepth ? local+1 : 16-local
            guard let column = columns[p.column] else { return (nil,span) }
            guard let page = column.sections[p.section] else { return (BlockState.air,span) }
            if page.palette.count == 1 {
                let value = page.palette[0]
                return (value.isOmitted ? nil : value,span)
            }
            let value = page.palette[Int(page.indices[p.index])]
            return (value.isOmitted ? nil : value,1)
        }
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                let i = x + y * geometry.width
                var cave = geometry.mode == .cave
                if geometry.mode == .auto {
                    var depth = 0
                    let end = min(geometry.depth,max(0,planeDepth))
                    while depth < end {
                        let p = geometry.position(x: x,y: y,depth: depth),value = sample(p)
                        depth += value.span
                        guard let block = value.state else { known[i] = 0; continue }
                        if !block.isAir { cave = true; break }
                    }
                }
                var foundAir = !cave
                let range = geometry.depthRange(isCave: cave)
                var depth = range.lowerBound
                while depth < range.upperBound {
                    let currentDepth = depth
                    let p = geometry.position(x: x,y: y,depth: depth),value = sample(p)
                    depth += value.span
                    guard let state = value.state else { known[i] = 0; continue }
                    if state.isAir { foundAir = true; continue }
                    guard foundAir else { continue }
                    let rgba: SIMD4<UInt8>
                    if let color = colors[state] {
                        rgba = color
                    } else {
                        rgba = materials.averageColor(for: state, face: geometry.projection.face)
                        colors[state] = rgba
                    }
                    pixels[i * 4] = rgba.x
                    pixels[i * 4 + 1] = rgba.y
                    pixels[i * 4 + 2] = rgba.z
                    pixels[i * 4 + 3] = 255
                    depths[i] = Int32(currentDepth)
                    break
                }
            }
        }
        return ProjectedMap(pixels: Data(pixels), depths: depths, known: known)
    }
}
