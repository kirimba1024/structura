import RenderStyle
import Voxel
import Formats
import Assets
import WorldModel
import Foundation
import simd

package struct PreviewVertex: Sendable {
    package let position: SIMD4<Float>
    package let texture: SIMD4<Float>
    package let color: SIMD4<Float>
    package init(position: SIMD4<Float>, texture: SIMD4<Float>, color: SIMD4<Float>) {
        self.position = position
        self.texture = texture
        self.color = color
    }
}

package struct PreviewGeometry: Sendable {
    package struct SourceMask: Sendable {
        package let origin: BlockPosition
        package let blocks: [BlockPosition]
        package init(origin: BlockPosition,blocks: [BlockPosition]) { self.origin = origin; self.blocks = blocks }
    }
    package let vertices: [PreviewVertex]
    package let origin: BlockPosition
    package let changedCells: Int
    package var replacedBlocks: [BlockPosition] = []
    package var replacedEntities: Set<Data> = []
    package var effects: [EntityEffect] = []
    package var invalidatedLight: Set<ColumnAddress> = []
    package var sourceMask: SourceMask?
    package var destinationOnly: Self {
        var result = Self(vertices: vertices.filter { RenderPreviewMode(UInt32($0.texture.w)) != RenderPreviewRemoved },origin: origin,changedCells: changedCells,
             replacedBlocks: replacedBlocks,replacedEntities: replacedEntities,effects: effects,invalidatedLight: invalidatedLight)
        result.sourceMask = sourceMask
        return result
    }
    package static let faceLimit = 131_072
    package static let vertexLimit = faceLimit*6

    package static func placement(_ value: BlockClipboard,at origin: BlockPosition,removing source: BlockClipboard? = nil,
                                  from sourceOrigin: BlockPosition? = nil,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> Self {
        guard value.indices.count <= faceLimit else { throw WorldError.invalid("Large rotation preview: bounds only above 131,072 cells") }
        let empty = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: [.air],indices: [UInt32](repeating: 0,count: value.indices.count),objects: [])
        var geometry = try build(before: empty,after: value,origin: origin,materials: materials,repairNeighbors: false,check: check).destinationOnly
        if let source,let sourceOrigin {
            for index in source.indices.indices {
                if index & 4095 == 0 { try check() }
                let point = BlockPosition(x: index%source.size.x,y: index/(source.size.x*source.size.z),z: index/source.size.x%source.size.z)
                if let state = source.state(point),!state.isAir,!state.isOmitted { geometry.replacedBlocks.append(point+SIMD3(sourceOrigin.x,sourceOrigin.y,sourceOrigin.z)) }
            }
            let entities = try EntityTree.renderNodes(EntityTree.translated(source.entities ?? [],by: sourceOrigin.vector,dataVersion: source.dataVersion,scope: source.anchorScope))
            geometry.replacedEntities.formUnion(try entities.map(EntityTree.digest))
        }
        return geometry
    }

    package struct Builder {
        package let origin: BlockPosition
        private var vertices: [PreviewVertex] = []
        private var changedCells = 0
        package private(set) var replacedBlocks: [BlockPosition] = []
        private var replacedEntities = Set<Data>()
        private var effects: [EntityEffect] = []
        private var invalidatedLight = Set<ColumnAddress>()

        package init(origin: BlockPosition) { self.origin = origin }

        package mutating func append(_ part: PreviewGeometry) throws {
            guard part.vertices.count%Int(RenderPreviewVertexCount) == 0 else { throw WorldError.invalid("Invalid preview faces") }
            let offset = SIMD3<Float>(part.origin.vector-origin.vector)
            guard vertices.count+part.vertices.count <= PreviewGeometry.vertexLimit else {
                throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown")
            }
            vertices += part.vertices.map {
                PreviewVertex(position: $0.position+SIMD4(offset,0),texture: $0.texture,color: $0.color)
            }
            replacedBlocks += part.replacedBlocks
            replacedBlocks += part.sourceMask?.blocks ?? []
            changedCells += part.changedCells
            replacedEntities.formUnion(part.replacedEntities)
            effects += part.effects.prefix(max(0,EntityEffect.frameLimit-effects.count))
            invalidatedLight.formUnion(part.invalidatedLight)
        }

        package var geometry: PreviewGeometry {
            PreviewGeometry(vertices: vertices,origin: origin,changedCells: changedCells,
                            replacedBlocks: Set(replacedBlocks).sorted { ($0.x,$0.y,$0.z) < ($1.x,$1.y,$1.z) },replacedEntities: replacedEntities,effects: effects,invalidatedLight: invalidatedLight)
        }
    }

    package static func build(before: BlockClipboard,after: BlockClipboard,origin: BlockPosition,materials: MaterialLibrary,context: [ColumnAddress:ChunkColumn]? = nil,repairNeighbors: Bool = true,check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        try before.validate(); try after.validate()
        guard before.size == after.size else { throw WorldError.invalid("Preview structures must have matching dimensions") }
        var addedIndices = after.indices,removedIndices = before.indices,count = 0,replaced: [BlockPosition] = []
        let oldObjects = Dictionary(uniqueKeysWithValues: before.objects.map { ($0.position,$0) })
        let newObjects = Dictionary(uniqueKeysWithValues: after.objects.map { ($0.position,$0) })
        for i in before.indices.indices {
            if i & 4095 == 0 { try check() }
            let p = BlockPosition(x: i%before.size.x,y: i/(before.size.x*before.size.z),z: i/before.size.x%before.size.z)
            let old = before.state(p),new = after.state(p)
            if old == new,oldObjects[p] == newObjects[p] {
                addedIndices[i] = BlockClipboard.omitted; removedIndices[i] = BlockClipboard.omitted; continue
            }
            count += 1
            replaced.append(p+SIMD3(origin.x,origin.y,origin.z))
            if new?.isAir != false { addedIndices[i] = BlockClipboard.omitted }
            else { removedIndices[i] = BlockClipboard.omitted }
        }
        func index(_ p: BlockPosition) -> Int { p.x+p.z*before.size.x+p.y*before.size.x*before.size.z }
        let difference = try EntityTree.difference(from: EntityTree.renderNodes(before.entities ?? []),to: EntityTree.renderNodes(after.entities ?? []))
        let additions = BlockClipboard(dataVersion: after.dataVersion,size: after.size,palette: after.palette,indices: addedIndices,
            objects: after.objects.filter { addedIndices[index($0.position)] != BlockClipboard.omitted },entities: difference.added)
        count += difference.added.count+difference.removed.count
        let removals = BlockClipboard(dataVersion: before.dataVersion,size: before.size,palette: before.palette,indices: removedIndices,
            objects: before.objects.filter { removedIndices[index($0.position)] != BlockClipboard.omitted },entities: difference.removed)
        var vertices: [PreviewVertex] = []
        for (value,erase) in [(additions,false),(removals,true)] {
            let displayed = context != nil && !erase ? BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: [.air],
                indices: [UInt32](repeating: BlockClipboard.omitted,count: value.indices.count),objects: [],entities: value.entities) : value
            if displayed.objects.isEmpty,displayed.entities?.isEmpty != false,
               !displayed.indices.contains(where: { $0 != BlockClipboard.omitted }) { continue }
            let mesh = try SurfaceMesh.build(displayed,materials: materials,check: check)
            guard vertices.count+mesh.faces.count*6 <= vertexLimit else { throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown") }
            for face in mesh.faces {
                try check()
                for i in [0,1,2,0,2,3] {
                    vertices.append(PreviewVertex(position: SIMD4(face.points[i],face.previewFlags),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),Float((erase ? RenderPreviewRemoved : 0) | (face.overlay ? RenderPreviewOverlay : 0))),color: face.color(at: i)))
                }
            }
        }
        let effects = try WorldEntity.read(.list(type: 10,Array(difference.added.prefix(EntityEffect.frameLimit))))
            .compactMap { try EntityEffect.read($0)?.translated(origin.vector) }
        let geometry = Self(vertices: vertices,origin: origin,changedCells: count,replacedBlocks: replaced,effects: effects)
        guard repairNeighbors,let context,!replaced.isEmpty else { return geometry }
        var builder = Builder(origin: origin)
        try builder.append(geometry)
        try builder.append(PreviewBlocks.build(changed: replaced,columns: context,origin: origin,materials: materials,check: check))
        return builder.geometry
    }
    package init(vertices: [PreviewVertex], origin: BlockPosition, changedCells: Int, replacedBlocks: [BlockPosition] = [], replacedEntities: Set<Data> = [],effects: [EntityEffect] = [],invalidatedLight: Set<ColumnAddress> = []) {
        self.vertices = vertices
        self.origin = origin
        self.changedCells = changedCells
        self.replacedBlocks = replacedBlocks
        self.replacedEntities = replacedEntities
        self.effects = effects
        self.invalidatedLight = invalidatedLight
    }
}
