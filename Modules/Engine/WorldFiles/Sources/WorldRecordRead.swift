import Formats
import Foundation
import WorldModel

package struct EntityChunkRecords: Sendable {
    package let values: [WorldEntity]
    package let quarantined: [QuarantinedRecord]?
    package let version: EntityVersion

    package init(values: [WorldEntity], quarantined: [QuarantinedRecord]? = nil, version: EntityVersion = .unknown) {
        self.values = values.map { $0.withVersion(version) }
        self.quarantined = quarantined
        self.version = version
    }

    package func applying(to input: ChunkColumn) -> ChunkColumn {
        var column = input
        column.entities = values
        column.entityVersion = version
        let records = (column.quarantined ?? []).filter { $0.folder != "entities" } + (quarantined ?? [])
        column.quarantined = records.isEmpty ? nil : records
        return column
    }
}

enum WorldRecordRead {
    static func entities(_ list: NBT?, address: ColumnAddress, folder: String, path: [String], dataVersion: Int? = nil, data: () throws -> Data) throws
        -> EntityChunkRecords
    {
        do { return EntityChunkRecords(values: try WorldEntity.read(list, dataVersion: dataVersion), version: EntityVersion(dataVersion)) } catch {
            let nodes = try list?.compounds("Entities") ?? []
            var values: [WorldEntity] = []
            var records: [QuarantinedRecord] = []
            var slices: NBTListRecords?
            for (index, node) in nodes.enumerated() {
                try Task.checkCancellation()
                do { values += try WorldEntity.read(.list(type: 10, [node]), dataVersion: dataVersion) } catch {
                    if slices == nil { slices = try NBTListRecords.read(data(), at: path, check: Task.checkCancellation) }
                    guard let slices else { throw WorldError.invalid("The malformed entity record has no source bytes") }
                    records.append(
                        QuarantinedRecord(
                            column: address, folder: folder, path: path, index: index, payload: try slices.record(index),
                            reason: error.localizedDescription, position: entityPosition(node), dataVersion: dataVersion))
                }
            }
            return EntityChunkRecords(values: values, quarantined: records.isEmpty ? nil : records, version: EntityVersion(dataVersion))
        }
    }

    static func blockEntities(_ list: NBT?, address: ColumnAddress, path: [String], data: () throws -> Data) throws -> (
        values: [BlockEntity], records: [QuarantinedRecord]
    ) {
        do { return (try BlockEntity.read(list, address: address), []) } catch {
            let nodes = try list?.compounds("block entities") ?? []
            let classified = try BlockEntity.classified(nodes, address: address, check: Task.checkCancellation)
            guard let slices = try NBTListRecords.read(data(), at: path, check: Task.checkCancellation) else {
                throw WorldError.invalid("The malformed block entity record has no source bytes")
            }
            var values: [BlockEntity] = []
            var records: [QuarantinedRecord] = []
            for (index, node) in nodes.enumerated() {
                try Task.checkCancellation()
                if let entity = classified.values[index] {
                    values.append(entity)
                    continue
                }
                records.append(
                    QuarantinedRecord(
                        column: address, folder: "region", path: path, index: index, payload: try slices.record(index),
                        reason: classified.reasons[index] ?? "Invalid block entity record", position: blockPosition(node)))
            }
            return (values, records)
        }
    }

    private static func entityPosition(_ node: NBT) -> SIMD3<Double>? {
        let values = node["Pos"]?.items.compactMap(\.number) ?? []
        guard values.count == 3 else { return nil }
        let position = SIMD3(values[0], values[1], values[2])
        return CoordinateLimits.contains(position) ? position : nil
    }

    private static func blockPosition(_ node: NBT) -> SIMD3<Double>? {
        guard let x = node["x"]?.number, let y = node["y"]?.number, let z = node["z"]?.number else { return nil }
        let position = SIMD3(x, y, z)
        return CoordinateLimits.contains(position) ? position : nil
    }
}
