import Voxel
import WorldModel
import Foundation
import CryptoKit

package struct DocumentSource: Sendable {
    package let column: ChunkColumn
    package let digest: Data
    package init(column: ChunkColumn, digest: Data) {
        self.column = column
        self.digest = digest
    }
}

package struct PageAddress: Hashable, Codable, Sendable {
    package let column: ColumnAddress
    package let y: Int
    package init(column: ColumnAddress, y: Int) {
        self.column = column
        self.y = y
    }
}

package struct PagePatch: Codable, Equatable, Sendable {
    package let page: SectionPage
    package let removedObjects: [BlockPosition]
    package var addedObjects: [BlockEntity]? = nil
    package var changedCells: Data? = nil
    package var sourceDependencies: Set<ColumnAddress>? = nil

    package static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.page == rhs.page && lhs.removedObjects == rhs.removedObjects && lhs.addedObjects == rhs.addedObjects
    }
    package init(page: SectionPage, removedObjects: [BlockPosition], addedObjects: [BlockEntity]? = nil, changedCells: Data? = nil) {
        self.page = page
        self.removedObjects = removedObjects
        self.addedObjects = addedObjects
        self.changedCells = changedCells
    }

    private struct DigestMetadata: Encodable {
        let y: Int
        let palette: [BlockState]
        let removedObjects: [BlockPosition]
        let addedObjects: [BlockEntity]?
        let changedCells: Data?
    }

    fileprivate func contentDigest(using encoder: JSONEncoder) throws -> Data {
        let metadata = DigestMetadata(y: page.y,palette: page.palette,removedObjects: removedObjects,
            addedObjects: addedObjects,changedCells: changedCells)
        var hash = SHA256()
        hash.update(data: Data("document-page-patch-1\0".utf8))
        hash.update(data: try encoder.encode(metadata))
        hash.update(data: page.indices.packedData)
        return Data(hash.finalize())
    }
}

