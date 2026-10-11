import Concurrency

@MainActor package protocol IssueSink: AnyObject {
    var enabled: Bool { get }
    func report(_ text: String, code: String, operation: String?)
    func action(_ label: String, status: String, started: Double, details: @autoclosure () -> [String: String])
    func loading(_ progress: LoadingProgress)
}

extension IssueSink {
    package func report(_ text: String) { report(text, code: "operation.issue", operation: nil) }
}
