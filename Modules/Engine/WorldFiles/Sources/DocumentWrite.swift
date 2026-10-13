import Voxel
import Meshing
import FileIO
import Document
import WorldModel
import Foundation
import CryptoKit

package struct FileWrite: Sendable {
    package let file: URL
    package let data: Data?
    package let expected: Data?
    package var chunkDigests: [ColumnAddress: Data] = [:]
    package var removed: Set<ColumnAddress> = []
    package var savedChange: SavedFileChange { SavedFileChange(file: file,removed: data == nil) }

    package func check() throws {
        guard try DurableFile.digest(file) == expected else { throw WorldError.invalid("\(file.lastPathComponent) changed outside Structura; reopen the document before saving") }
    }

    package func install() throws {
        try check()
        if let data { try DurableFile.write(data,to: file) }
        else { try DurableFile.remove(file) }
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
    private let installFile: @Sendable (FileWrite) throws -> Void

    package init(backing: DocumentPersistence,writes: [FileWrite],lease: SaveLease,plan: WorldSavePlan? = nil,
         installFile: @escaping @Sendable (FileWrite) throws -> Void = { try $0.install() }) {
        self.backing = backing; self.writes = writes; self.lease = lease; self.plan = plan
        self.installFile = installFile
    }

    package func release() { lease.release() }

    package func install(sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation {
        try backing.checkSources(sources)
        for write in writes { try write.check() }
        let receipts = try backing.isWorld ? WorldSaveReceipts(world: backing.url,sources: sources,absentVersions: absentVersions) : nil
        for directory in Set(writes.map { $0.file.deletingLastPathComponent() }).sorted(by: { $0.path < $1.path }) {
            try DurableFile.removeAbandonedWrites(in: directory)
        }
        var installed: [FileWrite] = []
        var attempted: FileWrite?
        do {
            for write in writes {
                attempted = write
                try installFile(write)
                installed.append(write)
                attempted = nil
            }
            if let plan { try plan.verify(at: backing.url) }
            return try installation(sources: sources,absentVersions: absentVersions,files: installed.map(\.savedChange))
        } catch {
            if let attempted,(try? attempted.wasInstalled()) == true {
                installed.append(attempted)
            }
            if let receipts,!installed.isEmpty {
                throw SaveInstallationFailure(installation: SaveInstallation(backing: backing,sources: receipts.sources(after: installed),files: installed.map(\.savedChange)),cause: error)
            }
            throw error
        }
    }

    private func installation(sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int],files: [SavedFileChange]) throws -> SaveInstallation {
        let saved = try backing.reloaded()
        var updated: [ColumnAddress: Data] = [:]
        for address in sources.keys {
            if let source = try saved.source(address) { updated[address] = source.digest }
            else if let version = absentVersions[address] { updated[address] = DocumentSource.vacant(address,version: version).digest }
            else if let digest = sources[address],DocumentSource.vacantVersion(digest) != nil { updated[address] = digest }
            else { throw WorldError.invalid("A saved column disappeared") }
        }
        return SaveInstallation(backing: saved,sources: updated,files: files)
    }
}
