import Document
import Concurrency
import Foundation
import Observation

@Observable @MainActor  package final class EditingStatusModel {
    package init() {}

    package var canUndo = false
    package var canRedo = false
    package var history = DocumentHistory()
    package var message = ""
    package var saveProgress: LoadingProgress?
    package var fileMessage = "" { didSet { savedFileMessage = false } }
    private var savedFileMessage = false
    package var isDirty = false
    package var savedFiles: [SavedFileChange] = []

    package func showSavedMessage(_ message: String) {
        fileMessage = message
        savedFileMessage = true
    }

    package func clearSavedMessage() {
        if savedFileMessage { fileMessage = "" }
    }
}
