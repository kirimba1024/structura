import CryptoKit
import Darwin
import Document
import FileIO
import Foundation
import Voxel
import WorldModel

package struct FileWrite: Sendable {
    package let file: URL
    package let data: Data?
    package let expected: Data?
    package var chunkDigests: [ColumnAddress: Data] = [:]
    package var removed: Set<ColumnAddress> = []
    fileprivate let unreferencedChunk: ColumnAddress?
    package var savedChange: SavedFileChange {
        let directory = file.deletingLastPathComponent().resolvingSymlinksInPath()
        return SavedFileChange(file: directory.appendingPathComponent(file.lastPathComponent), removed: data == nil)
    }

    fileprivate var externalRegion: URL? {
        unreferencedChunk.map { file.deletingLastPathComponent().appendingPathComponent(AnvilReader.regionFileName($0)) }
    }

    package func check(readDigest: (URL) throws -> Data? = DurableFile.digest) throws {
        guard try readDigest(file) == expected else {
            throw FileWriteConflict(file: file)
        }
    }

    package func install(readDigest: (URL) throws -> Data? = DurableFile.digest) throws {
        func checkDestination() throws {
            try check(readDigest: readDigest)
            try checkExternalReference()
        }
        if let data {
            try DurableFile.write(data, to: file, publication: expected == nil ? .create : .replace, checkDestination: checkDestination)
        } else {
            try checkDestination()
            try DurableFile.remove(file)
        }
    }

    fileprivate func checkExternalReference() throws {
        if let unreferencedChunk, try AnvilReader.referencesExternalChunk(unreferencedChunk, in: file.deletingLastPathComponent()) {
            throw FileWriteConflict(file: file, referenced: true)
        }
    }

    func staged(in directory: URL) -> Self {
        Self(file: directory.appendingPathComponent(file.lastPathComponent), data: data, expected: expected, unreferencedChunk: unreferencedChunk)
    }

    package func wasInstalled() throws -> Bool {
        try DurableFile.digest(file) == data.map { Data(SHA256.hash(data: $0)) }
    }

    func wasInstalled(after error: any Error) throws -> Bool {
        let failure = error as NSError
        guard !(error is FileWriteConflict), !(error is DirectoryStage.Conflict), failure.domain != NSPOSIXErrorDomain || failure.code != EEXIST else {
            return false
        }
        return try wasInstalled()
    }

    package init(
        file: URL, data: Data?, expected: Data?, chunkDigests: [ColumnAddress: Data] = [:], removed: Set<ColumnAddress> = [],
        unreferencedChunk: ColumnAddress? = nil
    ) {
        self.file = file
        self.data = data
        self.expected = expected
        self.chunkDigests = chunkDigests
        self.removed = removed
        self.unreferencedChunk = unreferencedChunk
    }
}

