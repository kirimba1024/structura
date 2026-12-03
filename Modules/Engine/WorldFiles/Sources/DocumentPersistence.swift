import Concurrency
import CryptoKit
import Document
import FileIO
import Formats
import Foundation
import Voxel
import WorldModel

package enum DocumentPersistence: DocumentBacking {
    package struct OpenedWorld: Sendable {
        let directory: WorldDirectory
        let version: Int
        let height: WorldHeight
    }

    case world(URL, opened: OpenedWorld? = nil, pendingExternalRemovals: [URL: FileWrite] = [:])
    case structure(StructureSource)
    case newStructure(StructureSource, URL)

    package var url: URL {
        switch self {
        case .world(let url, _, _): url
        case .structure(let source): source.file
        case .newStructure(_, let url): url
        }
    }
    package var isWorld: Bool {
        if case .world = self { return true }
        return false
    }

    package static func installedStructure(in backing: (any DocumentBacking)?) -> StructureSource? {
        guard case .structure(let source)? = backing as? Self else { return nil }
        return source
    }

    var pendingExternalRemovals: [URL: FileWrite] {
        if case .world(_, _, let removals) = self { return removals }
        return [:]
    }

    func retainingExternalRemovals(_ removals: [URL: FileWrite]) -> Self {
        guard case .world(let world, let opened, _) = self else { return self }
        return .world(world, opened: opened, pendingExternalRemovals: removals)
    }

    private var storageURL: URL {
        if case .structure(let source) = self { return source.storageFile }
        return url
    }

    package var structureVersion: Int? {
        switch self {
        case .world: return nil
        case .structure(let source), .newStructure(let source, _): return source.clipboard.dataVersion
        }
    }

    package var structureEntityColumns: Set<ColumnAddress> {
        let source: StructureSource
        switch self {
        case .world: return []
        case .structure(let value), .newStructure(let value, _): source = value
        }
        guard source.clipboard.entities?.isEmpty == false else { return [] }
        return Set(source.columns.compactMap { address, column in column.entities.isEmpty ? nil : address })
    }

    package func referenceScope() throws -> ObjectAnchors.Scope {
        switch self {
        case .world(let world, let opened, _):
            guard let directory = opened?.directory ?? (try? WorldDirectory(world)) else { return .structure }
            return .structureIn(directory.dimension.id)
        case .structure(let source), .newStructure(let source, _): return source.clipboard.anchorScope
        }
    }

    package func growthInfo() throws -> DocumentGrowthInfo {
        guard case .world(let world, _, _) = self else { throw WorldError.invalid("Create columns is available in Java worlds") }
        let reader = AnvilReader(world: world)
        let info = try reader.growthVersion()
        _ = try reader.creationBiomes()
        return DocumentGrowthInfo(version: info.version, height: info.height)
    }

    package func editingHeight() throws -> WorldHeight? {
        guard case .world(let world, let opened, _) = self else { return nil }
        guard let directory = opened?.directory ?? (try? WorldDirectory(world)) else { return .overworld }
        if let opened, !FileManager.default.fileExists(atPath: directory.root.appendingPathComponent("level.dat").path) {
            try AnvilReader.requireGrowthVersion(opened.version)
            return opened.height
        }
        return try AnvilReader(world: world).growthVersion(in: directory).height
    }

    package func validateCreation(_ columns: Set<ColumnAddress>, check: @Sendable () throws -> Void) throws {
        guard case .world(let world, _, _) = self else { return }
        let reader = AnvilReader(world: world)
        for address in columns.sorted() {
            try check()
            guard try reader.source(address) == nil else { continue }
            for folder in ["entities", "poi"] where try reader.source(address, folder: folder) != nil {
                throw WorldError.invalid(
                    "Chunk \(address.x), \(address.z) has saved \(folder) without terrain. Creating terrain here would risk existing data; no files were changed."
                )
            }
        }
    }

    package func checkSources(_ expected: [ColumnAddress: Data]) throws {
        let current: Self
        switch self {
        case .newStructure(let source, _): current = .structure(source)
        case .structure(let source):
            if source.isStored {
                let data = try BoundedFile.read(source.storageFile, limit: IOLimits.structureBytes, reason: "Structure file exceeds 64 MiB")
                guard Data(SHA256.hash(data: data)) == source.digest else {
                    throw WorldError.invalid("The source structure changed outside Structura; reopen it before saving")
                }
            }
            current = self
        case .world: current = self
        }
        try current.checkSourceDigests(expected) { address, _ in
            if case .world(let world, _, _) = current {
                return try AnvilReader(world: world).documentDigest(address)
            }
            return try current.source(address)?.digest
        }
    }

    func checkSourceDigests(_ expected: [ColumnAddress: Data], read: (ColumnAddress, Int?) throws -> Data?) throws {
        let worldVersion =
            isWorld && expected.values.contains(where: { DocumentSource.vacantVersion($0) != nil }) ? try growthInfo().version : nil
        for (address, digest) in expected {
            let absentVersion = DocumentSource.vacantVersion(digest)
            let digestOnDisk = try read(address, absentVersion)
            let matches = digestOnDisk == digest || digestOnDisk == nil && absentVersion != nil && absentVersion == worldVersion
            guard matches else {
                throw WorldError.invalid("Chunk \(address.x), \(address.z) changed on disk after this document was opened. Reopen the document before saving")
            }
        }
    }

    package func reloaded() throws -> Self {
        switch self {
        case .world: return self
        case .structure(let source): return try .structure(source.reloaded())
        case .newStructure(let source, _):
            return try .structure(StructureSource(file: url, region: source.region, paletteIndex: source.paletteIndex))
        }
    }

    package func source(_ address: ColumnAddress) throws -> DocumentSource? {
        switch self {
        case .world(let world, _, _): return try AnvilReader(world: world).documentSource(address)
        case .structure(let source), .newStructure(let source, _):
            guard let column = source.columns[address], let receipt = source.source(address) else {
                return .vacant(address, version: source.clipboard.dataVersion)
            }
            return DocumentSource(column: column, digest: Data(SHA256.hash(data: receipt.digest)))
        }
    }

    package func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void = { _ in }) throws
        -> any PreparedDocumentSave
    {
        switch self {
        case .world(let world, let opened, _):
            let lease = try SaveLease(document: world, isWorld: true, lockRoot: opened?.directory.root)
            let plan = try WorldSavePlan(world: world, view: view, sources: sources, progress: progress)
            progress(LoadingStep(title: "Preparing changed files"))
            let writes =
                try AnvilWriter.prepare(plan.changes, to: world.appendingPathComponent("region"), removing: plan.removed)
                + AnvilWriter.prepare(plan.poiChanges, to: world.appendingPathComponent("poi"), removing: plan.removed)
                + AnvilWriter.prepare(
                    plan.entityChanges, to: world.appendingPathComponent("entities"), removing: plan.removed.union(plan.entityRemoved),
                    regionOrder: plan.entityRegionOrder)
            try plan.checkSources(world)
            try validateCreation(plan.created, check: {})
            return DocumentWrite(backing: self, writes: writes, lease: lease, plan: plan)
        case .structure(let source), .newStructure(let source, _):
            let lease = try SaveLease(document: storageURL, isWorld: false)
            progress(LoadingStep(title: "Preparing structure"))
            let value = try source.capture(view)
            let data = try source.encoded(value, to: url, extent: view.extent)
            let savedSource = try StructureSource(file: url, data: data, region: source.region, paletteIndex: source.paletteIndex, preservingLayout: source)
            let saved = savedSource.clipboard
            guard saved.size == value.size, saved.dataVersion == value.dataVersion else { throw WorldError.invalid("Structure save verification failed") }
            guard value.hasSameBlocks(as: saved) else { throw WorldError.invalid("Saved structure blocks differ from the accepted edit") }
            let savedObjects = Dictionary(uniqueKeysWithValues: saved.objects.map { ($0.position, $0.data) })
            let acceptedObjects = Dictionary(uniqueKeysWithValues: value.objects.map { ($0.position, $0.data) })
            let entities = try EntityTree.difference(from: value.entities ?? [], to: saved.entities ?? [])
            guard savedObjects == acceptedObjects, entities.added.isEmpty, entities.removed.isEmpty else {
                throw WorldError.invalid("Saved structure NBT differs from the accepted edit")
            }
            let expected: Data?
            if case .structure = self, source.isStored {
                expected = source.digest
            } else {
                expected = nil
            }
            return DocumentWrite(
                backing: self, writes: [FileWrite(file: storageURL, data: data, expected: expected)], lease: lease,
                savedBacking: .structure(savedSource))
        }
    }

}

