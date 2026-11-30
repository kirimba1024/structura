import Concurrency
import Document
import Foundation
import Observation

@Observable @MainActor package final class EditingStatusModel {
    package init() {}

    package var canUndo = false
    package var canRedo = false
    package var history = DocumentHistory()
    package var historyFailure: String?
    package var message = "" { didSet { actionError = nil } }
    package private(set) var actionError: String?
    package var saveProgress: LoadingProgress?
    package var saveNotice: String?
    private enum MessageKind { case file, saved, data }
    package var fileMessage = "" { didSet { messageKind = .file } }
    private var messageKind = MessageKind.file
    package var isDirty = false
    package var savedFiles: [SavedFileChange] = []
    package var savedMessage: String? { messageKind == .saved ? fileMessage : nil }

    package func showActionError(_ text: String) {
        message = text
        actionError = text
    }

    package func showSavedMessage(_ message: String) {
        fileMessage = message
        messageKind = .saved
    }

    package func clearSavedMessage() {
        if messageKind == .saved { fileMessage = "" }
    }

    package func showDataError(_ message: String) {
        fileMessage = message
        messageKind = .data
    }

    package func clearDataError() {
        if messageKind == .data { fileMessage = "" }
    }
}
