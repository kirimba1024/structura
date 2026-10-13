import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import WorldModel
import Foundation

extension WorldDocument {
    package func edit(_ edits: [RegionEdit],label: String,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { finishOperation(id); committing = false }
        let prepared = try await preparation(edits,label: label,operation: id)
        return try await accept(prepared.edit,id: id)
    }

    package func prepareEdit(_ edits: [RegionEdit],label: String,context: Set<ColumnAddress>? = nil) async throws -> DocumentEditPreparation {
        try await preparation(edits,label: label,context: context)
    }

    package func matches(_ prepared: PreparedDocumentEdit) -> Bool {
        !saveBarrier && prepared.document == preparationIdentity && prepared.revision == view.revision
    }

    package func apply(_ prepared: PreparedDocumentEdit,id: UUID) async throws -> DocumentChange? {
        try begin(id)
        defer { finishOperation(id); committing = false }
        guard matches(prepared) else { return nil }
        for address in prepared.sources.keys.sorted() {
            try check(id)
            guard let source = try await source(address),source.digest == prepared.sources[address] else {
                throw WorldError.invalid("The source world changed after the preview; no blocks were changed")
            }
            try checkWriteVersion(source.column)
        }
        return try await accept(prepared,id: id)
    }

    private func preparation(_ edits: [RegionEdit],label: String,operation id: UUID? = nil,context: Set<ColumnAddress>? = nil) async throws -> DocumentEditPreparation {
        guard let selection = edits.last?.selection else { throw WorldError.invalid("Invalid edit request") }
        let columns = try EditLimits.validate(edits)
        let snapshot = view,expectedSources = archive.sources
        try checkPreparation(id,revision: snapshot.revision)
        if worldHeight == nil,let backing = persistence {
            worldHeight = try await files.run { try backing.editingHeight() }
        }
        try checkPreparation(id,revision: snapshot.revision)
        for edit in edits {
            if let worldHeight {
                guard edit.selection.lower.y >= worldHeight.minimum,edit.selection.upper.y < worldHeight.maximum else { throw WorldError.invalid("The edit is outside this dimension’s height range") }
            }
            if let bounds {
                guard bounds.contains(edit.selection.lower),bounds.contains(edit.selection.upper) else { throw WorldError.invalid("The edit extends beyond this structure. Keep the selection inside the document bounds") }
            }
            if let clipboard = edit.clipboard {
                try clipboard.validate()
                guard edit.selection.dimensions == clipboard.size else { throw WorldError.invalid("Clipboard dimensions do not match the destination") }
            }
        }
        let (placements,inputs) = try await compute.runCancellable { check in
            let placements = try edits.map { edit in
                try check()
                let nodes = try EntityTree.translated(edit.clipboard?.entities ?? [],by: edit.selection.lower.vector,copy: !edit.preserveEntityIDs)
                guard try nodes.allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else { throw WorldError.invalid("Entity placement extends beyond the selected bounds") }
                return nodes
            }
            return (placements,try EditPreparation.Inputs(edits: edits,placements: placements,check: check))
        }
        var pages: [PageChange] = [],entityChanges: [EntityChange] = [],count = 0,sources: [ColumnAddress: Data] = [:]
        var captured: [ColumnAddress: ChunkColumn] = [:]
        let validatesBlocks = persistence?.isWorld == true && edits.contains { $0.changesBlocks }
        for address in columns {
            try checkPreparation(id,revision: snapshot.revision)
            guard let source = try await source(address) else { throw WorldError.invalid("Column \(address.x), \(address.z) is unavailable; no blocks were changed") }
            try checkPreparation(id,revision: snapshot.revision)
            guard source.column.isFullyGenerated else { throw WorldError.invalid("Chunk \(address.x), \(address.z) is still being generated. Its terrain is available for viewing; no edits were applied") }
            try checkWriteVersion(source.column)
            if let expected = expectedSources[address],expected != source.digest { throw WorldError.invalid("The source world changed; no blocks were changed") }
            sources[address] = source.digest
            if context != nil { captured[address] = source.column }
            let changed = try await compute.runCancellable { check in
                let names = validatesBlocks ? try JavaBlockRegistry.names(dataVersion: source.column.dataVersion) : nil
                return try EditPreparation.column(source.column,view: snapshot,edits: edits,placements: placements,inputs: inputs,blockNames: names,check: check)
            }
            pages += changed.pages; count += changed.count
            if let entities = changed.entities { entityChanges.append(entities) }
        }
        for address in (context ?? []).subtracting(columns).sorted() {
            try checkPreparation(id,revision: snapshot.revision)
            captured[address] = try await source(address)?.column
        }
        try checkPreparation(id,revision: snapshot.revision)
        let command = DocumentCommand(label: label,selection: selection,changedBlocks: count,pages: pages,entities: entityChanges.isEmpty ? nil : entityChanges)
        let prepared = PreparedDocumentEdit(document: preparationIdentity,revision: snapshot.revision,command: command,sources: sources,
            placedEntityID: placements.first(where: { !$0.isEmpty })?.first.flatMap(EntityIdentity.init))
        guard context != nil else { return DocumentEditPreparation(edit: prepared,before: [:],after: [:]) }
        let originals = captured
        let result = try await compute.runCancellable { check in
            var preview = snapshot
            preview.pages = originals.keys.reduce(into: [:]) { $0[$1] = snapshot.pages[$1] }
            preview.entities = originals.keys.reduce(into: [:]) { $0[$1] = snapshot.entities[$1] }
            for change in command.pages {
                try check()
                preview.pages[change.address.column,default: [:]][change.address.y] = change.after
            }
            for change in command.entities ?? [] { try check(); preview.entities[change.column] = change.after }
            let before = try originals.mapValues { try check(); return snapshot.column($0) }
            let after = try originals.mapValues { try check(); return preview.column($0) }
            return DocumentEditPreparation(edit: prepared,before: before,after: after)
        }
        try checkPreparation(id,revision: snapshot.revision)
        return result
    }

    private func checkPreparation(_ id: UUID?,revision: UInt64) throws {
        try Task.checkCancellation()
        if let id { try check(id) }
        else if saveBarrier || view.revision != revision { throw CancellationError() }
    }

    private func checkWriteVersion(_ column: ChunkColumn) throws {
        guard persistence?.isWorld == true,!JavaWriteSupport.worldVersions.contains(column.dataVersion) else { return }
        throw WorldError.invalid("Chunk \(column.address.x), \(column.address.z) uses DataVersion \(column.dataVersion) and is read-only. World editing supports Java 1.18–\(MinecraftTarget.name); export a selection to edit it separately")
    }

    private func accept(_ prepared: PreparedDocumentEdit,id: UUID) async throws -> DocumentChange {
        try check(id)
        let command = prepared.command
        guard command.changedBlocks > 0 else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        var next = archive
        append(command,to: &next)
        var sources = archive.sources
        sources.merge(prepared.sources) { _,new in new }
        let used = next.commands.reduce(into: Set(view.baselines.keys)) { $0.formUnion($1.columns) }
        next.sources = sources.filter { used.contains($0.key) }
        var change = try await commit(next,command: command,id: id)
        change.placedEntityID = prepared.placedEntityID
        return change
    }
}
