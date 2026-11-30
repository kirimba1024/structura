import Document
import Foundation
import Meshing
import Voxel
import WorldModel

package struct SelectionIdentity: Equatable, Sendable {
    package let title: String
    package let kind: String
    package let detail: String
    package var help: String { title + " · " + kind + "\n" + detail }
    package init(title: String, kind: String, detail: String) {
        self.title = title
        self.kind = kind
        self.detail = detail
    }
}

extension EditingSession {
    package var inspectionState: BlockState? {
        guard preview != nil || placement.hint != nil else { return selectionModel.selectionState }
        guard let presentedPreview, presentedPreview.generation == previewGeneration,
            let value = presentedPreview.inspection, value.size == SIMD3(repeating: 1)
        else { return nil }
        return value.state(.zero)
    }

    package var selectionIdentity: SelectionIdentity? {
        if let group = selectedGroup {
            return SelectionIdentity(
                title: "\(group.entities.count) selected entities", kind: "Entity group",
                detail: "Only these selected entities are included. Read their current data or edit supported shared properties.")
        }
        if let entity = preview?.displayedEntity ?? selectedEntity {
            let kind = entity.id == "minecraft:item" ? "Dropped item" : EntityEffect.supports(entity.id) ? "Effect" : "Entity"
            let fallback =
                kind == "Dropped item"
                ? "An item stack placed in the scene, separate from the terrain."
                : kind == "Effect"
                    ? "A saved effect with an approximate visual preview. The editor does not simulate gameplay."
                    : "A saved entity in the scene. Inspect its properties, position and equipment."
            let name = ObjectNames.label(entity) + (entity.referenceIdentifier.hasPrefix("minecraft:") ? "" : " · " + entity.referenceIdentifier)
            var detail = fallback
            if preview == nil, placement.hint == nil, let reason = selectionModel.entityShapeFailure {
                detail += "\nSelection outline is unavailable: " + reason
            }
            return SelectionIdentity(
                title: name, kind: kind, detail: detail)
        }
        if let virtualStructure {
            let size = virtualStructure.value.size
            return SelectionIdentity(
                title: virtualStructure.name, kind: "Structure",
                detail: "\(size.x) × \(size.y) × \(size.z) blocks. A separate structure ready to copy or place in the document.")
        }
        if let value = preview?.placement?.clipboard {
            return SelectionIdentity(
                title: placementName, kind: "Placement preview",
                detail: "\(value.size.x) × \(value.size.y) × \(value.size.z) blocks. Apply accepts this placement; Esc discards it.")
        }
        guard let request = selectionRequest else { return nil }
        let selection = request.selection
        let wholeBox = request.shape == .box && request.cells == nil
        if wholeBox, let source = structure, selection == documentBounds {
            return SelectionIdentity(
                title: source.file.lastPathComponent, kind: "Structure",
                detail: selection.description + ". The whole loaded structure is selected, including its saved block and entity data.")
        }
        if selection.volume > 1 || !wholeBox {
            let size = selection.dimensions
            let scope = selectionModel.maskedCellCount.map { "\($0.formatted()) selected cells" } ?? "\(selection.volume.formatted()) cells in bounds"
            return SelectionIdentity(
                title: "Selected region", kind: structure == nil ? "World region" : "Structure region",
                detail: "\(size.x) × \(size.y) × \(size.z) · \(request.shape.rawValue) · \(scope)")
        }
        var identity = blockIdentity(state: inspectionState, at: selection.lower, unavailable: selectionModel.informationUnavailable)
        if inspectionState == nil, preview == nil, placement.hint == nil, let reason = selectionModel.informationFailure {
            identity = SelectionIdentity(title: identity.title, kind: identity.kind, detail: identity.detail + "\n" + reason)
        }
        guard preview != nil else { return identity }
        return SelectionIdentity(
            title: identity.title, kind: identity.kind,
            detail: "Preview result. " + identity.detail + " Apply accepts this result; Cancel restores the original.")
    }

    package func blockIdentity(state: BlockState?, at point: BlockPosition, unavailable: Bool = false) -> SelectionIdentity {
        guard let state else {
            return SelectionIdentity(
                title: unavailable ? "Unavailable block" : "Reading block…", kind: "Block",
                detail: "X \(point.x), Y \(point.y), Z \(point.z). "
                    + (unavailable
                        ? "The block data is unavailable; it has not been treated as empty space." : "The block's name appears when its data is ready."))
        }
        let entry = exportMaterials?.guide?.entry(state.name)
        let name = state.name.hasPrefix("minecraft:") ? entry?.name ?? ObjectNames.display(state.name) : state.name
        return SelectionIdentity(
            title: name, kind: "Block",
            detail: (state.isAir
                ? "An empty terrain cell. Painting with air removes solid blocks and reveals their neighbours."
                : "One terrain block. Inspect its states and saved data, or copy, move and replace it."))
    }

    package var selectionName: String {
        if let virtualStructure { return virtualStructure.name }
        if let entity = selectedEntity { return ObjectNames.label(entity) }
        if let selectionState = selectionModel.selectionState { return ObjectNames.display(selectionState.name) }
        return "Selection"
    }

    package var selectionFileName: String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let value = selectionName.components(separatedBy: forbidden).filter { !$0.isEmpty }.joined(separator: " ")
        return String(value.prefix(96)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
