import Analysis
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

extension EditingSession {
    package var selectionHasInventory: Bool {
        if let entity = selectedEntity { return InventoryEditing.containsInventory(entity.data) }
        if let object = selectionModel.selectionObject, InventoryEditing.containsInventory(object) { return true }
        return selectionModel.selectionState.map { ContainerSchema.isBlock(identifier: $0.name) } == true
    }

    package func inspectBlock(reload: Bool = true) {
        guard !busy, let p = cornerA else { return }
        if !reload, blockInspection?.point == p, blockInspection?.revision == documentRevision { return }
        let files = files
        prepareAction("Inspect block", updatesStatus: reload) { document, _ in
            let revision = await document.revision
            guard let column = try await document.column(p.column) else { throw WorldError.invalid("Selected column is unavailable") }
            guard let state = column.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15) ?? (column.isFullyGenerated ? .air : nil) else {
                throw WorldError.invalid("Block data is unavailable at X \(p.x), Y \(p.y), Z \(p.z)")
            }
            guard !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
            let object = column.blockEntities.first { $0.position == p } ?? BlockNBTEdit.emptyContainer(for: state, at: p)
            let encoded = try await files.run { try object.map { try SNBT.encode($0.data) } ?? "" }
            guard await document.revision == revision else { throw CancellationError() }
            return (state: state.identifier, nbt: encoded, hasObject: object != nil, version: column.dataVersion, revision: revision)
        } receive: { result in
            guard self.cornerA == p else { return }
            _ = self.objectModel.dataInput.install(
                .block(p), revision: result.revision, text: result.nbt, reload: reload, blockState: try BlockState(identifier: result.state))
            self.objectModel.inspectedState = result.state
            self.objectModel.inspectedObject = result.hasObject
            self.objectModel.inspectedDataVersion = result.version
            self.blockInspection = (p, result.revision)
            if reload {
                self.statusModel.message =
                    result.hasObject ? "Edit the fields to update the preview, then Apply and Save" : "This block has no block-entity NBT"
            }
        }
    }

    package func proposeNBT(remove: Bool = false, immediately: Bool? = nil, acceptPreview: @escaping @MainActor () -> Bool = { true }) {
        guard !busy, let inspected = blockInspection else { return }
        let immediately = immediately ?? brushModel.applyImmediately
        let files = files
        prepareAction("Preview NBT") { document, _ in
            let input = try await self.acceptInventoryInput(for: .block(inspected.point))
            let captured = try await document.readSelection(
                SelectionRequest(selection: BlockSelection(inspected.point, inspected.point)), includingEntities: false, retainingSource: false)
            let catalog = await self.exportMaterials?.blockCatalog
            let prepared = try await files.runCancellable { check in
                try BlockNBTEdit(
                    original: captured.value, point: inspected.point, text: input.text, baseline: input.baseline, remove: remove,
                    state: input.draft.blockState, baselineState: input.draft.baselineState, catalog: catalog, check: check)
            }
            guard await document.revision == captured.revision else { throw WorldError.invalid("The document changed while preparing NBT; preview again") }
            return (prepared, input.draft)
        } receive: { prepared, draft in
            guard acceptPreview() else { return }
            guard self.submit(prepared.proposal, immediately: immediately, accepting: draft) else { return }
            self.placement.freezeStamping()
        }
    }
}
