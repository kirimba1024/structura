import Foundation
import WorldModel

extension BlockSelection {
    package func validateEdit() throws {
        try validateRange()
        let d = dimensions
        guard d.x <= EditLimits.cells, d.z <= EditLimits.cells, volume <= EditLimits.cells,
            columnCount <= EditLimits.selectionColumns
        else {
            throw WorldError.invalid(
                "An editing selection supports up to \(EditLimits.cells.formatted()) blocks across \(EditLimits.selectionColumns) chunk columns")
        }
    }
}
