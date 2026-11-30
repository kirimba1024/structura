import Analysis
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package func proposeNBTBatch(scope: NBTEditing.Scope = .all, acceptPreview: @escaping @MainActor () -> Bool = { true }) {
        guard acceptPreview(), let request = entityDataRequest else { return }
        guard !request.isEntityTarget || scope != .blocks else {
            let reason = request.group != nil ? "A selected entity group has no block data" : "The selected entity has no block data"
            fail(WorldError.invalid(reason), "Change NBT values", selection: request.selection)
            return
        }
        let path = objectModel.nbtPath
        let value = objectModel.nbtValue
        let files = files
        prepareAction("Editing selected NBT values", selection: request.selection) { document, _ in
            if scope == .entities || request.isEntityTarget {
                let captured = try await document.readEntities(request)
                let proposal = try await files.runCancellable { check -> EditProposal in
                    let original =
                        request.isEntityTarget
                        ? try EntityTree.translated(
                            captured.entities, by: request.selection.lower.vector, dataVersion: captured.dataVersion, scope: .entity)
                        : captured.entities
                    let changed = try NBTEditing.replacingEntities(
                        original, path: path, literal: value, includingPassengers: !request.isEntityTarget, check: check)
                    if request.group != nil {
                        return try EntityNBTEdit(original: captured, request: request, roots: changed, check: check).proposal
                    }
                    if let entity = request.entity {
                        guard changed.count == 1, let after = try WorldEntity.read(.list(type: 10, changed), dataVersion: captured.dataVersion).first
                        else { throw WorldError.invalid("The selected entity changed; select it again") }
                        return .entity(EntityTransformPlan(before: entity, after: after, label: "Change NBT values"))
                    }
                    let roots = try EntityTree.translated(
                        changed, by: request.selection.lower.vector, dataVersion: captured.dataVersion, scope: captured.anchorScope)
                    let edit = RegionEdit(
                        selection: request.selection, replacingEntities: RegionEntityReplacement(dataVersion: captured.dataVersion, roots: roots),
                        shape: request.shape, cells: request.cells, thickness: request.thickness)
                    return .edit(edit, label: "Change NBT values")
                }
                guard await document.matches(captured.dependencies, in: request.dependencyBounds) else { throw CancellationError() }
                return proposal
            }
            let captured = try await document.readSelection(request, includingEntities: scope == .all, retainingSource: false)
            let proposal = try await files.runCancellable { check -> EditProposal in
                let result = try NBTEditing.replacing(captured.value, path: path, literal: value, scope: scope, check: check)
                let edit = RegionEdit(
                    selection: request.selection, pasting: result, shape: request.shape, cells: request.cells,
                    removeEntities: scope == .all, preserveEntityIDs: true, thickness: request.thickness)
                return .edit(edit, label: "Change NBT values")
            }
            guard await document.matches(captured.dependencies, in: request.dependencyBounds) else { throw CancellationError() }
            return proposal
        } receive: { [self] proposal in
            guard !retired, acceptPreview(), (request.group == nil ? selectionRequest : entityDataRequest) == request, objectModel.nbtPath == path,
                objectModel.nbtValue == value
            else {
                throw CancellationError()
            }
            acceptProposal(proposal)
        }
    }

    package var entityDataRequest: SelectionRequest? {
        if let group = selectedGroup { return SelectionRequest(selection: group.bounds, group: group) }
        return selectionRequest
    }

    package func inspectEntities(reload: Bool = true) {
        guard let request = entityDataRequest else { return }
        if !reload, entityInspection?.request == request, entityInspection?.revision == documentRevision { return }
        fileAction("Finding creatures in the selection…", kind: .preparation, updatesStatus: reload) {
            let value = try await self.document.readEntities(request)
            let revision = value.revision
            let nodes = value.entities
            let text = try await self.files.runCancellable { check in
                try check()
                let displayed =
                    !request.isEntityTarget
                    ? nodes : try EntityTree.translated(nodes, by: request.selection.lower.vector, dataVersion: value.dataVersion, scope: .entity)
                return try SNBT.encode(.compound(["Entities": .list(type: 10, displayed)]))
            }
            guard await self.document.matches(value.dependencies, in: request.dependencyBounds) else {
                throw WorldError.invalid("The document changed; find creatures again")
            }
            guard !self.retired, !Task.isCancelled, self.entityDataRequest == request else { throw CancellationError() }
            _ = self.objectModel.dataInput.install(.entities(request), revision: revision, text: text, reload: reload)
            self.entityInspection = (request, revision)
            self.objectModel.inspectedDataVersion = value.dataVersion
            self.objectModel.entitySummary =
                request.group.map { "\($0.entities.count) selected root entities · positions use document coordinates" }
                ?? request.entity.map { "Selected \(ObjectNames.label($0)) · positions use document coordinates" }
                ?? "\(nodes.count) root entities · positions are relative to the selection"
            if reload { self.statusModel.fileMessage = "Entity data ready · Edits preview automatically" }
        }
    }

    package func proposeEntities(remove: Bool = false, immediately: Bool? = nil, acceptPreview: @escaping @MainActor () -> Bool = { true }) {
        guard let inspection = entityInspection else { return }
        let immediately = immediately ?? brushModel.applyImmediately
        fileAction("Preparing creature changes…", kind: .preparation) {
            guard self.entityDataRequest == inspection.request else {
                throw WorldError.invalid("The document or selection changed; find creatures again before editing")
            }
            let input = try await self.acceptInventoryInput(for: .entities(inspection.request))
            let captured = try await self.document.readEntities(inspection.request)
            let prepared = try await self.files.runCancellable { check in
                try EntityNBTEdit(
                    original: captured, request: inspection.request, text: input.text, baseline: input.baseline, remove: remove, check: check)
            }
            try Task.checkCancellation()
            guard await self.document.matches(captured.dependencies, in: inspection.request.dependencyBounds), self.entityDataRequest == inspection.request
            else {
                throw WorldError.invalid("The document or selection changed; find creatures again")
            }
            guard !self.retired, !Task.isCancelled else { throw CancellationError() }
            guard acceptPreview() else { return }
            self.acceptEntityNBT(prepared, draft: input.draft, immediately: immediately)
        }
    }

    private func acceptEntityNBT(_ prepared: EntityNBTEdit, draft: NBTEditInput.Snapshot?, immediately: Bool) {
        guard submit(prepared.proposal, immediately: immediately, accepting: draft) else { return }
        placement.freezeStamping()
    }
}
