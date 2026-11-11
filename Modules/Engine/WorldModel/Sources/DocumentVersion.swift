import Foundation

package struct DocumentColumnVersion: Hashable, Sendable {
    package var pages: [Int: Data] = [:]
    package var entities: Data?
    package var quarantine: Data?
    package var baseline: Data?
    package var created: Int?

    package var isEmpty: Bool { pages.isEmpty && entities == nil && quarantine == nil && baseline == nil && created == nil }
    package init(pages: [Int: Data] = [:], entities: Data? = nil, quarantine: Data? = nil, baseline: Data? = nil, created: Int? = nil) {
        self.pages = pages
        self.entities = entities
        self.quarantine = quarantine
        self.baseline = baseline
        self.created = created
    }
}

package struct DocumentDependencies: Equatable, Sendable {
    package let columns: [ColumnAddress: DocumentColumnVersion]
    package let extent: BlockSelection?
    package init(columns: [ColumnAddress: DocumentColumnVersion], extent: BlockSelection?) {
        self.columns = columns
        self.extent = extent
    }

    package var byteCount: Int {
        columns.values.reduce(MemoryLayout<Self>.stride + columns.count * (MemoryLayout<ColumnAddress>.stride + 64)) { total, column in
            total + MemoryLayout<DocumentColumnVersion>.stride + column.pages.count * (MemoryLayout<Int>.stride + 64)
                + column.pages.values.reduce(0) { $0 + $1.count }
                + (column.entities?.count ?? 0) + (column.quarantine?.count ?? 0) + (column.baseline?.count ?? 0)
        }
    }
}
