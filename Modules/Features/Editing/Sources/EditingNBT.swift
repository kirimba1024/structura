import Analysis
import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Voxel
import Meshing
import MapsCore
import Formats
import Document
import WorldModel
import Foundation

extension EditingSession {
    package func inspectBlock(reload: Bool = true) {
        guard !busy,let p = cornerA else { return }
        if !reload,blockInspection?.point == p,blockInspection?.revision == documentRevision { return }
        let files = files
        prepareAction("Inspect block") { document,_ in
            let revision = await document.status().revision
            guard let column = try await document.column(p.column) else { throw WorldError.invalid("Selected column is unavailable") }
            let state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockState.air
            guard !state.isOmitted else { throw WorldError.invalid("This cell is omitted from the structure") }
            let object = column.blockEntities.first { $0.position == p }
            let encoded = try await files.run { try object.map { try SNBT.encode($0.data) } ?? "" }
            guard await document.status().revision == revision else { throw CancellationError() }
            return (state: state.identifier,nbt: encoded,hasObject: object != nil,version: column.dataVersion,revision: revision)
        } receive: { result in
            guard self.cornerA == p else { return }
            _ = self.objectModel.drafts.install(.block(p),revision: result.revision,text: result.nbt,reload: reload)
            self.objectModel.inspectedState = result.state; self.objectModel.inspectedObject = result.hasObject
            self.objectModel.inspectedDataVersion = result.version
            self.blockInspection = (p,result.revision)
            self.statusModel.message = result.hasObject ? "Edit the typed NBT, then choose Preview NBT" : "This block has no block-entity NBT"
        }
    }


    package func proposeNBT(remove: Bool = false) {
        guard !busy,let inspected = blockInspection,objectModel.inspectedObject else { return }
        let files = files
        prepareAction("Preview NBT") { document,_ in
            let input = try await self.acceptInventoryInput(for: .block(inspected.point))
            let captured = try await document.readSelection(SelectionRequest(selection: BlockSelection(inspected.point,inspected.point)))
            let prepared = try await files.runCancellable { check in
                try BlockNBTEdit(original: captured.value,point: inspected.point,text: input.text,baseline: input.baseline,remove: remove,check: check)
            }
            guard await document.status().revision == captured.revision else { throw WorldError.invalid("The document changed while preparing NBT; preview again") }
            return (prepared,input.draft)
        } receive: { prepared,draft in
            guard self.submit(prepared.proposal,immediately: false) else { return }
            self.placement.stopStamping(); self.pendingNBTDraft = draft
        }
    }
}
