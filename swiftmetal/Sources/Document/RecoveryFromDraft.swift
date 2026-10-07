import Foundation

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
            try await files.run { try backing.checkSources(expected) }
        }
        try check(id)
        return plan
    }
}
