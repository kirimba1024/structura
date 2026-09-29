import Foundation

extension EditingSession {
    func proposeNBTBatch() {
        guard let selection else { return }
        let path = nbtPath,value = nbtValue
        prepareClipboard("Editing selected NBT values") { source in
            let result = try NBTEditing.replacing(source,path: path,literal: value)
            return FillPreview(selection: selection,state: BlockFill.air,clipboard: result,replaceEntities: true,actionLabel: "Change NBT values")
        }
    }

    func inspectEntities() {
        guard let selection else { return }
        fileAction("Finding creatures in the selection…") {
            let revision = await self.document.status().revision
            let value = try await self.document.copy(selection,id: UUID())
            let nodes = value.entities ?? []
            let text = try await self.files.run { try SNBT.encode(.compound(["Entities":.list(type: 10,nodes)])) }
            guard await self.document.status().revision == revision else { throw WorldError.invalid("The document changed; find creatures again") }
            self.entitiesNBT = text; self.entityInspection = (selection,revision)
            self.entitySummary = "\(nodes.count) root creatures · positions are relative to the selection"
            self.reportFile("Edit typed NBT, including passengers and inventories, then preview. Players are excluded.")
        }
    }

    func proposeEntities(remove: Bool = false) {
        guard let inspection = entityInspection else { return }
        let text = entitiesNBT
        fileAction("Preparing creature changes…") {
            guard await self.document.status().revision == inspection.revision,self.selection == inspection.selection else {
                throw WorldError.invalid("The document or selection changed; find creatures again before editing")
            }
            let original = try await self.document.copy(inspection.selection,id: UUID())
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
            self.acceptProposal(FillPreview(selection: inspection.selection,state: BlockFill.air,clipboard: result,replaceEntities: true,actionLabel: remove ? "Remove creatures" : "Edit creatures"))
        }
    }
}
