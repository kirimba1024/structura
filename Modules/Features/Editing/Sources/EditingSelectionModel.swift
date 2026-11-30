import Analysis
import Concurrency
import Diagnostics
import Document
import Foundation
import Meshing
import Observation
import Streaming
import Voxel
import WorldModel

@Observable @MainActor package final class EditingSelectionModel {
    package init() {}

    package var connectedPlanar = false
    package var connectedPlaneAxis = BlockAxis.y
    package var surfaceAbove = false

    package struct Snapshot: Equatable {
        package let selected: EditingSelectionState
        package let shape: SelectionShape
        package let thickness: Int
    }
    package var snapshot: Snapshot { Snapshot(selected: selected, shape: shape, thickness: thickness) }

    package func restore(_ snapshot: Snapshot) {
        picking.cancel()
        if shape != snapshot.shape { shape = snapshot.shape }
        if thickness != snapshot.thickness { thickness = snapshot.thickness }
        selected = snapshot.selected
    }

    package var selected = EditingSelectionState() {
        didSet {
            if oldValue != selected {
                targetVersion &+= 1
                changed()
            }
        }
    }
    package var shape: SelectionShape = .box {
        didSet {
            targetVersion &+= 1
            changed()
        }
    }
    package var thickness = 1 {
        didSet {
            targetVersion &+= 1
            changed()
        }
    }
    package private(set) var targetVersion: UInt64 = 0
    package var region: Snapshot?
    package var pickingCorner: Bool?
    private enum ShapeState {
        case preparing
        case ready(EntityShape?)
        case failed(String)
    }
    private var shapeState = ShapeState.ready(nil)
    package var preparingEntityShape: Bool {
        if case .preparing = shapeState { return true }
        return false
    }
    package var entityShapeFailure: String? {
        if case .failed(let reason) = shapeState { return reason }
        return nil
    }
    package var selectedShape: EntityShape? {
        get {
            if case .ready(let shape) = shapeState { return shape }
            return nil
        }
        set { shapeState = .ready(newValue) }
    }
    package var selectionState: BlockState?
    package private(set) var informationFailure: String?
    package var informationUnavailable: Bool { informationFailure != nil }
    @ObservationIgnored package var issues: (any IssueSink)?
    package var selectionObject: NBT?
    @ObservationIgnored package var changed: @MainActor () -> Void = {}
    @ObservationIgnored package let picking = LatestTask()
    @ObservationIgnored package let information = LatestTask()
    @ObservationIgnored private var maskedCount: (version: UInt64, count: Int)?

    package var request: SelectionRequest? {
        selected.a.map {
            SelectionRequest(
                selection: BlockSelection($0, selected.b ?? $0), shape: shape,
                cells: selected.cells, thickness: thickness, entity: selected.entity)
        }
    }

    package var maskedCellCount: Int? {
        guard let request, let cells = request.cells else { return nil }
        let version = targetVersion
        if let maskedCount, maskedCount.version == version { return maskedCount.count }
        let count = cells.lazy.filter { request.shape.contains($0, in: request.selection, thickness: request.thickness) }.count
        maskedCount = (version, count)
        return count
    }

    package func updateInformation(document: WorldDocument, shapes: EntityShapeCache?) {
        information.cancel()
        informationFailure = nil
        selectionState = nil
        selectionObject = nil
        selectedShape = nil
        guard let request = request else {
            return
        }
        if let entity = request.entity, let shapes = shapes {
            shapeState = .preparing
            information.start { [self] ticket in
                do {
                    let shape = try await shapes.shape(entity)
                    guard information.accepts(ticket), self.request == request else { return }
                    selectedShape = shape
                } catch is CancellationError {
                    if information.accepts(ticket), self.request == request { selectedShape = nil }
                } catch {
                    guard information.accepts(ticket), self.request == request else { return }
                    shapeState = .failed(error.localizedDescription)
                    issues?.report(
                        "Unable to prepare selection outline for \(entity.id) at \(entity.position.x), \(entity.position.y), \(entity.position.z): "
                            + error.localizedDescription,
                        code: "selection.shape_failed", operation: nil)
                }
            }
            return
        }
        guard request.entity == nil, request.selection.volume == 1 else {
            return
        }
        let point = request.selection.lower
        information.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard information.accepts(ticket), self.request == request else { return }
                selectionObject = column?.blockEntities.first { $0.position == point }?.data
                selectionState = column.flatMap {
                    $0.sections[point.section].map { $0.palette[Int($0.indices[point.index])] } ?? ($0.isFullyGenerated ? .air : nil)
                }
                informationFailure = selectionState == nil ? "The selected block's data is unavailable." : nil
            } catch is CancellationError {
            } catch {
                if information.accepts(ticket), self.request == request {
                    informationFailure = error.localizedDescription
                    selectionState = nil
                    selectionObject = nil
                    issues?.report(
                        "Unable to read selected block at \(point.x), \(point.y), \(point.z): " + error.localizedDescription,
                        code: "selection.read_failed", operation: nil)
                }
            }
        }
    }

    package func showInformation(_ shape: EntityShape?, for entity: WorldEntity) {
        guard request?.entity == entity else { return }
        information.cancel()
        selectedShape = shape
    }

    package func stop() {
        picking.cancel()
        information.cancel()
        if preparingEntityShape { selectedShape = nil }
        informationFailure = nil
    }

    package func showInformation(_ column: ChunkColumn, at point: BlockPosition) {
        guard let request, request.entity == nil, request.selection.volume == 1, request.selection.lower == point else { return }
        information.cancel()
        selectionObject = column.blockEntities.first { $0.position == point }?.data
        selectionState = column.sections[point.section].map { $0.palette[Int($0.indices[point.index])] } ?? (column.isFullyGenerated ? .air : nil)
        informationFailure = selectionState == nil ? "The selected block's data is unavailable." : nil
    }
}
