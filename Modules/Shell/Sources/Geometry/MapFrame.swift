import WorldModel
import Foundation

struct MapFrame: Sendable {
    var renderID = UUID()
    let origin: ColumnAddress
    let width: Int
    var pixels: Data
    let loaded: Int
    let total: Int
    var revision: UInt64 = 0
    var geometry: MapGeometry? = nil
    var depths: [Int32]? = nil
    var entities: [MapEntity] = []
    var icons: [String: EntityIcon] = [:]
    var hasEntityMarkers = false
    var isComplete = true
    var isApproximate = false
    var occupiedHeight: WorldHeight? = nil
    var heightProfile: MapHeightProfile? = nil
    var textures: MapTextureGrid? = nil
    var region: MapViewRegion {
        if let geometry {
            return MapViewRegion(
                center: (geometry.bounds.lower.vector + geometry.bounds.upper.vector + SIMD3(repeating: 1)) / 2,
                span: Double(geometry.bounds.dimensions[geometry.projection.horizontalAxis]),
                projection: geometry.projection,
                verticalSpan: geometry.width == geometry.height ? nil : Double(geometry.bounds.dimensions[geometry.projection.verticalAxis]))
        }
        return MapViewRegion(
            center: SIMD3(Double(origin.x * 16) + Double(width) / 2, 0, Double(origin.z * 16) + Double(height) / 2),
            span: Double(width), projection: .top)
    }
    var pixelScale = 1
    var known: Data? = nil
    var coverage: [MapPixelRect] = []
    var documentRevision: UInt64? = nil
    var dependencies: DocumentDependencies? = nil
    var imageWidth: Int { width * pixelScale }
    var imageHeight: Int { height * pixelScale }
    var height: Int { geometry?.height ?? width }
    func occupiedHeight(around position: SIMD3<Double>,span: Double) -> WorldHeight? {
        heightProfile?.height(around: position,span: span,region: region) ?? occupiedHeight
    }
    func exactPosition(x: Double, z: Double) -> BlockPosition? {
        guard x.isFinite, z.isFinite, x >= 0, x < 1, z >= 0, z < 1,
              !isApproximate, let geometry, geometry.step == 1, let depths else { return nil }
        let column = Int(x * Double(width)), row = Int(z * Double(height))
        let index = column + row * width
        guard depths.indices.contains(index), depths[index] >= 0, depths[index] < geometry.depth else { return nil }
        if let known, !known.indices.contains(index) || known[index] == 0 { return nil }
        return geometry.position(x: column, y: row, depth: Int(depths[index]))
    }
    func position(x: Double, z: Double) -> BlockPosition {
        if let geometry {
            let x = min(width - 1, max(0, Int(x * Double(width))))
            let y = min(height - 1, max(0, Int(z * Double(height))))
            let depth = depths?[x + y * width] ?? -1
            if depth >= 0 { return geometry.position(x: x, y: y, depth: Int(depth)) }
            return geometry.position(x: x, y: y, depth: geometry.planeDepth)
        }
        return BlockPosition(
            x: origin.x * 16 + Int(floor(x * Double(width))), y: 0, z: origin.z * 16 + Int(floor(z * Double(width))))
    }
    func coordinates(_ point: BlockPosition) -> SIMD2<Double> {
        if let geometry {
            let p = geometry.coordinate(point)
            return SIMD2((Double(p.x) + 0.5) / Double(width), (Double(p.y) + 0.5) / Double(height))
        }
        return SIMD2(Double(point.x - origin.x * 16) / Double(width), Double(point.z - origin.z * 16) / Double(height))
    }
}

struct MapEntity: Sendable {
    let name: String
    let position: BlockPosition
    var icon: String? = nil
    var entity: WorldEntity? = nil
}
