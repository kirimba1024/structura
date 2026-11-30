import Assets
import Formats
import Foundation
import Voxel
import WorldModel
import simd

extension EntityPreview {
    package static func prepared(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn], origin: BlockPosition, materials: MaterialLibrary,
        inspected: WorldEntity? = nil, showsRemovals: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        var reuse = Reuse(limit: 0)
        return try prepared(
            before: before, after: after, origin: origin, materials: materials, inspected: inspected, showsRemovals: showsRemovals, reuse: &reuse, check: check)
    }

    package static func prepared(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn], origin: BlockPosition, materials: MaterialLibrary,
        inspected: WorldEntity? = nil, showsRemovals: Bool = true, reuse: inout Reuse, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        reuse.prepare(materials: materials.fingerprint)
        var builder = PreviewGeometry.Builder(origin: origin)
        guard before.values.contains(where: { !$0.entities.isEmpty }) || after.values.contains(where: { !$0.entities.isEmpty }) else {
            return Self(geometry: try builder.geometry(check: check), shape: nil)
        }
        guard let library = materials.objects else {
            for address in Set(before.keys).union(after.keys) {
                try check()
                let difference = try EntityTree.renderDifference(from: before[address]?.entities ?? [], to: after[address]?.entities ?? [])
                guard difference.added.isEmpty, difference.removed.isEmpty else { throw WorldError.invalid("Entity models are still loading") }
            }
            return Self(geometry: try builder.geometry(check: check), shape: nil)
        }
        let inspectedKey = try inspected.map(EntityTree.renderKey)
        var text = ObjectMesher.TextGeometry()
        var shape: EntityShape?
        var environmentUnchanged = before.count == after.count
        if reuse.limit > 0, environmentUnchanged {
            for (address, old) in before {
                try check()
                guard var new = after[address], old.entityDataVersion == new.entityDataVersion else {
                    environmentUnchanged = false
                    break
                }
                new.entities = old.entities
                new.entityVersion = old.entityVersion
                if new != old {
                    environmentUnchanged = false
                    break
                }
            }
        }
        for address in Set(before.keys).union(after.keys).sorted() {
            try check()
            let old = before[address]
            let new = after[address]
            let oldEntities = old?.entities ?? []
            let newEntities = new?.entities ?? []
            guard !oldEntities.isEmpty || !newEntities.isEmpty else { continue }
            let oldKeys = try oldEntities.map { entity in
                try check()
                return try EntityTree.renderKey(entity)
            }
            let newKeys = try newEntities.map { entity in
                try check()
                return try EntityTree.renderKey(entity)
            }
            let difference = try EntityTree.renderDifference(from: oldEntities, to: newEntities)
            if !difference.added.isEmpty || !difference.removed.isEmpty {
                try builder.append(
                    PreviewGeometry(vertices: [], origin: origin, changedCells: difference.added.count + difference.removed.count), check: check)
            }
            let removed = Set(try difference.removed.map(EntityTree.renderKey))
            var changed = removed.union(try difference.added.map(EntityTree.renderKey))
            let coverage = Set([address] + address.neighbors)
            let previous = before.filter { coverage.contains($0.key) }
            let current = after.filter { coverage.contains($0.key) }
            let oldSet = Set(oldKeys)
            if let old, let new {
                for (entity, key) in zip(newEntities, newKeys) where oldSet.contains(key) {
                    try check()
                    if ["minecraft:marker", "minecraft:interaction", "minecraft:area_effect_cloud", "minecraft:lightning_bolt"].contains(entity.id) {
                        continue
                    }
                    if EntityDisplay.supports(entity), (try? EntityDisplay.light(entity)) != nil { continue }
                    let offset = SIMD3<Float>(
                        Float(entity.position.x - Double(address.x * 16)), Float(entity.position.y), Float(entity.position.z - Double(address.z * 16)))
                    guard abs(offset.x) < 64, abs(offset.z) < 64, abs(offset.y) < 2048 else { continue }
                    if ObjectMesher.entityContext(entity, at: offset, column: old, neighbors: previous)
                        != ObjectMesher.entityContext(entity, at: offset, column: new, neighbors: current)
                    {
                        changed.insert(key)
                    }
                }
            }
            let sameGeometryInputs = oldKeys == newKeys && old?.sections == new?.sections && old?.blockEntities == new?.blockEntities
            guard !changed.isEmpty || !sameGeometryInputs else { continue }
            let mesher = ObjectMesher(library: library, materials: materials)
            func packet(_ column: ChunkColumn?, neighbors: [ColumnAddress: ChunkColumn]) throws -> TerrainPacket {
                let empty = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
                guard let column else { return empty }
                return try mesher.attach(to: empty, column: column, neighbors: neighbors, text: &text, check: check)
            }
            var oldPacket: TerrainPacket?
            var admission = reuse.admission(address, inputs: previous)
            func basePacket() throws -> TerrainPacket {
                if let oldPacket { return oldPacket }
                let built = try packet(old, neighbors: previous)
                reuse.builtBase()
                oldPacket = built
                return built
            }
            func baseAdmission() throws -> Reuse.Admission {
                if let admission { return admission }
                let built = Reuse.Admission(try basePacket())
                try reuse.insert(built, at: address, inputs: previous, check: check)
                admission = built
                return built
            }
            let localOrigin = BlockPosition(x: address.x * 16, y: 0, z: address.z * 16)
            func mesh(_ packet: TerrainPacket, ranges: [EntityMeshRange]) throws -> SurfaceMesh {
                var faces: [SurfaceFace] = []
                for range in ranges {
                    guard range.quads.count <= PreviewGeometry.faceLimit - faces.count else {
                        throw WorldError.invalid("Detailed entity preview exceeds 131,072 faces; bounds are shown")
                    }
                    for index in range.quads {
                        try check()
                        faces.append(SurfaceMesh.unpack(packet.objects[index], offset: .zero, billboards: packet.billboards))
                    }
                }
                return SurfaceMesh(faces: faces, limitations: packet.approximateStates.union(packet.issues).sorted())
            }
            if reuse.limit > 0, environmentUnchanged, let old, let new,
                let parts = try stableParts(
                    before: old, after: new, oldKeys: oldKeys, newKeys: newKeys, oldContext: previous, newContext: current,
                    mesher: mesher, text: &text, check: check)
            {
                let source = try baseAdmission()
                if parts.allSatisfy({ source.ranges[$0.oldKey] == nil || source.ranges[$0.oldKey] == [$0.before.objects.count] }) {
                    var additions: [Data: TerrainPacket] = [:]
                    var removals: [Data: TerrainPacket] = [:]
                    var keys = Set<Data>()
                    for part in parts where source.ranges[part.oldKey] != nil {
                        keys.formUnion([part.oldKey, part.newKey])
                        additions[part.newKey] = part.after
                        if showsRemovals, removed.contains(part.oldKey) { removals[part.oldKey] = part.before }
                    }
                    for key in keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                        try check()
                        if let part = additions[key] {
                            let displayed = try mesh(part, ranges: part.entityRanges)
                            try builder.append(geometry(displayed, origin: localOrigin, changedCells: 0, keys: [key], check: check), check: check)
                            if key == inspectedKey, let inspected, !displayed.limitations.contains(MeshApproximation.entity(inspected.id)) {
                                let bed = LivingRootPose.sleepingPosition(inspected.data).flatMap { point in
                                    current[point.column].flatMap { LivingRootPose.bed(at: point, in: $0) }
                                }
                                shape = EntityShape.build(
                                    displayed, origin: localOrigin.vector,
                                    labelAnchor: EntityLabelAnchor(inspected, models: library, origin: localOrigin.vector, bed: bed))
                            }
                        } else {
                            try builder.append(PreviewGeometry(vertices: [], origin: origin, changedCells: 0, replacedEntities: [key]), check: check)
                        }
                        if let part = removals[key] {
                            try builder.append(
                                geometry(
                                    try mesh(part, ranges: part.entityRanges), origin: localOrigin, changedCells: 0, keys: [key], removed: true, check: check),
                                check: check)
                        }
                    }
                    reuse.projected()
                    continue
                }
            }
            let newPacket = try packet(new, neighbors: current)
            reuse.builtColumn()
            let source = sameGeometryInputs ? Reuse.Admission(newPacket) : try baseAdmission()
            if sameGeometryInputs { try reuse.insert(source, at: address, inputs: previous, check: check) }
            let newRanges = Dictionary(grouping: newPacket.entityRanges, by: \.key)
            let newEffects = Dictionary(grouping: newPacket.effects, by: \.key)
            for key in Set(source.ranges.keys).union(newRanges.keys) {
                try check()
                if source.ranges[key]?.count != newRanges[key]?.count { changed.insert(key) }
            }
            for key in Set(source.effects.keys).union(newEffects.keys) {
                try check()
                if source.effects[key] != newEffects[key] { changed.insert(key) }
            }
            let visible = Set(source.ranges.keys).union(newRanges.keys).union(source.effects.keys).union(newEffects.keys)
            changed.formIntersection(visible)
            guard !changed.isEmpty else { continue }
            for key in changed.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                try check()
                let displayed = try mesh(newPacket, ranges: newRanges[key] ?? [])
                try builder.append(
                    geometry(
                        displayed, origin: localOrigin, changedCells: 0,
                        keys: [key], effects: newEffects[key] ?? [], check: check), check: check)
                if key == inspectedKey, let inspected, !displayed.limitations.contains(MeshApproximation.entity(inspected.id)) {
                    let bed = LivingRootPose.sleepingPosition(inspected.data).flatMap { point in
                        current[point.column].flatMap { LivingRootPose.bed(at: point, in: $0) }
                    }
                    shape = EntityShape.build(
                        displayed, origin: localOrigin.vector,
                        labelAnchor: EntityLabelAnchor(inspected, models: library, origin: localOrigin.vector, bed: bed))
                }
                if showsRemovals, removed.contains(key) {
                    let oldPacket = try basePacket()
                    let ranges = oldPacket.entityRanges.filter { $0.key == key }
                    try builder.append(
                        geometry(try mesh(oldPacket, ranges: ranges), origin: localOrigin, changedCells: 0, keys: [key], removed: true, check: check),
                        check: check)
                }
            }
        }
        return Self(geometry: try builder.geometry(check: check), shape: shape)
    }

    package static func contextColumns(for entities: [WorldEntity]) throws -> Set<ColumnAddress> {
        var columns = Set<ColumnAddress>()
        for entity in entities {
            let physical = try EntityTree.block(entity.data).column
            let owner = entity.containerColumn ?? physical
            columns.formUnion([owner] + owner.neighbors)
            columns.formUnion([physical] + physical.neighbors)
        }
        return columns
    }
}
