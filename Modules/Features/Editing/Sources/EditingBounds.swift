import DataEditing
import Document
import Foundation
import Voxel
import WorldModel

extension EditingSession {
    package var schematicExpansion: BlockSelection? {
        guard let bounds = documentBounds, historyInspection == nil else { return nil }
        let ready = presentedPreview?.generation == previewGeneration ? presentedPreview?.edit : nil
        let growth = if let ready { ready.structureGrowth } else { (preview ?? placement.hint)?.structureGrowth }
        guard let growth else { return nil }
        let expanded = bounds.union(growth)
        return expanded == bounds ? nil : expanded
    }

    package func setCornerCoordinate(_ value: Int, second: Bool, axis: BlockAxis) {
        guard let point = (second ? cornerB : cornerA) ?? cornerA, point[axis] != value else { return }
        let updated = point.replacing(axis, with: value)
        if !second, cornerA == cornerB { select(BlockSelection(updated, updated)) } else { setCorner(updated, second: second) }
    }

    package func shiftCorner(second: Bool, axis: BlockAxis, by amount: Int) {
        guard let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        let (value, overflow) = point[axis].addingReportingOverflow(amount)
        guard !overflow else { return }
        setCornerCoordinate(value, second: second, axis: axis)
    }
}
