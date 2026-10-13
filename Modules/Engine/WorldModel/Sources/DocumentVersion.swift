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
}
