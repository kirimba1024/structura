import Foundation

extension BlockSelection {
    func validateEdit() throws {
        try validateRange()
        let d = dimensions
        guard d.x <= EditLimits.cells,d.z <= EditLimits.cells,volume <= EditLimits.cells,
              (upper.column.x-lower.column.x+1)*(upper.column.z-lower.column.z+1) <= EditLimits.selectionColumns else {
            throw WorldError.invalid("This editing preview supports up to \(EditLimits.cells.formatted()) blocks across \(EditLimits.selectionColumns) columns")
        }
    }
}
