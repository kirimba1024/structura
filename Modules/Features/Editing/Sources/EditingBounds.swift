import DataEditing
import Voxel
import WorldModel
import Foundation

extension EditingSession {
    package func setCornerCoordinate(_ value: Int,second: Bool,axis: BlockAxis) {
        guard let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        let updated = point.replacing(axis,with: value)
        if !second,cornerA == cornerB { select(BlockSelection(updated,updated)) }
        else { setCorner(updated,second: second) }
    }

    package func shiftCorner(second: Bool,axis: BlockAxis,by amount: Int) {
        guard let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        let (value,overflow) = point[axis].addingReportingOverflow(amount)
        guard !overflow else { return }
        setCornerCoordinate(value,second: second,axis: axis)
    }
}
