import Assets
import Formats
import Foundation
import Minecraft
import RenderStyle
import Voxel
import WorldModel
import simd

package struct Corners<Element: Sendable>: RandomAccessCollection, Sendable {
    private let first: Element, second: Element, third: Element, fourth: Element
    package var startIndex: Int { 0 }
    package var endIndex: Int { 4 }

    package init(_ values: [Element]) {
        precondition(values.count == 4, "A face has four corners")
        first = values[0]
        second = values[1]
        third = values[2]
        fourth = values[3]
    }

    package subscript(index: Int) -> Element {
        switch index {
        case 0: first
        case 1: second
        case 2: third
        default: fourth
        }
    }
}

package struct SurfaceFace: Sendable {
    package let points: Corners<SIMD3<Float>>
    package let uv: Corners<SIMD2<Float>>
    package var texture: Int
    package var savedLight: UInt8?
    package let baseColor: SIMD4<Float>
    package let shade: Float
    package var color: SIMD4<Float> { SIMD4(baseColor.x * shade, baseColor.y * shade, baseColor.z * shade, baseColor.w) }
    package let ambient: SIMD4<Float>?
    package var overlay = false
    package var layer: UInt8 = 0
    package var material: SurfaceMaterial
    package var singleSided: Bool {
        get { material.singleSided }
        set {
            material.flags =
                material.flags & ~(RenderSurfaceSingleSided | RenderSurfaceTwoSided) | (newValue ? RenderSurfaceSingleSided : RenderSurfaceTwoSided)
        }
    }
    package var lowAlphaCutoff: Bool {
        get { material.flags & RenderSurfaceLowAlphaCutoff != 0 }
        set { material.flags = newValue ? material.flags | RenderSurfaceLowAlphaCutoff : material.flags & ~RenderSurfaceLowAlphaCutoff }
    }
    package var alphaCutoff: Float { material.cutoff }
    package var motion: EntityPartMotion?
    package var previewFlags: Float {
        Float(material.flags | UInt32(layer) << RenderPreviewLayerShift)
    }

    package init(
        points: [SIMD3<Float>], uv: [SIMD2<Float>], texture: Int, color: SIMD4<Float>, ambient: [Float]? = nil,
        material: SurfaceMaterial = .init(alpha: .cutout), shade: Float = 1
    ) {
        self.points = Corners(points)
        self.uv = Corners(uv)
        self.texture = texture
        self.baseColor = color
        self.shade = shade
        self.ambient = ambient.map { SIMD4($0[0], $0[1], $0[2], $0[3]) }
        self.material = material
    }

    package func color(at corner: Int) -> SIMD4<Float> {
        let factor = ambient?[corner] ?? 1
        return SIMD4(color.x * factor, color.y * factor, color.z * factor, color.w)
    }
    package func previewAmbient(at corner: Int) -> UInt32 {
        UInt32(((1 - (ambient?[corner] ?? 1)) / RenderAmbientStep).rounded())
    }
}

