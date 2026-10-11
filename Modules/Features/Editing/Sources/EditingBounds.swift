import Analysis
import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Voxel
import WorldModel
import Foundation

extension EditingSession {
    package func setCornerCoordinate(_ value: Int,second: Bool,axis: BlockAxis) {
        guard let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        setCorner(point.replacing(axis,with: value),second: second)
    }

    package func shiftCorner(second: Bool,axis: BlockAxis,by amount: Int) {
        guard let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        let (value,overflow) = point[axis].addingReportingOverflow(amount)
        guard !overflow else { return }
        setCornerCoordinate(value,second: second,axis: axis)
    }
}
