import Foundation

package struct QuarantinedRecord: Codable, Equatable, Sendable, Identifiable {
    package let column: ColumnAddress
    package let folder: String
    package let path: [String]
    package let index: Int?
    package let payload: Data
    package let reason: String
    package let position: SIMD3<Double>?
    package let dataVersion: Int?

    package var id: String { "\(column.x),\(column.z):\(folder)/" + path.joined(separator: "/") + (index.map { "[\($0)]" } ?? "") }
    package var byteCount: Int { payload.count + reason.utf8.count + path.reduce(128) { $0 + $1.utf8.count } }
    package var blockPosition: BlockPosition? {
        guard let position, CoordinateLimits.contains(position), [position.x, position.y, position.z].allSatisfy({ $0.rounded() == $0 }) else { return nil }
        return BlockPosition(x: Int(position.x), y: Int(position.y), z: Int(position.z))
    }

    package var removalDescription: String {
        if index == nil { return "Remove this saved entity container, including every entity tree and passenger it contains." }
        if path.last == "Entities" { return "Remove this saved entity tree, including all of its passengers." }
        return "Remove only this saved block entity record. The terrain block remains."
    }

    package func selection(in source: ChunkColumn) -> BlockSelection {
        if let point = blockPosition { return BlockSelection(point, point) }
        let lower = (source.sections.keys.min() ?? 0) * 16
        let upper = (source.sections.keys.max() ?? 0) * 16 + 15
        return BlockSelection(
            BlockPosition(x: column.x * 16, y: lower, z: column.z * 16), BlockPosition(x: column.x * 16 + 15, y: upper, z: column.z * 16 + 15))
    }

    package init(
        column: ColumnAddress, folder: String, path: [String], index: Int?, payload: Data, reason: String, position: SIMD3<Double>?, dataVersion: Int? = nil
    ) {
        self.column = column
        self.folder = folder
        self.path = path
        self.index = index
        self.payload = payload
        self.reason = reason
        self.position = position
        self.dataVersion = dataVersion
    }
}
