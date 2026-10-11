import Concurrency
import Foundation
import os

enum DiagnosticLogging {
    private static let signposter = OSSignposter(subsystem: "Structura",category: "Work")
    private static let logger = Logger(subsystem: "Structura",category: "Operations")

    static func profile(_ name: String,operation: @Sendable () -> WorkOutcome) -> WorkOutcome {
        guard signposter.isEnabled else { return operation() }
        let interval = signposter.beginInterval("Work",id: signposter.makeSignpostID(),"\(name,privacy: .public)")
        defer { signposter.endInterval("Work",interval) }
        return operation()
    }

    static func issue(_ message: String,code: String) {
        logger.error("Operation issue [\(code,privacy: .public)]: \(message,privacy: .private)")
    }
}
