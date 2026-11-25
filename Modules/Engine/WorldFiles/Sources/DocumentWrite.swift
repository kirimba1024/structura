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
    package var savedChange: SavedFileChange { SavedFileChange(file: file, removed: data == nil) }

    package func check() throws {
        guard try DurableFile.digest(file) == expected else {
            throw FileWriteConflict(file: file)
        }
    }

    package func install() throws {
        try check()
        if let data {
            try DurableFile.write(data, to: file, publication: expected == nil ? .create : .replace)
        } else {
            try DurableFile.remove(file)
        }
    }
    package func wasInstalled() throws -> Bool {
        try DurableFile.digest(file) == data.map { Data(SHA256.hash(data: $0)) }
    }
    package init(file: URL, data: Data?, expected: Data?, chunkDigests: [ColumnAddress: Data] = [:], removed: Set<ColumnAddress> = []) {
        self.file = file
        self.data = data
        self.expected = expected
        self.chunkDigests = chunkDigests
        self.removed = removed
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
        self.writes = writes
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
        try backing.checkSources(sources)
        try plan?.checkPOISources(backing.url)
        for write in writes { try write.check() }
        let receipts = try backing.isWorld ? WorldSaveReceipts(world: backing.url, sources: sources, absentVersions: absentVersions) : nil
        for directory in Set(writes.map { $0.file.deletingLastPathComponent() }).sorted(by: { $0.path < $1.path }) {
            try DurableFile.removeAbandonedWrites(in: directory)
        }
        let entityStage = try plan?.atomicEntities == true ? DirectoryStage(backing.url.appendingPathComponent("entities")) : nil
        defer { if let entityStage { try? entityStage.discard() } }
        let entityWrites = entityStage == nil ? [] : writes.filter { $0.file.deletingLastPathComponent().lastPathComponent == "entities" }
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
                    let staged = FileWrite(
                        file: entityStage.directory.appendingPathComponent(write.file.lastPathComponent), data: write.data, expected: write.expected)
                    try staged.install()
                }
                for write in entityWrites { try write.check() }
                exchanging = true
                try exchangeDirectory(entityStage)
                installed += entityWrites
                exchanging = false
            }
            if let plan { try plan.verify(at: backing.url) }
            try entityStage?.discard()
            if let receipts, plan != nil {
                return SaveInstallation(backing: backing, sources: receipts.sources(after: installed), files: installed.map(\.savedChange))
            }
            return try installation(sources: sources, absentVersions: absentVersions, files: installed.map(\.savedChange))
        } catch {
            if exchanging, entityWrites.allSatisfy({ (try? $0.wasInstalled()) == true }) { installed += entityWrites }
            let failure = error as NSError
            let conflict = error is FileWriteConflict || failure.domain == NSPOSIXErrorDomain && failure.code == EEXIST
            if let attempted, !conflict, (try? attempted.wasInstalled()) == true {
                installed.append(attempted)
            }
            if !installed.isEmpty {
                let files = installed.map(\.savedChange)
                let partial: SaveInstallation
                if let receipts {
                    partial = SaveInstallation(backing: backing, sources: receipts.sources(after: installed), files: files)
                } else {
                    partial = try installation(sources: sources, absentVersions: absentVersions, files: files)
                }
                throw SaveInstallationFailure(installation: partial, cause: error)
            }
            throw error
        }
    }

    private func installation(sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int], files: [SavedFileChange]) throws -> SaveInstallation {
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
}

private struct FileWriteConflict: LocalizedError {
    let file: URL

    var errorDescription: String? { "\(file.lastPathComponent) changed outside Structura; reopen the document before saving" }
}
