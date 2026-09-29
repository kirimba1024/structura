import Foundation

enum MapProjection: String, CaseIterable, Sendable {
    case top = "Top",bottom = "Bottom",north = "North",south = "South",east = "East",west = "West"
    var depthAxis: Int { self == .top || self == .bottom ? 1 : self == .north || self == .south ? 2 : 0 }
    var horizontalAxis: Int { depthAxis == 0 ? 2 : 0 }
    var verticalAxis: Int { depthAxis == 1 ? 2 : 1 }
    var reverseDepth: Bool { self == .top || self == .south || self == .east }
    var reverseHorizontal: Bool { self == .south || self == .west }
    var reverseVertical: Bool { depthAxis != 1 }
    var face: Int { switch self { case .top: 3; case .bottom: 2; case .north: 4; case .south: 5; case .east: 1; case .west: 0 } }
}

enum MapMode: String, CaseIterable, Sendable { case surface = "Surface",slice = "Slice",cave = "Cave",auto = "Auto" }

struct MapGeometry: Equatable, Sendable {
    let bounds: BlockSelection
    let projection: MapProjection
    let mode: MapMode
    let plane: Int
    var width: Int { bounds.dimensions[projection.horizontalAxis] }
    var height: Int { bounds.dimensions[projection.verticalAxis] }
    var depth: Int { bounds.dimensions[projection.depthAxis] }
    var low: SIMD3<Int> { SIMD3(bounds.lower.x,bounds.lower.y,bounds.lower.z) }
    var high: SIMD3<Int> { SIMD3(bounds.upper.x,bounds.upper.y,bounds.upper.z) }

    func coordinate(_ point: BlockPosition) -> SIMD3<Int> {
        let p = SIMD3(point.x,point.y,point.z) &- low
        let x = p[projection.horizontalAxis],y = p[projection.verticalAxis],z = p[projection.depthAxis]
        return SIMD3(projection.reverseHorizontal ? width-1-x : x,projection.reverseVertical ? height-1-y : y,projection.reverseDepth ? depth-1-z : z)
    }

    func position(x: Int,y: Int,depth: Int) -> BlockPosition {
        var p = low
        p[projection.horizontalAxis] += projection.reverseHorizontal ? width-1-x : x
        p[projection.verticalAxis] += projection.reverseVertical ? height-1-y : y
        p[projection.depthAxis] += projection.reverseDepth ? self.depth-1-depth : depth
        return BlockPosition(x: p.x,y: p.y,z: p.z)
    }

    func panned(_ pixels: SIMD2<Double>) -> SIMD3<Double> {
        var delta = SIMD3<Double>.zero
        delta[projection.horizontalAxis] = pixels.x * (projection.reverseHorizontal ? 1 : -1)
        delta[projection.verticalAxis] = pixels.y * (projection.reverseVertical ? 1 : -1)
        return delta
    }
}

struct ProjectedMap: Sendable {
    let pixels: Data
    let depths: [Int16]
}

enum MapProjectionRaster {
    static func build(_ geometry: MapGeometry,columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary) -> ProjectedMap {
        var pixels = [UInt8](repeating: 0,count: geometry.width*geometry.height*4)
        var depths = [Int16](repeating: -1,count: geometry.width*geometry.height)
        var colors: [BlockState: SIMD4<UInt8>] = [:]
        let axis = geometry.projection.depthAxis
        func state(_ p: BlockPosition) -> BlockState? {
            guard let column = columns[p.column] else { return nil }
            let value = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockFill.air
            return value.isOmitted ? nil : value
        }
        for y in 0..<geometry.height { for x in 0..<geometry.width {
            let i = x+y*geometry.width,gray: UInt8 = (x/8+y/8)%2 == 0 ? 205 : 214
            pixels[i*4] = gray; pixels[i*4+1] = gray; pixels[i*4+2] = gray; pixels[i*4+3] = 255
            var cave = geometry.mode == .cave
            if geometry.mode == .auto {
                for depth in 0..<geometry.depth {
                    let p = geometry.position(x: x,y: y,depth: depth),coordinate = SIMD3(p.x,p.y,p.z)[axis]
                    if geometry.projection.reverseDepth ? coordinate <= geometry.plane : coordinate >= geometry.plane { break }
                    if let block = state(p),!block.isAir { cave = true; break }
                }
            }
            var foundAir = !cave
            for depth in 0..<geometry.depth {
                let p = geometry.position(x: x,y: y,depth: depth),value = SIMD3(p.x,p.y,p.z)[axis]
                if geometry.mode == .slice && value != geometry.plane { continue }
                if cave && (geometry.projection.reverseDepth ? value > geometry.plane : value < geometry.plane) { continue }
                guard let state = state(p) else { break }
                if state.isAir { foundAir = true; continue }
                guard foundAir else { continue }
                let rgba: SIMD4<UInt8>
                if let color = colors[state] { rgba = color }
                else {
                    rgba = MapRaster.color(state,materials: materials,face: geometry.projection.face)
                    colors[state] = rgba
                }
                pixels[i*4] = rgba.x; pixels[i*4+1] = rgba.y; pixels[i*4+2] = rgba.z
                depths[i] = Int16(depth); break
            }
        } }
        return ProjectedMap(pixels: Data(pixels),depths: depths)
    }
}
