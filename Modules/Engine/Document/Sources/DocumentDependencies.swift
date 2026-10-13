import Voxel
import Meshing
import MapsCore
import WorldModel
    import Foundation

extension DocumentView {
    package func version(at address: ColumnAddress, sections: ClosedRange<Int>? = nil, entities: Bool = true)
        -> DocumentColumnVersion
    {
        let pages = pageDigests[address] ?? [:]
        return DocumentColumnVersion(
            pages: sections.map { range in pages.filter { range.contains($0.key) } } ?? pages,
            entities: entities ? entityDigests[address] : nil,
            quarantine: quarantineDigests[address],
            baseline: baselineDigests[address], created: created[address]?.dataVersion)
    }

    package func dependencies(in bounds: BlockSelection, entities: Bool = true) -> DocumentDependencies {
        let lower = bounds.lower.column
        let upper = bounds.upper.column
        let trackedCount = pageDigests.count+baselineDigests.count+created.count+quarantineDigests.count+(entities ? entityDigests.count : 0)
        let addresses: Set<ColumnAddress>
        if bounds.columnCount < trackedCount { addresses = Set(bounds.columns) }
        else {
            var tracked = Set(pageDigests.keys).union(baselineDigests.keys).union(created.keys).union(quarantineDigests.keys)
            if entities { tracked.formUnion(entityDigests.keys) }
            addresses = tracked
        }
        var columns: [ColumnAddress: DocumentColumnVersion] = [:]
        for address in addresses
        where (lower.x...upper.x).contains(address.x) && (lower.z...upper.z).contains(address.z) {
            let value = version(at: address, sections: bounds.lower.section...bounds.upper.section, entities: entities)
            if !value.isEmpty { columns[address] = value }
        }
        let clipped = (extent ?? initialExtent).flatMap { extent -> BlockSelection? in
            let low = SIMD3(
                max(bounds.lower.x, extent.lower.x), max(bounds.lower.y, extent.lower.y),
                max(bounds.lower.z, extent.lower.z))
            let high = SIMD3(
                min(bounds.upper.x, extent.upper.x), min(bounds.upper.y, extent.upper.y),
                min(bounds.upper.z, extent.upper.z))
            guard low.x <= high.x, low.y <= high.y, low.z <= high.z else { return nil }
            return BlockSelection(
                BlockPosition(x: low.x, y: low.y, z: low.z), BlockPosition(x: high.x, y: high.y, z: high.z))
        }
        return DocumentDependencies(columns: columns, extent: clipped)
    }
}

extension WorldDocument {
    package func matches(_ dependencies: DocumentDependencies, in selection: BlockSelection) -> Bool {
        !saveBarrier && view.dependencies(in: selection) == dependencies
    }
}
