import Foundation
import WorldModel

package struct MapIssue: Sendable {
    package let address: ColumnAddress?
    package let message: String

    package init?(_ error: any Error, at address: ColumnAddress? = nil) {
        if error is CancellationError { return nil }
        if case WorldError.notGenerated = error { return nil }
        self.address = address
        message = error.localizedDescription
    }

    package var description: String {
        let context = address.map { "Map chunk \($0.x), \($0.z)" } ?? "Map preparation"
        return context + ": " + message
    }
}
