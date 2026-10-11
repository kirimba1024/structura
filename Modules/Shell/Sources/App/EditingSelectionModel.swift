import Voxel
import Meshing
import MapsCore
import Document
import Streaming
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor final class EditingSelectionModel {
    var selected = EditingSelectionState() {
        didSet { if oldValue != selected { targetVersion &+= 1; changed() } }
    }
    var shape: SelectionShape = .box { didSet { targetVersion &+= 1; changed() } }
    var thickness = 1 { didSet { targetVersion &+= 1; changed() } }
    private(set) var targetVersion: UInt64 = 0
    var pickingCorner: Bool?
    var selectedShape: EntityShape?
    var selectionState: BlockState?
    var selectionObject: NBT?
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    @ObservationIgnored let picking = LatestTask()
    @ObservationIgnored let information = LatestTask()

    var request: SelectionRequest? {
        selected.a.map { SelectionRequest(selection: BlockSelection($0,selected.b ?? $0),shape: shape,
            cells: selected.cells,thickness: thickness,entity: selected.entity) }
    }

    func updateInformation(document: WorldDocument,shapes: EntityShapeCache?) {
        information.cancel()
        selectionState = nil; selectionObject = nil; selectedShape = nil
        guard let request = request else { return }
        if let entity = request.entity,let shapes = shapes {
            information.start { [self] ticket in
                let shape = try? await shapes.shape(entity)
                guard information.accepts(ticket),self.request == request else { return }
                selectedShape = shape
            }
            return
        }
        guard request.entity == nil,request.selection.volume == 1 else { return }
        let point = request.selection.lower
        information.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard information.accepts(ticket),self.request == request else { return }
                selectionObject = column?.blockEntities.first { $0.position == point }?.data
                selectionState = column?.sections[point.section].map { $0.palette[Int($0.indices[point.index])] }
            } catch {}
        }
    }

    func stop() {
        picking.cancel()
        information.cancel()
    }

    func showInformation(_ column: ChunkColumn,at point: BlockPosition) {
        guard let request,request.entity == nil,request.selection.volume == 1,request.selection.lower == point else { return }
        information.cancel()
        selectionObject = column.blockEntities.first { $0.position == point }?.data
        selectionState = column.sections[point.section].map { $0.palette[Int($0.indices[point.index])] }
    }
}
