import Foundation

struct FileWrite: Sendable {
    let file: URL
    let data: Data
    let expected: Data?

    func check() throws {
        guard try DurableFile.digest(file) == expected else { throw WorldError.invalid("\(file.lastPathComponent) changed outside Structura; reopen the document before saving") }
    }

    func install() throws {
        try check()
        try DurableFile.write(data,to: file)
    }
}

final class DocumentWrite: PreparedDocumentSave {
    let backing: DocumentPersistence
    let writes: [FileWrite]
    let lease: SaveLease
    let plan: WorldSavePlan?

    init(backing: DocumentPersistence,writes: [FileWrite],lease: SaveLease,plan: WorldSavePlan? = nil) {
        self.backing = backing; self.writes = writes; self.lease = lease; self.plan = plan
    }

    func release() { lease.release() }

    func install(sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation {
        try backing.checkSources(sources)
        for write in writes { try write.check() }
        for write in writes { try write.install() }
        if let plan { try plan.verify(at: backing.url) }
        let saved = try backing.reloaded()
        var updated: [ColumnAddress: Data] = [:]
        for address in sources.keys {
            if let source = try saved.source(address) { updated[address] = source.digest }
            else if let version = absentVersions[address] { updated[address] = DocumentSource.vacant(address,version: version).digest }
            else if let digest = sources[address],DocumentSource.vacantVersion(digest) != nil { updated[address] = digest }
            else { throw WorldError.invalid("A saved column disappeared") }
        }
        return SaveInstallation(backing: saved,sources: updated)
    }
}
