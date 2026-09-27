import Foundation
import CryptoKit

struct DocumentSource: Sendable {
    let column: ChunkColumn
    let digest: Data
}

struct PageAddress: Hashable, Codable, Sendable {
    let column: ColumnAddress
    let y: Int
}

struct PagePatch: Codable, Equatable, Sendable {
    let page: SectionPage
    let removedObjects: [BlockPosition]
    var addedObjects: [BlockEntity]? = nil
}

struct PageChange: Codable, Sendable {
    let address: PageAddress
    let before: PagePatch?
    let after: PagePatch
}

struct DocumentCommand: Codable, Sendable {
    let label: String
    let selection: BlockSelection
    let changedBlocks: Int
    let pages: [PageChange]
}

struct DocumentArchive: Codable, Sendable {
    var format = 1
    let world: String
    var sources: [ColumnAddress: Data] = [:]
    var commands: [DocumentCommand] = []
    var cursor = 0
}

struct DocumentView: Sendable {
    var revision: UInt64 = 0
    var pages: [ColumnAddress: [Int: PagePatch]] = [:]
    var pageCount: Int { pages.values.reduce(0) { $0+$1.count } }
    var digests: [ColumnAddress: Data] = [:]

    func column(_ base: ChunkColumn) -> ChunkColumn {
        guard let patches = pages[base.address] else { return base }
        var sections = base.sections, removed = Set<BlockPosition>(), added: [BlockEntity] = []
        for (y,patch) in patches {
            sections[y] = patch.page
            removed.formUnion(patch.removedObjects)
            added += patch.addedObjects ?? []
        }
        return ChunkColumn(address: base.address,dataVersion: base.dataVersion,sections: sections,
            sourceBytes: base.sourceBytes,fingerprint: base.fingerprint,entities: base.entities,
            blockEntities: base.blockEntities.filter { !removed.contains($0.position) }+added)
    }

    func key(_ original: Data,at address: ColumnAddress) -> Data {
        let points = [address]+address.neighbors
        guard points.contains(where: { digests[$0] != nil }) else { return original }
        var hash = SHA256(); hash.update(data: original)
        for point in points {
            hash.update(data: Data("\(point.x),\(point.z):".utf8))
            hash.update(data: digests[point] ?? Data())
        }
        return Data(hash.finalize())
    }

    mutating func apply(_ changes: [PageChange],forward: Bool) throws {
        for change in changes { pages[change.address.column,default: [:]][change.address.y] = forward ? change.after : change.before }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for column in Set(changes.map(\.address.column)) {
            let entries = pages[column,default: [:]].sorted { $0.key < $1.key }.map(\.value)
            if entries.isEmpty { pages[column] = nil }
            digests[column] = entries.isEmpty ? nil : Data(SHA256.hash(data: try encoder.encode(entries)))
        }
    }
}

struct DocumentChange: Sendable {
    let view: DocumentView
    var revision: UInt64 { view.revision }
    let affected: Set<ColumnAddress>
    let changedBlocks: Int
    let label: String
}

struct DocumentStatus: Sendable {
    let revision: UInt64
    let canUndo: Bool
    let canRedo: Bool
    let editedPages: Int
    let busy: Bool
}
