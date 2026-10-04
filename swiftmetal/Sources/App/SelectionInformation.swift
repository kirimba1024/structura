import Foundation

extension EditingSession {
    func updateSelectionInformation() {
        selectionInformation.cancel()
        selectionState = nil; selectionObject = nil; selectedShape = nil
        guard let request = selectionRequest else { return }
        if let entity = request.entity,let shapes = entityShapes {
            selectionInformation.start { [self] ticket in
                let shape = try? await shapes.shape(entity)
                guard selectionInformation.accepts(ticket),selectionRequest == request else { return }
                selectedShape = shape
            }
            return
        }
        guard request.entity == nil,request.selection.volume == 1 else { return }
        let point = request.selection.lower
        selectionInformation.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard selectionInformation.accepts(ticket),selectionRequest == request else { return }
                selectionObject = column?.blockEntities.first { $0.position == point }?.data
                selectionState = column?.sections[point.section].map { $0.palette[Int($0.indices[point.index])] }
            } catch {}
        }
    }

    var selectionName: String {
        if let virtualStructure { return virtualStructure.name }
        if let entity = selectedEntity { return ObjectNames.label(entity) }
        if let selectionState { return ObjectNames.display(selectionState.name) }
        return "Selection"
    }

    var selectionFileName: String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let value = selectionName.components(separatedBy: forbidden).filter { !$0.isEmpty }.joined(separator: " ")
        return String(value.prefix(96)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
