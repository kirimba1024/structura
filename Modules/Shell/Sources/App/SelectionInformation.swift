import Meshing
import Document
import Foundation

extension EditingSession {
    var selectionName: String {
        if let virtualStructure { return virtualStructure.name }
        if let entity = selectedEntity { return ObjectNames.label(entity) }
        if let selectionState = selectionModel.selectionState { return ObjectNames.display(selectionState.name) }
        return "Selection"
    }

    var selectionFileName: String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let value = selectionName.components(separatedBy: forbidden).filter { !$0.isEmpty }.joined(separator: " ")
        return String(value.prefix(96)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
