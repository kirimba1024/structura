import Editing
import Formats
import Foundation
import MapsCore
import Meshing
import Voxel
import WorldModel

@MainActor enum EditingScenario {
    static func run(_ editing: EditingSession, address: ColumnAddress) async throws -> [String: Bool] {
        let document = editing.document
        let fill = try BlockCatalog.resolve(editing.materialModel.blockIdentifier)
        guard let original = try await document.column(address) else { throw WorldError.invalid("Editing check needs an existing starting column") }
        let x = 8
        let z = 8
        let top =
            original.sections.values.flatMap { page in
                (0..<16).filter { !page.state(x, $0, z).isAir }.map { page.y * 16 + $0 }
            }.max() ?? 0
        let a = BlockPosition(x: address.x * 16 + 4, y: min(316, top + 1), z: address.z * 16 + 4)
        let b = BlockPosition(x: a.x + 7, y: a.y + 2, z: a.z + 7)
        editing.setCorner(a, second: false)
        editing.setCorner(b, second: true)
        await editing.waitForSelection()
        let selection = editing.selection
        editing.propose(erase: false)
        editing.cancel()
        await editing.waitForAction()
        await editing.previewWork.wait()
        guard await document.status().revision == 0 else { throw WorldError.invalid("Cancel changed the document") }
        editing.propose(erase: false)
        await editing.previewWork.wait()
        try Task.checkCancellation()
        editing.apply()
        await editing.waitForAction()
        guard await document.status().canUndo else { throw WorldError.invalid("Fill was not accepted: \(editing.statusModel.message)") }
        let after = try await document.column(address)
        guard after?.sections[a.section]?.state(a.x & 15, a.y & 15, a.z & 15) == fill else {
            throw WorldError.invalid("Fill did not change the exact document")
        }
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.column(address)
        guard undone?.sections == original.sections else { throw WorldError.invalid("Undo did not restore the exact pages") }
        editing.redo()
        await editing.waitForAction()
        let redone = try await document.column(address)
        guard redone?.sections == after?.sections, selection == editing.selection else { throw WorldError.invalid("Redo or selection persistence failed") }
        editing.copy()
        await editing.waitForAction()
        guard let clipboard = editing.clipboard, clipboard.state(.zero) == fill else { throw WorldError.invalid("Copy failed: \(editing.statusModel.message)") }
        editing.copy(.move)
        await editing.waitForAction()
        guard editing.preview?.placement?.source != nil else { throw WorldError.invalid("Move failed: \(editing.statusModel.message)") }
        let destination = BlockPosition(x: a.x + 1, y: a.y, z: a.z)
        let movedSelection = BlockSelection(destination, b + SIMD3(1, 0, 0))
        guard editing.movePreview(to: destination) else { throw WorldError.invalid("Move did not accept its destination") }
        editing.placement.followsCursor = false
        editing.apply()
        await editing.waitForAction()
        let moved = try await document.column(address)
        guard moved?.sections[a.section]?.state(a.x & 15, a.y & 15, a.z & 15) == BlockState.air,
            moved?.sections[a.section]?.state(destination.x & 15, a.y & 15, a.z & 15) == fill
        else {
            throw WorldError.invalid("Move did not preserve the overlapping destination")
        }
        editing.undo()
        await editing.waitForAction()
        let moveUndone = try await document.column(address)
        guard moveUndone?.sections == redone?.sections else { throw WorldError.invalid("Undo did not reverse the whole Move") }
        editing.redo()
        await editing.waitForAction()
        let moveRedone = try await document.column(address)
        guard moveRedone?.sections == moved?.sections, movedSelection == editing.selection else {
            throw WorldError.invalid("Redo Move or destination selection failed")
        }
        return [
            "cancel_keeps_document": true, "fill_changes_exact_pages": true, "undo_restores_pages": true, "redo_restores_fill": true,
            "selection_preserved": true, "copy_exact_blocks": true, "move_overlap": true, "undo_redo_move": true,
        ]
    }
}
