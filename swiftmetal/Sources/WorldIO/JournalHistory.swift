import Foundation
import CryptoKit
import Synchronization

final class JournalHistory: HistoryStore {
    private struct Cached {
        var identifiers: [UUID?]
        var baselines: [ColumnAddress: ChunkColumn]
        let digest: Data
        let migrated: Bool
    }
    private struct Update: Codable {
        let format: Int
        let transaction: UUID
        let expected: Data?
        let head: DocumentArchive
        let prefix: Int
        let commands: [DocumentCommand]
        let baselines: [ColumnAddress: ChunkColumn]
        let removed: [ColumnAddress]
    }
    let file: URL
    private let legacy: DocumentDraft?
    private let cached = Mutex<Cached?>(nil)

    init(world: URL,directory: URL,view: String = "") {
        let legacy = DocumentDraft(world: world,directory: directory,view: view)
        self.legacy = legacy
        file = legacy.file.deletingPathExtension().appendingPathExtension("sqlite")
    }

    init(file: URL) { self.file = file; legacy = nil }

    func read() throws -> DraftSnapshot? {
        if FileManager.default.fileExists(atPath: file.path) {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= HistoryLimits.bytes*2 else { throw WorldError.invalid("Undo history exceeds its supported size") }
            let database = try HistoryDatabase(file: file,writing: false)
            try database.execute("BEGIN")
            defer { try? database.execute("ROLLBACK") }
            try database.validateSize()
            if let head = try database.blobs("SELECT payload,digest FROM head WHERE slot=1",columns: 2).first {
                guard head[1].count == 32 else { throw WorldError.invalid("Invalid undo history checkpoint") }
                var archive = try JSONDecoder().decode(DocumentArchive.self,from: head[0])
                archive.commands = try database.blobs("SELECT payload FROM commands ORDER BY position").map { try JSONDecoder().decode(DocumentCommand.self,from: $0[0]) }
                var baselines: [ColumnAddress: ChunkColumn] = [:]
                for row in try database.blobs("SELECT payload FROM baselines") {
                    let column = try JSONDecoder().decode(ChunkColumn.self,from: row[0])
                    guard baselines.updateValue(column,forKey: column.address) == nil else { throw WorldError.invalid("Duplicate undo history baseline") }
                }
                archive.baselines = baselines.isEmpty ? nil : baselines
                let snapshot = DraftSnapshot(archive: archive,digest: head[1])
                remember(snapshot,migrated: true)
                return snapshot
            }
        }
        if let original = try legacy?.read() {
            var archive = original.archive
            archive.ensureCommandIdentifiers()
            let snapshot = DraftSnapshot(archive: archive,digest: original.digest)
            remember(snapshot,migrated: false)
            return snapshot
        }
        cached.withLock { $0 = nil }
        return nil
    }

    func encode(_ archive: DocumentArchive) throws -> Data {
        guard archive.commands.count <= 4096 else { throw WorldError.invalid("Undo history is full. This action was not applied") }
        if cached.withLock({ $0 == nil }) { _ = try read() }
        let previous = cached.withLock { $0 }
        var prefix = 0
        if let previous,previous.migrated {
            let count = min(previous.identifiers.count,archive.commands.count)
            while prefix < count,let identifier = archive.commands[prefix].identifier,identifier == previous.identifiers[prefix] { prefix += 1 }
        }
        let baselines = archive.baselines ?? [:],old = previous?.migrated == true ? previous?.baselines ?? [:] : [:]
        let changed = baselines.filter { old[$0.key] != $0.value }
        let removed = old.keys.filter { baselines[$0] == nil }
        var head = archive
        head.commands = []; head.baselines = nil
        let update = Update(format: 1,transaction: UUID(),expected: previous?.digest,head: head,prefix: prefix,
            commands: Array(archive.commands.dropFirst(prefix)),baselines: changed,removed: removed)
        let data = try Self.encoder().encode(update)
        guard data.count <= HistoryLimits.bytes else { throw WorldError.invalid("Undo history is full. This action was not applied") }
        return data
    }