package struct SurfaceMesh: Sendable {
    package static let faceLimit = 8_000_000
    package let faces: [SurfaceFace]
    package let limitations: [String]
    package let animationFaces: [SurfaceFace]
    package var bounds: (lower: SIMD3<Float>, upper: SIMD3<Float>)? {
        guard let first = faces.first?.points.first else { return nil }
        var lower = first
        var upper = first
        for face in faces {
            for point in face.points {
                lower = min(lower, point)
                upper = max(upper, point)
            }
        }
        return (lower, upper)
    }

    package static func build(
        _ value: BlockClipboard, materials: MaterialLibrary, biome: String? = nil, maximumFaces: Int = SurfaceMesh.faceLimit,
        entities: [WorldEntity]? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        guard maximumFaces >= 0, maximumFaces <= faceLimit else { throw WorldError.invalid("Invalid mesh face budget") }
        let origin = BlockPosition(x: 0, y: value.size.y > 2048 ? -2048 : value.size.y > 320 ? -64 : 0, z: 0)
        var columns = try ClipboardColumns.build(value, at: origin, entities: entities)
        if let biome {
            for address in columns.keys {
                let pages = Dictionary(
                    uniqueKeysWithValues: columns[address]!.sections.keys.map { ($0, BiomePage(palette: [biome], indices: [UInt16](repeating: 0, count: 64))) })
                columns[address]?.biomes = pages
            }
        }
        var faces: [SurfaceFace] = []
        var animationFaces: [SurfaceFace] = []
        var limitations = Set<String>()
        let blocks = columns.count > 1 ? RenderBlockCache(materials: materials) : nil
        for address in columns.keys.sorted() {
            try check()
            let column = columns[address]!
            let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in columns[a].map { (a, $0) } })
            var packet = try TerrainMesher.build(column, neighbors: neighbors, materials: materials, blocks: blocks, check: check)
            if let objects = materials.objects {
                packet = try ObjectMesher(library: objects, materials: materials).attach(
                    to: packet, column: column, neighbors: neighbors, animate: value.isEntityOnly, check: check)
            }
            let added = packet.opaque.count + packet.translucent.count + packet.overlays.count + packet.objects.count
            guard added <= maximumFaces - faces.count - animationFaces.count else {
                throw WorldError.invalid("Geometry exceeds \(maximumFaces.formatted()) faces; open or select a smaller structure")
            }
            limitations.formUnion(packet.approximateStates.union(packet.issues))
            let offset = SIMD3<Float>(Float(address.x * 16), -Float(origin.y), Float(address.z * 16))
            for quad in packet.opaque + packet.translucent { faces.append(try unpack(quad, offset: offset, models: materials.models?.quads ?? [])) }
            for quad in packet.overlays {
                var face = try unpack(quad, offset: offset, models: materials.models?.quads ?? [])
                face.overlay = true
                faces.append(face)
            }
            for object in packet.objects {
                let face = unpack(object, offset: offset, motions: packet.motions)
                if face.motion?.visibleAtRest == false { animationFaces.append(face) } else { faces.append(face) }
            }
            guard faces.count <= maximumFaces else { throw WorldError.invalid("Export exceeds \(maximumFaces.formatted()) faces; select a smaller region") }
        }
        return Self(faces: faces, limitations: limitations.sorted(), animationFaces: animationFaces)
    }

    package static func build(
        entity: WorldEntity, materials: MaterialLibrary, bed: BlockState? = nil, columns: [ColumnAddress: ChunkColumn] = [:],
        check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        guard let models = materials.objects else { throw WorldError.invalid("Entity models are still loading") }
        let origin = try EntityTree.block(entity.data)
        let address = origin.column
        var sections: [Int: SectionPage] = [:]
        if let bed, let point = LivingRootPose.sleepingPosition(entity.data), point.column == address {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1
            sections[point.section] = SectionPage(y: point.section, palette: [.air, bed], indices: indices)
        }
        let entities = try WorldEntity.read(.list(type: 10, [entity.data]), vehicle: entity.vehicle)
        var column =
            columns[address]
            ?? ChunkColumn(
                address: address, dataVersion: MinecraftTarget.dataVersion, sections: sections, sourceBytes: 0, fingerprint: 0,
                entities: entities)
        column.entities = entities
        let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { point in columns[point].map { (point, $0) } })
        let empty = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: models, materials: materials).attach(
            to: empty, column: column, neighbors: neighbors, cells: [], animate: true, check: check)
        let offset = SIMD3<Float>(Float(address.x * 16 - origin.x), -Float(origin.y), Float(address.z * 16 - origin.z))
        let faces = try packet.objects.map { object in
            try check()
            return unpack(object, offset: offset, motions: packet.motions)
        }
        return Self(
            faces: faces.filter { $0.motion?.visibleAtRest != false }, limitations: packet.approximateStates.union(packet.issues).sorted(),
            animationFaces: faces.filter { $0.motion?.visibleAtRest == false })
    }

    package static func unpack(_ quad: TerrainQuad, offset: SIMD3<Float>, models: [ModelQuad]) throws -> SurfaceFace {
        try unpack(quad, offset: offset, modelCount: models.count) { models[$0] }
    }

    package static func unpack(_ quad: TerrainQuad, offset: SIMD3<Float>, models: UnsafeBufferPointer<ModelQuad>) throws -> SurfaceFace {
        try unpack(quad, offset: offset, modelCount: models.count) { models[$0] }
    }

    private static func unpack(_ quad: TerrainQuad, offset: SIMD3<Float>, modelCount: Int, model: (Int) -> ModelQuad) throws -> SurfaceFace {
        let side = Int(quad.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask)
        var points: [SIMD3<Float>]
        if side < 6 {
            points = ModelGeometry.points(side, lo: .zero, hi: SIMD3(repeating: 1))
        } else if side == 6 {
            points = [SIMD3(0, 0, 0), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 0)]
        } else {
            points = [SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(1, 1, 0)]
        }
        var uv: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
        var shade = RenderFaceShade(UInt32(side))
        if quad.shape & (RenderFluidShape | RenderMergedShape) == FluidSurface.flag {
            points = points.map { SIMD3($0.x, $0.y * FluidSurface.height(quad.shape, x: $0.x, z: $0.z), $0.z) }
            uv = zip(uv, points).map { RenderFluidUV(quad.shape, quad.surface, UInt32(side), $1.x, $1.y, $1.z, $0) }
        } else if quad.shape & RenderMergedShape != 0 {
            let u = Float(RenderMergedWidth(quad.shape))
            let v = Float(RenderMergedHeight(quad.shape))
            let scale = side < 2 ? SIMD3(1, v, u) : side < 4 ? SIMD3(u, 1, v) : SIMD3(u, v, 1)
            points = points.map { $0 * scale }
            uv = uv.map { $0 * SIMD2(u, v) }
            if quad.shape & RenderLegacyWaterFlag != 0 { points = points.map { SIMD3($0.x, $0.y * RenderLegacyWaterHeight, $0.z) } }
            if quad.shape & RenderMergedFluidFlag != 0 {
                points = points.map {
                    SIMD3($0.x, $0.y * Float(quad.shape >> RenderMergedFluidHeightShift & RenderFluidCornerMask) / Float(RenderFluidCornerMask), $0.z)
                }
            }
        } else if quad.shape & TerrainFaceClip.flag != 0 {
            guard side < 6, TerrainFaceClip.valid(quad.shape) else { throw WorldError.invalid("Invalid clipped terrain face") }
            let rect = TerrainFaceClip.rectangle(quad.shape)
            var lo = SIMD3<Float>.zero
            var hi = SIMD3<Float>(repeating: 1)
            let axis = side / 2
            let u = axis == 0 ? 2 : 0
            let v = axis == 1 ? 2 : 1
            lo[u] = side == 1 || side == 4 ? 1 - rect.upper.x : rect.lower.x
            hi[u] = side == 1 || side == 4 ? 1 - rect.lower.x : rect.upper.x
            lo[v] = side == 3 ? 1 - rect.upper.y : rect.lower.y
            hi[v] = side == 3 ? 1 - rect.lower.y : rect.upper.y
            points = ModelGeometry.points(side, lo: lo, hi: hi)
            uv = (0..<4).map { corner in
                let lightUV = RenderFaceClipLightUV(quad.shape, UInt32(corner))
                return SIMD2(lightUV.x, 1 - lightUV.y)
            }
        } else if quad.shape >= RenderModelShapeOffset {
            let index = Int(quad.shape - RenderModelShapeOffset)
            guard index >= 0, index < modelCount else { throw WorldError.invalid("Export model index is invalid") }
            let g = model(index)
            points = [g.p0, g.p1, g.p2, g.p3].map { SIMD3($0.x, $0.y, $0.z) }
            uv = [g.uv0, g.uv1, g.uv2, g.uv3]
            shade = g.p0.w
        } else if quad.shape == RenderLegacyWaterShape {
            points = points.map { SIMD3($0.x, $0.y * RenderLegacyWaterHeight, $0.z) }
        }
        let block = SIMD3(Float(RenderPositionX(quad.position)), Float(RenderPositionY(quad.position)), Float(RenderPositionZ(quad.position)))
        let material = SurfaceMaterial(flags: RenderSurfaceFlagsForTerrain(quad.surface >> RenderTerrainKindShift & 7))
        let corners = (0..<4).map { Int(RenderTerrainCorner(quad.surface, UInt32($0))) }
        return SurfaceFace(
            points: corners.map { points[$0] + block + offset }, uv: corners.map { uv[$0] }, texture: Int(quad.surface & RenderTextureMask),
            color: color(quad.tint, shade: 1, alpha: 1),
            ambient: quad.shape & RenderFluidShape != 0 ? nil : corners.map { AmbientOcclusion.factor(quad.surface, corner: $0) }, material: material,
            shade: shade)
    }

    package static func unpack(_ object: ObjectQuad, offset: SIMD3<Float>, motions: [EntityPartMotion] = []) -> SurfaceFace {
        let g = object.geometry
        var face = SurfaceFace(
            points: object.points.map { SIMD3($0.x, $0.y, $0.z) + offset }, uv: [g.uv0, g.uv1, g.uv2, g.uv3],
            texture: object.texture ?? -1, color: color(object.material.x, shade: 1, alpha: object.opacity),
            material: object.surface, shade: object.surface.shaded ? g.p0.w : 1)
        face.layer = object.surfaceLayer
        if object.material.z & RenderObjectSavedLight != 0 { face.savedLight = UInt8(object.material.x >> 24) }
        if object.motionIndex > 0, motions.indices.contains(Int(object.motionIndex) - 1) {
            face.motion = motions[Int(object.motionIndex) - 1].translated(offset)
        }
        return face
    }

    private static func color(_ tint: UInt32, shade: Float, alpha: Float) -> SIMD4<Float> {
        SIMD4(Float(tint & 255) / 255 * shade, Float(tint >> 8 & 255) / 255 * shade, Float(tint >> 16 & 255) / 255 * shade, alpha)
    }
    package init(faces: [SurfaceFace], limitations: [String], animationFaces: [SurfaceFace] = []) {
        self.faces = faces
        self.limitations = limitations
        self.animationFaces = animationFaces
    }
}
