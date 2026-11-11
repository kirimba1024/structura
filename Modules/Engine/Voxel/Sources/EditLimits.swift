import Foundation
import WorldModel

package enum EditLimits {
    package static let cells = 4_194_304
    package static let selectionColumns = 64
    package static let commandColumns = 128
    package static let copies = 64
    package static let commandParts = copies + 1

    package static func validate(_ edits: [RegionEdit], created: Set<ColumnAddress> = []) throws -> [ColumnAddress] {
        guard edits.count <= commandParts else {
            throw WorldError.invalid("One action supports up to \(commandParts) parts")
        }
        var columns = created
        var count = 0
        for edit in edits {
            try edit.validateInput()
            try edit.selection.validateEdit()
            if let clipboard = edit.clipboard, edit.selection.dimensions != clipboard.size {
                throw WorldError.invalid("Clipboard dimensions do not match the destination")
            }
            guard edit.selection.volume <= cells - count else {
                throw WorldError.invalid("One action supports up to \(cells.formatted()) blocks")
            }
            count += edit.selection.volume
            columns.formUnion(edit.selection.columns)
        }
        guard columns.count <= commandColumns else {
            throw WorldError.invalid("One action supports up to \(commandColumns) chunk columns, including source and destination")
        }
        return columns.sorted()
    }
}
