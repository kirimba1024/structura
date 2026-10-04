import Foundation

struct PreservedDraft: Identifiable, Sendable {
    let file: URL
    let date: Date
    let actions: Int
    var id: URL { file }
}

enum PreservedDrafts {
    static func list(for draft: DocumentDraft) -> [PreservedDraft] {
        let directory = draft.file.deletingLastPathComponent().appendingPathComponent("Preserved")
        let key = draft.file.deletingPathExtension().lastPathComponent+"-"
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(key) && $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix(".save.json") }
            .compactMap { file -> PreservedDraft? in
                guard let archive = try? load(file),(0...archive.commands.count).contains(archive.cursor),
                      archive.savedCursor.map({ (0...archive.commands.count).contains($0) }) != false,
                      archive.cursor != (archive.savedCursor ?? (archive.savedDigest == nil ? 0 : -1)) else { return nil }
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return PreservedDraft(file: file,date: date,actions: max(1,abs(archive.cursor-(archive.savedCursor ?? 0))))
            }
            .sorted { $0.date > $1.date }
    }

    static func load(_ file: URL) throws -> DocumentArchive {
        let data = try Data(contentsOf: file)
        guard data.count <= DocumentDraft.byteLimit else { throw WorldError.invalid("The preserved draft exceeds its supported size") }
        return try JSONDecoder().decode(DocumentArchive.self,from: data)
    }

    static func markRecovered(_ file: URL) throws {
        try FileManager.default.moveItem(at: file,to: file.deletingPathExtension().appendingPathExtension("recovered"))
    }
}

extension WorldDocument {
    func recoveryEdits(from preserved: DocumentArchive) async throws -> [RegionEdit] {
        let plan = try await recoveryPlan(from: preserved)
        guard plan.growth == nil else { throw WorldError.invalid("This recovery includes new chunks or structure bounds; apply the complete recovery plan") }
        return plan.edits
    }

    func recoveryPlan(from preserved: DocumentArchive,choice: RecoveryChoice = .requireAgreement) async throws -> RecoveryPlan {
        let id = UUID(); try begin(id)
        defer { finishOperation(id) }
        let world = archive.world,bounds = initialBounds
        let recovery = try await compute.run { try DraftRecovery(preserved,world: world,bounds: bounds) }
        var columns: [ColumnAddress: ChunkColumn] = [:],missing = Set<ColumnAddress>(),receipts: [ColumnAddress: Data] = [:]
        for address in recovery.columns {
            try check(id)
            if let source = try await source(address) {
                columns[address] = view.column(source.column)
                receipts[address] = source.digest
            }
            else if let version = recovery.newColumns[address] {
                let source = DocumentSource.vacant(address,version: version)
                columns[address] = source.column; receipts[address] = source.digest
                missing.insert(address)
            } else {
                throw WorldError.invalid("Chunk \(address.x), \(address.z) is unavailable now; nothing was recovered")
            }
        }
        try check(id)
        let current = columns,absent = missing,currentBounds = self.bounds
        var plan = try await compute.run { try recovery.plan(over: current,missing: absent,bounds: currentBounds,choice: choice) }
        plan.sources = receipts
        if let backing = persistence {
            let expected = receipts
            try await files.run { try RecoveryValidation.sources(expected,in: backing) }
        }
        try check(id)
        return plan
    }
}
