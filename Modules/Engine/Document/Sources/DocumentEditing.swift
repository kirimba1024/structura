import Voxel
import Meshing
import MapsCore
import Formats
import WorldModel
import Foundation

extension WorldDocument {
    package func edit(_ edits: [RegionEdit],label: String,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { finishOperation(id); committing = false }
        guard let selection = edits.last?.selection else { throw WorldError.invalid("Invalid edit request") }
        let columns = try EditLimits.validate(edits)
        if worldHeight == nil,let backing = persistence {
            worldHeight = try await files.run { try backing.editingHeight() }
        }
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
        let snapshot = view
        let placements = try edits.map { edit in
            let nodes = try EntityTree.translated(edit.clipboard?.entities ?? [],by: edit.selection.lower.vector,copy: !edit.preserveEntityIDs)
            guard try nodes.allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else { throw WorldError.invalid("Entity placement extends beyond the selected bounds") }
            return nodes
        }
        let prepared = try await compute.runCancellable { check in try EditPreparation.Inputs(edits: edits,placements: placements,check: check) }
        var pages: [PageChange] = [], entityChanges: [EntityChange] = [], count = 0, sources = archive.sources
        for address in columns {
            try check(id)
            guard let source = try await source(address) else { throw WorldError.invalid("Column \(address.x), \(address.z) is unavailable; no blocks were changed") }
            guard source.column.isFullyGenerated else { throw WorldError.invalid("Chunk \(address.x), \(address.z) is still being generated. Its terrain is available for viewing; no edits were applied") }
            if let expected = sources[address], expected != source.digest { throw WorldError.invalid("The source world changed; no blocks were changed") }
            sources[address] = source.digest
            let changed = try await compute.runCancellable { check in try EditPreparation.column(source.column,view: snapshot,edits: edits,placements: placements,inputs: prepared,check: check) }
            pages += changed.pages; count += changed.count
            if let entities = changed.entities { entityChanges.append(entities) }
        }
        try check(id)
        guard count > 0 else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        let command = DocumentCommand(label: label,selection: selection,changedBlocks: count,pages: pages,entities: entityChanges.isEmpty ? nil : entityChanges)
        var next = archive
        append(command,to: &next)
        let used = next.commands.reduce(into: Set(view.baselines.keys)) { $0.formUnion($1.columns) }
        next.sources = sources.filter { used.contains($0.key) }
        var change = try await commit(next,command: command,id: id)
        change.placedEntityID = placements.first(where: { !$0.isEmpty })?.first.flatMap(EntityIdentity.init)
        return change
    }

}