extension SectionPage {
    package func differences(from old: SectionPage?) -> Data? {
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

package struct PageChange: Codable, Sendable {
    package let address: PageAddress
    package let before: PagePatch?
    package let after: PagePatch
    package init(address: PageAddress, before: PagePatch?, after: PagePatch) {
        self.address = address
        self.before = before
        self.after = after
    }
}

package struct DocumentCommand: Codable, Sendable {
    package var identifier: UUID? = UUID()
    package let label: String
    package let selection: BlockSelection
    package let changedBlocks: Int
    package let pages: [PageChange]
    package var entities: [EntityChange]? = nil
    package var quarantine: QuarantineChange? = nil
    package var created: [ColumnAddress: ChunkColumn]? = nil
    package var extent: StructureExtentChange? = nil

    package var columns: Set<ColumnAddress> {
        Set(pages.map(\.address.column)+(entities ?? []).map(\.column)+(created ?? [:]).keys+(quarantine.map { [$0.column] } ?? []))
    }
    package init(identifier: UUID? = UUID(), label: String, selection: BlockSelection, changedBlocks: Int, pages: [PageChange], entities: [EntityChange]? = nil, created: [ColumnAddress: ChunkColumn]? = nil, extent: StructureExtentChange? = nil) {
        self.identifier = identifier
        self.label = label
        self.selection = selection
        self.changedBlocks = changedBlocks
        self.pages = pages
        self.entities = entities
        self.created = created
        self.extent = extent
    }
}

package struct StructureExtentChange: Codable, Sendable {
    package let before: BlockSelection
    package let after: BlockSelection
    package init(before: BlockSelection, after: BlockSelection) {
        self.before = before
        self.after = after
    }
}

package struct EntityChange: Codable, Sendable {
    package let column: ColumnAddress
    package let before: [WorldEntity]?
    package let after: [WorldEntity]
    package init(column: ColumnAddress, before: [WorldEntity]?, after: [WorldEntity]) {
        self.column = column
        self.before = before
        self.after = after
    }
}

package struct DocumentState: Sendable {
    package var world: String
    package var sources: [ColumnAddress: Data] = [:]
    package var commands: [DocumentCommand] = []
    package var cursor = 0
    package var baselines: [ColumnAddress: ChunkColumn]? = nil
    package var savedDigest: Data? = nil
    package var initialBounds: BlockSelection? = nil
    package var savedCursor: Int? = nil
    package var incompleteSave = false
    package var savedColumns: [ColumnAddress: DocumentColumnVersion] = [:]
    package var incompleteColumns: Set<ColumnAddress> = []

    package mutating func append(_ command: DocumentCommand) {
        if let savedCursor,savedCursor > cursor { self.savedCursor = nil }
        commands = Array(commands.prefix(cursor))+[command]
        cursor = commands.count
    }
    package init(world: String, sources: [ColumnAddress: Data] = [:], commands: [DocumentCommand] = [], cursor: Int = 0, baselines: [ColumnAddress: ChunkColumn]? = nil, savedDigest: Data? = nil, initialBounds: BlockSelection? = nil, savedCursor: Int? = nil, incompleteSave: Bool = false) {
        self.world = world
        self.sources = sources
        self.commands = commands
        self.cursor = cursor
        self.baselines = baselines
        self.savedDigest = savedDigest
        self.initialBounds = initialBounds
        self.savedCursor = savedCursor
        self.incompleteSave = incompleteSave
    }
}

package struct DocumentView: Sendable {
    package var revision: UInt64 = 0
    package var pages: [ColumnAddress: [Int: PagePatch]] = [:]
    package var pageCount: Int { pages.values.reduce(0) { $0+$1.count } }
    package var digests: [ColumnAddress: Data] = [:]
    package var pageDigests: [ColumnAddress: [Int: Data]] = [:]
    package var entityDigests: [ColumnAddress: Data] = [:]
    package var entities: [ColumnAddress: [WorldEntity]] = [:]
    package var quarantine: [ColumnAddress: QuarantinePatch] = [:]
    package var quarantineDigests: [ColumnAddress: Data] = [:]

    package var initialExtent: BlockSelection? = nil
    package var extent: BlockSelection? = nil
    package var created: [ColumnAddress: ChunkColumn] = [:]
    package var originallyAbsent: [ColumnAddress: Int] = [:]
    package var baselines: [ColumnAddress: ChunkColumn] = [:]
    package var baselineDigests: [ColumnAddress: Data] = [:]

    package var stateDigest: Data {
        var hash = SHA256()
        if let extent,extent != initialExtent { hash.update(data: Data("\(extent.lower):\(extent.upper)".utf8)) }
        for address in Set(digests.keys).union(created.keys).sorted() {
            hash.update(data: Data("\(address.x),\(address.z):".utf8))
            hash.update(data: digests[address] ?? Data())
            if let column = created[address] { hash.update(data: DocumentSource.vacant(address,version: column.dataVersion).digest) }
        }
        return Data(hash.finalize())
    }

    package mutating func setBaselines(_ columns: [ColumnAddress: ChunkColumn]) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        var prepared: [ColumnAddress: Data] = [:]
        for (address,column) in columns {
            if let digest = baselineDigests[address],baselines[address] == column { prepared[address] = digest }
            else { prepared[address] = Data(SHA256.hash(data: try encoder.encode(column))) }
        }
        baselines = columns
        baselineDigests = prepared
    }

    package func column(_ input: ChunkColumn) -> ChunkColumn {
        let base = baselines[input.address] ?? input
        let patches = pages[base.address] ?? [:]
        let lightValid = !invalidatesSavedLight(at: base.address)
        let blocksChanged = patches.values.contains { $0.changedCells != nil }
        var sections = base.sections, removed = Set<BlockPosition>(), added: [BlockEntity] = []
        for (y,patch) in patches {
            sections[y] = patch.page
            removed.formUnion(patch.removedObjects)
            added += patch.addedObjects ?? []
        }
        return ChunkColumn(address: base.address,dataVersion: base.dataVersion,sections: sections,
            sourceBytes: base.sourceBytes,fingerprint: base.fingerprint,entities: entities[base.address] ?? base.entities,
            blockEntities: (quarantine[base.address]?.blockEntities ?? base.blockEntities).filter { !removed.contains($0.position) }+added,biomes: base.biomes,generationStatus: base.generationStatus,
            quarantined: quarantine[base.address].map(\.records) ?? base.quarantined,
            light: lightValid ? base.light : nil,lightIssues: base.lightIssues,motionBlocking: blocksChanged ? nil : base.motionBlocking)
    }

    package func key(_ original: Data,at address: ColumnAddress) -> Data {
        let points = [address]+address.neighbors
        let light = pages.isEmpty ? 0 : points.enumerated().reduce(UInt16(0)) { mask,point in
            invalidatesSavedLight(at: point.element) ? mask | (1 << point.offset) : mask
        }
        guard light != 0 || points.contains(where: { digests[$0] != nil || baselineDigests[$0] != nil }) else { return original }
        var hash = SHA256(); hash.update(data: original)
        hash.update(data: Data("document-terrain-light-1\0".utf8))
        hash.update(data: Data([UInt8(light & 255),UInt8(light >> 8)]))
        for point in points {
            hash.update(data: Data("\(point.x),\(point.z):".utf8))
            hash.update(data: baselineDigests[point] ?? Data())
            hash.update(data: digests[point] ?? Data())
        }
        return Data(hash.finalize())
    }

    package func invalidatesSavedLight(at address: ColumnAddress) -> Bool {
        guard !pages.isEmpty else { return false }
        return ([address]+address.neighbors).contains { pages[$0]?.values.contains(where: { $0.changedCells != nil }) == true }
    }

    package mutating func apply(_ changes: [PageChange],forward: Bool) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for change in changes {
            let column = change.address.column,y = change.address.y
            let patch = forward ? change.after : change.before
            pages[column,default: [:]][y] = patch
            pageDigests[column,default: [:]][y] = try patch.map { try $0.contentDigest(using: encoder) }
            if pageDigests[column]?.isEmpty == true { pageDigests[column] = nil }
        }
        updateDigests(Set(changes.map(\.address.column)))
    }

