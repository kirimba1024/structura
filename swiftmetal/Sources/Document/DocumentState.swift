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
    var changedCells: Data? = nil

    static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.page == rhs.page && lhs.removedObjects == rhs.removedObjects && lhs.addedObjects == rhs.addedObjects
    }
}

extension SectionPage {
    func differences(from old: SectionPage?) -> Data? {
        let lookup = Dictionary(palette.enumerated().map { ($0.element,$0.offset) },uniquingKeysWith: { first,_ in first })
        let current = palette.map { lookup[$0]! }
        let previous = old.map { page in page.palette.map { lookup[$0] ?? -1 } }
        let air = lookup[BlockState.air] ?? -1
        var mask = Data(count: 512),changed = false
        for i in 0..<4096 {
            let before = old.map { previous![Int($0.indices[i])] } ?? air
            guard before != current[Int(indices[i])] else { continue }
            mask[i >> 3] |= 1 << (i & 7); changed = true
        }
        return changed ? mask : nil
    }
}

struct PageChange: Codable, Sendable {
    let address: PageAddress
    let before: PagePatch?
    let after: PagePatch
    var original: RecoveryPage? = nil
}

struct DocumentCommand: Codable, Sendable {
    var identifier: UUID? = UUID()
    let label: String
    let selection: BlockSelection
    let changedBlocks: Int
    let pages: [PageChange]
    var entities: [EntityChange]? = nil
    var created: [ColumnAddress: ChunkColumn]? = nil
    var extent: StructureExtentChange? = nil

    var columns: Set<ColumnAddress> {
        Set(pages.map(\.address.column)+(entities ?? []).map(\.column)+(created ?? [:]).keys)
    }
}

struct StructureExtentChange: Codable, Sendable {
    let before: BlockSelection
    let after: BlockSelection
}

struct EntityChange: Codable, Sendable {
    let column: ColumnAddress
    let before: [WorldEntity]?
    let after: [WorldEntity]
    var original: [WorldEntity]? = nil
}

struct DocumentArchive: Codable, Sendable {
    var format = 1
    var world: String
    var sources: [ColumnAddress: Data] = [:]
    var commands: [DocumentCommand] = []
    var cursor = 0
    var baselines: [ColumnAddress: ChunkColumn]? = nil
    var savedDigest: Data? = nil
    var saveTransaction: String? = nil
    var selection: BlockSelection? = nil
    var initialBounds: BlockSelection? = nil
    var savedCursor: Int? = nil

    mutating func ensureCommandIdentifiers() {
        for index in commands.indices where commands[index].identifier == nil { commands[index].identifier = UUID() }
    }

    mutating func append(_ command: DocumentCommand) {
        if let savedCursor,savedCursor > cursor { self.savedCursor = nil }
        commands = Array(commands.prefix(cursor))+[command]
        cursor = commands.count
    }
}

struct DocumentView: Sendable {
    var revision: UInt64 = 0
    var pages: [ColumnAddress: [Int: PagePatch]] = [:]
    var pageCount: Int { pages.values.reduce(0) { $0+$1.count } }
    var digests: [ColumnAddress: Data] = [:]
    var pageDigests: [ColumnAddress: [Int: Data]] = [:]
    var entityDigests: [ColumnAddress: Data] = [:]
    var entities: [ColumnAddress: [WorldEntity]] = [:]

    var initialExtent: BlockSelection? = nil
    var extent: BlockSelection? = nil
    var created: [ColumnAddress: ChunkColumn] = [:]
    var originallyAbsent: [ColumnAddress: Int] = [:]
    var baselines: [ColumnAddress: ChunkColumn] = [:]
    var baselineDigests: [ColumnAddress: Data] = [:]

    var stateDigest: Data {
        var hash = SHA256()
        if let extent,extent != initialExtent { hash.update(data: Data("\(extent.lower):\(extent.upper)".utf8)) }
        for address in Set(digests.keys).union(created.keys).sorted() {
            hash.update(data: Data("\(address.x),\(address.z):".utf8))
            hash.update(data: digests[address] ?? Data())
            if let column = created[address] { hash.update(data: DocumentSource.vacant(address,version: column.dataVersion).digest) }
        }
        return Data(hash.finalize())
    }

    mutating func setBaselines(_ columns: [ColumnAddress: ChunkColumn]) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        baselines = columns
        baselineDigests = try columns.mapValues { Data(SHA256.hash(data: try encoder.encode($0))) }
    }

    func column(_ input: ChunkColumn) -> ChunkColumn {
        let base = baselines[input.address] ?? input
        let patches = pages[base.address] ?? [:]
        var sections = base.sections, removed = Set<BlockPosition>(), added: [BlockEntity] = []
        for (y,patch) in patches {
            sections[y] = patch.page
            removed.formUnion(patch.removedObjects)
            added += patch.addedObjects ?? []
        }
        return ChunkColumn(address: base.address,dataVersion: base.dataVersion,sections: sections,
            sourceBytes: base.sourceBytes,fingerprint: base.fingerprint,entities: entities[base.address] ?? base.entities,
            blockEntities: base.blockEntities.filter { !removed.contains($0.position) }+added,biomes: base.biomes,generationStatus: base.generationStatus)
    }

    func key(_ original: Data,at address: ColumnAddress) -> Data {
        let points = [address]+address.neighbors
        guard points.contains(where: { digests[$0] != nil || baselineDigests[$0] != nil }) else { return original }
        var hash = SHA256(); hash.update(data: original)
        for point in points {
            hash.update(data: Data("\(point.x),\(point.z):".utf8))
            hash.update(data: baselineDigests[point] ?? Data())
            hash.update(data: digests[point] ?? Data())
        }
        return Data(hash.finalize())
    }

    mutating func apply(_ changes: [PageChange],forward: Bool) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for change in changes {
            let column = change.address.column,y = change.address.y
            let patch = forward ? change.after : change.before
            pages[column,default: [:]][y] = patch
            pageDigests[column,default: [:]][y] = try patch.map { Data(SHA256.hash(data: try encoder.encode($0))) }
            if pageDigests[column]?.isEmpty == true { pageDigests[column] = nil }
        }
        try updateDigests(Set(changes.map(\.address.column)))
    }

    mutating func apply(_ command: DocumentCommand,forward: Bool) throws {
        if let extent = command.extent { self.extent = forward ? extent.after : extent.before }
        for (address,column) in command.created ?? [:] { originallyAbsent[address] = column.dataVersion; created[address] = forward ? column : nil }
        try apply(command.pages,forward: forward)
        for change in command.entities ?? [] { entities[change.column] = forward ? change.after : change.before }
        try updateDigests(Set((command.entities ?? []).map(\.column)))
    }

    private mutating func updateDigests(_ columns: Set<ColumnAddress>) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for column in columns {
            let entries = pages[column,default: [:]].sorted { $0.key < $1.key }.map(\.value)
            if entries.isEmpty { pages[column] = nil }
            var data = entries.isEmpty ? Data() : try encoder.encode(entries)
            if let entities = entities[column] {
                let encoded = try encoder.encode(entities)
                data.append(encoded)
                entityDigests[column] = Data(SHA256.hash(data: encoded))
            } else { entityDigests[column] = nil }
            digests[column] = data.isEmpty ? nil : Data(SHA256.hash(data: data))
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
    let isDirty: Bool
    let saving: Bool
}
