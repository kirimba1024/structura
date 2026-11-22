import Foundation
import WorldModel

package struct IsolationMask: Equatable, Sendable {
    package let source: BlockSelection
    package let additions: Set<BlockPosition>
    package let entity: WorldEntity?
    private let identities: Set<EntityIdentity>
    package let extent: BlockSelection
    package init(source: BlockSelection, additions: Set<BlockPosition> = [], entity: WorldEntity? = nil) {
        self.source = source
        self.additions = additions
        self.entity = entity
        identities = Set(entity.flatMap { try? WorldEntity.read(.list(type: 10, [$0.data])) }?.compactMap { EntityIdentity($0.data) } ?? [])
        extent = additions.reduce(source) { $0.union(BlockSelection($1, $1)) }
    }
    package func contains(_ point: BlockPosition) -> Bool { entity == nil && source.contains(point) || additions.contains(point) }

    package func containsEntity(_ value: WorldEntity) -> Bool {
        if let entity {
            if let identity = EntityIdentity(value.data), !identities.isEmpty { return identities.contains(identity) }
            return entity == value
        }
        return BlockPosition.containingIfValid(value.position).map(contains) == true
    }

    package func column(_ column: ChunkColumn, check: @Sendable () throws -> Void = {}) throws -> ChunkColumn {
        let extra = additions.filter { $0.column == column.address }
        let sections = Set(extra.map(\.section)).union(
            entity == nil && column.address.x >= source.lower.column.x && column.address.x <= source.upper.column.x && column.address.z >= source.lower.column.z
                && column.address.z <= source.upper.column.z ? Set(source.lower.section...source.upper.section) : [])
        var pages: [Int: SectionPage] = [:]
        for y in sections {
            try check()
            guard let page = column.sections[y] else { continue }
            var palette = page.palette
            let index = palette.firstIndex(of: .air) ?? palette.count
            let air = UInt16(index)
            if index == palette.count { palette.append(.air) }
            var indices = Array(page.indices)
            for index in 0..<4096 {
                let point = BlockPosition(x: column.address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: column.address.z * 16 + (index >> 4 & 15))
                if !contains(point) { indices[index] = air }
            }
            pages[y] = SectionPage(y: y, palette: palette, indices: indices)
        }
        return ChunkColumn(
            address: column.address, dataVersion: column.dataVersion, sections: pages, sourceBytes: column.sourceBytes, fingerprint: column.fingerprint,
            entities: column.entities.filter(containsEntity),
            blockEntities: column.blockEntities.filter { contains($0.position) }, biomes: column.biomes, light: column.light, lightIssues: column.lightIssues,
            localLightIssues: column.localLightIssues)
    }
}
