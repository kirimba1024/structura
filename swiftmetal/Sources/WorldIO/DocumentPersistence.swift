import Foundation
import CryptoKit

enum DocumentPersistence: Sendable {
    case world(URL)
    case structure(StructureSource)

    var url: URL {
        switch self { case .world(let url): url; case .structure(let source): source.file }
    }
    var isWorld: Bool { if case .world = self { return true }; return false }

    func reloaded() throws -> Self {
        switch self { case .world: return self; case .structure(let source): return try .structure(StructureSource(file: source.file,region: source.region,paletteIndex: source.paletteIndex)) }
    }

    func source(_ address: ColumnAddress) throws -> DocumentSource? {
        switch self {
        case .world(let world): return try AnvilReader(world: world).documentSource(address)
        case .structure(let source):
            guard let column = source.columns[address],let receipt = source.source(address) else { return .vacant(address,version: source.clipboard.dataVersion) }
            return DocumentSource(column: column,digest: Data(SHA256.hash(data: receipt.digest)))
        }
    }

    func prepare(view: DocumentView,sources: [ColumnAddress: Data],draft: DocumentDraft,progress: @Sendable (LoadingStep) -> Void = { _ in }) throws -> FileTransaction {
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
        case .structure(let source):
            progress(LoadingStep(title: "Writing structure"))
            guard try DurableFile.digest(source.file) == source.digest else { throw WorldError.invalid("The structure changed outside Structura") }
            let extent = view.extent ?? view.initialExtent ?? source.bounds
            let bases = source.columns.merging(view.created) { existing,_ in existing }
            let columns = bases.filter { extent.columns.contains($0.key) }.mapValues { view.column($0) }
            let value = try BlockClipboard.capture(extent,columns: columns)
            return try FileTransaction.prepare(document: source.file,isWorld: false,draft: draft,paths: [source.file.lastPathComponent],lease: lease,writing: { staging in
                let file = staging.appendingPathComponent(source.file.lastPathComponent)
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

    func install(_ transaction: FileTransaction,sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int] = [:]) throws -> SaveInstallation {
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

struct SaveInstallation: Sendable {
    var transaction: FileTransaction
    let backing: DocumentPersistence
    let sources: [ColumnAddress: Data]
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
