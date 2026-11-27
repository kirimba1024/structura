import Foundation
import Meshing
import Observation

package enum SelectionViewMode: String, CaseIterable, Codable, Sendable {
    case model = "3D"
    case sides = "Six sides"
    package var title: String {
        switch self {
        case .model: "3D"
        case .sides: "Six sides"
        }
    }
}

@Observable @MainActor package final class ModelPresentation {
    package private(set) var model: SelectionModel?
    package private(set) var modelRevision = 0
    package var orbit = ModelOrbit()
    package var rotationPaused = false
    package var mode = SelectionViewMode.model
    package var running = false
    package var failure: String?
    private var failedModelRevision: Int?

    package init() {}

    package func publish(_ value: SelectionModel?) {
        model = value
        modelRevision += 1
        failedModelRevision = nil
        failure = nil
    }

    package func clear() {
        if model != nil { publish(nil) }
        running = false
        failure = nil
    }

    @discardableResult package func modelFailed(_ error: Error, revision: Int) -> Bool {
        guard model != nil, modelRevision == revision, failedModelRevision != revision else { return false }
        failedModelRevision = revision
        guard !running else { return false }
        failure = "Unable to display the model: " + error.localizedDescription
        return true
    }

    package func retryModel() {
        if failedModelRevision == modelRevision {
            failedModelRevision = nil
            modelRevision += 1
        }
        failure = nil
    }
}
