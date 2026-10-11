import WorldModel
import Foundation

enum EditLimits {
    static let cells = 4_194_304
    static let selectionColumns = 64
    static let commandColumns = 128
    static let copies = 64
    static let commandParts = copies+1

    static func validate(_ edits: [RegionEdit],created: Set<ColumnAddress> = []) throws -> [ColumnAddress] {
        guard edits.count <= commandParts else {
            throw WorldError.invalid("One action supports up to \(commandParts) parts")
        }
        var columns = created,count = 0
        for edit in edits {
            try edit.selection.validateEdit()
            guard edit.selection.volume <= cells-count else {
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