    package mutating func apply(_ command: DocumentCommand,forward: Bool) throws {
        if let extent = command.extent { self.extent = forward ? extent.after : extent.before }
        for (address,column) in command.created ?? [:] { originallyAbsent[address] = column.dataVersion; created[address] = forward ? column : nil }
        try apply(command.pages,forward: forward)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for change in command.entities ?? [] {
            let values = forward ? change.after : change.before
            entities[change.column] = values
            entityDigests[change.column] = try values.map { Data(SHA256.hash(data: try encoder.encode($0))) }
        }
        if let change = command.quarantine {
            let patch = forward ? change.after : change.before
            quarantine[change.column] = patch
            quarantineDigests[change.column] = try patch.map { Data(SHA256.hash(data: try encoder.encode($0))) }
        }
        updateDigests(Set((command.entities ?? []).map(\.column)+(command.quarantine.map { [$0.column] } ?? [])))
    }

    private mutating func updateDigests(_ columns: Set<ColumnAddress>) {
        for column in columns {
            if pages[column]?.isEmpty == true { pages[column] = nil }
            let entries = pageDigests[column] ?? [:]
            guard !entries.isEmpty || entityDigests[column] != nil || quarantineDigests[column] != nil else {
                digests[column] = nil
                continue
            }
            var hash = SHA256()
            hash.update(data: Data("document-view-patches-2\0".utf8))
            for (y,digest) in entries.sorted(by: { $0.key < $1.key }) {
                hash.update(data: Data("page:\(y):".utf8))
                hash.update(data: digest)
            }
            if let digest = entityDigests[column] {
                hash.update(data: Data("entities:".utf8))
                hash.update(data: digest)
            }
            if let digest = quarantineDigests[column] { hash.update(data: Data("quarantine:".utf8)); hash.update(data: digest) }
            digests[column] = Data(hash.finalize())
        }
    }
    package init() {}
}

package struct DocumentChange: Sendable {
    package let view: DocumentView
    package var placedEntityID: EntityIdentity? = nil
    package var commandID: UUID? = nil
    package var revision: UInt64 { view.revision }
    package let affected: Set<ColumnAddress>
    package let changedBlocks: Int
    package let label: String
    package init(view: DocumentView, affected: Set<ColumnAddress>, changedBlocks: Int, label: String) {
        self.view = view
        self.affected = affected
        self.changedBlocks = changedBlocks
        self.label = label
    }
}

package struct DocumentStatus: Sendable {
    package let revision: UInt64
    package let canUndo: Bool
    package let canRedo: Bool
    package let editedPages: Int
    package let busy: Bool
    package let isDirty: Bool
    package let saving: Bool
    package init(revision: UInt64, canUndo: Bool, canRedo: Bool, editedPages: Int, busy: Bool, isDirty: Bool, saving: Bool) {
        self.revision = revision
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.editedPages = editedPages
        self.busy = busy
        self.isDirty = isDirty
        self.saving = saving
    }
}