    func write(_ archive: DocumentArchive,replacing expected: Data?) throws -> Data {
        try write(encode(archive),replacing: expected)
    }

    func write(_ data: Data,replacing expected: Data?) throws -> Data {
        guard data.count <= HistoryLimits.bytes else { throw WorldError.invalid("Undo history is full. This action was not applied") }
        let update = try JSONDecoder().decode(Update.self,from: data)
        guard update.format == 1,update.expected == expected,update.prefix >= 0,
              update.prefix+update.commands.count <= 4096,update.head.commands.isEmpty,update.head.baselines == nil else {
            throw WorldError.invalid("Invalid undo history update")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
        let lease = try HistoryFileLease(file)
        defer { lease.release() }
        let legacyLease = try legacy.map { try HistoryFileLease($0.file) }
        defer { legacyLease?.release() }
        let database = try HistoryDatabase(file: file,writing: true)
        try database.execute("BEGIN IMMEDIATE")
        defer { try? database.execute("ROLLBACK") }
        let token = try database.blobs("SELECT digest FROM head WHERE slot=1").first?.first ?? legacy?.read()?.digest
        guard token == expected else { throw WorldError.invalid("Another window changed this draft. Reopen the world before editing") }
        let count = try database.integer("SELECT COUNT(*) FROM commands")
        guard update.prefix <= count else { throw WorldError.invalid("Undo history changed while this action was being prepared") }
        try database.execute("DELETE FROM commands WHERE position>=\(update.prefix)")
        for (offset,command) in update.commands.enumerated() {
            try database.put("INSERT INTO commands(position,payload) VALUES(\(update.prefix+offset),?)",[try Self.encoder().encode(command)])
        }
        for address in update.removed { try database.execute("DELETE FROM baselines WHERE x=\(address.x) AND z=\(address.z)") }
        for (address,column) in update.baselines {
            guard address == column.address else { throw WorldError.invalid("Invalid undo history baseline address") }
            try database.put("INSERT OR REPLACE INTO baselines(x,z,payload) VALUES(\(address.x),\(address.z),?)",[try Self.encoder().encode(column)])
        }
        let digest = Data(SHA256.hash(data: data))
        try database.put("INSERT OR REPLACE INTO head(slot,payload,digest) VALUES(1,?,?)",[try Self.encoder().encode(update.head),digest])
        try database.validateSize()
        try database.execute("COMMIT")
        cached.withLock { value in
            var identifiers = value?.migrated == true ? value?.identifiers ?? [] : []
            var baselines = value?.migrated == true ? value?.baselines ?? [:] : [:]
            value = nil
            guard identifiers.count >= update.prefix else { return }
            identifiers.removeSubrange(update.prefix..<identifiers.count)
            identifiers.append(contentsOf: update.commands.map(\.identifier))
            for address in update.removed { baselines[address] = nil }
            baselines.merge(update.baselines) { _,new in new }
            value = Cached(identifiers: identifiers,baselines: baselines,digest: digest,migrated: true)
        }
        if let legacy { _ = try? HistoryFiles.preserve(legacy.file,kind: "legacy") }
        return digest
    }

    func preserve() throws -> String? {
        let lease = try HistoryFileLease(file)
        defer { lease.release() }
        let legacyLease = try legacy.map { try HistoryFileLease($0.file) }
        defer { legacyLease?.release() }
        let legacyName = try legacy?.preserve()
        let name = try HistoryFiles.preserve(file) ?? legacyName
        cached.withLock { $0 = nil }
        return name
    }

    func recoverLegacySave(document: URL,isWorld: Bool) throws -> String? {
        guard let legacy,FileManager.default.fileExists(atPath: legacy.file.appendingPathExtension("save.json").path) else { return nil }
        return try FileTransaction.recoverOrSetAside(document: document,isWorld: isWorld,draft: legacy)
    }

    private func remember(_ snapshot: DraftSnapshot,migrated: Bool) {
        cached.withLock { $0 = Cached(identifiers: snapshot.archive.commands.map(\.identifier),baselines: snapshot.archive.baselines ?? [:],digest: snapshot.digest,migrated: migrated) }
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
