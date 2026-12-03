import Foundation
import WorldModel

extension BlockSelection {
    package func validateEdit() throws {
        try validateRange()
        let d = dimensions
        guard d.x <= EditLimits.cells, d.z <= EditLimits.cells, volume <= EditLimits.cells else {
            throw WorldError.invalid("An editing selection supports up to \(EditLimits.cells.formatted()) blocks")
        }
        let columns = columnCount
        guard columns <= EditLimits.selectionColumns else {
            throw WorldError.invalid("This selection covers \(columns) chunk columns. The limit is \(EditLimits.selectionColumns) chunk columns.")
        }
    }
}
