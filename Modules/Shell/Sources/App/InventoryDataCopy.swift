import Voxel
import Meshing
import MapsCore
import Document
import WorldModel
import Foundation

extension DataWorkspace {
    private var itemCopySourceIsCurrent: Bool {
        guard session.editing === editing else { return false }
        if embedded { return session.toolWorkspace == .individual && session.individual.context?.id == context.id }
        return session.dataEditor?.id == context.id
    }

    func itemCopyBaseline() async throws -> NBT? {
        guard itemCopySourceIsCurrent else { throw CancellationError() }
        if context.target == .player {
            guard players.chosen == context.playerID else { throw CancellationError() }
            return players.selected?.player
        }
        guard let selection = editing.selectionRequest else { throw WorldError.invalid("Select the inventory owner again, then use Edit item copy.") }
        let point = editing.cornerA
        let request: SelectionRequest
        if context.target == .entities { request = selection }
        else {
            guard let point else { throw WorldError.invalid("Select the inventory owner again, then use Edit item copy.") }
            request = SelectionRequest(selection: BlockSelection(point,point))
        }
        let captured = try await editing.document.readSelection(request)
        guard itemCopySourceIsCurrent,editing.selectionRequest == selection,editing.cornerA == point,
              await editing.document.status().revision == captured.revision else { throw CancellationError() }
        if context.target == .entities { return .compound(["Entities":.list(type: 10,captured.value.entities ?? [])]) }
        return captured.value.objects.first?.data
    }

    func copyItem(_ copy: InventoryItemCopy) -> Bool {
        guard itemCopySourceIsCurrent else { return false }
        var source: String
        if context.target == .player {
            guard players.chosen == context.playerID,let player = players.selected else { return false }
            source = "World · "+player.world.lastPathComponent+" · "+player.file.lastPathComponent
        } else {
            source = (editing.structure == nil ? "World" : "Structure")+" · "+(session.documentName ?? "Structura")+" · "+context.title
            if context.target == .entities,let entity = editing.selectedEntity {
                let point = entity.position
                source += " · \(point.x), \(point.y), \(point.z)"
            } else if let point = context.target == .block ? editing.cornerA : editing.selection?.lower {
                source += (context.target == .entities ? " · Origin " : " · ")+"\(point.x), \(point.y), \(point.z)"
            }
        }
        return session.individual.editItemCopy(copy,source: source,in: session)
    }
}
