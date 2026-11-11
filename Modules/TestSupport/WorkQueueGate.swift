import Concurrency
import WorldModel

package func waitForQueuedWork(_ pool: WorkPool, _ count: Int) async throws {
    let clock = ContinuousClock()
    let deadline = ContinuousClock.now + .seconds(5)
    while pool.outstanding < count {
        try Task.checkCancellation()
        guard clock.now < deadline else { throw WorldError.invalid("Work did not reach the expected queue") }
        await Task.yield()
    }
}
