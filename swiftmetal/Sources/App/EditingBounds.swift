import Foundation

extension EditingSession {
    func setCornerCoordinate(_ value: Int,second: Bool,axis: Int) {
        guard (0..<3).contains(axis),let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        var coordinates = [point.x,point.y,point.z]
        coordinates[axis] = value
        setCorner(BlockPosition(x: coordinates[0],y: coordinates[1],z: coordinates[2]),second: second)
    }

    func shiftCorner(second: Bool,axis: Int,by amount: Int) {
        guard (0..<3).contains(axis),let point = (second ? cornerB : cornerA) ?? cornerA else { return }
        let (value,overflow) = [point.x,point.y,point.z][axis].addingReportingOverflow(amount)
        guard !overflow else { return }
        setCornerCoordinate(value,second: second,axis: axis)
    }
}
