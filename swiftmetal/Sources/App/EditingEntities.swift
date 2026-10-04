import Foundation

extension EditingSession {
    func proposeNBTBatch() {
        guard let selection else { return }
        let path = nbtPath,value = nbtValue
        prepareProposal("Editing selected NBT values") { source in
            let result = try NBTEditing.replacing(source,path: path,literal: value)
            return .edit(RegionEdit(selection: selection,state: BlockFill.air,clipboard: result,removeEntities: true,preserveEntityIDs: true),label: "Change NBT values")
        }
    }

    func inspectEntities() {
        guard let request = selectionRequest else { return }
        fileAction("Finding creatures in the selection…") {
            let revision = await self.document.status().revision
            let value = try await self.document.readSelection(request).value
            let nodes = value.entities ?? []
            let text = try await self.files.run { try SNBT.encode(.compound(["Entities":.list(type: 10,nodes)])) }
            guard await self.document.status().revision == revision else { throw WorldError.invalid("The document changed; find creatures again") }
            guard self.selectionRequest == request else { throw CancellationError() }
            self.entitiesNBT = text; self.entityInspection = (request,revision)
            self.entitySummary = request.entity.map { "Selected \(ObjectNames.label($0)) · positions relative to the selection" } ?? "\(nodes.count) root entities · positions are relative to the selection"
            self.reportFile("Edit typed NBT, including passengers and inventories, then preview. Players are excluded.")
        }
    }

    func proposeEntities(remove: Bool = false) {
        guard let inspection = entityInspection else { return }
        let text = entitiesNBT
        fileAction("Preparing creature changes…") {
            guard await self.document.status().revision == inspection.revision,self.selectionRequest == inspection.request else {
                throw WorldError.invalid("The document or selection changed; find creatures again before editing")
            }
            let selection = inspection.request.selection
            let original = try await self.document.readSelection(inspection.request).value
            let result = try await self.files.run {
                let root = remove ? NBT.compound(["Entities":.list(type: 10,[])]) : try SNBT.decode(text)
                guard let list = root["Entities"] else { throw WorldError.invalid("Keep the Entities list in the root compound") }
                let nodes = try list.compounds("Creatures")
                try EntityTree.validate(nodes)
                let localBounds = original.selection(at: BlockPosition(x: 0,y: 0,z: 0))
                guard try nodes.allSatisfy({ try localBounds.contains(EntityTree.block($0)) }) else {
                    throw WorldError.invalid("Keep creature positions inside the selected box")
                }
                return BlockClipboard(dataVersion: original.dataVersion,size: original.size,palette: [BlockFill.air],
                    indices: [UInt32](repeating: BlockClipboard.omitted,count: original.indices.count),objects: [],entities: nodes)
            }
            guard await self.document.status().revision == inspection.revision else { throw WorldError.invalid("The document changed; find creatures again") }
            let patch: EntityPatch?
            if let entity = inspection.request.entity {
                patch = try EntityPatch(before: [entity.data],after: EntityTree.translated(result.entities ?? [],by: selection.lower.vector),scoped: false,selected: true)
            } else { patch = nil }
            let edit: RegionEdit
            if let patch { edit = RegionEdit(selection: selection,state: BlockFill.air,changesBlocks: false,entityPatch: patch) }
            else { edit = RegionEdit(selection: selection,state: BlockFill.air,clipboard: result,removeEntities: true,preserveEntityIDs: true,changesBlocks: false) }
            self.acceptProposal(.edit(edit,label: remove ? "Remove entities" : "Edit entities"))
        }
    }
}
