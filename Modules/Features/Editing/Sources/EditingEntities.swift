import Analysis
import Diagnostics
import DataEditing
import Voxel
import Meshing
import Formats
import Document
import WorldModel
import Foundation

extension EditingSession {
    package func proposeNBTBatch() {
        guard let selection else { return }
        let path = objectModel.nbtPath,value = objectModel.nbtValue
        prepareProposal("Editing selected NBT values") { source,check in
            let result = try NBTEditing.replacing(source,path: path,literal: value,check: check)
            return .edit(RegionEdit(selection: selection,state: BlockState.air,clipboard: result,removeEntities: true,preserveEntityIDs: true),label: "Change NBT values")
        }
    }

    package func inspectEntities(reload: Bool = true) {
        guard let request = selectionRequest else { return }
        if !reload,entityInspection?.request == request,entityInspection?.revision == documentRevision { return }
        fileAction("Finding creatures in the selection…",kind: .preparation,updatesStatus: reload) {
            let revision = await self.document.revision
            let value = try await self.document.readSelection(request).value
            let nodes = value.entities ?? []
            let text = try await self.files.runCancellable { check in
                try check()
                let displayed = request.entity == nil ? nodes : try EntityTree.translated(nodes,by: request.selection.lower.vector,dataVersion: value.dataVersion,scope: .entity)
                return try SNBT.encode(.compound(["Entities":.list(type: 10,displayed)]))
            }
            guard await self.document.revision == revision else { throw WorldError.invalid("The document changed; find creatures again") }
            guard !self.retired,!Task.isCancelled,self.selectionRequest == request else { throw CancellationError() }
            _ = self.objectModel.drafts.install(.entities(request),revision: revision,text: text,reload: reload)
            self.entityInspection = (request,revision)
            self.objectModel.inspectedDataVersion = value.dataVersion
            self.objectModel.entitySummary = request.entity.map { "Selected \(ObjectNames.label($0)) · positions use document coordinates" } ?? "\(nodes.count) root entities · positions are relative to the selection"
            if reload { self.statusModel.fileMessage = "Entity data ready · Edits preview automatically" }
        }
    }

    package func proposeEntities(remove: Bool = false,immediately: Bool = false,acceptPreview: @escaping @MainActor () -> Bool = { true }) {
        guard let inspection = entityInspection else { return }
        fileAction("Preparing creature changes…",kind: .preparation) {
            guard self.selectionRequest == inspection.request else {
                throw WorldError.invalid("The document or selection changed; find creatures again before editing")
            }
            let input = try await self.acceptInventoryInput(for: .entities(inspection.request))
            let captured = try await self.document.readSelection(inspection.request)
            let prepared = try await self.files.runCancellable { check in
                try EntityNBTEdit(original: captured.value,request: inspection.request,text: input.text,baseline: input.baseline,remove: remove,check: check)
            }
            try Task.checkCancellation()
            guard await self.document.revision == captured.revision,self.selectionRequest == inspection.request else {
                throw WorldError.invalid("The document or selection changed; find creatures again")
            }
            guard !self.retired,!Task.isCancelled else { throw CancellationError() }
            guard acceptPreview() else { return }
            self.acceptEntityNBT(prepared,draft: input.draft,immediately: immediately)
        }
    }

    private func acceptEntityNBT(_ prepared: EntityNBTEdit,draft: NBTDraftSession.Draft?,immediately: Bool) {
        pendingNBTDraft = draft
        guard submit(prepared.proposal,immediately: immediately) else { pendingNBTDraft = nil; return }
        placement.stopStamping()
    }
}
