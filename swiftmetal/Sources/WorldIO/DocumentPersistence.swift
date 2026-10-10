import Foundation
import CryptoKit

enum DocumentPersistence: DocumentBacking {
    case world(URL)
    case structure(StructureSource)
    case newStructure(StructureSource,URL)

    var url: URL {
        switch self {
        case .world(let url): url
        case .structure(let source): source.file
        case .newStructure(_,let url): url
        }
    }
    var isWorld: Bool { if case .world = self { return true }; return false }

    var structureVersion: Int? {
        switch self {
        case .world: return nil
        case .structure(let source),.newStructure(let source,_): return source.clipboard.dataVersion
        }
    }

    func growthInfo() throws -> DocumentGrowthInfo {
        guard case .world(let world) = self else { throw WorldError.invalid("Create columns is available in Java worlds") }
        let info = try AnvilReader(world: world).growthVersion()
        return DocumentGrowthInfo(version: info.version,height: info.height)
    }

    func editingHeight() throws -> WorldHeight? {
        guard case .world(let world) = self else { return nil }
        guard (try? WorldDirectory(world)) != nil else { return .overworld }
        return try growthInfo().height
    }

    func importedHistory() throws -> DraftSnapshot? {
        guard case .structure(let source) = self,case .bytes(let bytes)? = source.root["StructuraImportedHistory"] else { return nil }
        guard bytes.count <= HistoryLimits.bytes else { throw WorldError.invalid("Imported history exceeds 32 MiB") }
        let decoded = try JSONDecoder().decode(DocumentArchive.self,from: bytes)
        var archive = DocumentArchive(world: source.file.standardizedFileURL.path,sources: decoded.sources,commands: decoded.commands,cursor: decoded.cursor,
            baselines: decoded.baselines,savedDigest: decoded.savedDigest,selection: decoded.selection,
            initialBounds: decoded.initialBounds,savedCursor: decoded.savedCursor)
        for address in archive.sources.keys { archive.sources[address] = try self.source(address)?.digest }
        return DraftSnapshot(archive: archive,digest: Data())
    }

    func checkSources(_ expected: [ColumnAddress: Data]) throws {
        let current = try reloaded()
        let worldVersion = current.isWorld && expected.values.contains(where: { DocumentSource.vacantVersion($0) != nil })
            ? try current.growthInfo().version : nil
        for (address,digest) in expected {
            let source = try current.source(address)
            let absentVersion = DocumentSource.vacantVersion(digest)
            let matches = source?.digest == digest || source == nil && absentVersion != nil && absentVersion == worldVersion
            guard matches else {
                throw WorldError.invalid("Chunk \(address.x), \(address.z) changed on disk after this document was opened. Nothing was recovered; reopen the document before using Recover")
            }
        }
    }

    func schedulePrune(draft: any HistoryStore) {
        WorldBackups.schedulePrune(document: url,isWorld: isWorld,draft: draft)
    }

    func reloaded() throws -> Self {
        switch self {
        case .world: return self
        case .structure(let source),.newStructure(let source,_):
            return try .structure(StructureSource(file: url,region: source.region,paletteIndex: source.paletteIndex))
        }
    }

    func source(_ address: ColumnAddress) throws -> DocumentSource? {
        switch self {
        case .world(let world): return try AnvilReader(world: world).documentSource(address)
        case .structure(let source),.newStructure(let source,_):
            guard let column = source.columns[address],let receipt = source.source(address) else { return .vacant(address,version: source.clipboard.dataVersion) }
            return DocumentSource(column: column,digest: Data(SHA256.hash(data: receipt.digest)))
        }
    }

    func prepare(view: DocumentView,sources: [ColumnAddress: Data],draft: any HistoryStore,progress: @Sendable (LoadingStep) -> Void = { _ in }) throws -> any DocumentSaveTransaction {
        progress(LoadingStep(title: "Checking previous save"))
        try FileTransaction.recover(document: url,isWorld: isWorld,draft: draft)
        let lease = try SaveLease(document: url,isWorld: isWorld)
        switch self {
        case .world(let world):
            let plan = try WorldSavePlan(world: world,view: view,sources: sources,progress: progress)
            progress(LoadingStep(title: "Preparing changed files"))
            return try FileTransaction.prepare(document: world,isWorld: true,draft: draft,paths: plan.paths,lease: lease,writing: { staging in
                try plan.write(to: staging)
                progress(LoadingStep(title: "Verifying changed files"))
                try plan.verify(at: staging)
                try plan.checkSources(world)
            },progress: progress)
        case .structure(let source),.newStructure(let source,_):
            progress(LoadingStep(title: "Writing structure"))
            guard try DurableFile.digest(source.file) == source.digest else { throw WorldError.invalid("The structure changed outside Structura") }
            let extent = view.extent ?? view.initialExtent ?? source.bounds
            let bases = source.columns.merging(view.created) { existing,_ in existing }
            let columns = bases.filter { extent.columns.contains($0.key) }.mapValues { view.column($0) }
            let value = try ClipboardCapture.read(extent,columns: columns)
            return try FileTransaction.prepare(document: url,isWorld: false,draft: draft,paths: [url.lastPathComponent],lease: lease,writing: { staging in
                let file = staging.appendingPathComponent(url.lastPathComponent)
                try source.saveCopy(value,to: file,extent: view.extent)
                let saved = try StructureSource(file: file,region: source.region,paletteIndex: source.paletteIndex).clipboard
                guard saved.size == value.size,saved.dataVersion == value.dataVersion else { throw WorldError.invalid("Structure save verification failed") }
                for i in value.indices.indices {
                    let p = BlockPosition(x: i%value.size.x,y: i/(value.size.x*value.size.z),z: i/value.size.x%value.size.z)
                    guard saved.state(p) == value.state(p) else { throw WorldError.invalid("Saved structure blocks differ from the accepted edit") }
                }
                guard saved.objects == value.objects else { throw WorldError.invalid("Saved structure block entities differ from the accepted edit") }
                guard (saved.entities ?? []) == (value.entities ?? []) else { throw WorldError.invalid("Saved structure entities differ from the accepted edit") }
            },progress: progress)
        }
    }

    func install(_ prepared: any DocumentSaveTransaction,sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int] = [:]) throws -> SaveInstallation {
        guard let transaction = prepared as? FileTransaction else { throw WorldError.invalid("Unsupported save transaction") }
        do {
            try transaction.install()
            let backing = try reloaded()
            var updated: [ColumnAddress: Data] = [:]
            for address in sources.keys {
                if let source = try backing.source(address) { updated[address] = source.digest }
                else if let version = absentVersions[address] { updated[address] = DocumentSource.vacant(address,version: version).digest }
                else if let digest = sources[address],DocumentSource.vacantVersion(digest) != nil { updated[address] = digest }
                else { throw WorldError.invalid("A saved column disappeared") }
            }
            return SaveInstallation(transaction: transaction,backing: backing,sources: updated)
        } catch {
            do { try transaction.rollback() }
            catch { throw WorldError.invalid("Save requires recovery: \(error.localizedDescription)") }
            throw error
        }
    }
}

extension AnvilReader {
    func documentSource(_ address: ColumnAddress) throws -> DocumentSource? {
        guard let terrain = try source(address) else { return nil }
        let entities = try source(address,folder: "entities")
        var column = try Self.decode(terrain,address: address)
        if let entities { column.entities = try Self.entities(entities,address: address) }
        return DocumentSource(column: column,digest: Data(SHA256.hash(data: terrain.digest+(entities?.digest ?? Data()))))
    }
}
