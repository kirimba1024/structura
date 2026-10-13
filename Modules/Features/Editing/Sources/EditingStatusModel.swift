import Document
import Concurrency
import Foundation
import Observation

@Observable @MainActor  package final class EditingStatusModel {
    package init() {}

    package var canUndo = false
    package var canRedo = false
    package var history = DocumentHistory()
    package var message = "Click a block or entity · Shift-click to extend"
    package var saveProgress: LoadingProgress?
    package var fileMessage = ""
    package var isDirty = false
    package var savedFiles: [SavedFileChange] = []
}
