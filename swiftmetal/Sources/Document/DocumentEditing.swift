import Foundation

extension WorldDocument {
    func edit(_ edits: [RegionEdit],label: String,id: UUID) async throws -> DocumentChange {
        try await edit(edits,growth: nil,expectedSources: nil,label: label,id: id)
    }

    func recover(_ plan: RecoveryPlan,id: UUID) async throws -> DocumentChange {
        try await edit(plan.edits,growth: plan.growth,expectedSources: plan.sources,label: "Recover preserved edits",id: id)
    }

    private func edit(_ edits: [RegionEdit],growth: RecoveryGrowth?,expectedSources: [ColumnAddress: Data]?,label: String,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { finishOperation(id); committing = false }
        if let expectedSources,let backing = persistence {
            try await files.run { try RecoveryValidation.sources(expectedSources,in: backing) }
            try check(id)
        }
        guard let selection = growth?.selection ?? edits.last?.selection,edits.count <= 65,!edits.isEmpty || growth != nil else { throw WorldError.invalid("Invalid edit request") }
        if worldHeight == nil,case .world(let world) = persistence { worldHeight = try await files.run {
            guard (try? WorldDirectory(world)) != nil else { return .overworld }
            return try AnvilReader(world: world).growthVersion().height
        } }
        let targetBounds = growth?.extent?.after ?? bounds
        if let growth {
            try growth.selection.validateEdit()
            if let worldHeight {
                guard growth.selection.lower.y >= worldHeight.minimum,growth.selection.upper.y < worldHeight.maximum else { throw WorldError.invalid("The recovered growth is outside this dimension’s height range") }
            }
            if let extent = growth.extent {
                guard extent.before == bounds,extent.after.contains(extent.before.lower),extent.after.contains(extent.before.upper),
                      case .structure = persistence else { throw WorldError.invalid("Structure bounds changed after the recovery preview. Reopen Recover before applying") }
                try extent.after.validateDocument()
            }
            for (address,version) in growth.created {
                try check(id)
                guard (1...Int(Int32.max)).contains(version),growth.selection.columns.contains(address),
                      try await source(address) == nil else { throw WorldError.invalid("A new chunk appeared after the recovery preview. Nothing was recovered; reopen Recover before applying") }
            }
        }
        for edit in edits {
            try edit.selection.validateEdit()
            if let worldHeight {
                guard edit.selection.lower.y >= worldHeight.minimum,edit.selection.upper.y < worldHeight.maximum else { throw WorldError.invalid("The edit is outside this dimension’s height range") }
            }
            if let bounds = targetBounds {
                guard bounds.contains(edit.selection.lower),bounds.contains(edit.selection.upper) else { throw WorldError.invalid("The edit extends beyond this structure. Keep the selection inside the document bounds") }
            }
            if let clipboard = edit.clipboard {
                try clipboard.validate()
                guard edit.selection.dimensions == clipboard.size else { throw WorldError.invalid("Clipboard dimensions do not match the destination") }
            }
            if let expected = edit.recoveryExpected {
                try expected.validate()
                guard edit.selection.dimensions == expected.size else { throw WorldError.invalid("Recovery bounds no longer match the preview") }
            }
        }
        let created = growth?.created ?? [:]
        let newSources = Dictionary(uniqueKeysWithValues: created.map { address,version in (address,DocumentSource.vacant(address,version: version)) })
        let snapshot = view, columns = Set(edits.flatMap { $0.selection.columns }).union(created.keys).sorted()
        guard columns.count <= 128,edits.reduce(0,{ $0+$1.selection.volume }) <= 4_194_304 else { throw WorldError.invalid("One action supports up to 4,194,304 blocks across 128 columns") }
        let placements = try edits.map { edit in
            let nodes = try EntityTree.translated(edit.clipboard?.entities ?? [],by: edit.selection.lower.vector,copy: !edit.preserveEntityIDs)
            guard try nodes.allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else { throw WorldError.invalid("Entity placement extends beyond the selected bounds") }
            return nodes
        }
        var pages: [PageChange] = [], entityChanges: [EntityChange] = [], count = created.count+(growth?.extent == nil ? 0 : 1), sources = archive.sources
        for address in columns {
            try check(id)
            guard let source = try await source(address) ?? newSources[address] else { throw WorldError.invalid("Column \(address.x), \(address.z) is unavailable; no blocks were changed") }
            if let expected = sources[address], expected != source.digest { throw WorldError.invalid("The source world changed; no blocks were changed") }
            sources[address] = source.digest
            let changed = try await compute.run { try EditPreparation.column(source.column,view: snapshot,edits: edits,placements: placements) }
            pages += changed.pages; count += changed.count
            if let entities = changed.entities { entityChanges.append(entities) }
        }
        try check(id)
        guard count > 0 else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        let command = DocumentCommand(label: label,selection: selection,changedBlocks: count,pages: pages,entities: entityChanges.isEmpty ? nil : entityChanges,
            created: newSources.isEmpty ? nil : newSources.mapValues(\.column),extent: growth?.extent)
        var next = archive
        append(command,to: &next)
        let used = next.commands.reduce(into: Set(view.baselines.keys)) { $0.formUnion($1.columns) }
        next.sources = sources.filter { used.contains($0.key) }
        return try await commit(next,command: command,id: id)
    }

}
