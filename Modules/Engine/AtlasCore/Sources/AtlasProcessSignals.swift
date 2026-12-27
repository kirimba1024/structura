import Darwin
import Dispatch

package enum AtlasProcessSignals {
    package static func wait<Success, Failure>(for task: Task<Success, Failure>) async throws(Failure) -> Success {
        let sources = [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { @Sendable in task.cancel() }
            source.resume()
            return source
        }
        defer { for source in sources { source.cancel() } }
        return try await task.result.get()
    }
}
