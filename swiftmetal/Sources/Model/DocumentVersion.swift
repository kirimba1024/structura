import Foundation

struct DocumentColumnVersion: Hashable, Sendable {
    var pages: [Int: Data] = [:]
    var entities: Data?
    var baseline: Data?
    var created: Int?

    var isEmpty: Bool { pages.isEmpty && entities == nil && baseline == nil && created == nil }
}

struct DocumentDependencies: Equatable, Sendable {
    let columns: [ColumnAddress: DocumentColumnVersion]
    let extent: BlockSelection?
}

