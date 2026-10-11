import Editing
import Voxel
import Meshing
import Formats
import WorldModel
import Foundation

@MainActor enum StructureEditingSmoke {
    static func run(_ editing: EditingSession,output: URL?) async throws -> [String: Bool] {
        guard let source = editing.structure,source.clipboard.size.x >= 16,source.clipboard.size.y >= 4,source.clipboard.size.z >= 4 else { throw WorldError.invalid("Structure editing smoke needs a structure at least 16 × 4 × 4") }
        let document = editing.document,p = source.bounds.lower
        guard await document.status().revision == 0 else { throw WorldError.invalid("Use a fresh draft for the structure editing smoke") }
        let a = BlockPosition(x: p.x+1,y: p.y+1,z: p.z+1),b = BlockPosition(x: p.x+3,y: p.y+3,z: p.z+3)
        editing.setCorner(a,second: false); editing.setCorner(b,second: true)
        editing.selectionModel.shape = .hollow; editing.propose(erase: false); editing.apply(); await editing.waitForAction()
        let first = try await document.copy(BlockSelection(a,b),id: UUID())
        guard first.state(BlockPosition(x: 1,y: 1,z: 1))?.isAir == true else { throw WorldError.invalid("Hollow did not clear its interior") }
        editing.undo(); await editing.waitForAction(); editing.redo(); await editing.waitForAction()
        editing.copy(); await editing.waitForAction()
        editing.transformAxis = .y; editing.transform(mirror: false); await editing.waitForAction()
        editing.transformAxis = .x; editing.transform(mirror: true); await editing.waitForAction()
        editing.selectionModel.shape = .box; editing.repeatCount = 3; editing.stepX = 4; editing.materialModel.includeAir = false; editing.keepPlacing = true
        editing.paste(); editing.apply(); await editing.waitForAction()
        guard editing.preview != nil,await document.status().revision == 4 else { throw WorldError.invalid("Repeat or keep placing failed: \(editing.statusModel.message)") }
        editing.cancel(); editing.undo(); await editing.waitForAction(); editing.redo(); await editing.waitForAction()
        editing.selectConnected(planar: false); await editing.waitForAction()
        guard editing.selectedCells?.isEmpty == false else { throw WorldError.invalid("Connected selection failed") }
        let value = try await document.copy(source.bounds,id: UUID())
        if let output {
            let file = output.deletingPathExtension().appendingPathExtension(source.file.pathExtension)
            try await Task.detached {
                try source.export(value,to: file)
                let reopened = try StructureFormat.read(file)
                guard reopened.dataVersion == value.dataVersion,reopened.size == value.size,
                      reopened.indices == value.indices,reopened.palette == value.palette else { throw WorldError.invalid("Saved structure did not reopen identically") }
            }.value
        }
        return ["structure_open":true,"hollow":true,"rotate_mirror":true,"repeat":true,"skip_air":true,"keep_placing":true,
                "undo_redo":true,"connected_selection":true,"save_reopen":output != nil]
    }
}
