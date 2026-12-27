import Foundation
import Meshing
import Voxel
import WorldModel

package struct MapFrame: Sendable {
    package var renderID = UUID()
    package let origin: ColumnAddress
    package let width: Int
    package var pixels: Data { didSet { rasterLayout = nil } }
    package var rasterLayout: MapRasterLayout?
    package let loaded: Int
    package let total: Int
    package var revision: UInt64 = 0
    package var geometry: MapGeometry? = nil { didSet { rasterLayout = nil } }
    package var depths: [Int32]? = nil
    package var terrainHeights: [Int32]? = nil
    package var entities: [MapEntity] = []
    package var icons: [String: EntityIcon] = [:]
    package var hasEntityMarkers = false
    package var isComplete = true
    package var isApproximate = false
    package var occupiedHeight: WorldHeight? = nil
    package var heightProfile: MapHeightProfile? = nil
    package var textures: MapTextureGrid? = nil { didSet { rasterLayout = nil } }
    package var region: MapViewRegion {
        if let geometry {
            let dimensions = geometry.bounds.dimensions
            let width = dimensions[geometry.projection.horizontalAxis]
            let height = dimensions[geometry.projection.verticalAxis]
            return MapViewRegion(
                center: (geometry.bounds.lower.vector + geometry.bounds.upper.vector + SIMD3(repeating: 1)) / 2,
                span: Double(width), projection: geometry.projection, verticalSpan: width == height ? nil : Double(height))
        }
        return MapViewRegion(
            center: SIMD3(Double(origin.x * 16) + Double(width) / 2, 0, Double(origin.z * 16) + Double(height) / 2),
            span: Double(width), projection: .top)
    }
    package var pixelScale = 1 { didSet { rasterLayout = nil } }
    package var known: Data? = nil {
        didSet {
            rasterLayout = nil
            coverage = MapCoverage.rectangles(known, width: width, height: height)
        }
    }
    package var coverage: [MapPixelRect] = []
    package var coveredCellCount: Int {
        known == nil ? width * height : coverage.reduce(0) { $0 + $1.width * $1.height }
    }
    package var documentRevision: UInt64? = nil
    package var dependencies: DocumentDependencies? = nil
    package var imageWidth: Int { width * pixelScale }
    package var imageHeight: Int { height * pixelScale }
    package var height: Int { geometry?.height ?? width }
    package var estimatedBytes: Int {
        let raster =
            pixels.count + (depths?.count ?? 0) * 4 + (terrainHeights?.count ?? 0) * 4 + (known?.count ?? 0)
            + coverage.count * MemoryLayout<MapPixelRect>.stride + (textures?.byteCount ?? 0)
            + (rasterLayout?.tiles.count ?? 0) * MemoryLayout<MapRasterTile>.stride
        let markers = entities.reduce(0) { total, marker in
            total + MemoryLayout<MapEntity>.stride + marker.name.utf8.count + (marker.icon?.utf8.count ?? 0)
                + (marker.entity.map { $0.id.utf8.count + $0.data.byteCount } ?? 0)
        }
        let artwork = icons.reduce(0) { $0 + $1.key.utf8.count + MemoryLayout<EntityIcon>.stride + $1.value.pixels.count + 64 }
        return MemoryLayout<Self>.stride + raster + markers + artwork + (dependencies?.byteCount ?? 0)
            + (heightProfile?.columns.count ?? 0) * MemoryLayout<WorldHeight?>.stride
    }
    package func occupiedHeight(around position: SIMD3<Double>, span: Double) -> WorldHeight? {
        heightProfile?.height(around: position, span: span, region: region) ?? occupiedHeight
    }
    private func coveredCell(x: Double, z: Double) -> (column: Int, row: Int, index: Int)? {
        guard x.isFinite, z.isFinite, x >= 0, x < 1, z >= 0, z < 1, width > 0, height > 0 else { return nil }
        let column = Int(x * Double(width))
        let row = Int(z * Double(height))
        let index = column + row * width
        if let known, !known.indices.contains(index) || known[index] == 0 { return nil }
        return (column, row, index)
    }
    package func hasCoverage(x: Double, z: Double) -> Bool {
        coveredCell(x: x, z: z) != nil
    }
    package func containsTerrain(x: Double, z: Double, texturePixelsPerCell: Double? = nil) -> Bool {
        guard let (column, row, index) = coveredCell(x: x, z: z) else { return false }
        if let depths {
            guard depths.indices.contains(index), depths[index] >= 0 else { return false }
            if let geometry, depths[index] >= geometry.depth { return false }
        }
        if let texturePixelsPerCell, texturePixelsPerCell >= 1,
            let covered = textures?.covers(
                index, at: SIMD2(x * Double(width) - Double(column), z * Double(height) - Double(row)), pixelsPerCell: texturePixelsPerCell)
        {
            return covered
        }
        let pixel = (Int(x * Double(imageWidth)) + Int(z * Double(imageHeight)) * imageWidth) * 4 + 3
        return pixels.indices.contains(pixel) && pixels[pixel] != 0
    }
    package func exactPosition(x: Double, z: Double) -> BlockPosition? {
        guard !isApproximate, let geometry, geometry.step == 1, let depths,
            let (column, row, index) = coveredCell(x: x, z: z)
        else { return nil }
        guard depths.indices.contains(index), depths[index] >= 0, depths[index] < geometry.depth else { return nil }
        return geometry.position(x: column, y: row, depth: Int(depths[index]))
    }
    package func terrainHeight(x: Double, z: Double) -> Int? {
        guard x.isFinite, z.isFinite, x >= 0, x < 1, z >= 0, z < 1, !isApproximate,
            let geometry, geometry.step == 1, geometry.mode == .surface, geometry.projection == .top, let terrainHeights
        else { return nil }
        let index = Int(x * Double(width)) + Int(z * Double(height)) * width
        guard terrainHeights.indices.contains(index), terrainHeights[index] != Int32.min else { return nil }
        if let known, !known.indices.contains(index) || known[index] != 255 { return nil }
        return Int(terrainHeights[index])
    }
    package func position(x: Double, z: Double) -> BlockPosition {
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
    package func coordinates(_ point: BlockPosition) -> SIMD2<Double> {
        if let geometry {
            let p = geometry.coordinate(point)
            return SIMD2((Double(p.x) + 0.5) / Double(width), (Double(p.y) + 0.5) / Double(height))
        }
        return SIMD2(Double(point.x - origin.x * 16) / Double(width), Double(point.z - origin.z * 16) / Double(height))
    }
    package init(
        renderID: UUID = UUID(), origin: ColumnAddress, width: Int, pixels: Data, loaded: Int, total: Int, revision: UInt64 = 0, geometry: MapGeometry? = nil,
        depths: [Int32]? = nil, terrainHeights: [Int32]? = nil, entities: [MapEntity] = [], icons: [String: EntityIcon] = [:], hasEntityMarkers: Bool = false,
        isComplete: Bool = true, isApproximate: Bool = false, occupiedHeight: WorldHeight? = nil, heightProfile: MapHeightProfile? = nil,
        textures: MapTextureGrid? = nil, pixelScale: Int = 1, known: Data? = nil, coverage: [MapPixelRect] = [], documentRevision: UInt64? = nil,
        dependencies: DocumentDependencies? = nil
    ) {
        self.renderID = renderID
        self.origin = origin
        self.width = width
        self.pixels = pixels
        self.loaded = loaded
        self.total = total
        self.revision = revision
        self.geometry = geometry
        self.depths = depths
        self.terrainHeights = terrainHeights
        self.entities = entities
        self.icons = icons
        self.hasEntityMarkers = hasEntityMarkers
        self.isComplete = isComplete
        self.isApproximate = isApproximate
        self.occupiedHeight = occupiedHeight
        self.heightProfile = heightProfile
        self.textures = textures
        self.pixelScale = pixelScale
        self.known = known
        self.coverage = coverage.isEmpty ? MapCoverage.rectangles(known, width: width, height: geometry?.height ?? width) : coverage
        self.documentRevision = documentRevision
        self.dependencies = dependencies
    }
}

package struct MapEntity: Sendable {
    package let name: String
    package let position: BlockPosition
    package var icon: String? = nil
    package var entity: WorldEntity? = nil
    package init(name: String, position: BlockPosition, icon: String? = nil, entity: WorldEntity? = nil) {
        self.name = name
        self.position = position
        self.icon = icon
        self.entity = entity
    }
}
