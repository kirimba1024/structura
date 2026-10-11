import Document
import Concurrency
import Foundation
import Observation

@Observable @MainActor final class EditingStatusModel {
    var canUndo = false
    var canRedo = false
    var history = DocumentHistory()
    var message = "Click a block or entity · Shift-click to extend"
    var saveProgress: LoadingProgress?
    var fileMessage = ""
    var isDirty = false
}
