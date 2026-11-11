import Concurrency
import Observation

@Observable @MainActor final class DataEditorWork {
    let preview = LatestTask()
    private let acceptance = LatestTask()
    private(set) var accepting = false
    private(set) var retired = false

    func acceptsPreview(_ ticket: OperationTicket) -> Bool {
        !retired && preview.running && preview.accepts(ticket)
    }

    @discardableResult func accept(_ operation: @escaping @MainActor (OperationTicket) async -> Void) -> Bool {
        guard !retired, !accepting else { return false }
        accepting = true
        acceptance.start { [weak self] ticket in
            guard let self else { return }
            defer {
                if acceptance.generation == ticket.generation { accepting = false }
            }
            guard acceptance.accepts(ticket) else { return }
            await operation(ticket)
        }
        return true
    }

    func acceptsAcceptance(_ ticket: OperationTicket) -> Bool {
        !retired && accepting && acceptance.accepts(ticket)
    }

    func waitForAcceptance() async { await acceptance.wait() }

    func cancel() {
        preview.cancel()
        acceptance.cancel()
        accepting = false
    }

    func retire() {
        retired = true
        cancel()
    }
}