package final class DocumentWrite: PreparedDocumentSave {
    package let backing: DocumentPersistence
    package let writes: [FileWrite]
    package let lease: SaveLease
    package let plan: WorldSavePlan?
    package let savedBacking: DocumentPersistence?
    private let installFile: @Sendable (FileWrite) throws -> Void
    private let exchangeDirectory: @Sendable (DirectoryStage) throws -> Void

    package init(
        backing: DocumentPersistence, writes: [FileWrite], lease: SaveLease, plan: WorldSavePlan? = nil, savedBacking: DocumentPersistence? = nil,
        installFile: @escaping @Sendable (FileWrite) throws -> Void = { try $0.install() },
        exchangeDirectory: @escaping @Sendable (DirectoryStage) throws -> Void = { try $0.exchange() }
    ) {
        self.backing = backing
        var pending = backing.pendingExternalRemovals
        self.writes =
            writes.map { write in
                guard let removal = pending.removeValue(forKey: write.file) else { return write }
                guard let data = write.data else { return removal }
                return FileWrite(file: write.file, data: data, expected: removal.expected, unreferencedChunk: removal.unreferencedChunk)
            } + pending.values.sorted { $0.file.path < $1.file.path }
        self.lease = lease
        self.plan = plan
        self.savedBacking = savedBacking
        self.installFile = installFile
        self.exchangeDirectory = exchangeDirectory
    }

    package func release() { lease.release() }

    package func install(sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation {
        let sources = (plan?.sources ?? [:]).merging(sources) { _, current in current }
        if let plan { try backing.validateCreation(plan.created, check: {}) }
        if !backing.isWorld { try backing.checkSources(sources) }
        try plan?.checkPOISources(backing.url)
        for write in writes { try write.check() }
        for removal in backing.pendingExternalRemovals.values { try removal.checkExternalReference() }
        let receipts = try backing.isWorld ? WorldSaveReceipts(backing: backing, sources: sources, absentVersions: absentVersions) : nil
        for directory in Set(writes.map { $0.file.deletingLastPathComponent() }).sorted(by: { $0.path < $1.path }) {
            try DurableFile.removeAbandonedWrites(in: directory)
        }
        let atomicEntities = plan?.atomicEntities == true
        let entityWrites = atomicEntities ? writes.filter { $0.file.deletingLastPathComponent().lastPathComponent == "entities" } : []
        let entityStage =
            try atomicEntities
            ? DirectoryStage(backing.url.appendingPathComponent("entities")) {
                for write in entityWrites {
                    try write.check()
                    if self.backing.pendingExternalRemovals[write.file] != nil { try write.checkExternalReference() }
                }
            } : nil
        defer { if let entityStage { try? entityStage.discard() } }
        var installed: [FileWrite] = []
        var attempted: FileWrite?
        var exchanging = false
        do {
            for write in writes where entityStage == nil || write.file.deletingLastPathComponent().lastPathComponent != "entities" {
                attempted = write
                try installFile(write)
                installed.append(write)
                attempted = nil
            }
            if let entityStage {
                for write in entityWrites {
                    try write.staged(in: entityStage.directory).install()
                }
                exchanging = true
                try exchangeDirectory(entityStage)
                installed += entityWrites
                exchanging = false
            }
            if let plan { try plan.verify(at: backing.url) }
            try entityStage?.discard()
            return try installation(sources: sources, absentVersions: absentVersions, installed: installed, receipts: plan == nil ? nil : receipts)
        } catch {
            if exchanging, entityWrites.allSatisfy({ (try? $0.wasInstalled(after: error)) == true }) { installed += entityWrites }
            if let attempted, (try? attempted.wasInstalled(after: error)) == true {
                installed.append(attempted)
            }
            if !installed.isEmpty {
                let partial = try installation(sources: sources, absentVersions: absentVersions, installed: installed, receipts: receipts)
                throw SaveInstallationFailure(installation: partial, cause: error)
            }
            throw error
        }
    }

    private func installation(
        sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int], installed: [FileWrite], receipts: WorldSaveReceipts?
    ) throws -> SaveInstallation {
        let backing = backingAfterInstallation(installed)
        let files = installed.map(\.savedChange)
        if let receipts { return SaveInstallation(backing: backing, sources: receipts.sources(after: installed), files: files) }
        let saved = try savedBacking ?? backing.reloaded()
        var updated: [ColumnAddress: Data] = [:]
        for address in sources.keys {
            if let source = try saved.source(address) {
                updated[address] = source.digest
            } else if let version = absentVersions[address] {
                updated[address] = DocumentSource.vacant(address, version: version).digest
            } else if let digest = sources[address], DocumentSource.vacantVersion(digest) != nil {
                updated[address] = digest
            } else {
                throw WorldError.invalid("A saved column disappeared")
            }
        }
        return SaveInstallation(backing: saved, sources: updated, files: files)
    }

    private func backingAfterInstallation(_ installed: [FileWrite]) -> DocumentPersistence {
        let published = Set(installed.map(\.file))
        var pending = backing.pendingExternalRemovals
        for write in writes where write.data == nil && !published.contains(write.file) {
            if let region = write.externalRegion, published.contains(region) { pending[write.file] = write }
        }
        for write in installed {
            if let removal = pending.removeValue(forKey: write.file), let data = write.data,
                let region = removal.externalRegion, !published.contains(region)
            {
                pending[write.file] = FileWrite(
                    file: write.file, data: nil, expected: Data(SHA256.hash(data: data)), unreferencedChunk: removal.unreferencedChunk)
            }
        }
        return backing.retainingExternalRemovals(pending)
    }
}

private struct FileWriteConflict: LocalizedError {
    let file: URL
    var referenced = false

    var errorDescription: String? {
        if referenced { return "\(file.lastPathComponent) is still referenced by its region. Reopen the document before saving." }
        return "\(file.lastPathComponent) changed outside Structura; reopen the document before saving"
    }
}
