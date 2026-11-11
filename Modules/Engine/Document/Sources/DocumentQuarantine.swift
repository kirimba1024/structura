import Foundation
import WorldModel

package struct QuarantineEntry: Identifiable, Sendable {
    package let record: QuarantinedRecord
    package let selection: BlockSelection
    package let sourceDigest: Data
    package var id: String { record.id }
}

package struct QuarantineQuery: Sendable {
    package let entries: [QuarantineEntry]
    package let total: Int
    package let columns: Int
    package let errors: [String]
}

extension WorldDocument {
    package func quarantined(around center: ColumnAddress, offset: Int = 0) async throws -> QuarantineQuery {
        let snapshot = view
        var entries: [QuarantineEntry] = []
        var total = 0
        var errors: [String] = []
        var bytes = 0
        var full = false
        for dz in -1...1 {
            for dx in -1...1 {
                try Task.checkCancellation()
                guard !saveBarrier, view.revision == snapshot.revision else { throw CancellationError() }
                let address = ColumnAddress(x: center.x + dx, z: center.z + dz)
                do {
                    if let source = try await source(address) {
                        let column = snapshot.column(source.column)
                        let records = column.quarantined ?? []
                        let start = max(0, offset - total)
                        total += records.count
                        if !full {
                            for record in records.dropFirst(start).prefix(max(0, 256 - entries.count)) {
                                guard entries.isEmpty || bytes + record.byteCount <= 16 << 20 else {
                                    full = true
                                    break
                                }
                                entries.append(QuarantineEntry(record: record, selection: record.selection(in: column), sourceDigest: source.digest))
                                bytes += record.byteCount
                            }
                        }
                    }
                } catch is CancellationError { throw CancellationError() } catch { errors.append("\(address.x), \(address.z): " + error.localizedDescription) }
            }
        }
        guard !saveBarrier, view.revision == snapshot.revision else { throw CancellationError() }
        return QuarantineQuery(entries: entries, total: total, columns: 9, errors: errors)
    }
}
