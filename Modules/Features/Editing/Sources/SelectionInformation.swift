import Analysis
import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Meshing
import Document
import Foundation

extension EditingSession {
    package var selectionName: String {
        if let virtualStructure { return virtualStructure.name }
        if let entity = selectedEntity { return ObjectNames.label(entity) }
        if let selectionState = selectionModel.selectionState { return ObjectNames.display(selectionState.name) }
        return "Selection"
    }

    package var selectionFileName: String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let value = selectionName.components(separatedBy: forbidden).filter { !$0.isEmpty }.joined(separator: " ")
        return String(value.prefix(96)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
