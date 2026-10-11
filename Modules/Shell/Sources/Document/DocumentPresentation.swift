import WorldModel
import Foundation

struct DocumentPresentation: Sendable {
    let status: DocumentStatus
    let history: DocumentHistory
    let bounds: BlockSelection?
    let view: DocumentView
}

extension WorldDocument {
    func presentation() -> DocumentPresentation {
        DocumentPresentation(status: status(),history: history(),bounds: bounds,view: view)
    }
}
