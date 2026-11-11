import Concurrency
import Foundation

@MainActor package protocol IssueSink: AnyObject {
    var enabled: Bool { get }
    func report(_ text: String, code: String, operation: String?)
    func report(_ text: String, code: String, operation: String?, group: String)
    func action(_ label: String, status: String, started: Double, details: @autoclosure () -> [String: String])
    func loading(_ progress: LoadingProgress)
    func beginActivity(command: String, screen: String, revision: UInt64?) -> UUID?
    func endActivity(_ id: UUID?)
}

extension IssueSink {
    package func report(_ text: String) { report(text, code: "operation.issue", operation: nil) }
    package func report(_ text: String, code: String, operation: String?, group: String) { report(text, code: code, operation: operation) }
    package func beginActivity(command: String, screen: String, revision: UInt64?) -> UUID? { nil }
    package func endActivity(_ id: UUID?) {}
}
