import Foundation
import WorldModel

package struct DocumentPresentation: Sendable {
    package let status: DocumentStatus
    package let history: DocumentHistory
    package let bounds: BlockSelection?
    package let view: DocumentView
    package let savedFiles: [SavedFileChange]
    package init(status: DocumentStatus, history: DocumentHistory, bounds: BlockSelection?, view: DocumentView, savedFiles: [SavedFileChange] = []) {
        self.status = status
        self.history = history
        self.bounds = bounds
        self.view = view
        self.savedFiles = savedFiles
    }
}

extension WorldDocument {
    package func presentation() -> DocumentPresentation {
        DocumentPresentation(status: status(), history: history(), bounds: bounds, view: view, savedFiles: savedFiles)
    }
}