extension AnvilReader {
    package func documentDigest(_ address: ColumnAddress) throws -> Data? {
        guard let terrain = try source(address) else { return nil }
        return try Self.documentDigest(terrain: terrain, entities: source(address, folder: "entities"))
    }

    package func documentSource(_ address: ColumnAddress) throws -> DocumentSource? {
        try documentInput(address)?.document
    }

    func documentInput(_ address: ColumnAddress) throws -> (document: DocumentSource, root: NBT, payload: Data)? {
        guard let terrain = try source(address) else { return nil }
        let entities = try source(address, folder: "entities")
        let decoded = try Self.decodedTerrain(terrain, address: address)
        let column = try entities.map { try Self.entityRecords($0, address: address).applying(to: decoded.column) } ?? decoded.column
        let document = DocumentSource(column: column, digest: Self.documentDigest(terrain: terrain, entities: entities))
        return (document, decoded.root, decoded.payload)
    }

    package static func documentDigest(terrain: ChunkSource, entities: ChunkSource?) -> Data {
        documentDigest(terrainDigest: terrain.digest, entityDigest: entities?.digest)
    }

    static func documentDigest(terrainDigest: Data, entityDigest: Data?) -> Data {
        Data(SHA256.hash(data: terrainDigest + (entityDigest ?? Data())))
    }
}
