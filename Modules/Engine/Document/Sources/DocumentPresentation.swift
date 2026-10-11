import WorldModel
import Foundation

package struct DocumentPresentation: Sendable {
    package let status: DocumentStatus
    package let history: DocumentHistory
    package let bounds: BlockSelection?
    package let view: DocumentView
    package init(status: DocumentStatus, history: DocumentHistory, bounds: BlockSelection?, view: DocumentView) {
        self.status = status
        self.history = history
        self.bounds = bounds
        self.view = view
    }
}

extension WorldDocument {
    package func presentation() -> DocumentPresentation {
        DocumentPresentation(status: status(),history: history(),bounds: bounds,view: view)
    }
}
